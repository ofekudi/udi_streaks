// The nightly review popup, against a real database: a swipe or a button
// writes into the review's own day, "not done" writes nothing, Undo takes an
// answer back, the popup closes itself once there is nothing left to ask, and
// nothing else closes it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:udi_streaks/core/dates.dart';
import 'package:udi_streaks/db_helper.dart';
import 'package:udi_streaks/habits/day_review.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    // The widget tester's fake async never delivers another isolate's replies.
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  group('reviewDayFrom', () {
    final now = DateTime(2026, 11, 14, 0, 40);

    test('reads the day the alarm stamped', () {
      expect(reviewDayFrom('/review/2026-11-13', now), DateTime(2026, 11, 13));
    });

    test('falls back to today without one', () {
      expect(reviewDayFrom('/', now), DateTime(2026, 11, 14));
      expect(reviewDayFrom('/review/nonsense', now), DateTime(2026, 11, 14));
    });
  });

  late DBHelper db;
  late int closes;
  // Yesterday, so a write landing on today instead would show.
  final day = todayStart().subtract(const Duration(days: 1));

  setUp(() async {
    db = DBHelper();
    await db.openAt(inMemoryDatabasePath);
    closes = 0;
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: DayReview(day: day, onClose: () => closes++),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> swipe(WidgetTester tester, {required bool right}) async {
    await tester.drag(find.byType(Dismissible), Offset(right ? 500 : -500, 0));
    await tester.pumpAndSettle();
  }

  testWidgets('swiping right completes the habit on the review day',
      (tester) async {
    await db.insertHabit('Read');
    await db.insertHabit('Run');
    await pump(tester);

    final first = await db.getHabits().then((h) => h.first['id']);
    await swipe(tester, right: true);

    expect(await db.habitIdsCompletedOn(day), {first});
    expect(await db.habitIdsCompletedOn(todayStart()), isEmpty);
    expect(closes, 0, reason: 'one card is still open');
  });

  testWidgets('swiping left writes nothing, and the last card closes it',
      (tester) async {
    await db.insertHabit('Read');
    await db.insertHabit('Run');
    await pump(tester);

    await swipe(tester, right: false);
    await swipe(tester, right: false);

    expect(await db.habitIdsCompletedOn(day), isEmpty);
    expect(closes, 1);
  });

  testWidgets('the buttons answer like the swipes', (tester) async {
    await db.insertHabit('Read');
    await db.insertHabit('Run');
    await pump(tester);
    final first = await db.getHabits().then((h) => h.first['id']);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not done'));
    await tester.pumpAndSettle();

    expect(await db.habitIdsCompletedOn(day), {first});
    expect(closes, 1);
  });

  testWidgets('Undo takes a done answer back off the day', (tester) async {
    await db.insertHabit('Read');
    await db.insertHabit('Run');
    await pump(tester);

    await swipe(tester, right: true);
    expect(await db.habitIdsCompletedOn(day), hasLength(1));

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(await db.habitIdsCompletedOn(day), isEmpty);
    expect(find.textContaining('1 of 2'), findsOneWidget);
  });

  testWidgets('a habit already done that day is not asked about',
      (tester) async {
    final done = await db.insertHabit('Read');
    await db.insertHabit('Run');
    await db.addRetroactiveCompletion(done, day);
    await pump(tester);

    expect(find.text('Read'), findsNothing);
    expect(find.text('Run'), findsOneWidget);
    expect(find.textContaining('1 of 1'), findsOneWidget);
  });

  testWidgets('back and a tap outside the card leave it open', (tester) async {
    await db.insertHabit('Read');
    await pump(tester);
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.binding.handlePopRoute();
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(calls, isNot(contains('SystemNavigator.pop')));
    expect(closes, 0);
    expect(find.text('Read'), findsOneWidget);
  });

  testWidgets('closes on load when nothing is open', (tester) async {
    final done = await db.insertHabit('Read');
    await db.addRetroactiveCompletion(done, day);
    await pump(tester);

    expect(closes, 1);
    expect(find.byType(Dismissible), findsNothing);
  });
}
