/// Spades rules engine and bots, in plain Dart (no Flutter).
///
/// ```dart
/// final game = SpadesGame(seed: 42);
/// game.bid(game.currentTurn!, 3);
/// ```
library spades;

export 'bot.dart';
export 'cards.dart';
export 'game.dart';
export 'rng.dart';
export 'rules.dart';
export 'scoring.dart';
export 'session.dart';
