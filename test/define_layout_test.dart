// Hierarchy comes from the objective card, never from a horizontal offset. A
// leading chevron once pushed an objective's own title in to 32 while its key
// results stayed at 4, so a child rendered *left* of its parent. This pins the
// fix: every title shares one left edge.
//
// The tree that first held this invariant is gone — the OKR tab is a grid now —
// but the nesting moved intact to DefineScreen, so the rule is pinned there.
// Note this test cannot go through the tab: a grid tile prints its area's emoji
// too, so `find.text('🎯')` would match on a screen with no heading at all and
// the assertion would pass while testing nothing.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:udi_streaks/db_helper.dart';
import 'package:udi_streaks/okr/define_screen.dart';
import 'package:udi_streaks/ui/kit.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    // The DB must run on the test isolate — the widget tester's fake async
    // never delivers another isolate's replies, so loads would hang.
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  testWidgets('an area, its objective and its key result share a left edge',
      (tester) async {
    final db = DBHelper();
    await db.openAt(inMemoryDatabasePath);
    final now = DateTime.now();
    final areaId = await db.insertArea('Health');
    final objectiveId = await db.insertObjective(
      areaId: areaId,
      title: 'Get stronger',
      start: now.subtract(const Duration(days: 60)),
      end: now.add(const Duration(days: 60)),
    );
    await db.insertKeyResult(
      objectiveId: objectiveId,
      title: 'Bench press',
      aggregation: 'LATEST',
      target: 100,
    );

    await tester.pumpWidget(const MaterialApp(home: DefineScreen()));
    await tester.pumpAndSettle();

    final objective = tester.getTopLeft(find.text('Get stronger')).dx;
    final keyResult = tester.getTopLeft(find.text('Bench press')).dx;

    // The bug, as an assertion: a key result must not sit left of its objective.
    expect(keyResult, objective);

    // The area heading starts on that edge too — its label follows the area's
    // emoji, so the emoji is what stands in the column.
    expect(tester.getTopLeft(find.text('🎯')).dx, objective);
  });

  testWidgets('the whole key-result row opens it, not just the words',
      (tester) async {
    final db = DBHelper();
    await db.openAt(inMemoryDatabasePath);
    final now = DateTime.now();
    final areaId = await db.insertArea('Health');
    final objectiveId = await db.insertObjective(
      areaId: areaId,
      title: 'Get stronger',
      start: now.subtract(const Duration(days: 60)),
      end: now.add(const Duration(days: 60)),
    );
    // Short, so most of its row is empty space to the right of the words.
    await db.insertKeyResult(
      objectiveId: objectiveId,
      title: 'Squat',
      aggregation: 'LATEST',
      target: 100,
    );

    await tester.pumpWidget(const MaterialApp(home: DefineScreen()));
    await tester.pumpAndSettle();

    final row = find
        .ancestor(of: find.text('Squat'), matching: find.byType(InkWell))
        .first;
    final rect = tester.getRect(row);
    expect(rect.right, greaterThan(tester.getRect(find.text('Squat')).right),
        reason: 'the row has to be wider than its title for this to mean anything');

    await tester.tapAt(Offset(rect.right - kGapSm, rect.center.dy));
    await tester.pumpAndSettle();

    expect(find.text('Edit key result'), findsOneWidget);
  });

  testWidgets('an objective and its key results are told apart by ink too',
      (tester) async {
    final db = DBHelper();
    await db.openAt(inMemoryDatabasePath);
    final now = DateTime.now();
    final areaId = await db.insertArea('Health');
    final objectiveId = await db.insertObjective(
      areaId: areaId,
      title: 'Get stronger',
      start: now.subtract(const Duration(days: 60)),
      end: now.add(const Duration(days: 60)),
    );
    await db.insertKeyResult(
      objectiveId: objectiveId,
      title: 'Bench press',
      aggregation: 'LATEST',
      target: 100,
    );

    await tester.pumpWidget(const MaterialApp(home: DefineScreen()));
    await tester.pumpAndSettle();

    final objective = tester.widget<Text>(find.text('Get stronger'));
    final kr = tester.widget<Text>(find.text('Bench press'));

    // Size and weight alone carry the ramp everywhere a bar and a value cell
    // also separate the levels. Here they don't, so the ink has to.
    expect(objective.style?.color, kInk);
    expect(kr.style?.color, kInkSoft);
    expect(kr.style!.fontSize!, lessThan(objective.style!.fontSize!));
  });

  testWidgets('Define states no numbers — not a bar, not a target',
      (tester) async {
    final db = DBHelper();
    await db.openAt(inMemoryDatabasePath);
    final now = DateTime.now();
    final areaId = await db.insertArea('Health');
    final objectiveId = await db.insertObjective(
      areaId: areaId,
      title: 'Get stronger',
      start: now.subtract(const Duration(days: 60)),
      end: now.add(const Duration(days: 60)),
    );
    final krId = await db.insertKeyResult(
      objectiveId: objectiveId,
      title: 'Bench press',
      aggregation: 'LATEST',
      target: 100,
      unit: 'kg',
    );
    await db.logMeasurement(keyResultId: krId, value: 80);

    await tester.pumpWidget(const MaterialApp(home: DefineScreen()));
    await tester.pumpAndSettle();

    // What exists, not how it's going: the grid and the objective screen own
    // progress, and KrEditScreen owns the target.
    expect(find.byType(ScoreBar), findsNothing);
    expect(find.textContaining('80'), findsNothing);
    expect(find.textContaining('100'), findsNothing);
    expect(find.textContaining('%'), findsNothing);
  });
}
