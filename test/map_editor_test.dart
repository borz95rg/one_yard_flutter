import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/isometric_grid.dart';
import 'package:one_yard_flutter/main.dart';
import 'package:one_yard_flutter/persistence/game_save.dart';
import 'package:one_yard_flutter/game/world_state.dart';

void main() {
  test('starter city keeps finite bounded resources over several seasons', () {
    final map = SettlementMap();
    for (var frame = 0; frame < 900; frame++) {
      map.update(.25);
    }
    expect(map.market.food.isFinite, isTrue);
    expect(
        map.market.food, inInclusiveRange(0, map.market.foodStorageCapacity));
    expect(map.market.materials.isFinite, isTrue);
    expect(map.market.materials,
        inInclusiveRange(0, map.market.materialStorageCapacity));
    expect(map.people.localResidents, isNotEmpty);
  });

  test('moving a building and undoing preserves its identity and materials',
      () {
    final map = SettlementMap();
    map.paintTerrain(const GridCell(2, 2), 9);
    map.paintTerrain(const GridCell(3, 2), 9);
    expect(map.placeBuilding(const GridCell(2, 2), 3, name: 'Школа'), isTrue);
    map.setBuildingEnabled(2, 2, false);
    final materials = map.market.materials;
    expect(
        map.moveBuilding(const GridCell(2, 2), const GridCell(3, 2)), isTrue);
    expect(map.kindAt(const GridCell(2, 2)), isNull);
    expect(map.isBuildingEnabled(3, 2), isFalse);
    expect(map.undo(), isTrue);
    expect(map.kindAt(const GridCell(2, 2)), 3);
    expect(map.isBuildingEnabled(2, 2), isFalse);
    expect(map.market.materials, materials);
  });

  test('a road batch can be undone in one action', () {
    final map = SettlementMap();
    final materials = map.market.materials;
    map.placeRoadBatch([const GridCell(2, 2), const GridCell(3, 2)]);
    expect(map.kindAt(const GridCell(2, 2)), 7);
    expect(map.kindAt(const GridCell(3, 2)), 7);
    expect(map.undo(), isTrue);
    expect(map.kindAt(const GridCell(2, 2)), isNull);
    expect(map.kindAt(const GridCell(3, 2)), isNull);
    expect(map.market.materials, materials);
  });

  test('city decisions and their costs survive a save', () {
    final map = SettlementMap()..pendingDecisions.add('drought');
    final restored = SettlementMap()
      ..restore(GameSave.create(payload: map.toJson()));
    final materials = restored.market.materials;
    final food = restored.market.food;
    expect(restored.resolveDecision('drought', accept: true), isTrue);
    expect(restored.market.materials, materials - 4);
    expect(restored.market.food, food + 8);
    expect(restored.resolveDecision('drought', accept: true), isFalse);
  });

  test('building, demolition and terrain changes can be undone', () {
    final map = SettlementMap();
    map.paintTerrain(const GridCell(2, 2), 9);
    final materials = map.market.materials;
    expect(map.placeBuilding(const GridCell(2, 2), 0), isTrue);
    expect(map.market.materials, materials - 8);
    expect(map.demolish(2, 2), isTrue);
    expect(map.market.materials, materials - 4);
    expect(map.undo(), isTrue);
    expect(map.market.materials, materials - 8);
    expect(map.undo(), isTrue);
    expect(map.market.materials, materials);
    expect(map.paintTerrain(const GridCell(2, 2), 5), isTrue);
    expect(map.undo(), isTrue);
    expect(map.toJson()['riverCells'], isEmpty);
  });

  test('named buildings and their paused state survive a save', () {
    final map = SettlementMap();
    map.paintTerrain(const GridCell(2, 2), 9);
    expect(map.placeBuilding(const GridCell(2, 2), 3, name: 'Школа'), isTrue);
    map.setBuildingEnabled(2, 2, false);
    final restored = SettlementMap()
      ..restore(GameSave.create(payload: map.toJson()));
    expect(restored.isBuildingEnabled(2, 2), isFalse);
    expect(restored.hasActiveSite('школа'), isFalse);
    restored.setBuildingEnabled(2, 2, true);
    expect(restored.hasActiveSite('школа'), isTrue);
  });

  test('industry requires a production zone and a buffer from housing', () {
    final map = SettlementMap()..market.materials = 70;
    const site = GridCell(27, 19);
    expect(map.placeBuilding(site, 6, name: 'Каменоломня'), isFalse);
    expect(map.placementError(site, 6, name: 'Каменоломня'),
        contains('производственную зону'));
    expect(map.paintTerrain(site, 11), isTrue);
    expect(
      map.placeBuilding(site, 6, name: 'Каменоломня'),
      isTrue,
    );
    expect(map.people.sites.any((site) => site.role == 'каменоломня'), isTrue);

    final restored = SettlementMap()
      ..restore(GameSave.create(payload: map.toJson()));
    expect(restored.hasActiveSite('каменоломня'), isTrue);
  });

  test('new buildings require a zone while roads remain free to build', () {
    final map = SettlementMap();
    const unzoned = GridCell(2, 2);
    expect(map.placementError(unzoned, 0), contains('не зонирована'));
    expect(map.placeBuilding(unzoned, 0), isFalse);
    map.placeRoadBatch([unzoned]);
    expect(map.kindAt(unzoned), 7);
  });

  test('district suggestions become valid building plots after marking', () {
    final map = SettlementMap()..market.materials = 100;
    for (final (kind, name) in [(0, null), (1, null), (6, 'Завод')]) {
      final plot = map.findDistrictPlot(kind, name: name);
      expect(plot, isNotNull);
      expect(map.paintTerrain(plot!.cell, 9 + plot.district), isTrue);
      expect(map.placementError(plot.cell, kind, name: name), isNull);
    }
  });

  test('suggestions do not promise a plot without building materials', () {
    final map = SettlementMap()..market.materials = 0;
    expect(map.findCourseCell(0), isNull);
    expect(map.findDistrictPlot(0), isNull);
  });

  test('green buffer lowers the number of residents exposed to industry', () {
    final map = SettlementMap();
    const industry = GridCell(24, 21);
    final home = map.cellCenter(20, 18);
    for (final resident in map.people.localResidents) {
      resident.homePosition = home;
    }
    final unbuffered = map.industrialResidentsInRange(industry, 'Завод');
    expect(unbuffered, greaterThan(0));
    expect(map.paintTerrain(const GridCell(23, 20), 12), isTrue);
    final buffered = map.industrialResidentsInRange(industry, 'Завод');
    expect(buffered, lessThan(unbuffered));
  });

  test('filter and cleanup policies cost materials and persist', () {
    final map = SettlementMap()..market.materials = 40;
    final nature = Map<String, double>.from(WorldState.defaultNature)
      ..['pollution'] = 60;
    map.climate = WorldState(
      seasonIndex: 0,
      seasonTimer: 0,
      worldYear: 1,
      weather: 'Ясно',
      weatherTimer: 0,
      currentEraIndex: 0,
      nature: nature,
    );
    map.pendingDecisions.addAll(['filters', 'cleanup']);
    expect(map.resolveDecision('filters', accept: true), isTrue);
    expect(map.filtersInstalled, isTrue);
    expect(map.resolveDecision('cleanup', accept: true), isTrue);
    expect(map.climate.nature['pollution'], 42);
    expect(map.climate.nature['wildlife'], 69);
    final restored = SettlementMap()
      ..restore(GameSave.create(payload: map.toJson()));
    expect(restored.filtersInstalled, isTrue);
  });

  test('zoning blocks housing in industrial areas and industry near homes', () {
    final map = SettlementMap()..market.materials = 100;
    const industrialNearHome = GridCell(18, 16);
    expect(map.paintTerrain(industrialNearHome, 11), isTrue);
    expect(map.placementError(industrialNearHome, 6, name: 'Завод'),
        contains('санитарная дистанция'));
    expect(map.placementError(industrialNearHome, 0), contains('район'));

    const residential = GridCell(24, 21);
    expect(map.paintTerrain(residential, 9), isTrue);
    expect(map.placementError(residential, 6, name: 'Каменоломня'),
        contains('жилой район'));
  });

  test('bus stops have a valid cost and may be placed beside a permanent road',
      () {
    final map = SettlementMap();
    map.paintTerrain(const GridCell(12, 12), 9);
    expect(map.placeBuilding(const GridCell(12, 12), 11), isTrue);
  });
  test('river, elevation and district edits survive save restoration', () {
    final map = SettlementMap();
    expect(map.paintTerrain(const GridCell(0, 0), 5), isTrue);
    expect(map.paintTerrain(const GridCell(1, 0), 7), isTrue);
    expect(map.paintTerrain(const GridCell(2, 0), 11), isTrue);

    final save = GameSave.create(payload: map.toJson());
    final restored = SettlementMap()..restore(save);
    final payload = restored.toJson();

    expect(payload['riverCells'], [0]);
    expect(payload['elevations'], {'1': 2});
    expect((payload['districts'] as Map)['2'], 2);
  });

  test('permanent avenue cells reject buildings and terrain edits', () {
    final map = SettlementMap();

    expect(SettlementMap.isPermanentRoadCell(13, 10), isTrue);
    expect(map.placeBuilding(const GridCell(13, 10), 0), isFalse);
    expect(map.paintTerrain(const GridCell(13, 10), 5), isFalse);
    expect(SettlementMap.isPermanentRoadCell(12, 10), isFalse);
  });

  test('moves the old starter building off the permanent avenue on load', () {
    final map = SettlementMap()
      ..restore(GameSave.create(
        payload: {
          'buildings': [
            {'column': 13, 'row': 10, 'kind': 3, 'visible': true}
          ]
        },
      ));

    final building = (map.toJson()['buildings'] as List).single as Map;
    expect(building['column'], 12);
    expect(building['row'], 10);
  });
}
