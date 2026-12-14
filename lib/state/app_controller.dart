import 'package:flutter/foundation.dart';

import '../models/calendar_models.dart';
import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';
import '../services/calendar_service.dart';
import '../services/database_service.dart';
import '../services/scheduler_service.dart';

enum AppTab { week, tasks, settings, preview }

class AppController extends ChangeNotifier {
  TaskStore? _db;
  GoogleCalendarService? _gcalService;

  late AppConfig _config;

  AppTab _activeTab = AppTab.week;
  bool _initialized = false;
  bool _isBusy = false;
  bool _isAuthenticating = false;
  String? _initError;
  String _statusMessage = 'Initializing...';

  List<Task> _tasks = const [];
  List<ScheduledSlot> _slots = const [];
  CalendarSyncState _gcalState = const CalendarSyncState();
  List<CalendarConflict> _pendingConflicts = const [];

  ScheduleProposal? _proposal;
  final Set<String> _deferredTaskIds = {};

  CivilDate _weekStartDate = CivilDate.today();
  int _selectedDayOffset = 0;

  bool _hasOAuthCredentials = false;
  bool _hasOAuthToken = false;
  String? _clientIdPreview;
  bool _usingStoreOverride = false;
  bool _disposed = false;

  AppController() : _config = AppConfig.defaults();

  bool get initialized => _initialized;
  bool get isBusy => _isBusy;
  bool get isAuthenticating => _isAuthenticating;
  String? get initError => _initError;
  String get statusMessage => _statusMessage;
  AppTab get activeTab => _activeTab;
  AppConfig get config => _config;
  List<Task> get tasks => _tasks;
  List<ScheduledSlot> get slots => _slots;
  CalendarSyncState get gcalState => _gcalState;
  List<CalendarConflict> get pendingConflicts => _pendingConflicts;
  ScheduleProposal? get proposal => _proposal;
  Set<String> get deferredTaskIds => Set.unmodifiable(_deferredTaskIds);
  CivilDate get weekStartDate => _weekStartDate;
  int get selectedDayOffset => _selectedDayOffset;
  bool get hasOAuthCredentials => _hasOAuthCredentials;
  bool get hasOAuthToken => _hasOAuthToken;
  String? get clientIdPreview => _clientIdPreview;
  bool get supportsGoogleCalendar => !kIsWeb;

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  void setActiveTab(AppTab tab) {
    if (_activeTab != tab) {
      _activeTab = tab;
      notifyListeners();
    }
  }

  void shiftWeekDays(int deltaDays) {
    _weekStartDate = _weekStartDate.addDays(deltaDays);
    notifyListeners();
  }

  void setSelectedDayOffset(int offset) {
    _selectedDayOffset = offset.clamp(0, 6);
    notifyListeners();
  }

  void jumpToToday() {
    _weekStartDate = CivilDate.today();
    _selectedDayOffset = 0;
    _statusMessage = 'Jumped to today.';
    notifyListeners();
  }

  Future<void> initialize({TaskStore? storeOverride}) async {
    if (_isBusy || _disposed) return;
    _isBusy = true;
    _initialized = false;
    _initError = null;
    _proposal = null;
    _deferredTaskIds.clear();
    _pendingConflicts = const [];
    _statusMessage = 'Initializing...';
    notifyListeners();
    try {
      await _db?.close();
      _db = null;

      _usingStoreOverride = storeOverride != null;
      _db = storeOverride ?? await DatabaseService.connect();
      _config = await _db!.loadConfig();
      if (!_usingStoreOverride && supportsGoogleCalendar) {
        await refreshAuthStatus();
      }
      if (_disposed) return;
      _rebuildGcalService();
      await _refreshDataInternal();
      if (_disposed) return;
      _initialized = true;
      _statusMessage = 'Ready.';
      notifyListeners();

      if (_config.googleCalendar.enabled && supportsGoogleCalendar) {
        await _syncGoogleCalendarInternal();
      }
    } catch (e) {
      _initError = e.toString();
      _statusMessage = 'Initialization error: $e';
      notifyListeners();
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void _rebuildGcalService() {
    _gcalService?.dispose();
    _gcalService = (_config.googleCalendar.enabled && supportsGoogleCalendar)
        ? GoogleCalendarService(_config.googleCalendar)
        : null;
  }

  Future<void> _refreshDataInternal() async {
    final db = _db;
    if (db == null || _disposed) return;
    _tasks = await db.listOpenTasks();
    _slots = await db.listScheduledSlots();
    notifyListeners();
  }

  Future<void> refreshData() async {
    if (_isBusy || _disposed) return;
    final db = _db;
    if (db == null) return;
    _isBusy = true;
    notifyListeners();
    try {
      await _refreshDataInternal();
      if (_proposal != null) {
        final openIds = _tasks.map((t) => t.id).toSet();
        _deferredTaskIds.removeWhere((id) => !openIds.contains(id));
        if (_tasks.isEmpty) {
          _proposal = null;
        } else {
          await _rebuildProposalInternal(navigateToPreview: false);
        }
      }
      _statusMessage = 'Reloaded tasks and schedule.';
    } catch (e) {
      _statusMessage = 'Failed to reload data: $e';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<Task?> addTaskFromLine(String rawLine) async {
    if (_isBusy || _disposed || _db == null) return null;
    final task = Task.parseTodoLine(
      rawLine,
      TaskSource.gui,
      allowCompleted: false,
    );
    return addTask(task);
  }

  Future<Task?> addTask(Task task) async {
    if (_isBusy || _disposed) return null;
    final db = _db;
    if (db == null) return null;
    _isBusy = true;
    notifyListeners();
    try {
      await db.insertTask(task);
      await _refreshDataInternal();
      if (_proposal != null) {
        await _rebuildProposalInternal(navigateToPreview: false);
        _statusMessage =
            "Queued '${task.description}'. Updated proposal in Reshuffle.";
      } else {
        _statusMessage = "Queued '${task.description}'.";
      }
      return task;
    } catch (e) {
      _statusMessage = 'Failed to add task: $e';
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> completeTask(Task task) async {
    if (_isBusy || _disposed) return;
    final db = _db;
    if (db == null) return;
    _isBusy = true;
    notifyListeners();
    try {
      final eventIds = _collectTaskGcalEventIds(task.id);
      await db.markTaskCompleted(task.id);
      _deferredTaskIds.remove(task.id);
      final gcalErr = await _deleteTaskEventsFromGcal(eventIds);
      await _finishTaskRemoval('Completed', task.description, gcalErr);
    } catch (e) {
      _statusMessage = 'Failed to complete task: $e';
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> deleteTask(Task task) async {
    if (_isBusy || _disposed) return;
    final db = _db;
    if (db == null) return;
    _isBusy = true;
    notifyListeners();
    try {
      final eventIds = _collectTaskGcalEventIds(task.id);
      await db.deleteTask(task.id);
      _deferredTaskIds.remove(task.id);
      final gcalErr = await _deleteTaskEventsFromGcal(eventIds);
      await _finishTaskRemoval('Deleted', task.description, gcalErr);
    } catch (e) {
      _statusMessage = 'Failed to delete task: $e';
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  List<String> _collectTaskGcalEventIds(String taskId) {
    final ids = <String>{};
    for (final slot in _slots) {
      if (slot.taskId == taskId && slot.gcalEventId != null) {
        ids.add(slot.gcalEventId!);
      }
    }
    for (final entry in _gcalState.ownedEvents.entries) {
      if (entry.value.taskId == taskId) {
        ids.add(entry.key);
      }
    }
    return ids.toList();
  }

  Future<String?> _deleteTaskEventsFromGcal(List<String> eventIds) async {
    if (!_config.googleCalendar.enabled ||
        !supportsGoogleCalendar ||
        eventIds.isEmpty) {
      return null;
    }
    final gcal = _gcalService ?? GoogleCalendarService(_config.googleCalendar);
    _gcalService = gcal;
    try {
      await gcal.deleteEvents(eventIds);
      final updatedOwned = Map<String, OwnedGcalEvent>.from(_gcalState.ownedEvents)
        ..removeWhere((key, _) => eventIds.contains(key));
      _gcalState = CalendarSyncState(
        protectedBlocks: _gcalState.protectedBlocks,
        importedTasks: _gcalState.importedTasks,
        ownedEvents: updatedOwned,
      );
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<void> _finishTaskRemoval(
    String verb,
    String description,
    String? gcalErr,
  ) async {
    await _refreshDataInternal();
    if (_tasks.isEmpty) {
      _proposal = null;
      _statusMessage = gcalErr == null
          ? "$verb '$description'."
          : "$verb '$description' locally, but GCal cleanup failed: $gcalErr";
      notifyListeners();
    } else {
      await _rebuildProposalInternal(navigateToPreview: false);
      _statusMessage = gcalErr == null
          ? "$verb '$description'. Updated proposal ready in Reshuffle."
          : "$verb '$description' locally (GCal cleanup failed: $gcalErr). Review Reshuffle.";
      notifyListeners();
    }
  }

  Future<void> generateProposal() async {
    if (_isBusy || _disposed) return;
    _isBusy = true;
    notifyListeners();
    try {
      await _refreshDataInternal();
      _deferredTaskIds.clear();
      await _rebuildProposalInternal(navigateToPreview: true);
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> _rebuildProposalInternal({
    required bool navigateToPreview,
  }) async {
    try {
      final activeTasks = _tasks
          .where((t) => !_deferredTaskIds.contains(t.id))
          .toList(growable: false);
      final cfg = _config;
      final existingSlots = List<ScheduledSlot>.from(_slots);
      final protectedBlocks =
          List<ProtectedBlock>.from(_gcalState.protectedBlocks);
      final now = CivilDateTime.nowLocal();

      // Run scheduling computation in a background isolate on native (or inline on web).
      final proposal = await compute(
        _runScheduleProposal,
        _ScheduleRequest(
          config: cfg,
          tasks: activeTasks,
          existingSlots: existingSlots,
          protectedBlocks: protectedBlocks,
          now: now,
        ),
      );

      final allDiffs = List<ScheduleDiff>.from(proposal.diffs);
      for (final task in _tasks) {
        if (_deferredTaskIds.contains(task.id)) {
          final oldSlots =
              _slots.where((s) => s.taskId == task.id).toList();
          allDiffs.add(ScheduleDiff(
            taskId: task.id,
            taskDescription: task.description,
            kind: DiffKind.deferred,
            oldSummary: oldSlots.isNotEmpty
                ? SchedulerService.formatSlotsSummary(oldSlots)
                : null,
            reason: 'Manually deferred by user in Reshuffle Preview',
          ));
        }
      }

      _proposal = ScheduleProposal(
        slots: proposal.slots,
        diffs: allDiffs,
        warnings: proposal.warnings,
      );
      if (navigateToPreview) {
        _activeTab = AppTab.preview;
      }
      _statusMessage =
          'Proposed ${allDiffs.length} change(s), ${proposal.warnings.length} warning(s).';
    } catch (e) {
      _statusMessage = 'Scheduling failed: $e';
    }
  }

  Future<void> deferTaskInProposal(String taskId) async {
    if (_isBusy || _disposed) return;
    _isBusy = true;
    notifyListeners();
    try {
      _deferredTaskIds.add(taskId);
      await _rebuildProposalInternal(navigateToPreview: true);
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> undoDeferrals() async {
    if (_isBusy || _disposed || _deferredTaskIds.isEmpty) return;
    _isBusy = true;
    notifyListeners();
    try {
      _deferredTaskIds.clear();
      await _rebuildProposalInternal(navigateToPreview: true);
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void discardProposal() {
    if (_isBusy) return;
    _proposal = null;
    _deferredTaskIds.clear();
    _activeTab = AppTab.week;
    _statusMessage = 'Discarded proposed schedule.';
    notifyListeners();
  }

  Future<void> applyProposal() async {
    if (_isBusy || _disposed) return;
    final proposal = _proposal;
    final db = _db;
    if (proposal == null || db == null) {
      _statusMessage = 'No pending proposal.';
      notifyListeners();
      return;
    }

    _isBusy = true;
    notifyListeners();

    String? pushErr;
    var finalSlots = proposal.slots;
    try {
      if (_config.googleCalendar.enabled && supportsGoogleCalendar) {
        final gcal =
            _gcalService ?? GoogleCalendarService(_config.googleCalendar);
        _gcalService = gcal;
        try {
          final freshState = await gcal.pullCalendarState(
            horizonDays: defaultPlanningHorizonDays,
          );
          await db.insertNewImportedTasks(freshState.importedTasks);
          _gcalState = freshState;
          finalSlots = await gcal.pushSchedule(
            tasks: _tasks,
            slots: proposal.slots,
            existingOwned: freshState.ownedEvents,
          );
        } catch (e) {
          pushErr = e.toString();
          finalSlots = _preserveMatchingGcalIds(_slots, proposal.slots);
        }
      }

      _proposal = null;
      _deferredTaskIds.clear();
      await db.replaceScheduledSlots(finalSlots);
      await _refreshDataInternal();
      _activeTab = AppTab.week;

      if (pushErr != null) {
        _statusMessage = 'Saved locally, but GCal push failed: $pushErr';
      } else if (_config.googleCalendar.enabled && supportsGoogleCalendar) {
        final syncErr = await _syncGoogleCalendarInternal();
        if (syncErr != null) {
          _statusMessage =
              'Schedule applied and pushed, but GCal refresh failed: $syncErr';
        } else if (_pendingConflicts.isEmpty) {
          _statusMessage =
              'Schedule applied and synced to Google Calendar.';
        }
      } else {
        _statusMessage = 'Schedule applied.';
      }
    } catch (e) {
      _statusMessage = 'Failed to apply schedule: $e';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  static List<ScheduledSlot> _preserveMatchingGcalIds(
    List<ScheduledSlot> previousSlots,
    List<ScheduledSlot> newSlots,
  ) {
    final prevByKey = <(String, CivilDateTime, CivilDateTime), String>{};
    for (final s in previousSlots) {
      if (s.gcalEventId != null) {
        prevByKey[(s.taskId, s.startTime, s.endTime)] = s.gcalEventId!;
      }
    }
    return [
      for (final s in newSlots)
        if (s.gcalEventId == null)
          if (prevByKey[(s.taskId, s.startTime, s.endTime)] case final id?)
            s.copyWith(gcalEventId: id)
          else
            s
        else
          s,
    ];
  }

  Future<void> syncGoogleCalendar() async {
    if (_isBusy || _disposed) return;
    if (!supportsGoogleCalendar) {
      _statusMessage =
          'Google Calendar sync is only supported on native Android and Linux builds.';
      notifyListeners();
      return;
    }
    if (!_config.googleCalendar.enabled) {
      _statusMessage =
          'Google Calendar is disabled. Enable it in Settings first.';
      notifyListeners();
      return;
    }
    if (_db == null) return;

    _isBusy = true;
    _statusMessage = 'Syncing with Google Calendar...';
    notifyListeners();
    try {
      await _syncGoogleCalendarInternal();
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<String?> _syncGoogleCalendarInternal() async {
    final db = _db;
    if (db == null) return 'Storage not initialized';

    try {
      final gcal =
          _gcalService ?? GoogleCalendarService(_config.googleCalendar);
      _gcalService = gcal;
      final state = await gcal.pullCalendarState(
        horizonDays: defaultPlanningHorizonDays,
      );
      final imported = await db.insertNewImportedTasks(state.importedTasks);
      _gcalState = state;
      await _refreshDataInternal();

      final conflicts = detectGcalConflicts(
        tasks: _tasks,
        localSlots: _slots,
        ownedEvents: _gcalState.ownedEvents,
      );
      if (conflicts.isNotEmpty) {
        _pendingConflicts = conflicts;
        _statusMessage =
            '${conflicts.length} GCal move conflict(s) detected.';
      } else {
        _statusMessage =
            'GCal synced: ${state.protectedBlocks.length} protected event(s), $imported imported task(s).';
      }
      return null;
    } catch (e) {
      _statusMessage = 'GCal sync failed: $e';
      return e.toString();
    }
  }

  Future<void> refreshAuthStatus() async {
    if (!supportsGoogleCalendar) {
      _hasOAuthCredentials = false;
      _hasOAuthToken = false;
      _clientIdPreview = null;
      notifyListeners();
      return;
    }
    final gcal = GoogleCalendarService(_config.googleCalendar);
    try {
      _hasOAuthCredentials = await gcal.hasClientCredentials();
      _hasOAuthToken = await gcal.hasStoredToken();
      _clientIdPreview =
          _hasOAuthCredentials ? await gcal.getClientIdPreview() : null;
    } finally {
      gcal.dispose();
    }
    notifyListeners();
  }

  Future<void> saveOAuthCredentials({
    required String clientId,
    required String clientSecret,
  }) async {
    if (_isBusy || _isAuthenticating || _disposed) return;
    if (!supportsGoogleCalendar) {
      throw const CalendarSyncException(
        'Google Calendar credentials are only supported on native Android and Linux builds.',
      );
    }
    _isAuthenticating = true;
    notifyListeners();
    final gcal = GoogleCalendarService(_config.googleCalendar);
    try {
      await gcal.saveClientCredentials(
        clientId: clientId,
        clientSecret: clientSecret,
      );
      await refreshAuthStatus();
      _statusMessage = 'Saved Google OAuth credentials securely.';
    } catch (e) {
      _statusMessage = 'Failed to save OAuth credentials: $e';
      rethrow;
    } finally {
      gcal.dispose();
      _isAuthenticating = false;
      notifyListeners();
    }
  }

  Future<void> signOutGoogleCalendar() async {
    if (_isBusy || _isAuthenticating || _disposed) return;
    _isAuthenticating = true;
    notifyListeners();
    final createdTemp = _gcalService == null;
    final gcal = _gcalService ?? GoogleCalendarService(_config.googleCalendar);
    try {
      await gcal.clearToken();
      _gcalState = const CalendarSyncState();
      _pendingConflicts = const [];
      _rebuildGcalService();
      await refreshAuthStatus();
      _statusMessage = 'Signed out of Google Calendar.';
    } catch (e) {
      _statusMessage = 'Sign out failed: $e';
      rethrow;
    } finally {
      if (createdTemp) {
        gcal.dispose();
      }
      _isAuthenticating = false;
      notifyListeners();
    }
  }

  Future<void> authenticateGoogleCalendar() async {
    if (_isAuthenticating || _disposed) return;
    if (!supportsGoogleCalendar) {
      _statusMessage =
          'Google Calendar OAuth2 is only supported on native Android and Linux builds.';
      notifyListeners();
      return;
    }
    _isAuthenticating = true;
    _statusMessage = 'Waiting for Google OAuth2 authorization in browser...';
    notifyListeners();
    try {
      final gcal = GoogleCalendarService(_config.googleCalendar);
      try {
        await gcal.authenticateInteractive();
      } finally {
        gcal.dispose();
      }
      _rebuildGcalService();
      await refreshAuthStatus();
      _statusMessage = 'Google Calendar authorized and token saved securely.';
    } catch (e) {
      _statusMessage = 'OAuth2 authorization failed: $e';
    } finally {
      _isAuthenticating = false;
      notifyListeners();
    }
  }

  Future<void> resolveConflictsAcceptGcal() async {
    if (_isBusy || _disposed) return;
    final db = _db;
    if (db == null || _pendingConflicts.isEmpty) return;
    _isBusy = true;
    notifyListeners();
    try {
      final updates = _pendingConflicts
          .map((c) => (c.slotId, c.gcalStart, c.gcalEnd))
          .toList();
      await db.applyGcalSlotUpdates(updates);
      _pendingConflicts = const [];
      _proposal = null;
      _deferredTaskIds.clear();
      await _refreshDataInternal();
      _statusMessage =
          'Accepted ${updates.length} Google Calendar move(s).';
    } catch (e) {
      _statusMessage = 'Failed to apply Google Calendar moves: $e';
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void resolveConflictsKeepLocal() {
    _pendingConflicts = const [];
    _statusMessage =
        'Kept local schedule; next push will update Google Calendar.';
    notifyListeners();
  }

  Future<void> saveConfig(AppConfig updated) async {
    if (_isBusy || _disposed) return;
    final db = _db;
    if (db == null) return;
    updated.validate();
    _isBusy = true;
    notifyListeners();
    try {
      await db.saveConfig(updated);
      _config = updated;
      if (!_config.googleCalendar.enabled) {
        _gcalState = const CalendarSyncState();
        _pendingConflicts = const [];
      }
      _rebuildGcalService();
      if (!_usingStoreOverride) {
        await refreshAuthStatus();
      }
      if (_proposal != null) {
        await _rebuildProposalInternal(navigateToPreview: false);
      }
      _statusMessage = 'Saved settings.';
    } catch (e) {
      _statusMessage = 'Failed to save settings: $e';
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _gcalService?.dispose();
    _db?.close();
    super.dispose();
  }
}

class _ScheduleRequest {
  final AppConfig config;
  final List<Task> tasks;
  final List<ScheduledSlot> existingSlots;
  final List<ProtectedBlock> protectedBlocks;
  final CivilDateTime now;

  const _ScheduleRequest({
    required this.config,
    required this.tasks,
    required this.existingSlots,
    required this.protectedBlocks,
    required this.now,
  });
}

ScheduleProposal _runScheduleProposal(_ScheduleRequest req) {
  return SchedulerService(req.config).proposeSchedule(
    tasks: req.tasks,
    existingSlots: req.existingSlots,
    protectedBlocks: req.protectedBlocks,
    now: req.now,
  );
}
