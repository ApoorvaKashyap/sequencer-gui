import 'schedule.dart';
import 'task.dart';

class OwnedGcalEvent {
  final String eventId;
  final String? taskId;
  final CivilDateTime startTime;
  final CivilDateTime endTime;

  const OwnedGcalEvent({
    required this.eventId,
    this.taskId,
    required this.startTime,
    required this.endTime,
  });
}

class CalendarSyncState {
  final List<ProtectedBlock> protectedBlocks;
  final List<Task> importedTasks;
  final Map<String, OwnedGcalEvent> ownedEvents;

  const CalendarSyncState({
    this.protectedBlocks = const [],
    this.importedTasks = const [],
    this.ownedEvents = const {},
  });
}

class CalendarConflict {
  final String slotId;
  final String taskDescription;
  final CivilDateTime localStart;
  final CivilDateTime localEnd;
  final CivilDateTime gcalStart;
  final CivilDateTime gcalEnd;

  const CalendarConflict({
    required this.slotId,
    required this.taskDescription,
    required this.localStart,
    required this.localEnd,
    required this.gcalStart,
    required this.gcalEnd,
  });
}

