import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/nature_simulation.dart';
import 'package:one_yard_flutter/game/world_state.dart';

void main() {
  test('season advances without creating food when no farm exists', () {
    final initial = WorldState.initial();
    final result = NatureSimulation(random: () => 0.9).update(
      state: initial,
      dt: 55,
      residentCount: 20,
      food: 10,
    );
    expect(result.state.seasonIndex, 1);
    expect(result.state.seasonTimer, 0);
    expect(result.state.nature['harvests'], 0);
    expect(result.food, 10); // no seasonal food without farms
    expect(result.events.single, contains('нужны фермы'));
  });

  test('seasonal harvest is created by farms and recorded', () {
    final result = NatureSimulation(random: () => 0.9).update(
      state: WorldState.initial(),
      dt: 55,
      residentCount: 20,
      food: 10,
      farmCount: 2,
    );
    expect(result.state.nature['harvests'], 1);
    expect(result.food, greaterThan(10));
    expect(result.events.single, contains('2 ферм'));
  });

  test('winter increments world year and consumes winter food', () {
    final winter = WorldState(
      seasonIndex: 3,
      seasonTimer: 54,
      worldYear: 4,
      weather: 'Ясно',
      weatherTimer: 0,
      currentEraIndex: 0,
      nature: WorldState.defaultNature,
    );
    final result = NatureSimulation(random: () => 0.9).update(
      state: winter,
      dt: 1,
      residentCount: 20,
      food: 10,
    );
    expect(result.state.seasonIndex, 0);
    expect(result.state.worldYear, 5);
    expect(result.food, 8); // ceil(20 * .08)
  });

  test('catches up every season when a long frame spans a full year', () {
    final result = NatureSimulation(random: () => 0.9).update(
      state: WorldState.initial(),
      dt: 220,
      residentCount: 20,
      food: 10,
    );
    expect(result.state.seasonIndex, 0);
    expect(result.state.worldYear, 2);
    expect(result.state.nature['harvests'], 0);
    expect(result.food, 8); // winter consumes 8; no farm harvest
  });

  test('natural hazard roll reproduces drought counters and food loss', () {
    var calls = 0;
    final simulation = NatureSimulation(random: () {
      calls++;
      return calls == 1 ? 0.9 : 0.05;
    });
    final result = simulation.update(
      state: WorldState(
        seasonIndex: 0,
        seasonTimer: 0,
        worldYear: 1,
        weather: 'Ясно',
        weatherTimer: 0,
        currentEraIndex: 0,
        nature: WorldState.defaultNature,
        natureEventTimer: 37,
      ),
      dt: 1,
      residentCount: 20,
      food: 100,
    );
    expect(result.state.weather, 'Засуха');
    expect(result.state.nature['droughts'], 1);
    expect(result.food, 92);
    expect(result.state.nature['soil'], 69);
    expect(result.events.single, contains('Засуха'));
  });

  test('rejects negative or non-finite delta time', () {
    expect(
        () => NatureSimulation().update(
              state: WorldState.initial(),
              dt: -1,
              residentCount: 1,
              food: 0,
            ),
        throwsArgumentError);
    expect(
        () => NatureSimulation().update(
              state: WorldState.initial(),
              dt: double.nan,
              residentCount: 1,
              food: 0,
            ),
        throwsArgumentError);
  });
}
