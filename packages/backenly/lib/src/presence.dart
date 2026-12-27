import 'dart:async';
import 'dart:convert';

import 'errors.dart';
import 'realtime.dart';
import 'transport.dart';
import 'types.dart';

const Duration defaultPresenceHeartbeat = Duration(seconds: 25);

bool _refusesIdentity(Object err) =>
    err is BackenlyError && (err.status == 401 || err.status == 403);

/// Track online users via REST heartbeats and SSE presence subscriptions.
class PresenceModule {
  final BackenlyTransport _transport;
  final RealtimeModule _realtime;
  final Duration heartbeatInterval;

  String? _userId;
  Map<String, dynamic> _metadata = {};
  Timer? _heartbeatTimer;
  int _calls = 0;
  int _sending = 0;

  PresenceModule(
    this._transport,
    this._realtime, {
    this.heartbeatInterval = defaultPresenceHeartbeat,
  });

  String? get currentUserId => _userId;

  /// Announce [userId] as online and start the periodic heartbeat.
  Future<void> join(
    String userId, [
    Map<String, dynamic> metadata = const {},
  ]) async {
    if (_userId != null && _userId != userId) {
      await leave();
    }

    final call = ++_calls;
    final running = (_userId == userId && _heartbeatTimer != null)
        ? Map<String, dynamic>.from(_metadata)
        : null;
    _userId = userId;
    _metadata = Map<String, dynamic>.from(metadata);

    await _sendForCall(call, running);
    if (_userId != userId) return;

    _heartbeatTimer ??= Timer.periodic(heartbeatInterval, (_) {
      unawaited(_beat());
    });
  }

  /// Merge [metadata] into the active presence state and announce it.
  Future<void> update(Map<String, dynamic> metadata) async {
    if (_userId == null) return;
    final call = ++_calls;
    final before = Map<String, dynamic>.from(_metadata);
    _metadata = {...before, ...metadata};
    await _sendForCall(call, before);
  }

  /// Mark the active user offline and stop heartbeats.
  Future<void> leave() async {
    final userId = _userId;
    if (userId == null) return;
    _calls++;
    _end();

    final headers = <String, String>{};
    final apiKey = _transport.apiKey;
    final userTok = await _transport.loadUserToken();
    if (apiKey != null && apiKey.isNotEmpty) {
      headers['x-api-key'] = apiKey;
    }
    if (userTok != null && userTok.isNotEmpty) {
      headers['X-User-Token'] = userTok;
    }

    try {
      await _transport.sendRawUrl(
        '${_transport.apiUrl}/api/v1/${_transport.projectId}/presence'
        '?userId=${Uri.encodeComponent(userId)}',
        method: 'DELETE',
        headers: headers,
      );
    } catch (_) {
      // Best-effort cleanup
    }
  }

  /// Return currently online users within the server TTL.
  Future<List<PresenceUser>> list() async {
    final resp = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/presence',
      method: 'GET',
    );
    if (resp is Map && resp['users'] is List) {
      return (resp['users'] as List<dynamic>)
          .map((e) => PresenceUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return const [];
  }

  /// Subscribe to live presence join / leave / update events.
  Unsubscribe subscribe(void Function(PresenceEvent event) callback) =>
      _realtime.onPresence(callback);

  /// Idiomatic Dart [Stream] of live presence events.
  Stream<PresenceEvent> stream() => _realtime.presenceStream();

  void _end() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _userId = null;
    _metadata = {};
  }

  Future<void> _sendForCall(int call, Map<String, dynamic>? before) async {
    final sent = _metadata;
    _sending++;
    try {
      await _send();
    } catch (err) {
      if (call == _calls) {
        if (_refusesIdentity(err) || before == null) {
          _end();
        } else if (identical(_metadata, sent)) {
          _metadata = before;
        }
      }
      rethrow;
    } finally {
      _sending--;
    }
  }

  Future<void> _beat() async {
    final call = _calls;
    try {
      await _send();
    } catch (err) {
      if (!_refusesIdentity(err) ||
          call != _calls ||
          _sending > 0 ||
          _userId == null) {
        return;
      }
      _end();
    }
  }

  Future<void> _send() async {
    final userId = _userId;
    if (userId == null) return;
    final metadata = Map<String, dynamic>.from(_metadata);

    String? apiKey;
    try {
      apiKey = await _transport.ensureApiKey();
    } catch (_) {
      apiKey = _transport.apiKey;
    }
    final userTok = await _transport.loadUserToken();

    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (apiKey != null && apiKey.isNotEmpty) 'x-api-key': apiKey,
      if (userTok != null && userTok.isNotEmpty) 'X-User-Token': userTok,
    };

    final resp = await _transport.sendRawUrl(
      '${_transport.apiUrl}/api/v1/${_transport.projectId}/presence',
      method: 'POST',
      headers: headers,
      body: jsonEncode({'userId': userId, 'metadata': metadata}),
    );

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw errorFromResponse(resp.statusCode, resp.body, what: 'Presence');
    }
  }
}
