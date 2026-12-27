import 'auth_admin.dart';
import 'errors.dart';
import 'transport.dart';
import 'types.dart';
import 'utils.dart';

/// End-user authentication module (sign-up, sign-in, OTP, magic links, sessions).
class AuthModule {
  final BackenlyTransport _transport;
  late final AdminAuthModule admin = AdminAuthModule(_transport);

  AuthModule(this._transport);

  String get _baseUrl => '/api/v1/${_transport.projectId}/auth';

  Map<String, String> _keyHeaders() {
    final key = _transport.apiKey;
    return (key != null && key.isNotEmpty) ? {'x-api-key': key} : const {};
  }

  Future<Map<String, dynamic>> _storeTokenIfPresent(Object? response) async {
    final unwrapped = unwrapResult(response);
    final map = unwrapped is Map<String, dynamic>
        ? unwrapped
        : <String, dynamic>{};
    final token = map['token'];
    if (token is String && token.isNotEmpty) {
      await _transport.setUserToken(token);
    }
    return map;
  }

  Future<SignUpResponse> signUp({
    required String email,
    required String password,
    String? name,
  }) async {
    final resp = await _transport.requestJson(
      '$_baseUrl/signup',
      method: 'POST',
      jsonBody: {
        'email': email,
        'password': password,
        if (name != null) 'name': name,
      },
      headers: _keyHeaders(),
      skipAuth: true,
    );
    final data = await _storeTokenIfPresent(resp);
    return SignUpResponse.fromJson(data);
  }

  Future<AuthResponse> signIn({
    required String email,
    required String password,
  }) async {
    final resp = await _transport.requestJson(
      '$_baseUrl/signin',
      method: 'POST',
      jsonBody: {'email': email, 'password': password},
      headers: _keyHeaders(),
      skipAuth: true,
    );
    final data = await _storeTokenIfPresent(resp);
    return AuthResponse.fromJson(data);
  }

  Future<AuthResponse> refreshToken({String? token}) async {
    final current = token ?? await _transport.loadUserToken();
    final resp = await _transport.requestJson(
      '$_baseUrl/refresh-token',
      method: 'POST',
      jsonBody: current != null ? {'token': current} : const <String, dynamic>{},
    );
    final data = await _storeTokenIfPresent(resp);
    return AuthResponse.fromJson(data);
  }

  Future<void> logout({String? token, String? scope}) async {
    final keepsThis = scope == 'others';
    final endsOthers = scope == 'others' || scope == 'global';
    final current = token ?? await _transport.loadUserToken();

    try {
      await _transport.requestJson(
        '$_baseUrl/logout',
        method: 'POST',
        jsonBody: {
          if (current != null) 'token': current,
          if (scope != null) 'scope': scope,
        },
      );
    } catch (err) {
      if (endsOthers) rethrow;
    } finally {
      if (!keepsThis) {
        await _transport.setUserToken(null);
      }
    }
  }

  Future<List<EndUserSession>> listSessions() async {
    final resp = await _transport.requestJson('$_baseUrl/sessions', method: 'GET');
    final data = unwrapResult(resp);
    if (data is Map && data['sessions'] is List) {
      return (data['sessions'] as List<dynamic>)
          .map((e) => EndUserSession.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return const [];
  }

  Future<void> revokeSession(String sessionId) async {
    await _transport.requestJson(
      '$_baseUrl/sessions/${pathSegment(sessionId, 'A session id')}',
      method: 'DELETE',
    );
    final claims = decodeJwtClaims(_transport.userToken);
    if (claims?['session_id'] == sessionId) {
      await _transport.setUserToken(null);
    }
  }

  Future<Map<String, dynamic>> forgotPassword({required String email}) async {
    final resp = await _transport.requestJson(
      '$_baseUrl/forgot-password',
      method: 'POST',
      jsonBody: {'email': email},
    );
    final res = unwrapResult(resp);
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  Future<AuthResponse> resetPassword({
    required String token,
    required String password,
  }) async {
    final resp = await _transport.requestJson(
      '$_baseUrl/reset-password',
      method: 'POST',
      jsonBody: {'token': token, 'password': password},
    );
    final data = await _storeTokenIfPresent(resp);
    return AuthResponse.fromJson(data);
  }

  Future<Map<String, dynamic>> verifyEmail({required String token}) async {
    final resp = await _transport.requestJson(
      '$_baseUrl/verify-email',
      method: 'POST',
      jsonBody: {'token': token},
    );
    final res = unwrapResult(resp);
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  Future<Map<String, dynamic>> resendVerification({required String email}) async {
    final resp = await _transport.requestJson(
      '$_baseUrl/resend-verification',
      method: 'POST',
      jsonBody: {'email': email},
    );
    final res = unwrapResult(resp);
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  Future<Map<String, dynamic>> signInWithMagicLink({
    required String email,
    String? redirectTo,
  }) async {
    final resp = await _transport.requestJson(
      '$_baseUrl/magic-link',
      method: 'POST',
      jsonBody: {
        'email': email,
        if (redirectTo != null) 'redirectTo': redirectTo,
      },
    );
    final res = unwrapResult(resp);
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  Future<AuthResponse> verifyMagicLink({required String token}) async {
    final resp = await _transport.requestJson(
      '$_baseUrl/magic-link/verify',
      method: 'POST',
      jsonBody: {'token': token},
    );
    final data = await _storeTokenIfPresent(resp);
    return AuthResponse.fromJson(data);
  }

  Future<Map<String, dynamic>> requestEmailCode({
    required String email,
    bool? createUser,
  }) async {
    final resp = await _transport.requestJson(
      '$_baseUrl/otp',
      method: 'POST',
      jsonBody: {
        'email': email,
        if (createUser != null) 'createUser': createUser,
      },
    );
    final res = unwrapResult(resp);
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  Future<AuthResponse> verifyEmailCode({
    required String email,
    required String code,
  }) async {
    final resp = await _transport.requestJson(
      '$_baseUrl/otp/verify',
      method: 'POST',
      jsonBody: {'email': email, 'code': code},
    );
    final data = await _storeTokenIfPresent(resp);
    return AuthResponse.fromJson(data);
  }

  /// Build the OAuth start URL to open in a browser / webview.
  Uri oauthAuthorizeUrl(String provider, {required String redirectTo}) {
    return Uri.parse(
      '${_transport.apiUrl}/api/v1/${_transport.projectId}/auth/$provider',
    ).replace(queryParameters: {'redirect_to': redirectTo});
  }

  /// Decode the current user from the stored JWT without a network call.
  Future<BackenlyUser?> getUser() async {
    final tok = await _transport.loadUserToken();
    final claims = decodeJwtClaims(tok);
    if (claims == null || claims['userId'] == null) return null;
    return BackenlyUser.fromJson(claims);
  }
}
