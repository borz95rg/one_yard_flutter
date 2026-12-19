import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/civilization_simulation.dart';
import 'package:one_yard_flutter/game/isometric_grid.dart';
import 'package:one_yard_flutter/game/resident_simulation.dart';

ResidentAgent adult(int id) => ResidentAgent(
      id: id,
      name: 'Житель $id',
      position: IsometricPoint(id * 10.0, 0),
      gender: 'М',
      age: 25,
      personality: 'normal',
      needs: ResidentNeeds(.2, .2, .2),
      morale: .7,
      wallet: 10,
    );

void main() {
  test('named faction and agreements survive a save round trip', () {
    final civ = CivilizationSimulation();
    final people = [for (var i = 1; i <= 6; i++) adult(i)];
    expect(civ.createPlayerFaction('Первый двор', 0xff658ed8, people),
        startsWith('🎌'));
    expect(civ.createPlayerFaction('Второй двор', 0xffdc9160, people),
        startsWith('🎌'));
    final a = civ.factions.first.id, b = civ.factions.last.id;
    expect(civ.proposeFactionAgreement(a, b), contains('Соглашение'));
    expect(civ.hasFactionAgreement(b, a), isTrue);
    final restored = CivilizationSimulation.fromJson(civ.toJson());
    expect(
        restored.factions.map((f) => f.name), ['Первый двор', 'Второй двор']);
    expect(restored.hasFactionAgreement(a, b), isTrue);
    expect(people.map((p) => p.factionId).toSet(), {a, b});
  });

  test('invalid creation leaves residents unchanged', () {
    final civ = CivilizationSimulation();
    final people = [adult(1), adult(2)];
    expect(civ.createPlayerFaction('', 0xff658ed8, people),
        isNot(startsWith('🎌')));
    expect(civ.createPlayerFaction('Двор', 0xff658ed8, people),
        isNot(startsWith('🎌')));
    expect(civ.factions, isEmpty);
    expect(people.every((p) => p.factionId == null), isTrue);
  });
}
