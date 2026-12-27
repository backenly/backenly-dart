import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'transport.dart';
import 'types.dart';
import 'utils.dart';

class _DbSub {
  final String table;
  final void Function(RealtimeEvent event) callback;

  _DbSub(this.table, this.callback);
}

class _BroadcastSub {
  final String channel;
  final void Function(Map<String, dynamic> payload, BroadcastEvent event) callback;

  _BroadcastSub(this.channel, this.callback);
}

/// Shared SSE stream manager routing DB changes, presence, and broadcast events.
class RealtimeModule {
  final BackenlyTransport _transport;

  final List<_DbSub> _dbSubs = [];
  final List<void Function(PresenceEvent event)> _presenceSubs = [];
  final List<_BroadcastSub> _broadcastSubs = [];
  final List<void Function(RealtimeEvent event)> _statusSubs = [];

  ConnectedEvent? _connectedFrame;
  String? _currentFilter;
  int _generation = 0;
  int _reconnectAttempt = 0;
  bool _fatal = false;
  bool _closed = false;

  bool _loopRunning = false;
  Timer? _reconnectTimer;
  Completer<void>? _wakeupCompleter;
  Completer<void>? _activeStreamDone;
  StreamSubscription<String>? _activeLineSub;

  RealtimeModule(this._transport);

  bool get isFatal => _fatal;

  bool get _hasSubscribers =>
      _dbSubs.isNotEmpty || _presenceSubs.isNotEmpty || _broadcastSubs.isNotEmpty;

  /// Subscribe to INSERT / UPDATE / DELETE (plus stream status) events on [table] or `'*'`.
  Unsubscribe subscribe(
    String table,
    void Function(RealtimeEvent event) callback,
  ) {
    final entry = _DbSub(table, callback);
    _closed = false;
    _dbSubs.add(entry);
    _ensureConnection();

    return () {
      _dbSubs.remove(entry);
      _maybeDisconnect();
    };
  }

  /// Idiomatic Dart [Stream] of DB change events for [table] (or `'*'`).
  Stream<RealtimeEvent> tableStream(String table) {
    late StreamController<RealtimeEvent> controller;
    Unsubscribe? unsub;
    controller = StreamController<RealtimeEvent>.broadcast(
      onListen: () {
        unsub = subscribe(table, (evt) {
          if (!controller.isClosed) controller.add(evt);
        });
      },
      onCancel: () {
        unsub?.call();
        unsub = null;
      },
    );
    return controller.stream;
  }

  /// Subscribe to live presence join / leave / update events.
  Unsubscribe onPresence(void Function(PresenceEvent event) callback) {
    _closed = false;
    _presenceSubs.add(callback);
    _ensureConnection();

    return () {
      _presenceSubs.remove(callback);
      _maybeDisconnect();
    };
  }

  /// Idiomatic Dart [Stream] of live presence events.
  Stream<PresenceEvent> presenceStream() {
    late StreamController<PresenceEvent> controller;
    Unsubscribe? unsub;
    controller = StreamController<PresenceEvent>.broadcast(
      onListen: () {
        unsub = onPresence((evt) {
          if (!controller.isClosed) controller.add(evt);
        });
      },
      onCancel: () {
        unsub?.call();
        unsub = null;
      },
    );
    return controller.stream;
  }

  /// Subscribe to ephemeral broadcast events on [channel].
  Unsubscribe onBroadcast(
    String channel,
    void Function(Map<String, dynamic> payload, BroadcastEvent event) callback,
  ) {
    final entry = _BroadcastSub(channel, callback);
    _closed = false;
    _broadcastSubs.add(entry);
    _ensureConnection();

    return () {
      _broadcastSubs.remove(entry);
      _maybeDisconnect();
    };
  }

  /// Idiomatic Dart [Stream] of broadcast events on [channel].
  Stream<BroadcastEvent> broadcastStream(String channel) {
    late StreamController<BroadcastEvent> controller;
    Unsubscribe? unsub;
    controller = StreamController<BroadcastEvent>.broadcast(
      onListen: () {
        unsub = onBroadcast(channel, (_, evt) {
          if (!controller.isClosed) controller.add(evt);
        });
      },
      onCancel: () {
        unsub?.call();
        unsub = null;
      },
    );
    return controller.stream;
  }

  /// Listen to stream-level `connected` and `error` frames.
  Unsubscribe onStatus(void Function(RealtimeEvent event) callback) {
    _statusSubs.add(callback);
    final frame = _connectedFrame;
    if (frame != null) {
      scheduleMicrotask(() {
        if (_statusSubs.contains(callback) && _connectedFrame == frame) {
          callback(frame);
        }
      });
    }
    return () {
      _statusSubs.remove(callback);
    };
  }

  /// Close the active SSE connection and clear all subscribers.
  Future<void> close() async {
    _closed = true;
    _dbSubs.clear();
    _presenceSubs.clear();
    _broadcastSubs.clear();
    _generation++;
    _connectedFrame = null;
    _currentFilter = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _wake();
    await _closeActiveStream();
  }

  String? _computeFilter() => computeRealtimeFilter(
        _dbSubs.map((s) => s.table),
        hasPresenceSubs: _presenceSubs.isNotEmpty,
        hasBroadcastSubs: _broadcastSubs.isNotEmpty,
      );

  Future<void> _closeActiveStream() async {
    final done = _activeStreamDone;
    _activeStreamDone = null;
    if (done != null && !done.isCompleted) {
      done.complete();
    }
    final sub = _activeLineSub;
    _activeLineSub = null;
    if (sub != null) {
      await sub.cancel();
    }
  }

  void _wake() {
    final c = _wakeupCompleter;
    if (c != null && !c.isCompleted) {
      c.complete();
    }
  }

  void _ensureConnection() {
    if (_fatal || _closed || !_hasSubscribers) return;

    final needed = _computeFilter();
    if (_loopRunning) {
      if (needed != _currentFilter) {
        _currentFilter = needed;
        _generation++;
        _connectedFrame = null;
        _reconnectTimer?.cancel();
        _reconnectTimer = null;
        _wake();
        unawaited(_closeActiveStream());
      }
      return;
    }

    _currentFilter = needed;
    _generation++;
    _loopRunning = true;
    unawaited(_runLoop());
  }

  void _maybeDisconnect() {
    if (!_hasSubscribers) {
      _generation++;
      _connectedFrame = null;
      _currentFilter = null;
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
      _wake();
      unawaited(_closeActiveStream());
      return;
    }

    final needed = _computeFilter();
    if (needed != _currentFilter) {
      _currentFilter = needed;
      _generation++;
      _connectedFrame = null;
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
      _wake();
      unawaited(_closeActiveStream());
    }
  }

  Future<String?> _mintTicket() async {
    final apiKey = _transport.apiKey;
    if (apiKey == null || apiKey.isEmpty) return null;

    final headers = <String, String>{
      'x-api-key': apiKey,
      'Content-Type': 'application/json',
    };
    final userTok = await _transport.loadUserToken();
    if (userTok != null && userTok.isNotEmpty) {
      headers['X-User-Token'] = userTok;
    }

    try {
      final resp = await _transport.sendRawUrl(
        '${_transport.apiUrl}/api/v1/${_transport.projectId}/realtime/ticket',
        method: 'POST',
        headers: headers,
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final parsed = parseJsonSafe(resp.body);
      if (parsed is Map && parsed['ticket'] is String) {
        final ticket = parsed['ticket'] as String;
        return ticket.isEmpty ? null : ticket;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<http.Request> _buildSseRequest(
    String? tableFilter,
    String? ticket,
  ) async {
    final params = <String, String>{};
    if (tableFilter != null && tableFilter.isNotEmpty) {
      params['table'] = tableFilter;
    }
    final headers = <String, String>{
      'Accept': 'text/event-stream',
      'Cache-Control': 'no-cache',
    };

    if (ticket != null && ticket.isNotEmpty) {
      params['ticket'] = ticket;
    } else {
      final apiKey = _transport.apiKey;
      final userTok = await _transport.loadUserToken();
      if (apiKey != null && apiKey.isNotEmpty) {
        headers['x-api-key'] = apiKey;
      }
      if (userTok != null && userTok.isNotEmpty) {
        headers['X-User-Token'] = userTok;
      }
    }

    final uri = Uri.parse(
      '${_transport.apiUrl}/api/v1/${_transport.projectId}/realtime',
    ).replace(queryParameters: params.isEmpty ? null : params);

    final req = http.Request('GET', uri);
    req.headers.addAll(headers);
    return req;
  }

  Future<void> _waitBackoff() async {
    final delay = sseBackoffDuration(_reconnectAttempt);
    _reconnectAttempt++;
    final completer = Completer<void>();
    _wakeupCompleter = completer;
    _reconnectTimer = Timer(delay, () {
      if (!completer.isCompleted) completer.complete();
    });
    await completer.future;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _wakeupCompleter = null;
  }

  Future<void> _runLoop() async {
    try {
      while (!_fatal && !_closed && _hasSubscribers) {
        final gen = _generation;
        final tableFilter = _currentFilter;

        try {
          if (_transport.apiKey == null || _transport.apiKey!.isEmpty) {
            await _transport.ensureApiKey();
          }
        } catch (_) {
          await _waitBackoff();
          continue;
        }

        final ticket = await _mintTicket();
        if (_fatal || _closed || !_hasSubscribers) break;
        if (gen != _generation) continue;

        final req = await _buildSseRequest(tableFilter, ticket);
        try {
          final streamed = await _transport.sendStream(req);
          if (gen != _generation || _closed || _fatal) {
            await streamed.stream.drain<void>().catchError((_) {});
            continue;
          }

          if (streamed.statusCode >= 400) {
            await streamed.stream.drain<void>().catchError((_) {});
            await _waitBackoff();
            continue;
          }

          final parser = SseEventParser();
          final done = Completer<void>();
          _activeStreamDone = done;
          final lines = streamed.stream
              .transform(utf8.decoder)
              .transform(const LineSplitter());

          _activeLineSub = lines.listen(
            (line) {
              if (gen != _generation || _closed || _fatal) return;
              final event = parser.feedLine(line);
              if (event != null) {
                _dispatch(event);
              }
            },
            onError: (_) {
              if (!done.isCompleted) done.complete();
            },
            onDone: () {
              if (!done.isCompleted) done.complete();
            },
            cancelOnError: true,
          );

          await done.future;
          await _closeActiveStream();
        } catch (_) {
          await _closeActiveStream();
        }

        if (_fatal || _closed || !_hasSubscribers) break;
        if (gen != _generation) continue;
        await _waitBackoff();
      }
    } finally {
      _loopRunning = false;
    }
  }

  void _dispatch(RealtimeEvent event) {
    if (event is ConnectedEvent) {
      _reconnectAttempt = 0;
      _connectedFrame = event;
    } else if (event is StreamErrorEvent) {
      _connectedFrame = null;
      if (isFatalStreamError(event)) {
        _fatal = true;
        _generation++;
        _wake();
        unawaited(_closeActiveStream());
      }
    }

    if (event is ConnectedEvent || event is StreamErrorEvent) {
      for (final cb in List.of(_statusSubs)) {
        try {
          cb(event);
        } catch (_) {}
      }
    }

    if (event is PresenceEvent) {
      for (final cb in List.of(_presenceSubs)) {
        try {
          cb(event);
        } catch (_) {}
      }
      return;
    }

    if (event is BroadcastEvent) {
      for (final sub in List.of(_broadcastSubs)) {
        if (sub.channel == event.channel) {
          try {
            sub.callback(event.payload, event);
          } catch (_) {}
        }
      }
      return;
    }

    final isSystem = event is ConnectedEvent || event is StreamErrorEvent;
    final table = event is DBChangeEvent ? event.table : null;
    for (final sub in List.of(_dbSubs)) {
      if (isSystem ||
          (event is DBChangeEvent &&
              (sub.table == '*' || sub.table == table))) {
        try {
          sub.callback(event);
        } catch (_) {}
      }
    }
  }
}
