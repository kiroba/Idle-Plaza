import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'omni_plaza_node.dart';

/// The Omni Plaza node token in secure storage, the same way Brawler keeps
/// its node token. The value is only ever sent to the node on this phone as
/// a Bearer token; it is never logged or shown back.
class SecureNodeTokenStore implements NodeTokenStore {
  static const String _key = 'idle_plaza_omni_plaza_node_token_v1';

  final FlutterSecureStorage _store;

  const SecureNodeTokenStore([
    this._store = const FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true),
    ),
  ]);

  @override
  Future<String?> read() => _store.read(key: _key);

  @override
  Future<void> write(String value) => value.isEmpty
      ? _store.delete(key: _key)
      : _store.write(key: _key, value: value);
}
