import 'dart:convert';
import 'dart:math';

import 'errors.dart';
import 'types.dart';

const int listAllPageSize = 1000;
const int listAllMaxRows = 10000;

const Set<String> fatalStreamCodes = {
  'PLAN_LIMIT_EXCEEDED',
  'INVALID_PROJECT',
  'PROJECT_PAUSED',
  'PROJECT_DELETED',
  'PROJECT_LOCKED',
  'REALTIME_NOT_AVAILABLE',
};

final RegExp _fatalMsgRe = RegExp(
  r'reached its limit|api key|unauthor',
  caseSensitive: false,
);

const Map<String, String> _operatorMethods = {
  'in': 'inFilter()',
  'gt': 'gt()',
  'gte': 'gte()',
  'lt': 'lt()',
  'lte': 'lte()',
  'not': 'neq() or isNotNull()',
  'contains': 'like() or ilike()',
};

/// Filter entry accumulated by [QueryBuilder].
class QueryFilter {
  final String column;
  final String operator;
  final Object? value;

  const QueryFilter(this.column, this.operator, this.value);
}

/// Normalize a relation `include` value (`String`, `List<String>`, or `Map`).
Map<String, dynamic>? normalizeInclude(Object? include) {
  if (include == null) return null;
  if (include is String) {
    return include.isEmpty ? null : <String, dynamic>{include: true};
  }
  if (include is List) {
    final spec = <String, dynamic>{};
    for (final item in include) {
      if (item is String && item.isNotEmpty) {
        spec[item] = true;
      }
    }
    return spec.isEmpty ? null : spec;
  }
  if (include is Map) {
    if (include.isEmpty) return null;
    return include.map((k, v) => MapEntry(k.toString(), v));
  }
  return null;
}

void _ensureJsonSendable(String column, Object? value) {
  if (value is double && (value.isNaN || value.isInfinite)) {
    throw BackenlyError(
      'The filter on "$column" has a value JSON cannot send as it is ($value).',
      code: 'VALIDATION_ERROR',
    );
  }
  if (value is List) {
    for (final item in value) {
      _ensureJsonSendable(column, item);
    }
    return;
  }
  if (value is Map) {
    for (final entry in value.values) {
      _ensureJsonSendable(column, entry);
    }
    return;
  }
  try {
    jsonEncode(value);
  } catch (_) {
    throw BackenlyError(
      'The filter on "$column" has a value JSON cannot send as it is ($value).',
      code: 'VALIDATION_ERROR',
    );
  }
}

/// Compile [QueryFilter] entries into Backenly's `where` map with conflict guards.
Map<String, dynamic>? buildWhereClause(List<QueryFilter> filters) {
  if (filters.isEmpty) return null;

  final where = <String, dynamic>{};
  final comparedWhole = <String>{};

  BackenlyError conflict(String column, String what, String hint) =>
      BackenlyError(
        'Two filters on "$column" cannot be sent together: $what. $hint',
        code: 'VALIDATION_ERROR',
      );

  void compare(String column, Object? value) {
    _ensureJsonSendable(column, value);
    if (where.containsKey(column)) {
      throw conflict(
        column,
        'eq() or isNull() with another filter',
        'For several values, use inFilter().',
      );
    }
    comparedWhole.add(column);
    where[column] = value;
  }

  void applyOp(
    String column,
    String key,
    Object? operand, [
    Map<String, dynamic>? extra,
  ]) {
    _ensureJsonSendable(column, operand);
    if (comparedWhole.contains(column)) {
      throw conflict(
        column,
        'eq() or isNull() with another filter',
        'For several values, use inFilter().',
      );
    }
    final existing = where[column];
    final operators = existing is Map<String, dynamic>
        ? Map<String, dynamic>.from(existing)
        : <String, dynamic>{};
    if (operators.containsKey(key)) {
      throw conflict(
        column,
        '${_operatorMethods[key] ?? key} twice',
        'Keep one of them.',
      );
    }
    operators[key] = operand;
    if (extra != null) operators.addAll(extra);
    where[column] = operators;
  }

  for (final flt in filters) {
    switch (flt.operator) {
      case 'eq':
        compare(flt.column, flt.value);
      case 'isNull':
        compare(flt.column, null);
      case 'in':
        applyOp(flt.column, 'in', flt.value);
      case 'gt':
        applyOp(flt.column, 'gt', flt.value);
      case 'gte':
        applyOp(flt.column, 'gte', flt.value);
      case 'lt':
        applyOp(flt.column, 'lt', flt.value);
      case 'lte':
        applyOp(flt.column, 'lte', flt.value);
      case 'neq':
        applyOp(flt.column, 'not', flt.value);
      case 'isNotNull':
        applyOp(flt.column, 'not', null);
      case 'like':
        applyOp(flt.column, 'contains', flt.value);
      case 'ilike':
        applyOp(
          flt.column,
          'contains',
          flt.value,
          const {'mode': 'insensitive'},
        );
    }
  }

  return where;
}

/// Extract inner result from `{ "data": <result> }`.
Object? unwrapResult(Object? response) {
  if (response is Map && response.containsKey('data')) {
    return response['data'];
  }
  return response;
}

/// Extract row list from `{ "data": { "data": [...] } }` or `{ "data": [...] }`.
List<Map<String, dynamic>> unwrapRows(Object? response) {
  final result = unwrapResult(response);
  final raw = (result is Map && result.containsKey('data'))
      ? result['data']
      : result;
  if (raw is! List) return const [];
  return raw
      .whereType<Map<Object?, Object?>>()
      .map((m) => Map<String, dynamic>.from(m))
      .toList();
}

/// Extract single row or row list from insert/update result.
Object? unwrapRowOrRows(Object? response) {
  final result = unwrapResult(response);
  if (result is Map && result.containsKey('data')) {
    return result['data'];
  }
  return result;
}

/// Decode JWT payload claims without verifying the signature.
Map<String, dynamic>? decodeJwtClaims(String? token) {
  if (token == null || token.isEmpty) return null;
  final parts = token.split('.');
  if (parts.length != 3) return null;
  try {
    final normalized = base64Url.normalize(parts[1]);
    final jsonStr = utf8.decode(base64Url.decode(normalized));
    final parsed = jsonDecode(jsonStr);
    return parsed is Map<String, dynamic> ? parsed : null;
  } catch (_) {
    return null;
  }
}

/// Resolve root-relative URLs returned by self-hosted storage against [apiUrl].
String buildAbsoluteUrl(String apiUrl, Object? url) {
  if (url is String && url.startsWith('/') && !url.startsWith('//')) {
    return '$apiUrl$url';
  }
  return url?.toString() ?? '';
}

/// Safely decode JSON, returning `null` on invalid or empty input.
Object? parseJsonSafe(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    return jsonDecode(raw);
  } catch (_) {
    return null;
  }
}

/// Return true if [headers] explicitly specify `X-User-Token` or `Authorization`.
bool namesOwnUserToken(Map<String, String>? headers) {
  if (headers == null) return false;
  return headers.keys.any((k) {
    final lower = k.toLowerCase();
    return lower == 'x-user-token' || lower == 'authorization';
  });
}

/// Extract machine error code from a parsed response body.
String? refusalCodeFromBody(Object? body) {
  if (body is! Map) return null;
  final topCode = body['code'];
  if (topCode is String) return topCode;
  final err = body['error'];
  if (err is Map && err['code'] is String) {
    return err['code'] as String;
  }
  return null;
}

/// Return true when a stream error frame should permanently stop reconnection.
bool isFatalStreamError(StreamErrorEvent event) {
  if (event.code != null && fatalStreamCodes.contains(event.code)) {
    return true;
  }
  return _fatalMsgRe.hasMatch(event.message);
}

final _jitterRng = Random();

/// Exponential backoff with jitter (1s -> 30s cap).
Duration sseBackoffDuration(int attempt) {
  final cappedSec = min(30.0, 1.0 * pow(2, attempt));
  final jitteredMs = (cappedSec * 1000 * (0.75 + _jitterRng.nextDouble() * 0.5))
      .round();
  return Duration(milliseconds: jitteredMs);
}

/// Compute `?table=` query optimization for current realtime subscribers.
String? computeRealtimeFilter(
  Iterable<String> dbTables, {
  required bool hasPresenceSubs,
  required bool hasBroadcastSubs,
}) {
  if (hasPresenceSubs || hasBroadcastSubs) return null;
  final unique = dbTables.toSet();
  if (unique.length == 1 && unique.first != '*') {
    return unique.first;
  }
  return null;
}

/// Incremental Server-Sent Events line parser.
class SseEventParser {
  final List<String> _dataLines = [];

  RealtimeEvent? feedLine(String rawLine) {
    final line = rawLine.endsWith('\r')
        ? rawLine.substring(0, rawLine.length - 1)
        : rawLine;

    if (line.isEmpty) {
      if (_dataLines.isEmpty) return null;
      final payload = _dataLines.join('\n');
      _dataLines.clear();
      final parsed = parseJsonSafe(payload);
      if (parsed is Map<String, dynamic>) {
        return RealtimeEvent.fromJson(parsed);
      }
      return null;
    }

    if (line.startsWith(':')) return null;

    if (line.startsWith('data:')) {
      var value = line.substring(5);
      if (value.startsWith(' ')) value = value.substring(1);
      _dataLines.add(value);
    }

    return null;
  }
}
