import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'errors.dart';
import 'token_storage.dart';
import 'utils.dart';

/// Shared HTTP transport handling project bootstrap, two-header auth, and 401 token refresh.
class BackenlyTransport {
  final String projectId;
  final String apiUrl;
  final TokenStorage _tokenStorage;
  final http.Client _http;
  final bool _ownsHttpClient;
  final Duration timeout;

  String? _apiKey;
  String? _cachedUserToken;
  Future<String>? _bootstrapFuture;
  Future<bool>? _refreshFuture;

  BackenlyTransport({
    required this.projectId,
    required this.apiUrl,
    String? apiKey,
    TokenStorage? tokenStorage,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 30),
  })  : _apiKey = apiKey,
        _tokenStorage = tokenStorage ?? MemoryTokenStorage(),
        _http = httpClient ?? http.Client(),
        _ownsHttpClient = httpClient == null {
    final initial = _tokenStorage.get();
    if (initial is String) {
      _cachedUserToken = initial;
    }
  }

  String? get apiKey => _apiKey;

  String? get userToken => _cachedUserToken;

  Future<String?> loadUserToken() async {
    if (_cachedUserToken != null) return _cachedUserToken;
    final stored = await _tokenStorage.get();
    _cachedUserToken = stored;
    return stored;
  }

  Future<void> setUserToken(String? token) async {
    _cachedUserToken = token;
    await _tokenStorage.set(token);
  }

  /// Resolve the project API key, fetching the public anon key once via `/bootstrap` when omitted.
  Future<String> ensureApiKey() {
    final existing = _apiKey;
    if (existing != null && existing.isNotEmpty) {
      return Future.value(existing);
    }
    final inflight = _bootstrapFuture;
    if (inflight != null) return inflight;

    final future = _fetchAnonKey().then((key) {
      _apiKey = key;
      return key;
    }).whenComplete(() {
      _bootstrapFuture = null;
    });
    _bootstrapFuture = future;
    return future;
  }

  Future<String> _fetchAnonKey() async {
    final uri = Uri.parse('$apiUrl/api/v1/$projectId/bootstrap');
    http.Response resp;
    try {
      resp = await _http
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(timeout);
    } catch (_) {
      throw BackenlyError(
        'Could not reach $apiUrl to auto-fetch the project anon key. '
        'Check your network, or pass apiKey to createClient() explicitly.',
        code: 'BOOTSTRAP_UNREACHABLE',
      );
    }

    final parsed = parseJsonSafe(resp.body);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      final err = (parsed is Map && parsed['error'] is Map)
          ? parsed['error'] as Map<Object?, Object?>
          : const <Object?, Object?>{};
      throw BackenlyError(
        (err['message'] as String?) ??
            'Bootstrap handshake failed with HTTP ${resp.statusCode}',
        code: (err['code'] as String?) ?? 'BOOTSTRAP_FAILED',
        status: resp.statusCode,
      );
    }

    String? anonKey;
    if (parsed is Map) {
      final data = parsed['data'];
      anonKey = (data is Map ? data['anonKey'] : parsed['anonKey']) as String?;
    }
    if (anonKey == null || anonKey.isEmpty) {
      throw BackenlyError(
        'Bootstrap handshake returned no anon key. Generate one from the '
        'Connect Frontend page, or pass apiKey to createClient() explicitly.',
        code: 'BOOTSTRAP_FAILED',
      );
    }
    return anonKey;
  }

  /// Send a raw HTTP request to an absolute [url].
  Future<http.Response> sendRawUrl(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    Object? body,
  }) async {
    final uri = Uri.parse(url);
    final upper = method.toUpperCase();
    try {
      return await _dispatchHttp(uri, upper, headers: headers, body: body)
          .timeout(timeout);
    } catch (err) {
      if (err is BackenlyError) rethrow;
      throw BackenlyError('Network error: $err', code: 'NETWORK_ERROR');
    }
  }

  Future<http.Response> _dispatchHttp(
    Uri uri,
    String method, {
    Map<String, String>? headers,
    Object? body,
  }) {
    switch (method) {
      case 'GET':
        return _http.get(uri, headers: headers);
      case 'POST':
        return _http.post(uri, headers: headers, body: body);
      case 'PUT':
        return _http.put(uri, headers: headers, body: body);
      case 'PATCH':
        return _http.patch(uri, headers: headers, body: body);
      case 'DELETE':
        return _http.delete(uri, headers: headers, body: body);
      default:
        final req = http.Request(method, uri);
        if (headers != null) req.headers.addAll(headers);
        if (body is String) {
          req.body = body;
        } else if (body is List<int>) {
          req.bodyBytes = body;
        }
        return _http.send(req).then(http.Response.fromStream);
    }
  }

  /// Open a streaming HTTP request (used by SSE realtime).
  Future<http.StreamedResponse> sendStream(http.BaseRequest request) {
    return _http.send(request);
  }

  Future<http.Response> _send(
    String endpoint, {
    String method = 'GET',
    Map<String, String>? headers,
    Object? body,
    bool skipAuth = false,
    String? defaultContentType = 'application/json',
  }) async {
    final reqHeaders = <String, String>{};
    if (defaultContentType != null) {
      reqHeaders['Content-Type'] = defaultContentType;
    }

    if (!skipAuth) {
      if (_apiKey != null && _apiKey!.isNotEmpty) {
        reqHeaders['x-api-key'] = _apiKey!;
      }
      final tok = await loadUserToken();
      if (tok != null && tok.isNotEmpty) {
        reqHeaders['X-User-Token'] = tok;
      }
    }

    if (headers != null) {
      reqHeaders.addAll(headers);
    }

    return sendRawUrl(
      '$apiUrl$endpoint',
      method: method,
      headers: reqHeaders,
      body: body,
    );
  }

  Future<bool> _refreshUserToken(String expiredToken) {
    if (_cachedUserToken != expiredToken) {
      return Future.value(_cachedUserToken != null);
    }
    final inflight = _refreshFuture;
    if (inflight != null) return inflight;

    final future = () async {
      final headers = <String, String>{'Content-Type': 'application/json'};
      if (_apiKey != null && _apiKey!.isNotEmpty) {
        headers['x-api-key'] = _apiKey!;
      }
      try {
        final resp = await sendRawUrl(
          '$apiUrl/api/v1/$projectId/auth/refresh-token',
          method: 'POST',
          headers: headers,
          body: jsonEncode({'token': expiredToken}),
        );
        if (resp.statusCode < 200 || resp.statusCode >= 300) return false;
        final parsed = parseJsonSafe(resp.body);
        if (parsed is! Map) return false;
        final data = parsed['data'] is Map ? parsed['data'] as Map : parsed;
        final next = data['token'];
        if (next is! String || next.isEmpty) return false;
        if (_cachedUserToken == expiredToken) {
          await setUserToken(next);
        }
        return true;
      } catch (_) {
        return false;
      }
    }().whenComplete(() {
      _refreshFuture = null;
    });

    _refreshFuture = future;
    return future;
  }

  /// Send an authenticated request, refreshing an expired JWT once on 401.
  Future<http.Response> rawRequest(
    String endpoint, {
    String method = 'GET',
    Map<String, String>? headers,
    Object? body,
    bool skipAuth = false,
    String? defaultContentType = 'application/json',
  }) async {
    if ((_apiKey == null || _apiKey!.isEmpty) && !skipAuth) {
      await ensureApiKey();
    }

    final sentToken = skipAuth ? null : await loadUserToken();
    final first = await _send(
      endpoint,
      method: method,
      headers: headers,
      body: body,
      skipAuth: skipAuth,
      defaultContentType: defaultContentType,
    );

    if (first.statusCode != 401 ||
        sentToken == null ||
        namesOwnUserToken(headers)) {
      return first;
    }

    final code = refusalCodeFromBody(parseJsonSafe(first.body));
    if (code != 'USER_TOKEN_EXPIRED' && code != 'INVALID_USER_TOKEN') {
      return first;
    }

    if (code == 'USER_TOKEN_EXPIRED' && await _refreshUserToken(sentToken)) {
      return _send(
        endpoint,
        method: method,
        headers: headers,
        body: body,
        skipAuth: skipAuth,
        defaultContentType: defaultContentType,
      );
    }

    if (_cachedUserToken == sentToken) {
      await setUserToken(null);
    }
    return _send(
      endpoint,
      method: method,
      headers: headers,
      body: body,
      skipAuth: skipAuth,
      defaultContentType: defaultContentType,
    );
  }

  /// Execute a JSON API request and throw [BackenlyError] on non-2xx responses.
  Future<Object?> requestJson(
    String endpoint, {
    String method = 'GET',
    Object? jsonBody,
    Map<String, String>? headers,
    bool skipAuth = false,
    String what = 'Request',
  }) async {
    try {
      final resp = await rawRequest(
        endpoint,
        method: method,
        headers: headers,
        body: jsonBody != null ? jsonEncode(jsonBody) : null,
        skipAuth: skipAuth,
      );
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw errorFromResponse(resp.statusCode, resp.body, what: what);
      }
      if (resp.body.isEmpty) return null;
      return jsonDecode(resp.body);
    } catch (err) {
      if (err is BackenlyError) rethrow;
      throw normalizeError(err);
    }
  }

  /// Upload a multipart/form-data payload using `package:http` (works on VM and Web).
  Future<http.Response> sendMultipart(
    String endpoint, {
    required Map<String, String> fields,
    required String fileField,
    required String filename,
    required Uint8List bytes,
    Map<String, String>? headers,
  }) async {
    final key = await ensureApiKey();
    final userTok = await loadUserToken();

    final req = http.MultipartRequest('POST', Uri.parse('$apiUrl$endpoint'));
    req.headers['x-api-key'] = key;
    if (userTok != null && userTok.isNotEmpty) {
      req.headers['X-User-Token'] = userTok;
    }
    if (headers != null) {
      req.headers.addAll(headers);
    }
    req.fields.addAll(fields);
    req.files.add(
      http.MultipartFile.fromBytes(fileField, bytes, filename: filename),
    );

    final streamed = await _http.send(req).timeout(timeout);
    return http.Response.fromStream(streamed);
  }

  void close() {
    if (_ownsHttpClient) {
      _http.close();
    }
  }
}
