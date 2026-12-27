import 'package:backenly_flutter/backenly_flutter.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final mockSecureValues = <String, String>{};

  setUp(() {
    mockSecureValues.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>?;
      final key = args?['key'] as String?;
      switch (call.method) {
        case 'read':
          return key != null ? mockSecureValues[key] : null;
        case 'write':
          if (key != null && args?['value'] is String) {
            mockSecureValues[key] = args!['value'] as String;
          }
          return null;
        case 'delete':
          if (key != null) mockSecureValues.remove(key);
          return null;
        default:
          return null;
      }
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('SecureTokenStorage persists and deletes tokens', () async {
    final storage = SecureTokenStorage();
    expect(await storage.get(), isNull);

    await storage.set('jwt_123');
    expect(mockSecureValues[SecureTokenStorage.defaultStorageKey], 'jwt_123');
    expect(await storage.get(), 'jwt_123');

    await storage.set(null);
    expect(await storage.get(), isNull);
  });

  testWidgets('BackenlyFlutter hydrates token and calls presence.leave() on detach', (tester) async {
    mockSecureValues[SecureTokenStorage.defaultStorageKey] = 'saved_jwt';
    var presenceLeft = false;

    final mockClient = MockClient((req) async {
      if (req.url.path == '/api/v1/p1/presence' && req.method == 'POST') {
        return http.Response('{"ok":true}', 200);
      }
      if (req.url.path == '/api/v1/p1/presence' && req.method == 'DELETE') {
        presenceLeft = true;
        return http.Response('{"ok":true}', 200);
      }
      return http.Response('{}', 200);
    });

    final wrapper = await BackenlyFlutter.initialize(
      projectId: 'p1',
      apiKey: 'k1',
      apiUrl: 'https://backenly.test',
      httpClient: mockClient,
    );

    expect(wrapper.client.userToken, 'saved_jwt');

    await wrapper.client.presence.join('u1', {'name': 'Ada'});
    expect(wrapper.client.presence.currentUserId, 'u1');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    await tester.pump();

    expect(presenceLeft, isTrue);
    await wrapper.dispose();
  });
}
