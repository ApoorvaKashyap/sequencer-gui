import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';
import 'task_store.dart';

const String _appConfigKey = 'app_config';

class DatabaseService implements TaskStore {
  final Database _db;

  DatabaseService._(this._db);

  static bool _ffiInitialized = false;

  static void ensureFfiInitialized() {
    if (!_ffiInitialized &&
        (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      _ffiInitialized = true;
    }
  }

  /// Opens or creates the platform-default SQLite database (or an in-memory DB for tests)
  /// and runs versioned migrations.
  static Future<TaskStore> connect({bool inMemory = false}) async {
    ensureFfiInitialized();

    final String resolvedPath;
    if (inMemory) {
      resolvedPath = inMemoryDatabasePath;
    } else {
      final supportDir = await getApplicationSupportDirectory();
      if (!await supportDir.exists()) {
        await supportDir.create(recursive: true);
      }
      resolvedPath = p.join(supportDir.path, 'sequencer.db');
    }

    final db = await openDatabase(
      resolvedPath,
      version: 4,
      singleInstance: !inMemory,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
        await db.execute('PRAGMA busy_timeout = 5000');
        if (!inMemory &&
            (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
          await db.rawQuery('PRAGMA journal_mode = WAL');
        }
      },
      onCreate: (db, version) async {
        await _applyV1(db);
        if (version >= 2) {
          await _applyV2(db);
        }
        if (version >= 3) {
          await _applyV3(db);
        }
        if (version >= 4) {
          await _applyV4(db);
        }
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2 && newVersion >= 2) {
          await _applyV2(db);
        }
        if (oldVersion < 3 && newVersion >= 3) {
          await _applyV3(db);
        }
        if (oldVersion < 4 && newVersion >= 4) {
          await _applyV4(db);
        }
      },
    );

    return DatabaseService._(db);
  }

  static Future<void> _applyV1(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tasks (
        id TEXT PRIMARY KEY NOT NULL,
        description TEXT NOT NULL,
        priority TEXT,
        completed INTEGER NOT NULL DEFAULT 0,
        created_date TEXT NOT NULL,
        completed_date TEXT,
        due_date TEXT,
        duration_minutes INTEGER NOT NULL DEFAULT 30,
        is_splittable INTEGER NOT NULL DEFAULT 1,
        min_chunk_minutes INTEGER,
        preferred_window_start TEXT,
        preferred_window_end TEXT,
        projects TEXT NOT NULL DEFAULT '',
        contexts TEXT NOT NULL DEFAULT '',
        source TEXT NOT NULL DEFAULT 'gui',
        raw_todo_line TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS scheduled_slots (
        id TEXT PRIMARY KEY NOT NULL,
        task_id TEXT NOT NULL,
        start_time TEXT NOT NULL,
        end_time TEXT NOT NULL,
        chunk_index INTEGER NOT NULL DEFAULT 0,
        gcal_event_id TEXT,
        has_soft_warning INTEGER NOT NULL DEFAULT 0,
        warning_reason TEXT,
        FOREIGN KEY (task_id) REFERENCES tasks(id) ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_scheduled_slots_task_id ON scheduled_slots(task_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_scheduled_slots_start_time ON scheduled_slots(start_time)',
    );
  }

  static Future<void> _applyV2(Database db) async {
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_tasks_open_raw_todo_line
      ON tasks(raw_todo_line)
      WHERE completed = 0
    ''');
  }

  static Future<void> _applyV3(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY NOT NULL,
        value TEXT NOT NULL
      )
    ''');
  }

  /// Adds stable import identities (so recurring GCal instances import separately)
  /// and tombstones for imported tasks the user deleted (so sync doesn't re-import them).
  static Future<void> _applyV4(Database db) async {
    await db.execute('ALTER TABLE tasks ADD COLUMN import_key TEXT');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tasks_import_key ON tasks(import_key)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dismissed_imports (
        dedupe_key TEXT PRIMARY KEY NOT NULL
      )
    ''');
  }

  @override
  Future<AppConfig> loadConfig() async {
    final rows = await _db.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [_appConfigKey],
      limit: 1,
    );
    if (rows.isEmpty) {
      final defaults = AppConfig.defaults();
      defaults.validate();
      return defaults;
    }
    final raw = rows.first['value'] as String;
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const ConfigValidationException('Stored settings are invalid');
    }
    return AppConfig.fromJson(decoded);
  }

  @override
  Future<void> saveConfig(AppConfig config) async {
    config.validate();
    final encoded = jsonEncode(config.toJson());
    await _db.insert(
      'app_settings',
      {'key': _appConfigKey, 'value': encoded},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> close() => _db.close();

  @override
  Future<void> insertTask(Task task) async {
    await _db.insert(
      'tasks',
      _taskToRow(task),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<int> insertNewImportedTasks(List<Task> tasks) async {
    if (tasks.isEmpty) return 0;

    return _db.transaction((txn) async {
      final existingRows = await txn.query(
        'tasks',
        columns: ['raw_todo_line', 'import_key', 'completed'],
        where: 'completed = 0 OR source = ?',
        whereArgs: [TaskSource.gcal.wireValue],
      );
      final dismissedRows = await txn.query(
        'dismissed_imports',
        columns: ['dedupe_key'],
      );
      final seen = <String>{
        for (final r in dismissedRows) r['dedupe_key'] as String,
      };
      // Open tasks without an import key (typed manually, or imported before keys
      // existed) still block a keyed import with identical text.
      final openUnkeyedLines = <String>{};
      for (final r in existingRows) {
        final raw = r['raw_todo_line'] as String;
        final key = r['import_key'] as String?;
        seen.add(key ?? raw);
        if (key == null && r['completed'] == 0) openUnkeyedLines.add(raw);
      }

      var inserted = 0;
      final batch = txn.batch();
      for (final task in tasks) {
        if (task.importKey != null &&
            openUnkeyedLines.contains(task.rawTodoLine)) {
          continue;
        }
        if (!seen.add(task.dedupeKey)) continue;
        batch.insert(
          'tasks',
          _taskToRow(task),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        inserted++;
      }
      if (inserted > 0) {
        await batch.commit(noResult: true);
      }
      return inserted;
    });
  }

  @override
  Future<List<Task>> listOpenTasks() async {
    final rows = await _db.query(
      'tasks',
      where: 'completed = 0',
      orderBy: 'priority IS NULL, priority ASC, due_date IS NULL, due_date ASC',
    );
    return rows.map(_rowToTask).toList();
  }

  @override
  Future<void> markTaskCompleted(String taskId) async {
    final today = CivilDate.today().formatIso();
    await _db.transaction((txn) async {
      await txn.update(
        'tasks',
        {'completed': 1, 'completed_date': today},
        where: 'id = ?',
        whereArgs: [taskId],
      );
      await txn.delete(
        'scheduled_slots',
        where: 'task_id = ?',
        whereArgs: [taskId],
      );
    });
  }

  @override
  Future<void> deleteTask(String taskId) async {
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'tasks',
        columns: ['source', 'raw_todo_line', 'import_key'],
        where: 'id = ?',
        whereArgs: [taskId],
        limit: 1,
      );
      if (rows.isNotEmpty &&
          rows.first['source'] == TaskSource.gcal.wireValue) {
        await txn.insert(
          'dismissed_imports',
          {
            'dedupe_key':
                rows.first['import_key'] ?? rows.first['raw_todo_line'],
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await txn.delete(
        'tasks',
        where: 'id = ?',
        whereArgs: [taskId],
      );
    });
  }

  @override
  Future<List<ScheduledSlot>> listScheduledSlots() async {
    final rows = await _db.query(
      'scheduled_slots',
      orderBy: 'start_time ASC',
    );
    return rows.map(_rowToSlot).toList();
  }

  @override
  Future<void> replaceScheduledSlots(
    List<ScheduledSlot> slots, {
    CivilDateTime? keepEndedBefore,
  }) async {
    await _db.transaction((txn) async {
      if (keepEndedBefore == null) {
        await txn.delete('scheduled_slots');
      } else {
        // ISO-8601 civil timestamps sort lexicographically.
        await txn.delete(
          'scheduled_slots',
          where: 'end_time > ?',
          whereArgs: [keepEndedBefore.formatIso()],
        );
      }
      if (slots.isEmpty) return;

      final batch = txn.batch();
      for (final slot in slots) {
        batch.insert(
          'scheduled_slots',
          _slotToRow(slot),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  @override
  Future<void> applyGcalSlotUpdates(
    List<(String slotId, CivilDateTime start, CivilDateTime end)> updates,
  ) async {
    if (updates.isEmpty) return;
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final (slotId, start, end) in updates) {
        batch.update(
          'scheduled_slots',
          {
            'start_time': start.formatIso(),
            'end_time': end.formatIso(),
            'has_soft_warning': 0,
            'warning_reason': null,
          },
          where: 'id = ?',
          whereArgs: [slotId],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  static Map<String, Object?> _taskToRow(Task task) => {
        'id': task.id,
        'description': task.description,
        'priority': task.priority,
        'completed': task.completed ? 1 : 0,
        'created_date': task.createdDate.formatIso(),
        'completed_date': task.completedDate?.formatIso(),
        'due_date': task.dueDate?.formatIso(),
        'duration_minutes': task.durationMinutes,
        'is_splittable': task.isSplittable ? 1 : 0,
        'min_chunk_minutes': task.minChunkMinutes,
        'preferred_window_start': task.preferredWindow?.start.formatHhMm(),
        'preferred_window_end': task.preferredWindow?.end.formatHhMm(),
        'projects': jsonEncode(task.projects),
        'contexts': jsonEncode(task.contexts),
        'source': task.source.wireValue,
        'raw_todo_line': task.rawTodoLine,
        'import_key': task.importKey,
      };

  static Task _rowToTask(Map<String, Object?> row) {
    final winStart = row['preferred_window_start'] as String?;
    final winEnd = row['preferred_window_end'] as String?;
    final preferredWindow = (winStart != null && winEnd != null)
        ? TimeWindow(
            start: ClockTime.parseHhMm(winStart),
            end: ClockTime.parseHhMm(winEnd),
          )
        : null;

    final projects = _decodeTagList(row['projects'] as String?);
    final contexts = _decodeTagList(row['contexts'] as String?);

    return Task(
      id: row['id'] as String,
      description: row['description'] as String,
      priority: row['priority'] as String?,
      completed: (row['completed'] as int) != 0,
      createdDate: CivilDate.parseIso(row['created_date'] as String),
      completedDate: (row['completed_date'] as String?) != null
          ? CivilDate.parseIso(row['completed_date'] as String)
          : null,
      dueDate: (row['due_date'] as String?) != null
          ? CivilDate.parseIso(row['due_date'] as String)
          : null,
      durationMinutes: row['duration_minutes'] as int,
      isSplittable: (row['is_splittable'] as int) != 0,
      minChunkMinutes: row['min_chunk_minutes'] as int?,
      preferredWindow: preferredWindow,
      projects: projects,
      contexts: contexts,
      source: TaskSource.fromWire((row['source'] as String?) ?? 'gui'),
      rawTodoLine: row['raw_todo_line'] as String,
      importKey: row['import_key'] as String?,
    );
  }

  /// Tags are stored as a JSON array so values containing commas survive.
  /// Rows written before that used a comma-joined string, which is still read.
  static List<String> _decodeTagList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    if (raw.startsWith('[')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return List.unmodifiable(decoded.map((e) => e.toString()));
        }
      } on FormatException {
        // Fall back to the legacy format below.
      }
    }
    return List.unmodifiable(raw.split(','));
  }

  static Map<String, Object?> _slotToRow(ScheduledSlot slot) => {
        'id': slot.id,
        'task_id': slot.taskId,
        'start_time': slot.startTime.formatIso(),
        'end_time': slot.endTime.formatIso(),
        'chunk_index': slot.chunkIndex,
        'gcal_event_id': slot.gcalEventId,
        'has_soft_warning': slot.hasSoftWarning ? 1 : 0,
        'warning_reason': slot.warningReason,
      };

  static ScheduledSlot _rowToSlot(Map<String, Object?> row) {
    return ScheduledSlot(
      id: row['id'] as String,
      taskId: row['task_id'] as String,
      startTime: CivilDateTime.parseIso(row['start_time'] as String),
      endTime: CivilDateTime.parseIso(row['end_time'] as String),
      chunkIndex: row['chunk_index'] as int,
      gcalEventId: row['gcal_event_id'] as String?,
      hasSoftWarning: (row['has_soft_warning'] as int) != 0,
      warningReason: row['warning_reason'] as String?,
    );
  }
}
