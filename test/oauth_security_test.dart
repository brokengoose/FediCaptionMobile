// Copyright (c) 2026 brokengoose <brokengoose@users.noreply.github.com>
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:fedicaption_mobile/core/constants.dart';
import 'package:fedicaption_mobile/l10n/l10n.dart';
import 'package:fedicaption_mobile/models/update_info.dart';
import 'package:fedicaption_mobile/services/mastodon_service.dart';
import 'package:fedicaption_mobile/services/on_device_ai_service.dart';
import 'package:fedicaption_mobile/services/storage_service.dart';
import 'package:fedicaption_mobile/services/update_check_service.dart';
import 'package:fedicaption_mobile/state/app_controller.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemorySecureStorage extends Fake implements FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    return values[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}

class _StubOnDeviceAiService extends OnDeviceAiService {
  @override
  Future<OnDeviceAiStatus> checkStatus() async =>
      OnDeviceAiStatus.unavailableForCurrentPlatform();
}

class _NoOpUpdateCheckService extends UpdateCheckService {
  @override
  Future<UpdateInfo?> checkForUpdate({String currentVersion = ''}) async =>
      null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('OAuth loopback & state verification (M3)', () {
    test(
      'MastodonService.buildAuthorizeUrl includes state only when provided',
      () {
        final service = MastodonService();
        addTearDown(service.dispose);

        final withoutState = service.buildAuthorizeUrl(
          instanceUrl: 'https://mastodon.social',
          clientId: 'client-1',
        );
        expect(withoutState.queryParameters.containsKey('state'), isFalse);

        final withState = service.buildAuthorizeUrl(
          instanceUrl: 'https://mastodon.social',
          clientId: 'client-1',
          redirectUri: 'http://127.0.0.1:51942/oauth-callback',
          state: 'nonce-123',
        );
        expect(
          withState.queryParameters['redirect_uri'],
          'http://127.0.0.1:51942/oauth-callback',
        );
        expect(withState.queryParameters['state'], 'nonce-123');
      },
    );

    test('uses ephemeral loopback port without caching creds and rejects missing or mismatched state', () async {
      final expectedStateError =
          resolveAppLocalizations().authErrorStateMismatch;

      for (final mode in ['missing-state', 'wrong-state', 'valid-state']) {
        SharedPreferences.setMockInitialValues({});
        final secureStorage = _InMemorySecureStorage();
        final storage = StorageService(
          secureStorage: secureStorage,
          enableLinuxKeyringFallback: false,
        );

        String? registeredRedirectUri;
        String? exchangedRedirectUri;
        var tokenExchangeCalled = false;

        final mockClient = MockClient((request) async {
          if (request.url.path == '/api/v1/apps') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            registeredRedirectUri = body['redirect_uris'] as String?;
            return http.Response(
              jsonEncode({'client_id': 'cid-1', 'client_secret': 'csec-1'}),
              200,
            );
          }
          if (request.url.path == '/oauth/token') {
            tokenExchangeCalled = true;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            exchangedRedirectUri = body['redirect_uri'] as String?;
            return http.Response(
              jsonEncode({'access_token': 'tok-valid'}),
              200,
            );
          }
          if (request.url.path == '/api/v1/accounts/verify_credentials') {
            return http.Response(
              jsonEncode({
                'id': '42',
                'username': 'alice',
                'acct': 'alice',
                'display_name': 'Alice',
                'avatar': '',
              }),
              200,
            );
          }
          if (request.url.path == '/api/v2/instance') {
            return http.Response(jsonEncode({}), 200);
          }
          return http.Response('{}', 404);
        });

        final mastodon = MastodonService(client: mockClient);
        late Uri capturedAuthUri;
        late String capturedCallbackScheme;

        final app = AppController(
          storageService: storage,
          mastodonService: mastodon,
          onDeviceAiService: _StubOnDeviceAiService(),
          updateCheckService: _NoOpUpdateCheckService(),
          useLoopbackOAuthOverride: true,
          loopbackPortPicker: () async => 51942,
          oauthAuthenticate:
              ({
                required url,
                required callbackUrlScheme,
                required options,
              }) async {
                capturedAuthUri = Uri.parse(url);
                capturedCallbackScheme = callbackUrlScheme;
                final state = capturedAuthUri.queryParameters['state'] ?? '';
                return switch (mode) {
                  'missing-state' =>
                    'http://127.0.0.1:51942/oauth-callback?code=attacker-code',
                  'wrong-state' => 'http://127.0.0.1:51942/oauth-callback?code=attacker-code&state=wrong',
                  _ =>
                    'http://127.0.0.1:51942/oauth-callback?code=auth-code&state=$state',
                };
              },
        );
        addTearDown(() {
          app.dispose();
          mastodon.dispose();
        });
        await app.initialize();

        final ok = await app.loginWithOAuth('mastodon.social');

        expect(registeredRedirectUri, 'http://127.0.0.1:51942/oauth-callback');
        expect(capturedCallbackScheme, 'http://127.0.0.1:51942');
        expect(
          capturedAuthUri.queryParameters['state']?.length ?? 0,
          greaterThanOrEqualTo(32),
        );
        // Ephemeral-port OAuth apps must not be persisted to secure storage.
        expect(
          await storage.loadOAuthAppCredentials(
            'https://mastodon.social',
            redirectUri: 'http://127.0.0.1:51942/oauth-callback',
          ),
          isNull,
        );

        if (mode == 'valid-state') {
          expect(ok, isTrue);
          expect(tokenExchangeCalled, isTrue);
          expect(exchangedRedirectUri, 'http://127.0.0.1:51942/oauth-callback');
          expect(app.isAuthenticated, isTrue);
          expect(app.authError, isNull);
        } else {
          expect(ok, isFalse);
          expect(tokenExchangeCalled, isFalse);
          expect(app.isAuthenticated, isFalse);
          expect(app.authError, expectedStateError);
        }
      }
    });

    test('validates OAuth state on custom-scheme logins too', () async {
      final secureStorage = _InMemorySecureStorage();
      final storage = StorageService(
        secureStorage: secureStorage,
        enableLinuxKeyringFallback: false,
      );
      var tokenExchangeCalled = false;

      final mastodon = MastodonService(
        client: MockClient((request) async {
          if (request.url.path == '/api/v1/apps') {
            return http.Response(
              jsonEncode({'client_id': 'cid-2', 'client_secret': 'csec-2'}),
              200,
            );
          }
          if (request.url.path == '/oauth/token') {
            tokenExchangeCalled = true;
            return http.Response(jsonEncode({'access_token': 'tok'}), 200);
          }
          return http.Response('{}', 404);
        }),
      );

      final app = AppController(
        storageService: storage,
        mastodonService: mastodon,
        onDeviceAiService: _StubOnDeviceAiService(),
        updateCheckService: _NoOpUpdateCheckService(),
        useLoopbackOAuthOverride: false,
        oauthAuthenticate:
            ({
              required url,
              required callbackUrlScheme,
              required options,
            }) async {
              expect(callbackUrlScheme, AppConstants.oauthCallbackScheme);
              final authUri = Uri.parse(url);
              expect(
                authUri.queryParameters['state']?.length ?? 0,
                greaterThanOrEqualTo(32),
              );
              return '${AppConstants.oauthRedirectUri}?code=hijacked&state=forged';
            },
      );
      addTearDown(() {
        app.dispose();
        mastodon.dispose();
      });
      await app.initialize();

      final ok = await app.loginWithOAuth('mastodon.social');
      expect(ok, isFalse);
      expect(tokenExchangeCalled, isFalse);
      expect(app.authError, resolveAppLocalizations().authErrorStateMismatch);
    });
  });
}
