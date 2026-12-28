/// Who a player is on the Spades table protocol: an Ed25519 public key.
///
/// Plain Dart. Idle Plaza keeps its own minimal player key for Spades: a
/// 32-byte Ed25519 seed made once on this phone and stored the same way the
/// app stores its other local data (the Idle Plaza key-value store; see
/// [SpadesKeySlot] and `IdleStoreSpadesKeySlot`).
/// [SpadesIdentity.loadExisting] reads it and never creates one;
/// [SpadesIdentity.createAndSave] is the separate, explicit first-time
/// creation. A saved value that cannot be read or understood is never
/// replaced silently: loading stops with a [SpadesIdentityError] and the
/// saved bytes are left exactly as they were, so recovery stays possible.
///
/// TODO(identity): migrate to omni_identity_kit once that package exists,
/// so Spades uses the same player key as the rest of the Omniverse. Until
/// then this key is Idle Plaza's own and is not shared with other apps.
library spades_net_identity;

import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Where the player key's seed is kept. The app backs it with the Idle
/// Plaza key-value store; tests use [MemorySpadesKeySlot].
///
/// Implementations must throw when storage cannot be read or written.
/// Returning null means "nothing was ever saved here" and nothing else:
/// a read failure reported as null would look like a first launch and
/// mint a replacement identity over the real one.
abstract class SpadesKeySlot {
  Future<String?> read();
  Future<void> write(String value);
}

/// Why a saved Spades identity could not be loaded or created.
enum SpadesIdentityProblem {
  /// Something is saved, but it is not a readable 32-byte seed.
  corruptSaved,

  /// The saved seed could not be read at all.
  readFailed,

  /// A new seed could not be saved (or could not be read back) intact.
  writeFailed,
}

/// A saved Spades identity that must not be silently replaced.
///
/// [message] is plain words for the player; [cause] is the storage error
/// underneath, when there is one. Throwing this never changes what is
/// saved.
class SpadesIdentityError implements Exception {
  const SpadesIdentityError(this.problem, this.message, {this.cause});

  final SpadesIdentityProblem problem;
  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

/// An in-memory key slot (tests only: a key kept here lasts until the
/// app closes, so the app itself never falls back to it).
class MemorySpadesKeySlot implements SpadesKeySlot {
  MemorySpadesKeySlot([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}

/// Signs exact bytes with this phone's Ed25519 key; returns a 128-char hex
/// signature.
typedef SpadesSign = Future<String> Function(List<int> bytes);

class SpadesIdentity {
  const SpadesIdentity({
    required this.pubkeyHex,
    required this.sign,
    this.displayName = '',
  });

  /// Raw Ed25519 public key, 64 lowercase hex chars.
  final String pubkeyHex;
  final SpadesSign sign;

  /// The name shown at the table (may be empty; the key's short id is used).
  final String displayName;

  /// First 4 + last 4 hex chars of the key.
  String get shortId => shortKey(pubkeyHex);

  /// [displayName], or a short id when there is none.
  String get name =>
      displayName.trim().isEmpty ? 'Player $shortId' : displayName.trim();

  SpadesIdentity withName(String name) =>
      SpadesIdentity(pubkeyHex: pubkeyHex, sign: sign, displayName: name);

  /// An identity from a 32-byte Ed25519 seed (tests; no storage).
  static Future<SpadesIdentity> fromSeed(
    List<int> seed, {
    String displayName = '',
  }) async {
    if (seed.length != 32) throw ArgumentError('seed must be 32 bytes');
    final algo = Ed25519();
    final kp = await algo.newKeyPairFromSeed(seed);
    final pub = await kp.extractPublicKey();
    return SpadesIdentity(
      pubkeyHex: spadesHex(pub.bytes),
      displayName: displayName,
      sign: (bytes) async =>
          spadesHex((await algo.sign(bytes, keyPair: kp)).bytes),
    );
  }

  /// The key-value store key the seed is saved under.
  static const String storeKey = 'spades.identity.v1';

  /// This phone's saved Spades player, or null when nothing was ever
  /// saved in [slot] (a genuine first use).
  ///
  /// Never creates or overwrites anything. A saved value that is not a
  /// readable seed throws [SpadesIdentityError] with
  /// [SpadesIdentityProblem.corruptSaved], and a storage read failure
  /// throws with [SpadesIdentityProblem.readFailed] — neither is treated
  /// as "no identity yet", because replacing the key would silently make
  /// this phone a different player.
  static Future<SpadesIdentity?> loadExisting(
    SpadesKeySlot slot, {
    String displayName = '',
  }) async {
    final saved = await _readSaved(slot);
    if (saved == null) return null;
    if (!isSpadesHex(saved, 64)) {
      throw const SpadesIdentityError(
        SpadesIdentityProblem.corruptSaved,
        'Your saved Spades player key could not be read, so it was left '
        'exactly as it is and no new key was made. This phone cannot '
        'host, join, or watch a table until that key is recovered.',
      );
    }
    return fromSeed(spadesUnhex(saved), displayName: displayName);
  }

  /// Explicit first-time creation: makes a fresh random seed, saves it to
  /// [slot], and reads it back to prove it stuck before returning it.
  ///
  /// Refuses to overwrite anything already saved: a readable saved key is
  /// loaded and returned unchanged, and an unreadable one throws
  /// [SpadesIdentityProblem.corruptSaved] with its bytes untouched.
  /// Replacing an existing identity is a deliberate recovery choice, not
  /// something creation does on the side. A write that fails, or that
  /// cannot be read back intact, throws
  /// [SpadesIdentityProblem.writeFailed] instead of handing out a key
  /// this phone would not recognize next launch.
  static Future<SpadesIdentity> createAndSave(
    SpadesKeySlot slot, {
    String displayName = '',
  }) async {
    final existing = await loadExisting(slot, displayName: displayName);
    if (existing != null) return existing;
    final seedHex = randomSpadesHex(32);
    try {
      await slot.write(seedHex);
    } catch (e) {
      throw SpadesIdentityError(
        SpadesIdentityProblem.writeFailed,
        'Your new Spades player key could not be saved on this phone, '
        'so it was not used. Nothing was changed.',
        cause: e,
      );
    }
    String? readBack;
    try {
      readBack = await slot.read();
    } catch (e) {
      throw SpadesIdentityError(
        SpadesIdentityProblem.writeFailed,
        'Your new Spades player key could not be read back after '
        'saving, so it was not used.',
        cause: e,
      );
    }
    if (readBack != seedHex) {
      throw const SpadesIdentityError(
        SpadesIdentityProblem.writeFailed,
        'Your new Spades player key did not save intact on this phone, '
        'so it was not used.',
      );
    }
    return fromSeed(spadesUnhex(seedHex), displayName: displayName);
  }

  static Future<String?> _readSaved(SpadesKeySlot slot) async {
    try {
      return await slot.read();
    } on SpadesIdentityError {
      rethrow;
    } catch (e) {
      throw SpadesIdentityError(
        SpadesIdentityProblem.readFailed,
        'Your saved Spades player key could not be read, so nothing was '
        'changed and no new key was made.',
        cause: e,
      );
    }
  }

  /// A throwaway identity with a random seed (tests).
  static Future<SpadesIdentity> random({String displayName = ''}) {
    final r = Random.secure();
    return fromSeed(
      List<int>.generate(32, (_) => r.nextInt(256)),
      displayName: displayName,
    );
  }
}

String shortKey(String hex) => hex.length < 8
    ? hex
    : '${hex.substring(0, 4)}…${hex.substring(hex.length - 4)}';

String spadesHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

List<int> spadesUnhex(String hex) {
  if (hex.length.isOdd) throw const FormatException('odd hex');
  return [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}

/// Whether [s] is exactly [length] lowercase hex chars.
bool isSpadesHex(Object? s, int length) =>
    s is String &&
    s.length == length &&
    s.codeUnits.every(
      (c) => (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66),
    );

/// Random lowercase hex of [bytes] bytes from a secure source.
String randomSpadesHex(int bytes) {
  final r = Random.secure();
  return spadesHex(List<int>.generate(bytes, (_) => r.nextInt(256)));
}

/// Verifies an Ed25519 signature over [message] against [pubkeyHex].
/// Returns false for malformed keys or signatures instead of throwing.
Future<bool> spadesVerify(
  List<int> message,
  String signatureHex,
  String pubkeyHex,
) async {
  try {
    if (!isSpadesHex(pubkeyHex, 64) || !isSpadesHex(signatureHex, 128)) {
      return false;
    }
    return await Ed25519().verify(
      message,
      signature: Signature(
        spadesUnhex(signatureHex),
        publicKey: SimplePublicKey(
          spadesUnhex(pubkeyHex),
          type: KeyPairType.ed25519,
        ),
      ),
    );
  } catch (_) {
    return false;
  }
}
