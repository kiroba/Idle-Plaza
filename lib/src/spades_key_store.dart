import 'idle_store.dart';
import 'spades/net/identity.dart';

/// Idle Plaza's key-value store as the slot for the Spades player key.
///
/// The key is kept exactly like the app's other local data (the same
/// SQLite key-value table as the saved Spades game and idle progress). If
/// the store can't open, the key lives in memory for this run only.
///
/// TODO(identity): move to omni_identity_kit when it ships.
class IdleStoreSpadesKeySlot implements SpadesKeySlot {
  IdleStoreSpadesKeySlot([IdleStore? store]) : _store = store ?? IdleStore();

  final IdleStore _store;
  Future<void>? _opening;
  String? _memory;

  bool get isPersistent => _store.isPersistent;

  Future<void> _open() => _opening ??= _store.open();

  @override
  Future<String?> read() async {
    await _open();
    return _store.isPersistent ? _store.read(SpadesIdentity.storeKey) : _memory;
  }

  @override
  Future<void> write(String value) async {
    await _open();
    _memory = value;
    await _store.write(SpadesIdentity.storeKey, value);
  }
}
