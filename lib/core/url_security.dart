// Copyright (c) 2026 brokengoose <brokengoose@users.noreply.github.com>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Signature matching [InternetAddress.lookup] so callers and tests can inject
/// deterministic DNS resolution.
typedef HostLookup = Future<List<InternetAddress>> Function(String host);

/// Thrown when a remote URL violates scheme, host, IP-range, redirect, or
/// credential safety policies.
class UnsafeUrlException implements Exception {
  const UnsafeUrlException(
    this.message, {
    this.uri,
    this.isInternalAddress = true,
  });

  final String message;
  final Uri? uri;
  final bool isInternalAddress;

  @override
  String toString() => 'UnsafeUrlException: $message';
}

/// Validates outbound URLs, prevents SSRF across redirects and DNS resolution,
/// and reads streaming HTTP responses within strict byte caps.
class UrlSecurity {
  UrlSecurity._();

  static const int defaultMaxRedirects = 5;

  static const Set<int> _redirectStatusCodes = {301, 302, 303, 307, 308};

  static const Set<String> _disallowedExactHosts = {
    'localhost',
    'ip6-localhost',
    'ip6-loopback',
    'metadata',
    'metadata.google.internal',
    'metadata.goog',
  };

  static const List<String> _disallowedHostSuffixes = [
    '.localhost',
    '.local',
    '.internal',
    '.home.arpa',
    '.lan',
    '.localdomain',
  ];

  static final RegExp _numericOrHexIpv4Pattern = RegExp(
    r'^(?:0x[0-9a-f]+|\d+)(?:\.(?:0x[0-9a-f]+|\d+))*$',
  );

  /// Returns `true` if [address] falls within a loopback, private, link-local,
  /// CGNAT, ULA, documentation, unspecified, multicast, or otherwise reserved
  /// range that must never be reached for untrusted URLs.
  static bool isDisallowedAddress(InternetAddress address) {
    final raw = address.rawAddress;
    if (raw.length == 4) {
      return _isDisallowedIpv4Bytes(raw[0], raw[1], raw[2], raw[3]);
    }
    if (raw.length == 16) {
      // ::/96 (covers :: unspecified, ::1 loopback, and deprecated IPv4-compatible)
      if (_allZero(raw, 0, 12)) {
        return true;
      }
      // IPv4-mapped ::ffff:0:0/96
      if (_allZero(raw, 0, 10) && raw[10] == 0xff && raw[11] == 0xff) {
        return _isDisallowedIpv4Bytes(raw[12], raw[13], raw[14], raw[15]);
      }
      // NAT64 well-known 64:ff9b::/96
      if (raw[0] == 0x00 &&
          raw[1] == 0x64 &&
          raw[2] == 0xff &&
          raw[3] == 0x9b &&
          _allZero(raw, 4, 12)) {
        return _isDisallowedIpv4Bytes(raw[12], raw[13], raw[14], raw[15]);
      }
      // NAT64 local-use 64:ff9b:1::/48
      if (raw[0] == 0x00 &&
          raw[1] == 0x64 &&
          raw[2] == 0xff &&
          raw[3] == 0x9b &&
          raw[4] == 0x00 &&
          raw[5] == 0x01) {
        return true;
      }
      // Discard-only 100::/64
      if (raw[0] == 0x01 && _allZero(raw, 1, 8)) {
        return true;
      }
      // Teredo 2001:0000::/32
      if (raw[0] == 0x20 &&
          raw[1] == 0x01 &&
          raw[2] == 0x00 &&
          raw[3] == 0x00) {
        return true;
      }
      // Documentation 2001:db8::/32
      if (raw[0] == 0x20 &&
          raw[1] == 0x01 &&
          raw[2] == 0x0d &&
          raw[3] == 0xb8) {
        return true;
      }
      // 6to4 2002::/16 (embeds IPv4 address in bytes 2..5)
      if (raw[0] == 0x20 && raw[1] == 0x02) {
        return _isDisallowedIpv4Bytes(raw[2], raw[3], raw[4], raw[5]);
      }
      // Unique local addresses fc00::/7
      if ((raw[0] & 0xfe) == 0xfc) {
        return true;
      }
      // Link-local fe80::/10
      if (raw[0] == 0xfe && (raw[1] & 0xc0) == 0x80) {
        return true;
      }
      // Deprecated site-local fec0::/10
      if (raw[0] == 0xfe && (raw[1] & 0xc0) == 0xc0) {
        return true;
      }
      // Multicast ff00::/8
      if (raw[0] == 0xff) {
        return true;
      }
      return false;
    }
    // Fail closed for unrecognized address formats.
    return true;
  }

  /// Returns `true` if [rawHost] refers to localhost, an internal domain, or a
  /// disallowed IP literal.
  static bool isDisallowedHostName(String rawHost) {
    final normalized = _normalizeHost(rawHost);
    if (normalized.isEmpty) return true;

    final hostWithoutZone = _stripZone(normalized);
    if (_disallowedExactHosts.contains(hostWithoutZone)) {
      return true;
    }
    for (final suffix in _disallowedHostSuffixes) {
      if (hostWithoutZone.endsWith(suffix)) {
        return true;
      }
    }

    final parsedIp = InternetAddress.tryParse(hostWithoutZone);
    if (parsedIp != null) {
      return isDisallowedAddress(parsedIp);
    }

    // Block non-standard numeric, octal, or hex IPv4 literals (e.g. 2130706433,
    // 0x7f000001, 0177.0.0.1, 127.1) that standard dotted-quad parsing skips.
    if (_numericOrHexIpv4Pattern.hasMatch(hostWithoutZone)) {
      return true;
    }

    return false;
  }

  /// Validates that [uri] uses an allowed scheme, contains no embedded userinfo,
  /// does not target an internal hostname/IP, and optionally resolves DNS via
  /// [hostLookup] to reject hostnames pointing at private addresses.
  static Future<void> validatePublicUri(
    Uri uri, {
    required bool requireHttps,
    HostLookup? hostLookup,
  }) async {
    final scheme = uri.scheme.toLowerCase();
    if (requireHttps) {
      if (scheme != 'https') {
        throw UnsafeUrlException(
          'Only HTTPS URLs are permitted.',
          uri: uri,
          isInternalAddress: false,
        );
      }
    } else if (scheme != 'http' && scheme != 'https') {
      throw UnsafeUrlException(
        'Only HTTP and HTTPS URLs are permitted.',
        uri: uri,
        isInternalAddress: false,
      );
    }

    final host = uri.host.trim();
    if (host.isEmpty) {
      throw UnsafeUrlException(
        'URL host is missing.',
        uri: uri,
        isInternalAddress: false,
      );
    }

    if (uri.userInfo.isNotEmpty) {
      throw UnsafeUrlException(
        'URLs with embedded credentials are not permitted.',
        uri: uri,
        isInternalAddress: false,
      );
    }

    if (isDisallowedHostName(host)) {
      throw UnsafeUrlException(
        'Requests to private or local network addresses are not permitted.',
        uri: uri,
      );
    }

    final strippedIpCandidate = _stripZone(_normalizeHost(host));
    if (hostLookup != null &&
        InternetAddress.tryParse(strippedIpCandidate) == null) {
      final addresses = await hostLookup(host);
      if (addresses.isEmpty) {
        throw UnsafeUrlException(
          'Could not resolve host.',
          uri: uri,
          isInternalAddress: false,
        );
      }
      if (addresses.any(isDisallowedAddress)) {
        throw UnsafeUrlException(
          'Host resolved to a private or local network address.',
          uri: uri,
        );
      }
    }
  }

  /// Sends a `GET` request to [uri] with automatic redirects disabled,
  /// validating the initial target and every `Location` redirect hop against
  /// [validatePublicUri] up to [maxRedirects].
  static Future<({http.StreamedResponse response, Uri finalUri})>
  sendWithValidatedRedirects({
    required http.Client client,
    required Uri uri,
    required Map<String, String> headers,
    required bool requireHttps,
    required Duration timeout,
    HostLookup? hostLookup,
    int maxRedirects = defaultMaxRedirects,
  }) async {
    var currentUri = uri;
    var redirects = 0;

    while (true) {
      await validatePublicUri(
        currentUri,
        requireHttps: requireHttps,
        hostLookup: hostLookup,
      );

      final request = http.Request('GET', currentUri)
        ..followRedirects = false
        ..headers.addAll(headers);
      final response = await client.send(request).timeout(timeout);

      final location = response.headers['location']?.trim();
      if (_redirectStatusCodes.contains(response.statusCode) &&
          location != null &&
          location.isNotEmpty) {
        await cancelResponseStream(response);
        if (redirects >= maxRedirects) {
          throw HttpException('Too many redirects', uri: currentUri);
        }
        currentUri = currentUri.resolve(location);
        redirects++;
        continue;
      }

      return (response: response, finalUri: currentUri);
    }
  }

  /// Cancels an unconsumed [http.StreamedResponse] stream cleanly so sockets are
  /// released immediately.
  static Future<void> cancelResponseStream(
    http.StreamedResponse response,
  ) async {
    try {
      final sub = response.stream.listen((_) {}, onError: (_) {});
      unawaited(sub.cancel().catchError((_) {}));
    } catch (_) {
      // Best-effort stream cleanup.
    }
  }

  /// Returns `true` for media MIME types acceptable for remote timeline/avatar
  /// fetches.
  static bool isAllowedMediaContentType(String? contentTypeHeader) {
    final mediaType = (contentTypeHeader ?? '')
        .split(';')
        .first
        .trim()
        .toLowerCase();
    return mediaType.isEmpty ||
        mediaType.startsWith('image/') ||
        mediaType.startsWith('video/') ||
        mediaType.startsWith('audio/') ||
        mediaType == 'application/octet-stream';
  }

  /// Reads at most [maxBytes] from [stream] within [timeout].
  ///
  /// When [throwOnExceed] is `true`, cancels the stream and throws an
  /// [HttpException] as soon as received bytes exceed [maxBytes]. When `false`,
  /// cancels the stream and returns the prefix truncated to [maxBytes].
  static Future<Uint8List> readBoundedBytes(
    http.ByteStream stream, {
    required int maxBytes,
    required Duration timeout,
    bool throwOnExceed = true,
    Uri? uri,
  }) {
    final builder = BytesBuilder(copy: false);
    final completer = Completer<Uint8List>();
    late StreamSubscription<List<int>> sub;

    void finishOk() {
      if (!completer.isCompleted) {
        completer.complete(builder.takeBytes());
      }
    }

    void finishError(Object error) {
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }

    sub = stream.listen(
      (chunk) {
        if (completer.isCompleted) return;
        if (throwOnExceed) {
          if (builder.length + chunk.length > maxBytes) {
            unawaited(sub.cancel());
            finishError(
              HttpException(
                'Response exceeded maximum allowed size of $maxBytes bytes.',
                uri: uri,
              ),
            );
            return;
          }
          builder.add(chunk);
          return;
        }

        final remaining = maxBytes - builder.length;
        if (remaining <= 0) {
          unawaited(sub.cancel());
          finishOk();
          return;
        }
        if (chunk.length <= remaining) {
          builder.add(chunk);
        } else {
          builder.add(chunk.sublist(0, remaining));
          unawaited(sub.cancel());
          finishOk();
        }
      },
      onDone: finishOk,
      onError: (Object err) {
        if (!throwOnExceed && builder.isNotEmpty) {
          finishOk();
        } else {
          finishError(err);
        }
      },
      cancelOnError: true,
    );

    return completer.future.timeout(
      timeout,
      onTimeout: () async {
        await sub.cancel();
        if (!throwOnExceed) {
          return builder.takeBytes();
        }
        throw TimeoutException(
          'Timed out while reading response body.',
          timeout,
        );
      },
    );
  }

  static String _normalizeHost(String rawHost) {
    var host = rawHost.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']') && host.length >= 2) {
      host = host.substring(1, host.length - 1);
    }
    return host.replaceAll(RegExp(r'\.+$'), '');
  }

  static String _stripZone(String host) {
    final zoneIdx = host.indexOf('%');
    return zoneIdx >= 0 ? host.substring(0, zoneIdx) : host;
  }

  static bool _allZero(Uint8List raw, int start, int end) {
    for (var i = start; i < end; i++) {
      if (raw[i] != 0) return false;
    }
    return true;
  }

  static bool _isDisallowedIpv4Bytes(int b0, int b1, int b2, int b3) {
    return b0 == 0 || // 0.0.0.0/8 ("this network")
        b0 == 10 || // 10.0.0.0/8 (RFC 1918)
        (b0 == 100 && (b1 & 0xC0) == 64) || // 100.64.0.0/10 (CGNAT)
        b0 == 127 || // 127.0.0.0/8 (loopback)
        (b0 == 169 && b1 == 254) || // 169.254.0.0/16 (link-local/IMDS)
        (b0 == 172 && (b1 & 0xF0) == 16) || // 172.16.0.0/12 (RFC 1918)
        (b0 == 192 && b1 == 0 && b2 == 0) || // 192.0.0.0/24 (IETF)
        (b0 == 192 && b1 == 0 && b2 == 2) || // 192.0.2.0/24 (TEST-NET-1)
        (b0 == 192 && b1 == 168) || // 192.168.0.0/16 (RFC 1918)
        (b0 == 198 && (b1 & 0xFE) == 18) || // 198.18.0.0/15 (benchmark)
        (b0 == 198 && b1 == 51 && b2 == 100) || // 198.51.100.0/24 (TEST-NET-2)
        (b0 == 203 && b1 == 0 && b2 == 113) || // 203.0.113.0/24 (TEST-NET-3)
        b0 >= 224; // 224.0.0.0/4 multicast + 240.0.0.0/4 reserved
  }
}
