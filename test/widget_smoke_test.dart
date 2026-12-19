import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/beginner_course.dart';
import 'package:one_yard_flutter/main.dart';

void main() {
  testWidgets('new player completes the guided city lesson on a narrow screen',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const OneYardApp());
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 1));
    });
    await tester.pump(const Duration(milliseconds: 500));
    final game = tester
        .widget<GameWidget>(find.byWidgetPredicate((w) => w is GameWidget))
        .game as SettlementGame;
    expect(game.isLoaded, isTrue);
    expect(find.text('Новая игра'), findsOneWidget);
    expect(find.text('Продолжить'), findsOneWidget);
    await tester.tap(find.text('Новая игра'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Добро пожаловать в «Один двор»'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('Далее'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.tap(find.text('Начать игру'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(game.course.briefingRead, isTrue);
    expect(game.course.step, CourseStep.inspect);
    await tester.tap(find.text('Показать жителя'));
    await tester.pump();
    expect(game.course.step, CourseStep.chooseFarm);
    await tester.tap(find.byTooltip('Закрыть карточку'));
    await tester.pump();
    await tester.tap(find.text('Выбрать ферму'));
    await tester.pump();
    expect(game.course.step, CourseStep.placeFarm);
    await tester.tap(find.text('Показать место').last);
    await tester.pump();
    await tester.tap(find.text('Подтвердить'));
    await tester.pump();
    expect(game.course.step, CourseStep.reviewFood);
    for (var i = 0; i < 110; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(game.course.reviewSeconds, 10);
    await tester.tap(find.text('Открыть экономику'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(game.course.step, CourseStep.placeRoad);
    await tester.tap(find.text('Выбрать дорогу'));
    await tester.pump();
    await tester.tap(find.text('Показать место').last);
    await tester.pump();
    await tester.tap(find.text('Подтвердить'));
    await tester.pump();
    expect(game.course.step, CourseStep.claim);
    await tester.tap(find.text('Получить 5 материалов'));
    await tester.pump();
    expect(game.course.active, isFalse);
    expect(game.course.rewardClaimed, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
