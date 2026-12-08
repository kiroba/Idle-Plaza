import 'dart:async';

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart'
    show
        BottomActionBarConfig,
        CategoryViewConfig,
        Config,
        EmojiPicker,
        EmojiViewConfig,
        RecentTabBehavior,
        SearchViewConfig,
        SkinToneConfig;
import 'package:flutter/material.dart';

import 'src/spades/net/table_talk.dart';

/// ============================================================================
/// SPADES LOUNGE — table talk: the chat box and the full emoji picker
/// ============================================================================
/// Approved sketch (Dec 7, 2026): the chat box sits under the table and is
/// labelled so it is clear everyone can see it, players and spectators. The
/// Emoji button opens the FULL emoji picker; a tapped emoji lands as a
/// reaction at the table. No private or players-only chat.
/// ============================================================================

/// The label the approved sketch puts on the chat box at an online table.
const String spadesChatLabel = 'Chat — visible to players + spectators';

const Color _panel = Color(0xFF16162A);
const Color _teal = Color(0xFF03DAC6);

/// Table talk for a game against bots on this phone: nobody else is there,
/// so lines stay on this phone. Same shape as an online table's talk.
class LocalSpadesTalk implements SpadesTalkSource {
  final List<SpadesTalkLine> _lines = [];
  final _out = StreamController<SpadesTalkLine>.broadcast();
  int _n = 0;

  @override
  List<SpadesTalkLine> get talk => List.unmodifiable(_lines);

  @override
  Stream<SpadesTalkLine> get talkLines => _out.stream;

  void _add(SpadesTalkKind kind, String? text) {
    if (text == null) return;
    final line = SpadesTalkLine(
      n: ++_n,
      kind: kind,
      seat: 0,
      name: 'You',
      text: text,
      atMs: DateTime.now().millisecondsSinceEpoch,
    );
    spadesAddTalk(_lines, line);
    if (!_out.isClosed) _out.add(line);
  }

  @override
  void say(String text) => _add(SpadesTalkKind.chat, spadesCleanChat(text));

  @override
  void react(String emoji) =>
      _add(SpadesTalkKind.react, spadesCleanEmoji(emoji));

  Future<void> dispose() => _out.close();
}

/// Opens the full emoji picker in a bottom sheet; resolves to the tapped
/// emoji, or null if the sheet was closed.
Future<String?> showSpadesEmojiPicker(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: const Color(0xFF1A1A2E),
    builder: (sheet) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              'React at the table',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          SizedBox(
            key: const ValueKey('emoji-picker'),
            height: 340,
            child: EmojiPicker(
              onEmojiSelected: (_, emoji) =>
                  Navigator.of(sheet).pop(emoji.emoji),
              config: const Config(
                height: 340,
                checkPlatformCompatibility: true,
                emojiViewConfig: EmojiViewConfig(
                  backgroundColor: Color(0xFF1A1A2E),
                  columns: 8,
                  emojiSizeMax: 28,
                ),
                categoryViewConfig: CategoryViewConfig(
                  // First tab shows popular emoji until there are recents.
                  recentTabBehavior: RecentTabBehavior.POPULAR,
                  backgroundColor: Color(0xFF16162A),
                  indicatorColor: _teal,
                  iconColorSelected: _teal,
                ),
                skinToneConfig: SkinToneConfig(),
                bottomActionBarConfig: BottomActionBarConfig(
                  backgroundColor: Color(0xFF16162A),
                  buttonColor: Color(0xFF16162A),
                  buttonIconColor: Colors.white70,
                  showBackspaceButton: false,
                ),
                searchViewConfig: SearchViewConfig(
                  backgroundColor: Color(0xFF1A1A2E),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The chat box under the table: the label, the recent lines, then the
/// Emoji button, the text field and Send.
class SpadesChatBox extends StatefulWidget {
  const SpadesChatBox({
    super.key,
    required this.source,
    required this.label,
    required this.whoOf,
    this.compact = false,
    this.canSend = true,
  });

  final SpadesTalkSource source;

  /// The words over the box ([spadesChatLabel] at an online table).
  final String label;

  /// How a line's sender is shown ("You", a name, "Ann (watching)").
  final String Function(SpadesTalkLine line) whoOf;

  /// Fewer lines (landscape).
  final bool compact;
  final bool canSend;

  @override
  State<SpadesChatBox> createState() => _SpadesChatBoxState();
}

class _SpadesChatBoxState extends State<SpadesChatBox> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  StreamSubscription<SpadesTalkLine>? _sub;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(SpadesChatBox old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) {
      _sub?.cancel();
      _listen();
    }
  }

  void _listen() {
    _sub = widget.source.talkLines.listen((_) {
      if (!mounted) return;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send() {
    final t = _text.text;
    if (spadesCleanChat(t) == null) return;
    widget.source.say(t);
    _text.clear();
  }

  Future<void> _emoji() async {
    final e = await showSpadesEmojiPicker(context);
    if (e != null) widget.source.react(e);
  }

  @override
  Widget build(BuildContext context) {
    final lines = widget.source.talk;
    final shown = widget.compact ? 2 : 3;
    return Container(
      key: const ValueKey('spades-chat'),
      color: _panel,
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.label,
            key: const ValueKey('spades-chat-label'),
            style: const TextStyle(fontSize: 11, color: Colors.white60),
          ),
          SizedBox(
            height: 18.0 * shown,
            child: lines.isEmpty
                ? const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'No messages yet.',
                      style: TextStyle(fontSize: 13, color: Colors.white38),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    itemCount: lines.length,
                    itemExtent: 18,
                    itemBuilder: (_, i) {
                      final l = lines[i];
                      return Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '${widget.whoOf(l)}: ',
                              style: TextStyle(
                                color: l.fromSpectator
                                    ? Colors.amberAccent
                                    : _teal,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            TextSpan(
                              text: l.kind == SpadesTalkKind.react
                                  ? 'reacted ${l.text}'
                                  : l.text,
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      );
                    },
                  ),
          ),
          if (widget.canSend)
            Row(
              children: [
                SizedBox(
                  height: 44,
                  child: OutlinedButton(
                    key: const ValueKey('spades-emoji'),
                    onPressed: _emoji,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text(
                      'Emoji ☺',
                      style: TextStyle(fontSize: 14),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: TextField(
                      key: const ValueKey('spades-chat-field'),
                      controller: _text,
                      maxLength: spadesChatMaxChars,
                      maxLines: 1,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        hintText: 'Say something to the table',
                        counterText: '',
                        isDense: true,
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                SizedBox(
                  height: 44,
                  child: FilledButton(
                    key: const ValueKey('spades-chat-send'),
                    onPressed: _send,
                    child: const Text('Send'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Reactions landing at the table: each new emoji pops up near the seat
/// that sent it (or at the rail for a spectator) and fades out.
class SpadesReactionLayer extends StatefulWidget {
  const SpadesReactionLayer({
    super.key,
    required this.source,
    required this.spotOf,
  });

  final SpadesTalkSource source;

  /// Where on the felt a line's reaction lands.
  final Alignment Function(SpadesTalkLine line) spotOf;

  @override
  State<SpadesReactionLayer> createState() => _SpadesReactionLayerState();
}

class _SpadesReactionLayerState extends State<SpadesReactionLayer> {
  final List<SpadesTalkLine> _live = [];
  StreamSubscription<SpadesTalkLine>? _sub;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(SpadesReactionLayer old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) {
      _sub?.cancel();
      _listen();
    }
  }

  void _listen() {
    _sub = widget.source.talkLines.listen((l) {
      if (l.kind != SpadesTalkKind.react || !mounted) return;
      setState(() {
        _live.add(l);
        if (_live.length > 6) _live.removeAt(0);
      });
      Timer(const Duration(milliseconds: 2400), () {
        if (mounted) setState(() => _live.remove(l));
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        children: [
          for (final l in _live)
            Align(
              key: ValueKey('reaction-${l.n}'),
              alignment: widget.spotOf(l),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 2400),
                builder: (_, t, child) => Opacity(
                  opacity: t < 0.75 ? 1 : (1 - t) * 4,
                  child: Transform.translate(
                    offset: Offset(0, -24 * t),
                    child: Transform.scale(
                      scale: t < 0.15 ? 0.6 + t * 2.6 : 1,
                      child: child,
                    ),
                  ),
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Text(l.text, style: const TextStyle(fontSize: 34)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
