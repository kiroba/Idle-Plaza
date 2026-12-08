/// Table talk: the chat box and emoji reactions at a Spades table.
///
/// Ruled design (Dec 7, 2026): one chat per table, visible to BOTH the
/// players and anyone watching from a Plaza screen, for accountability.
/// There is no private, players-only or direct-message path, on purpose.
///
/// The host relays every line. A guest or spectator only ever sends its own
/// text or emoji; the host cleans it ([spadesCleanChat] /
/// [spadesCleanEmoji]), applies a per-sender rate limit
/// ([SpadesRateLimiter]), stamps who said it (seat or "watching") and sends
/// the same [SpadesTalkLine] to every seat and every spectator. Text is
/// plain text only: no markup is ever interpreted.
///
/// SECURITY: like every v1 LAN frame, chat is plaintext on the Wi-Fi:
/// anyone on the same network can read it. See lan_transport.dart.
library spades_net_table_talk;

/// Longest chat line the host relays, in characters (Unicode code points).
const int spadesChatMaxChars = 200;

/// Longest reaction (one emoji, including skin tone and ZWJ sequences), in
/// UTF-16 code units.
const int spadesEmojiMaxUnits = 32;

/// How many recent lines the host keeps and hands to anyone who joins or
/// walks up to watch.
const int spadesTalkHistory = 50;

/// Most spectators one table takes at once.
const int spadesMaxSpectators = 16;

/// Chat: a burst of 5 lines, then one more every 2 s, per sender.
const int spadesChatBurst = 5;
const Duration spadesChatRefill = Duration(seconds: 2);

/// Reactions: a burst of 8, then one more every second, per sender.
const int spadesReactBurst = 8;
const Duration spadesReactRefill = Duration(seconds: 1);

enum SpadesTalkKind { chat, react }

/// One line of table talk as the host relays it.
class SpadesTalkLine {
  const SpadesTalkLine({
    required this.n,
    required this.kind,
    required this.name,
    required this.text,
    required this.atMs,
    this.seat,
  });

  /// Host's running number for this table's talk (orders lines).
  final int n;
  final SpadesTalkKind kind;

  /// The sender's seat (0-3), or null for a spectator.
  final int? seat;

  /// The sender's display name, as the host knows it.
  final String name;

  /// The chat text, or the emoji for a reaction.
  final String text;

  /// Host clock, ms since epoch.
  final int atMs;

  bool get fromSpectator => seat == null;

  Map<String, Object?> toJson() => {
    'n': n,
    'k': kind.name,
    'seat': seat,
    'name': name,
    'text': text,
    'at': atMs,
  };

  /// Parses a relayed line. Re-cleans the text on the way in, so a line is
  /// plain, bounded text even if a host misbehaves.
  static SpadesTalkLine? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final n = raw['n'], k = raw['k'], seat = raw['seat'], at = raw['at'];
    final name = raw['name'], text = raw['text'];
    if (n is! int || at is! int || name is! String || text is! String) {
      return null;
    }
    final kind = k == 'chat'
        ? SpadesTalkKind.chat
        : k == 'react'
        ? SpadesTalkKind.react
        : null;
    if (kind == null) return null;
    if (seat != null && (seat is! int || seat < 0 || seat > 3)) return null;
    final clean = kind == SpadesTalkKind.chat
        ? spadesCleanChat(text)
        : spadesCleanEmoji(text);
    if (clean == null) return null;
    return SpadesTalkLine(
      n: n,
      kind: kind,
      seat: seat as int?,
      name: spadesCleanName(name) ?? 'Someone',
      text: clean,
      atMs: at,
    );
  }
}

bool _isControl(int r) =>
    r < 0x20 ||
    (r >= 0x7f && r < 0xa0) ||
    // Bidi overrides and isolates: they can make a line read backwards.
    (r >= 0x202a && r <= 0x202e) ||
    (r >= 0x2066 && r <= 0x2069) ||
    r == 0xfeff;

/// Cleans one chat line: control characters out, every run of whitespace
/// (newlines too) becomes one space, trimmed, at most [spadesChatMaxChars]
/// code points. Null when nothing is left.
String? spadesCleanChat(String raw, {int maxChars = spadesChatMaxChars}) {
  final out = StringBuffer();
  var space = false;
  var count = 0;
  for (final r in raw.runes) {
    final isSpace =
        r == 0x20 ||
        r == 0x09 ||
        r == 0x0a ||
        r == 0x0d ||
        r == 0xa0 ||
        r == 0x2028 ||
        r == 0x2029;
    if (isSpace) {
      space = out.isNotEmpty;
      continue;
    }
    if (_isControl(r)) continue;
    if (space) {
      if (count + 1 >= maxChars) break;
      out.write(' ');
      count++;
      space = false;
    }
    if (count >= maxChars) break;
    out.writeCharCode(r);
    count++;
  }
  final s = out.toString();
  return s.isEmpty ? null : s;
}

/// A display name: cleaned like chat, at most 24 code points.
String? spadesCleanName(String raw) => spadesCleanChat(raw, maxChars: 24);

/// Checks a reaction is one short emoji-looking string: no spaces, no
/// control characters, no letters, at most [spadesEmojiMaxUnits] UTF-16
/// units, and at least one character outside ASCII. Keycap emoji (1️⃣, #️⃣)
/// carry an ASCII digit, # or * and are allowed. Null when refused.
String? spadesCleanEmoji(String raw) {
  if (raw.isEmpty || raw.length > spadesEmojiMaxUnits) return null;
  var nonAscii = false;
  for (final r in raw.runes) {
    if (_isControl(r) || r == 0x20 || r == 0xa0) return null;
    if (r < 0x80) {
      final keycapBase =
          (r >= 0x30 && r <= 0x39) || r == 0x23 /* # */ || r == 0x2a /* * */;
      if (!keycapBase) return null;
    } else {
      nonAscii = true;
    }
  }
  return nonAscii ? raw : null;
}

/// A token bucket per sender: [burst] at once, then one more every
/// [refill]. [now] is injectable for tests.
class SpadesRateLimiter {
  SpadesRateLimiter({
    required this.burst,
    required this.refill,
    int Function()? now,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int burst;
  final Duration refill;
  final int Function() _now;
  final Map<String, ({double tokens, int atMs})> _buckets = {};

  /// Spends one token for [key]; false when [key] is over its limit.
  bool allow(String key) {
    final now = _now();
    final b = _buckets[key];
    var tokens = burst.toDouble();
    if (b != null) {
      final earned = (now - b.atMs) / refill.inMilliseconds;
      tokens = b.tokens + earned;
      if (tokens > burst) tokens = burst.toDouble();
    }
    if (tokens < 1) {
      _buckets[key] = (tokens: tokens, atMs: now);
      return false;
    }
    _buckets[key] = (tokens: tokens - 1, atMs: now);
    // Keep the map small: forget senders that have been quiet a long time.
    if (_buckets.length > 256) {
      _buckets.removeWhere(
        (_, v) => now - v.atMs > refill.inMilliseconds * burst * 4,
      );
    }
    return true;
  }

  void forget(String key) => _buckets.remove(key);
}

/// What a table screen needs for talk, whichever side of the table it is
/// on (a seat or a spectator).
abstract class SpadesTalkSource {
  /// Recent lines, oldest first (at most [spadesTalkHistory]).
  List<SpadesTalkLine> get talk;

  /// Each new line as it arrives (broadcast).
  Stream<SpadesTalkLine> get talkLines;

  /// Sends a chat line to the table (players and spectators see it).
  void say(String text);

  /// Sends an emoji reaction to the table.
  void react(String emoji);
}

/// Appends [line] to [history], keeping at most [spadesTalkHistory] lines
/// and ignoring a line number already held (a resend after a reconnect).
void spadesAddTalk(List<SpadesTalkLine> history, SpadesTalkLine line) {
  if (history.any((l) => l.n == line.n)) return;
  history.add(line);
  history.sort((a, b) => a.n.compareTo(b.n));
  if (history.length > spadesTalkHistory) {
    history.removeRange(0, history.length - spadesTalkHistory);
  }
}
