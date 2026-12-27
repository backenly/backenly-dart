import 'dart:convert';

import 'package:backenly/src/errors.dart';
import 'package:backenly/src/token_storage.dart';
import 'package:backenly/src/transport.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('BackenlyTransport', () {
    test('single-flight bootstrap & two-header scheme', () async {
      var bootstrapCalls = 0;
      final seenHeaders = <Map<String, String>>[];

      final mockClient = MockClient((req) async {
        if (req.url.path == '/api/v1/proj_1/bootstrap') {
          bootstrapCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return http.Response(
            jsonEncode({'data': {'anonKey': 'anon_key_1'}}),
            200,
          );
        }
        seenHeaders.add(Map<String, String>.from(req.headers));
        return http.Response(jsonEncode({'data': {'data': []}}), 200);
      });

      final transport = BackenlyTransport(
        projectId: 'proj_1',
        apiUrl: 'https://backenly.test',
        tokenStorage: MemoryTokenStorage('user_jwt_1'),
        httpClient: mockClient,
      );

      await Future.wait([
        transport.requestJson('/api/v1/proj_1/database/query', method: 'POST', jsonBody: {'table': 'posts'}),
        transport.requestJson('/api/v1/proj_1/database/query', method: 'POST', jsonBody: {'table': 'posts'}),
        transport.requestJson('/api/v1/proj_1/database/query', method: 'POST', jsonBody: {'table': 'posts'}),
      ]);

      expect(bootstrapCalls, 1);
      expect(seenHeaders.length, 3);
      for (final h in seenHeaders) {
        expect(h['x-api-key'], 'anon_key_1');
        expect(h['X-User-Token'], 'user_jwt_1');
        expect(h.containsKey('Authorization'), isFalse);
      }
      transport.close();
    });

    test('refreshes USER_TOKEN_EXPIRED once and clears INVALID_USER_TOKEN', () async {
      var refreshCalls = 0;

      final mockClient = MockClient((req) async {
        if (req.url.path == '/api/v1/proj_1/auth/refresh-token') {
          refreshCalls++;
          return http.Response(
            jsonEncode({'data': {'token': 'fresh_jwt'}}),
            200,
          );
        }
        final tok = req.headers['X-User-Token'];
        if (tok == 'expired_jwt') {
          return http.Response(
            jsonEncode({'error': {'code': 'USER_TOKEN_EXPIRED', 'message': 'expired'}}),
            401,
          );
        }
        if (tok == 'invalid_jwt') {
          return http.Response(
            jsonEncode({'error': {'code': 'INVALID_USER_TOKEN', 'message': 'bad'}}),
            401,
          );
        }
        return http.Response(jsonEncode({'ok': true, 'token': tok}), 200);
      });

      final transport = BackenlyTransport(
        projectId: 'proj_1',
        apiUrl: 'https://backenly.test',
        apiKey: 'proj_key',
        httpClient: mockClient,
      );

      await transport.setUserToken('expired_jwt');
      final res1 = await transport.requestJson('/api/v1/proj_1/database/query', method: 'POST', jsonBody: {});
      expect(refreshCalls, 1);
      expect(transport.userToken, 'fresh_jwt');
      expect((res1 as Map)['token'], 'fresh_jwt');

      await transport.setUserToken('invalid_jwt');
      final res2 = await transport.requestJson('/api/v1/proj_1/database/query', method: 'POST', jsonBody: {});
      expect(transport.userToken, isNull);
      expect((res2 as Map)['token'], isNull);

      expect(
        () => BackenlyTransport(
          projectId: 'proj_1',
          apiUrl: 'https://backenly.test',
          httpClient: MockClient((_) async => http.Response('{}', 500)),
        ).ensureApiKey(),
        throwsA(isA<BackenlyError>().having((e) => e.code, 'code', 'BOOTSTRAP_FAILED')),
      );
    });
  });
}
