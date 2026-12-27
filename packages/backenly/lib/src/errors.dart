import 'dart:convert';

/// Structured error thrown for all Backenly API and client validation failures.
class BackenlyError implements Exception {
  final String message;
  final String? code;
  final int? status;
  final Map<String, dynamic>? details;
  final String? hint;
  final String? fixUrl;

  BackenlyError(
    this.message, {
    this.code,
    this.status,
    this.details,
  })  : hint = details?['hint'] as String?,
        fixUrl = details?['fixUrl'] as String?;

  @override
  String toString() {
    final buf = StringBuffer('BackenlyError');
    if (code != null) buf.write('[$code]');
    buf.write(': $message');
    if (status != null) buf.write(' (HTTP $status)');
    if (hint != null) buf.write(' — $hint');
    return buf.toString();
  }
}

final _dotSegmentRe = RegExp(r'^\.{1,2}$');

/// Validate and percent-encode an identifier for use as a single URL path segment.
String pathSegment(Object? value, String what) {
  if (value is! String || value.isEmpty || _dotSegmentRe.hasMatch(value)) {
    throw BackenlyError(
      '$what must be the id Backenly returned.',
      code: 'INVALID_ID',
      status: 400,
    );
  }
  return Uri.encodeComponent(value);
}

/// Normalize any caught object or error payload into a [BackenlyError].
BackenlyError normalizeError(Object error) {
  if (error is BackenlyError) return error;

  if (error is Map<String, dynamic>) {
    final status = error['status'] is int ? error['status'] as int : null;
    final errField = error['error'];
    if (errField is Map<String, dynamic>) {
      return BackenlyError(
        (errField['message'] as String?) ?? 'Request failed',
        code: errField['code'] as String?,
        status: status,
        details: errField['details'] is Map<String, dynamic>
            ? Map<String, dynamic>.from(errField['details'] as Map<Object?, Object?>)
            : null,
      );
    }
    if (errField is String) {
      return BackenlyError(
        errField,
        code: error['code'] as String?,
        status: status,
      );
    }
    final msg = error['message'];
    if (msg is String && msg.isNotEmpty) {
      return BackenlyError(
        msg,
        code: error['code'] as String?,
        status: status,
      );
    }
  }

  return BackenlyError(error.toString());
}

/// Build a [BackenlyError] from an HTTP status code and raw response body.
BackenlyError errorFromResponse(
  int status,
  String rawBody, {
  String what = 'Request',
}) {
  Object? parsed;
  if (rawBody.isNotEmpty) {
    try {
      parsed = jsonDecode(rawBody);
    } catch (_) {
      parsed = null;
    }
  }

  if (parsed is Map<String, dynamic>) {
    if (parsed['error'] != null) {
      return normalizeError({...parsed, 'status': status});
    }
    final msg = parsed['message'];
    final code = parsed['code'];
    return normalizeError({
      'error': (msg is String && msg.isNotEmpty)
          ? msg
          : '$what failed with status $status',
      'code': code is String ? code : null,
      'status': status,
    });
  }

  return BackenlyError('$what failed with status $status', status: status);
}
