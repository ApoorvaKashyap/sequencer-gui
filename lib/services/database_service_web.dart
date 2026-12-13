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
  final List<Task> _tasks;
  List<ScheduledSlot> _slots;
  AppConfig _config;

  WebTaskStore._(this._tasks, this._slots, this._config);

  factory WebTaskStore.load() {
    final tasks = _readTasks();
    final slots = _readSlots();
    final config = _readConfig();
    return WebTaskStore._(tasks, slots, config);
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
    try {
      web.window.localStorage.setItem(
        _tasksKey,
        jsonEncode(_tasks.map((t) => t.toJson()).toList()),
      );
    } catch (_) {}
  }

  void _persistSlots() {
    try {
      web.window.localStorage.setItem(
        _slotsKey,
        jsonEncode(_slots.map((s) => s.toJson()).toList()),
      );
    } catch (_) {}
  }

  void _persistConfig() {
    try {
      web.window.localStorage.setItem(
        _configKey,
        jsonEncode(_config.toJson()),
      );
    } catch (_) {}
  }

  @override
  Future<void> insertTask(Task task) async {
    _tasks.removeWhere((t) => t.id == task.id);
    _tasks.add(task);
    _persistTasks();
  }

  @override
  Future<int> insertNewImportedTasks(List<Task> tasks) async {
    var count = 0;
    final existing =
        _tasks.where((t) => !t.completed).map((t) => t.rawTodoLine).toSet();
    for (final t in tasks) {
      if (existing.add(t.rawTodoLine)) {
        _tasks.add(t);
        count++;
      }
    }
    if (count > 0) _persistTasks();
    return count;
  }

  @override
  Future<List<Task>> listOpenTasks() async =>
      _tasks.where((t) => !t.completed).toList();

  @override
  Future<void> markTaskCompleted(String taskId) async {
    final idx = _tasks.indexWhere((t) => t.id == taskId);
    if (idx != -1) {
      _tasks[idx] = _tasks[idx].copyWith(completed: true);
    }
    _slots.removeWhere((s) => s.taskId == taskId);
    _persistTasks();
    _persistSlots();
  }

  @override
  Future<void> deleteTask(String taskId) async {
    _tasks.removeWhere((t) => t.id == taskId);
    _slots.removeWhere((s) => s.taskId == taskId);
    _persistTasks();
    _persistSlots();
  }

  @override
  Future<List<ScheduledSlot>> listScheduledSlots() async => List.of(_slots);

  @override
  Future<void> replaceScheduledSlots(List<ScheduledSlot> slots) async {
    _slots = List.of(slots);
    _persistSlots();
  }

  @override
  Future<void> applyGcalSlotUpdates(
    List<(String, CivilDateTime, CivilDateTime)> updates,
  ) async {
    if (updates.isEmpty) return;
    final byId = {for (final (id, start, end) in updates) id: (start, end)};
    _slots = [
      for (final slot in _slots)
        if (byId[slot.id] case final updated?)
          ScheduledSlot(
            id: slot.id,
            taskId: slot.taskId,
            startTime: updated.$1,
            endTime: updated.$2,
            chunkIndex: slot.chunkIndex,
            gcalEventId: slot.gcalEventId,
            hasSoftWarning: false,
          )
        else
          slot,
    ];
    _persistSlots();
  }

  @override
  Future<AppConfig> loadConfig() async => _config;

  @override
  Future<void> saveConfig(AppConfig config) async {
    config.validate();
    _config = config;
    _persistConfig();
  }

  @override
  Future<void> close() async {}
}
