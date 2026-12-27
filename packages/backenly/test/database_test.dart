import 'dart:convert';

import 'package:backenly/src/database.dart';
import 'package:backenly/src/errors.dart';
import 'package:backenly/src/transport.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('TableClient & QueryBuilder', () {
    test('CRUD, count, cursor listAll, and RESULT_TOO_LARGE', () async {
      final calls = <Map<String, dynamic>>[];

      final mockClient = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        calls.add({'path': req.url.path, 'body': body});

        if (req.url.path == '/api/v1/p1/database/query') {
          if (body['cursorColumn'] == 'id') {
            final cursor = body['cursor'];
            if (cursor == null) {
              return http.Response(
                jsonEncode({
                  'data': {'data': [{'id': '1'}, {'id': '2'}], 'count': 3},
                  'meta': {'total': 3, 'hasMore': true, 'limit': 2, 'page': 1, 'nextCursor': 'c_1'},
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'data': {'data': [{'id': '3'}], 'count': 3},
                'meta': {'total': 3, 'hasMore': false, 'limit': 2, 'page': 2, 'nextCursor': null},
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'data': {'data': [{'id': 'n1', 'title': 'Hi'}], 'count': 1}}),
            200,
          );
        }

        if (req.url.path == '/api/v1/p1/database/insert') {
          return http.Response(
            jsonEncode({'data': {'data': {'id': 'n2', ...(body['data'] as Map<String, dynamic>)}}}),
            200,
          );
        }
        if (req.url.path == '/api/v1/p1/database/update') {
          return http.Response(
            jsonEncode({'data': {'data': {'id': 'n2', ...(body['data'] as Map<String, dynamic>)}, 'updated': 1}}),
            200,
          );
        }
        if (req.url.path == '/api/v1/p1/database/delete') {
          return http.Response(jsonEncode({'data': {'success': true, 'deleted': 1}}), 200);
        }
        return http.Response('{}', 404);
      });

      final transport = BackenlyTransport(
        projectId: 'p1',
        apiUrl: 'https://backenly.test',
        apiKey: 'k1',
        httpClient: mockClient,
      );
      final posts = TableClient(transport, 'posts');

      final rows = await posts.list(where: {'published': true}, orderBy: 'createdAt', order: 'desc', include: ['author']);
      expect(rows, [{'id': 'n1', 'title': 'Hi'}]);
      expect((calls.last['body'] as Map)['include'], {'author': true});

      final created = await posts.create({'title': 'New'}) as Map<String, dynamic>;
      expect(created['id'], 'n2');

      final fetched = await posts.get('n1', include: 'comments');
      expect(fetched?['id'], 'n1');

      final updated = await posts.update('n2', {'title': 'Edited'}) as Map<String, dynamic>;
      expect(updated['title'], 'Edited');

      final deleted = await posts.delete('n2');
      expect(deleted['success'], isTrue);
      expect(await posts.count(), 1);

      final all = await posts.listAll();
      expect(all.map((r) => r['id']).toList(), ['1', '2', '3']);

      expect(
        () => posts.listAll(max: 2),
        throwsA(isA<BackenlyError>().having((e) => e.code, 'code', 'RESULT_TOO_LARGE')),
      );

      final qRes = await posts
          .query()
          .select('id, title')
          .gte('age', 18)
          .lt('age', 65)
          .inFilter('role', ['admin', 'staff'])
          .order('createdAt', ascending: false)
          .limit(10)
          .execute();
      expect(qRes['data'], [{'id': 'n1', 'title': 'Hi'}]);
      final qBody = calls.last['body'] as Map<String, dynamic>;
      expect(qBody['select'], ['id', 'title']);
      expect(qBody['where'], {
        'age': {'gte': 18, 'lt': 65},
        'role': {'in': ['admin', 'staff']},
      });
    });
  });
}
