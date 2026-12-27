import 'dart:async';

import 'package:backenly/backenly.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'secure_token_storage.dart';

/// Flutter-managed wrapper around [BackenlyClient] with secure token persistence
/// and automatic [AppLifecycleListener] presence cleanup.
class BackenlyFlutter {
  static BackenlyFlutter? _instance;

  final BackenlyClient client;
  AppLifecycleListener? _lifecycleListener;

  BackenlyFlutter._(this.client, {bool leavePresenceOnDetach = true}) {
    if (leavePresenceOnDetach) {
      _lifecycleListener = AppLifecycleListener(
        onDetach: () {
          unawaited(client.presence.leave());
        },
        onPause: () {
          unawaited(client.presence.leave());
        },
      );
    }
  }

  /// Return the initialized singleton instance.
  static BackenlyFlutter get instance {
    final current = _instance;
    if (current == null) {
      throw StateError(
        'BackenlyFlutter has not been initialized. Call BackenlyFlutter.initialize() first.',
      );
    }
    return current;
  }

  /// Initialize [BackenlyFlutter.instance] and hydrate any saved end-user JWT.
  static Future<BackenlyFlutter> initialize({
    required String projectId,
    String? apiKey,
    String apiUrl = 'https://backenly.com',
    TokenStorage? tokenStorage,
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 30),
    bool leavePresenceOnDetach = true,
  }) async {
    await _instance?.dispose();

    final storage = tokenStorage ?? SecureTokenStorage();
    final client = BackenlyClient(
      projectId: projectId,
      apiKey: apiKey,
      apiUrl: apiUrl,
      tokenStorage: storage,
      httpClient: httpClient,
      timeout: timeout,
    );

    await client.loadUserToken();

    final wrapper = BackenlyFlutter._(
      client,
      leavePresenceOnDetach: leavePresenceOnDetach,
    );
    _instance = wrapper;
    return wrapper;
  }

  /// Dispose lifecycle listeners and close the underlying [BackenlyClient].
  Future<void> dispose() async {
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    await client.close();
    if (identical(_instance, this)) {
      _instance = null;
    }
  }
}
