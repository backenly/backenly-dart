import 'dart:math' as math;

import 'errors.dart';
import 'transport.dart';
import 'types.dart';
import 'utils.dart';

/// Function type for wiring table-level realtime subscriptions.
typedef TableSubscribeFn = Unsubscribe Function(
  String table,
  void Function(RealtimeEvent event) callback,
);

/// Simple table-level CRUD, pagination, and realtime subscription interface.
class TableClient {
  final BackenlyTransport _transport;
  final String _table;
  final TableSubscribeFn? _subscribeFn;

  TableClient(
    this._transport,
    this._table, {
    TableSubscribeFn? subscribeFn,
  }) : _subscribeFn = subscribeFn;

  /// Return one page of records (up to [limit], default 100, max 1000).
  Future<List<Map<String, dynamic>>> list({
    Map<String, dynamic>? where,
    int? limit,
    int? offset,
    String? orderBy,
    String order = 'asc',
    Object? include,
  }) async {
    final payload = <String, dynamic>{
      'table': _table,
      if (where != null) 'where': where,
      if (orderBy != null && orderBy.isNotEmpty) 'orderBy': {orderBy: order},
      if (limit != null) 'limit': limit,
      if (offset != null) 'offset': offset,
    };
    final inc = normalizeInclude(include);
    if (inc != null) payload['include'] = inc;

    final response = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/database/query',
      method: 'POST',
      jsonBody: payload,
    );
    return unwrapRows(response);
  }

  /// Insert one record (or a batch of records) and return the inserted row(s).
  Future<Object?> create(Object data) async {
    final response = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/database/insert',
      method: 'POST',
      jsonBody: {'table': _table, 'data': data},
    );
    return unwrapRowOrRows(response);
  }

  /// Fetch a single record by [id], or `null` if not found.
  Future<Map<String, dynamic>?> get(String id, {Object? include}) async {
    final payload = <String, dynamic>{
      'table': _table,
      'where': {'id': id},
      'limit': 1,
    };
    final inc = normalizeInclude(include);
    if (inc != null) payload['include'] = inc;

    final response = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/database/query',
      method: 'POST',
      jsonBody: payload,
    );
    final rows = unwrapRows(response);
    return rows.isEmpty ? null : rows.first;
  }

  /// Update a single record by [id] and return the updated row.
  Future<Object?> update(String id, Map<String, dynamic> data) async {
    final response = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/database/update',
      method: 'POST',
      jsonBody: {
        'table': _table,
        'data': data,
        'where': {'id': id},
      },
    );
    return unwrapRowOrRows(response);
  }

  /// Delete a single record by [id].
  Future<Map<String, dynamic>> delete(String id) async {
    final response = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/database/delete',
      method: 'POST',
      jsonBody: {
        'table': _table,
        'where': {'id': id},
      },
    );
    final res = unwrapResult(response);
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  /// Count matching records.
  Future<int> count([Map<String, dynamic>? where]) async {
    final payload = <String, dynamic>{
      'table': _table,
      'limit': 1,
      if (where != null) 'where': where,
    };
    final response = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/database/query',
      method: 'POST',
      jsonBody: payload,
    );
    if (response is Map) {
      if (response['count'] is num) return (response['count'] as num).toInt();
      final data = response['data'];
      if (data is Map && data['count'] is num) {
        return (data['count'] as num).toInt();
      }
      if (data is List && data.isNotEmpty && data.first is Map) {
        final first = data.first as Map;
        if (first['count'] is num) return (first['count'] as num).toInt();
      }
    }
    return 0;
  }

  /// Return one page of records along with `total`, `hasMore`, and `nextCursor`.
  Future<TablePage<Map<String, dynamic>>> page({
    Map<String, dynamic>? where,
    int? limit,
    int? offset,
    String? orderBy,
    String order = 'asc',
    Object? include,
    int? page,
    String? cursor,
    String? cursorColumn,
  }) async {
    final payload = <String, dynamic>{
      'table': _table,
      if (where != null) 'where': where,
      if (orderBy != null && orderBy.isNotEmpty) 'orderBy': {orderBy: order},
      if (limit != null) 'limit': limit,
      if (offset != null) 'offset': offset,
      if (page != null) 'page': page,
      if (cursor != null) 'cursor': cursor,
      if (cursorColumn != null) 'cursorColumn': cursorColumn,
    };
    final inc = normalizeInclude(include);
    if (inc != null) payload['include'] = inc;

    final response = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/database/query',
      method: 'POST',
      jsonBody: payload,
    );
    final data = unwrapRows(response);
    final meta = (response is Map && response['meta'] is Map)
        ? response['meta'] as Map<Object?, Object?>
        : const <Object?, Object?>{};

    return TablePage<Map<String, dynamic>>(
      data: data,
      total: meta['total'] is num ? (meta['total'] as num).toInt() : data.length,
      hasMore: meta['hasMore'] == true,
      limit: meta['limit'] is num ? (meta['limit'] as num).toInt() : data.length,
      page: meta['page'] is num ? (meta['page'] as num).toInt() : null,
      nextCursor: meta['nextCursor'] as String?,
    );
  }

  /// Read every matching record page-by-page using cursor pagination.
  Future<List<Map<String, dynamic>>> listAll({
    Map<String, dynamic>? where,
    Object? include,
    String cursorColumn = 'id',
    int max = listAllMaxRows,
  }) async {
    final rows = <Map<String, dynamic>>[];
    String? currentCursor;

    while (true) {
      final next = await page(
        where: where,
        include: include,
        orderBy: cursorColumn,
        limit: listAllPageSize,
        cursor: currentCursor,
        cursorColumn: cursorColumn,
      );

      if (next.total > max || rows.length + next.data.length > max) {
        final seen = math.max(next.total, rows.length + next.data.length);
        throw BackenlyError(
          '$seen records of "$_table" match, more than listAll() returns at once ($max). '
          'Filter with where, pass a larger max, or read page by page with page().',
          code: 'RESULT_TOO_LARGE',
        );
      }

      rows.addAll(next.data);
      if (!next.hasMore) return rows;

      final nextCursor = next.nextCursor;
      if (nextCursor == null || nextCursor.isEmpty) {
        throw BackenlyError(
          'listAll() read ${rows.length} records of "$_table" and could not go on: '
          'the server did not say where the next page starts. "$cursorColumn" must be a '
          'column whose values are unique and never empty, such as id.',
          code: 'PAGING_UNAVAILABLE',
        );
      }
      currentCursor = nextCursor;
    }
  }

  /// Return a fluent [QueryBuilder] for complex queries and ranged mutations.
  QueryBuilder query() => QueryBuilder(_transport, _table);

  /// Subscribe to live DB change events on this table.
  Unsubscribe subscribe(void Function(RealtimeEvent event) callback) {
    final fn = _subscribeFn;
    if (fn == null) {
      throw StateError('Realtime subscription is not wired on this TableClient.');
    }
    return fn(_table, callback);
  }
}

/// Fluent chainable query builder for `/database/*` endpoints.
class QueryBuilder {
  final BackenlyTransport _transport;
  final String _table;

  List<String>? _selectColumns;
  final List<QueryFilter> _filters = [];
  Map<String, dynamic>? _includeSpec;
  int? _limitCount;
  int _offsetCount = 0;
  String? _orderByColumn;
  String _orderDirection = 'asc';
  String _operation = 'select';
  Object? _insertData;
  Map<String, dynamic>? _updateData;

  QueryBuilder(this._transport, this._table);

  QueryBuilder select([String columns = '*']) {
    if (columns == '*') {
      _selectColumns = null;
    } else {
      final cols = columns
          .split(',')
          .map((c) => c.trim())
          .where((c) => c.isNotEmpty)
          .toList();
      _selectColumns = cols.isEmpty ? null : cols;
    }
    _operation = 'select';
    return this;
  }

  QueryBuilder insert(Object data) {
    _operation = 'insert';
    _insertData = data;
    return this;
  }

  QueryBuilder update(Map<String, dynamic> data) {
    _operation = 'update';
    _updateData = data;
    return this;
  }

  QueryBuilder delete() {
    _operation = 'delete';
    return this;
  }

  QueryBuilder eq(String column, Object? value) {
    _filters.add(QueryFilter(column, 'eq', value));
    return this;
  }

  QueryBuilder neq(String column, Object? value) {
    _filters.add(QueryFilter(column, 'neq', value));
    return this;
  }

  QueryBuilder gt(String column, Object value) {
    _filters.add(QueryFilter(column, 'gt', value));
    return this;
  }

  QueryBuilder gte(String column, Object value) {
    _filters.add(QueryFilter(column, 'gte', value));
    return this;
  }

  QueryBuilder lt(String column, Object value) {
    _filters.add(QueryFilter(column, 'lt', value));
    return this;
  }

  QueryBuilder lte(String column, Object value) {
    _filters.add(QueryFilter(column, 'lte', value));
    return this;
  }

  QueryBuilder like(String column, String pattern) {
    _filters.add(QueryFilter(column, 'like', pattern));
    return this;
  }

  QueryBuilder ilike(String column, String pattern) {
    _filters.add(QueryFilter(column, 'ilike', pattern));
    return this;
  }

  QueryBuilder inFilter(String column, List<Object?> values) {
    _filters.add(QueryFilter(column, 'in', values));
    return this;
  }

  QueryBuilder isNull(String column) {
    _filters.add(QueryFilter(column, 'isNull', null));
    return this;
  }

  QueryBuilder isNotNull(String column) {
    _filters.add(QueryFilter(column, 'isNotNull', null));
    return this;
  }

  QueryBuilder search(String column, String term) {
    _filters.add(QueryFilter(column, 'ilike', '%$term%'));
    return this;
  }

  QueryBuilder include(List<Object> relations) {
    for (final rel in relations) {
      final spec = normalizeInclude(rel);
      if (spec != null) {
        _includeSpec = {...?_includeSpec, ...spec};
      }
    }
    return this;
  }

  QueryBuilder limit(int count) {
    _limitCount = count;
    return this;
  }

  QueryBuilder offset(int count) {
    _offsetCount = count;
    return this;
  }

  QueryBuilder order(String column, {bool ascending = true}) {
    _orderByColumn = column;
    _orderDirection = ascending ? 'asc' : 'desc';
    return this;
  }

  /// Execute the built operation and return the route's inner result map.
  Future<Map<String, dynamic>> execute() async {
    final projectId = _transport.projectId;
    late final String endpoint;
    late final Map<String, dynamic> payload;

    switch (_operation) {
      case 'select':
        endpoint = '/api/v1/$projectId/database/query';
        final where = buildWhereClause(_filters);
        payload = <String, dynamic>{
          'table': _table,
          'offset': _offsetCount,
          if (_selectColumns != null) 'select': _selectColumns,
          if (where != null) 'where': where,
          if (_orderByColumn != null)
            'orderBy': {_orderByColumn!: _orderDirection},
          if (_limitCount != null) 'limit': _limitCount,
          if (_includeSpec != null) 'include': _includeSpec,
        };
      case 'insert':
        endpoint = '/api/v1/$projectId/database/insert';
        payload = <String, dynamic>{
          'table': _table,
          'data': _insertData,
        };
      case 'update':
        endpoint = '/api/v1/$projectId/database/update';
        final where = buildWhereClause(_filters);
        payload = <String, dynamic>{
          'table': _table,
          'data': _updateData,
          if (where != null) 'where': where,
        };
      case 'delete':
        endpoint = '/api/v1/$projectId/database/delete';
        final where = buildWhereClause(_filters);
        payload = <String, dynamic>{
          'table': _table,
          if (where != null) 'where': where,
        };
      default:
        throw BackenlyError(
          'Invalid operation: $_operation',
          code: 'VALIDATION_ERROR',
        );
    }

    final response = await _transport.requestJson(
      endpoint,
      method: 'POST',
      jsonBody: payload,
    );
    final result = unwrapResult(response);
    return result is Map<String, dynamic> ? result : <String, dynamic>{};
  }
}
