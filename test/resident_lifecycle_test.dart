import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/city_economy.dart';
import 'package:one_yard_flutter/game/civilization_simulation.dart';
import 'package:one_yard_flutter/game/isometric_grid.dart';
import 'package:one_yard_flutter/game/resident_simulation.dart';

ResidentAgent resident({
  required int id,
  required String name,
  required double age,
  required double lifeExpectancy,
  int settlementIndex = 0,
}) =>
    ResidentAgent(
      id: id,
      name: name,
      position: const IsometricPoint(0, 0),
      gender: 'М',
      age: age,
      lifeExpectancy: lifeExpectancy,
      personality: 'normal',
      needs: ResidentNeeds(.2, .2, .1),
      morale: .7,
      wallet: 10,
      settlementIndex: settlementIndex,
    );

void main() {
  test('lifespan persists and death releases spouse and active population', () {
    final elder = resident(id: 1, name: 'Алан', age: 69.99, lifeExpectancy: 70)
      ..spouseId = 2;
    final partner = resident(id: 2, name: 'Айша', age: 42, lifeExpectancy: 100)
      ..spouseId = 1;
    final simulation = ResidentSimulation.restore(
      source: [elder.toJson(), partner.toJson()],
      sites: const [],
      width: 100,
      height: 100,
    );
    final departed = <ResidentAgent>[];

    simulation.update(.7, onDeath: departed.add);

    expect(simulation.residents.map((r) => r.id), [2]);
    expect(simulation.residents.single.spouseId, isNull);
    expect(departed.single.name, 'Алан');
    expect(ResidentAgent.fromJson(partner.toJson()).lifeExpectancy, 100);
  });

  test('residents in satellite settlements also reach end of life', () {
    final elder = resident(
        id: 4, name: 'Бек', age: 69.95, lifeExpectancy: 70, settlementIndex: 1);
    final population = [elder];
    final events = CivilizationSimulation().update(
      dt: 6,
      residents: const [],
      allResidents: population,
      sites: const [],
      market: MarketState(),
    );

    expect(population, isEmpty);
    expect(events.any((event) => event.contains('Бек')), isTrue);
  });
}
