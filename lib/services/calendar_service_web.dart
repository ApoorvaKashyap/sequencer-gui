import 'package:http/http.dart' as http;

import '../models/calendar_models.dart';
import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';
import 'google_account_auth.dart';

export '../models/calendar_models.dart'
    show CalendarSyncException, detectGcalConflicts;

class GoogleCalendarService {
  final GoogleCalendarConfig config;

  GoogleCalendarService(
    this.config, {
    http.Client? httpClient,
    String apiBase = '',
    String tokenUrl = '',
    String? storageDirOverride,
    GoogleAccountAuth? accountAuth,
  });

  static bool get usesAccountSignIn => false;

  bool get accountSignInConfigured => false;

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

  Future<CalendarSyncState> pullCalendarState({
    int horizonDays = defaultPlanningHorizonDays,
  }) async {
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

  Future<void> restoreEventTimes(
    List<(String eventId, CivilDateTime start, CivilDateTime end)> updates,
  ) async {
    throw const CalendarSyncException(
      'Google Calendar sync is only supported on native desktop/mobile builds.',
    );
  }

  static void classifyEvent({
    required GoogleCalendarConfig config,
    required bool isTargetCalendar,
    bool includeNonOwned = true,
    required Map<String, dynamic> eventJson,
    required List<ProtectedBlock> protectedBlocks,
    required List<Task> importedTasks,
    required Map<String, OwnedGcalEvent> ownedEvents,
    Map<String, OwnedGcalEvent>? importedEvents,
  }) {}

  Future<void> adoptImportedEvent({
    required String eventId,
    required String taskId,
  }) async {
    throw const CalendarSyncException(
      'Google Calendar sync is only supported on native desktop/mobile builds.',
    );
  }
}

