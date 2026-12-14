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
      version: 3,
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
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2 && newVersion >= 2) {
          await _applyV2(db);
        }
        if (oldVersion < 3 && newVersion >= 3) {
          await _applyV3(db);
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
        columns: ['raw_todo_line'],
        where: 'completed = 0 OR source = ?',
        whereArgs: [TaskSource.gcal.wireValue],
      );
      final seen = <String>{
        for (final r in existingRows) r['raw_todo_line'] as String,
      };

      var inserted = 0;
      final batch = txn.batch();
      for (final task in tasks) {
        if (!seen.add(task.rawTodoLine)) continue;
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
    await _db.delete(
      'tasks',
      where: 'id = ?',
      whereArgs: [taskId],
    );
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
  Future<void> replaceScheduledSlots(List<ScheduledSlot> slots) async {
    await _db.transaction((txn) async {
      await txn.delete('scheduled_slots');
      if (slots.isEmpty) return;

      final batch = txn.batch();
      for (final slot in slots) {
        batch.insert('scheduled_slots', _slotToRow(slot));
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
        'projects': task.projects.join(','),
        'contexts': task.contexts.join(','),
        'source': task.source.wireValue,
        'raw_todo_line': task.rawTodoLine,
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

    final projectsRaw = (row['projects'] as String?) ?? '';
    final contextsRaw = (row['contexts'] as String?) ?? '';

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
      projects: projectsRaw.isEmpty
          ? const []
          : List.unmodifiable(projectsRaw.split(',')),
      contexts: contextsRaw.isEmpty
          ? const []
          : List.unmodifiable(contextsRaw.split(',')),
      source: TaskSource.fromWire((row['source'] as String?) ?? 'gui'),
      rawTodoLine: row['raw_todo_line'] as String,
    );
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
