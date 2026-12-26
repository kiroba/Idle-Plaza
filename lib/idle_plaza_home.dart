import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:omni_core_ui/omni_core_ui.dart' show OmniOta;

import 'plaza_scene_screen.dart';
import 'plaza_topdown_screen.dart';
import 'plaza_screens.dart';
import 'spades_online_screens.dart';
import 'spades_table_screen.dart';
import 'src/arcade_scene_image.dart';
import 'src/arcade_store.dart';
import 'src/brawler_launch.dart';
import 'src/plaza_foundations.dart';
import 'src/idle_engine.dart';
import 'src/idle_store.dart';
import 'src/omni_plaza_node.dart';
import 'src/omni_plaza_node_chip.dart';
import 'src/omni_plaza_node_token_store.dart';
import 'src/plaza_places.dart';
import 'src/spades/session.dart' show SpadesSaveSlot;

/// ============================================================================
/// IDLE PLAZA (embeddable root screen)
/// ============================================================================
/// The Plaza hub, Arcade Lounge and RPG Idle Realm. This widget has no
/// MaterialApp of its own, so the Omni-Hub can host it as the Idle Plaza
/// container; lib/main.dart is only a thin standalone wrapper.
///
/// Real today: Mining accrues by wall clock (also while the app is closed, up
/// to 24 h per claim) and is saved on this phone. The Arcade is the Plaza's
/// first store (Level 0, Games Avenue, Ring 1, from omni_plaza_model via
/// lib/src/plaza_data.dart): the Brawler cabinet stands first —
/// the game itself still runs from its own app build, and its cabinet's
/// Play button opens it — and 9x9 second, in design. Spades (cabinet 04)
/// plays in-app: its Play button pushes the table. The Omni Plaza node
/// link is Slice 1: a quiet status chip in the Plaza Hub that probes the
/// node on this phone (connected / running, wrong key / not answering);
/// the app is whole without a node. Not built yet: other skills, and
/// node events / OmniMind / identity (Slice 2, after phone proof).
///
/// Plaza screens (Dec 2026): the big central screen hangs in the Plaza scene
/// and rotates Info / Live games / Events; the Arcade has screens on its
/// floor that show games playing uninterrupted, and tapping a table's
/// screen walks up to it to watch the live game (read-only, with the table
/// chat). The Plaza here is scene renders, not a walkable 3D world yet, so
/// walking up is a tap.
///
/// Slice 1b (Dec 2026): the OmniPlaza map (lib/plaza_topdown_screen.dart) is
/// the home screen; tapping the Arcade on it opens the Arcade. The places
/// not on the map yet (lib/src/plaza_places.dart) keep a plain list under
/// the map, and the old hub list lives behind "All places".
/// ============================================================================

const String _miningKey = 'skill.mining';

class IdlePlazaHome extends StatefulWidget {
  /// Override the cross-app launcher (tests inject a fake; the app uses
  /// the real one, which opens the installed Brawler by package name).
  final BrawlerLauncher? brawlerLauncher;

  /// Override where the Spades game in progress is saved (tests pass an
  /// in-memory slot; the app uses Idle Plaza's store on this phone).
  final SpadesSaveSlot? spadesSaveSlot;

  /// Override the Omni Plaza node link (tests inject a fake probe; the app
  /// probes the node on this phone).
  final OmniPlazaNode? omniPlazaNode;

  const IdlePlazaHome(
      {super.key, this.brawlerLauncher, this.spadesSaveSlot, this.omniPlazaNode});

  @override
  State<IdlePlazaHome> createState() => _IdlePlazaHomeState();
}

class _IdlePlazaHomeState extends State<IdlePlazaHome> with WidgetsBindingObserver {
  int _currentZoneIndex = 0; // 0: Plaza Map (home), 1: Arcade Lounge, 2: RPG Idle Realm

  final IdleStore _store = IdleStore();
  late final OmniPlazaNode _omniPlazaNode = widget.omniPlazaNode ??
      OmniPlazaNode(tokenStore: const SecureNodeTokenStore());
  SkillState _mining = SkillState(skill: 'mining');
  bool _loaded = false;
  Timer? _ticker;

  int _now() => DateTime.now().millisecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    await _store.open();
    final s = SkillState.decode(await _store.read(_miningKey));
    final away = IdleEngine.claim(s, _now());
    if (!mounted) return;
    setState(() {
      _mining = s;
      _loaded = true;
    });
    await _save();
    _syncTicker();
    _reportAway(away);
  }

  Future<void> _save() => _store.write(_miningKey, _mining.encode());

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_loaded) return;
    if (state == AppLifecycleState.resumed) {
      // The node may have started (or stopped) while we were away.
      _omniPlazaNode.refresh();
      final away = IdleEngine.claim(_mining, _now());
      setState(() {});
      _save();
      _syncTicker();
      _reportAway(away);
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _ticker?.cancel();
      _ticker = null;
      IdleEngine.claim(_mining, _now());
      _save();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    super.dispose();
  }

  /// A foreground ticker only refreshes the screen; the wall clock decides XP.
  void _syncTicker() {
    _ticker?.cancel();
    _ticker = null;
    if (!_mining.active) return;
    _ticker = Timer.periodic(const Duration(milliseconds: tickMs), (_) {
      if (!mounted) return;
      final a = IdleEngine.claim(_mining, _now());
      if (a.isEmpty) return;
      setState(() {});
      _save();
      if (a.levelsGained > 0) _snack('LEVEL UP! Mining is now Level ${_mining.level}', const Color(0xFF03DAC6));
    });
  }

  void _reportAway(Accrual a) {
    // Only for real time away, not the few seconds a screen switch takes.
    if (a.isEmpty || a.countedMs < 60 * 1000) return;
    final lv = a.levelsGained > 0 ? ' and ${a.levelsGained} level${a.levelsGained == 1 ? '' : 's'}' : '';
    final cap = a.capped ? ' (24 h max per visit)' : '';
    _snack('While you were away: mined ${formatDuration(a.countedMs)}, +${a.xpGained} XP$lv$cap', const Color(0xFF6200EE));
  }

  void _snack(String text, Color color) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text), backgroundColor: color));
    });
  }

  void _toggleMining() {
    final now = _now();
    setState(() {
      if (_mining.active) {
        final a = IdleEngine.stop(_mining, now);
        if (a.levelsGained > 0) _snack('LEVEL UP! Mining is now Level ${_mining.level}', const Color(0xFF03DAC6));
      } else {
        IdleEngine.start(_mining, now);
      }
    });
    _save();
    _syncTicker();
  }

  @override
  Widget build(BuildContext context) {
    final saved = !_loaded || _store.isPersistent;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Idle Plaza', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            Text(
              saved ? 'Progress saved on this phone' : 'Progress not saved (storage unavailable)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: saved ? const Color(0xFF03DAC6) : Colors.orangeAccent, fontSize: 11),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF16162A),
        elevation: 2,
        actions: [
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (value) {
              if (value == 'check_updates') OmniOta.checkAndPrompt(context);
            },
            itemBuilder: (_) => const [
              PopupMenuItem<String>(
                value: 'check_updates',
                child: ListTile(
                  leading: Icon(Icons.system_update),
                  title: Text('Check for updates'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      body: _buildCurrentZoneView(),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentZoneIndex,
        backgroundColor: const Color(0xFF16162A),
        selectedItemColor: const Color(0xFFBB86FC),
        unselectedItemColor: Colors.grey,
        onTap: (index) => setState(() => _currentZoneIndex = index),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.map_outlined), label: 'Plaza Map'),
          BottomNavigationBarItem(icon: Icon(Icons.sports_esports_outlined), label: 'The Arcade'),
          BottomNavigationBarItem(icon: Icon(Icons.shield_outlined), label: 'RPG Idle Realm'),
        ],
      ),
    );
  }

  Widget _buildCurrentZoneView() {
    switch (_currentZoneIndex) {
      case 1:
        return _buildArcadeLoungeView();
      case 2:
        return _buildRpgIdleRealmView();
      case 0:
      default:
        return _buildPlazaMapHome();
    }
  }

  /// Slice 1b: the OmniPlaza map is home. Tapping the Arcade on the map
  /// opens the Arcade (its cabinets, unchanged). Places not on the map yet
  /// keep a plain list under it until each one has a spot.
  Widget _buildPlazaMapHome() {
    return PlazaMapView(
      onOpenArcade: () => setState(() => _currentZoneIndex = 1),
      footer: _buildUnplacedStrip(),
    );
  }

  void _openPlace(PlazaPlace place) {
    switch (place) {
      case PlazaPlace.arcade:
        setState(() => _currentZoneIndex = 1);
      case PlazaPlace.rpgIdleRealm:
        setState(() => _currentZoneIndex = 2);
      case PlazaPlace.plazaFoundations:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const PlazaSceneScreen()),
        );
    }
  }

  /// The plain list fallback: one chip per place with no spot on the map
  /// yet, plus the full list (Plaza scene, big screen, node chip, every
  /// place).
  Widget _buildUnplacedStrip() {
    return Container(
      width: double.infinity,
      color: const Color(0xFF12122A),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Not on the map yet',
              style: TextStyle(color: Colors.grey, fontSize: 11)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final p in unplacedPlazaPlaces)
                ActionChip(
                  label: Text(p.title, style: const TextStyle(fontSize: 12)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _openPlace(p.place),
                ),
              ActionChip(
                avatar: const Icon(Icons.list, size: 16),
                label: const Text('All places', style: TextStyle(fontSize: 12)),
                visualDensity: VisualDensity.compact,
                onPressed: _openPlacesList,
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _openPlacesList() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (routeContext) {
          void go(VoidCallback action) {
            Navigator.of(routeContext).pop();
            action();
          }

          return Scaffold(
            appBar: AppBar(
              backgroundColor: const Color(0xFF16162A),
              title: const Text('All Plaza places'),
            ),
            body: _buildPlazaHubView(go),
          );
        },
      ),
    );
  }

  /// The old Plaza Hub list, now the plain list behind "All places".
  /// [go] closes the list page, then runs the action.
  Widget _buildPlazaHubView(void Function(VoidCallback) go) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildSceneCard(
          image: AssetImage(plazaSceneAsset.assetPath),
          title: 'Welcome to Halo Plaza',
          subtitle: 'Home of every Omniverse game. Skills keep earning while the app is closed. '
              'The big screen rotates Info, Live games and Events.',
          // The big central screen hangs in the Plaza scene itself.
          overlay: Align(
            alignment: const Alignment(0, -0.82),
            child: FractionallySizedBox(
              widthFactor: 0.7,
              child: PlazaBigScreen(
                onOpenArcade: () => go(() => _openPlace(PlazaPlace.arcade)),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        OmniPlazaNodeChip(node: _omniPlazaNode),
        const SizedBox(height: 20),
        const Text('Plaza Gathering Destinations', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        _buildDestinationTile(
          title: 'The Arcade',
          subtitle: 'On the map: Level 0, Games Avenue, Ring 1',
          icon: Icons.sports_esports,
          color: const Color(0xFFBB86FC),
          onTap: () => go(() => _openPlace(PlazaPlace.arcade)),
        ),
        _buildDestinationTile(
          title: 'RPG Idle Realm',
          subtitle: _mining.active ? 'Mining Lv ${_mining.level}, earning now' : 'Mining Lv ${_mining.level} (more skills coming)',
          icon: Icons.fort_outlined,
          color: const Color(0xFF03DAC6),
          onTap: () => go(() => _openPlace(PlazaPlace.rpgIdleRealm)),
        ),
        _buildDestinationTile(
          title: 'Plaza Foundations',
          subtitle: 'Low-poly scene, figures & companions — baked renders',
          icon: Icons.landscape_outlined,
          color: const Color(0xFFFFB74D),
          onTap: () => go(() => _openPlace(PlazaPlace.plazaFoundations)),
        ),
      ],
    );
  }

  /// A place card: a baked scene render on top, caption below — the same
  /// language as the Plaza Foundations live stage. The render is what makes
  /// a screen read as a place instead of a list of text cards.
  Widget _buildSceneCard({
    required ImageProvider image,
    required String title,
    required String subtitle,
    Widget? overlay,
  }) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 10,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image(
                  image: image,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => Container(
                    color: const Color(0xFF1A1A2E),
                    alignment: Alignment.center,
                    child: const Icon(Icons.broken_image_outlined,
                        color: Colors.grey, size: 32),
                  ),
                ),
                if (overlay != null) overlay,
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.white)),
                const SizedBox(height: 8),
                Text(subtitle,
                    style: const TextStyle(
                        color: Colors.grey, fontSize: 13, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The Arcade — the Plaza's first storefront. Its cabinets come from
  /// [arcadeStorefront], in floor order: the Brawler first (nearly complete,
  /// actually here), 9x9 second (in design), Janken and Spades behind them.
  Widget _buildArcadeLoungeView() {
    final storefront = arcadeStorefront;
    final cabinets = storefront.cabinets;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildSceneCard(
          image: MemoryImage(base64Decode(arcadeStorefrontJpegBase64)),
          title: storefront.name,
          subtitle: "The Plaza's first store — ${storefront.placement}. "
              'Cabinet 01 is the Brawler, nearly complete and actually '
              'here. Cabinet 02 is 9x9, in design. Spades plays right here.',
        ),
        const SizedBox(height: 20),
        const Text('Arcade screens',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white)),
        const SizedBox(height: 4),
        const Text(
            'Games play here uninterrupted. Walk up to a table: tap its '
            'screen to watch the live game and its chat. Watching is '
            "read-only; you can't take a seat from a screen.",
            style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.4)),
        const SizedBox(height: 10),
        const ArcadeScreens(),
        const SizedBox(height: 20),
        const Text('Cabinets',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white)),
        const SizedBox(height: 12),
        _buildArcadeCabinetCard(cabinets[0], number: 1),
        _buildArcadeCabinetCard(cabinets[1], number: 2),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: _buildArcadeCabinetCard(cabinets[2], number: 3)),
            const SizedBox(width: 12),
            Expanded(child: _buildArcadeCabinetCard(cabinets[3], number: 4)),
          ],
        ),
      ],
    );
  }

  Widget _buildArcadeCabinetCard(ArcadeCabinet cabinet,
      {required int number}) {
    final color = _arcadeCabinetColor(cabinet.id);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _showCabinetSheet(cabinet, number: number),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: color.withValues(alpha: 0.2),
                child: Icon(_arcadeCabinetIcon(cabinet.id), color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'CABINET ${number.toString().padLeft(2, '0')} · ${cabinet.status.label}',
                      style: TextStyle(
                          fontSize: 10,
                          letterSpacing: 1.2,
                          color: color,
                          fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(cabinet.name,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15)),
                    const SizedBox(height: 2),
                    Text(cabinet.tagline,
                        style: const TextStyle(
                            fontSize: 11, color: Colors.grey)),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios,
                  size: 14, color: Colors.grey),
            ],
          ),
        ),
      ),
    );
  }

  Color _arcadeCabinetColor(String cabinetId) => switch (cabinetId) {
        'brawler' => const Color(0xFFFF5252),
        'nine-by-nine' => const Color(0xFFFF4081),
        'janken' => const Color(0xFFE040FB),
        'spades' => const Color(0xFF7C4DFF),
        _ => const Color(0xFFBB86FC),
      };

  IconData _arcadeCabinetIcon(String cabinetId) => switch (cabinetId) {
        'brawler' => Icons.sports_mma,
        'nine-by-nine' => Icons.grid_4x4,
        'janken' => Icons.psychology,
        'spades' => Icons.style,
        _ => Icons.sports_esports,
      };

  void _showCabinetSheet(ArcadeCabinet cabinet, {required int number}) {
    showModalBottomSheet<void>(
      context: context,
      // Scroll-controlled so tall sheets scroll instead of overflowing.
      // useSafeArea only covers the top/left/right — the bottom needs the
      // explicit SafeArea below, or the sheet runs to the bottom edge of
      // the screen and its last lines sit behind the Android system
      // navigation bar, unreadable.
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF1A1A2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          shrinkWrap: true,
          children: [
            Text(
              'CABINET ${number.toString().padLeft(2, '0')} · ${cabinet.status.label}',
              style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 1.2,
                  color: _arcadeCabinetColor(cabinet.id),
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(cabinet.name,
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(cabinet.tagline,
                style: const TextStyle(fontSize: 13, color: Colors.grey)),
            const SizedBox(height: 16),
            for (final detail in cabinet.details)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('•  ',
                        style: TextStyle(color: Colors.grey)),
                    Expanded(
                      child: Text(detail,
                          style: const TextStyle(
                              fontSize: 13, height: 1.4)),
                    ),
                  ],
                ),
              ),
            if (cabinet.id == 'brawler') ..._buildBrawlerSheetSections(context),
            if (cabinet.id == 'spades') ..._buildSpadesSheetSections(context),
            if (cabinet.id == 'nine-by-nine')
              ..._buildNineByNineSheetSections(),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _buildBrawlerSheetSections(BuildContext sheetContext) {
    return [
      const SizedBox(height: 8),
      const Text('The roster — 12 fighters',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      for (final element in BrawlerElement.values)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            '${element.label}: ${brawlerFighters.where((f) => f.element == element).map((f) => f.sign).join(', ')}',
            style: const TextStyle(fontSize: 13, height: 1.4),
          ),
        ),
      const SizedBox(height: 8),
      Text(
        'Boss: $brawlerBossSign, the 13th sign — unplayable by design. '
        'Beat all 12 fighters plus $brawlerBossSign to unlock the secret character.',
        style: const TextStyle(fontSize: 13, height: 1.4),
      ),
      const SizedBox(height: 20),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: () => _launchBrawler(sheetContext),
          icon: const Icon(Icons.play_arrow),
          label: const Text('Play OmniBrawler'),
        ),
      ),
    ];
  }

  List<Widget> _buildSpadesSheetSections(BuildContext sheetContext) {
    return [
      const SizedBox(height: 12),
      SizedBox(
        width: double.infinity,
        height: 52,
        child: FilledButton.icon(
          onPressed: () => _openSpades(sheetContext),
          icon: const Icon(Icons.play_arrow),
          label: const Text('Play Spades', style: TextStyle(fontSize: 16)),
        ),
      ),
      const SizedBox(height: 16),
      const Text('Play with friends on the same Wi-Fi',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      _spadesOnlineButton(sheetContext, 'spades-host', Icons.wifi_tethering,
          'Host a table', const SpadesHostScreen()),
      _spadesOnlineButton(sheetContext, 'spades-join', Icons.qr_code_scanner,
          'Join a table', const SpadesJoinScreen()),
      _spadesOnlineButton(sheetContext, 'spades-lan', Icons.wifi_find,
          'Tables on this Wi-Fi', const SpadesLanTablesScreen()),
    ];
  }

  Widget _spadesOnlineButton(BuildContext sheetContext, String key,
      IconData icon, String label, Widget screen) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        width: double.infinity,
        height: 52,
        child: OutlinedButton.icon(
          key: ValueKey(key),
          onPressed: () {
            Navigator.of(sheetContext).pop();
            Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => screen));
          },
          icon: Icon(icon),
          label: Text(label, style: const TextStyle(fontSize: 16)),
        ),
      ),
    );
  }

  /// Play on the Spades cabinet: close the sheet and push the in-app table.
  /// Unlike the Brawler this is not a cross-app launch: Spades runs here.
  void _openSpades(BuildContext sheetContext) {
    Navigator.of(sheetContext).pop();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SpadesTableScreen(saveSlot: widget.spadesSaveSlot),
      ),
    );
  }

  /// Play on the Brawler cabinet: open the installed Brawler app. If it
  /// is not installed, say so honestly — never pretend a launch happened.
  Future<void> _launchBrawler(BuildContext sheetContext) async {
    final launcher = widget.brawlerLauncher ?? BrawlerLauncher();
    final result = await launcher.openBrawler();
    if (!sheetContext.mounted) return;
    if (result == BrawlerLaunchResult.launched) {
      // The Brawler takes over the screen from here.
      Navigator.of(sheetContext).pop();
      return;
    }
    _showBrawlerNotInstalledSheet(sheetContext, launcher);
  }

  /// The Brawler is not on this phone: say so, and point at the tester
  /// page where its app build lives. Same sheet scaffold as the cabinet
  /// sheets (explicit SafeArea — useSafeArea alone never covers the
  /// bottom, or the last lines sit behind the system nav bar).
  void _showBrawlerNotInstalledSheet(
      BuildContext context, BrawlerLauncher launcher) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF1A1A2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
            shrinkWrap: true,
            children: [
              const Text("OmniBrawler isn't installed",
                  style:
                      TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text(
                'The Brawler runs from its own app build. Install it from the tester page, then come back and tap Play.',
                style:
                    TextStyle(fontSize: 13, height: 1.4, color: Colors.grey),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () async {
                    final opened = await launcher.openTesterPage();
                    if (!sheetContext.mounted) return;
                    if (!opened) {
                      ScaffoldMessenger.of(sheetContext).showSnackBar(
                        const SnackBar(
                          content:
                              Text('Could not open the tester page.'),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.open_in_browser),
                  label: const Text('Open tester page'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _buildNineByNineSheetSections() {
    return [
      const SizedBox(height: 8),
      const Text('The design so far',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      Text(
        '${NineByNineDesign.genre}. ${NineByNineDesign.structurePerSide} rooms per side, '
        '${NineByNineDesign.shellCount} shells, ${NineByNineDesign.heartRoomCount} heart rooms. '
        'Escape is a ${NineByNineDesign.escapeRule.toLowerCase()} — stay in the correct room until the exit opens.',
        style: const TextStyle(fontSize: 13, height: 1.4),
      ),
      const SizedBox(height: 8),
      Text(
        'Modes: ${NineByNineDesign.modes.join(', ')}. First- or third-person — your call.',
        style: const TextStyle(fontSize: 13, height: 1.4),
      ),
      const SizedBox(height: 8),
      Text(
        'A run: ${NineByNineDesign.runFlowBeats.join(' → ')}.',
        style: const TextStyle(fontSize: 13, height: 1.4),
      ),
    ];
  }

  Widget _buildRpgIdleRealmView() {
    final need = xpToNext(_mining.level);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('RPG Idle Realm - Skilling Hub', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
          const SizedBox(height: 6),
          const Text('Start a task and close the app. It keeps earning for up to 24 h.', style: TextStyle(color: Colors.grey, fontSize: 12)),
          const SizedBox(height: 20),
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Flexible(
                        child: Row(
                          children: [
                            Icon(Icons.hardware, color: Color(0xFF03DAC6)),
                            SizedBox(width: 8),
                            Flexible(child: Text('Mining Skill', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                          ],
                        ),
                      ),
                      Text('Level ${_mining.level}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF03DAC6))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: (_mining.exp / need).clamp(0.0, 1.0),
                    backgroundColor: Colors.grey[800],
                    color: const Color(0xFF03DAC6),
                    minHeight: 8,
                  ),
                  const SizedBox(height: 8),
                  Text('EXP: ${_mining.exp} / $need  •  $xpPerTick XP every ${tickMs ~/ 1000} s',
                      style: const TextStyle(fontSize: 11, color: Colors.grey)),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _loaded ? _toggleMining : null,
                      icon: Icon(_mining.active ? Icons.pause : Icons.play_arrow),
                      label: Text(_mining.active ? 'Pause Mining' : 'Start Mining Task'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _mining.active ? Colors.redAccent : const Color(0xFF6200EE),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDestinationTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: CircleAvatar(backgroundColor: color.withOpacity(0.2), child: Icon(icon, color: color)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 11, color: Colors.grey)),
        trailing: const Icon(Icons.arrow_forward_ios, size: 14, color: Colors.grey),
        onTap: onTap,
      ),
    );
  }

}
