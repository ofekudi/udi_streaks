// Recording is reached by the OKR tab and nothing else: the tab *is* the
// capture surface, so the Habits tab carries no Record FAB pointing at it.
// Logging happens on the objective's own screen, which states the new number
// without leaving it, so there is no landing to arrange on the way back.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:udi_streaks/db_helper.dart';
import 'package:udi_streaks/main.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    // The DB must run on the test isolate — the widget tester's fake async
    // never delivers another isolate's replies, so loads would hang.
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  Future<String> seedKr(DBHelper db) async {
    final now = DateTime.now();
    final areaId = await db.insertArea('Me');
    final objectiveId = await db.insertObjective(
      areaId: areaId,
      title: 'Mornings',
      start: now.subtract(const Duration(days: 60)),
      end: now.add(const Duration(days: 60)),
    );
    await db.insertKeyResult(
      objectiveId: objectiveId,
      title: 'Morning Routine',
      aggregation: 'COUNT',
      target: 20,
    );
    return objectiveId;
  }

  testWidgets('the OKR tab is the only way in, and pushes nothing',
      (tester) async {
    final db = DBHelper();
    await db.openAt(inMemoryDatabasePath);
    await seedKr(db);
    await db.insertHabit('Me Morning Time');

    await tester.pumpWidget(const MaterialApp(home: RootNav()));
    await tester.pumpAndSettle();

    // No second door: the nav bar already holds the one that works.
    expect(find.byType(FloatingActionButton), findsNothing);

    await tester.tap(find.text('OKR'));
    await tester.pumpAndSettle();

    // The grid itself, not a pushed copy: the habit behind is off-stage in the
    // IndexedStack, and there is no back button to find.
    expect(find.text('Mornings'), findsOneWidget);
    expect(find.text('Me Morning Time'), findsNothing);
    expect(find.byType(BackButton), findsNothing);
  });

  testWidgets('logging on the objective shows the number without leaving it',
      (tester) async {
    final db = DBHelper();
    await db.openAt(inMemoryDatabasePath);
    await seedKr(db);

    await tester.pumpWidget(const MaterialApp(home: RootNav()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('OKR'));
    await tester.pumpAndSettle();

    // One tap from the grid to the objective — the tile is the only step.
    await tester.tap(find.text('Mornings'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('+1'));
    await tester.pumpAndSettle();

    // Read and write are the same rows, so the count moves under the finger.
    expect(find.text('Morning Routine'), findsOneWidget);
    expect(find.text('1 / 20'), findsOneWidget);
  });

  testWidgets('backing out of an objective returns to the grid',
      (tester) async {
    final db = DBHelper();
    await db.openAt(inMemoryDatabasePath);
    await seedKr(db);

    await tester.pumpWidget(const MaterialApp(home: RootNav()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('OKR'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mornings'));
    await tester.pumpAndSettle();

    // One pop, not two: Record is no longer a page of its own.
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('Mornings'), findsOneWidget);
    expect(find.text('Morning Routine'), findsNothing);
  });

  testWidgets('the inline field adds a streak, emoji un-prefixed by default',
      (tester) async {
    final db = DBHelper();
    await db.openAt(inMemoryDatabasePath);

    await tester.pumpWidget(const MaterialApp(home: RootNav()));
    await tester.pump();

    await tester.tap(find.text('Add streak'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Drink water');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    // Settled, not a fixed pump count: the insert and the reload behind it have
    // to finish before the new row exists to be found.
    await tester.pumpAndSettle();

    expect(find.text('Drink water'), findsOneWidget);
  });
}
