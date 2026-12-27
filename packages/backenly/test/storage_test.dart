import 'dart:convert';
import 'dart:typed_data';

import 'package:backenly/src/errors.dart';
import 'package:backenly/src/storage.dart';
import 'package:backenly/src/transport.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('StorageModule', () {
    test('uploadBytes, signed URLs, delete, and presigned PUT upload', () async {
      Uint8List? putBytes;
      String? confirmedId;
      String? lastUploadQuery;

      final mockClient = MockClient.streaming((req, bodyStream) async {
        if (req.url.path == '/api/v1/p1/storage/upload') {
          lastUploadQuery = req.url.query;
          await bodyStream.drain<void>();
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'data': {
                'id': 'f_1',
                'path': 'docs/hi.txt',
                'name': 'hi.txt',
                'size': 5,
                'url': '/api/storage/files/f_1/download',
                'contentType': 'text/plain',
              },
            }))),
            200,
          );
        }

        final bodyBytes = await bodyStream.toBytes();
        final bodyText = utf8.decode(bodyBytes);

        if (req.url.path == '/api/v1/p1/storage/files/f_1' && req.method == 'GET') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'data': {'id': 'f_1', 'name': 'hi.txt', 'url': '/signed/f_1', 'expiresAt': '2026-12-27T00:00:00Z'},
            }))),
            200,
          );
        }
        if (req.url.path == '/api/v1/p1/storage/sign') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'data': [{'fileId': 'f_1', 'path': 'hi.txt', 'signedUrl': '/signed/f_1', 'expiresAt': null}],
            }))),
            200,
          );
        }
        if (req.url.path == '/api/v1/p1/storage/signed-upload') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'data': {
                'uploadUrl': 'https://s3.test/put-obj',
                'fileId': 'f_put',
                'expiresAt': '2026-12-27T00:00:00Z',
                'method': 'PUT',
                'maxBytes': 1024,
                'name': 'big.bin',
                'headers': {'x-amz-acl': 'private'},
              },
            }))),
            200,
          );
        }
        if (req.url.toString() == 'https://s3.test/put-obj' && req.method == 'PUT') {
          putBytes = bodyBytes;
          return http.StreamedResponse(const Stream.empty(), 200);
        }
        if (req.url.path == '/api/v1/p1/storage/confirm-upload') {
          confirmedId = (jsonDecode(bodyText) as Map)['fileId'] as String?;
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'data': {'id': 'f_put', 'path': 'big.bin', 'size': 4, 'url': '/dl/big.bin'},
            }))),
            200,
          );
        }
        if (req.url.path == '/api/v1/p1/storage/files/f_1' && req.method == 'DELETE') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'data': {'deleted': true}}))),
            200,
          );
        }

        return http.StreamedResponse(Stream.value(utf8.encode('{}')), 404);
      });

      final transport = BackenlyTransport(
        projectId: 'p1',
        apiUrl: 'https://backenly.test',
        apiKey: 'k1',
        httpClient: mockClient,
      );
      final storage = StorageModule(transport);

      final uploaded = await storage.uploadBytes(
        Uint8List.fromList(utf8.encode('hello')),
        filename: 'hi.txt',
        bucket: 'docs',
        isPublic: true,
        width: 400,
        format: 'webp',
        exact: true,
        checksumSha256: 'abc=',
      );
      expect(uploaded.id, 'f_1');
      expect(uploaded.url, 'https://backenly.test/api/storage/files/f_1/download');
      expect(lastUploadQuery, contains('width=400'));

      final signed = await storage.createSignedUrl('f_1', expiresIn: 60);
      expect(signed.signedUrl, 'https://backenly.test/signed/f_1');

      final batch = await storage.createSignedUrls(bucket: 'docs', paths: ['hi.txt'], expiresIn: 60);
      expect(batch.first['signedUrl'], 'https://backenly.test/signed/f_1');

      expect(storage.getUrl('f_1'), 'https://backenly.test/api/storage/files/f_1/download');
      expect(await storage.delete('f_1'), isTrue);

      final signedUpload = await storage.createSignedUploadUrl(
        filename: 'big.bin',
        contentType: 'application/octet-stream',
        contentLength: 4,
      );
      final stored = await storage.uploadToSignedUrl(
        signedUpload,
        Uint8List.fromList([1, 2, 3, 4]),
      );
      expect(putBytes, [1, 2, 3, 4]);
      expect(confirmedId, 'f_put');
      expect(stored.url, 'https://backenly.test/dl/big.bin');

      await expectLater(
        storage.createSignedUrls(bucket: 'docs'),
        throwsA(isA<BackenlyError>().having((e) => e.code, 'code', 'VALIDATION_ERROR')),
      );
    });
  });
}
