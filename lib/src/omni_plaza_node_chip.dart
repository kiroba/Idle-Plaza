import 'package:flutter/material.dart';

import 'omni_plaza_node.dart';

/// The small Omni Plaza node status line in the Plaza Hub: scene first,
/// overlays minimal (Plaza Layout Law). One quiet chip; the detail, a
/// recheck, and the token paste live behind a tap. No new tab, and a
/// missing node never nags — the app is whole without it.
class OmniPlazaNodeChip extends StatefulWidget {
  final OmniPlazaNode node;

  const OmniPlazaNodeChip({super.key, required this.node});

  @override
  State<OmniPlazaNodeChip> createState() => _OmniPlazaNodeChipState();
}

class _OmniPlazaNodeChipState extends State<OmniPlazaNodeChip> {
  @override
  void initState() {
    super.initState();
    widget.node.refresh();
  }

  Color _dotColor(OmniPlazaNodeState state) {
    switch (state) {
      case OmniPlazaNodeState.connected:
        return const Color(0xFF03DAC6);
      case OmniPlazaNodeState.wrongKey:
      case OmniPlazaNodeState.refused:
      case OmniPlazaNodeState.error:
        return Colors.orangeAccent;
      case OmniPlazaNodeState.checking:
      case OmniPlazaNodeState.notAnswering:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<OmniPlazaNodeStatus>(
      valueListenable: widget.node.status,
      builder: (context, status, _) => Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          avatar: Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: _dotColor(status.state),
              shape: BoxShape.circle,
            ),
          ),
          label: Text(status.words, style: const TextStyle(fontSize: 12)),
          onPressed: () => _showDetail(context),
        ),
      ),
    );
  }

  void _showDetail(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => _OmniPlazaNodeDetail(node: widget.node),
    );
  }
}

class _OmniPlazaNodeDetail extends StatefulWidget {
  final OmniPlazaNode node;

  const _OmniPlazaNodeDetail({required this.node});

  @override
  State<_OmniPlazaNodeDetail> createState() => _OmniPlazaNodeDetailState();
}

class _OmniPlazaNodeDetailState extends State<_OmniPlazaNodeDetail> {
  final TextEditingController _tokenField = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _tokenField.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    await action();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: ValueListenableBuilder<OmniPlazaNodeStatus>(
          valueListenable: widget.node.status,
          builder: (context, status, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                status.words,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                status.explanation,
                style: const TextStyle(
                    fontSize: 13, color: Colors.grey, height: 1.4),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _tokenField,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: widget.node.hasToken
                      ? 'Node token (one is saved; paste to replace)'
                      : 'Node token from Connect apps',
                  helperText:
                      'Only needed when the node asks for a key. Kept in '
                      'secure storage on this phone, sent only to the node '
                      'on this phone.',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                              await widget.node.saveToken(_tokenField.text);
                              _tokenField.clear();
                            }),
                    child: const Text('Save token & check'),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed:
                        _busy ? null : () => _run(() => widget.node.refresh()),
                    child: const Text('Check again'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
