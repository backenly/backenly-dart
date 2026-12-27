import 'dart:typed_data';

import 'errors.dart';
import 'transport.dart';
import 'types.dart';
import 'utils.dart';

/// File upload, signed URLs, and deletion module for Backenly storage buckets.
class StorageModule {
  final BackenlyTransport _transport;

  StorageModule(this._transport);

  String _absolute(Object? url) => buildAbsoluteUrl(_transport.apiUrl, url);

  /// Upload raw [bytes] to a storage bucket.
  Future<StorageUploadResponse> uploadBytes(
    Uint8List bytes, {
    required String filename,
    String? path,
    String bucket = 'default',
    bool? isPublic,
    int? width,
    int? height,
    String? format,
    int? quality,
    bool exact = false,
    String? checksumSha256,
  }) async {
    final fields = <String, String>{
      'bucket': bucket.isEmpty ? 'default' : bucket,
      'path': path ?? filename,
      if (isPublic != null) 'isPublic': isPublic ? 'true' : 'false',
      if (exact) 'exact': 'true',
    };

    final headers = <String, String>{
      if (checksumSha256 != null) 'x-amz-checksum-sha256': checksumSha256,
    };

    final query = Uri(
      queryParameters: {
        if (width != null) 'width': width.toString(),
        if (height != null) 'height': height.toString(),
        if (format != null) 'format': format,
        if (quality != null) 'quality': quality.toString(),
      },
    ).query;

    final resp = await _transport.sendMultipart(
      '/api/v1/${_transport.projectId}/storage/upload${query.isEmpty ? '' : '?$query'}',
      fields: fields,
      fileField: 'file',
      filename: filename,
      bytes: bytes,
      headers: headers,
    );

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw errorFromResponse(resp.statusCode, resp.body, what: 'Upload');
    }

    final parsed = unwrapResult(parseJsonSafe(resp.body));
    final data = parsed is Map<String, dynamic> ? parsed : <String, dynamic>{};

    return StorageUploadResponse(
      url: _absolute(data['url']),
      path: (data['path'] ?? '') as String,
      size: (data['size'] as num?)?.toInt() ?? bytes.length,
      id: (data['id'] ?? '') as String,
      name: data['name'] as String?,
      contentType: data['contentType'] as String?,
    );
  }

  /// Delete a stored file by its [fileId].
  Future<bool> delete(String fileId) async {
    final resp = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/storage/files/${pathSegment(fileId, 'A file id')}',
      method: 'DELETE',
    );
    final data = unwrapResult(resp);
    if (data is Map && data['deleted'] is bool) {
      return data['deleted'] as bool;
    }
    return true;
  }

  /// Return the serving URL for [fileId].
  String getUrl(String fileId) =>
      '${_transport.apiUrl}/api/storage/files/${Uri.encodeComponent(fileId)}/download';

  /// Create a time-limited signed download URL for [fileId].
  Future<SignedUrl> createSignedUrl(String fileId, {int? expiresIn}) async {
    final query = expiresIn != null
        ? '?expiresIn=${Uri.encodeComponent(expiresIn.toString())}'
        : '';
    final resp = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/storage/files/${pathSegment(fileId, 'A file id')}$query',
      method: 'GET',
    );
    final data = unwrapResult(resp);
    final map = data is Map<String, dynamic> ? data : <String, dynamic>{};
    return SignedUrl(
      fileId: (map['id'] ?? '') as String,
      path: (map['name'] ?? map['path'] ?? '') as String,
      signedUrl: _absolute(map['url']),
      expiresAt: map['expiresAt'] as String?,
    );
  }

  /// Batch-sign up to 100 files by [fileIds] or `{bucket, paths}` (service-role key).
  Future<List<Map<String, dynamic>>> createSignedUrls({
    List<String>? fileIds,
    String? bucket,
    List<String>? paths,
    int? expiresIn,
  }) async {
    final payload = <String, dynamic>{};
    if (fileIds != null) {
      payload['fileIds'] = fileIds;
    } else {
      if (bucket == null || paths == null) {
        throw BackenlyError(
          'Pass either fileIds or both bucket and paths.',
          code: 'VALIDATION_ERROR',
          status: 400,
        );
      }
      payload['bucket'] = bucket;
      payload['paths'] = paths;
    }
    if (expiresIn != null) payload['expiresIn'] = expiresIn;

    final resp = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/storage/sign',
      method: 'POST',
      jsonBody: payload,
    );
    final data = unwrapResult(resp);
    if (data is! List) return const [];

    return data.whereType<Map<Object?, Object?>>().map((raw) {
      final entry = Map<String, dynamic>.from(raw);
      if (entry.containsKey('signedUrl')) {
        entry['signedUrl'] = _absolute(entry['signedUrl']);
      }
      return entry;
    }).toList();
  }

  /// Create a presigned upload descriptor for uploading large files directly.
  Future<SignedUpload> createSignedUploadUrl({
    required String filename,
    required String contentType,
    required int contentLength,
    String bucket = 'default',
    String? path,
    bool? isPublic,
    bool? exact,
    String? checksumSha256,
  }) async {
    final resp = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/storage/signed-upload',
      method: 'POST',
      jsonBody: {
        'bucket': bucket.isEmpty ? 'default' : bucket,
        'filename': filename,
        'contentType': contentType,
        'contentLength': contentLength,
        if (path != null) 'path': path,
        if (isPublic != null) 'isPublic': isPublic,
        if (exact != null) 'exact': exact,
        if (checksumSha256 != null) 'checksumSha256': checksumSha256,
      },
    );
    final data = unwrapResult(resp);
    return SignedUpload.fromJson(
      data is Map<String, dynamic> ? data : const {},
    );
  }

  /// Upload [bytes] to a [SignedUpload] descriptor and confirm the stored file.
  Future<StorageUploadResponse> uploadToSignedUrl(
    SignedUpload signed,
    Uint8List bytes, {
    String? contentType,
  }) async {
    if (signed.method == 'POST') {
      final fields = signed.fields ?? const {};
      return uploadBytes(
        bytes,
        filename: signed.name,
        path: fields['path'] ?? signed.name,
        bucket: fields['bucket'] ?? 'default',
        exact: fields['exact'] == 'true',
        isPublic: fields.containsKey('isPublic')
            ? fields['isPublic'] == 'true'
            : null,
        checksumSha256: fields['checksumSha256'],
      );
    }

    final putResp = await _transport.sendRawUrl(
      signed.uploadUrl,
      method: 'PUT',
      headers: signed.headers,
      body: bytes,
    );
    if (putResp.statusCode < 200 || putResp.statusCode >= 300) {
      throw BackenlyError(
        'Upload to the signed link failed with status ${putResp.statusCode}',
        code: 'UPLOAD_FAILED',
        status: putResp.statusCode,
      );
    }

    final confirmResp = await _transport.requestJson(
      '/api/v1/${_transport.projectId}/storage/confirm-upload',
      method: 'POST',
      jsonBody: {'fileId': signed.fileId},
    );
    final data = unwrapResult(confirmResp);
    final map = data is Map<String, dynamic> ? data : <String, dynamic>{};
    return StorageUploadResponse(
      url: _absolute(map['url']),
      path: (map['path'] ?? '') as String,
      size: (map['size'] as num?)?.toInt() ?? bytes.length,
      id: (map['id'] ?? signed.fileId) as String,
      name: map['name'] as String?,
      contentType: contentType,
    );
  }
}
