import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/district_life.dart';

void main() {
  test('district boundaries follow the permanent streets', () {
    expect(DistrictLife.districtAt(0, 0), 0);
    expect(DistrictLife.districtAt(6, 7), 0);
    expect(DistrictLife.districtAt(7, 8), 5);
    expect(DistrictLife.districtAt(27, 23), 15);
  });

  test('district changes, public sentiment and news persist', () {
    final life = DistrictLife();
    void update(List<DistrictFactionSample> factions) {
      life.update(20,
          residents: [const DistrictResidentSample(1, 1, .8)],
          factions: factions,
          civicServices: false,
          serviceDistricts: {0},
          factionName: (id) => 'Группа $id');
    }

    update([
      const DistrictFactionSample(1, 1, 1, 1, 3),
      const DistrictFactionSample(2, 1, 1, 1, 3)
    ]);
    expect(life.districts[0].contested, isTrue);
    expect(life.districts[0].population, 1);
    update([const DistrictFactionSample(2, 1, 1, 1, 3)]);
    expect(life.districts[0].owner, 2);
    expect(life.districts[0].history, isNotEmpty);
    final restored =
        DistrictLife.fromJson(jsonDecode(jsonEncode(life.toJson())));
    expect(restored.districts[0].owner, 2);
    expect(restored.districts[0].trust, life.districts[0].trust);
    expect(restored.news, life.news);
  });

  test('local services reduce fear', () {
    final life = DistrictLife();
    life.update(20,
        residents: const [],
        factions: [const DistrictFactionSample(1, 1, 1, 1, 3)],
        civicServices: false,
        serviceDistricts: {0},
        factionName: (_) => 'Группа');
    expect(life.districts[0].fear, lessThan(.1));
    expect(life.districts[0].trust, greaterThan(.75));
  });
}
