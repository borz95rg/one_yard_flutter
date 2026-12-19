import 'dart:math' as math;

class DistrictResidentSample {
  const DistrictResidentSample(this.column, this.row, this.morale,
      {this.hungry = false, this.unemployed = false, this.sick = false});
  final int column, row;
  final double morale;
  final bool hungry, unemployed, sick;
}

class DistrictFactionSample {
  const DistrictFactionSample(
      this.id, this.column, this.row, this.level, this.members);
  final int id, column, row, level, members;
}

class DistrictRecord {
  DistrictRecord(this.id);
  final int id;
  int? owner;
  bool contested = false;
  int population = 0;
  double mood = .7, trust = .75, fear = .1;
  final List<String> history = [];
  final Map<String, int> causes = {};

  Map<String, dynamic> toJson() => {
        'owner': owner,
        'contested': contested,
        'population': population,
        'mood': mood,
        'trust': trust,
        'fear': fear,
        'history': history,
        'causes': causes,
      };
}

/// District boundaries follow the permanent streets on the city map.
class DistrictLife {
  DistrictLife();
  static const columnEdges = [0, 7, 13, 19, 28];
  static const rowEdges = [0, 8, 13, 18, 24];
  static const names = [
    'Северо-западный',
    'Северный',
    'Северо-восточный',
    'Восточный',
    'Западный',
    'Центральный',
    'Торговый',
    'Восточный берег',
    'Юго-западный',
    'Средний',
    'Речной',
    'Промежуточный',
    'Южный',
    'Южный центр',
    'Южный берег',
    'Юго-восточный',
  ];

  final List<DistrictRecord> districts = [
    for (var i = 0; i < 16; i++) DistrictRecord(i)
  ];
  final List<String> news = [];
  double timer = 0;
  bool initialized = false;

  static int districtAt(int column, int row) {
    var x = 0, y = 0;
    while (x < 3 && column >= columnEdges[x + 1]) {
      x++;
    }
    while (y < 3 && row >= rowEdges[y + 1]) {
      y++;
    }
    return y * 4 + x;
  }

  void addNews(String text) {
    news.insert(0, text);
    if (news.length > 60) news.removeLast();
  }

  void update(
    double dt, {
    required List<DistrictResidentSample> residents,
    required List<DistrictFactionSample> factions,
    required bool civicServices,
    required String Function(int) factionName,
    Set<int> serviceDistricts = const {},
  }) {
    if (!dt.isFinite || dt < 0) return;
    timer += dt;
    if (initialized && timer < 20) return;
    final first = !initialized;
    initialized = true;
    timer = 0;
    for (final district in districts) {
      final x = district.id % 4, y = district.id ~/ 4;
      final left = columnEdges[x], right = columnEdges[x + 1] - 1;
      final top = rowEdges[y], bottom = rowEdges[y + 1] - 1;
      var best = 0.0, second = 0.0;
      int? owner;
      for (final f in factions) {
        final dx = math.max(0, math.max(left - f.column, f.column - right));
        final dy = math.max(0, math.max(top - f.row, f.row - bottom));
        final distance = (dx + dy).toDouble();
        final reach = 2.0 + f.level.clamp(1, 6);
        final score = (reach - distance) * (1 + f.members.clamp(0, 30) / 20);
        if (score <= 0) continue;
        if (score > best) {
          second = best;
          best = score;
          owner = f.id;
        } else if (score > second) {
          second = score;
        }
      }
      final contested = second > 0 && second >= best * .75;
      if (!first && owner != district.owner) {
        final text = owner == null
            ? 'Район «${names[district.id]}» вышел из зоны влияния.'
            : 'В районе «${names[district.id]}» изменилось влияние. Теперь лидирует «${factionName(owner)}».';
        district.history.insert(0, text);
        if (district.history.length > 12) district.history.removeLast();
        addNews(text);
      }
      district.owner = owner;
      district.contested = contested;
      final local = residents
          .where((r) => districtAt(r.column, r.row) == district.id)
          .toList();
      district.population = local.length;
      district.causes.clear();
      for (final resident in local) {
        if (resident.hungry) {
          district.causes.update('hungry', (n) => n + 1, ifAbsent: () => 1);
        }
        if (resident.unemployed) {
          district.causes.update('unemployed', (n) => n + 1, ifAbsent: () => 1);
        }
        if (resident.sick) {
          district.causes.update('sick', (n) => n + 1, ifAbsent: () => 1);
        }
      }
      if (local.isNotEmpty) {
        final target =
            local.fold<double>(0, (sum, r) => sum + r.morale) / local.length;
        district.mood = (district.mood * .7 + target * .3).clamp(0, 1);
      }
      final localServices = serviceDistricts.contains(district.id);
      final count = math.max(1, local.length);
      final hunger = (district.causes['hungry'] ?? 0) / count;
      final jobless = (district.causes['unemployed'] ?? 0) / count;
      final illness = (district.causes['sick'] ?? 0) / count;
      final fearTarget = (.08 +
              (contested ? .5 : 0) +
              hunger * .2 +
              illness * .1 -
              (localServices
                  ? .12
                  : civicServices
                      ? .04
                      : 0))
          .clamp(0, 1);
      final trustTarget = (.82 -
              hunger * .35 -
              jobless * .25 -
              illness * .2 -
              (contested ? .18 : 0) +
              (localServices ? .08 : 0))
          .clamp(0, 1);
      district.fear = (district.fear * .75 + fearTarget * .25).clamp(0, 1);
      district.trust = (district.trust * .75 + trustTarget * .25).clamp(0, 1);
    }
  }

  Map<String, dynamic> toJson() => {
        'districts': [for (final d in districts) d.toJson()],
        'news': news,
        'timer': timer,
        'initialized': initialized,
      };

  factory DistrictLife.fromJson(Object? data) {
    final result = DistrictLife();
    if (data is! Map) return result;
    double fraction(Object? value, double fallback) =>
        value is num && value.isFinite
            ? value.toDouble().clamp(0, 1)
            : fallback;
    final raw = data['districts'];
    if (raw is List && raw.length == 16) {
      for (var i = 0; i < 16; i++) {
        final item = raw[i];
        if (item is! Map) continue;
        final d = result.districts[i];
        d.owner = item['owner'] is int ? item['owner'] as int : null;
        d.contested = item['contested'] == true;
        d.population = item['population'] is int
            ? (item['population'] as int).clamp(0, 100000)
            : 0;
        d.mood = fraction(item['mood'], .7);
        d.trust = fraction(item['trust'], .75);
        d.fear = fraction(item['fear'], .1);
        if (item['history'] is List) {
          d.history
              .addAll((item['history'] as List).whereType<String>().take(12));
        }
        if (item['causes'] is Map) {
          for (final entry in (item['causes'] as Map).entries) {
            if (entry.key is String &&
                entry.value is int &&
                (entry.value as int) > 0) {
              d.causes[entry.key as String] = entry.value as int;
            }
          }
        }
      }
      result.initialized = data['initialized'] == true;
    }
    if (data['news'] is List) {
      result.news.addAll((data['news'] as List).whereType<String>().take(60));
    }
    final timer = data['timer'];
    if (timer is num && timer.isFinite) {
      result.timer = timer.toDouble().clamp(0, 20);
    }
    return result;
  }
}
