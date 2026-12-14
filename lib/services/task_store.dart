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
  /// Replaces scheduled slots with [slots]. When [keepEndedBefore] is given,
  /// existing slots that ended at or before it are kept as history.
  Future<void> replaceScheduledSlots(
    List<ScheduledSlot> slots, {
    CivilDateTime? keepEndedBefore,
  });
  Future<void> applyGcalSlotUpdates(
    List<(String slotId, CivilDateTime start, CivilDateTime end)> updates,
  );
  Future<AppConfig> loadConfig();
  Future<void> saveConfig(AppConfig config);
  Future<void> close();
}

int compareOpenTasks(Task a, Task b) {
  final aNoPrio = a.priority == null;
  final bNoPrio = b.priority == null;
  if (aNoPrio != bNoPrio) return aNoPrio ? 1 : -1;
  if (a.priority != null && b.priority != null) {
    final pc = a.priority!.compareTo(b.priority!);
    if (pc != 0) return pc;
  }
  final aNoDue = a.dueDate == null;
  final bNoDue = b.dueDate == null;
  if (aNoDue != bNoDue) return aNoDue ? 1 : -1;
  if (a.dueDate != null && b.dueDate != null) {
    final dc = a.dueDate!.compareTo(b.dueDate!);
    if (dc != 0) return dc;
  }
  return 0;
}

class InMemoryTaskStore implements TaskStore {
  final List<Task> _tasks;
  List<ScheduledSlot> _slots;
  AppConfig _config;
  final Set<String> _dismissedImports;

  InMemoryTaskStore({
    List<Task>? tasks,
    List<ScheduledSlot>? slots,
    AppConfig? config,
    Iterable<String>? dismissedImports,
  })  : _tasks = List<Task>.from(tasks ?? const []),
        _slots = List<ScheduledSlot>.from(slots ?? const []),
        _config = config ?? AppConfig.defaults(),
        _dismissedImports = {...?dismissedImports};

  List<Task> get rawTasks => List.unmodifiable(_tasks);
  List<ScheduledSlot> get rawSlots => List.unmodifiable(_slots);

  /// Dedupe keys of GCal-imported tasks the user deleted.
  Set<String> get rawDismissedImports => Set.unmodifiable(_dismissedImports);

  @override
  Future<void> insertTask(Task task) async {
    _tasks.removeWhere((t) => t.id == task.id);
    _tasks.add(task);
  }

  @override
  Future<int> insertNewImportedTasks(List<Task> tasks) async {
    var count = 0;
    final existing = _tasks
        .where((t) => !t.completed || t.source == TaskSource.gcal)
        .map((t) => t.dedupeKey)
        .toSet()
      ..addAll(_dismissedImports);
    final openUnkeyedLines = {
      for (final t in _tasks)
        if (!t.completed && t.importKey == null) t.rawTodoLine,
    };
    for (final t in tasks) {
      if (t.importKey != null && openUnkeyedLines.contains(t.rawTodoLine)) {
        continue;
      }
      if (existing.add(t.dedupeKey)) {
        _tasks.add(t);
        count++;
      }
    }
    return count;
  }

  @override
  Future<List<Task>> listOpenTasks() async {
    final open = _tasks.where((t) => !t.completed).toList();
    open.sort(compareOpenTasks);
    return open;
  }

  @override
  Future<void> markTaskCompleted(String taskId) async {
    final idx = _tasks.indexWhere((t) => t.id == taskId);
    if (idx != -1) {
      _tasks[idx] = _tasks[idx].copyWith(
        completed: true,
        completedDate: CivilDate.today(),
      );
    }
    _slots.removeWhere((s) => s.taskId == taskId);
  }

  @override
  Future<void> deleteTask(String taskId) async {
    for (final t in _tasks) {
      if (t.id == taskId && t.source == TaskSource.gcal) {
        _dismissedImports.add(t.dedupeKey);
      }
    }
    _tasks.removeWhere((t) => t.id == taskId);
    _slots.removeWhere((s) => s.taskId == taskId);
  }

  @override
  Future<List<ScheduledSlot>> listScheduledSlots() async {
    final sorted = List<ScheduledSlot>.from(_slots)
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
    return sorted;
  }

  @override
  Future<void> replaceScheduledSlots(
    List<ScheduledSlot> slots, {
    CivilDateTime? keepEndedBefore,
  }) async {
    final newIds = {for (final s in slots) s.id};
    _slots = [
      if (keepEndedBefore != null)
        for (final s in _slots)
          if (s.endTime <= keepEndedBefore && !newIds.contains(s.id)) s,
      ...slots,
    ];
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
