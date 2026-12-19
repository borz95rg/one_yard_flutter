import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/city_scenario.dart';
import 'package:one_yard_flutter/main.dart';
import 'package:one_yard_flutter/persistence/game_save.dart';

void main() {
  test('challenge wins only after sustained objectives and persists', () {
    final scenario = CityScenario(kind: ScenarioKind.foodSecurity);
    bool tick(double dt, double food) => scenario.tick(dt,
      population: 8, farms: 2, homes: 3, food: food, treasury: 0);
    expect(tick(20, 55), isFalse);
    expect(tick(1, 50), isFalse);
    expect(scenario.stableSeconds, 0);
    expect(tick(30, 55), isTrue);
    expect(scenario.status, ScenarioStatus.won);
    final map = SettlementMap()..scenario = scenario;
    final restored = SettlementMap()..restore(GameSave.create(payload: map.toJson()));
    expect(restored.scenario.status, ScenarioStatus.won);
  });

  test('shortage causes defeat once', () {
    final scenario = CityScenario(kind: ScenarioKind.growingCity);
    bool tick(double dt) => scenario.tick(dt, population: 8, farms: 1,
      homes: 3, food: 0, treasury: 0);
    expect(tick(59), isFalse);
    expect(tick(1), isTrue);
    expect(scenario.status, ScenarioStatus.lost);
    expect(tick(10), isFalse);
  });
}
