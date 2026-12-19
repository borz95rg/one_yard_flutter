enum CourseStep {
  inspect,
  chooseFarm,
  placeFarm,
  reviewFood,
  placeRoad,
  claim,
  complete
}

/// Progress follows actions in the city and is saved with it.
class BeginnerCourse {
  BeginnerCourse({this.step = CourseStep.inspect});

  CourseStep step;
  double reviewSeconds = 0;
  bool skipped = false, rewardClaimed = false, briefingRead = false;

  bool get active => step != CourseStep.complete;

  bool canUse(int tool) {
    if (!active) return true;
    if (tool == 0 || tool == 1 || (tool >= 21 && tool <= 24)) return true;
    return tool == 7 && step.index >= CourseStep.placeRoad.index;
  }

  void restart([CourseStep from = CourseStep.inspect]) {
    step = from;
    skipped = false;
    reviewSeconds = 0;
  }

  bool advance(CourseStep expected, CourseStep next) {
    if (!active || step != expected) return false;
    step = next;
    return true;
  }

  bool tick(double dt) {
    if (!active || step != CourseStep.reviewFood || !dt.isFinite || dt <= 0) {
      return false;
    }
    final previous = reviewSeconds.floor();
    reviewSeconds = (reviewSeconds + dt).clamp(0, 10).toDouble();
    return reviewSeconds.floor() != previous;
  }

  String get title => switch (step) {
        CourseStep.inspect => 'Узнайте, чем занят житель',
        CourseStep.chooseFarm => 'Выберите ферму',
        CourseStep.placeFarm => 'Постройте ферму',
        CourseStep.reviewFood => 'Проверьте запасы еды',
        CourseStep.placeRoad => 'Проложите дорогу',
        CourseStep.claim => 'Получите награду',
        CourseStep.complete => 'Обучение завершено',
      };

  String get description => switch (step) {
        CourseStep.inspect =>
          'Жители сами ходят на работу и домой. Коснитесь жителя, чтобы узнать его занятие.',
        CourseStep.chooseFarm =>
          'Ферма даёт еду. Выберите её в меню строительства. Стоимость — 12 материалов.',
        CourseStep.placeFarm =>
          'Нажмите «Показать место». Если нужен новый район, сначала подтвердите его разметку, затем постройте ферму.',
        CourseStep.reviewFood =>
          'Экономика обновляется каждые 10 игровых секунд. Проверьте запас еды после следующего цикла.',
        CourseStep.placeRoad =>
          'Дороги соединяют кварталы. Выберите дорогу, отметьте свободную клетку рядом с домом и подтвердите.',
        CourseStep.claim =>
          'Вы построили ферму и дорогу. Получите 5 материалов и продолжайте развивать город.',
        CourseStep.complete =>
          'Все инструменты доступны. Советник поможет выбрать следующий шаг.',
      };

  String get why => switch (step) {
        CourseStep.inspect =>
          'Карточка показывает занятие, цель и потребности. Жители выбирают путь самостоятельно.',
        CourseStep.chooseFarm ||
        CourseStep.placeFarm =>
          'Ферма увеличивает возможный выпуск еды. Фактический урожай зависит от работников и сезона.',
        CourseStep.reviewFood =>
          'Запасы меняются при очередном цикле экономики. Сравните производство и расход во вкладке «Экономика».',
        CourseStep.placeRoad =>
          'Связанные дороги помогают транспорту. Зелёная метка предлагает свободную клетку рядом с жильём.',
        CourseStep.claim =>
          'Награда пополняет запас материалов для следующей постройки.',
        CourseStep.complete =>
          'Советник выбирает действие по текущим запасам и потребностям города.',
      };

  Map<String, dynamic> toJson() => {
        'step': step.name,
        'review': reviewSeconds,
        'skipped': skipped,
        'rewardClaimed': rewardClaimed,
        'briefingRead': briefingRead,
      };

  factory BeginnerCourse.fromJson(Object? source,
      {bool legacyCompleted = false}) {
    if (source is! Map) {
      return BeginnerCourse(
          step: legacyCompleted ? CourseStep.complete : CourseStep.inspect)
        ..briefingRead = legacyCompleted;
    }
    final course = BeginnerCourse(
        step: CourseStep.values
                .where((s) => s.name == source['step'])
                .firstOrNull ??
            CourseStep.inspect);
    final review = source['review'];
    if (review is num && review.isFinite) {
      course.reviewSeconds = review.toDouble().clamp(0, 10);
    }
    // Older versions allowed skipping. Keep completed cities playable.
    if (source['skipped'] == true && legacyCompleted) {
      course.step = CourseStep.complete;
    }
    course.skipped = false;
    course.briefingRead = source['briefingRead'] == true || legacyCompleted;
    course.rewardClaimed = source['rewardClaimed'] == true;
    return course;
  }
}
