import 'dart:math';

import 'isometric_grid.dart';

/// Human ages are stored in years; one displayed game year passes each minute
/// at normal simulation speed.
abstract final class ResidentAge {
  static const toddler = 3.0;
  static const school = 18.0;
  static const adult = 18.0;
  static const senior = 65.0;
  static const fertilityEnd = 45.0;
  static const simulationSecondsPerYear = 60.0;

  /// Converts the accelerated age bands used by saves before ageUnit was added.
  static double fromLegacy(double age, {double elapsedGameYears = 0}) {
    // Before ageUnit was saved, residents gained one "age" unit per real
    // second while a displayed year lasted 60 seconds. Remove those elapsed
    // simulation years before translating the old age bands.
    age = max(0, age - max(0, elapsedGameYears) * simulationSecondsPerYear);
    if (age < 42) return (age / 42 * adult).clamp(0, adult).toDouble();
    if (age < 620) {
      return (adult + (age - 42) / (620 - 42) * (senior - adult))
          .clamp(adult, senior)
          .toDouble();
    }
    return (senior + (age - 620) / 12).clamp(senior, 105).toDouble();
  }
}

const _humanAgeUnit = 'human_years_v1';

enum ResidentActivity {
  wandering,
  walking,
  working,
  atHome,
  waitingAtBusStop,
  ridingBus
}

const residentJobChoices = ['Фермер', 'Строитель', 'Торговец', 'Ремесленник'];

String? _preferredJob(Object? value) =>
    residentJobChoices.contains(value) ? value as String : null;

typedef ResidentWaypoint = IsometricPoint? Function(
    ResidentAgent resident, IsometricPoint target);

class ResidentNeeds {
  ResidentNeeds(this.hunger, this.thirst, this.shelter);
  double hunger;
  double thirst;
  double shelter;

  Map<String, double> toJson() => {
        'hunger': hunger,
        'thirst': thirst,
        'shelter': shelter,
      };

  factory ResidentNeeds.fromJson(Object? source) {
    final data = source is Map ? source : const <String, Object?>{};
    return ResidentNeeds(
      _number(data['hunger'], .2),
      _number(data['thirst'], .2),
      _number(data['shelter'], .1),
    );
  }
}

class ResidentSite {
  ResidentSite(this.position, this.role, {this.mapId});
  final IsometricPoint position;
  final String role;
  final int? mapId;
  bool disabled = false;
  int users = 0;
}

class ResidentAgent {
  ResidentAgent({
    required this.id,
    required this.position,
    required this.gender,
    required this.age,
    required this.personality,
    required this.needs,
    required this.morale,
    required this.wallet,
    this.lifeExpectancy = 100,
    this.name = 'Житель',
    this.generation = 0,
    this.familyId,
    this.settlementIndex = 0,
  });

  final int id;
  final String name;
  IsometricPoint position;
  final String gender;
  double age;
  double lifeExpectancy;
  final String personality;
  final ResidentNeeds needs;
  double morale;
  double wallet;
  final int generation;
  int? familyId;
  int settlementIndex;
  int? factionId;
  int? spouseId;
  double birthTimer = 0;
  double workTimer = 0;
  double thinkTimer = 0;
  double velocityX = 0;
  double velocityY = 0;
  double walkPhase = 0;
  double happiness = 0.6;
  double health = 1;
  double immunity = .15;
  String? illness;
  bool sick = false;
  bool criminal = false;
  double jailed = 0;
  int? homeId;
  IsometricPoint? homePosition;
  double propertyValue = 0;
  bool isChief = false;
  double education = 0;
  double skill = 0;
  String? job;
  String? preferredJob;
  int? workplaceId;
  ResidentActivity activity = ResidentActivity.wandering;
  ResidentSite? target;
  ResidentSite? workSite;
  bool waitingForBus = false;
  bool onBus = false;
  int? busOriginStopId;
  int? busDestinationStopId;
  int? busVehicleId;
  int transitTrips = 0;
  bool onShift = false;
  bool travelingToWork = false;
  bool returningHome = false;
  final friendIds = <int>[];
  final rivalIds = <int>[];
  final parentIds = <int>[];
  final childIds = <int>[];

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'x': position.x,
        'y': position.y,
        'gender': gender,
        'age': age,
        'ageUnit': _humanAgeUnit,
        'lifeExpectancy': lifeExpectancy,
        'personality': personality,
        'needs': needs.toJson(),
        'morale': morale,
        'wallet': wallet,
        'generation': generation,
        'familyId': familyId,
        'settlementIndex': settlementIndex,
        'factionId': factionId,
        'spouseId': spouseId,
        'birthTimer': birthTimer,
        'happiness': happiness,
        'health': health,
        'immunity': immunity,
        'illness': illness,
        'sick': sick,
        'criminal': criminal,
        'jailed': jailed,
        'homeId': homeId,
        'homeX': homePosition?.x,
        'homeY': homePosition?.y,
        'propertyValue': propertyValue,
        'isChief': isChief,
        'education': education,
        'skill': skill,
        'job': job,
        'preferredJob': preferredJob,
        'workplaceId': workplaceId,
        'activity': activity.name,
        'onShift': onShift,
        'travelingToWork': travelingToWork,
        'returningHome': returningHome,
        'waitingForBus': waitingForBus,
        'onBus': onBus,
        'busOriginStopId': busOriginStopId,
        'busDestinationStopId': busDestinationStopId,
        'busVehicleId': busVehicleId,
        'transitTrips': transitTrips,
        'friendIds': friendIds,
        'rivalIds': rivalIds,
        'parentIds': parentIds,
        'childIds': childIds,
      };

  factory ResidentAgent.fromJson(Map<String, dynamic> data,
      {double legacyYearsElapsed = 0}) {
    final personalityData = data['personality'];
    final personality = personalityData is Map
        ? '${personalityData['id'] ?? 'normal'}'
        : '${personalityData ?? 'normal'}';
    final agent = ResidentAgent(
      id: _integer(data['id'], 0),
      name: data['name'] is String ? data['name'] as String : 'Житель',
      position: IsometricPoint(_number(data['x'], 0), _number(data['y'], 0)),
      gender: data['gender'] == 'Ж' ? 'Ж' : 'М',
      age: data['ageUnit'] == _humanAgeUnit
          ? _number(data['age'], 30)
          : ResidentAge.fromLegacy(_number(data['age'], 90),
              elapsedGameYears: legacyYearsElapsed),
      personality: personality,
      needs: ResidentNeeds.fromJson(data['needs']),
      morale: _number(data['morale'], .65),
      wallet: _number(data['wallet'], 12),
      generation: _integer(data['generation'], 0),
      familyId: _optionalInteger(data['familyId']),
      settlementIndex: _integer(data['settlementIndex'], 0).clamp(0, 5),
    )
      ..spouseId = _optionalInteger(data['spouseId'])
      ..factionId = _optionalInteger(data['factionId'])
      ..birthTimer = _number(data['birthTimer'], 0)
      ..lifeExpectancy =
          _number(data['lifeExpectancy'], 100).clamp(70, 125).toDouble()
      ..happiness = _number(data['happiness'], .6)
      ..health = _number(data['health'], 1)
      ..immunity = _number(data['immunity'], .15).clamp(0, .95).toDouble()
      ..illness = data['illness'] is String ? data['illness'] as String : null
      ..sick = data['sick'] == true
      ..criminal = data['criminal'] == true
      ..jailed = _number(data['jailed'], 0)
      ..homeId = _optionalInteger(data['homeId'])
      ..homePosition = data['homeX'] is num && data['homeY'] is num
          ? IsometricPoint(
              (data['homeX'] as num).toDouble(),
              (data['homeY'] as num).toDouble(),
            )
          : null
      ..propertyValue = _number(data['propertyValue'], 0)
      ..isChief = data['isChief'] == true
      ..education = _number(data['education'], 0)
      ..skill = _number(data['skill'], 0)
      ..job = data['job'] is String ? data['job'] as String : null
      ..preferredJob = _preferredJob(data['preferredJob'])
      ..workplaceId = _optionalInteger(data['workplaceId'])
      ..activity = ResidentActivity.values.firstWhere(
        (value) => value.name == data['activity'],
        orElse: () => ResidentActivity.wandering,
      )
      ..onShift = data['onShift'] == true
      ..travelingToWork = data['travelingToWork'] == true
      ..returningHome = data['returningHome'] == true
      ..waitingForBus = data['waitingForBus'] == true
      ..onBus = data['onBus'] == true
      ..busOriginStopId = _optionalInteger(data['busOriginStopId'])
      ..busDestinationStopId = _optionalInteger(data['busDestinationStopId'])
      ..busVehicleId = _optionalInteger(data['busVehicleId'])
      ..transitTrips = _integer(data['transitTrips'], 0).clamp(0, 1 << 31);
    agent.friendIds.addAll(_integerList(data['friendIds']));
    agent.rivalIds.addAll(_integerList(data['rivalIds']));
    agent.parentIds.addAll(_integerList(data['parentIds']));
    agent.childIds.addAll(_integerList(data['childIds']));
    return agent;
  }
}

class ResidentMetrics {
  const ResidentMetrics(
      {required this.population,
      required this.children,
      required this.adults,
      required this.elders,
      required this.couples,
      required this.familyLines,
      required this.generations});
  final int population,
      children,
      adults,
      elders,
      couples,
      familyLines,
      generations;
}

/// Initial port of updateResident(), updateSocialLife() and updateFamilies()
/// from the supplied HTML source. Higher-level faction and health rules remain
/// separate systems.
class ResidentSimulation {
  ResidentSimulation._(
      this.residents, this.sites, this.width, this.height, this._rng);

  factory ResidentSimulation.initial({
    required List<ResidentSite> sites,
    required double width,
    required double height,
    Random? random,
    int count = 8,
  }) {
    final rng = random ?? Random();
    const personalities = ['builder', 'explorer', 'mystic', 'normal'];
    const names = [
      'Алан',
      'Айша',
      'Бек',
      'Дана',
      'Ерлан',
      'Жания',
      'Илья',
      'Мира',
      'Нур',
      'Олег',
      'Рая',
      'Саян'
    ];
    final people = List.generate(
        count,
        (i) => ResidentAgent(
              id: i + 1,
              name: names[i % names.length],
              position: IsometricPoint((rng.nextDouble() - .5) * width * .7,
                  (rng.nextDouble() - .5) * height * .7),
              gender: rng.nextBool() ? 'М' : 'Ж',
              age: switch (i % 8) {
                0 => 7 + rng.nextDouble() * 10,
                1 => 68 + rng.nextDouble() * 14,
                _ => 21 + rng.nextDouble() * 41,
              },
              lifeExpectancy: 84 + rng.nextDouble() * 20,
              personality: personalities[rng.nextInt(personalities.length)],
              needs: ResidentNeeds(.2 + rng.nextDouble() * .25,
                  .2 + rng.nextDouble() * .3, .1 + rng.nextDouble() * .2),
              morale: .55 + rng.nextDouble() * .25,
              wallet: (12 + rng.nextInt(18)).toDouble(),
            ));
    return ResidentSimulation._(people, sites, width, height, rng);
  }

  factory ResidentSimulation.restore({
    required Object? source,
    required List<ResidentSite> sites,
    required double width,
    required double height,
    double legacyYearsElapsed = 0,
  }) {
    final data = source is List ? source : const [];
    final legacyAges = data
        .whereType<Map>()
        .where((entry) => entry['ageUnit'] != _humanAgeUnit)
        .map((entry) => entry['age'])
        .whereType<num>()
        .where((age) => age.isFinite)
        .map((age) => age.toDouble())
        .toList();
    // Legacy ages accumulated once per real second, while the old year
    // counter drifted in some saves. Infer their shared elapsed time from the
    // cohort's oldest resident; initial residents were at most 350 units old.
    final cohortElapsedYears = legacyAges.isEmpty
        ? 0.0
        : max(
                0.0,
                (legacyAges.reduce(max) - 350) /
                    ResidentAge.simulationSecondsPerYear)
            .toDouble();
    final effectiveLegacyYears =
        max(legacyYearsElapsed, cohortElapsedYears).toDouble();
    final people = data
        .whereType<Map>()
        .map((entry) => ResidentAgent.fromJson(Map<String, dynamic>.from(entry),
            legacyYearsElapsed: effectiveLegacyYears))
        .where((resident) => resident.id > 0)
        .toList();
    final simulation =
        ResidentSimulation._(people, sites, width, height, Random());
    if (people.isNotEmpty) {
      simulation._nextId = people.map((r) => r.id).reduce(max) + 1;
    }
    for (final resident in people) {
      if (resident.age >= ResidentAge.adult &&
          resident.age < ResidentAge.senior &&
          resident.job != null) {
        resident.workSite = simulation._findWorkplace(resident);
      }
      if (resident.onBus) {
        resident.activity = ResidentActivity.ridingBus;
      } else if (resident.waitingForBus) {
        resident.target = sites
            .where((site) => site.mapId == resident.busOriginStopId)
            .firstOrNull;
        if (resident.target == null) {
          resident.waitingForBus = false;
          resident.busOriginStopId = null;
          resident.busDestinationStopId = null;
          resident.activity = ResidentActivity.wandering;
        } else if (resident.activity != ResidentActivity.waitingAtBusStop) {
          resident.activity = ResidentActivity.walking;
        }
      }
    }
    return simulation;
  }

  factory ResidentSimulation.fromLegacySave({
    required Object? source,
    required List<ResidentSite> sites,
    required double width,
    required double height,
  }) {
    final saved = source is List ? source.whereType<Map>().toList() : <Map>[];
    final rng = Random();
    final traits = ['builder', 'explorer', 'mystic', 'normal'];
    final people = <ResidentAgent>[];
    for (var index = 0; index < saved.length; index++) {
      final data = Map<String, dynamic>.from(saved[index]);
      final personality = '${data['personalityId'] ?? 'normal'}';
      people.add(ResidentAgent(
        id: _integer(data['id'], index + 1),
        name: data['name'] is String
            ? data['name'] as String
            : 'Житель ${index + 1}',
        position: IsometricPoint((rng.nextDouble() - .5) * width * .6,
            (rng.nextDouble() - .5) * height * .6),
        gender: data['gender'] == 'Ж' ? 'Ж' : 'М',
        age: ResidentAge.fromLegacy(
            _number(data['age'], 30 + rng.nextDouble() * 30)),
        lifeExpectancy: 90,
        personality: traits.contains(personality) ? personality : 'normal',
        needs: ResidentNeeds(.2 + rng.nextDouble() * .25,
            .2 + rng.nextDouble() * .3, .1 + rng.nextDouble() * .2),
        morale: _number(data['morale'], .65),
        wallet: _number(data['wallet'], 12),
        generation: _integer(data['generation'], 0),
        familyId: _optionalInteger(data['familyId']),
      )
        ..spouseId = _optionalInteger(data['spouseId'])
        ..factionId = _optionalInteger(data['factionId'])
        ..birthTimer = _number(data['birthTimer'], 0)
        ..happiness = _number(data['happiness'], .6)
        ..health = _number(data['health'], 1)
        ..immunity = _number(data['immunity'], .15).clamp(0, .95).toDouble()
        ..illness = data['illness'] is String ? data['illness'] as String : null
        ..sick = data['sick'] == true
        ..criminal = data['criminal'] == true
        ..jailed = _number(data['jailed'], 0)
        ..homeId = _optionalInteger(data['homeId'])
        ..propertyValue = _number(data['propertyValue'], 0)
        ..isChief = data['isChief'] == true
        ..education = _number(data['education'], 0)
        ..skill = _number(data['skill'], 0)
        ..job = data['job'] is String ? data['job'] as String : null
        ..preferredJob = _preferredJob(data['preferredJob'])
        ..workplaceId = _optionalInteger(data['workplaceId'])
        ..friendIds.addAll(_integerList(data['friendIds']))
        ..rivalIds.addAll(_integerList(data['rivalIds']))
        ..parentIds.addAll(_integerList(data['parentIds']))
        ..childIds.addAll(_integerList(data['childIds'])));
    }
    final simulation = ResidentSimulation._(people, sites, width, height, rng);
    if (people.isNotEmpty) {
      simulation._nextId = people.map((r) => r.id).reduce(max) + 1;
    }
    return simulation;
  }

  final List<ResidentAgent> residents;
  final List<ResidentSite> sites;
  final double width, height;
  final Random _rng;
  double _socialTimer = 0, _familyTimer = 0;
  final Map<int, double> _lastBusProgresses = {};
  bool _navigating = false;
  int _nextId = 9;

  List<ResidentAgent> get localResidents =>
      residents.where((resident) => resident.settlementIndex == 0).toList();

  ResidentMetrics get metrics {
    final local = localResidents;
    final familyIds = local.map((r) => r.familyId ?? r.id).toSet();
    final highestGeneration =
        local.fold<int>(0, (v, r) => max(v, r.generation));
    return ResidentMetrics(
      population: local.length,
      children: local.where((r) => r.age < ResidentAge.adult).length,
      adults: local
          .where(
              (r) => r.age >= ResidentAge.adult && r.age < ResidentAge.senior)
          .length,
      elders: local.where((r) => r.age >= ResidentAge.senior).length,
      couples: local.where((r) => r.spouseId != null && r.gender == 'М').length,
      familyLines: familyIds.length,
      generations: highestGeneration + 1,
    );
  }

  List<Map<String, dynamic>> toJson() =>
      residents.map((resident) => resident.toJson()).toList(growable: false);

  void update(
    double dt, {
    bool isNight = false,
    int hour = 12,
    double busProgress = 0,
    Map<int, double> busStopProgress = const {},
    List<IsometricPoint> busRoutePoints = const [],
    int busCapacity = 4,
    bool Function(ResidentAgent)? onBusBoard,
    List<double>? busFleetProgresses,
    ResidentWaypoint? waypoint,
    void Function(int id)? endJourney,
    void Function(ResidentAgent parent, ResidentAgent child)? onBirth,
    void Function(ResidentAgent deceased)? onDeath,
  }) {
    if (!dt.isFinite || dt < 0) throw ArgumentError.value(dt, 'dt');
    _navigating = waypoint != null;
    final shiftHours = hour >= 8 && hour < 18;
    for (final r in localResidents) {
      r.needs.hunger = _clamp(r.needs.hunger + .012 * dt);
      r.needs.thirst = _clamp(r.needs.thirst + .018 * dt);
      r.needs.shelter =
          _clamp(r.needs.shelter + .008 * (isNight ? 1.7 : 1) * dt);
      final workingAge =
          r.age >= ResidentAge.adult && r.age < ResidentAge.senior;
      final hasJob = workingAge &&
          r.job != null &&
          !const ['Ученик', 'Малыш', 'Пенсионер'].contains(r.job);
      if (hasJob && shiftHours && !r.onShift && !r.travelingToWork) {
        if (r.activity == ResidentActivity.atHome ||
            (r.activity == ResidentActivity.wandering && r.target == null)) {
          final workplace = _findWorkplace(r);
          if (workplace != null) {
            r
              ..workSite = workplace
              ..travelingToWork = true
              ..returningHome = false;
            final home = r.homePosition ?? r.position;
            if (!_startBusJourney(
                r, home, workplace.position, busStopProgress)) {
              r
                ..target = workplace
                ..activity = ResidentActivity.walking;
            }
          }
        }
      } else if ((!shiftHours || !hasJob) && (r.onShift || r.travelingToWork)) {
        _startJourneyHome(r, busStopProgress);
      }
      if (isNight &&
          r.homePosition != null &&
          !r.returningHome &&
          !r.onBus &&
          !r.waitingForBus &&
          r.activity != ResidentActivity.atHome &&
          !r.travelingToWork &&
          !r.onShift) {
        _startJourneyHome(r, busStopProgress);
      } else if (!isNight && !hasJob && r.activity == ResidentActivity.atHome) {
        r.activity = ResidentActivity.wandering;
        r.thinkTimer = 0;
      }
      switch (r.activity) {
        case ResidentActivity.wandering:
          r.thinkTimer -= dt;
          if (r.thinkTimer <= 0) {
            r.thinkTimer = .8 + _rng.nextDouble();
            r.target = _findTarget(r);
            if (r.target != null) r.activity = ResidentActivity.walking;
          }
          if (waypoint == null && _rng.nextDouble() < .03) {
            r.velocityX = (_rng.nextDouble() - .5) * 22;
            r.velocityY = (_rng.nextDouble() - .5) * 22;
          }
          r.velocityX *= .96;
          r.velocityY *= .96;
          if (waypoint == null) _move(r, r.velocityX * dt, r.velocityY * dt);
        case ResidentActivity.walking:
          final site = r.target;
          if (site == null || site.disabled) {
            r.target = null;
            r.activity = ResidentActivity.wandering;
            break;
          }
          final next =
              waypoint == null ? site.position : waypoint(r, site.position);
          if (next == null) {
            r.velocityX = r.velocityY = 0;
            break;
          }
          final dx = next.x - r.position.x;
          final dy = next.y - r.position.y;
          final distance = sqrt(dx * dx + dy * dy);
          if (distance < 18 &&
              (waypoint == null || identical(next, site.position))) {
            endJourney?.call(r.id);
            r.velocityX *= .55;
            r.velocityY *= .55;
            if (r.waitingForBus && site.mapId == r.busOriginStopId) {
              r.activity = ResidentActivity.waitingAtBusStop;
            } else if (r.returningHome) {
              _satisfy(r.needs, 'дом');
              r
                ..activity = ResidentActivity.atHome
                ..target = null
                ..returningHome = false;
            } else if (r.travelingToWork) {
              r
                ..activity = ResidentActivity.working
                ..travelingToWork = false
                ..onShift = true;
              site.users++;
            } else {
              r.activity = ResidentActivity.working;
              r.workTimer = 2 + _rng.nextDouble() * 3;
              site.users++;
            }
          } else {
            // Accelerate and turn smoothly instead of teleporting directly
            // along the target vector. The velocity also drives sprite facing.
            const maxSpeed = 55.0;
            if (distance < .001) break;
            final desiredX = dx / distance * maxSpeed;
            final desiredY = dy / distance * maxSpeed;
            final steering = (dt * 5.5).clamp(0.0, 1.0);
            r.velocityX += (desiredX - r.velocityX) * steering;
            r.velocityY += (desiredY - r.velocityY) * steering;
            final stepX = r.velocityX * dt;
            final stepY = r.velocityY * dt;
            // Do not overshoot a destination on a long frame.
            final stepLength = sqrt(stepX * stepX + stepY * stepY);
            if (stepLength >= distance) {
              _move(r, dx, dy);
            } else {
              _move(r, stepX, stepY);
            }
          }
        case ResidentActivity.working:
          if (r.onShift) break;
          r.workTimer -= dt;
          final site = r.target;
          if (r.workTimer <= 0 || site == null || site.disabled) {
            if (site != null) {
              _satisfy(r.needs, site.role);
              site.users = max(0, site.users - 1);
            }
            r.target = null;
            r.activity = ResidentActivity.wandering;
            r.thinkTimer = .4 + _rng.nextDouble() * .6;
          }
        case ResidentActivity.atHome:
          break;
        case ResidentActivity.waitingAtBusStop:
        case ResidentActivity.ridingBus:
          break;
      }
      r.walkPhase = r.activity == ResidentActivity.walking
          ? r.walkPhase + dt * 16
          : r.walkPhase * .9;
    }
    // Keep pedestrians from occupying the same point. This runs after their
    // individual steering so the final positions remain separated.
    resolvePedestrianSpacing(dt: dt);
    _updateSocial(dt);
    _updateFamilies(dt, onBirth: onBirth, onDeath: onDeath);
    _updateBusPassengers(
      busFleetProgresses ?? [busProgress],
      busStopProgress,
      busRoutePoints,
      busCapacity,
      onBusBoard,
    );
  }

  ResidentSite? _findTarget(ResidentAgent r) {
    ResidentSite? best;
    var bestScore = -double.infinity;
    for (final site in sites) {
      if (site.disabled) continue;
      final role = site.role.toLowerCase();
      final dx = r.position.x - site.position.x,
          dy = r.position.y - site.position.y;
      final distance = sqrt(dx * dx + dy * dy);
      var need = 0.0, bonus = 0.0;
      if (_has(role, [
        'ферма',
        'склад',
        'рынок',
        'дерево',
        'рыболовство',
        'животноводство'
      ])) {
        need += r.needs.hunger * 1.4;
      }
      if (_has(role, ['вода', 'источник', 'колодец'])) {
        need += r.needs.thirst * 1.8;
      }
      if (_has(role, ['дом', 'пещера', 'крыша'])) {
        need += r.needs.shelter * 1.6;
      }
      if (_has(role, ['дом', 'пещера'])) {
        bonus = 3.2;
      }
      if (_has(role, ['вода', 'источник'])) {
        bonus = 2.8;
      }
      final pref = _preference(r.personality, role);
      final score =
          (20 - distance * .08 - site.users * 1.4 + bonus + need * 11) * pref +
              _rng.nextDouble() * 2.2;
      if (score > bestScore) {
        bestScore = score;
        best = site;
      }
    }
    return best;
  }

  ResidentSite? _findWorkplace(ResidentAgent resident) {
    final job = resident.job?.toLowerCase() ?? '';
    final preferred = switch (job) {
      'фермер' => const ['ферма', 'склад'],
      'рыбак' => const ['рыболовство'],
      'скотник' => const ['животноводство'],
      'строитель' || 'инженер' => const [
          'производство',
          'мастерская',
          'дорога',
          'совет'
        ],
      'торговец' || 'курьер' => const ['рынок', 'торговля'],
      'врач' || 'спасатель' => const ['больница', 'медпункт', 'клиника'],
      'учитель' || 'учёный' || 'ученый' => const [
          'школа',
          'университет',
          'колледж',
          'совет'
        ],
      'ремесленник' || 'специалист' || 'наставник' => const [
          'мастерская',
          'рынок',
          'совет',
          'ферма'
        ],
      _ => const <String>[],
    };
    if (preferred.isEmpty) return null;
    final assigned = resident.workplaceId == null
        ? null
        : sites
            .where((site) =>
                site.mapId == resident.workplaceId &&
                !site.disabled &&
                _has(site.role.toLowerCase(), preferred))
            .firstOrNull;
    if (assigned != null) return assigned;
    ResidentSite? best;
    var bestScore = double.infinity;
    for (final site in sites) {
      if (site.disabled || !_has(site.role.toLowerCase(), preferred)) continue;
      final dx = resident.position.x - site.position.x;
      final dy = resident.position.y - site.position.y;
      final score = sqrt(dx * dx + dy * dy) + site.users * 28;
      if (score < bestScore) {
        best = site;
        bestScore = score;
      }
    }
    return best;
  }

  bool _startBusJourney(
    ResidentAgent resident,
    IsometricPoint from,
    IsometricPoint to,
    Map<int, double> busStopProgress,
  ) {
    if (busStopProgress.length < 2) return false;
    ResidentSite? nearest(IsometricPoint point) {
      ResidentSite? best;
      var bestDistance = 180.0;
      for (final site in sites) {
        if (site.mapId == null || !busStopProgress.containsKey(site.mapId)) {
          continue;
        }
        final dx = site.position.x - point.x;
        final dy = site.position.y - point.y;
        final distance = sqrt(dx * dx + dy * dy);
        if (distance < bestDistance) {
          best = site;
          bestDistance = distance;
        }
      }
      return best;
    }

    final origin = nearest(from), destination = nearest(to);
    if (origin == null ||
        destination == null ||
        origin.mapId == destination.mapId) {
      return false;
    }
    resident
      ..busOriginStopId = origin.mapId
      ..busDestinationStopId = destination.mapId
      ..busVehicleId = null
      ..waitingForBus = true
      ..onBus = false
      ..target = origin
      ..activity = ResidentActivity.walking;
    return true;
  }

  void _startJourneyHome(
      ResidentAgent resident, Map<int, double> busStopProgress) {
    if (resident.activity == ResidentActivity.working && resident.onShift) {
      final workplace = resident.target;
      if (workplace != null) workplace.users = max(0, workplace.users - 1);
    }
    resident
      ..onShift = false
      ..travelingToWork = false
      ..workSite = null
      ..waitingForBus = false
      ..onBus = false
      ..busOriginStopId = null
      ..busDestinationStopId = null;
    resident.busVehicleId = null;
    final home = resident.homePosition;
    if (home == null) {
      resident
        ..target = null
        ..activity = ResidentActivity.wandering
        ..returningHome = false;
      return;
    }
    final homeTarget = ResidentSite(home, 'дом');
    resident.returningHome = true;
    if (_startBusJourney(resident, resident.position, home, busStopProgress)) {
      return;
    }
    resident
      ..target = homeTarget
      ..activity = ResidentActivity.walking;
  }

  void _updateBusPassengers(
      List<double> fleetProgresses,
      Map<int, double> stopProgress,
      List<IsometricPoint> routePoints,
      int busCapacity,
      bool Function(ResidentAgent)? onBusBoard) {
    if (stopProgress.isEmpty || routePoints.length < 2) {
      _lastBusProgresses.clear();
      for (final resident in residents
          .where((resident) => resident.onBus || resident.waitingForBus)) {
        resident
          ..onBus = false
          ..waitingForBus = false
          ..busOriginStopId = null
          ..busDestinationStopId = null
          ..busVehicleId = null
          ..activity = ResidentActivity.wandering
          ..target = null;
      }
      return;
    }
    if (fleetProgresses.isEmpty) return; // The fleet is parked overnight.
    final validVehicleIds = <int>{};
    for (var vehicleId = 0; vehicleId < fleetProgresses.length; vehicleId++) {
      validVehicleIds.add(vehicleId);
      final current = fleetProgresses[vehicleId].clamp(0, 1).toDouble();
      final previous = _lastBusProgresses[vehicleId];
      _lastBusProgresses[vehicleId] = current;
      if (previous == null || previous == current) continue;
      bool crosses(double stop) => current > previous
          ? stop > previous && stop <= current
          : stop > previous || stop <= current;
      double distanceFromPrevious(double stop) =>
          stop >= previous ? stop - previous : stop + 1 - previous;
      final arrivals = stopProgress.entries
          .where((entry) => crosses(entry.value))
          .toList()
        ..sort((a, b) => distanceFromPrevious(a.value)
            .compareTo(distanceFromPrevious(b.value)));
      for (final arrival in arrivals) {
        final stop =
            sites.where((site) => site.mapId == arrival.key).firstOrNull;
        if (stop == null) continue;
        for (final resident in localResidents) {
          if (resident.onBus &&
              resident.busVehicleId == vehicleId &&
              resident.busDestinationStopId == arrival.key) {
            resident
              ..onBus = false
              ..waitingForBus = false
              ..position = stop.position
              ..busOriginStopId = null
              ..busDestinationStopId = null
              ..busVehicleId = null;
            if (resident.travelingToWork) {
              resident.target = resident.workSite ?? _findWorkplace(resident);
              resident.activity = resident.target == null
                  ? ResidentActivity.wandering
                  : ResidentActivity.walking;
            } else if (resident.returningHome &&
                resident.homePosition != null) {
              resident
                ..target = ResidentSite(resident.homePosition!, 'дом')
                ..activity = ResidentActivity.walking;
            } else {
              resident
                ..target = null
                ..activity = ResidentActivity.wandering;
            }
          }
        }
        var occupancy = residents
            .where((resident) =>
                resident.onBus && resident.busVehicleId == vehicleId)
            .length;
        for (final resident in localResidents) {
          if (occupancy >= max(0, busCapacity)) break;
          if (!resident.waitingForBus ||
              resident.activity != ResidentActivity.waitingAtBusStop ||
              resident.busOriginStopId != arrival.key) {
            continue;
          }
          if (onBusBoard != null && !onBusBoard(resident)) continue;
          resident.transitTrips++;
          resident
            ..waitingForBus = false
            ..onBus = true
            ..busVehicleId = vehicleId
            ..target = null
            ..activity = ResidentActivity.ridingBus;
          occupancy++;
        }
      }
      final busPosition = _positionOnRoute(routePoints, current);
      for (final resident in residents.where(
          (resident) => resident.onBus && resident.busVehicleId == vehicleId)) {
        resident.position = busPosition;
      }
    }
    _lastBusProgresses.removeWhere((id, _) => !validVehicleIds.contains(id));
  }

  static IsometricPoint _positionOnRoute(
      List<IsometricPoint> points, double progress) {
    var totalLength = 0.0;
    for (var i = 1; i < points.length; i++) {
      final dx = points[i].x - points[i - 1].x;
      final dy = points[i].y - points[i - 1].y;
      totalLength += sqrt(dx * dx + dy * dy);
    }
    var remaining = totalLength * progress;
    for (var i = 1; i < points.length; i++) {
      final from = points[i - 1], to = points[i];
      final dx = to.x - from.x, dy = to.y - from.y;
      final length = sqrt(dx * dx + dy * dy);
      if (remaining <= length || i == points.length - 1) {
        final part = length == 0 ? 0.0 : (remaining / length).clamp(0, 1);
        return IsometricPoint(from.x + dx * part, from.y + dy * part);
      }
      remaining -= length;
    }
    return points.last;
  }

  void _updateSocial(double dt) {
    _socialTimer += dt;
    if (_socialTimer < 3.5) return;
    _socialTimer = 0;
    final locals = localResidents;
    for (var i = 0; i < locals.length; i++) {
      final a = locals[i];
      ResidentAgent? nearest;
      var nearestDistance = 72.0;
      for (var j = 0; j < locals.length; j++) {
        if (i == j) continue;
        final b = locals[j];
        final dx = a.position.x - b.position.x,
            dy = a.position.y - b.position.y;
        final distance = sqrt(dx * dx + dy * dy);
        if (distance < nearestDistance) {
          nearest = b;
          nearestDistance = distance;
        }
      }
      final b = nearest;
      if (b == null ||
          a.friendIds.contains(b.id) ||
          a.rivalIds.contains(b.id) ||
          _rng.nextDouble() >= .24) {
        continue;
      }
      final friends = _rng.nextDouble() < .78;
      final left = friends ? a.friendIds : a.rivalIds;
      final right = friends ? b.friendIds : b.rivalIds;
      left.add(b.id);
      right.add(a.id);
      final maxLinks = friends ? 8 : 5;
      if (left.length > maxLinks) left.removeAt(0);
      if (right.length > maxLinks) right.removeAt(0);
    }
  }

  void _updateFamilies(double dt,
      {void Function(ResidentAgent parent, ResidentAgent child)? onBirth,
      void Function(ResidentAgent deceased)? onDeath}) {
    _familyTimer += dt;
    final locals = localResidents;
    for (final r in locals) {
      r.age += dt / ResidentAge.simulationSecondsPerYear;
    }
    for (final deceased
        in locals.where((r) => r.age >= r.lifeExpectancy).toList()) {
      removeDeceasedResident(residents, deceased);
      onDeath?.call(deceased);
    }
    if (_familyTimer >= 5) {
      _familyTimer -= 5;
      for (final a in List<ResidentAgent>.of(locals)) {
        if (a.spouseId != null || _lifeStage(a.age) != 'взрослый') continue;
        ResidentAgent? partner;
        for (final b in locals) {
          if (a.friendIds.contains(b.id) &&
              b.spouseId == null &&
              b.gender != a.gender &&
              _lifeStage(b.age) == 'взрослый' &&
              (a.familyId == null ||
                  b.familyId == null ||
                  a.familyId == b.familyId)) {
            partner = b;
            break;
          }
        }
        if (partner != null && _rng.nextDouble() < .12) {
          a.spouseId = partner.id;
          partner.spouseId = a.id;
          final family = min(a.id, partner.id);
          a.familyId = family;
          partner.familyId = family;
          a.morale = _clamp(a.morale + .18);
          partner.morale = _clamp(partner.morale + .18);
        }
      }
      for (final mother in List<ResidentAgent>.of(locals)) {
        if (mother.spouseId == null ||
            mother.gender != 'Ж' ||
            locals.length >= 36 ||
            mother.age < ResidentAge.adult ||
            mother.age > ResidentAge.fertilityEnd ||
            mother.health < .55 ||
            mother.happiness < .48 ||
            mother.needs.hunger > .65 ||
            mother.needs.thirst > .7 ||
            mother.needs.shelter > .65 ||
            (mother.homeId != null &&
                locals.where((r) => r.homeId == mother.homeId).length >= 4) ||
            !_hasNearbyHome(mother)) {
          continue;
        }
        final spouseId = mother.spouseId;
        if (spouseId == null) continue;
        final partner = _byId(spouseId);
        if (partner == null) {
          continue;
        }
        if (partner.health < .55 ||
            partner.happiness < .42 ||
            partner.needs.hunger > .7 ||
            partner.needs.thirst > .75 ||
            partner.needs.shelter > .7) {
          continue;
        }
        mother.birthTimer += 5;
        if (mother.birthTimer >= ResidentAge.simulationSecondsPerYear &&
            _rng.nextDouble() < .65) {
          mother.birthTimer = 0;
          final child = _createChild(mother, partner);
          onBirth?.call(mother, child);
        }
      }
    }
    for (final child in locals) {
      if (child.age >= ResidentAge.school ||
          child.parentIds.isEmpty ||
          child.activity == ResidentActivity.working) {
        continue;
      }
      ResidentAgent? parent;
      for (final resident in locals) {
        if (child.parentIds.contains(resident.id)) {
          parent = resident;
          break;
        }
      }
      if (parent == null) continue;
      final dx = parent.position.x - child.position.x,
          dy = parent.position.y - child.position.y;
      if (sqrt(dx * dx + dy * dy) > 75) {
        _move(child, dx * min(.025, dt * .012), dy * min(.025, dt * .012));
      }
    }
  }

  ResidentAgent _createChild(ResidentAgent a, ResidentAgent b) {
    final traits = ['builder', 'explorer', 'mystic', 'normal'];
    final personality = _rng.nextDouble() < .68
        ? a.personality
        : traits[_rng.nextInt(traits.length)];
    final highestId = residents.fold<int>(
        0, (highest, resident) => max(highest, resident.id));
    final id = max(_nextId, highestId + 1);
    _nextId = id + 1;
    const childNames = [
      'Алия',
      'Арман',
      'Баян',
      'Дамир',
      'Ева',
      'Марат',
      'Самира'
    ];
    final child = ResidentAgent(
      id: id,
      name: childNames[_rng.nextInt(childNames.length)],
      position: IsometricPoint(
          (a.position.x + b.position.x) / 2, (a.position.y + b.position.y) / 2),
      gender: _rng.nextBool() ? 'М' : 'Ж',
      age: 0,
      lifeExpectancy: 78 + _rng.nextDouble() * 24,
      personality: personality,
      needs: ResidentNeeds(.15, .15, .1),
      morale: .8,
      wallet: 0,
      generation: max(a.generation, b.generation) + 1,
      familyId: a.familyId ?? b.familyId ?? min(a.id, b.id),
    )..parentIds.addAll([a.id, b.id]);
    child
      ..homeId = a.homeId ?? b.homeId
      ..homePosition = a.homePosition ?? b.homePosition;
    child.skill = (a.skill + b.skill) * .04;
    child.education = (a.education + b.education) * .06;
    residents.add(child);
    a.childIds.add(id);
    b.childIds.add(id);
    return child;
  }

  bool _hasNearbyHome(ResidentAgent r) => sites.any((s) {
        if (s.disabled ||
            !_has(s.role.toLowerCase(), ['дом', 'пещера', 'крыша', 'склад'])) {
          return false;
        }
        final dx = s.position.x - r.position.x,
            dy = s.position.y - r.position.y;
        return sqrt(dx * dx + dy * dy) < 190;
      });

  ResidentAgent? _byId(int id) {
    for (final resident in localResidents) {
      if (resident.id == id) return resident;
    }
    return null;
  }

  /// Soft collision avoidance for pedestrians. Moving residents gently yield
  /// around one another instead of stacking into a single sprite.
  void resolvePedestrianSpacing({double dt = 1}) {
    if (!dt.isFinite || dt < 0) throw ArgumentError.value(dt, 'dt');
    final people = localResidents.where((r) => !r.onBus).toList();
    const bucketSize = 11.0;
    final buckets = <(int, int), List<int>>{};
    for (var i = 0; i < people.length; i++) {
      final p = people[i].position;
      final key = ((p.x / bucketSize).floor(), (p.y / bucketSize).floor());
      buckets.putIfAbsent(key, () => []).add(i);
    }
    for (var i = 0; i < people.length; i++) {
      final p = people[i].position;
      final bx = (p.x / bucketSize).floor(), by = (p.y / bucketSize).floor();
      for (var x = bx - 1; x <= bx + 1; x++) {
        for (var y = by - 1; y <= by + 1; y++) {
          for (final j in buckets[(x, y)] ?? const <int>[]) {
            if (j <= i) continue;
            final a = people[i], b = people[j];
            final dx = b.position.x - a.position.x;
            final dy = b.position.y - a.position.y;
            final distance = sqrt(dx * dx + dy * dy);
            const desiredGap = 11.0;
            if (distance >= desiredGap) continue;
            final nx =
                distance < .001 ? (i.isEven ? 1.0 : -1.0) : dx / distance;
            final ny = distance < .001 ? 0.0 : dy / distance;
            final strength = min((desiredGap - distance) * .5, 2.4 * dt);
            _move(a, -nx * strength, -ny * strength);
            _move(b, nx * strength, ny * strength);
          }
        }
      }
    }
  }

  void _move(ResidentAgent r, double dx, double dy) {
    if (_navigating) {
      r.position = IsometricPoint(r.position.x + dx, r.position.y + dy);
      return;
    }
    r.position = IsometricPoint(
      (r.position.x + dx).clamp(-width / 2, width / 2).toDouble(),
      (r.position.y + dy).clamp(-height / 2, height / 2).toDouble(),
    );
  }

  static void _satisfy(ResidentNeeds n, String role) {
    final value = role.toLowerCase();
    if (_has(value, ['вода', 'источник', 'колодец'])) {
      n.thirst = max(0, n.thirst - .7);
    }
    if (_has(value, ['дом', 'пещера', 'крыша'])) {
      n.shelter = max(0, n.shelter - .6);
    }
  }

  static String _lifeStage(double age) => age < ResidentAge.toddler
      ? 'малыш'
      : age < 13
          ? 'ребёнок'
          : age < ResidentAge.school
              ? 'подросток'
              : age < ResidentAge.senior
                  ? 'взрослый'
                  : 'пенсионер';
  static bool _has(String value, List<String> terms) =>
      terms.any(value.contains);
  static double _clamp(double x) => x.clamp(0, 1).toDouble();
  static double _preference(String personality, String role) {
    final terms = switch (personality) {
      'builder' => ['дом', 'пещера', 'крыша', 'склад', 'ферма'],
      'explorer' => ['мост', 'тропа', 'скала', 'парк'],
      'mystic' => ['алтарь', 'озеро', 'источник', 'площадь'],
      _ => const <String>[],
    };
    return terms.isEmpty
        ? 1
        : terms.any(role.contains)
            ? 2.1
            : .85;
  }
}

void removeDeceasedResident(
    List<ResidentAgent> population, ResidentAgent deceased) {
  final occupiedSite = deceased.onShift
      ? deceased.workSite
      : deceased.activity == ResidentActivity.working
          ? deceased.target
          : null;
  if (occupiedSite != null) {
    occupiedSite.users = max(0, occupiedSite.users - 1);
  }
  for (final resident in population) {
    if (resident.id == deceased.id) continue;
    if (resident.spouseId == deceased.id) resident.spouseId = null;
    resident
      ..friendIds.remove(deceased.id)
      ..rivalIds.remove(deceased.id);
  }
  population.removeWhere((resident) => resident.id == deceased.id);
}

double _number(Object? value, double fallback) => value is num && value.isFinite
    ? value.toDouble().clamp(0, 1e9).toDouble()
    : fallback;

int _integer(Object? value, int fallback) =>
    value is num && value.isFinite ? value.toInt() : fallback;

int? _optionalInteger(Object? value) =>
    value is num && value.isFinite ? value.toInt() : null;

List<int> _integerList(Object? value) => value is List
    ? value.whereType<num>().map((number) => number.toInt()).toList()
    : const [];
