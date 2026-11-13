import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:uuid/uuid.dart';
import 'core/dates.dart';
import 'habits/streak_rules.dart';
import 'okr/period.dart';
import 'okr/rollup.dart';
import 'okr/scoring.dart';

class DBHelper {
  static final DBHelper _instance = DBHelper._internal();
  static Database? _database;
  static const uuid = Uuid();

  factory DBHelper() => _instance;

  DBHelper._internal();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  /// The current schema version. Also the version tests open at.
  static const int schemaVersion = 8;

  Future<Database> _initDatabase() async {
    String path = join(await getDatabasesPath(), 'habits_database.db');
    return _open(path);
  }

  /// The one place the schema, the migrations and the FK pragma are wired up,
  /// so a database opened by a test behaves exactly like the one on device.
  Future<Database> _open(String path) {
    return openDatabase(
      path,
      version: schemaVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onConfigure: (db) async {
        // Cascade / SET NULL behaviour below relies on FK enforcement,
        // which sqflite leaves off by default.
        await db.execute('PRAGMA foreign_keys = ON');
      },
    );
  }

  /// Points the singleton at [path] instead of the on-device file, running the
  /// real `onCreate` / `onUpgrade` against it.
  @visibleForTesting
  Future<Database> openAt(String path) async {
    await _database?.close();
    return _database = await _open(path);
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE habits(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE habit_completions(
        id TEXT PRIMARY KEY,
        habit_id TEXT NOT NULL,
        completed_at TEXT NOT NULL,
        FOREIGN KEY(habit_id) REFERENCES habits(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE habit_skips(
        id TEXT PRIMARY KEY,
        habit_id TEXT NOT NULL,
        skipped_at TEXT NOT NULL,
        FOREIGN KEY(habit_id) REFERENCES habits(id) ON DELETE CASCADE
      )
    ''');

    await _createOkrTables(db);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // Handle upgrades from version 1 to version 2
    if (oldVersion == 1) {
      await db.execute('''
        CREATE TABLE habit_skips(
          id TEXT PRIMARY KEY,
          habit_id TEXT NOT NULL,
          skipped_at TEXT NOT NULL,
          FOREIGN KEY(habit_id) REFERENCES habits(id) ON DELETE CASCADE
        )
      ''');
    }

    // Version 3: the OKR / life-tracker layer.
    if (oldVersion < 3) {
      await _createOkrTables(db);
    }

    // Versions 4 and 5 add key_results columns. Skipped when _createOkrTables
    // above just created the table with them in it.
    if (oldVersion >= 3 && oldVersion < 4) {
      await db.execute('ALTER TABLE key_results ADD COLUMN target_raw TEXT');
    }
    if (oldVersion >= 3 && oldVersion < 5) {
      await db
          .execute('ALTER TABLE key_results ADD COLUMN baseline_value REAL');
      await db.execute('ALTER TABLE key_results ADD COLUMN baseline_raw TEXT');
    }

    // Version 6: habit completions can feed a COUNT key result.
    if (oldVersion >= 3 && oldVersion < 6) {
      await db.execute('ALTER TABLE measurements ADD COLUMN '
          'habit_completion_id TEXT REFERENCES habit_completions(id) '
          'ON DELETE CASCADE');
    }

    // Version 7: the accordion remembers which objectives are folded.
    if (oldVersion >= 3 && oldVersion < 7) {
      await db.execute('ALTER TABLE objectives ADD COLUMN '
          'collapsed INTEGER NOT NULL DEFAULT 0');
    }

    // Version 8: the Record grid's own order, and hiding an objective from it.
    // Both default to 0, and the grid's read falls back to the tree's order, so
    // a grid nobody has arranged yet needs no seeding.
    if (oldVersion >= 3 && oldVersion < 8) {
      await db.execute('ALTER TABLE objectives ADD COLUMN '
          'record_order INTEGER NOT NULL DEFAULT 0');
      await db.execute('ALTER TABLE objectives ADD COLUMN '
          'record_hidden INTEGER NOT NULL DEFAULT 0');
    }
  }

  /// Creates the OKR layer: areas -> objectives -> key_results (intent),
  /// executions -> measurements (doing), trackables (catalog), reviews (grades).
  /// Nothing computed is stored; scores/streaks are folded from the log on read.
  Future<void> _createOkrTables(Database db) async {
    await db.execute('''
      CREATE TABLE areas(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        icon TEXT,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE objectives(
        id TEXT PRIMARY KEY,
        area_id TEXT NOT NULL,
        title TEXT NOT NULL,
        description TEXT,
        start_date TEXT NOT NULL,
        end_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'active',
        sort_order INTEGER NOT NULL DEFAULT 0,
        -- Whether the tree shows this objective folded. UI state, but user
        -- input rather than anything computed, so it lives with the row.
        collapsed INTEGER NOT NULL DEFAULT 0,
        -- Where the Record grid puts this objective. Global rather than
        -- per-area, unlike sort_order: the grid is one flat list, so the
        -- objective filled daily can lead it whichever area it sits in.
        record_order INTEGER NOT NULL DEFAULT 0,
        -- Whether the Record grid offers this objective at all. The OKR tab
        -- shows no sign of it.
        record_hidden INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(area_id) REFERENCES areas(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE trackables(
        id TEXT PRIMARY KEY,
        area_id TEXT,
        name TEXT NOT NULL,
        kind TEXT,
        unit TEXT,
        default_aggregation TEXT,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        FOREIGN KEY(area_id) REFERENCES areas(id) ON DELETE SET NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE key_results(
        id TEXT PRIMARY KEY,
        objective_id TEXT,
        trackable_id TEXT,
        title TEXT NOT NULL,
        aggregation TEXT NOT NULL,
        source TEXT NOT NULL DEFAULT 'MEASUREMENT',
        target_value REAL,
        -- How the target was typed when it wasn't a plain number ("3x10").
        -- Display only; every comparison runs on target_value.
        target_raw TEXT,
        -- Where the key result started. Progress is measured from here when
        -- set; baseline_raw is the same display-only notation as target_raw.
        baseline_value REAL,
        baseline_raw TEXT,
        direction TEXT NOT NULL DEFAULT 'UP',
        unit TEXT,
        window_mode TEXT NOT NULL DEFAULT 'OBJECTIVE',
        window_days INTEGER,
        cadence_days INTEGER,
        category TEXT,
        habit_id TEXT,
        weight REAL NOT NULL DEFAULT 1,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        FOREIGN KEY(objective_id) REFERENCES objectives(id) ON DELETE CASCADE,
        FOREIGN KEY(trackable_id) REFERENCES trackables(id) ON DELETE SET NULL,
        FOREIGN KEY(habit_id) REFERENCES habits(id) ON DELETE SET NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE executions(
        id TEXT PRIMARY KEY,
        area_id TEXT,
        trackable_id TEXT,
        type_label TEXT,
        performed_at TEXT NOT NULL,
        duration_min INTEGER,
        feel INTEGER,
        note TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY(area_id) REFERENCES areas(id) ON DELETE SET NULL,
        FOREIGN KEY(trackable_id) REFERENCES trackables(id) ON DELETE SET NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE measurements(
        id TEXT PRIMARY KEY,
        execution_id TEXT,
        key_result_id TEXT,
        trackable_id TEXT,
        value REAL NOT NULL DEFAULT 1,
        unit TEXT,
        category TEXT,
        note TEXT,
        recorded_at TEXT NOT NULL,
        -- Set when a habit completion produced this row. The cascade is what
        -- makes un-ticking a habit take its count back off the key result.
        habit_completion_id TEXT,
        FOREIGN KEY(execution_id) REFERENCES executions(id) ON DELETE CASCADE,
        FOREIGN KEY(key_result_id) REFERENCES key_results(id) ON DELETE CASCADE,
        FOREIGN KEY(trackable_id) REFERENCES trackables(id) ON DELETE SET NULL,
        FOREIGN KEY(habit_completion_id) REFERENCES habit_completions(id)
          ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE reviews(
        id TEXT PRIMARY KEY,
        subject_kind TEXT NOT NULL,
        subject_id TEXT NOT NULL,
        period TEXT NOT NULL,
        grade INTEGER,
        note TEXT,
        graded_at TEXT NOT NULL
      )
    ''');

    await db.execute(
        'CREATE INDEX idx_meas_kr ON measurements(key_result_id, recorded_at)');
    await db.execute(
        'CREATE INDEX idx_meas_trk ON measurements(trackable_id, recorded_at)');
    await db.execute(
        'CREATE INDEX idx_exec_area ON executions(area_id, performed_at)');
    await db.execute(
        'CREATE INDEX idx_rev_subj ON reviews(subject_kind, subject_id, period)');
  }

  Future<String> insertHabit(String name) async {
    final Database db = await database;
    final String id = uuid.v4();

    await db.insert(
      'habits',
      {
        'id': id,
        'name': name,
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      },
    );

    return id;
  }

  Future<List<Map<String, dynamic>>> getHabits() async {
    final Database db = await database;
    final List<Map<String, dynamic>> habits =
        await db.query('habits', orderBy: 'created_at DESC');

    final today = todayStart();
    final links = await _linkedKeyResults();

    // Create a new list with mutable maps
    final List<Map<String, dynamic>> mutableHabits = [];

    // For each habit, check if it was completed today and get streaks
    for (var habit in habits) {
      // Check if habit is skipped today
      final skip = await db.query(
        'habit_skips',
        where: 'habit_id = ? AND skipped_at >= ?',
        whereArgs: [habit['id'], today.toIso8601String()],
        limit: 1,
      );

      final completion = await db.query(
        'habit_completions',
        where: 'habit_id = ? AND completed_at >= ?',
        whereArgs: [habit['id'], today.toIso8601String()],
        limit: 1,
      );

      final streaks = await getHabitStreaks(habit['id']);

      // Create a new map with all the original data plus the status
      mutableHabits.add({
        ...habit,
        'completed_today': completion.isNotEmpty,
        'skipped_today': skip.isNotEmpty,
        'current_streak': streaks['current_streak'],
        'longest_streak': streaks['longest_streak'],
        'streak_at_risk': streaks['streak_at_risk'],
        'streak_start_date': streaks['streak_start_date'],
        'negative_streak': streaks['negative_streak'],
        'linked_kr_id': links[habit['id']]?['id'],
        'linked_kr_title': links[habit['id']]?['title'],
      });
    }

    // Sort habits: non-skipped habits first (by current streak descending), then skipped habits
    mutableHabits.sort((a, b) {
      // If one is skipped and the other isn't, prioritize the non-skipped one
      if (a['skipped_today'] && !b['skipped_today']) return 1;
      if (!a['skipped_today'] && b['skipped_today']) return -1;

      // If both have the same skip status, sort by current streak (descending)
      return (b['current_streak'] as int).compareTo(a['current_streak'] as int);
    });

    return mutableHabits;
  }

  Future<void> toggleHabitCompletion(String habitId) async {
    final Database db = await database;
    final today = todayStart();

    // Check if habit was already completed today
    final completion = await db.query(
      'habit_completions',
      where: 'habit_id = ? AND completed_at >= ?',
      whereArgs: [habitId, today.toIso8601String()],
    );

    if (completion.isEmpty) {
      await _insertCompletion(db, habitId, DateTime.now());
    } else {
      // Remove completion. Any count it fed a key result cascades with it.
      await db.delete(
        'habit_completions',
        where: 'habit_id = ? AND completed_at >= ?',
        whereArgs: [habitId, today.toIso8601String()],
      );
    }
  }

  /// Writes one completion for [habitId] at [at], mirroring it onto the COUNT
  /// key result linked to the habit when there is one.
  ///
  /// Every path that completes a habit goes through here, so the mirror can't be
  /// forgotten by one of them.
  Future<void> _insertCompletion(
      DatabaseExecutor db, String habitId, DateTime at) async {
    final completionId = uuid.v4();
    await db.insert('habit_completions', {
      'id': completionId,
      'habit_id': habitId,
      'completed_at': at.toIso8601String(),
    });

    // A COUNT key result scores by counting rows, so one row per completion is
    // the whole contribution — `value` is along for the ride. Written straight
    // to key_result_id rather than through `logKrValue`, which would route a
    // trackable-backed KR to trackable_id where `computeKr` can't see it.
    final linked = await db.query(
      'key_results',
      columns: ['id', 'unit'],
      where: "habit_id = ? AND aggregation = 'COUNT'",
      whereArgs: [habitId],
      limit: 1,
    );
    if (linked.isEmpty) return;

    await db.insert('measurements', {
      'id': uuid.v4(),
      'key_result_id': linked.first['id'],
      'value': 1,
      'unit': linked.first['unit'],
      'habit_completion_id': completionId,
      'recorded_at': at.toIso8601String(),
    });
  }

  Future<void> deleteHabit(String id) async {
    final Database db = await database;
    await db.delete(
      'habits',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Derived streak state for a habit. The rule itself lives in
  /// `habits/streak_rules.dart` so it can be tested without a database.
  Future<Map<String, dynamic>> getHabitStreaks(String habitId) async {
    final Database db = await database;
    final completions = await db.query(
      'habit_completions',
      columns: ['completed_at'],
      where: 'habit_id = ?',
      whereArgs: [habitId],
      orderBy: 'completed_at DESC',
    );

    return computeStreaks([
      for (final c in completions) DateTime.parse(c['completed_at'] as String),
    ]).toMap();
  }

  Future<List<Map<String, dynamic>>> getCompletionHistory(
      String habitId) async {
    final Database db = await database;
    final completions = await db.query(
      'habit_completions',
      where: 'habit_id = ?',
      whereArgs: [habitId],
      orderBy: 'completed_at DESC',
    );

    // Group completions by date
    final Map<String, int> dateCountMap = {};
    for (var completion in completions) {
      final completedAt = DateTime.parse(completion['completed_at'] as String);
      final dateStr =
          DateTime(completedAt.year, completedAt.month, completedAt.day)
              .toIso8601String()
              .split('T')[0];

      dateCountMap[dateStr] = (dateCountMap[dateStr] ?? 0) + 1;
    }

    // Convert to list of maps
    return dateCountMap.entries
        .map((entry) => {
              'date': entry.key,
              'count': entry.value,
            })
        .toList();
  }

  /// Removes a habit's completion for one day — the undo for a backfill that
  /// picked the wrong date, and the only way to un-tick a day that isn't today.
  ///
  /// By date rather than by row id because a completion *is* a day here: both
  /// [toggleHabitCompletion] and [addRetroactiveCompletion] refuse to write a
  /// second one, and [getCompletionHistory] groups by day. Any count it fed a key
  /// result cascades with it.
  Future<void> deleteCompletionOn(String habitId, DateTime day) async {
    final db = await database;
    await db.delete(
      'habit_completions',
      where: 'habit_id = ? AND date(completed_at) = date(?)',
      whereArgs: [habitId, day.toIso8601String()],
    );
  }

  /// The ids of every habit completed on [day].
  Future<Set<String>> habitIdsCompletedOn(DateTime day) async {
    final db = await database;
    final rows = await db.query(
      'habit_completions',
      columns: ['habit_id'],
      where: 'date(completed_at) = date(?)',
      whereArgs: [day.toIso8601String()],
    );
    return {for (final r in rows) r['habit_id'] as String};
  }

  Future<void> updateHabitName(String id, String newName) async {
    final Database db = await database;
    await db.update(
      'habits',
      {
        'name': newName,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> addRetroactiveCompletion(String habitId, DateTime date) async {
    final Database db = await database;
    final targetDate = DateTime(
      date.year,
      date.month,
      date.day,
      12,
      34,
    );

    // Check if habit was already completed on that date
    final completion = await db.query(
      'habit_completions',
      where: 'habit_id = ? AND date(completed_at) = date(?)',
      whereArgs: [habitId, targetDate.toIso8601String()],
    );

    if (completion.isEmpty) {
      // Backdated, so the mirrored count lands in the quarter it belongs to.
      await _insertCompletion(db, habitId, targetDate);
    }
  }

  Future<void> toggleHabitSkip(String habitId) async {
    final Database db = await database;
    final today = todayStart();

    // Check if habit is already skipped today
    final skip = await db.query(
      'habit_skips',
      where: 'habit_id = ? AND skipped_at >= ?',
      whereArgs: [habitId, today.toIso8601String()],
    );

    if (skip.isEmpty) {
      // Skip for today
      await db.insert(
        'habit_skips',
        {
          'id': uuid.v4(),
          'habit_id': habitId,
          'skipped_at': today.toIso8601String(),
        },
      );
    } else {
      // Un-skip (remove skip record)
      await db.delete(
        'habit_skips',
        where: 'habit_id = ? AND skipped_at >= ?',
        whereArgs: [habitId, today.toIso8601String()],
      );
    }
  }

  Future<bool> isHabitSkippedToday(String habitId) async {
    final Database db = await database;
    final today = todayStart();

    final skip = await db.query(
      'habit_skips',
      where: 'habit_id = ? AND skipped_at >= ?',
      whereArgs: [habitId, today.toIso8601String()],
      limit: 1,
    );

    return skip.isNotEmpty;
  }

  Future<void> toggleHabitState(String habitId) async {
    final Database db = await database;
    final today = todayStart();

    // Check current state
    final completion = await db.query(
      'habit_completions',
      where: 'habit_id = ? AND completed_at >= ?',
      whereArgs: [habitId, today.toIso8601String()],
      limit: 1,
    );

    final skip = await db.query(
      'habit_skips',
      where: 'habit_id = ? AND skipped_at >= ?',
      whereArgs: [habitId, today.toIso8601String()],
      limit: 1,
    );

    bool isCompleted = completion.isNotEmpty;
    bool isSkipped = skip.isNotEmpty;

    if (!isCompleted && !isSkipped) {
      // State: Incomplete → Complete
      await _insertCompletion(db, habitId, DateTime.now());
    } else if (isCompleted && !isSkipped) {
      // State: Complete → Skip
      // Remove completion
      await db.delete(
        'habit_completions',
        where: 'habit_id = ? AND completed_at >= ?',
        whereArgs: [habitId, today.toIso8601String()],
      );
      // Add skip
      await db.insert(
        'habit_skips',
        {
          'id': uuid.v4(),
          'habit_id': habitId,
          'skipped_at': today.toIso8601String(),
        },
      );
    } else if (!isCompleted && isSkipped) {
      // State: Skip → Incomplete
      // Remove skip
      await db.delete(
        'habit_skips',
        where: 'habit_id = ? AND skipped_at >= ?',
        whereArgs: [habitId, today.toIso8601String()],
      );
    }
  }

  /// Get today's streak counts for widget display
  Future<Map<String, int>> getTodayStreakCounts() async {
    try {
      final Database db = await database;
      final today = todayStart();

      // Get all habits
      final habits = await db.query('habits');

      int completed = 0;
      int total = habits.length;

      // Count completed habits for today; skipped-today habits drop out of the goal entirely.
      for (var habit in habits) {
        final skip = await db.query(
          'habit_skips',
          where: 'habit_id = ? AND skipped_at >= ?',
          whereArgs: [habit['id'], today.toIso8601String()],
          limit: 1,
        );

        if (skip.isNotEmpty) {
          total--;
          continue;
        }

        final completion = await db.query(
          'habit_completions',
          where: 'habit_id = ? AND completed_at >= ?',
          whereArgs: [habit['id'], today.toIso8601String()],
          limit: 1,
        );

        if (completion.isNotEmpty) {
          completed++;
        }
      }

      return {
        'completed': completed,
        'total': total,
      };
    } catch (e) {
      return {
        'completed': 0,
        'total': 0,
      };
    }
  }

  // =========================================================================
  // OKR layer
  // =========================================================================

  // ---------- Areas ----------

  Future<String> insertArea(String name, {String? icon}) async {
    final db = await database;
    final id = uuid.v4();
    await db.insert('areas', {
      'id': id,
      'name': name,
      'icon': icon,
      'sort_order': await _nextSortOrder(db, 'areas'),
      'created_at': DateTime.now().toIso8601String(),
    });
    return id;
  }

  /// One past the highest [column] among the siblings, so an insert lands at
  /// the end of the list instead of tying with whatever holds 0. Omitting
  /// [parentColumn] takes the maximum across the whole table, which is what an
  /// order spanning parents needs.
  Future<int> _nextSortOrder(DatabaseExecutor db, String table,
      {String? parentColumn,
      Object? parentId,
      String column = 'sort_order'}) async {
    final where = parentColumn == null ? '' : 'WHERE $parentColumn IS ?';
    final rows = await db.rawQuery(
      'SELECT COALESCE(MAX($column) + 1, 0) AS next FROM $table $where',
      parentColumn == null ? null : [parentId],
    );
    return rows.first['next'] as int;
  }

  /// Rewrites a list's [column] to match [ids]. The caller passes the whole
  /// list in its new order; anything not listed keeps its number.
  Future<void> _renumber(String table, List<String> ids,
      {String column = 'sort_order'}) async {
    final db = await database;
    await db.transaction((txn) async {
      for (var i = 0; i < ids.length; i++) {
        await txn
            .update(table, {column: i}, where: 'id = ?', whereArgs: [ids[i]]);
      }
    });
  }

  Future<void> reorderAreas(List<String> ids) => _renumber('areas', ids);

  Future<void> reorderObjectives(List<String> ids) =>
      _renumber('objectives', ids);

  Future<void> reorderKeyResults(List<String> ids) =>
      _renumber('key_results', ids);

  /// The Record grid's order. The one reorder whose list is not a sibling
  /// level: it spans areas, which is what lets the objective filled daily lead
  /// the grid wherever it sits in the tree. Writes `record_order`, so the
  /// tree's own `sort_order` is untouched.
  Future<void> reorderRecord(List<String> ids) =>
      _renumber('objectives', ids, column: 'record_order');

  Future<List<Map<String, dynamic>>> getAreas() async {
    final db = await database;
    return db.query('areas', orderBy: 'sort_order ASC, created_at ASC');
  }

  Future<void> updateArea(String id, {String? name, String? icon}) async {
    final db = await database;
    final data = <String, Object?>{};
    if (name != null) data['name'] = name;
    if (icon != null) data['icon'] = icon;
    if (data.isEmpty) return;
    await db.update('areas', data, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteArea(String id) async {
    final db = await database;
    // Objectives and key results cascade; their grades don't — see
    // [_deleteReviewsUnder].
    await _deleteReviewsUnder(db, areaId: id);
    await db.delete('areas', where: 'id = ?', whereArgs: [id]);
  }

  /// Deletes the `reviews` rows belonging to a subtree, before the subtree goes.
  ///
  /// `reviews` is keyed by `(subject_kind, subject_id, period)` strings and has
  /// no foreign key — it has to outlive its subject to survive a renew, since
  /// `renewObjective` grades the old quarter and archives it. Nothing else
  /// removes them, so a deleted objective used to leave its grades behind
  /// forever, keyed to an id no row has.
  ///
  /// Pass exactly one of [areaId], [objectiveId] or [keyResultId]. Must run
  /// *before* the parent delete, while the children are still there to find.
  Future<void> _deleteReviewsUnder(
    DatabaseExecutor db, {
    String? areaId,
    String? objectiveId,
    String? keyResultId,
  }) async {
    if (keyResultId != null) {
      await db
          .delete('reviews', where: 'subject_id = ?', whereArgs: [keyResultId]);
      return;
    }
    if (objectiveId != null) {
      await db.rawDelete(
        'DELETE FROM reviews WHERE subject_id = ? OR subject_id IN '
        '(SELECT id FROM key_results WHERE objective_id = ?)',
        [objectiveId, objectiveId],
      );
      return;
    }
    await db.rawDelete(
      'DELETE FROM reviews WHERE subject_id = ? '
      'OR subject_id IN (SELECT id FROM objectives WHERE area_id = ?) '
      'OR subject_id IN (SELECT k.id FROM key_results k '
      'JOIN objectives o ON o.id = k.objective_id WHERE o.area_id = ?)',
      [areaId, areaId, areaId],
    );
  }

  /// The whole OKR tree, one shot: areas → `objectives` → `key_results`, each
  /// level carrying its computed score.
  ///
  /// Archived objectives are hidden unless [includeArchived], and never count
  /// towards an area's score or objective count even when shown — a closed
  /// quarter shouldn't drag this quarter's number around.
  Future<List<Map<String, dynamic>>> getAreasWithRollup({
    bool includeArchived = false,
  }) async {
    final areas = await getAreas();
    final result = <Map<String, dynamic>>[];
    for (final a in areas) {
      final objs = await getObjectivesWithProgress(a['id'] as String,
          includeArchived: includeArchived);
      final active = objs.where((o) => o['status'] != 'archived').toList();
      result.add({
        ...a,
        'score': meanScore(active),
        'objective_count': active.length,
        'objectives': objs,
      });
    }
    return result;
  }

  // ---------- Periods ----------

  /// The period a close would act on: the earliest one that still holds an
  /// active objective, or null when there is nothing to close.
  ///
  /// Taking the earliest rather than the current quarter is what lets a late
  /// close work — it is October and Q3 is still open, so Q3 is what gets
  /// closed. The upper bound is what stops an early one looping: close Q3 in
  /// August and its clones land in Q4, which is still ahead of us, so the menu
  /// goes quiet instead of immediately offering to close Q4 as well.
  Future<Period?> closablePeriod() async {
    final db = await database;
    final rows = await db.rawQuery(
        "SELECT MIN(start_date) AS at FROM objectives WHERE status = 'active'");
    final at = rows.first['at'] as String?;
    if (at == null) return null;
    final candidate = Period.ofDate(DateTime.parse(at));
    return candidate.start.isAfter(Period.current().start) ? null : candidate;
  }

  /// The tree as it stood in [p]: areas → the objectives that *started* in that
  /// period → their key results, each carrying its computed state and the grade
  /// it was given.
  ///
  /// An objective's period comes from `start_date`, which is why a renewal's
  /// clone shows up in the next period's tree and not this one, and why no
  /// lineage column is needed to reconstruct a closed quarter.
  ///
  /// Unlike [getAreasWithRollup], archived objectives *do* count towards the
  /// rollup here: in a closed period being archived is the normal end state,
  /// so excluding them would leave a finished quarter scoring nothing. Areas
  /// with nothing in the period drop out entirely.
  Future<List<Map<String, dynamic>>> getPeriodTree(Period p) async {
    final db = await database;
    final grades = await gradesForPeriod(p);
    final result = <Map<String, dynamic>>[];
    for (final a in await getAreas()) {
      final objs = await db.query('objectives',
          where: 'area_id = ? AND start_date >= ? AND start_date <= ?',
          whereArgs: [
            a['id'],
            p.start.toIso8601String(),
            p.end.toIso8601String(),
          ],
          orderBy: 'sort_order ASC, created_at ASC');
      if (objs.isEmpty) continue;
      final objectives = <Map<String, dynamic>>[];
      for (final o in objs) {
        final krs = [
          for (final k
              in await getKeyResultsWithProgress(o['id'] as String, objective: o))
            {...k, 'grade': grades['key_result']?[k['id']]},
        ];
        objectives.add({
          ...o,
          'score': weightedScore(krs),
          'grade': grades['objective']?[o['id']],
          'key_results': krs,
        });
      }
      result.add({
        ...a,
        'score': meanScore(objectives),
        'objectives': objectives,
      });
    }
    return result;
  }

  /// The figures the close flow's last card states.
  ///
  /// `carried` counts what now sits in the *next* period, because renewal is
  /// the only thing that puts an objective there while a close is running —
  /// which is what lets the count survive quitting the flow and coming back,
  /// where an in-memory tally would not.
  Future<({double? score, int scored, int scorable, int carried, int dropped})>
      periodSummary(Period p) async {
    final db = await database;
    final tree = await getPeriodTree(p);
    final objectives = [
      for (final a in tree)
        ...(a['objectives'] as List).cast<Map<String, dynamic>>(),
    ];
    final krs = [
      for (final o in objectives)
        ...(o['key_results'] as List).cast<Map<String, dynamic>>(),
    ];
    final next = Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM objectives '
          'WHERE start_date >= ? AND start_date <= ?',
          [
            p.next.start.toIso8601String(),
            p.next.end.toIso8601String(),
          ],
        )) ??
        0;
    final decided = objectives.where((o) => o['status'] == 'archived').length;
    return (
      score: meanScore(objectives),
      scored: krs.where((k) => k['grade'] != null).length,
      scorable: krs.length,
      carried: next,
      // Never negative: an objective added to the next quarter by hand would
      // otherwise push this below zero.
      dropped: (decided - next).clamp(0, decided),
    );
  }

  // ---------- Objectives ----------

  Future<String> insertObjective({
    required String areaId,
    required String title,
    String? description,
    required DateTime start,
    required DateTime end,
  }) async {
    final db = await database;
    final id = uuid.v4();
    final now = DateTime.now().toIso8601String();
    await db.insert('objectives', {
      'id': id,
      'area_id': areaId,
      'title': title,
      'description': description,
      'start_date': start.toIso8601String(),
      'end_date': end.toIso8601String(),
      'status': 'active',
      'sort_order': await _nextSortOrder(db, 'objectives',
          parentColumn: 'area_id', parentId: areaId),
      // Last in the Record grid too, which is one number across every area.
      'record_order':
          await _nextSortOrder(db, 'objectives', column: 'record_order'),
      'created_at': now,
      'updated_at': now,
    });
    return id;
  }

  Future<void> updateObjectiveStatus(String id, String status) async {
    final db = await database;
    await db.update(
      'objectives',
      {'status': status, 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> updateObjective(String id,
      {String? title, DateTime? start, DateTime? end}) async {
    final db = await database;
    final data = <String, Object?>{
      'updated_at': DateTime.now().toIso8601String()
    };
    if (title != null) data['title'] = title;
    if (start != null) data['start_date'] = start.toIso8601String();
    if (end != null) data['end_date'] = end.toIso8601String();
    await db.update('objectives', data, where: 'id = ?', whereArgs: [id]);
  }

  /// Folding a row isn't an edit to the objective, so `updated_at` stays put.
  Future<void> setObjectiveCollapsed(String id, bool collapsed) async {
    final db = await database;
    await db.update('objectives', {'collapsed': collapsed ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
  }

  /// Whether the Record grid offers this objective. Dropping it from a picker
  /// isn't an edit to the objective either, so `updated_at` stays put.
  Future<void> setObjectiveRecordHidden(String id, bool hidden) async {
    final db = await database;
    await db.update('objectives', {'record_hidden': hidden ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteObjective(String id) async {
    final db = await database;
    await _deleteReviewsUnder(db, objectiveId: id);
    await db.delete('objectives', where: 'id = ?', whereArgs: [id]);
  }

  /// One objective's own row, or null once it has been deleted. For a screen
  /// showing an objective that its own menu can rename or archive underneath it.
  Future<Map<String, dynamic>?> getObjective(String id) async {
    final db = await database;
    final rows =
        await db.query('objectives', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  /// Objectives for an area, each with a weighted score and its key results.
  Future<List<Map<String, dynamic>>> getObjectivesWithProgress(
    String areaId, {
    bool includeArchived = true,
  }) async {
    final db = await database;
    final where = includeArchived
        ? 'area_id = ?'
        : "area_id = ? AND status != 'archived'";
    final objs = await db.query('objectives',
        where: where,
        whereArgs: [areaId],
        orderBy: 'sort_order ASC, created_at ASC');
    final result = <Map<String, dynamic>>[];
    for (final o in objs) {
      final krs =
          await getKeyResultsWithProgress(o['id'] as String, objective: o);
      result.add({...o, 'score': weightedScore(krs), 'key_results': krs});
    }
    return result;
  }

  /// The Record grid's objectives: one flat list across every area, each with
  /// its score, its key results, and its area's emoji as `area_icon` — an
  /// objective has no icon of its own, so the tile wears its area's. `area_name`
  /// comes with it for the objective screen, the one place the area is named on
  /// the doing side.
  ///
  /// Ordered by `record_order`, then by the tree's own order, so a grid nobody
  /// has arranged reads as the tree does and the column needs no seeding.
  /// Archived objectives are absent: you don't log into a closed quarter.
  Future<List<Map<String, dynamic>>> getRecordObjectives({
    bool includeHidden = false,
  }) async {
    final db = await database;
    final objs = await db.rawQuery('''
      SELECT o.*, a.icon AS area_icon, a.name AS area_name
      FROM objectives o JOIN areas a ON a.id = o.area_id
      WHERE o.status != 'archived'
        ${includeHidden ? '' : 'AND o.record_hidden = 0'}
      ORDER BY o.record_order ASC, a.sort_order ASC, o.sort_order ASC,
               o.created_at ASC
    ''');
    final result = <Map<String, dynamic>>[];
    for (final o in objs) {
      final krs =
          await getKeyResultsWithProgress(o['id'] as String, objective: o);
      result.add({...o, 'score': weightedScore(krs), 'key_results': krs});
    }
    return result;
  }

  /// Clones an objective and its key results into the next quarter, then
  /// archives the original. Non-destructive: measurements are never touched.
  ///
  /// [dropKeyResults] leaves those key results out of the clone, and
  /// [newTargets] gives one a different target than the one it is carrying.
  /// Both are how the close flow's "Adjust targets" works; with neither, this
  /// is the plain renewal it has always been.
  ///
  /// Dropping a key result a habit fed leaves that habit linked to nothing —
  /// the link is cleared on the archived copy either way, and there is no clone
  /// to hand it to. The habit and its streak are untouched; it just stops
  /// counting towards an objective that no longer exists.
  ///
  /// One transaction, because the flow calls this once per objective in a row:
  /// a failure between the clone and the archive would otherwise leave the
  /// quarter half-renewed, with no way to tell which half.
  Future<String> renewObjective(
    String objectiveId, {
    Set<String>? dropKeyResults,
    Map<String, ({double value, String? raw})>? newTargets,
  }) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query('objectives',
          where: 'id = ?', whereArgs: [objectiveId], limit: 1);
      if (rows.isEmpty) return objectiveId;
      final o = rows.first;
      final next =
          Period.ofDate(DateTime.parse(o['start_date'] as String)).next;
      final newId = uuid.v4();
      final now = DateTime.now().toIso8601String();
      await txn.insert('objectives', {
        'id': newId,
        'area_id': o['area_id'],
        'title': o['title'],
        'description': o['description'],
        'start_date': next.start.toIso8601String(),
        'end_date': next.end.toIso8601String(),
        'status': 'active',
        'sort_order': o['sort_order'],
        // The grid position and the hide choice are the user's arrangement, so
        // they carry — unlike `collapsed`, whose default is what keeps a
        // renewed objective expanded.
        'record_order': o['record_order'],
        'record_hidden': o['record_hidden'],
        'created_at': now,
        'updated_at': now,
      });
      await txn.update('objectives', {'status': 'archived', 'updated_at': now},
          where: 'id = ?', whereArgs: [objectiveId]);
      final krs = await txn.query('key_results',
          where: 'objective_id = ?', whereArgs: [objectiveId]);
      for (final k in krs) {
        if (dropKeyResults?.contains(k['id']) ?? false) continue;
        // A Value key result starts the new quarter where this one ended, so a
        // "3x10 -> 3x12" goal doesn't have to be rebuilt by hand; its last
        // entry becomes the new baseline, notation included. With nothing
        // logged, the declared baseline carries over unchanged.
        Object? baseline = k['baseline_value'];
        Object? baselineRaw = k['baseline_raw'];
        if (k['aggregation'] == 'LATEST') {
          final last = await txn.query('measurements',
              columns: ['value', 'note'],
              where: 'key_result_id = ?',
              whereArgs: [k['id']],
              orderBy: 'recorded_at DESC',
              limit: 1);
          if (last.isNotEmpty) {
            baseline = last.first['value'];
            baselineRaw = last.first['note'];
          }
        }
        // A raised target replaces both columns together: keeping the old
        // `target_raw` beside a new number is how "3x12" ends up labelling 40.
        final retarget = newTargets?[k['id']];
        await txn.insert('key_results', {
          'id': uuid.v4(),
          'objective_id': newId,
          'trackable_id': k['trackable_id'],
          'title': k['title'],
          'aggregation': k['aggregation'],
          'source': k['source'],
          'target_value': retarget?.value ?? k['target_value'],
          'target_raw': retarget != null ? retarget.raw : k['target_raw'],
          'baseline_value': baseline,
          'baseline_raw': baselineRaw,
          'direction': k['direction'],
          'unit': k['unit'],
          'window_mode': k['window_mode'],
          'window_days': k['window_days'],
          'cadence_days': k['cadence_days'],
          'category': k['category'],
          'habit_id': k['habit_id'],
          'weight': k['weight'],
          'sort_order': k['sort_order'],
          'created_at': now,
        });
      }
      // A habit link follows the objective into the new quarter rather than
      // being held at both ends: the archived copy must let go of it, or which
      // key result a completion feeds comes down to row order.
      await txn.update('key_results', {'habit_id': null},
          where: 'objective_id = ?', whereArgs: [objectiveId]);
      return newId;
    });
  }

  // ---------- Key results ----------

  Future<String> insertKeyResult({
    String? objectiveId,
    String? trackableId,
    required String title,
    required String aggregation,
    String source = 'MEASUREMENT',
    double? target,
    String? targetRaw,
    double? baseline,
    String? baselineRaw,
    String direction = 'UP',
    String? unit,
    String windowMode = 'OBJECTIVE',
    int? windowDays,
    int? cadenceDays,
    String? category,
    String? habitId,
    double weight = 1,
  }) async {
    final db = await database;
    final id = uuid.v4();
    await db.insert('key_results', {
      'id': id,
      'objective_id': objectiveId,
      'trackable_id': trackableId,
      'title': title,
      'aggregation': aggregation,
      'source': source,
      'target_value': target,
      'target_raw': targetRaw,
      'baseline_value': baseline,
      'baseline_raw': baselineRaw,
      'direction': direction,
      'unit': unit,
      'window_mode': windowMode,
      'window_days': windowDays,
      'cadence_days': cadenceDays,
      'category': category,
      'habit_id': habitId,
      'weight': weight,
      'sort_order': await _nextSortOrder(db, 'key_results',
          parentColumn: 'objective_id', parentId: objectiveId),
      'created_at': DateTime.now().toIso8601String(),
    });
    return id;
  }

  Future<void> updateKeyResultTarget(String id, double? target) async {
    final db = await database;
    await db.update('key_results', {'target_value': target},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> updateKeyResult(
    String id, {
    String? title,
    String? aggregation,
    double? target,
    String? targetRaw,
    bool clearTarget = false,
    double? baseline,
    String? baselineRaw,
    bool clearBaseline = false,
    String? direction,
    String? unit,
    String? windowMode,
    int? windowDays,
    int? cadenceDays,
    String? category,
    String? source,
    String? trackableId,
    String? habitId,
  }) async {
    final db = await database;
    final data = <String, Object?>{};
    if (title != null) data['title'] = title;
    if (aggregation != null) data['aggregation'] = aggregation;
    if (clearTarget) {
      data['target_value'] = null;
      data['target_raw'] = null;
    } else if (target != null) {
      data['target_value'] = target;
      // Written unconditionally, so retyping "30" over "3x10" clears it.
      data['target_raw'] = targetRaw;
    }
    if (clearBaseline) {
      data['baseline_value'] = null;
      data['baseline_raw'] = null;
    } else if (baseline != null) {
      data['baseline_value'] = baseline;
      data['baseline_raw'] = baselineRaw;
    }
    if (direction != null) data['direction'] = direction;
    if (unit != null) data['unit'] = unit;
    if (windowMode != null) data['window_mode'] = windowMode;
    if (windowDays != null) data['window_days'] = windowDays;
    if (cadenceDays != null) data['cadence_days'] = cadenceDays;
    if (category != null) data['category'] = category;
    if (source != null) data['source'] = source;
    if (trackableId != null) data['trackable_id'] = trackableId;
    if (habitId != null) data['habit_id'] = habitId;
    if (data.isEmpty) return;
    await db.update('key_results', data, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteKeyResult(String id) async {
    final db = await database;
    await _deleteReviewsUnder(db, keyResultId: id);
    await db.delete('key_results', where: 'id = ?', whereArgs: [id]);
  }

  // ---------- Habit links ----------
  //
  // A habit feeds at most one COUNT key result, and a key result is fed by at
  // most one habit: the link is the `key_results.habit_id` column, so the
  // one-to-one rule is where the column can be written, not a constraint.

  /// habit id → the `{id, title}` of the COUNT key result it feeds. One grouped
  /// query rather than one per habit, in the shape of [_lastLoggedAt].
  Future<Map<String?, Map<String, dynamic>>> _linkedKeyResults() async {
    final db = await database;
    final rows = await db.query(
      'key_results',
      columns: ['id', 'title', 'habit_id'],
      where: "habit_id IS NOT NULL AND aggregation = 'COUNT'",
    );
    return {
      for (final r in rows)
        r['habit_id'] as String: {'id': r['id'], 'title': r['title']},
    };
  }

  /// The COUNT key results a habit can be linked to: those on an objective
  /// still being worked. Carries `objective_title` for context and
  /// `linked_habit_name` when another habit already holds the link.
  ///
  /// Deliberately skips [computeKr] — the picker needs identity, not a score.
  Future<List<Map<String, dynamic>>> getLinkableKeyResults() async {
    final db = await database;
    return db.rawQuery('''
      SELECT k.id, k.title, k.target_value, k.target_raw, k.unit,
             o.title AS objective_title, h.name AS linked_habit_name,
             k.habit_id
      FROM key_results k
      JOIN objectives o ON o.id = k.objective_id
      LEFT JOIN habits h ON h.id = k.habit_id
      WHERE k.aggregation = 'COUNT' AND o.status = 'active'
      ORDER BY o.sort_order ASC, k.sort_order ASC, k.created_at ASC
    ''');
  }

  /// Links [habitId] to [krId], breaking whatever link either end already had.
  Future<void> linkHabitToKeyResult(String habitId, String krId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update('key_results', {'habit_id': null},
          where: 'habit_id = ?', whereArgs: [habitId]);
      await txn.update('key_results', {'habit_id': habitId},
          where: 'id = ?', whereArgs: [krId]);
    });
  }

  /// Drops [habitId]'s link. Counts it already contributed stay on the key
  /// result — they record days that did happen.
  Future<void> unlinkHabit(String habitId) async {
    final db = await database;
    await db.update('key_results', {'habit_id': null},
        where: 'habit_id = ?', whereArgs: [habitId]);
  }

  /// A single key result merged with its live computed state.
  Future<Map<String, dynamic>?> getKeyResultsById(String id) async {
    final db = await database;
    final rows = await db.query('key_results',
        where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    final k = rows.first;
    Map<String, dynamic>? obj;
    if (k['objective_id'] != null) {
      final o = await db.query('objectives',
          where: 'id = ?', whereArgs: [k['objective_id']], limit: 1);
      obj = o.isNotEmpty ? o.first : null;
    }
    return {...k, ...await computeKr(k, objective: obj)};
  }

  /// Every key result (across all objectives, plus standalone), each with its
  /// computed state — the flat list behind the Record page and History tab.
  /// Also carries `last_logged_at` (ISO string or null) so callers can order by
  /// recency, and `objective_title` for context in a flat list. Both are folded
  /// from what's already read here, never stored.
  Future<List<Map<String, dynamic>>> getAllKeyResultsWithProgress() async {
    final db = await database;
    final krs = await db.query('key_results', orderBy: 'created_at ASC');
    final lastLogged = await _lastLoggedAt();
    final result = <Map<String, dynamic>>[];
    for (final k in krs) {
      Map<String, dynamic>? obj;
      if (k['objective_id'] != null) {
        final o = await db.query('objectives',
            where: 'id = ?', whereArgs: [k['objective_id']], limit: 1);
        obj = o.isNotEmpty ? o.first : null;
      }
      result.add({
        ...k,
        ...await computeKr(k, objective: obj),
        'last_logged_at': lastLogged[k['id']],
        'objective_title': obj?['title'],
      });
    }
    return result;
  }

  /// key result id → newest measurement timestamp. One grouped query over the
  /// `idx_meas_kr` index rather than one per key result.
  Future<Map<String?, String>> _lastLoggedAt() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT key_result_id AS id, MAX(recorded_at) AS at FROM measurements '
      'WHERE key_result_id IS NOT NULL GROUP BY key_result_id',
    );
    return {
      for (final r in rows)
        if (r['at'] != null) r['id'] as String: r['at'] as String,
    };
  }

  /// Key results for an objective, each merged with its computed state.
  Future<List<Map<String, dynamic>>> getKeyResultsWithProgress(
    String objectiveId, {
    Map<String, dynamic>? objective,
  }) async {
    final db = await database;
    final krs = await db.query('key_results',
        where: 'objective_id = ?',
        whereArgs: [objectiveId],
        orderBy: 'sort_order ASC, created_at ASC');
    Map<String, dynamic>? obj = objective;
    if (obj == null) {
      final o = await db.query('objectives',
          where: 'id = ?', whereArgs: [objectiveId], limit: 1);
      obj = o.isNotEmpty ? o.first : null;
    }
    final result = <Map<String, dynamic>>[];
    for (final k in krs) {
      result.add({...k, ...await computeKr(k, objective: obj)});
    }
    return result;
  }

  // ---------- The engine ----------

  /// Folds the log into a KR's current value + auto-score. Nothing is stored.
  /// Returns: current, target, score (null when no target / track-only),
  /// unit, on_pace, aggregation, direction.
  ///
  /// The rules themselves live in `okr/scoring.dart` and are unit tested there.
  Future<Map<String, dynamic>> computeKr(
    Map<String, dynamic> kr, {
    Map<String, dynamic>? objective,
  }) async {
    final db = await database;
    final mode = (kr['window_mode'] ?? 'OBJECTIVE') as String;
    // Only the OBJECTIVE window reads the parent's dates, so parse them lazily
    // — a KR on any other mode must not depend on the objective being sane.
    final usesObjective = mode != 'ROLLING' && mode != 'YEAR' && mode != 'ALL';
    final (start, end) = resolveWindow(
      mode: mode,
      windowDays: kr['window_days'] as int?,
      objectiveStart: usesObjective && objective != null
          ? DateTime.parse(objective['start_date'] as String)
          : null,
      objectiveEnd: usesObjective && objective != null
          ? DateTime.parse(objective['end_date'] as String)
          : null,
    );

    final rows = await db.query('measurements',
        columns: ['value', 'note'],
        where: 'key_result_id = ? AND recorded_at >= ? AND recorded_at <= ?',
        whereArgs: [
          kr['id'],
          start.toIso8601String(),
          end.toIso8601String(),
        ],
        orderBy: 'recorded_at DESC');

    return computeKrState(
      aggregation: kr['aggregation'] as String,
      direction: (kr['direction'] ?? 'UP') as String,
      mode: mode,
      target: (kr['target_value'] as num?)?.toDouble(),
      baseline: (kr['baseline_value'] as num?)?.toDouble(),
      unit: kr['unit'] as String?,
      valuesNewestFirst: [
        for (final r in rows) (r['value'] as num).toDouble(),
      ],
      start: start,
      end: end,
    ).toMap()
      ..addAll({
        // The newest entry's notation ("3x11"), for display. An aggregate of
        // several entries has no notation of its own.
        'current_raw': kr['aggregation'] == 'LATEST' && rows.isNotEmpty
            ? rows.first['note']
            : null,
      });
  }

  // ---------- Logging (executions + measurements) ----------

  Future<void> logMeasurement({
    String? keyResultId,
    String? trackableId,
    required double value,
    String? category,
    String? note,
    String? unit,
    String? executionId,
    DateTime? at,
  }) async {
    final db = await database;
    await db.insert('measurements', {
      'id': uuid.v4(),
      'execution_id': executionId,
      'key_result_id': keyResultId,
      'trackable_id': trackableId,
      'value': value,
      'unit': unit,
      'category': category,
      'note': note,
      'recorded_at': (at ?? DateTime.now()).toIso8601String(),
    });
  }

  Future<void> incrementTally(String keyResultId, {double by = 1}) async {
    await logMeasurement(keyResultId: keyResultId, value: by);
  }

  /// Removes one logged entry — a mistyped value, or a tap that shouldn't have
  /// happened.
  ///
  /// An entry a habit produced is deleted by deleting that completion, which
  /// cascades to this row: the count exists *because* the habit was ticked, so
  /// dropping one without the other would leave the habit ticked for a day it no
  /// longer counts for. Returns whether a habit completion went with it, so the
  /// caller can say so.
  Future<bool> deleteMeasurement(String id) async {
    final db = await database;
    final rows = await db.query('measurements',
        columns: ['habit_completion_id'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1);
    if (rows.isEmpty) return false;

    final completionId = rows.first['habit_completion_id'] as String?;
    if (completionId != null) {
      await db.delete('habit_completions',
          where: 'id = ?', whereArgs: [completionId]);
      return true;
    }
    await db.delete('measurements', where: 'id = ?', whereArgs: [id]);
    return false;
  }

  // ---------- History ----------

  Future<List<Map<String, dynamic>>> getMeasurementSeries({
    String? trackableId,
    String? keyResultId,
  }) async {
    final db = await database;
    if (trackableId != null) {
      return db.query('measurements',
          where: 'trackable_id = ?',
          whereArgs: [trackableId],
          orderBy: 'recorded_at ASC');
    }
    return db.query('measurements',
        where: 'key_result_id = ?',
        whereArgs: [keyResultId],
        orderBy: 'recorded_at ASC');
  }

  /// Per-quarter roll-up of a series, newest first, for the history list.
  Future<List<Map<String, dynamic>>> getPeriodSummaries({
    String? trackableId,
    String? keyResultId,
    String aggregation = 'SUM',
  }) async {
    final series = await getMeasurementSeries(
        trackableId: trackableId, keyResultId: keyResultId);
    final byPeriod = <String, List<double>>{};
    for (final m in series) {
      final p = Period.ofDate(DateTime.parse(m['recorded_at'] as String)).id;
      (byPeriod[p] ??= []).add((m['value'] as num).toDouble());
    }
    final out = <Map<String, dynamic>>[];
    final keys = byPeriod.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final p in keys) {
      final vals = byPeriod[p]!;
      double v;
      switch (aggregation) {
        case 'COUNT':
          v = vals.length.toDouble();
          break;
        case 'MAX':
          v = vals.reduce((a, b) => a > b ? a : b);
          break;
        case 'LATEST':
          v = vals.last;
          break;
        default:
          v = vals.reduce((a, b) => a + b);
      }
      out.add({'period': p, 'value': v, 'count': vals.length});
    }
    return out;
  }

  // ---------- Reviews / grades ----------

  Future<void> saveGrade({
    required String subjectKind,
    required String subjectId,
    required String period,
    int? grade,
    String? note,
  }) async {
    final db = await database;
    final existing = await db.query('reviews',
        where: 'subject_kind = ? AND subject_id = ? AND period = ?',
        whereArgs: [subjectKind, subjectId, period],
        limit: 1);
    final now = DateTime.now().toIso8601String();
    if (existing.isEmpty) {
      await db.insert('reviews', {
        'id': uuid.v4(),
        'subject_kind': subjectKind,
        'subject_id': subjectId,
        'period': period,
        'grade': grade,
        'note': note,
        'graded_at': now,
      });
    } else {
      await db.update(
          'reviews', {'grade': grade, 'note': note, 'graded_at': now},
          where: 'id = ?', whereArgs: [existing.first['id']]);
    }
  }

  Future<int?> getGrade(
      String subjectKind, String subjectId, String period) async {
    final db = await database;
    final r = await db.query('reviews',
        where: 'subject_kind = ? AND subject_id = ? AND period = ?',
        whereArgs: [subjectKind, subjectId, period],
        limit: 1);
    if (r.isEmpty) return null;
    return r.first['grade'] as int?;
  }

  /// `subject_kind` → `subject_id` → grade, for everything graded in [p]. One
  /// query over `idx_rev_subj` rather than one [getGrade] per row.
  Future<Map<String, Map<String, int>>> gradesForPeriod(Period p) async {
    final db = await database;
    final rows = await db.query('reviews',
        columns: ['subject_kind', 'subject_id', 'grade'],
        where: 'period = ? AND grade IS NOT NULL',
        whereArgs: [p.id]);
    final out = <String, Map<String, int>>{};
    for (final r in rows) {
      (out[r['subject_kind'] as String] ??= {})[r['subject_id'] as String] =
          r['grade'] as int;
    }
    return out;
  }

  /// The `subject_kind` of the row that says a period was closed.
  ///
  /// It is a marker, not a grade: the user ranks key results and objectives,
  /// never the quarter, so `grade` stays null and `graded_at` is the closed-at
  /// stamp. Its `subject_id` is the period id rather than a uuid, which is also
  /// what keeps [_deleteReviewsUnder] from ever matching it — a record that a
  /// quarter happened must not die with an area.
  static const String periodSubjectKind = 'period';

  /// Marks [p] closed. Idempotent, because [saveGrade] upserts on
  /// `(kind, id, period)` — closing a period twice is one row either way.
  Future<void> closePeriod(Period p) => saveGrade(
        subjectKind: periodSubjectKind,
        subjectId: p.id,
        period: p.id,
      );

  /// The periods that have been closed, newest first. `period` is `2026-Q3`,
  /// which sorts lexicographically the way it reads.
  Future<List<Period>> closedPeriods() async {
    final db = await database;
    final rows = await db.query('reviews',
        columns: ['period'],
        where: 'subject_kind = ?',
        whereArgs: [periodSubjectKind],
        orderBy: 'period DESC');
    return [
      for (final r in rows)
        if (Period.parse(r['period'] as String) case final p?) p,
    ];
  }

  Future<List<Map<String, dynamic>>> getGradeHistory(String subjectId) async {
    final db = await database;
    return db.query('reviews',
        where: 'subject_id = ?',
        whereArgs: [subjectId],
        orderBy: 'period DESC');
  }
}
