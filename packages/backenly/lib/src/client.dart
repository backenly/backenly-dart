import 'dart:convert';

import 'package:http/http.dart' as http;

import 'auth.dart';
import 'database.dart';
import 'errors.dart';
import 'presence.dart';
import 'realtime.dart';
import 'storage.dart';
import 'token_storage.dart';
import 'transport.dart';
import 'types.dart';
import 'utils.dart';

/// Official Backenly Dart client.
class BackenlyClient {
  final BackenlyTransport _transport;
  final Map<String, TableClient> _tableCache = {};

  late final AuthModule auth = AuthModule(_transport);
  late final StorageModule storage = StorageModule(_transport);
  late final RealtimeModule realtime = RealtimeModule(_transport);
  late final PresenceModule presence = PresenceModule(_transport, realtime);

  BackenlyClient({
    required String projectId,
    String? apiKey,
    String apiUrl = 'https://backenly.com',
    TokenStorage? tokenStorage,
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 30),
  }) : _transport = BackenlyTransport(
          projectId: projectId,
          apiUrl: apiUrl.endsWith('/')
              ? apiUrl.substring(0, apiUrl.length - 1)
              : apiUrl,
          apiKey: apiKey,
          tokenStorage: tokenStorage,
          httpClient: httpClient,
          timeout: timeout,
        ) {
    if (projectId.isEmpty) {
      throw ArgumentError.value(projectId, 'projectId', 'projectId is required');
    }
  }

  String get projectId => _transport.projectId;
  String get apiUrl => _transport.apiUrl;
  String? get apiKey => _transport.apiKey;
  String? get userToken => _transport.userToken;

  Future<String> ensureApiKey() => _transport.ensureApiKey();
  Future<void> setUserToken(String? token) => _transport.setUserToken(token);
  Future<String?> loadUserToken() => _transport.loadUserToken();

  /// Return a [TableClient] for [name].
  TableClient table(String name) => _tableCache.putIfAbsent(
        name,
        () => TableClient(
          _transport,
          name,
          subscribeFn: realtime.subscribe,
        ),
      );

  /// Alias for `table(name).query()` supporting fluent queries.
  QueryBuilder from(String table) => QueryBuilder(_transport, table);

  /// Fire an ephemeral broadcast event to all connected clients.
  Future<void> broadcast(
    String channel, [
    Map<String, dynamic> payload = const {},
  ]) async {
    await _transport.requestJson(
      '/api/v1/$projectId/broadcast',
      method: 'POST',
      jsonBody: {'channel': channel, 'payload': payload},
    );
  }

  /// Subscribe to ephemeral broadcast events on [channel].
  Unsubscribe onBroadcast(
    String channel,
    void Function(Map<String, dynamic> payload, BroadcastEvent event) callback,
  ) =>
      realtime.onBroadcast(channel, callback);

  /// Stream of ephemeral broadcast events on [channel].
  Stream<BroadcastEvent> broadcastStream(String channel) =>
      realtime.broadcastStream(channel);

  /// Call a project PostgreSQL function by name.
  Future<Object?> rpc(
    String fn, {
    Map<String, dynamic> args = const {},
    bool get = false,
  }) async {
    final base = '/api/v1/$projectId/rpc/${Uri.encodeComponent(fn)}';
    late final http.Response resp;
    try {
      if (get) {
        final query = Uri(
          queryParameters: args.map(
            (k, v) => MapEntry(k, v is String ? v : jsonEncode(v)),
          ),
        ).query;
        resp = await _transport.rawRequest(
          query.isEmpty ? base : '$base?$query',
          method: 'GET',
        );
      } else {
        resp = await _transport.rawRequest(
          base,
          method: 'POST',
          body: jsonEncode(args),
        );
      }
    } catch (err) {
      if (err is BackenlyError) rethrow;
      throw normalizeError(err);
    }

    final body = resp.body.isEmpty ? null : (parseJsonSafe(resp.body) ?? resp.body);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      final b = body is Map ? body : const <Object?, Object?>{};
      final errField = b['error'];
      final message = (b['message'] as String?) ??
          (errField is String
              ? errField
              : (errField is Map ? errField['message'] as String? : null)) ??
          'rpc("$fn") failed with status ${resp.statusCode}';
      final code = (b['code'] as String?) ??
          (errField is Map ? errField['code'] as String? : null);
      final details = <String, dynamic>{
        if (b['details'] != null) 'details': b['details'],
        if (b['hint'] != null) 'hint': b['hint'],
      };
      throw BackenlyError(
        message,
        code: code,
        status: resp.statusCode,
        details: details.isEmpty ? null : details,
      );
    }

    return body;
  }

  /// Leave presence, close realtime SSE streams, and release HTTP resources.
  Future<void> close() async {
    await presence.leave();
    await realtime.close();
    _transport.close();
  }
}

/// Convenience factory matching `@backenly/sdk`.
BackenlyClient createClient({
  required String projectId,
  String? apiKey,
  String apiUrl = 'https://backenly.com',
  TokenStorage? tokenStorage,
  http.Client? httpClient,
  Duration timeout = const Duration(seconds: 30),
}) =>
    BackenlyClient(
      projectId: projectId,
      apiKey: apiKey,
      apiUrl: apiUrl,
      tokenStorage: tokenStorage,
      httpClient: httpClient,
      timeout: timeout,
    );
