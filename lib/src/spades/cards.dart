/// Cards and the 52-card deck for Spades. Plain Dart, no Flutter.
library spades_cards;

/// The four suits. Spades are always trump.
enum Suit { clubs, diamonds, hearts, spades }

extension SuitLabel on Suit {
  /// One-letter code used by [Card.toString] and [Card.parse].
  String get letter => const ['C', 'D', 'H', 'S'][index];
}

/// A playing card. [rank] runs 2..14 (11 = J, 12 = Q, 13 = K, 14 = A).
class Card implements Comparable<Card> {
  const Card(this.suit, this.rank)
    : assert(rank >= 2 && rank <= 14, 'rank must be 2..14');

  final Suit suit;
  final int rank;

  bool get isSpade => suit == Suit.spades;

  static const _rankLetters = {10: 'T', 11: 'J', 12: 'Q', 13: 'K', 14: 'A'};

  /// Short code such as `AS`, `TH` or `2C`.
  String get code => '${_rankLetters[rank] ?? '$rank'}${suit.letter}';

  /// Parses a short code (`AS`, `TH`, `10H`, `2C`), case-insensitive.
  static Card parse(String code) {
    final c = code.trim().toUpperCase();
    if (c.length < 2) throw FormatException('Bad card code: $code');
    final suitLetter = c[c.length - 1];
    final rankText = c.substring(0, c.length - 1);
    final suitIndex = const ['C', 'D', 'H', 'S'].indexOf(suitLetter);
    if (suitIndex < 0) throw FormatException('Bad suit in card code: $code');
    int? rank;
    _rankLetters.forEach((r, l) {
      if (l == rankText) rank = r;
    });
    rank ??= int.tryParse(rankText);
    if (rank == null || rank! < 2 || rank! > 14) {
      throw FormatException('Bad rank in card code: $code');
    }
    return Card(Suit.values[suitIndex], rank!);
  }

  /// Sort order for showing a hand: by suit (clubs..spades), then by rank.
  @override
  int compareTo(Card other) => suit != other.suit
      ? suit.index.compareTo(other.suit.index)
      : rank.compareTo(other.rank);

  @override
  bool operator ==(Object other) =>
      other is Card && other.suit == suit && other.rank == rank;

  @override
  int get hashCode => suit.index * 16 + rank;

  @override
  String toString() => code;
}

/// A fresh, ordered 52-card deck (clubs 2..A, diamonds, hearts, spades).
List<Card> standardDeck() => [
  for (final s in Suit.values)
    for (var r = 2; r <= 14; r++) Card(s, r),
];
