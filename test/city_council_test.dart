import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/city_council.dart';
import 'package:one_yard_flutter/game/city_economy.dart';
import 'package:one_yard_flutter/game/district_life.dart';

void main() {
  test('council charges once, pulses and survives a save', () {
    final market = MarketState(treasury: 50);
    final council = CityCouncil();
    expect(council.start(CouncilProgramType.foodAid, 2, market), isNull);
    expect(market.treasury, 28);
    expect(council.start(CouncilProgramType.foodAid, 2, market), isNotNull);
    expect(market.treasury, 28);
    var pulses = 0;
    council.update(45, (_) {
      pulses++;
      return 2;
    });
    expect(pulses, 2);
    final restored =
        CityCouncil.fromJson(jsonDecode(jsonEncode(council.toJson())));
    expect(restored.spent, 22);
    expect(restored.programs.single.helped, 4);
    expect(restored.update(75, (_) => 1), hasLength(1));
    expect(restored.programs, isEmpty);
  });

  test('group purchases transfer real stock and money', () {
    final market = MarketState(food: 50, materials: 28, businessFunds: 10);
    final (food, materials, cost) = market.sellFactionSupplies(20,
        foodWanted: 2, materialsWanted: 5, foodReserve: 10);
    expect(food, 2);
    expect(materials, 5);
    expect(cost, 19);
    expect(market.food, 48);
    expect(market.materials, 23);
    expect(market.businessFunds, 29);
    expect(market.factionSales, 19);
  });

  test('district causes affect trust and food aid uses stock', () {
    final life = DistrictLife();
    life.update(20,
        residents: const [DistrictResidentSample(1, 1, .4, hungry: true)],
        factions: const [],
        civicServices: false,
        factionName: (_) => '');
    expect(life.districts[0].causes['hungry'], 1);
    expect(life.districts[0].trust, lessThan(life.districts[1].trust));
    final market = MarketState(food: .2, fishStock: 0, meatStock: 0);
    expect(market.provideCouncilFood(.35), .2);
    expect(market.availableFood, 0);
  });
}
