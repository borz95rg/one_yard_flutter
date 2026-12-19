import 'dart:math';

import 'resident_simulation.dart';

enum StoredResource { food, fish, meat, materials, goods }

class MarketState {
  MarketState({
    this.food = 45,
    this.fishStock = 0,
    this.meatStock = 0,
    this.materials = 28,
    this.goods = 18,
    this.tradeVolume = 0,
    this.foodPrice = 2,
    this.materialPrice = 3,
    this.goodsPrice = 4,
    this.treasury = 0,
    this.businessFunds = 24,
    this.taxRate = 0.08,
    this.storageCapacity = 250,
    this.foodStorageCapacity = 120,
    this.fishStorageCapacity = 25,
    this.meatStorageCapacity = 25,
    this.materialStorageCapacity = 45,
    this.goodsStorageCapacity = 35,
    this.foodStorageShare = .48,
    this.fishStorageShare = .1,
    this.meatStorageShare = .1,
    this.materialStorageShare = .18,
    this.goodsStorageShare = .14,
    this.busTicketFare = .75,
    this.jobPriority = 'Авто',
  });

  double food;
  double fishStock;
  double meatStock;
  double materials;
  double goods;
  double tradeVolume;
  double foodPrice;
  double materialPrice;
  double goodsPrice;
  double treasury;

  /// Working capital used by local employers to pay wages.
  double businessFunds;
  double taxRate;
  double storageCapacity;
  double foodStorageCapacity;
  double fishStorageCapacity;
  double meatStorageCapacity;
  double materialStorageCapacity;
  double goodsStorageCapacity;
  double foodStorageShare;
  double fishStorageShare;
  double meatStorageShare;
  double materialStorageShare;
  double goodsStorageShare;
  double busTicketFare;
  String jobPriority;
  double transitRevenue = 0;
  int ticketsSold = 0;
  double fishProduction = 0;
  double meatProduction = 0;
  double _timer = 0;
  int _warehouseCount = 0;
  Map<String, double> lastCycle = {};
  int employedAdults = 0;
  int openWorkplaces = 0;
  double factionSales = 0;

  double get availableFood => food + fishStock + meatStock;
  double get storedResources =>
      food + fishStock + meatStock + materials + goods;

  EconomyMetrics get metrics => EconomyMetrics(
        food: food,
        fish: fishStock,
        meat: meatStock,
        materials: materials,
        goods: goods,
        treasury: treasury,
        taxRate: taxRate,
        tradeVolume: tradeVolume,
      );

  Map<String, dynamic> toJson() => {
        'food': food,
        'fishStock': fishStock,
        'meatStock': meatStock,
        'materials': materials,
        'goods': goods,
        'tradeVolume': tradeVolume,
        'foodPrice': foodPrice,
        'materialPrice': materialPrice,
        'goodsPrice': goodsPrice,
        'treasury': treasury,
        'businessFunds': businessFunds,
        'taxRate': taxRate,
        'storageCapacity': storageCapacity,
        'foodStorageCapacity': foodStorageCapacity,
        'fishStorageCapacity': fishStorageCapacity,
        'meatStorageCapacity': meatStorageCapacity,
        'materialStorageCapacity': materialStorageCapacity,
        'goodsStorageCapacity': goodsStorageCapacity,
        'foodStorageShare': foodStorageShare,
        'fishStorageShare': fishStorageShare,
        'meatStorageShare': meatStorageShare,
        'materialStorageShare': materialStorageShare,
        'goodsStorageShare': goodsStorageShare,
        'warehouseCount': _warehouseCount,
        'busTicketFare': busTicketFare,
        'jobPriority': jobPriority,
        'transitRevenue': transitRevenue,
        'ticketsSold': ticketsSold,
        'fishProduction': fishProduction,
        'meatProduction': meatProduction,
        'timer': _timer,
        'lastCycle': lastCycle,
        'employedAdults': employedAdults,
        'openWorkplaces': openWorkplaces,
        'factionSales': factionSales,
      };

  factory MarketState.fromJson(Map<String, dynamic> data) {
    final market = MarketState(
      jobPriority: const ['Авто', 'Еда', 'Материалы', 'Торговля']
              .contains(data['jobPriority'])
          ? data['jobPriority'] as String
          : 'Авто',
      food: _read(data, 'food', 45),
      fishStock: _read(data, 'fishStock', 0),
      meatStock: _read(data, 'meatStock', 0),
      materials: _read(data, 'materials', 28),
      goods: _read(data, 'goods', 18),
      tradeVolume: _read(data, 'tradeVolume', 0),
      foodPrice: _read(data, 'foodPrice', 2),
      materialPrice: _read(data, 'materialPrice', 3),
      goodsPrice: _read(data, 'goodsPrice', 4),
      treasury: _read(data, 'treasury', 0),
      businessFunds: _read(data, 'businessFunds', 0),
      taxRate: _read(data, 'taxRate', .08).clamp(0, .5).toDouble(),
      storageCapacity: _read(data, 'storageCapacity', 250),
      foodStorageCapacity: _read(data, 'foodStorageCapacity', 120),
      fishStorageCapacity: _read(data, 'fishStorageCapacity', 25),
      meatStorageCapacity: _read(data, 'meatStorageCapacity', 25),
      materialStorageCapacity: _read(data, 'materialStorageCapacity', 45),
      goodsStorageCapacity: _read(data, 'goodsStorageCapacity', 35),
      foodStorageShare: _read(data, 'foodStorageShare', .48),
      fishStorageShare: _read(data, 'fishStorageShare', .1),
      meatStorageShare: _read(data, 'meatStorageShare', .1),
      materialStorageShare: _read(data, 'materialStorageShare', .18),
      goodsStorageShare: _read(data, 'goodsStorageShare', .14),
      busTicketFare: _read(data, 'busTicketFare', .75).clamp(0, 3).toDouble(),
    ).._warehouseCount =
        _read(data, 'warehouseCount', 0).floor().clamp(0, 1 << 31);
    market._normalizeStorageShares();
    final report = data['lastCycle'];
    if (report is Map) {
      market.lastCycle = {
        for (final entry in report.entries)
          if (entry.key is String &&
              entry.value is num &&
              (entry.value as num).isFinite)
            entry.key as String: entry.key == 'seasonalFoodChange'
                ? (entry.value as num).toDouble()
                : max(0, (entry.value as num).toDouble()),
      };
    }
    market.employedAdults = (data['employedAdults'] is num
            ? (data['employedAdults'] as num).toInt()
            : 0)
        .clamp(0, 1 << 20)
        .toInt();
    market.openWorkplaces = (data['openWorkplaces'] is num
            ? (data['openWorkplaces'] as num).toInt()
            : 0)
        .clamp(0, 1 << 20)
        .toInt();
    return market
      ..factionSales = _read(data, 'factionSales', 0)
      ..fishProduction = _read(data, 'fishProduction', 0)
      ..meatProduction = _read(data, 'meatProduction', 0)
      ..transitRevenue = _read(data, 'transitRevenue', 0)
      ..ticketsSold = _read(data, 'ticketsSold', 0).floor().clamp(0, 1 << 31)
      .._timer = _read(data, 'timer', 0).clamp(0, 10).toDouble();
  }

  bool collectTransitFare(ResidentAgent resident) {
    if (busTicketFare > 0 && resident.wallet < busTicketFare) return false;
    resident.wallet = max(0, resident.wallet - busTicketFare);
    treasury += busTicketFare;
    transitRevenue += busTicketFare;
    ticketsSold++;
    return true;
  }

  /// Ports updateMarketEconomy() in the HTML source as a ten-second market
  /// step. Site roles supply the starting production and trade buildings.
  List<String> update({
    required double dt,
    required List<ResidentAgent> residents,
    required List<ResidentSite> sites,
    int technologyLevel = 1,
    int eraIndex = 0,
    int warehouses = 0,
    bool Function(ResidentAgent, ResidentSite)? foodAccess,
  }) {
    if (!dt.isFinite || dt < 0) throw ArgumentError.value(dt, 'dt');
    _warehouseCount = max(0, warehouses).toInt();
    storageCapacity = 250 + _warehouseCount * 500;
    _recalculateStorageCaps();
    _fitInventoryToCapacity();
    _timer += dt;
    if (_timer < 10) return const [];
    _timer %= 10;

    assignJobs(residents, sites);
    final adults = residents
        .where((r) => r.age >= ResidentAge.adult && r.age < ResidentAge.senior)
        .toList();
    final farmers = adults.where((r) => r.job == 'Фермер').length;
    final builders = adults.where((r) => r.job == 'Строитель').length;
    final traders = adults.where((r) => r.job == 'Торговец').length;
    final artisans = adults.where((r) => r.job == 'Ремесленник').length;
    final techBonus = 1 + (technologyLevel - 1) * 0.055 + eraIndex * 0.035;
    final fishers = adults.where((r) => r.job == 'Рыбак').length;
    final herders = adults.where((r) => r.job == 'Скотник').length;
    final quarries =
        sites.where((s) => s.role == 'каменоломня' && !s.disabled).length;
    final quarryIds = sites
        .where((s) => s.role == 'каменоломня' && !s.disabled)
        .map((s) => s.mapId)
        .whereType<int>()
        .toSet();
    final quarryWorkers = adults
        .where((r) =>
            (r.job == 'Строитель' || r.job == 'Инженер') &&
            quarryIds.contains(r.workplaceId))
        .length;
    final factories =
        sites.where((s) => s.role == 'завод' && !s.disabled).toList();
    final factoryIds = factories.map((s) => s.mapId).whereType<int>().toSet();
    final factoryWorkers = adults
        .where((r) =>
            (r.job == 'Строитель' || r.job == 'Инженер') &&
            factoryIds.contains(r.workplaceId))
        .length;
    fishProduction = min(fishers,
            sites.where((s) => s.role == 'рыболовство' && !s.disabled).length) *
        .7;
    meatProduction = min(
            herders,
            sites
                .where((s) => s.role == 'животноводство' && !s.disabled)
                .length) *
        .9;
    final farms = sites.where((s) => s.role == 'ферма' && !s.disabled).length;
    final foodMade = min(farmers, farms * 4) * 1.8 * techBonus;
    final materialsMade = min(quarryWorkers, quarries * 2) * 0.9 * techBonus;
    final storedFoodMade = min(foodMade, max(0, foodStorageCapacity - food)) +
        min(fishProduction * techBonus,
            max(0, fishStorageCapacity - fishStock)) +
        min(meatProduction * techBonus,
            max(0, meatStorageCapacity - meatStock));
    final beforeMaterials = materials;
    final beforeGoods = goods;
    _storeProduction(
      food: foodMade,
      fish: fishProduction * techBonus,
      meat: meatProduction * techBonus,
      materials: materialsMade,
      goods: 0,
    );
    // Crafts and factories use raw material; merchants sell finished goods
    // instead of creating them from nothing.
    const materialPerGoodsUnit = .55;
    const factoryMaterialPerUnit = .8;
    final goodsRoom = max(0.0, goodsStorageCapacity - goods);
    final artisanGoods = min(artisans * 1.1 * techBonus,
            min(goodsRoom, materials / materialPerGoodsUnit))
        .toDouble();
    final artisanMaterialUse = artisanGoods * materialPerGoodsUnit;
    final factoryGoods = min(
            factoryWorkers * 1.5 * techBonus,
            min(
                max(0.0, goodsRoom - artisanGoods),
                max(0.0, materials - artisanMaterialUse) /
                    factoryMaterialPerUnit))
        .toDouble();
    final factoryMaterialUse = factoryGoods * factoryMaterialPerUnit;
    final goodsMade = artisanGoods + factoryGoods;
    final materialsUsedForGoods = artisanMaterialUse + factoryMaterialUse;
    materials = max(0.0, materials - materialsUsedForGoods);
    _storeProduction(food: 0, fish: 0, meat: 0, materials: 0, goods: goodsMade);
    final foodReport = _serveMeals(residents, sites, foodAccess);
    final consumed = foodReport.$1;
    final marketBuildings =
        sites.where((s) => s.role == 'рынок' && !s.disabled).length;
    final tradingPower = max(1, traders + marketBuildings * 2);
    var revenue = 0.0;
    var soldFood = 0.0, soldMaterials = 0.0, soldGoods = 0.0;
    // Keep a population-sized reserve before exporting surplus.
    final foodReserve = min(
        foodStorageCapacity + fishStorageCapacity + meatStorageCapacity,
        max(18.0, residents.length * 2.0));
    if (availableFood > foodReserve) {
      final sold = min(availableFood - foodReserve, tradingPower * 0.7);
      _removeFood(sold);
      soldFood = sold;
      revenue += sold * foodPrice;
      tradeVolume += sold;
    }
    final materialReserve =
        min(materialStorageCapacity, max(12.0, residents.length * 1.5));
    if (materials > materialReserve) {
      final sold = min(
          materials - materialReserve, builders * 0.25 + marketBuildings * 0.7);
      materials -= sold;
      soldMaterials = sold;
      revenue += sold * materialPrice;
      tradeVolume += sold;
    }
    if (goods > 10) {
      final sold = min(goods - 6, tradingPower * 0.5);
      goods -= sold;
      soldGoods = sold;
      revenue += sold * goodsPrice;
      tradeVolume += sold;
    }

    final taxIncome = 0.0; // Wage taxes are booked when payroll is paid.
    final upkeep = sites.length * 0.12 + residents.length * 0.025;
    final tradeBusinessIncome = revenue * .84;
    businessFunds += tradeBusinessIncome;
    treasury = max(0, treasury + revenue * 0.16 + taxIncome - upkeep);
    lastCycle = {
      'foodMade': storedFoodMade.toDouble(),
      'materialsMade': min(
          materialsMade, max(0.0, materialStorageCapacity - beforeMaterials)),
      'goodsMade': min(goodsMade, max(0.0, goodsStorageCapacity - beforeGoods)),
      'materialsUsedForGoods': materialsUsedForGoods,
      'factoryGoodsMade': factoryGoods,
      'foodConsumed': consumed,
      'foodDemand': foodReport.$2,
      'householdsWithFoodAccess': foodReport.$3.toDouble(),
      'householdsWithoutFood': foodReport.$4.toDouble(),
      'foodSalesToResidents': foodReport.$5,
      'wagesPaid': 0,
      'soldFood': soldFood,
      'soldMaterials': soldMaterials,
      'soldGoods': soldGoods,
      'tradeIncome': revenue * .16,
      'businessTradeIncome': tradeBusinessIncome,
      'taxIncome': taxIncome,
      'upkeep': upkeep,
    };

    if (availableFood < 3) {
      for (final resident in residents) {
        resident.happiness = max(0.05, resident.happiness - 0.025);
        resident.morale = max(0.1, resident.morale - 0.015);
      }
      return ['Нехватка продовольствия: запасы и настроение жителей падают'];
    }
    if (availableFood > 25) {
      for (final resident in residents) {
        resident.happiness = min(1, resident.happiness + 0.004);
      }
    }
    if (materials < 2 && builders > 0) {
      return ['Недостаток строительных материалов замедляет развитие'];
    }
    return const [];
  }

  (double, double, int, int, double) _serveMeals(
      List<ResidentAgent> residents,
      List<ResidentSite> sites,
      bool Function(ResidentAgent, ResidentSite)? foodAccess) {
    const rationPerResident = .34;
    const accessRadiusSquared = 240 * 240;
    final foodSites = sites.where((site) {
      final role = site.role.toLowerCase();
      return !site.disabled &&
          ['рынок', 'ферма', 'торговля', 'магазин'].any(role.contains);
    }).toList();
    final customers = residents.where((resident) {
      final home = resident.homePosition ?? resident.position;
      return foodSites.any((site) {
        if (foodAccess != null) return foodAccess(resident, site);
        final dx = site.position.x - home.x;
        final dy = site.position.y - home.y;
        return dx * dx + dy * dy <= accessRadiusSquared;
      });
    }).toList()
      ..sort((a, b) {
        final hunger = b.needs.hunger.compareTo(a.needs.hunger);
        return hunger != 0 ? hunger : a.id.compareTo(b.id);
      });

    var consumed = 0.0;
    var sales = 0.0;
    final unitPrice = max(.1, foodPrice);
    for (final resident in customers) {
      final ration = min(rationPerResident, availableFood);
      if (ration <= 0) break;
      ResidentAgent payer = resident;
      if (payer.wallet < ration * unitPrice && resident.familyId != null) {
        final householdPayer = residents
            .where((member) =>
                member.familyId == resident.familyId &&
                member.age >= ResidentAge.adult &&
                member.age < ResidentAge.senior)
            .fold<ResidentAgent?>(
                null,
                (best, member) => best == null || member.wallet > best.wallet
                    ? member
                    : best);
        if (householdPayer != null) payer = householdPayer;
      }
      final affordable = min(ration, payer.wallet / unitPrice);
      if (affordable <= 0) continue;
      final cost = affordable * unitPrice;
      _removeFood(affordable);
      payer.wallet = max(0, payer.wallet - cost);
      businessFunds += cost * .85;
      treasury += cost * .15;
      consumed += affordable;
      sales += cost;
      resident.needs.hunger =
          max(0, resident.needs.hunger - .16 * affordable / rationPerResident);
    }
    final demand = residents.length * rationPerResident;
    final served = consumed / rationPerResident;
    final unserved = max(0, residents.length - served).ceil();
    return (
      consumed,
      demand,
      foodSites.isEmpty ? 0 : customers.length,
      unserved,
      sales
    );
  }

  void assignJobs(List<ResidentAgent> residents, List<ResidentSite> sites) {
    final stats = _assignJobs(residents, sites, jobPriority);
    employedAdults = stats.$1;
    openWorkplaces = stats.$2;
  }

  void recordSeasonalFoodChange(double change) {
    if (!change.isFinite || lastCycle.isEmpty) return;
    lastCycle['seasonalFoodChange'] =
        (lastCycle['seasonalFoodChange'] ?? 0) + change;
  }

  void recordWages(double amount) {
    if (!amount.isFinite || amount <= 0 || lastCycle.isEmpty) return;
    lastCycle['wagesPaid'] = (lastCycle['wagesPaid'] ?? 0) + amount;
  }

  /// Pays workers only from sales and trade proceeds already held by local
  /// businesses. Returns the gross amount paid (including payroll tax).
  double payWage(ResidentAgent resident, double requestedGross) {
    if (!requestedGross.isFinite || requestedGross <= 0 || businessFunds <= 0) {
      return 0;
    }
    final gross = min(requestedGross, businessFunds);
    final tax = gross * taxRate;
    businessFunds -= gross;
    resident.wallet = (resident.wallet + gross - tax).clamp(0, 99999);
    treasury += tax;
    if (lastCycle.isNotEmpty) {
      lastCycle['wagesPaid'] = (lastCycle['wagesPaid'] ?? 0) + gross;
      lastCycle['taxIncome'] = (lastCycle['taxIncome'] ?? 0) + tax;
    }
    return gross;
  }

  double provideCouncilFood(double requested) {
    if (!requested.isFinite || requested <= 0) return 0;
    final amount = min(requested, availableFood);
    _removeFood(amount);
    if (lastCycle.isNotEmpty) {
      lastCycle['councilFood'] = (lastCycle['councilFood'] ?? 0) + amount;
    }
    return amount;
  }

  /// Transfers existing city stock and money to a group's reserve.
  (double, double, double) sellFactionSupplies(double budget,
      {required double foodWanted,
      required double materialsWanted,
      required double foodReserve}) {
    if (!budget.isFinite || budget <= 0) return (0, 0, 0);
    final foodUnit = max(1.0, foodPrice);
    final materialUnit = max(1.0, materialPrice);
    final soldFood = min(max(0.0, availableFood - max(0, foodReserve)),
        min(max(0.0, foodWanted), budget / foodUnit));
    final remaining = max(0.0, budget - soldFood * foodUnit);
    final soldMaterials = min(max(0.0, materials - 12),
        min(max(0.0, materialsWanted), remaining / materialUnit));
    final cost = soldFood * foodUnit + soldMaterials * materialUnit;
    _removeFood(soldFood);
    materials -= soldMaterials;
    businessFunds += cost;
    factionSales += cost;
    return (soldFood, soldMaterials, cost);
  }

  void _removeFood(double amount) {
    var remaining = amount;
    final fromStaples = min(food, remaining);
    food -= fromStaples;
    remaining -= fromStaples;
    final fromFish = min(fishStock, remaining);
    fishStock -= fromFish;
    remaining -= fromFish;
    meatStock = max(0, meatStock - remaining);
  }

  void _storeProduction({
    required double food,
    required double fish,
    required double meat,
    required double materials,
    required double goods,
  }) {
    this.food = min(foodStorageCapacity, this.food + max(0.0, food));
    fishStock = min(fishStorageCapacity, fishStock + max(0.0, fish));
    meatStock = min(meatStorageCapacity, meatStock + max(0.0, meat));
    this.materials =
        min(materialStorageCapacity, this.materials + max(0.0, materials));
    this.goods = min(goodsStorageCapacity, this.goods + max(0.0, goods));
  }

  void _fitInventoryToCapacity() {
    food = min(food, foodStorageCapacity);
    fishStock = min(fishStock, fishStorageCapacity);
    meatStock = min(meatStock, meatStorageCapacity);
    materials = min(materials, materialStorageCapacity);
    goods = min(goods, goodsStorageCapacity);
  }

  double storageShare(StoredResource resource) => switch (resource) {
        StoredResource.food => foodStorageShare,
        StoredResource.fish => fishStorageShare,
        StoredResource.meat => meatStorageShare,
        StoredResource.materials => materialStorageShare,
        StoredResource.goods => goodsStorageShare,
      };

  void setStorageShare(StoredResource resource, double requestedShare) {
    if (!requestedShare.isFinite) return;
    final next = requestedShare.clamp(.01, .8).toDouble();
    final previousOtherTotal = 1 - storageShare(resource);
    final nextOtherTotal = 1 - next;
    double redistribute(double share) => previousOtherTotal <= 0
        ? nextOtherTotal / 4
        : share * nextOtherTotal / previousOtherTotal;
    switch (resource) {
      case StoredResource.food:
        foodStorageShare = next;
        fishStorageShare = redistribute(fishStorageShare);
        meatStorageShare = redistribute(meatStorageShare);
        materialStorageShare = redistribute(materialStorageShare);
        goodsStorageShare = redistribute(goodsStorageShare);
        break;
      case StoredResource.fish:
        fishStorageShare = next;
        foodStorageShare = redistribute(foodStorageShare);
        meatStorageShare = redistribute(meatStorageShare);
        materialStorageShare = redistribute(materialStorageShare);
        goodsStorageShare = redistribute(goodsStorageShare);
        break;
      case StoredResource.meat:
        meatStorageShare = next;
        foodStorageShare = redistribute(foodStorageShare);
        fishStorageShare = redistribute(fishStorageShare);
        materialStorageShare = redistribute(materialStorageShare);
        goodsStorageShare = redistribute(goodsStorageShare);
        break;
      case StoredResource.materials:
        materialStorageShare = next;
        foodStorageShare = redistribute(foodStorageShare);
        fishStorageShare = redistribute(fishStorageShare);
        meatStorageShare = redistribute(meatStorageShare);
        goodsStorageShare = redistribute(goodsStorageShare);
        break;
      case StoredResource.goods:
        goodsStorageShare = next;
        foodStorageShare = redistribute(foodStorageShare);
        fishStorageShare = redistribute(fishStorageShare);
        meatStorageShare = redistribute(meatStorageShare);
        materialStorageShare = redistribute(materialStorageShare);
        break;
    }
    _recalculateStorageCaps();
    _fitInventoryToCapacity();
  }

  void _normalizeStorageShares() {
    final total = foodStorageShare +
        fishStorageShare +
        meatStorageShare +
        materialStorageShare +
        goodsStorageShare;
    if (!total.isFinite || total <= 0) {
      foodStorageShare = .48;
      fishStorageShare = .1;
      meatStorageShare = .1;
      materialStorageShare = .18;
      goodsStorageShare = .14;
      return;
    }
    foodStorageShare /= total;
    fishStorageShare /= total;
    meatStorageShare /= total;
    materialStorageShare /= total;
    goodsStorageShare /= total;
  }

  void _recalculateStorageCaps() {
    foodStorageCapacity = storageCapacity * foodStorageShare;
    fishStorageCapacity = storageCapacity * fishStorageShare;
    meatStorageCapacity = storageCapacity * meatStorageShare;
    materialStorageCapacity = storageCapacity * materialStorageShare;
    goodsStorageCapacity = storageCapacity * goodsStorageShare;
  }

  static const _workplaceRoles = <String, List<String>>{
    'Фермер': ['ферма'],
    'Строитель': [
      'каменоломня',
      'завод',
      'производство',
      'мастерская',
      'дорога',
      'совет'
    ],
    'Инженер': ['каменоломня', 'завод', 'производство', 'мастерская', 'совет'],
    'Торговец': ['рынок', 'торговля', 'магазин'],
    'Курьер': ['рынок', 'торговля', 'склад'],
    'Ремесленник': ['мастерская', 'рынок', 'совет', 'ферма'],
    'Наставник': ['школа', 'колледж', 'университет', 'совет'],
    'Специалист': ['мастерская', 'совет', 'школа', 'рынок'],
    'Рыбак': ['рыболовство'],
    'Скотник': ['животноводство'],
    'Учитель': ['школа', 'колледж', 'университет'],
    'Врач': ['больница', 'медпункт', 'клиника'],
    'Спасатель': ['пожарная'],
    'Учёный': ['университет', 'лаборатория', 'совет'],
  };

  static int _workplaceCapacity(String role) {
    final value = role.toLowerCase();
    if (['автобусная остановка', 'остановка', 'парк'].any(value.contains)) {
      return 0;
    }
    if (['рыболовство', 'животноводство'].any(value.contains)) {
      return 1;
    }
    if (value.contains('каменоломня')) return 2;
    if (value.contains('завод')) return 3;
    if ([
      'ферма',
      'рынок',
      'совет',
      'школа',
      'колледж',
      'университет',
      'больница',
      'медпункт',
      'клиника',
      'пожарная',
      'завод',
      'производство',
      'мастерская',
      'склад',
      'торговля'
    ].any(value.contains)) {
      return 4;
    }
    return 0;
  }

  static (int, int) _assignJobs(List<ResidentAgent> residents,
      List<ResidentSite> sites, String priority) {
    final previous = {for (final r in residents) r.id: (r.job, r.workplaceId)};
    for (final resident in residents) {
      if (resident.age < ResidentAge.toddler) {
        resident.job = 'Малыш';
      } else if (resident.age < ResidentAge.adult) {
        resident.job = 'Ученик';
      } else if (resident.age >= ResidentAge.senior) {
        resident.job = 'Пенсионер';
      } else if (resident.education >= 82) {
        resident.job = resident.personality == 'builder' ? 'Инженер' : 'Учёный';
      } else if (resident.education >= 58) {
        resident.job = resident.personality == 'normal'
            ? 'Учитель'
            : resident.personality == 'explorer'
                ? 'Врач'
                : 'Специалист';
      } else {
        resident.job = switch (resident.personality) {
          'builder' => 'Строитель',
          'explorer' => 'Торговец',
          'mystic' => 'Ремесленник',
          _ => 'Фермер',
        };
      }
    }
    final available = residents
        .where((r) => r.age >= ResidentAge.adult && r.age < ResidentAge.senior)
        .toList();
    if (priority != 'Авто') {
      final job = switch (priority) {
        'Еда' => 'Фермер',
        'Материалы' => 'Строитель',
        'Торговля' => 'Торговец',
        _ => null,
      };
      if (job != null) {
        for (var i = 0; i < available.length; i++) {
          if (i % 3 != 2 &&
              available[i].education < 58 &&
              available[i].preferredJob == null) {
            available[i].job = job;
          }
        }
      }
    }
    for (final resident in available) {
      if (resident.education < 58 &&
          residentJobChoices.contains(resident.preferredJob)) {
        resident.job = resident.preferredJob;
      }
    }
    final slots = <ResidentSite, int>{
      for (final site in sites.where((site) => !site.disabled))
        site: _workplaceCapacity(site.role),
    };
    available.sort((a, b) {
      final aPreferred = a.preferredJob == null ? 1 : 0;
      final bPreferred = b.preferredJob == null ? 1 : 0;
      if (aPreferred != bPreferred) return aPreferred.compareTo(bPreferred);
      if (a.workplaceId != null && b.workplaceId == null) return -1;
      if (b.workplaceId != null && a.workplaceId == null) return 1;
      return a.id.compareTo(b.id);
    });
    for (final resident in available) {
      final job = resident.job ?? '';
      final roles = _workplaceRoles[job] ?? const <String>[];
      ResidentSite? workplace;
      var distance = double.infinity;
      for (final site in sites) {
        if ((slots[site] ?? 0) <= 0 ||
            !roles.any(site.role.toLowerCase().contains)) {
          continue;
        }
        final home = resident.homePosition ?? resident.position;
        final dx = site.position.x - home.x, dy = site.position.y - home.y;
        final candidateDistance = dx * dx + dy * dy;
        if (candidateDistance < distance) {
          workplace = site;
          distance = candidateDistance;
        }
      }
      if (workplace == null) {
        resident
          ..job = 'Безработный'
          ..workplaceId = null;
      } else {
        slots[workplace] = slots[workplace]! - 1;
        resident
          ..job = job
          ..workplaceId = workplace.mapId;
      }
    }
    for (final resident in residents) {
      if (previous[resident.id] != (resident.job, resident.workplaceId) &&
          (resident.onShift || resident.travelingToWork)) {
        if (resident.workSite != null) {
          resident.workSite!.users = max(0, resident.workSite!.users - 1);
        }
        resident
          ..target = null
          ..workSite = null
          ..onShift = false
          ..travelingToWork = false
          ..returningHome = false
          ..activity = ResidentActivity.wandering;
      }
    }
    return (
      available.where((resident) => resident.job != 'Безработный').length,
      slots.values.fold<int>(0, (sum, remaining) => sum + remaining),
    );
  }
}

double _read(Map<String, dynamic> map, String key, double fallback) {
  final value = map[key];
  return value is num && value.isFinite
      ? value.toDouble().clamp(0, 1e12).toDouble()
      : fallback;
}

class EconomyMetrics {
  const EconomyMetrics({
    required this.food,
    required this.fish,
    required this.meat,
    required this.materials,
    required this.goods,
    required this.treasury,
    required this.taxRate,
    required this.tradeVolume,
  });

  final double food;
  final double fish;
  final double meat;
  final double materials;
  final double goods;
  final double treasury;
  final double taxRate;
  final double tradeVolume;
}
