import 'schedule.dart';
import 'task.dart';

class CalendarSyncException implements Exception {
  final String message;
  const CalendarSyncException(this.message);

  @override
  String toString() => message;
}

/// Detects Sequencer-owned events moved in Google Calendar relative to local [localSlots].
List<CalendarConflict> detectGcalConflicts({
  required List<Task> tasks,
  required List<ScheduledSlot> localSlots,
  required Map<String, OwnedGcalEvent> ownedEvents,
}) {
  final taskMap = <String, String>{
    for (final t in tasks) t.id: t.description,
  };
  final conflicts = <CalendarConflict>[];

  for (final slot in localSlots) {
    final evId = slot.gcalEventId;
    if (evId == null) continue;
    final ev = ownedEvents[evId];
    if (ev == null) continue;
    if (ev.startTime != slot.startTime || ev.endTime != slot.endTime) {
      conflicts.add(CalendarConflict(
        slotId: slot.id,
        eventId: evId,
        taskDescription: taskMap[slot.taskId] ?? '(unknown task)',
        localStart: slot.startTime,
        localEnd: slot.endTime,
        gcalStart: ev.startTime,
        gcalEnd: ev.endTime,
      ));
    }
  }
  return conflicts;
}

class OwnedGcalEvent {
  final String eventId;
  final String? taskId;
  final CivilDateTime startTime;
  final CivilDateTime endTime;

  /// Current event title/description in GCal (null when not known).
  final String? summary;
  final String? description;

  const OwnedGcalEvent({
    required this.eventId,
    this.taskId,
    required this.startTime,
    required this.endTime,
    this.summary,
    this.description,
  });
}

class CalendarSyncState {
  final List<ProtectedBlock> protectedBlocks;
  final List<Task> importedTasks;
  final Map<String, OwnedGcalEvent> ownedEvents;

  /// Source events of [importedTasks] (by event id, `taskId` unset) that have
  /// not yet been adopted as Sequencer-owned events.
  final Map<String, OwnedGcalEvent> importedEvents;

  const CalendarSyncState({
    this.protectedBlocks = const [],
    this.importedTasks = const [],
    this.ownedEvents = const {},
    this.importedEvents = const {},
  });

  CalendarSyncState copyWith({
    Map<String, OwnedGcalEvent>? ownedEvents,
    Map<String, OwnedGcalEvent>? importedEvents,
  }) {
    return CalendarSyncState(
      protectedBlocks: protectedBlocks,
      importedTasks: importedTasks,
      ownedEvents: ownedEvents ?? this.ownedEvents,
      importedEvents: importedEvents ?? this.importedEvents,
    );
  }
}

class CalendarConflict {
  final String slotId;
  final String eventId;
  final String taskDescription;
  final CivilDateTime localStart;
  final CivilDateTime localEnd;
  final CivilDateTime gcalStart;
  final CivilDateTime gcalEnd;

  const CalendarConflict({
    required this.slotId,
    required this.eventId,
    required this.taskDescription,
    required this.localStart,
    required this.localEnd,
    required this.gcalStart,
    required this.gcalEnd,
  });
}

