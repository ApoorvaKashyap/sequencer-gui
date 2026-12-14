import 'dart:convert';

import 'package:web/web.dart' as web;

import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';
import 'task_store.dart';

const String _tasksKey = 'sequencer.tasks.v1';
const String _slotsKey = 'sequencer.slots.v1';
const String _configKey = 'sequencer.config.v1';
const String _dismissedImportsKey = 'sequencer.dismissed_imports.v1';

class DatabaseService {
  static Future<TaskStore> connect({bool inMemory = false}) async {
    if (inMemory) {
      return InMemoryTaskStore();
    }
    return WebTaskStore.load();
  }
}

class WebTaskStore implements TaskStore {
  final InMemoryTaskStore _inner;

  WebTaskStore._(this._inner);

  factory WebTaskStore.load() {
    return WebTaskStore._(InMemoryTaskStore(
      tasks: _readTasks(),
      slots: _readSlots(),
      config: _readConfig(),
      dismissedImports: _readDismissedImports(),
    ));
  }

  static List<String> _readDismissedImports() {
    final raw = _getItem(_dismissedImportsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.whereType<String>().toList();
    } catch (_) {
      // Fall through to backup below.
    }
    _backupCorrupt(_dismissedImportsKey, raw);
    return [];
  }

  void _persistDismissedImports() {
    web.window.localStorage.setItem(
      _dismissedImportsKey,
      jsonEncode(_inner.rawDismissedImports.toList()),
    );
  }

  static String? _getItem(String key) {
    try {
      return web.window.localStorage.getItem(key);
    } catch (_) {
      return null;
    }
  }

  /// Preserves an unreadable stored value under a timestamped backup key before
  /// the next write overwrites it, so a bad record never silently destroys data.
  static void _backupCorrupt(String key, String raw) {
    try {
      final stamp = DateTime.now().toUtc().toIso8601String();
      web.window.localStorage.setItem('$key.corrupt.$stamp', raw);
    } catch (_) {
      // Best effort: quota may be exhausted.
    }
  }

  static List<T> _readList<T>(
    String key,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    final raw = _getItem(key);
    if (raw == null || raw.isEmpty) return [];
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      _backupCorrupt(key, raw);
      return [];
    }
    if (decoded is! List) {
      _backupCorrupt(key, raw);
      return [];
    }
    final out = <T>[];
    var skipped = false;
    for (final item in decoded) {
      if (item is! Map<String, dynamic>) {
        skipped = true;
        continue;
      }
      try {
        out.add(fromJson(item));
      } catch (_) {
        skipped = true;
      }
    }
    if (skipped) _backupCorrupt(key, raw);
    return out;
  }

  static List<Task> _readTasks() => _readList(_tasksKey, Task.fromJson);

  static List<ScheduledSlot> _readSlots() =>
      _readList(_slotsKey, ScheduledSlot.fromJson);

  static AppConfig _readConfig() {
    final raw = _getItem(_configKey);
    if (raw == null || raw.isEmpty) return AppConfig.defaults();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return AppConfig.fromJson(decoded);
    } catch (_) {
      // Fall through to backup below.
    }
    _backupCorrupt(_configKey, raw);
    return AppConfig.defaults();
  }

  void _persistTasks() {
    web.window.localStorage.setItem(
      _tasksKey,
      jsonEncode(_inner.rawTasks.map((t) => t.toJson()).toList()),
    );
  }

  void _persistSlots() {
    web.window.localStorage.setItem(
      _slotsKey,
      jsonEncode(_inner.rawSlots.map((s) => s.toJson()).toList()),
    );
  }

  void _persistConfig(AppConfig config) {
    web.window.localStorage.setItem(
      _configKey,
      jsonEncode(config.toJson()),
    );
  }

  @override
  Future<void> insertTask(Task task) async {
    await _inner.insertTask(task);
    _persistTasks();
  }

  @override
  Future<int> insertNewImportedTasks(List<Task> tasks) async {
    final count = await _inner.insertNewImportedTasks(tasks);
    if (count > 0) _persistTasks();
    return count;
  }

  @override
  Future<List<Task>> listOpenTasks() => _inner.listOpenTasks();

  @override
  Future<void> markTaskCompleted(String taskId) async {
    await _inner.markTaskCompleted(taskId);
    _persistTasks();
    _persistSlots();
  }

  @override
  Future<void> deleteTask(String taskId) async {
    await _inner.deleteTask(taskId);
    _persistTasks();
    _persistSlots();
    _persistDismissedImports();
  }

  @override
  Future<List<ScheduledSlot>> listScheduledSlots() =>
      _inner.listScheduledSlots();

  @override
  Future<void> replaceScheduledSlots(
    List<ScheduledSlot> slots, {
    CivilDateTime? keepEndedBefore,
  }) async {
    await _inner.replaceScheduledSlots(
      slots,
      keepEndedBefore: keepEndedBefore,
    );
    _persistSlots();
  }

  @override
  Future<void> applyGcalSlotUpdates(
    List<(String, CivilDateTime, CivilDateTime)> updates,
  ) async {
    if (updates.isEmpty) return;
    await _inner.applyGcalSlotUpdates(updates);
    _persistSlots();
  }

  @override
  Future<AppConfig> loadConfig() => _inner.loadConfig();

  @override
  Future<void> saveConfig(AppConfig config) async {
    await _inner.saveConfig(config);
    _persistConfig(config);
  }

  @override
  Future<void> close() => _inner.close();
}
