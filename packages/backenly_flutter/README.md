# backenly_flutter

Flutter integration for [`backenly`](../backenly):

- **`SecureTokenStorage`** — stores end-user JWTs in Keychain (iOS/macOS) and EncryptedSharedPreferences/Keystore (Android) via `flutter_secure_storage`.
- **`BackenlyFlutter.initialize(...)`** — initializes a shared `BackenlyClient`, hydrates any persisted session token, and hooks `AppLifecycleListener` to call `presence.leave()` when the app goes inactive/detached.

## Usage

```dart
import 'package:backenly_flutter/backenly_flutter.dart';
import 'package:flutter/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await BackenlyFlutter.initialize(
    projectId: 'YOUR_PROJECT_ID',
    apiKey: 'YOUR_CLIENT_KEY',
  );

  final posts = await BackenlyFlutter.instance.client.table('posts').list();
  runApp(MyApp(posts: posts));
}
```
