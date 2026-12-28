import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Saves Idle Plaza progress on this phone (a small key-value table in SQLite).
/// If the database can't open, the app keeps working in memory and says so.
class IdleStore {
  Database? _db;
  bool get isPersistent => _db != null;

  Future<void> open() async {
    try {
      final dir = await getDatabasesPath();
      _db = await openDatabase(
        p.join(dir, 'idle_plaza.db'),
        version: 1,
        onCreate: (db, _) => db.execute('CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT NOT NULL)'),
      );
    } catch (_) {
      _db = null;
    }
  }

  Future<String?> read(String key) async {
    final db = _db;
    if (db == null) return null;
    try {
      final rows = await db.query('kv', columns: ['v'], where: 'k = ?', whereArgs: [key], limit: 1);
      return rows.isEmpty ? null : rows.first['v'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String key, String value) async {
    final db = _db;
    if (db == null) return;
    try {
      await db.insert('kv', {'k': key, 'v': value}, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (_) {}
  }

  /// Like [read], but failures throw instead of looking like "nothing
  /// saved". For values where that difference matters — the Spades
  /// player key, where a read failure mistaken for a first launch would
  /// mint a replacement identity. Null still means genuinely absent.
  Future<String?> readStrict(String key) async {
    final db = _db;
    if (db == null) {
      throw StateError('Idle Plaza storage is unavailable on this phone.');
    }
    final rows = await db.query(
      'kv',
      columns: ['v'],
      where: 'k = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['v'] as String?;
  }

  /// Like [write], but failures throw instead of being swallowed. See
  /// [readStrict].
  Future<void> writeStrict(String key, String value) async {
    final db = _db;
    if (db == null) {
      throw StateError('Idle Plaza storage is unavailable on this phone.');
    }
    await db.insert('kv', {
      'k': key,
      'v': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
