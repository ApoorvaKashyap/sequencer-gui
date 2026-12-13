import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';

abstract interface class TaskStore {
  Future<void> insertTask(Task task);
  Future<int> insertNewImportedTasks(List<Task> tasks);
  Future<List<Task>> listOpenTasks();
  Future<void> markTaskCompleted(String taskId);
  Future<void> deleteTask(String taskId);
  Future<List<ScheduledSlot>> listScheduledSlots();
  Future<void> replaceScheduledSlots(List<ScheduledSlot> slots);
  Future<void> applyGcalSlotUpdates(
    List<(String slotId, CivilDateTime start, CivilDateTime end)> updates,
  );
  Future<AppConfig> loadConfig();
  Future<void> saveConfig(AppConfig config);
  Future<void> close();
}

class InMemoryTaskStore implements TaskStore {
  final List<Task> _tasks = [];
  List<ScheduledSlot> _slots = [];
  AppConfig _config = AppConfig.defaults();

  @override
  Future<void> insertTask(Task task) async {
    _tasks.removeWhere((t) => t.id == task.id);
    _tasks.add(task);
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
  }

  @override
  Future<void> deleteTask(String taskId) async {
    _tasks.removeWhere((t) => t.id == taskId);
    _slots.removeWhere((s) => s.taskId == taskId);
  }

  @override
  Future<List<ScheduledSlot>> listScheduledSlots() async => List.of(_slots);

  @override
  Future<void> replaceScheduledSlots(List<ScheduledSlot> slots) async {
    _slots = List.of(slots);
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
  }

  @override
  Future<AppConfig> loadConfig() async => _config;

  @override
  Future<void> saveConfig(AppConfig config) async {
    config.validate();
    _config = config;
  }

  @override
  Future<void> close() async {}
}
