import 'city_economy.dart';

enum CouncilProgramType {
  meetings(
      'Встречи жителей', 18, 120, 'Поддерживают настроение жителей района.'),
  foodAid('Продовольственная помощь', 22, 120,
      'Выдаёт еду голодным жителям из городских запасов.'),
  education('Учебные стипендии', 28, 180,
      'Постепенно повышают образование взрослых жителей.');

  const CouncilProgramType(
      this.label, this.cost, this.seconds, this.description);
  final String label;
  final double cost;
  final double seconds;
  final String description;
}

class CouncilProgram {
  CouncilProgram(this.type, this.district, this.remaining,
      {this.pulse = 0, this.helped = 0});
  final CouncilProgramType type;
  final int district;
  double remaining, pulse;
  int helped;

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'district': district,
        'remaining': remaining,
        'pulse': pulse,
        'helped': helped,
      };
}

/// Budgeted, time-limited programs administered by the player.
class CityCouncil {
  CityCouncil();
  final List<CouncilProgram> programs = [];
  double spent = 0;

  String? start(CouncilProgramType type, int district, MarketState market) {
    if (district < 0 || district >= 16) return 'Выберите район.';
    if (programs.any((p) => p.type == type && p.district == district)) {
      return 'Такая программа в районе уже действует.';
    }
    if (programs.length >= 4) return 'Одновременно доступны четыре программы.';
    if (market.treasury < type.cost) return 'В казне недостаточно средств.';
    market.treasury -= type.cost;
    spent += type.cost;
    programs.add(CouncilProgram(type, district, type.seconds));
    return null;
  }

  List<String> update(double dt, int Function(CouncilProgram) apply) {
    if (!dt.isFinite || dt <= 0) return const [];
    final events = <String>[];
    for (final program in programs.toList()) {
      final step = dt < program.remaining ? dt : program.remaining;
      program.remaining -= step;
      program.pulse += step;
      while (program.pulse >= 20) {
        program.pulse -= 20;
        program.helped += apply(program);
      }
      if (program.remaining <= 0) {
        programs.remove(program);
        events.add(
            'Завершена программа «${program.type.label}». Помощь оказана ${program.helped} раз.');
      }
    }
    return events;
  }

  Map<String, dynamic> toJson() => {
        'programs': [for (final p in programs) p.toJson()],
        'spent': spent,
      };

  factory CityCouncil.fromJson(Object? data) {
    final council = CityCouncil();
    if (data is! Map) return council;
    final spent = data['spent'];
    if (spent is num && spent.isFinite && spent >= 0) {
      council.spent = spent.toDouble();
    }
    if (data['programs'] is List) {
      for (final item in (data['programs'] as List).whereType<Map>().take(4)) {
        final type = CouncilProgramType.values
            .where((t) => t.name == item['type'])
            .firstOrNull;
        final district = item['district'], remaining = item['remaining'];
        if (type == null ||
            district is! int ||
            district < 0 ||
            district >= 16 ||
            remaining is! num ||
            !remaining.isFinite ||
            remaining <= 0) {
          continue;
        }
        council.programs.add(CouncilProgram(
            type, district, remaining.toDouble().clamp(0, type.seconds),
            pulse: item['pulse'] is num
                ? (item['pulse'] as num).toDouble().clamp(0, 20)
                : 0,
            helped: item['helped'] is int
                ? (item['helped'] as int).clamp(0, 1000000)
                : 0));
      }
    }
    return council;
  }
}
