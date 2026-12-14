import 'dart:convert';

import 'package:web/web.dart' as web;

import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';
import 'task_store.dart';

const String _tasksKey = 'sequencer.tasks.v1';
const String _slotsKey = 'sequencer.slots.v1';
const String _configKey = 'sequencer.config.v1';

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
    ));
  }

  static List<Task> _readTasks() {
    try {
      final raw = web.window.localStorage.getItem(_tasksKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(Task.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static List<ScheduledSlot> _readSlots() {
    try {
      final raw = web.window.localStorage.getItem(_slotsKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ScheduledSlot.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static AppConfig _readConfig() {
    try {
      final raw = web.window.localStorage.getItem(_configKey);
      if (raw == null || raw.isEmpty) return AppConfig.defaults();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return AppConfig.defaults();
      return AppConfig.fromJson(decoded);
    } catch (_) {
      return AppConfig.defaults();
    }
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
  }

  @override
  Future<List<ScheduledSlot>> listScheduledSlots() =>
      _inner.listScheduledSlots();

  @override
  Future<void> replaceScheduledSlots(List<ScheduledSlot> slots) async {
    await _inner.replaceScheduledSlots(slots);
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
