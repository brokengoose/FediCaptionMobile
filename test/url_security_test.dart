// Copyright (c) 2026 brokengoose <brokengoose@users.noreply.github.com>
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';

import 'package:fedicaption_mobile/core/url_security.dart';
import 'package:fedicaption_mobile/models/ai_models.dart';
import 'package:fedicaption_mobile/models/app_settings.dart';
import 'package:fedicaption_mobile/models/bias_models.dart';
import 'package:fedicaption_mobile/services/ai_provider_service.dart';
import 'package:fedicaption_mobile/services/bias_check_service.dart';
import 'package:fedicaption_mobile/services/link_preview_fetcher.dart';
import 'package:fedicaption_mobile/services/mastodon_service.dart';
import 'package:fedicaption_mobile/services/media_cache_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('UrlSecurity', () {
    test(
      'blocks private, loopback, link-local, CGNAT, ULA, and reserved IPs',
      () {
        const blockedIps = [
          '0.0.0.0',
          '10.0.0.1',
          '100.64.0.1',
          '100.127.255.254',
          '127.0.0.1',
          '127.255.255.254',
          '169.254.169.254',
          '172.16.0.1',
          '172.31.255.255',
          '192.0.0.1',
          '192.0.2.1',
          '192.168.1.1',
          '198.18.0.1',
          '198.51.100.1',
          '203.0.113.1',
          '224.0.0.1',
          '255.255.255.255',
          '::',
          '::1',
          'fc00::1',
          'fd12:3456:789a::1',
          'fe80::1',
          'ff02::1',
          '::ffff:127.0.0.1',
          '::ffff:169.254.169.254',
          '64:ff9b::10.0.0.1',
        ];
        for (final ip in blockedIps) {
          final parsed = InternetAddress.tryParse(ip);
          expect(parsed, isNotNull, reason: 'Failed to parse $ip');
          expect(
            UrlSecurity.isDisallowedAddress(parsed!),
            isTrue,
            reason: 'Expected $ip to be blocked',
          );
        }

        const allowedIps = [
          '1.1.1.1',
          '93.184.216.34',
          '172.32.0.1',
          '100.128.0.1',
          '2606:2800:220:1:248:1893:25c8:1946',
        ];
        for (final ip in allowedIps) {
          final parsed = InternetAddress.tryParse(ip)!;
          expect(
            UrlSecurity.isDisallowedAddress(parsed),
            isFalse,
            reason: 'Expected $ip to be allowed',
          );
        }
      },
    );

    test(
      'blocks localhost, internal suffixes, and non-standard numeric IPs',
      () {
        const blockedHosts = [
          '',
          'localhost',
          'LOCALHOST.',
          'sub.localhost',
          'ip6-localhost',
          'printer.local',
          'metadata.google.internal',
          'service.internal',
          'nas.home.arpa',
          '2130706433',
          '0x7f000001',
          '0177.0.0.1',
          '127.1',
        ];
        for (final host in blockedHosts) {
          expect(
            UrlSecurity.isDisallowedHostName(host),
            isTrue,
            reason: 'Expected host "$host" to be blocked',
          );
        }

        expect(
          UrlSecurity.isDisallowedHostName('cdn.mastodon.social'),
          isFalse,
        );
        expect(UrlSecurity.isDisallowedHostName('example.org'), isFalse);
      },
    );
  });

  group('MediaCacheService & MastodonService media security (M2)', () {
    test('rejects http://, localhost, private IP, and metadata media URLs without sending requests', () async {
      var requests = 0;
      final cache = MediaCacheService(
        client: MockClient((_) async {
          requests++;
          return http.Response.bytes([1, 2, 3], 200);
        }),
      );
      addTearDown(cache.dispose);

      const unsafeUrls = [
        'http://cdn.example.social/avatar.png',
        'https://localhost/avatar.png',
        'https://127.0.0.1/avatar.png',
        'https://169.254.169.254/latest/meta-data/',
        'https://10.0.0.1/media.jpg',
        'https://192.168.1.50/media.jpg',
        'https://172.16.5.4/media.jpg',
        'https://100.64.1.2/media.jpg',
        'https://[::1]/media.jpg',
        'https://[fe80::1]/media.jpg',
        'https://[fc00::1]/media.jpg',
        'https://[::ffff:127.0.0.1]/media.jpg',
      ];

      for (final url in unsafeUrls) {
        await expectLater(
          () => cache.getOrFetch(url),
          throwsA(isA<UnsafeUrlException>()),
          reason: 'Expected $url to be rejected',
        );
      }
      expect(requests, 0);
    });

    test(
      'blocks hostnames resolving via DNS to private IP addresses',
      () async {
        var requests = 0;
        final cache = MediaCacheService(
          client: MockClient((_) async {
            requests++;
            return http.Response.bytes([1, 2, 3], 200);
          }),
          hostLookup: (_) async => [InternetAddress('10.20.30.40')],
        );
        addTearDown(cache.dispose);

        await expectLater(
          () => cache.getOrFetch('https://rebind.example.org/image.png'),
          throwsA(isA<UnsafeUrlException>()),
        );
        expect(requests, 0);
      },
    );

    test(
      'blocks redirect from public media URL to internal IP or http downgrade',
      () async {
        final visited = <Uri>[];
        final client = MockClient.streaming((request, _) async {
          visited.add(request.url);
          if (request.url.toString() ==
              'https://cdn.example.org/redirect-imds') {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              302,
              headers: {
                'location': 'https://169.254.169.254/latest/meta-data/',
              },
            );
          }
          if (request.url.toString() == 'https://cdn.example.org/downgrade') {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              302,
              headers: {'location': 'http://cdn.example.org/plain.png'},
            );
          }
          if (request.url.toString() == 'https://cdn.example.org/ok-redirect') {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              302,
              headers: {'location': 'https://media.example.org/final.png'},
            );
          }
          return http.StreamedResponse(
            Stream.fromIterable([
              [0x89, 0x50, 0x4E, 0x47],
            ]),
            200,
            headers: {'content-type': 'image/png'},
          );
        });

        final cache = MediaCacheService(
          client: client,
          hostLookup: (_) async => [InternetAddress('93.184.216.34')],
        );
        addTearDown(cache.dispose);

        await expectLater(
          () => cache.getOrFetch('https://cdn.example.org/redirect-imds'),
          throwsA(isA<UnsafeUrlException>()),
        );
        await expectLater(
          () => cache.getOrFetch('https://cdn.example.org/downgrade'),
          throwsA(isA<UnsafeUrlException>()),
        );
        expect(
          visited.any((u) => u.host == '169.254.169.254' || u.scheme == 'http'),
          isFalse,
        );

        final valid = await cache.getOrFetch(
          'https://cdn.example.org/ok-redirect',
        );
        expect(valid.mimeType, 'image/png');
        expect(valid.bytes, [0x89, 0x50, 0x4E, 0x47]);
      },
    );

    test('rejects non-media content types and oversized header or chunked responses', () async {
      final client = MockClient.streaming((request, _) async {
        final path = request.url.path;
        if (path == '/html') {
          return http.StreamedResponse(
            Stream.fromIterable([utf8.encode('<html>not media</html>')]),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }
        if (path == '/huge-header') {
          return http.StreamedResponse(
            Stream.fromIterable([
              [1, 2, 3],
            ]),
            200,
            contentLength: 2048,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        // Chunked response with no contentLength that streams past maxDownloadBytes (1024).
        return http.StreamedResponse(
          Stream.fromIterable([
            List<int>.filled(600, 0x41),
            List<int>.filled(600, 0x42),
          ]),
          200,
          headers: {'content-type': 'image/jpeg'},
        );
      });

      final cache = MediaCacheService(
        client: client,
        maxDownloadBytes: 1024,
        hostLookup: (_) async => [InternetAddress('93.184.216.34')],
      );
      addTearDown(cache.dispose);

      await expectLater(
        () => cache.getOrFetch('https://cdn.example.org/html'),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        () => cache.getOrFetch('https://cdn.example.org/huge-header'),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        () => cache.getOrFetch('https://cdn.example.org/chunked-huge'),
        throwsA(isA<HttpException>()),
      );
    });

    test('MastodonService.downloadMediaBytes also blocks unsafe schemes, private redirects, and HTML payloads', () async {
      var requests = 0;
      final client = MockClient.streaming((request, _) async {
        requests++;
        if (request.url.path == '/redirect-private') {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {'location': 'https://127.0.0.1/secret.png'},
          );
        }
        return http.StreamedResponse(
          Stream.fromIterable([utf8.encode('{"error":true}')]),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final mastodon = MastodonService(client: client);
      addTearDown(mastodon.dispose);

      await expectLater(
        () => mastodon.downloadMediaBytes('http://127.0.0.1/image.png'),
        throwsA(isA<UnsafeUrlException>()),
      );
      expect(requests, 0);

      await expectLater(
        () => mastodon.downloadMediaBytes(
          'https://cdn.example.org/redirect-private',
        ),
        throwsA(isA<UnsafeUrlException>()),
      );
      await expectLater(
        () => mastodon.downloadMediaBytes('https://cdn.example.org/not-media'),
        throwsA(isA<MastodonApiException>()),
      );
    });

    testWidgets(
      'MediaCacheService.instance fails fast under TestWidgetsFlutterBinding',
      (tester) async {
        await expectLater(
          () => MediaCacheService.instance.getOrFetch(
            'https://example.social/media/preview.jpg',
          ),
          throwsA(isA<HttpException>()),
        );
      },
    );
  });

  group('LinkPreviewFetcher & BiasCheckService SSRF protection (M4)', () {
    test('blocks direct internal hosts, private DNS resolutions, and internal redirects without exfiltrating', () async {
      final fetchedUrls = <String>[];
      final linkClient = MockClient.streaming((request, _) async {
        fetchedUrls.add(request.url.toString());
        if (request.url.host == 'short.example.org') {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {
              'location': 'http://169.254.169.254/latest/meta-data/iam/',
            },
          );
        }
        if (request.url.host == '169.254.169.254') {
          return http.StreamedResponse(
            Stream.fromIterable([
              utf8.encode('<title>AWS_SECRET_KEY=topsecret</title>'),
            ]),
            200,
            headers: {'content-type': 'text/html'},
          );
        }
        return http.StreamedResponse(
          Stream.fromIterable([
            utf8.encode(
              '<html><head><title>Public Article</title></head><body>Neutral story.</body></html>',
            ),
          ]),
          200,
          headers: {'content-type': 'text/html'},
        );
      });

      final fetcher = LinkPreviewFetcher(
        client: linkClient,
        hostLookup: (host) async {
          if (host == 'rebind.example.org') {
            return [InternetAddress('10.0.0.1')];
          }
          return [InternetAddress('93.184.216.34')];
        },
      );
      addTearDown(fetcher.dispose);

      for (final blocked in [
        'http://127.0.0.1:8080/admin',
        'http://169.254.169.254/latest/meta-data/',
        'http://192.168.1.1/',
        'http://[::1]/metrics',
        'http://printer.local/status',
        'https://rebind.example.org/secret',
        'https://short.example.org/hop',
      ]) {
        final res = await fetcher.fetchWithStatus(blocked);
        expect(res.excerpt, isNull, reason: 'Expected no excerpt for $blocked');
        expect(
          res.skippedInternalAddress,
          isTrue,
          reason: 'Expected skippedInternalAddress for $blocked',
        );
      }

      expect(
        fetchedUrls.where((u) => !u.contains('short.example.org')),
        isEmpty,
      );

      final capturedAiRequests = <String>[];
      final aiClient = MockClient((request) async {
        capturedAiRequests.add(request.body);
        return http.Response(
          '{"candidates":[{"content":{"parts":[{"text":"{\\"has_bias\\": false, \\"summary\\": \\"No bias detected.\\", \\"findings\\": []}"}]}}]}',
          200,
        );
      });

      final biasService = BiasCheckService(
        aiProviderService: AiProviderService(client: aiClient),
        linkPreviewFetcher: fetcher,
        mastodonService: MastodonService(client: aiClient),
      );

      const imdsUrl =
          'http://169.254.169.254/latest/meta-data/iam/security-credentials/';
      final aiResult = await biasService.checkDraft(
        input: const BiasCheckInput(
          postText: 'Check out $imdsUrl and https://news.example.org/story',
        ),
        settings: const AppSettings(activeProvider: AiProviderType.gemini),
        credentials: const AiCredentials(geminiApiKey: 'test-key'),
      );

      expect(capturedAiRequests, hasLength(1));
      expect(capturedAiRequests.single, isNot(contains('AWS_SECRET_KEY')));
      expect(
        capturedAiRequests.single,
        contains('Link (https://news.example.org/story)'),
      );
      expect(
        aiResult.checkedComponents,
        contains('Skipped internal address ($imdsUrl)'),
      );
      expect(
        aiResult.checkedComponents,
        contains('Link (https://news.example.org/story)'),
      );

      final offlineResult = await biasService.checkDraft(
        input: const BiasCheckInput(postText: 'Check out $imdsUrl'),
        settings: const AppSettings(activeProvider: AiProviderType.none),
        credentials: const AiCredentials(),
      );
      expect(
        offlineResult.checkedComponents,
        contains('Skipped internal address ($imdsUrl)'),
      );
    });
  });
}
