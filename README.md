# Backenly Dart & Flutter SDK

Official Dart and Flutter SDKs for [Backenly](https://backenly.com) — database, auth, storage, realtime SSE, presence, broadcast, and RPC.

## Packages

| Package | Description |
|---|---|
| [`backenly`](packages/backenly) | Pure Dart client SDK (`Future`/`Stream` APIs, works on Dart VM, servers, and Flutter Web/Mobile) |
| [`backenly_flutter`](packages/backenly_flutter) | Flutter wrapper adding secure Keychain/EncryptedSharedPreferences token storage and app-lifecycle presence cleanup |

## Quickstart

```dart
import 'package:backenly/backenly.dart';

final backend = createClient(
  projectId: 'YOUR_PROJECT_ID',
  apiKey: 'YOUR_CLIENT_KEY',
);

final posts = await backend.from('posts').select().eq('published', true).execute();
```

## Contributing

Fork this repository, make your change on a branch, and open a pull request against `main`.

## License

[MIT](./LICENSE)
