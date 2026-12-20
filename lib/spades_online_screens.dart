import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'spades_table_screen.dart';
import 'src/idle_store.dart';
import 'src/multicast_lock.dart';
import 'src/spades/net/net.dart';
import 'src/spades/rules.dart';
import 'src/spades_key_store.dart';

/// ============================================================================
/// SPADES LOUNGE — online tables on the same Wi-Fi
/// ============================================================================
/// Host a table, join one (scan the host's QR, or type the 6-digit code and
/// the host's address), or pick one from the tables heard on this Wi-Fi.
/// LAN only. The game itself is drawn by [SpadesTableScreen.online].
///
/// v1 frames are plaintext and the join code is not a secret; both screens
/// say so in plain words.
/// ============================================================================

const Color _panel = Color(0xFF16162A);
const Color _teal = Color(0xFF03DAC6);

const String _lanNotice =
    'Same Wi-Fi only. Table traffic is not encrypted: anyone on this Wi-Fi '
    'can read it, table chat included. The 6-digit code is a convenience, '
    'not a password. Anyone on this Wi-Fi can watch a live table from a '
    'Plaza screen and read its chat.';

/// The player's name and key, kept on this phone like the rest of Idle
/// Plaza's data.
class SpadesPlayerProfile {
  SpadesPlayerProfile._();

  static const String nameKey = 'spades.name';
  static final IdleStore _store = IdleStore();
  static Future<void>? _opening;

  static Future<void> _open() => _opening ??= _store.open();

  static Future<String> loadName() async {
    await _open();
    return (await _store.read(nameKey)) ?? '';
  }

  static Future<void> saveName(String name) async {
    await _open();
    await _store.write(nameKey, name.trim());
  }

  /// This phone's Spades player key.
  ///
  /// Loads the saved key; only a genuine first use (nothing ever saved)
  /// creates one, through the explicit [SpadesIdentity.createAndSave].
  /// A saved key that cannot be read throws [SpadesIdentityError] and is
  /// left untouched — it is never silently replaced with a new player.
  static Future<SpadesIdentity> identity(String name) async {
    final slot = IdleStoreSpadesKeySlot();
    return await SpadesIdentity.loadExisting(slot, displayName: name) ??
        await SpadesIdentity.createAndSave(slot, displayName: name);
  }
}

String _plain(Object e) {
  if (e is SpadesNetError) return e.message;
  if (e is SpadesIdentityError) return e.message;
  final s = e.toString();
  return s.startsWith('Exception: ') ? s.substring(11) : s;
}

Widget _bigButton({
  Key? key,
  required VoidCallback? onPressed,
  required IconData icon,
  required String label,
  bool outlined = false,
}) {
  final child = Text(label, style: const TextStyle(fontSize: 17));
  return SizedBox(
    width: double.infinity,
    height: 56,
    child: outlined
        ? OutlinedButton.icon(
            key: key,
            onPressed: onPressed,
            icon: Icon(icon),
            label: child,
          )
        : FilledButton.icon(
            key: key,
            onPressed: onPressed,
            icon: Icon(icon),
            label: child,
          ),
  );
}

Widget _notice() => Padding(
  padding: const EdgeInsets.only(top: 12),
  child: Text(
    _lanNotice,
    style: const TextStyle(fontSize: 12, color: Colors.white60, height: 1.4),
  ),
);

/// The seat list shared by the host and guest lobbies. Seats 0 & 2 are
/// partners (Team A), 1 & 3 (Team B).
Widget _seatList(
  SpadesLobby lobby, {
  required int mySeat,
  void Function(int seat)? onMove,
  void Function(int seat)? onSit,
}) {
  return Column(
    children: [
      for (final s in lobby.seats)
        Card(
          key: ValueKey('lobby-seat-${s.index}'),
          color: const Color(0xFF1E1E36),
          child: ListTile(
            minVerticalPadding: 12,
            leading: CircleAvatar(
              backgroundColor: s.index.isEven ? _teal : Colors.orangeAccent,
              foregroundColor: Colors.black,
              child: Text('${s.index + 1}'),
            ),
            title: Text(
              s.isOpen
                  ? 'Open seat'
                  : '${s.label}${s.index == mySeat ? ' (you)' : ''}'
                        '${s.isHost ? ' · host' : ''}',
              style: const TextStyle(fontSize: 16),
            ),
            subtitle: Text(
              s.index.isEven
                  ? 'Team A · partners with seat ${(s.index + 2) % 4 + 1}'
                  : 'Team B · partners with seat ${(s.index + 2) % 4 + 1}',
            ),
            trailing: s.isOpen && onSit != null
                ? SizedBox(
                    height: 48,
                    child: OutlinedButton(
                      onPressed: () => onSit(s.index),
                      child: const Text('Sit here'),
                    ),
                  )
                : !s.isOpen && onMove != null && lobby.openSeats > 0
                ? SizedBox(
                    height: 48,
                    child: OutlinedButton(
                      onPressed: () => onMove(s.index),
                      child: const Text('Move'),
                    ),
                  )
                : null,
          ),
        ),
    ],
  );
}

// =============================================================================
// Host
// =============================================================================

class SpadesHostScreen extends StatefulWidget {
  const SpadesHostScreen({super.key});

  @override
  State<SpadesHostScreen> createState() => _SpadesHostScreenState();
}

class _SpadesHostScreenState extends State<SpadesHostScreen> {
  final _name = TextEditingController();
  bool _private = false;
  bool _turnTimer = false;
  bool _busy = false;
  String? _error;
  SpadesTableHost? _host;
  SpadesLanAnnouncer? _announcer;
  StreamSubscription<void>? _sub;
  bool _handedOff = false;

  @override
  void initState() {
    super.initState();
    SpadesPlayerProfile.loadName().then((n) {
      if (mounted && _name.text.isEmpty) setState(() => _name.text = n);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    if (_announcer != null) unawaited(MulticastLock.release());
    unawaited(_announcer?.stop());
    if (!_handedOff) unawaited(_host?.close());
    _name.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final name = _name.text.trim();
      await SpadesPlayerProfile.saveName(name);
      final id = await SpadesPlayerProfile.identity(name);
      final host = SpadesTableHost(
        identity: id,
        transport: LanSpadesTransport(id),
        rules: SpadesRules.standard,
        codeRequired: _private,
        turnTimeout: _turnTimer ? const Duration(seconds: 45) : null,
      );
      await host.open();
      final announcer = SpadesLanAnnouncer(host.listing);
      unawaited(MulticastLock.acquire());
      try {
        await announcer.start();
      } catch (_) {
        // No broadcast on this network: QR and code still work.
      }
      _sub = host.changes.listen((_) {
        if (mounted) setState(() {});
        unawaited(announcer.announceNow());
      });
      if (!mounted) return;
      setState(() {
        _host = host;
        _announcer = announcer;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _plain(e);
      });
    }
  }

  Future<void> _move(int from) async {
    final host = _host!;
    final open = [
      for (final s in host.lobby.seats)
        if (s.isOpen) s.index,
    ];
    final to = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('Move ${host.lobby.seats[from].label} to'),
        children: [
          for (final i in open)
            SimpleDialogOption(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              onPressed: () => Navigator.of(ctx).pop(i),
              child: Text(
                'Seat ${i + 1} (${i.isEven ? 'Team A' : 'Team B'})',
                style: const TextStyle(fontSize: 16),
              ),
            ),
        ],
      ),
    );
    if (to != null) host.moveSeat(from, to);
  }

  Future<void> _start() async {
    final host = _host!;
    host.start();
    // Keep announcing during play (the listing says "playing", so nobody
    // can join it) so Plaza screens on this Wi-Fi can find the live game
    // for spectators. The table screen stops it when it closes.
    final announcer = _announcer;
    _announcer = null;
    _handedOff = true;
    if (!mounted) {
      await announcer?.stop();
      return;
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) =>
            SpadesTableScreen.online(online: host.local, announcer: announcer),
      ),
    );
  }

  Future<bool> _confirmClose() async {
    if (_host == null) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Close the table?'),
        content: const Text('Everyone who joined will be sent back.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep it open'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Close table'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final host = _host;
    return PopScope(
      canPop: host == null,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmClose() && context.mounted) {
          await _host?.close();
          if (context.mounted) Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: _panel,
          title: const Text('Host a Spades table'),
        ),
        body: SafeArea(child: host == null ? _buildSetup() : _buildLobby(host)),
      ),
    );
  }

  Widget _buildSetup() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _name,
          maxLength: 24,
          decoration: const InputDecoration(
            labelText: 'Your name at the table',
            border: OutlineInputBorder(),
          ),
        ),
        SwitchListTile(
          value: _private,
          onChanged: (v) => setState(() => _private = v),
          title: const Text('Ask for the code'),
          subtitle: const Text(
            'Players must type the 6-digit code (or scan the QR). '
            'It keeps out taps by mistake; it is not a password.',
          ),
        ),
        SwitchListTile(
          value: _turnTimer,
          onChanged: (v) => setState(() => _turnTimer = v),
          title: const Text('Turn timer (45 s)'),
          subtitle: const Text(
            'Off: everyone takes their time. On: a bot moves for a slow player.',
          ),
        ),
        const SizedBox(height: 12),
        _bigButton(
          key: const ValueKey('open-table'),
          onPressed: _busy ? null : _open,
          icon: Icons.wifi_tethering,
          label: _busy ? 'Opening…' : 'Open the table',
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _error!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 15),
            ),
          ),
        _notice(),
      ],
    );
  }

  Widget _buildLobby(SpadesTableHost host) {
    final pairing = host.pairing;
    final lobby = host.lobby;
    final address = host.endpoint?.label ?? '';
    final code = host.code;
    final bots = lobby.openSeats;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SpadesConnectionDot(
          color: Colors.greenAccent,
          words: 'Open on this Wi-Fi',
        ),
        const SizedBox(height: 12),
        if (pairing != null)
          Center(
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(8),
              child: QrImageView(
                data: pairing.toQrString(),
                size: 220,
                backgroundColor: Colors.white,
              ),
            ),
          ),
        const SizedBox(height: 12),
        Center(
          child: SelectableText(
            'Code ${code.substring(0, 3)} ${code.substring(3)}',
            key: const ValueKey('host-code'),
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.bold,
              letterSpacing: 2,
            ),
          ),
        ),
        Center(
          child: SelectableText(
            'Address $address',
            key: const ValueKey('host-address'),
            style: const TextStyle(fontSize: 18, color: _teal),
          ),
        ),
        const SizedBox(height: 4),
        const Center(
          child: Text(
            'Others: Spades Lounge → Join a table → scan this QR, or type the code and address.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Colors.white70),
          ),
        ),
        const SizedBox(height: 16),
        _seatList(
          lobby,
          mySeat: lobby.seatOf(host.identity.pubkeyHex) ?? 0,
          onMove: _move,
        ),
        const SizedBox(height: 12),
        _bigButton(
          key: const ValueKey('start-table'),
          onPressed: _start,
          icon: Icons.play_arrow,
          label: bots == 0
              ? 'Start the game'
              : 'Start (bots take $bots open seat${bots == 1 ? '' : 's'})',
        ),
        _notice(),
      ],
    );
  }
}

// =============================================================================
// Join
// =============================================================================

class SpadesJoinScreen extends StatefulWidget {
  /// Join a table heard on this Wi-Fi (its host key is pinned), or leave it
  /// null to scan a QR / type the code and address.
  const SpadesJoinScreen({super.key, this.listing});

  final TableListing? listing;

  @override
  State<SpadesJoinScreen> createState() => _SpadesJoinScreenState();
}

class _SpadesJoinScreenState extends State<SpadesJoinScreen> {
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _address = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    SpadesPlayerProfile.loadName().then((n) {
      if (mounted && _name.text.isEmpty) setState(() => _name.text = n);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _address.dispose();
    super.dispose();
  }

  /// "192.168.1.5:5078" or "192.168.1.5" (port 5078).
  SpadesEndpoint? _parseAddress(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    final i = t.lastIndexOf(':');
    final ip = i < 0 ? t : t.substring(0, i);
    final port = i < 0
        ? spadesLanDefaultPort
        : int.tryParse(t.substring(i + 1));
    final parts = ip.split('.');
    if (port == null ||
        port <= 0 ||
        port > 65535 ||
        parts.length != 4 ||
        parts.any(
          (p) => (int.tryParse(p) ?? -1) < 0 || (int.tryParse(p) ?? 256) > 255,
        )) {
      return null;
    }
    return SpadesEndpoint.lan(ip, port);
  }

  Future<void> _join({
    required SpadesEndpoint endpoint,
    String? hostKey,
    String? tableId,
    String? code,
  }) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    SpadesTableGuest? guest;
    try {
      final name = _name.text.trim();
      await SpadesPlayerProfile.saveName(name);
      final id = await SpadesPlayerProfile.identity(name);
      guest = SpadesTableGuest(
        identity: id,
        transport: LanSpadesTransport(id),
        endpoint: endpoint,
        expectHostKey: hostKey,
        tableId: tableId,
        code: code,
      );
      await guest.join();
      if (!mounted) {
        await guest.dispose();
        return;
      }
      final g = guest;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => SpadesGuestLobbyScreen(guest: g)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _plain(e);
      });
    }
  }

  Future<void> _scan() async {
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const SpadesQrScanScreen()),
    );
    if (raw == null || !mounted) return;
    final p = SpadesPairing.tryParse(raw);
    if (p == null) {
      setState(() => _error = 'That QR is not a Spades table.');
      return;
    }
    if (p.protocolVersion != spadesProtocolVersion) {
      setState(
        () => _error = 'That table needs a different version of Idle Plaza.',
      );
      return;
    }
    await _join(
      endpoint: p.endpoint,
      hostKey: p.hostKey,
      tableId: p.tableId,
      code: p.code,
    );
  }

  Future<void> _joinTyped() async {
    final l = widget.listing;
    final code = _code.text.replaceAll(RegExp(r'\s'), '');
    if (l != null) {
      if (l.codeRequired && code.length != 6) {
        setState(() => _error = 'This table asks for its 6-digit code.');
        return;
      }
      await _join(
        endpoint: l.endpoint,
        hostKey: l.hostKey,
        tableId: l.tableId,
        code: code.isEmpty ? null : code,
      );
      return;
    }
    final ep = _parseAddress(_address.text);
    if (code.length != 6 || int.tryParse(code) == null) {
      setState(() => _error = 'Type the 6-digit code from the host phone.');
      return;
    }
    if (ep == null) {
      setState(
        () => _error =
            'Type the address shown on the host phone, like 192.168.1.5:5078.',
      );
      return;
    }
    await _join(endpoint: ep, code: code);
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.listing;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _panel,
        title: const Text('Join a Spades table'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _name,
              maxLength: 24,
              decoration: const InputDecoration(
                labelText: 'Your name at the table',
                border: OutlineInputBorder(),
              ),
            ),
            if (l != null) ...[
              Text(
                '${l.hostName.isEmpty ? 'A table' : "${l.hostName}'s table"} · ${l.openSeats} open seat${l.openSeats == 1 ? '' : 's'}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                '${l.rulesSummary} · ${spadesLanLabel(l)}',
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 12),
              if (l.codeRequired)
                TextField(
                  controller: _code,
                  keyboardType: TextInputType.number,
                  maxLength: 7,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')),
                  ],
                  style: const TextStyle(fontSize: 24, letterSpacing: 4),
                  decoration: const InputDecoration(
                    labelText: '6-digit code',
                    border: OutlineInputBorder(),
                  ),
                ),
              _bigButton(
                key: const ValueKey('join-listing'),
                onPressed: _busy ? null : _joinTyped,
                icon: Icons.login,
                label: _busy ? 'Joining…' : 'Join this table',
              ),
            ] else ...[
              _bigButton(
                key: const ValueKey('scan-qr'),
                onPressed: _busy ? null : _scan,
                icon: Icons.qr_code_scanner,
                label: "Scan the host's QR",
              ),
              const SizedBox(height: 20),
              const Text(
                'Or type what the host phone shows:',
                style: TextStyle(fontSize: 15),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                maxLength: 7,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')),
                ],
                style: const TextStyle(fontSize: 24, letterSpacing: 4),
                decoration: const InputDecoration(
                  labelText: '6-digit code',
                  border: OutlineInputBorder(),
                ),
              ),
              TextField(
                controller: _address,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: const TextStyle(fontSize: 20),
                decoration: const InputDecoration(
                  labelText: 'Address (like 192.168.1.5:5078)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              _bigButton(
                key: const ValueKey('join-code'),
                onPressed: _busy ? null : _joinTyped,
                icon: Icons.login,
                label: _busy ? 'Joining…' : 'Join with code',
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  key: const ValueKey('join-error'),
                  style: const TextStyle(color: Colors.redAccent, fontSize: 15),
                ),
              ),
            _notice(),
          ],
        ),
      ),
    );
  }
}

/// Camera view that returns the first Spades table QR it reads.
class SpadesQrScanScreen extends StatefulWidget {
  const SpadesQrScanScreen({super.key});

  @override
  State<SpadesQrScanScreen> createState() => _SpadesQrScanScreenState();
}

class _SpadesQrScanScreenState extends State<SpadesQrScanScreen> {
  bool _done = false;

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw != null && SpadesPairing.tryParse(raw) != null) {
        _done = true;
        Navigator.of(context).pop(raw);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // mobile_scanner has no Windows/Linux implementation; building it
    // there throws. Send desktop players back to the join-by-code path,
    // which already covers them.
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux) {
      return Scaffold(
        appBar: AppBar(
          backgroundColor: _panel,
          title: const Text("Scan the host's QR"),
        ),
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'QR scanning is not available on this computer. '
                'Go back and join with the 6-digit code and the '
                "host's address instead.",
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Back to join'),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _panel,
        title: const Text("Scan the host's QR"),
      ),
      body: Stack(
        children: [
          MobileScanner(onDetect: _onDetect),
          const Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Point the camera at the QR on the host phone.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, backgroundColor: Colors.black54),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Guest lobby
// =============================================================================

class SpadesGuestLobbyScreen extends StatefulWidget {
  const SpadesGuestLobbyScreen({super.key, required this.guest});

  final SpadesTableGuest guest;

  @override
  State<SpadesGuestLobbyScreen> createState() => _SpadesGuestLobbyScreenState();
}

class _SpadesGuestLobbyScreenState extends State<SpadesGuestLobbyScreen> {
  StreamSubscription<void>? _sub;
  bool _handedOff = false;

  @override
  void initState() {
    super.initState();
    _sub = widget.guest.changes.listen((_) => _onChange());
    WidgetsBinding.instance.addPostFrameCallback((_) => _onChange());
  }

  void _onChange() {
    if (!mounted || _handedOff) return;
    if (widget.guest.status == SpadesTableStatus.playing) {
      _handedOff = true;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => SpadesTableScreen.online(online: widget.guest),
        ),
      );
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    if (!_handedOff) unawaited(widget.guest.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.guest;
    final lobby = g.lobby;
    final ended = g.status == SpadesTableStatus.ended;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _panel,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              lobby.hostName.isEmpty
                  ? 'Spades table'
                  : "${lobby.hostName}'s table",
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            SpadesConnectionDot.forClient(g),
          ],
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              ended
                  ? (g.endedReason ?? 'The table closed.')
                  : 'Waiting for the host to start…',
              key: const ValueKey('guest-lobby-status'),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              lobby.rulesSummary,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            _seatList(
              lobby,
              mySeat: g.seat,
              onSit: ended ? null : g.requestSeat,
            ),
            if (g.lastError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  g.lastError!,
                  style: const TextStyle(color: Colors.redAccent),
                ),
              ),
            const SizedBox(height: 12),
            _bigButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: Icons.logout,
              label: ended ? 'Back to the Lounge' : 'Leave the table',
              outlined: true,
            ),
            _notice(),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Tables on this Wi-Fi
// =============================================================================

class SpadesLanTablesScreen extends StatefulWidget {
  const SpadesLanTablesScreen({super.key});

  @override
  State<SpadesLanTablesScreen> createState() => _SpadesLanTablesScreenState();
}

class _SpadesLanTablesScreenState extends State<SpadesLanTablesScreen> {
  final _browser = SpadesLanBrowser();
  StreamSubscription<List<TableListing>>? _sub;
  List<TableListing> _tables = const [];
  String? _error;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      unawaited(MulticastLock.acquire());
      await _browser.start();
      _sub = _browser.tables.listen((t) {
        if (mounted) setState(() => _tables = t);
      });
      if (mounted) setState(() => _listening = true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = "Couldn't listen for tables on this Wi-Fi. Use Join a table with the code instead.",
        );
      }
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    unawaited(_browser.stop());
    unawaited(MulticastLock.release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _panel,
        title: const Text('Tables on this Wi-Fi'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SpadesConnectionDot(
              color: _error != null
                  ? Colors.redAccent
                  : _listening
                  ? Colors.greenAccent
                  : Colors.amber,
              words: _error != null
                  ? 'Not listening'
                  : _listening
                  ? 'Listening on this Wi-Fi'
                  : 'Starting…',
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 15),
              )
            else if (_tables.isEmpty)
              const Text(
                'No tables heard yet. Ask the host to open one, or use Join a table '
                'with the code (some Wi-Fi networks block this list).',
                style: TextStyle(fontSize: 15, color: Colors.white70),
              ),
            for (final t in _tables)
              Card(
                color: const Color(0xFF1E1E36),
                child: ListTile(
                  minVerticalPadding: 14,
                  title: Text(
                    t.hostName.isEmpty
                        ? 'A Spades table'
                        : "${t.hostName}'s table",
                    style: const TextStyle(fontSize: 17),
                  ),
                  subtitle: Text(
                    '${t.started ? 'Playing' : '${t.openSeats} open seat${t.openSeats == 1 ? '' : 's'}'}'
                    '${t.codeRequired ? ' · asks for the code' : ''}\n'
                    '${t.rulesSummary} · ${spadesLanLabel(t)}',
                  ),
                  isThreeLine: true,
                  trailing: SizedBox(
                    height: 48,
                    child: FilledButton(
                      onPressed: t.joinable
                          ? () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => SpadesJoinScreen(listing: t),
                              ),
                            )
                          : null,
                      child: const Text('Join'),
                    ),
                  ),
                ),
              ),
            _notice(),
          ],
        ),
      ),
    );
  }
}
