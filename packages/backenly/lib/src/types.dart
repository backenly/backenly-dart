import 'dart:async';

/// Callback signature to cancel an active subscription.
typedef Unsubscribe = FutureOr<void> Function();

/// End-user account returned by authentication endpoints.
class BackenlyUser {
  final String id;
  final String email;
  final String? name;
  final String? createdAt;

  const BackenlyUser({
    required this.id,
    required this.email,
    this.name,
    this.createdAt,
  });

  factory BackenlyUser.fromJson(Map<String, dynamic> json) => BackenlyUser(
        id: (json['id'] ?? json['userId'] ?? '') as String,
        email: (json['email'] ?? '') as String,
        name: json['name'] as String?,
        createdAt: json['createdAt'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        if (name != null) 'name': name,
        if (createdAt != null) 'createdAt': createdAt,
      };
}

/// Response returned by `signIn`, `verifyEmailCode`, `verifyMagicLink`, and `resetPassword`.
class AuthResponse {
  final String token;
  final BackenlyUser user;

  const AuthResponse({required this.token, required this.user});

  factory AuthResponse.fromJson(Map<String, dynamic> json) => AuthResponse(
        token: (json['token'] ?? '') as String,
        user: BackenlyUser.fromJson(
          (json['user'] as Map<String, dynamic>?) ?? const {},
        ),
      );
}

/// Response returned by `signUp`.
class SignUpResponse {
  final String? token;
  final BackenlyUser user;
  final bool emailVerificationRequired;
  final String? message;

  const SignUpResponse({
    required this.token,
    required this.user,
    this.emailVerificationRequired = false,
    this.message,
  });

  factory SignUpResponse.fromJson(Map<String, dynamic> json) => SignUpResponse(
        token: json['token'] as String?,
        user: BackenlyUser.fromJson(
          (json['user'] as Map<String, dynamic>?) ?? const {},
        ),
        emailVerificationRequired: json['emailVerificationRequired'] == true,
        message: json['message'] as String?,
      );
}

/// End-user account returned by server-side `AdminAuthModule`.
class AdminUser {
  final String id;
  final String email;
  final String? name;
  final String? role;
  final bool? emailVerified;
  final bool blocked;
  final String provider;
  final Map<String, dynamic> metadata;
  final String? createdAt;
  final String? updatedAt;
  final String? lastSignInAt;

  const AdminUser({
    required this.id,
    required this.email,
    this.name,
    this.role,
    this.emailVerified,
    required this.blocked,
    required this.provider,
    required this.metadata,
    this.createdAt,
    this.updatedAt,
    this.lastSignInAt,
  });

  factory AdminUser.fromJson(Map<String, dynamic> json) => AdminUser(
        id: (json['id'] ?? '') as String,
        email: (json['email'] ?? '') as String,
        name: json['name'] as String?,
        role: json['role'] as String?,
        emailVerified: json['emailVerified'] as bool?,
        blocked: json['blocked'] == true,
        provider: (json['provider'] ?? 'email') as String,
        metadata: (json['metadata'] as Map<String, dynamic>?) ?? const {},
        createdAt: json['createdAt'] as String?,
        updatedAt: json['updatedAt'] as String?,
        lastSignInAt: json['lastSignInAt'] as String?,
      );
}

/// Paginated list of users returned by `AdminAuthModule.listUsers`.
class AdminUserList {
  final List<AdminUser> users;
  final int page;
  final int perPage;
  final int total;

  const AdminUserList({
    required this.users,
    required this.page,
    required this.perPage,
    required this.total,
  });

  factory AdminUserList.fromJson(Map<String, dynamic> json) => AdminUserList(
        users: ((json['users'] as List<dynamic>?) ?? const [])
            .map((e) => AdminUser.fromJson(e as Map<String, dynamic>))
            .toList(),
        page: (json['page'] as num?)?.toInt() ?? 1,
        perPage: (json['perPage'] as num?)?.toInt() ?? 0,
        total: (json['total'] as num?)?.toInt() ?? 0,
      );
}

/// Active end-user session metadata.
class EndUserSession {
  final String id;
  final String createdAt;
  final String authTime;
  final List<Map<String, dynamic>> amr;
  final String? refreshedAt;
  final String notAfter;
  final String? userAgent;
  final String? ip;
  final bool? current;

  const EndUserSession({
    required this.id,
    required this.createdAt,
    required this.authTime,
    required this.amr,
    this.refreshedAt,
    required this.notAfter,
    this.userAgent,
    this.ip,
    this.current,
  });

  factory EndUserSession.fromJson(Map<String, dynamic> json) => EndUserSession(
        id: (json['id'] ?? '') as String,
        createdAt: (json['createdAt'] ?? '') as String,
        authTime: (json['authTime'] ?? '') as String,
        amr: ((json['amr'] as List<dynamic>?) ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map<Object?, Object?>))
            .toList(),
        refreshedAt: json['refreshedAt'] as String?,
        notAfter: (json['notAfter'] ?? '') as String,
        userAgent: json['userAgent'] as String?,
        ip: json['ip'] as String?,
        current: json['current'] as bool?,
      );
}

/// Paginated page of rows returned by `TableClient.page`.
class TablePage<T> {
  final List<T> data;
  final int total;
  final bool hasMore;
  final int limit;
  final int? page;
  final String? nextCursor;

  const TablePage({
    required this.data,
    required this.total,
    required this.hasMore,
    required this.limit,
    this.page,
    this.nextCursor,
  });
}

/// Result returned after uploading a file to storage.
class StorageUploadResponse {
  final String url;
  final String path;
  final int size;
  final String id;
  final String? name;
  final String? contentType;

  const StorageUploadResponse({
    required this.url,
    required this.path,
    required this.size,
    required this.id,
    this.name,
    this.contentType,
  });
}

/// Signed download URL metadata.
class SignedUrl {
  final String fileId;
  final String path;
  final String signedUrl;
  final String? expiresAt;

  const SignedUrl({
    required this.fileId,
    required this.path,
    required this.signedUrl,
    this.expiresAt,
  });
}

/// Presigned upload descriptor returned by `StorageModule.createSignedUploadUrl`.
class SignedUpload {
  final String uploadUrl;
  final String fileId;
  final String expiresAt;
  final String method;
  final int maxBytes;
  final String name;
  final Map<String, String>? headers;
  final Map<String, String>? fields;

  const SignedUpload({
    required this.uploadUrl,
    required this.fileId,
    required this.expiresAt,
    required this.method,
    required this.maxBytes,
    required this.name,
    this.headers,
    this.fields,
  });

  factory SignedUpload.fromJson(Map<String, dynamic> json) => SignedUpload(
        uploadUrl: (json['uploadUrl'] ?? '') as String,
        fileId: (json['fileId'] ?? '') as String,
        expiresAt: (json['expiresAt'] ?? '') as String,
        method: (json['method'] ?? 'PUT') as String,
        maxBytes: (json['maxBytes'] as num?)?.toInt() ?? 0,
        name: (json['name'] ?? '') as String,
        headers: (json['headers'] as Map<String, dynamic>?)
            ?.map((k, v) => MapEntry(k, v.toString())),
        fields: (json['fields'] as Map<String, dynamic>?)
            ?.map((k, v) => MapEntry(k, v.toString())),
      );
}

/// Online user entry returned by `PresenceModule.list`.
class PresenceUser {
  final String userId;
  final Map<String, dynamic> metadata;
  final String joinedAt;
  final String lastSeen;

  const PresenceUser({
    required this.userId,
    required this.metadata,
    required this.joinedAt,
    required this.lastSeen,
  });

  factory PresenceUser.fromJson(Map<String, dynamic> json) => PresenceUser(
        userId: (json['userId'] ?? '') as String,
        metadata: (json['metadata'] as Map<String, dynamic>?) ?? const {},
        joinedAt: (json['joinedAt'] ?? '') as String,
        lastSeen: (json['lastSeen'] ?? '') as String,
      );
}

/// Base class for all events emitted on the Backenly realtime SSE stream.
sealed class RealtimeEvent {
  String get type;
  const RealtimeEvent();

  factory RealtimeEvent.fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String? ?? '';
    switch (type) {
      case 'insert':
      case 'update':
      case 'delete':
        return DBChangeEvent(
          type: type,
          table: (json['table'] ?? '') as String,
          data: json['data'] as Map<String, dynamic>?,
          old: json['old'] as Map<String, dynamic>?,
          truncated: json['truncated'] == true,
          oldTruncated: json['oldTruncated'] == true,
          timestamp: (json['timestamp'] as num?)?.toInt(),
        );
      case 'connected':
        return ConnectedEvent(
          projectId: (json['projectId'] ?? '') as String,
          channel: (json['channel'] ?? '') as String,
          timestamp: (json['timestamp'] as num?)?.toInt(),
        );
      case 'error':
        return StreamErrorEvent(
          message: (json['message'] ?? '') as String,
          code: json['code'] as String?,
          timestamp: (json['timestamp'] as num?)?.toInt(),
        );
      case 'presence':
        return PresenceEvent(
          event: (json['event'] ?? '') as String,
          userId: (json['userId'] ?? '') as String,
          metadata: json['metadata'] as Map<String, dynamic>?,
          timestamp: (json['timestamp'] as num?)?.toInt(),
        );
      case 'broadcast':
        return BroadcastEvent(
          channel: (json['channel'] ?? '') as String,
          payload: (json['payload'] as Map<String, dynamic>?) ?? const {},
          timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
        );
      default:
        return StreamErrorEvent(message: 'Unknown event type: $type');
    }
  }
}

final class DBChangeEvent extends RealtimeEvent {
  @override
  final String type;
  final String table;
  final Map<String, dynamic>? data;
  final Map<String, dynamic>? old;
  final bool truncated;
  final bool oldTruncated;
  final int? timestamp;

  const DBChangeEvent({
    required this.type,
    required this.table,
    this.data,
    this.old,
    this.truncated = false,
    this.oldTruncated = false,
    this.timestamp,
  });
}

final class ConnectedEvent extends RealtimeEvent {
  @override
  String get type => 'connected';
  final String projectId;
  final String channel;
  final int? timestamp;

  const ConnectedEvent({
    required this.projectId,
    required this.channel,
    this.timestamp,
  });
}

final class StreamErrorEvent extends RealtimeEvent {
  @override
  String get type => 'error';
  final String message;
  final String? code;
  final int? timestamp;

  const StreamErrorEvent({
    required this.message,
    this.code,
    this.timestamp,
  });
}

final class PresenceEvent extends RealtimeEvent {
  @override
  String get type => 'presence';
  final String event;
  final String userId;
  final Map<String, dynamic>? metadata;
  final int? timestamp;

  const PresenceEvent({
    required this.event,
    required this.userId,
    this.metadata,
    this.timestamp,
  });
}

final class BroadcastEvent extends RealtimeEvent {
  @override
  String get type => 'broadcast';
  final String channel;
  final Map<String, dynamic> payload;
  final int timestamp;

  const BroadcastEvent({
    required this.channel,
    required this.payload,
    required this.timestamp,
  });
}
