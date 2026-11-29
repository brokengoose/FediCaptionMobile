// Copyright (c) 2026 brokengoose <brokengoose@users.noreply.github.com>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../core/constants.dart';
import '../core/url_security.dart';
import '../models/bias_models.dart';

/// Result of fetching a link preview for pre-post bias analysis, indicating
/// whether the URL was skipped because it pointed at a local or private
/// network address.
class LinkPreviewFetchResult {
  const LinkPreviewFetchResult({
    this.excerpt,
    this.skippedInternalAddress = false,
  });

  final LinkedPageExcerpt? excerpt;
  final bool skippedInternalAddress;
}

/// Fetches external web pages linked in a draft post and extracts title,
/// meta description, and a clean text excerpt for pre-post bias analysis.
///
/// Server-friendly & SSRF-hardened behavior:
/// - Blocks private, loopback, link-local, CGNAT, ULA, and reserved hosts/IPs
///   before sending requests, resolves DNS to block private IPs, and validates
///   every redirect hop manually
/// - Streams response headers first and immediately aborts non-HTML/text files
///   (such as large PDFs, videos, or archives) without downloading the body
/// - Caps downloaded body bytes at [maxDownloadBytes] (128 KB)
/// - Caches parsed excerpts in a bounded 15-minute LRU cache so repeated bias
///   checks while editing a draft do not re-hit external servers
class LinkPreviewFetcher {
  LinkPreviewFetcher({
    http.Client? client,
    HostLookup? hostLookup,
    this.maxDownloadBytes = 128 * 1024,
    this.cacheTtl = const Duration(minutes: 15),
    this.maxCacheEntries = 60,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _hostLookup =
           hostLookup ??
           ((!kIsWeb &&
                   client == null &&
                   !Platform.environment.containsKey('FLUTTER_TEST'))
               ? InternetAddress.lookup
               : null);

  final http.Client _client;
  final bool _ownsClient;
  final HostLookup? _hostLookup;
  final int maxDownloadBytes;
  final Duration cacheTtl;
  final int maxCacheEntries;

  static const int _maxHtmlChars = 120000;
  static const int _maxExcerptChars = 1500;

  final LinkedHashMap<
    String,
    ({LinkPreviewFetchResult result, DateTime fetchedAt})
  >
  _cache = LinkedHashMap();

  /// Closes the internally owned HTTP client (no-op if an external client was injected).
  void dispose() {
    _cache.clear();
    if (_ownsClient) {
      _client.close();
    }
  }

  Future<LinkedPageExcerpt?> fetch(String url) async {
    return (await fetchWithStatus(url)).excerpt;
  }

  Future<LinkPreviewFetchResult> fetchWithStatus(String url) async {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return const LinkPreviewFetchResult();
    }

    final cached = _cache[trimmed];
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < cacheTtl) {
      _cache.remove(trimmed);
      _cache[trimmed] = cached;
      return cached.result;
    }

    try {
      final (
        :response,
        :finalUri,
      ) = await UrlSecurity.sendWithValidatedRedirects(
        client: _client,
        uri: uri,
        headers: const {
          'User-Agent':
              'FediCaption/${AppConstants.appVersion} (+${AppConstants.repositoryUrl})',
          'Accept':
              'text/html,application/xhtml+xml,text/plain;q=0.9,*/*;q=0.1',
        },
        requireHttps: false,
        timeout: const Duration(seconds: 8),
        hostLookup: _hostLookup,
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        await UrlSecurity.cancelResponseStream(response);
        const empty = LinkPreviewFetchResult();
        _putCache(trimmed, empty);
        return empty;
      }

      final contentType = (response.headers['content-type'] ?? '')
          .toLowerCase();
      if (contentType.isNotEmpty &&
          !contentType.contains('html') &&
          !contentType.contains('text/plain') &&
          !contentType.contains('xml')) {
        // Abort stream immediately without downloading non-text binaries.
        await UrlSecurity.cancelResponseStream(response);
        const empty = LinkPreviewFetchResult();
        _putCache(trimmed, empty);
        return empty;
      }

      final bytes = await UrlSecurity.readBoundedBytes(
        response.stream,
        maxBytes: maxDownloadBytes,
        timeout: const Duration(seconds: 8),
        throwOnExceed: false,
        uri: finalUri,
      );
      final rawString = utf8.decode(bytes, allowMalformed: true);
      final rawBody = rawString.length > _maxHtmlChars
          ? rawString.substring(0, _maxHtmlChars)
          : rawString;

      final excerpt = parseHtmlExcerpt(trimmed, rawBody);
      final result = LinkPreviewFetchResult(excerpt: excerpt);
      _putCache(trimmed, result);
      return result;
    } on UnsafeUrlException catch (e) {
      if (e.isInternalAddress) {
        const skipped = LinkPreviewFetchResult(skippedInternalAddress: true);
        _putCache(trimmed, skipped);
        return skipped;
      }
      return const LinkPreviewFetchResult();
    } catch (_) {
      return const LinkPreviewFetchResult();
    }
  }

  void _putCache(String url, LinkPreviewFetchResult result) {
    _cache.remove(url);
    _cache[url] = (result: result, fetchedAt: DateTime.now());
    while (_cache.length > maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Parses title, meta description, and main body text excerpt from raw HTML.
  static LinkedPageExcerpt parseHtmlExcerpt(String url, String htmlBody) {
    final doc = html_parser.parse(htmlBody);

    final title = (doc.querySelector('title')?.text ?? '').trim();

    String metaDescription = '';
    for (final meta in doc.querySelectorAll('meta')) {
      final name = (meta.attributes['name'] ?? '').toLowerCase();
      final property = (meta.attributes['property'] ?? '').toLowerCase();
      if (name == 'description' ||
          property == 'og:description' ||
          name == 'twitter:description') {
        final content = (meta.attributes['content'] ?? '').trim();
        if (content.isNotEmpty) {
          metaDescription = content;
          break;
        }
      }
    }

    // Strip non-content tags before extracting body excerpt.
    for (final tag in doc.querySelectorAll(
      'script, style, noscript, svg, nav, footer',
    )) {
      tag.remove();
    }

    final rawText = (doc.body?.text ?? doc.documentElement?.text ?? '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final excerpt = rawText.length > _maxExcerptChars
        ? '${rawText.substring(0, _maxExcerptChars)}…'
        : rawText;

    return LinkedPageExcerpt(
      url: url,
      title: title,
      metaDescription: metaDescription,
      textExcerpt: excerpt,
    );
  }
}
