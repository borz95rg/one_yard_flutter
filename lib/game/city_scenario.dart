enum ScenarioKind { free, foodSecurity, growingCity }

enum ScenarioStatus { running, won, lost }

/// Challenge progress uses simulation seconds and survives a save/load.
class CityScenario {
  CityScenario({this.kind = ScenarioKind.free});
  final ScenarioKind kind;
  ScenarioStatus status = ScenarioStatus.running;
  double stableSeconds = 0, shortageSeconds = 0;

  String get title => switch (kind) {
        ScenarioKind.free => 'Свободная игра',
        ScenarioKind.foodSecurity => 'Продовольственная безопасность',
        ScenarioKind.growingCity => 'Растущий город',
      };

  String get objective => switch (kind) {
        ScenarioKind.free => 'Развивайте город в своём темпе.',
        ScenarioKind.foodSecurity =>
          'Две работающие фермы, 8 жителей и 55 еды в течение 30 секунд.',
        ScenarioKind.growingCity =>
          '12 жителей, 4 дома и 25 в казне в течение 20 секунд.',
      };

  bool get isChallenge => kind != ScenarioKind.free;

  bool tick(double dt,
      {required int population,
      required int farms,
      required int homes,
      required double food,
      required double treasury}) {
    if (!isChallenge ||
        status != ScenarioStatus.running ||
        !dt.isFinite ||
        dt <= 0) {
      return false;
    }
    final ready = switch (kind) {
      ScenarioKind.free => false,
      ScenarioKind.foodSecurity => farms >= 2 && population >= 8 && food >= 55,
      ScenarioKind.growingCity =>
        population >= 12 && homes >= 4 && treasury >= 25,
    };
    stableSeconds = ready ? stableSeconds + dt : 0;
    shortageSeconds = food < 3 ? shortageSeconds + dt : 0;
    if (shortageSeconds >= 60) {
      status = ScenarioStatus.lost;
      return true;
    }
    if (stableSeconds >= (kind == ScenarioKind.foodSecurity ? 30 : 20)) {
      status = ScenarioStatus.won;
      return true;
    }
    return false;
  }

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'status': status.name,
        'stable': stableSeconds,
        'shortage': shortageSeconds,
      };

  factory CityScenario.fromJson(Object? source) {
    final data = source is Map ? source : const {};
    final scenario = CityScenario(
        kind: ScenarioKind.values
                .where((k) => k.name == data['kind'])
                .firstOrNull ??
            ScenarioKind.free);
    scenario.status = ScenarioStatus.values
            .where((s) => s.name == data['status'])
            .firstOrNull ??
        ScenarioStatus.running;
    double seconds(Object? value) =>
        value is num && value.isFinite ? value.toDouble().clamp(0, 100000) : 0;
    scenario.stableSeconds = seconds(data['stable']);
    scenario.shortageSeconds = seconds(data['shortage']);
    return scenario;
  }
}
