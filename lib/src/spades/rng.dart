/// A small seeded random number generator for Spades deals.
///
/// Same seed, same sequence, on every platform: it only uses 32-bit integer
/// math with products kept under 2^53, so the Dart VM and dart2js agree. This
/// is what makes deals reproducible for tests and replays. It is NOT a secure
/// RNG; online play that needs fair, unpredictable deals must seed it from a
/// secure source (or a shared commit-reveal seed).
library spades_rng;

class SpadesRng {
  SpadesRng(int seed) : _state = seed & 0xFFFFFFFF;

  int _state;

  /// Multiplies two 32-bit values mod 2^32 without overflowing a double.
  static int _imul(int a, int b) {
    final ah = (a >>> 16) & 0xFFFF;
    final al = a & 0xFFFF;
    final bh = (b >>> 16) & 0xFFFF;
    final bl = b & 0xFFFF;
    return (al * bl + ((((ah * bl + al * bh) & 0xFFFF) << 16) & 0xFFFFFFFF)) &
        0xFFFFFFFF;
  }

  /// Next unsigned 32-bit value (mulberry32).
  int nextUint32() {
    _state = (_state + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _state;
    t = _imul(t ^ (t >>> 15), t | 1);
    t = (t ^ ((t + _imul(t ^ (t >>> 7), t | 61)) & 0xFFFFFFFF)) & 0xFFFFFFFF;
    return (t ^ (t >>> 14)) & 0xFFFFFFFF;
  }

  /// A value in 0 <= n < [max].
  int nextInt(int max) {
    if (max <= 0) throw ArgumentError.value(max, 'max', 'must be positive');
    return (nextUint32() / 4294967296.0 * max).floor();
  }

  /// Fisher-Yates shuffle in place.
  void shuffle<T>(List<T> list) {
    for (var i = list.length - 1; i > 0; i--) {
      final j = nextInt(i + 1);
      final tmp = list[i];
      list[i] = list[j];
      list[j] = tmp;
    }
  }
}
