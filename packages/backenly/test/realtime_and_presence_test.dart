import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:backenly/src/errors.dart';
import 'package:backenly/src/presence.dart';
import 'package:backenly/src/realtime.dart';
import 'package:backenly/src/transport.dart';
import 'package:backenly/src/types.dart';
import 'package:test/test.dart';

void main() {
  group('RealtimeModule & PresenceModule (local HttpServer SSE)', () {
    late HttpServer server;
    late String baseUrl;
    late List<String> sseUrls;
    late List<Map<String, dynamic>> presencePosts;
    late List<String> presenceDeletes;
    var ticketCount = 0;
    var sendFatal = false;
    var refusePresence403 = false;

    setUp(() async {
      sseUrls = [];
      presencePosts = [];
      presenceDeletes = [];
      ticketCount = 0;
      sendFatal = false;
      refusePresence403 = false;

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}';

      server.listen((req) async {
        final path = req.uri.path;
        if (path == '/api/v1/p1/realtime/ticket' && req.method == 'POST') {
          ticketCount++;
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'ticket': 'tkt_$ticketCount'}));
          await req.response.close();
          return;
        }

        if (path == '/api/v1/p1/realtime' && req.method == 'GET') {
          sseUrls.add(req.uri.toString());
          req.response
            ..statusCode = 200
            ..headers.set('Content-Type', 'text/event-stream')
            ..headers.set('Cache-Control', 'no-cache')
            ..bufferOutput = false;

          if (sendFatal) {
            req.response.write(
              'data: ${jsonEncode({'type': 'error', 'code': 'PLAN_LIMIT_EXCEEDED', 'message': 'Plan limit reached'})}\n\n',
            );
            await req.response.flush();
            await req.response.close();
            return;
          }

          final frames = [
            {'type': 'connected', 'projectId': 'p1', 'channel': 'c1'},
            {'type': 'insert', 'table': 'messages', 'data': {'id': 'm1', 'text': 'hi'}},
            {'type': 'broadcast', 'channel': 'typing', 'payload': {'userId': 'u1'}},
            {'type': 'presence', 'event': 'join', 'userId': 'u1', 'metadata': {'name': 'Ada'}},
          ];
          for (final f in frames) {
            req.response.write('data: ${jsonEncode(f)}\n\n');
            await req.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
          await req.response.close();
          return;
        }

        if (path == '/api/v1/p1/presence' && req.method == 'GET') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'users': [
                {'userId': 'u1', 'metadata': {'name': 'Ada'}, 'joinedAt': '2026-12-27', 'lastSeen': '2026-12-27'},
              ],
            }));
          await req.response.close();
          return;
        }

        if (path == '/api/v1/p1/presence' && req.method == 'POST') {
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, dynamic>;
          if (refusePresence403) {
            req.response
              ..statusCode = 403
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'error': {'code': 'PRESENCE_IDENTITY_MISMATCH', 'message': 'denied'}}));
            await req.response.close();
            return;
          }
          presencePosts.add(body);
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write('{"ok":true}');
          await req.response.close();
          return;
        }

        if (path == '/api/v1/p1/presence' && req.method == 'DELETE') {
          presenceDeletes.add(req.uri.toString());
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write('{"ok":true}');
          await req.response.close();
          return;
        }

        req.response.statusCode = 404;
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('SSE ticket, table filter upgrade, broadcast, and presence stream', () async {
      final transport = BackenlyTransport(projectId: 'p1', apiUrl: baseUrl, apiKey: 'k1');
      final realtime = RealtimeModule(transport);
      final gotInsert = Completer<DBChangeEvent>();
      final gotBroadcast = Completer<Map<String, dynamic>>();

      final unsubDb = realtime.subscribe('messages', (evt) {
        if (evt is DBChangeEvent && !gotInsert.isCompleted) {
          gotInsert.complete(evt);
        }
      });

      final insertEvt = await gotInsert.future.timeout(const Duration(seconds: 3));
      expect(insertEvt.data?['id'], 'm1');
      expect(sseUrls.first, contains('table=messages'));
      expect(sseUrls.first, contains('ticket=tkt_1'));

      final unsubBc = realtime.onBroadcast('typing', (payload, _) {
        if (!gotBroadcast.isCompleted) gotBroadcast.complete(payload);
      });

      final bc = await gotBroadcast.future.timeout(const Duration(seconds: 3));
      expect(bc['userId'], 'u1');
      expect(sseUrls.last.contains('table=messages'), isFalse);

      await unsubDb();
      await unsubBc();
      await realtime.close();
      transport.close();
    });

    test('fatal error frame permanently stops reconnecting', () async {
      sendFatal = true;
      final transport = BackenlyTransport(projectId: 'p1', apiUrl: baseUrl, apiKey: 'k1');
      final realtime = RealtimeModule(transport);
      final gotError = Completer<StreamErrorEvent>();

      realtime.onStatus((evt) {
        if (evt is StreamErrorEvent && !gotError.isCompleted) {
          gotError.complete(evt);
        }
      });

      final unsub = realtime.subscribe('messages', (_) {});
      final err = await gotError.future.timeout(const Duration(seconds: 3));
      expect(err.code, 'PLAN_LIMIT_EXCEEDED');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(realtime.isFatal, isTrue);
      expect(sseUrls.length, 1);

      await unsub();
      await realtime.close();
      transport.close();
    });

    test('presence join, heartbeat, 403 refusal shutdown, and leave', () async {
      final transport = BackenlyTransport(projectId: 'p1', apiUrl: baseUrl, apiKey: 'k1');
      final realtime = RealtimeModule(transport);
      final presence = PresenceModule(
        transport,
        realtime,
        heartbeatInterval: const Duration(milliseconds: 40),
      );

      await presence.join('u1', {'name': 'Ada'});
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(presencePosts.length, greaterThanOrEqualTo(2));

      await presence.update({'status': 'online'});
      expect((presencePosts.last['metadata'] as Map)['status'], 'online');

      final online = await presence.list();
      expect(online.first.userId, 'u1');

      refusePresence403 = true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(presence.currentUserId, isNull);

      await expectLater(
        presence.join('u2'),
        throwsA(isA<BackenlyError>().having((e) => e.status, 'status', 403)),
      );

      refusePresence403 = false;
      await presence.join('u1');
      await presence.leave();
      expect(presenceDeletes.any((u) => u.contains('userId=u1')), isTrue);

      await realtime.close();
      transport.close();
    });
  });
}
