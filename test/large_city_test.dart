import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/resident_simulation.dart';
import 'package:one_yard_flutter/main.dart';

void main() {
  test('large city simulation remains finite', () {
    final map = SettlementMap();
    map.people = ResidentSimulation.initial(
      sites: map.people.sites,
      width: SettlementMap.tileW * SettlementMap.columns,
      height: SettlementMap.tileH * SettlementMap.rows,
      count: 200,
      random: Random(42),
    );
    expect(map.people.localResidents, hasLength(200));
    final watch = Stopwatch()..start();
    for (var i = 0; i < 240; i++) {
      map.update(.25);
    }
    watch.stop();
    debugPrint(
        '200 residents, 60 simulation seconds: ${watch.elapsedMilliseconds} ms');
    expect(map.people.localResidents, isNotEmpty);
    expect(
        map.people.localResidents
            .every((r) => r.position.x.isFinite && r.position.y.isFinite),
        isTrue);
  });
}
