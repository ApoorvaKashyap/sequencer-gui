import 'package:flutter/foundation.dart';

import '../models/calendar_models.dart';
import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';
import '../services/calendar_service.dart';
import '../services/config_service.dart';
import '../services/database_service.dart';
import '../services/scheduler_service.dart';

enum AppTab { week, tasks, settings, preview }

class AppController extends ChangeNotifier {
  final ConfigService _configService;

  TaskStore? _db;
  GoogleCalendarService? _gcalService;

  late AppConfig _config;
  String _configPath = '';

  AppTab _activeTab = AppTab.week;
  bool _initialized = false;
  bool _isBusy = false;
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

  AppController({this._configService = const ConfigService()})
      : _config = AppConfig.defaults();

  bool get initialized => _initialized;
  bool get isBusy => _isBusy;
  String get statusMessage => _statusMessage;
  AppTab get activeTab => _activeTab;
  AppConfig get config => _config;
  String get configPath => _configPath;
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

  Future<void> initialize({
    String? explicitConfigPath,
    TaskStore? storeOverride,
  }) async {
    _isBusy = true;
    notifyListeners();
    try {
      if (storeOverride != null) {
        _config = AppConfig.defaults();
        _db = storeOverride;
      } else {
        _configPath = await _configService.resolveConfigPath(
          explicitPath: explicitConfigPath,
        );
        _config = await _configService.loadOrCreate(_configPath);
        _db = await DatabaseService.connect(_config.general.databasePath);
        await refreshAuthStatus();
      }
      _rebuildGcalService();
      await refreshData();
      _initialized = true;
      _statusMessage = 'Ready.';
      notifyListeners();

      if (_config.googleCalendar.enabled) {
        await syncGoogleCalendar();
      }
    } catch (e) {
      _statusMessage = 'Initialization error: $e';
      notifyListeners();
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void _rebuildGcalService() {
    _gcalService?.dispose();
    _gcalService = _config.googleCalendar.enabled
        ? GoogleCalendarService(_config.googleCalendar)
        : null;
  }

  Future<void> refreshData() async {
    final db = _db;
    if (db == null) return;
    _tasks = await db.listOpenTasks();
    _slots = await db.listScheduledSlots();
    notifyListeners();
  }

  Future<Task?> addTaskFromLine(String rawLine) async {
    final db = _db;
    if (db == null) return null;
    final task = Task.parseTodoLine(rawLine, TaskSource.gui);
    await db.insertTask(task);
    await refreshData();
    _statusMessage = "Queued '${task.description}'.";
    notifyListeners();
    return task;
  }

  Future<void> completeTask(Task task) async {
    final db = _db;
    if (db == null) return;
    await db.markTaskCompleted(task.id);
    _deferredTaskIds.remove(task.id);
    await _finishTaskRemoval('Completed', task.description);
  }

  Future<void> deleteTask(Task task) async {
    final db = _db;
    if (db == null) return;
    await db.deleteTask(task.id);
    _deferredTaskIds.remove(task.id);
    await _finishTaskRemoval('Deleted', task.description);
  }

  Future<void> _finishTaskRemoval(String verb, String description) async {
    await refreshData();
    if (_tasks.isEmpty) {
      _proposal = null;
      _statusMessage = "$verb '$description'.";
      notifyListeners();
    } else {
      await generateProposal();
      _statusMessage =
          "$verb '$description'. Review reshuffle proposal and apply.";
      notifyListeners();
    }
  }

  Future<void> generateProposal() async {
    await refreshData();
    _deferredTaskIds.clear();
    await _rebuildProposal();
  }

  Future<void> _rebuildProposal() async {
    _isBusy = true;
    notifyListeners();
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
      _activeTab = AppTab.preview;
      _statusMessage =
          'Proposed ${allDiffs.length} change(s), ${proposal.warnings.length} warning(s).';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> deferTaskInProposal(String taskId) async {
    _deferredTaskIds.add(taskId);
    await _rebuildProposal();
  }

  Future<void> undoDeferrals() async {
    if (_deferredTaskIds.isEmpty) return;
    _deferredTaskIds.clear();
    await _rebuildProposal();
  }

  void discardProposal() {
    _proposal = null;
    _deferredTaskIds.clear();
    _activeTab = AppTab.week;
    _statusMessage = 'Discarded proposed schedule.';
    notifyListeners();
  }

  Future<void> applyProposal() async {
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
      if (_config.googleCalendar.enabled) {
        final gcal =
            _gcalService ?? GoogleCalendarService(_config.googleCalendar);
        _gcalService = gcal;
        try {
          finalSlots = await gcal.pushSchedule(
            tasks: _tasks,
            slots: proposal.slots,
            existingOwned: _gcalState.ownedEvents,
          );
        } catch (e) {
          pushErr = e.toString();
        }
      }

      _proposal = null;
      _deferredTaskIds.clear();
      await db.replaceScheduledSlots(finalSlots);
      await refreshData();
      _activeTab = AppTab.week;

      if (pushErr != null) {
        _statusMessage = 'Saved locally, but GCal push failed: $pushErr';
      } else if (_config.googleCalendar.enabled) {
        await syncGoogleCalendar();
        _statusMessage = 'Schedule applied to SQLite and synced to Google Calendar.';
      } else {
        _statusMessage = 'Schedule applied and saved to SQLite.';
      }
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> syncGoogleCalendar() async {
    if (!_config.googleCalendar.enabled) {
      _statusMessage =
          'Google Calendar is disabled. Enable it in Settings first.';
      notifyListeners();
      return;
    }
    final db = _db;
    if (db == null) return;

    _isBusy = true;
    _statusMessage = 'Syncing with Google Calendar...';
    notifyListeners();

    try {
      final gcal =
          _gcalService ?? GoogleCalendarService(_config.googleCalendar);
      _gcalService = gcal;
      final state = await gcal.pullCalendarState(horizonDays: 14);
      final imported = await db.insertNewImportedTasks(state.importedTasks);
      _gcalState = state;
      await refreshData();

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
    } catch (e) {
      _statusMessage = 'GCal sync failed: $e';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> refreshAuthStatus() async {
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
    final gcal = GoogleCalendarService(_config.googleCalendar);
    try {
      await gcal.saveClientCredentials(
        clientId: clientId,
        clientSecret: clientSecret,
      );
    } finally {
      gcal.dispose();
    }
    await refreshAuthStatus();
    _statusMessage = 'Saved Google OAuth credentials securely.';
    notifyListeners();
  }

  Future<void> signOutGoogleCalendar() async {
    final gcal = _gcalService ?? GoogleCalendarService(_config.googleCalendar);
    await gcal.clearToken();
    await refreshAuthStatus();
    _statusMessage = 'Signed out of Google Calendar.';
    notifyListeners();
  }

  Future<void> authenticateGoogleCalendar() async {
    _isBusy = true;
    _statusMessage = 'Waiting for Google OAuth2 authorization in browser...';
    notifyListeners();
    try {
      final gcal = GoogleCalendarService(_config.googleCalendar);
      try {
        await gcal.authenticateInteractive();
      } finally {
        gcal.dispose();
      }
      await refreshAuthStatus();
      _statusMessage = 'Google Calendar authorized and token saved securely.';
    } catch (e) {
      _statusMessage = 'OAuth2 authorization failed: $e';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> resolveConflictsAcceptGcal() async {
    final db = _db;
    if (db == null || _pendingConflicts.isEmpty) return;
    final updates = _pendingConflicts
        .map((c) => (c.slotId, c.gcalStart, c.gcalEnd))
        .toList();
    _pendingConflicts = const [];
    await db.applyGcalSlotUpdates(updates);
    await refreshData();
    _statusMessage =
        'Accepted ${updates.length} Google Calendar move(s) into local SQLite.';
    notifyListeners();
  }

  void resolveConflictsKeepLocal() {
    _pendingConflicts = const [];
    _statusMessage =
        'Kept local schedule; next push will update Google Calendar.';
    notifyListeners();
  }

  Future<void> saveConfig(AppConfig updated) async {
    updated.validate();
    final dbPathChanged =
        updated.general.databasePath != _config.general.databasePath;
    await _configService.save(_configPath, updated);
    _config = updated;
    _rebuildGcalService();
    if (dbPathChanged) {
      await _db?.close();
      _db = await DatabaseService.connect(_config.general.databasePath);
      await refreshData();
    }
    _statusMessage = "Saved configuration to '$_configPath'.";
    notifyListeners();
  }

  @override
  void dispose() {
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
