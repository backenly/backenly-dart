import 'dart:convert';

import 'package:backenly/backenly.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('BackenlyClient facade', () {
    test('wires table, from, rpc, broadcast, and close cleanly', () async {
      final seen = <String>[];
      final mockClient = MockClient((req) async {
        seen.add('${req.method} ${req.url.path}?${req.url.query}');
        if (req.url.path == '/api/v1/p1/rpc/reserve_slot') {
          return http.Response(jsonEncode({'reserved': true}), 200);
        }
        if (req.url.path == '/api/v1/p1/rpc/open_slots') {
          return http.Response(jsonEncode([{'id': 's1'}]), 200);
        }
        if (req.url.path == '/api/v1/p1/rpc/fail_fn') {
          return http.Response(
            jsonEncode({'message': 'taken', 'code': 'P0001', 'hint': 'try another'}),
            400,
          );
        }
        if (req.url.path == '/api/v1/p1/broadcast') {
          return http.Response('{"ok":true}', 200);
        }
        if (req.url.path == '/api/v1/p1/database/query') {
          return http.Response(
            jsonEncode({'data': {'data': [{'id': 'r1'}], 'count': 1}}),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final client = createClient(
        projectId: 'p1',
        apiKey: 'k1',
        apiUrl: 'https://backenly.test',
        httpClient: mockClient,
      );

      expect(await client.table('posts').list(), [{'id': 'r1'}]);
      final qb = await client.from('posts').select('id').eq('published', true).execute();
      expect(qb['data'], [{'id': 'r1'}]);

      expect(await client.rpc('reserve_slot', args: {'p_slot_id': 's1'}), {'reserved': true});
      expect(await client.rpc('open_slots', args: {'day': '2026-12-27'}, get: true), [{'id': 's1'}]);
      expect(
        () => client.rpc('fail_fn'),
        throwsA(isA<BackenlyError>()
            .having((e) => e.code, 'code', 'P0001')
            .having((e) => e.hint, 'hint', 'try another')),
      );

      await client.broadcast('typing', {'userId': 'u1'});
      expect(seen.any((s) => s.startsWith('POST /api/v1/p1/broadcast')), isTrue);

      await client.close();
    });
  });
}
