import 'dart:convert';

import 'package:backenly/src/auth.dart';
import 'package:backenly/src/errors.dart';
import 'package:backenly/src/token_storage.dart';
import 'package:backenly/src/transport.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

String _makeJwt(Map<String, dynamic> claims) {
  final h = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}')).replaceAll('=', '');
  final p = base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '');
  return '$h.$p.sig';
}

void main() {
  group('AuthModule & AdminAuthModule', () {
    test('signUp, signIn, OTP, sessions, logout scopes, and admin CRUD', () async {
      final mockClient = MockClient((req) async {
        final body = req.body.isNotEmpty ? jsonDecode(req.body) as Map<String, dynamic> : const <String, dynamic>{};

        if (req.url.path == '/api/v1/p1/auth/signup') {
          final tok = _makeJwt({'userId': 'u1', 'email': body['email'], 'session_id': 's1'});
          return http.Response(jsonEncode({'data': {'token': tok, 'user': {'id': 'u1', 'email': body['email']}}}), 200);
        }
        if (req.url.path == '/api/v1/p1/auth/otp') {
          return http.Response(jsonEncode({'data': {'message': 'sent'}}), 200);
        }
        if (req.url.path == '/api/v1/p1/auth/otp/verify') {
          final tok = _makeJwt({'userId': 'u1', 'email': body['email'], 'session_id': 's2'});
          return http.Response(jsonEncode({'data': {'token': tok, 'user': {'id': 'u1', 'email': body['email']}}}), 200);
        }
        if (req.url.path == '/api/v1/p1/auth/sessions' && req.method == 'GET') {
          return http.Response(
            jsonEncode({
              'data': {
                'sessions': [
                  {
                    'id': 's1',
                    'createdAt': '2026-12-26',
                    'authTime': '2026-12-26',
                    'amr': <dynamic>[],
                    'notAfter': '2027-01-26',
                    'current': true,
                  }
                ],
              }
            }),
            200,
          );
        }
        if (req.url.path == '/api/v1/p1/auth/sessions/s1' && req.method == 'DELETE') {
          return http.Response(jsonEncode({'data': {'revoked': true}}), 200);
        }
        if (req.url.path == '/api/v1/p1/auth/logout') {
          return http.Response(
            jsonEncode({'error': {'code': 'LOGOUT_FAILED', 'message': 'boom'}}),
            500,
          );
        }
        if (req.url.path == '/api/v1/p1/auth/admin/users' && req.method == 'POST') {
          return http.Response(
            jsonEncode({'data': {'user': {'id': 'u_new', 'email': body['email'], 'blocked': false, 'provider': 'email', 'metadata': <String, dynamic>{}}}}),
            200,
          );
        }
        if (req.url.path == '/api/v1/p1/auth/admin/users/u_new/sessions' && req.method == 'DELETE') {
          return http.Response(jsonEncode({'data': {'revoked': 2}}), 200);
        }
        return http.Response('{}', 404);
      });

      final store = MemoryTokenStorage();
      final transport = BackenlyTransport(
        projectId: 'p1',
        apiUrl: 'https://backenly.test',
        apiKey: 'k1',
        tokenStorage: store,
        httpClient: mockClient,
      );
      final auth = AuthModule(transport);

      final signUpRes = await auth.signUp(email: 'ada@example.com', password: 'secret');
      expect(store.get(), signUpRes.token);
      expect((await auth.getUser())?.id, 'u1');

      final sessions = await auth.listSessions();
      expect(sessions.first.id, 's1');
      await auth.revokeSession('s1');
      expect(store.get(), isNull);

      await auth.requestEmailCode(email: 'ada@example.com', createUser: false);
      final otpRes = await auth.verifyEmailCode(email: 'ada@example.com', code: '123456');
      expect(store.get(), otpRes.token);

      // Local logout ignores server refusal and clears token
      await auth.logout();
      expect(store.get(), isNull);

      // Global logout throws and clears token
      await transport.setUserToken('tok_2');
      await expectLater(
        auth.logout(scope: 'global'),
        throwsA(isA<BackenlyError>().having((e) => e.code, 'code', 'LOGOUT_FAILED')),
      );
      expect(store.get(), isNull);

      expect(
        auth.oauthAuthorizeUrl('github', redirectTo: 'myapp://cb').toString(),
        'https://backenly.test/api/v1/p1/auth/github?redirect_to=myapp%3A%2F%2Fcb',
      );

      final created = await auth.admin.createUser(email: 'staff@example.com', role: 'staff');
      expect(created.id, 'u_new');
      expect(await auth.admin.revokeSessions('u_new'), 2);
    });
  });
}
