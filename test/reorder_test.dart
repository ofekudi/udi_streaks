// Reordering writes sort_order, and the list queries read it back. The order
// survives a round trip through SQL, so this runs against a real database.
//
// The Record grid is the exception: it writes `record_order`, which spans areas
// rather than one sibling level, and leaves the tree's own order alone.

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:udi_streaks/db_helper.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late DBHelper db;

  setUp(() async {
    db = DBHelper();
    await db.openAt(inMemoryDatabasePath);
  });

  Future<String> newObjective(String areaId, String title) {
    final now = DateTime.now();
    return db.insertObjective(
      areaId: areaId,
      title: title,
      start: now.subtract(const Duration(days: 30)),
      end: now.add(const Duration(days: 60)),
    );
  }

  group('areas', () {
    test('reorder is what getAreas returns', () async {
      final a = await db.insertArea('A');
      final b = await db.insertArea('B');
      final c = await db.insertArea('C');

      await db.reorderAreas([c, a, b]);

      final names = [for (final r in await db.getAreas()) r['name']];
      expect(names, ['C', 'A', 'B']);
    });

    test('an insert after a reorder lands last, not mid-list', () async {
      final a = await db.insertArea('A');
      final b = await db.insertArea('B');
      await db.reorderAreas([b, a]);

      await db.insertArea('New');

      final names = [for (final r in await db.getAreas()) r['name']];
      expect(names, ['B', 'A', 'New']);
    });
  });

  group('objectives', () {
    test('reorder within an area, without touching another area', () async {
      final area = await db.insertArea('Me');
      final other = await db.insertArea('Work');
      final x = await newObjective(area, 'X');
      final y = await newObjective(area, 'Y');
      await newObjective(other, 'Elsewhere');

      await db.reorderObjectives([y, x]);

      final titles = [
        for (final o in await db.getObjectivesWithProgress(area)) o['title']
      ];
      expect(titles, ['Y', 'X']);
      final elsewhere = await db.getObjectivesWithProgress(other);
      expect(elsewhere.single['title'], 'Elsewhere');
    });

    test('an insert after a reorder lands last in its own area', () async {
      final area = await db.insertArea('Me');
      final x = await newObjective(area, 'X');
      final y = await newObjective(area, 'Y');
      await db.reorderObjectives([y, x]);

      await newObjective(area, 'New');

      final titles = [
        for (final o in await db.getObjectivesWithProgress(area)) o['title']
      ];
      expect(titles, ['Y', 'X', 'New']);
    });
  });

  group('the Record grid', () {
    /// An objective with one key result, since the grid only offers objectives
    /// that have something to record.
    Future<String> recordable(String areaId, String title) async {
      final id = await newObjective(areaId, title);
      await db.insertKeyResult(
          objectiveId: id, title: '$title KR', aggregation: 'COUNT');
      return id;
    }

    Future<List<Object?>> gridTitles() async =>
        [for (final o in await db.getRecordObjectives()) o['title']];

    test('reorder spans areas, which sort_order cannot', () async {
      final health = await db.insertArea('Health');
      final mind = await db.insertArea('Mind');
      final lift = await recordable(health, 'Lift');
      final run = await recordable(health, 'Run');
      final read = await recordable(mind, 'Read');

      expect(await gridTitles(), ['Lift', 'Run', 'Read']);

      // A Mind objective ahead of both Health ones — the whole point of a
      // second column.
      await db.reorderRecord([read, run, lift]);

      expect(await gridTitles(), ['Read', 'Run', 'Lift']);
    });

    test('reorder leaves the tree unmoved', () async {
      final health = await db.insertArea('Health');
      final lift = await recordable(health, 'Lift');
      final run = await recordable(health, 'Run');

      await db.reorderRecord([run, lift]);

      final tree = [
        for (final o in await db.getObjectivesWithProgress(health)) o['title']
      ];
      expect(tree, ['Lift', 'Run']);
    });

    test('an insert after a reorder lands last, across every area', () async {
      final health = await db.insertArea('Health');
      final mind = await db.insertArea('Mind');
      final lift = await recordable(health, 'Lift');
      final read = await recordable(mind, 'Read');
      await db.reorderRecord([read, lift]);

      await recordable(health, 'New');

      expect(await gridTitles(), ['Read', 'Lift', 'New']);
    });

    test('archiving is what drops an objective from the grid', () async {
      final health = await db.insertArea('Health');
      final lift = await recordable(health, 'Lift');
      await recordable(health, 'Run');

      // The one "don't show me this": an archived objective keeps its place in
      // Define and in its period's report, but you don't log into a closed
      // quarter.
      await db.updateObjectiveStatus(lift, 'archived');

      expect(await gridTitles(), ['Run']);
      final define = [
        for (final o in await db.getObjectivesWithProgress(health)) o['title']
      ];
      expect(define, ['Lift', 'Run']);

      await db.updateObjectiveStatus(lift, 'active');
      expect(await gridTitles(), ['Lift', 'Run']);
    });
  });

  group('key results', () {
    test('reorder within an objective', () async {
      final area = await db.insertArea('Me');
      final objective = await newObjective(area, 'Mornings');
      Future<String> kr(String title) => db.insertKeyResult(
          objectiveId: objective, title: title, aggregation: 'COUNT');
      final p = await kr('P');
      final q = await kr('Q');
      final r = await kr('R');

      await db.reorderKeyResults([r, p, q]);

      final titles = [
        for (final k in await db.getKeyResultsWithProgress(objective))
          k['title']
      ];
      expect(titles, ['R', 'P', 'Q']);
    });
  });
}
