/// Who a player is on the Spades table protocol: an Ed25519 public key.
///
/// Plain Dart. Idle Plaza keeps its own minimal player key for Spades: a
/// 32-byte Ed25519 seed made once on this phone and stored the same way the
/// app stores its other local data (the Idle Plaza key-value store; see
/// [SpadesKeySlot] and `IdleStoreSpadesKeySlot`). [SpadesIdentity.loadOrCreate]
/// reads it, or makes and saves a new one on first use.
///
/// TODO(identity): migrate to omni_identity_kit once that package exists,
/// so Spades uses the same player key as the rest of the Omniverse. Until
/// then this key is Idle Plaza's own and is not shared with other apps.
library spades_net_identity;

import 'dart:math';

import 'package:cryptography/cryptography.dart';

/// Where the player key's seed is kept. The app backs it with the Idle
/// Plaza key-value store; tests use [MemorySpadesKeySlot].
abstract class SpadesKeySlot {
  Future<String?> read();
  Future<void> write(String value);
}

/// An in-memory key slot (tests, and a fallback when there is no storage:
/// the key then lasts until the app closes).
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

  /// This phone's Spades player: the seed in [slot] (64 hex), or a fresh
  /// random seed that is saved to [slot] first. A slot holding something
  /// unreadable is replaced with a new key.
  static Future<SpadesIdentity> loadOrCreate(
    SpadesKeySlot slot, {
    String displayName = '',
  }) async {
    String? saved;
    try {
      saved = await slot.read();
    } catch (_) {
      saved = null;
    }
    if (isSpadesHex(saved, 64)) {
      return fromSeed(spadesUnhex(saved!), displayName: displayName);
    }
    final seedHex = randomSpadesHex(32);
    try {
      await slot.write(seedHex);
    } catch (_) {}
    return fromSeed(spadesUnhex(seedHex), displayName: displayName);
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
