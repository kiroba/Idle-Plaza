/// What an online table screen talks to: one seat at a hosted table.
///
/// The host phone's own seat ([SpadesTableHost.local]) and a guest
/// ([SpadesTableGuest]) both implement it, so the screen draws the same way
/// on every phone and never touches the engine directly.
library spades_net_client;

import '../cards.dart';
import 'lobby.dart';
import 'table_state.dart';
import 'table_talk.dart';

enum SpadesTableStatus { lobby, playing, ended }

/// Table talk ([SpadesTalkSource]) is part of every seat: the chat box and
/// emoji reactions, seen by every player and every spectator.
abstract class SpadesTableClient implements SpadesTalkSource {
  bool get isHost;

  /// This phone's seat (it can change in the lobby).
  int get seat;
  SpadesLobby get lobby;

  /// The table as this seat sees it; null until the game starts.
  SpadesTableState? get state;
  SpadesTableStatus get status;

  /// Why the table ended (game over, host left, ...), once [status] is
  /// [SpadesTableStatus.ended].
  String? get endedReason;

  /// The host's reason for the last refused move, cleared by the next state.
  String? get lastError;

  /// Fires after any change to [lobby], [state], [status] or [lastError].
  Stream<void> get changes;

  void bid(int n);
  void play(Card card);

  /// Ask to move to an open seat (lobby only).
  void requestSeat(int seat);

  /// Leave the table (a guest) or close it (the host).
  Future<void> leave();
}

/// "Waiting for East" style text for whoever is on turn, or null.
String? spadesWaitingFor(SpadesTableClient c) {
  final st = c.state;
  final turn = st?.turn;
  if (st == null || turn == null || turn == c.seat) return null;
  final s = c.lobby.seats[turn];
  final who = s.isHuman
      ? (s.botStandIn ? '${s.name} (bot)' : s.name)
      : 'Bot ${turn + 1}';
  return 'Waiting for $who';
}
