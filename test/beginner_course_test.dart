import 'package:flutter_test/flutter_test.dart';
import 'package:one_yard_flutter/game/beginner_course.dart';

void main() {
  test('course advances only through expected actions and persists', () {
    final course = BeginnerCourse();
    expect(course.canUse(5), isFalse);
    expect(
        course.advance(CourseStep.placeFarm, CourseStep.reviewFood), isFalse);
    expect(course.advance(CourseStep.inspect, CourseStep.chooseFarm), isTrue);
    course.advance(CourseStep.chooseFarm, CourseStep.placeFarm);
    course.advance(CourseStep.placeFarm, CourseStep.reviewFood);
    expect(course.tick(10), isTrue);
    expect(course.reviewSeconds, 10);
    course.rewardClaimed = true;
    final restored = BeginnerCourse.fromJson(course.toJson());
    expect(restored.step, CourseStep.reviewFood);
    expect(restored.rewardClaimed, isTrue);
    restored.restart(CourseStep.placeRoad);
    expect(restored.canUse(7), isTrue);
    restored.skipped = true;
    expect(restored.canUse(5), isFalse);
    restored.restart();
    expect(restored.rewardClaimed, isTrue);
  });
  test('legacy saves with completed tutorial remain unlocked', () {
    final course = BeginnerCourse.fromJson(null, legacyCompleted: true);
    expect(course.active, isFalse);
    expect(course.canUse(12), isTrue);
    expect(course.briefingRead, isTrue);
  });

  test('briefing and unfinished mandatory lessons survive reload', () {
    final course = BeginnerCourse()..briefingRead = true;
    final data = course.toJson()..['skipped'] = true;
    final restored = BeginnerCourse.fromJson(data);
    expect(restored.briefingRead, isTrue);
    expect(restored.active, isTrue);
    expect(restored.canUse(5), isFalse);
    final legacy = BeginnerCourse.fromJson(data, legacyCompleted: true);
    expect(legacy.active, isFalse);
  });
}
