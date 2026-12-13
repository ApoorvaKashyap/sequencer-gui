import 'package:http/http.dart' as http;

import '../models/calendar_models.dart';
import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';

class CalendarSyncException implements Exception {
  final String message;
  const CalendarSyncException(this.message);

  @override
  String toString() => message;
}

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

class GoogleCalendarService {
  final GoogleCalendarConfig config;

  GoogleCalendarService(
    this.config, {
    http.Client? httpClient,
    String apiBase = '',
    String tokenUrl = '',
    String? storageDirOverride,
  });

  void dispose() {}

  Future<bool> hasStoredToken() async => false;

  Future<bool> hasClientCredentials() async => false;

  Future<String?> getClientIdPreview() async => null;

  Future<void> saveClientCredentials({
    required String clientId,
    required String clientSecret,
  }) async {
    throw const CalendarSyncException(
      'Google Calendar credentials are only supported on native desktop/mobile builds.',
    );
  }

  Future<void> clearToken() async {}

  static (String clientId, String clientSecret) parseCredentialsJson(
    String rawJson,
  ) {
    throw const CalendarSyncException(
      'Google Calendar credentials are only supported on native desktop/mobile builds.',
    );
  }

  Future<void> authenticateInteractive({
    void Function(Uri authUri)? onAuthUrlReady,
  }) async {
    throw const CalendarSyncException(
      'Google Calendar loopback OAuth2 is only supported on native desktop/mobile builds.',
    );
  }

  Future<CalendarSyncState> pullCalendarState({int horizonDays = 14}) async {
    throw const CalendarSyncException(
      'Google Calendar sync is only supported on native desktop/mobile builds.',
    );
  }

  Future<List<ScheduledSlot>> pushSchedule({
    required List<Task> tasks,
    required List<ScheduledSlot> slots,
    required Map<String, OwnedGcalEvent> existingOwned,
  }) async {
    throw const CalendarSyncException(
      'Google Calendar sync is only supported on native desktop/mobile builds.',
    );
  }

  Future<void> deleteEvents(List<String> eventIds) async {}

  static void classifyEvent({
    required GoogleCalendarConfig config,
    required bool isTargetCalendar,
    bool includeNonOwned = true,
    required Map<String, dynamic> eventJson,
    required List<ProtectedBlock> protectedBlocks,
    required List<Task> importedTasks,
    required Map<String, OwnedGcalEvent> ownedEvents,
  }) {}
}

