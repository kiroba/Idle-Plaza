import 'idle_store.dart';
import 'spades/net/identity.dart';

/// Idle Plaza's key-value store as the slot for the Spades player key.
///
/// The key is kept exactly like the app's other local data (the same
/// SQLite key-value table as the saved Spades game and idle progress),
/// but reads and writes go through the store's strict path: if storage
/// cannot open or a query fails, that throws instead of looking like
/// "no key saved yet". There is deliberately no in-memory fallback — a
/// key that lives only until the app closes would make this phone a
/// different player next launch, silently.
///
/// TODO(identity): move to omni_identity_kit when it ships.
class IdleStoreSpadesKeySlot implements SpadesKeySlot {
  IdleStoreSpadesKeySlot([IdleStore? store]) : _store = store ?? IdleStore();

  final IdleStore _store;
  Future<void>? _opening;

  bool get isPersistent => _store.isPersistent;

  Future<void> _open() => _opening ??= _store.open();

  @override
  Future<String?> read() async {
    await _open();
    return _store.readStrict(SpadesIdentity.storeKey);
  }

  @override
  Future<void> write(String value) async {
    await _open();
    await _store.writeStrict(SpadesIdentity.storeKey, value);
  }
}
