import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/isometric_grid.dart';
import 'package:one_yard_flutter/game/city_economy.dart';
import 'package:one_yard_flutter/game/resident_simulation.dart';

void main() {
  test('preferred profession persists and takes effect on the next cycle', () {
    final people =
        ResidentSimulation.initial(sites: [], width: 100, height: 100);
    final worker = people.localResidents.firstWhere((r) =>
        r.age >= ResidentAge.adult &&
        r.age < ResidentAge.senior &&
        r.education < 58);
    worker.preferredJob = 'Строитель';
    final restored = ResidentAgent.fromJson(worker.toJson());
    expect(restored.preferredJob, 'Строитель');
    final market = MarketState(jobPriority: 'Еда');
    final sites = [
      ResidentSite(IsometricPoint(50, 50), 'совет'),
      ResidentSite(IsometricPoint(60, 50), 'ферма'),
    ];
    market.update(dt: 10, residents: [restored], sites: sites);
    expect(restored.job, 'Строитель');
    restored.preferredJob = null;
    market.update(dt: 10, residents: [restored], sites: sites);
    expect(restored.job, 'Фермер');
  });

  test('cycle report marks residents without nearby food access', () {
    final people =
        ResidentSimulation.initial(sites: [], width: 100, height: 100);
    final market = MarketState(food: 20);
    market.update(dt: 10, residents: people.localResidents, sites: []);
    expect(market.lastCycle['foodConsumed'], 0);
    expect(market.lastCycle['householdsWithFoodAccess'], 0);
    expect(market.lastCycle['householdsWithoutFood'],
        people.localResidents.length);
    expect(market.lastCycle['foodMade'], greaterThanOrEqualTo(0));
    expect(MarketState.fromJson(market.toJson()).lastCycle, market.lastCycle);
  });
  test('job priority is saved and affects assignments', () {
    final people =
        ResidentSimulation.initial(sites: [], width: 100, height: 100);
    final market = MarketState(jobPriority: 'Материалы');
    market.update(dt: 10, residents: people.localResidents, sites: [
      ResidentSite(IsometricPoint(50, 50), 'совет'),
      ResidentSite(IsometricPoint(60, 50), 'ферма'),
    ]);
    expect(people.localResidents.any((person) => person.job == 'Строитель'),
        isTrue);
    expect(MarketState.fromJson(market.toJson()).jobPriority, 'Материалы');
  });
  test('warehouses enforce separate limits for each resource', () {
    final market = MarketState(
      food: 900,
      fishStock: 900,
      meatStock: 900,
      materials: 900,
      goods: 900,
    );

    market.update(
      dt: 0,
      residents: const [],
      sites: const [],
      warehouses: 1,
    );

    expect(market.food, market.foodStorageCapacity);
    expect(market.fishStock, market.fishStorageCapacity);
    expect(market.meatStock, market.meatStorageCapacity);
    expect(market.materials, market.materialStorageCapacity);
    expect(market.goods, market.goodsStorageCapacity);
    expect(market.storageCapacity, 750);
    expect(market.storedResources, market.storageCapacity);
  });

  test('resource-specific storage capacities survive a save round-trip', () {
    final market = MarketState()..goodsStorageCapacity = 321;

    final restored = MarketState.fromJson(market.toJson());

    expect(restored.goodsStorageCapacity, 321);
  });

  test('storage share changes keep the total capacity and persist', () {
    final market = MarketState();
    market.update(
      dt: 0,
      residents: const [],
      sites: const [],
      warehouses: 1,
    );

    market.setStorageShare(StoredResource.fish, .3);

    expect(market.fishStorageCapacity, 225);
    expect(market.storageCapacity, 750);
    expect(
      market.foodStorageShare +
          market.fishStorageShare +
          market.meatStorageShare +
          market.materialStorageShare +
          market.goodsStorageShare,
      closeTo(1, 1e-9),
    );
    final restored = MarketState.fromJson(market.toJson());
    expect(restored.fishStorageShare, closeTo(.3, 1e-9));
  });

  test('legacy accelerated age is reduced by elapsed game years', () {
    final saved = ResidentAgent.fromJson({
      'id': 1,
      'age': 1626,
    }, legacyYearsElapsed: 24);
    expect(saved.age, closeTo(29.7, .1));
    expect(ResidentAgent.fromJson(saved.toJson()).age, saved.age);
  });

  test('old city age drift restores a mixed adult cohort', () {
    final saved = [1464, 1626, 1687]
        .indexed
        .map((entry) => {'id': entry.$1 + 1, 'age': entry.$2})
        .toList();
    final restored = ResidentSimulation.restore(
      source: saved,
      sites: const [],
      width: 100,
      height: 100,
      legacyYearsElapsed: 6,
    );
    expect(restored.residents.every((r) => r.age >= ResidentAge.adult), isTrue);
    expect(restored.residents.every((r) => r.age < ResidentAge.senior), isTrue);
    expect(restored.residents.last.age, closeTo(43.1, .1));
  });

  test('wages come from business funds and payroll tax goes to treasury', () {
    final resident = ResidentSimulation.initial(
      sites: const [],
      width: 100,
      height: 100,
    ).localResidents.first;
    final market = MarketState(businessFunds: 10, taxRate: .1);
    final before = resident.wallet;
    final paid = market.payWage(resident, 14);
    expect(paid, 10);
    expect(resident.wallet, closeTo(before + 9, 1e-9));
    expect(market.businessFunds, 0);
    expect(market.treasury, closeTo(1, 1e-9));
  });

  test('quarry employs builders and produces finite construction material', () {
    final worker = ResidentAgent(
      id: 1,
      name: 'Строитель',
      position: IsometricPoint(50, 50),
      gender: 'М',
      age: 35,
      personality: 'builder',
      needs: ResidentNeeds(.2, .2, .1),
      morale: .7,
      wallet: 20,
    );
    final quarry =
        ResidentSite(IsometricPoint(50, 50), 'каменоломня', mapId: 9);
    final market = MarketState();
    market.update(dt: 10, residents: [worker], sites: [quarry]);
    expect(worker.job, 'Строитель');
    expect(worker.workplaceId, 9);
    expect(market.lastCycle['materialsMade'], closeTo(.9, .001));
    expect(market.materials, greaterThan(28));
  });

  test('crafts spend materials and traders do not create goods from nothing',
      () {
    final artisan = ResidentAgent(
      id: 1,
      name: 'Ремесленник',
      position: IsometricPoint(50, 50),
      gender: 'Ж',
      age: 35,
      personality: 'mystic',
      needs: ResidentNeeds(.2, .2, .1),
      morale: .7,
      wallet: 20,
    );
    final market = MarketState(materials: 2, goods: 0);
    market.update(
      dt: 10,
      residents: [artisan],
      sites: [ResidentSite(IsometricPoint(50, 50), 'мастерская', mapId: 3)],
    );
    expect(artisan.job, 'Ремесленник');
    expect(market.lastCycle['goodsMade'], closeTo(1.1, .001));
    expect(market.lastCycle['materialsUsedForGoods'], closeTo(.605, .001));

    final trader = ResidentAgent(
      id: 2,
      name: 'Торговец',
      position: IsometricPoint(50, 50),
      gender: 'М',
      age: 35,
      personality: 'explorer',
      needs: ResidentNeeds(.2, .2, .1),
      morale: .7,
      wallet: 20,
    );
    final emptyMarket = MarketState(materials: 0, goods: 0);
    emptyMarket.update(
      dt: 10,
      residents: [trader],
      sites: [ResidentSite(IsometricPoint(50, 50), 'рынок', mapId: 4)],
    );
    expect(emptyMarket.lastCycle['goodsMade'], 0);
  });

  test('factory creates goods from material and employs builders', () {
    final worker = ResidentAgent(
      id: 1,
      name: 'Рабочий',
      position: IsometricPoint(50, 50),
      gender: 'М',
      age: 35,
      personality: 'builder',
      needs: ResidentNeeds(.2, .2, .1),
      morale: .7,
      wallet: 20,
    );
    final factory = ResidentSite(IsometricPoint(50, 50), 'завод', mapId: 8);
    final market = MarketState(materials: 2, goods: 0);

    market.update(dt: 10, residents: [worker], sites: [factory]);

    expect(worker.job, 'Строитель');
    expect(worker.workplaceId, 8);
    expect(market.lastCycle['factoryGoodsMade'], closeTo(1.5, .001));
    expect(market.lastCycle['materialsUsedForGoods'], closeTo(1.2, .001));
  });
}
