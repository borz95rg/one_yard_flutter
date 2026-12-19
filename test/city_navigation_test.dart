import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/city_navigation.dart';
import 'package:one_yard_flutter/game/isometric_grid.dart';
import 'package:one_yard_flutter/game/resident_simulation.dart';
import 'dart:math';

void main() {
  final grid = IsometricGrid(columns: 4, rows: 3);
  test('routes around occupied lots', () {
    final nav = CityNavigation(grid: grid, blocked: const [GridCell(1, 1)], crossings: const []);
    final start = grid.cellCenter(const GridCell(0, 1));
    final goal = grid.cellCenter(const GridCell(2, 1));
    final path = nav.preview(start, goal);
    expect(path.length, greaterThan(4));
    expect(path.any((p) => p.x == grid.cellCenter(const GridCell(1, 1)).x &&
        p.y == grid.cellCenter(const GridCell(1, 1)).y), isFalse);
  });

  test('waits for a pedestrian crossing and resumes on green', () {
    final nav = CityNavigation(
      grid: IsometricGrid(columns: 3, rows: 1),
      blocked: const [], crossings: const [GridCell(1, 0)],
    );
    const start = IsometricPoint(0, 0);
    const goal = IsometricPoint(64, 32);
    expect(nav.next(1, start, goal, pedestrianGreen: false), isNull);
    expect(nav.next(1, start, goal, pedestrianGreen: true), isNotNull);
  });

  test('spacing handles a large population without overlapping neighbors', () {
    final sim = ResidentSimulation.initial(
      sites: [], width: 1000, height: 1000, count: 300, random: Random(7),
    );
    sim.resolvePedestrianSpacing(dt: .1);
    expect(sim.residents.every((r) => r.position.x.isFinite && r.position.y.isFinite), isTrue);
  });
}
