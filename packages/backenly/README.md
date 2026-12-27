# backenly (Dart SDK)

Pure Dart client SDK for [Backenly](https://backenly.com) — database, auth, storage, realtime SSE, presence, broadcast, and RPC. Works on Dart VM, CLI, servers, and Flutter (iOS, Android, Web, Desktop).

For Flutter secure token storage and lifecycle-aware presence cleanup, also add [`backenly_flutter`](../backenly_flutter).

## Usage

```dart
import 'package:backenly/backenly.dart';

final backend = createClient(
  projectId: 'YOUR_PROJECT_ID',
  apiKey: 'YOUR_CLIENT_KEY',
);

// Simple table API
final posts = await backend.table('posts').list(
  where: {'published': true},
  orderBy: 'createdAt',
  order: 'desc',
  limit: 20,
);

// Fluent QueryBuilder
final res = await backend
    .from('posts')
    .select('id, title')
    .eq('published', true)
    .gte('views', 100)
    .order('createdAt', ascending: false)
    .limit(10)
    .execute();

// Realtime Stream
final sub = backend.realtime.tableStream('messages').listen((event) {
  if (event is DBChangeEvent) {
    print('${event.type}: ${event.data}');
  }
});

// RPC & Broadcast
final slot = await backend.rpc('reserve_slot', args: {'p_slot_id': 's1'});
await backend.broadcast('typing', {'userId': 'u1'});
```
