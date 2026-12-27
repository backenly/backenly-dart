import 'dart:convert';

import 'package:backenly/src/errors.dart';
import 'package:backenly/src/types.dart';
import 'package:backenly/src/utils.dart';
import 'package:test/test.dart';

void main() {
  group('errors & pathSegment', () {
    test('pathSegment encodes slashes and rejects empty/dot segments', () {
      expect(pathSegment('a/b', 'id'), equals('a%2Fb'));
      for (final bad in ['', '.', '..', 123, null]) {
        expect(
          () => pathSegment(bad, 'id'),
          throwsA(isA<BackenlyError>().having((e) => e.code, 'code', 'INVALID_ID')),
        );
      }
    });

    test('errorFromResponse parses structured and legacy bodies', () {
      final structured = errorFromResponse(
        401,
        jsonEncode({
          'error': {
            'code': 'USER_TOKEN_EXPIRED',
            'message': 'expired',
            'details': {'hint': 'Sign in again'},
          },
        }),
      );
      expect(structured.code, 'USER_TOKEN_EXPIRED');
      expect(structured.status, 401);
      expect(structured.hint, 'Sign in again');

      final legacy = errorFromResponse(500, '{"error":"boom"}');
      expect(legacy.message, 'boom');
      expect(legacy.status, 500);
    });
  });

  group('where builder & utils', () {
    test('merges per-column operators and rejects conflicts or NaN', () {
      final where = buildWhereClause([
        const QueryFilter('age', 'gte', 18),
        const QueryFilter('age', 'lt', 65),
        const QueryFilter('name', 'ilike', 'ada'),
        const QueryFilter('role', 'in', ['admin', 'staff']),
        const QueryFilter('deletedAt', 'isNull', null),
      ]);

      expect(where, {
        'age': {'gte': 18, 'lt': 65},
        'name': {'contains': 'ada', 'mode': 'insensitive'},
        'role': {'in': ['admin', 'staff']},
        'deletedAt': null,
      });

      expect(
        () => buildWhereClause(const [
          QueryFilter('x', 'eq', 1),
          QueryFilter('x', 'gt', 0),
        ]),
        throwsA(isA<BackenlyError>()),
      );

      expect(
        () => buildWhereClause(const [
          QueryFilter('x', 'gt', 1),
          QueryFilter('x', 'gt', 2),
        ]),
        throwsA(isA<BackenlyError>()),
      );

      expect(
        () => buildWhereClause(const [QueryFilter('x', 'eq', double.nan)]),
        throwsA(isA<BackenlyError>()),
      );
    });

    test('SSE parser and realtime filter helpers', () {
      final parser = SseEventParser();
      expect(parser.feedLine(': keepalive'), isNull);
      expect(parser.feedLine('data: {"type":"connected","projectId":"p1","channel":"c1"}'), isNull);
      final evt = parser.feedLine('');
      expect(evt, isA<ConnectedEvent>());

      expect(
        computeRealtimeFilter(['messages'], hasPresenceSubs: false, hasBroadcastSubs: false),
        'messages',
      );
      expect(
        computeRealtimeFilter(['messages'], hasPresenceSubs: true, hasBroadcastSubs: false),
        isNull,
      );
      expect(
        computeRealtimeFilter(['*'], hasPresenceSubs: false, hasBroadcastSubs: false),
        isNull,
      );
    });
  });
}
