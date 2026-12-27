import 'dart:async';

/// Pluggable persistence interface for the signed-in end-user JWT.
abstract interface class TokenStorage {
  FutureOr<String?> get();
  FutureOr<void> set(String? token);
}

/// Default in-memory [TokenStorage].
class MemoryTokenStorage implements TokenStorage {
  String? _token;

  MemoryTokenStorage([this._token]);

  @override
  String? get() => _token;

  @override
  void set(String? token) {
    _token = token;
  }
}
