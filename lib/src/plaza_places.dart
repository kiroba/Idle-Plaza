/// ============================================================================
/// PLAZA PLACES: which home tiles have a place on the map yet (Slice 1b)
/// ============================================================================
/// The OmniPlaza map is the app's home. The old Plaza Hub tiles retire only
/// as their places land on the map; until every one has a place, the ones
/// still unplaced stay reachable from a plain list under the map, so
/// nothing is stranded mid-migration. Pure Dart, no Flutter.
///
/// A place counts as "on the map" only when omni_plaza_model gives it an
/// address the map draws. Today that is the Arcade alone (L0 / Games /
/// Ring 1, `Frontage.arcade`).
/// ============================================================================
library;

/// One of the app's places that used to be a Plaza Hub tile.
enum PlazaPlace { arcade, rpgIdleRealm, plazaFoundations }

class PlazaPlaceInfo {
  final PlazaPlace place;
  final String title;

  /// True when the map draws it and a tap on the map opens it.
  final bool onMap;

  const PlazaPlaceInfo(this.place, this.title, {required this.onMap});
}

/// Every former tile, in the old list order (the map tile itself retired:
/// the map is home now).
const List<PlazaPlaceInfo> plazaPlaces = [
  PlazaPlaceInfo(PlazaPlace.arcade, 'The Arcade', onMap: true),
  PlazaPlaceInfo(PlazaPlace.rpgIdleRealm, 'RPG Idle Realm', onMap: false),
  PlazaPlaceInfo(
    PlazaPlace.plazaFoundations,
    'Plaza Foundations',
    onMap: false,
  ),
];

/// The places with no spot on the map yet: these keep a list entry.
List<PlazaPlaceInfo> get unplacedPlazaPlaces => [
  for (final p in plazaPlaces)
    if (!p.onMap) p,
];
