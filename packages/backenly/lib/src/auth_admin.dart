import 'errors.dart';
import 'transport.dart';
import 'types.dart';
import 'utils.dart';

/// Server-side admin users API (requires a service-role API key).
class AdminAuthModule {
  final BackenlyTransport _transport;

  AdminAuthModule(this._transport);

  String _path([String rest = '']) =>
      '/api/v1/${_transport.projectId}/auth/admin/users$rest';

  Future<Map<String, dynamic>> _call(
    String path, {
    String method = 'GET',
    Object? jsonBody,
  }) async {
    final resp = await _transport.requestJson(
      path,
      method: method,
      jsonBody: jsonBody,
    );
    final result = unwrapResult(resp);
    return result is Map<String, dynamic> ? result : <String, dynamic>{};
  }

  Future<AdminUser> createUser({
    required String email,
    String? password,
    String? name,
    String? role,
    bool? emailVerified,
    bool? blocked,
    Map<String, dynamic>? metadata,
  }) async {
    final payload = <String, dynamic>{
      'email': email,
      if (password != null) 'password': password,
      if (name != null) 'name': name,
      if (role != null) 'role': role,
      if (emailVerified != null) 'emailVerified': emailVerified,
      if (blocked != null) 'blocked': blocked,
      if (metadata != null) 'metadata': metadata,
    };
    final data = await _call(_path(), method: 'POST', jsonBody: payload);
    return AdminUser.fromJson(
      (data['user'] as Map<String, dynamic>?) ?? const {},
    );
  }

  Future<AdminUserList> listUsers({
    int? page,
    int? perPage,
    String? email,
  }) async {
    final query = Uri(
      queryParameters: {
        if (page != null) 'page': page.toString(),
        if (perPage != null) 'perPage': perPage.toString(),
        if (email != null && email.isNotEmpty) 'email': email,
      },
    ).query;
    final data = await _call(_path(query.isEmpty ? '' : '?$query'));
    return AdminUserList.fromJson(data);
  }

  Future<AdminUser> getUser(String userId) async {
    final data = await _call(_path('/${pathSegment(userId, 'A user id')}'));
    return AdminUser.fromJson(
      (data['user'] as Map<String, dynamic>?) ?? const {},
    );
  }

  Future<AdminUser> updateUser(
    String userId, {
    String? email,
    String? password,
    String? name,
    String? role,
    bool? emailVerified,
    bool? blocked,
    Map<String, dynamic>? metadata,
  }) async {
    final payload = <String, dynamic>{
      if (email != null) 'email': email,
      if (password != null) 'password': password,
      if (name != null) 'name': name,
      if (role != null) 'role': role,
      if (emailVerified != null) 'emailVerified': emailVerified,
      if (blocked != null) 'blocked': blocked,
      if (metadata != null) 'metadata': metadata,
    };
    final data = await _call(
      _path('/${pathSegment(userId, 'A user id')}'),
      method: 'PATCH',
      jsonBody: payload,
    );
    return AdminUser.fromJson(
      (data['user'] as Map<String, dynamic>?) ?? const {},
    );
  }

  Future<Map<String, dynamic>> deleteUser(String userId) => _call(
        _path('/${pathSegment(userId, 'A user id')}'),
        method: 'DELETE',
      );

  Future<List<EndUserSession>> listSessions(String userId) async {
    final data = await _call(
      _path('/${pathSegment(userId, 'A user id')}/sessions'),
    );
    return ((data['sessions'] as List<dynamic>?) ?? const [])
        .map((e) => EndUserSession.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<int> revokeSessions(String userId) async {
    final data = await _call(
      _path('/${pathSegment(userId, 'A user id')}/sessions'),
      method: 'DELETE',
    );
    return (data['revoked'] as num?)?.toInt() ?? 0;
  }
}
