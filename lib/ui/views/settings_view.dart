import 'package:material_ui/material_ui.dart';

import '../../models/config.dart';
import '../../state/app_controller.dart';
import '../widgets/oauth_credentials_dialog.dart';

class SettingsView extends StatefulWidget {
  final AppController controller;

  const SettingsView({super.key, required this.controller});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  late AppConfig _draft;
  late AppConfig _lastSyncedConfig;
  late final TextEditingController _targetCalController;
  late final TextEditingController _readCalsController;
  late final TextEditingController _markerController;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _targetCalController = TextEditingController();
    _readCalsController = TextEditingController();
    _markerController = TextEditingController();
    widget.controller.addListener(_onControllerChanged);
    _syncFromController();
  }

  @override
  void didUpdateWidget(covariant SettingsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _dirty = false;
      _syncFromController();
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (!_dirty && !identical(_lastSyncedConfig, widget.controller.config)) {
      setState(_syncFromController);
    }
  }

  void _syncFromController() {
    _lastSyncedConfig = widget.controller.config;
    _draft = widget.controller.config;
    _targetCalController.text = _draft.googleCalendar.targetCalendarId;
    _readCalsController.text =
        _draft.googleCalendar.readCalendarIds.join(', ');
    _markerController.text = _draft.googleCalendar.ownershipMarker;
  }

  void _discardChanges() {
    setState(() {
      _syncFromController();
      _dirty = false;
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _targetCalController.dispose();
    _readCalsController.dispose();
    _markerController.dispose();
    super.dispose();
  }

  Future<bool> _configureCredentials() async {
    final result = await showDialog<OAuthCredentialsResult>(
      context: context,
      builder: (_) => const OAuthCredentialsDialog(),
    );
    if (result == null) return false;
    try {
      await widget.controller.saveOAuthCredentials(
        clientId: result.clientId,
        clientSecret: result.clientSecret,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('OAuth credentials saved securely.')),
        );
      }
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save OAuth credentials: $e')),
        );
      }
      return false;
    }
  }

  Future<void> _signInWithGoogle() async {
    if (widget.controller.usesAccountSignIn) {
      if (!widget.controller.hasOAuthCredentials) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Google sign-in is not configured in this build '
              '(missing GOOGLE_SERVER_CLIENT_ID).',
            ),
          ),
        );
        return;
      }
      await widget.controller.authenticateGoogleCalendar();
      return;
    }
    if (!widget.controller.hasOAuthCredentials) {
      final configured = await _configureCredentials();
      if (!configured) return;
    }
    await widget.controller.authenticateGoogleCalendar();
  }

  Future<void> _signOut() async {
    try {
      await widget.controller.signOutGoogleCalendar();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Sign out failed: $e')),
        );
      }
    }
  }

  void _updateDraft(AppConfig next) {
    setState(() {
      _draft = next;
      _dirty = true;
    });
  }

  Future<void> _save() async {
    final readIds = _readCalsController.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final marker = _markerController.text.trim();

    final toSave = _draft.copyWith(
      googleCalendar: _draft.googleCalendar.copyWith(
        targetCalendarId: _targetCalController.text.trim().isEmpty
            ? 'primary'
            : _targetCalController.text.trim(),
        readCalendarIds: readIds,
        ownershipMarker: marker.isEmpty ? '[sequencer]' : marker,
      ),
    );

    try {
      await widget.controller.saveConfig(toSave);
      setState(() {
        _syncFromController();
        _dirty = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Settings saved.')),
        );
      }
    } on ConfigValidationException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Invalid settings: ${e.message}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save settings: $e')),
        );
      }
    }
  }

  Future<void> _editSlot(int index, TimeSlotConfig initial) async {
    final result = await showDialog<TimeSlotConfig>(
      context: context,
      builder: (_) => _SlotEditorDialog(initial: initial),
    );
    if (result != null) {
      final updated = List<TimeSlotConfig>.from(_draft.timeSlots);
      updated[index] = result;
      _updateDraft(_draft.copyWith(timeSlots: updated));
    }
  }

  Future<void> _addSlot() async {
    final candidate = TimeSlotConfig(
      name: 'slot_${_draft.timeSlots.length + 1}',
      days: 'Mon-Fri',
      start: '18:00',
      end: '20:00',
      slotType: SlotType.available,
      strictness: Strictness.soft,
    );
    final result = await showDialog<TimeSlotConfig>(
      context: context,
      builder: (_) => _SlotEditorDialog(initial: candidate),
    );
    if (result != null) {
      final updated = List<TimeSlotConfig>.from(_draft.timeSlots)..add(result);
      _updateDraft(_draft.copyWith(timeSlots: updated));
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = _draft.general;
    final gcal = _draft.googleCalendar;
    final isBusy = widget.controller.isBusy;
    final isAuthBusy = isBusy || widget.controller.isAuthenticating;
    final gcalSupported = widget.controller.supportsGoogleCalendar;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Settings',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(
                  gcalSupported
                      ? 'Stored locally using platform default app storage'
                      : 'Stored locally in browser storage',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                if (_dirty)
                  OutlinedButton(
                    onPressed: isBusy ? null : _discardChanges,
                    child: const Text('Reset'),
                  ),
                FilledButton.icon(
                  onPressed: isBusy ? null : _save,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: Text(_dirty ? 'Save Changes *' : 'Save Settings'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'General Scheduling',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                _StepperRow(
                  label: 'Minimum Chunk (minutes)',
                  value: g.defaultMinChunkMinutes,
                  min: 5,
                  max: 480,
                  step: 5,
                  enabled: !isBusy,
                  onChanged: (v) => _updateDraft(
                    _draft.copyWith(
                      general: g.copyWith(defaultMinChunkMinutes: v),
                    ),
                  ),
                ),
                const Divider(),
                _StepperRow(
                  label: 'Buffer Between Tasks (minutes)',
                  value: g.defaultBufferMinutes,
                  min: 0,
                  max: 120,
                  step: 5,
                  enabled: !isBusy,
                  onChanged: (v) => _updateDraft(
                    _draft.copyWith(
                      general: g.copyWith(defaultBufferMinutes: v),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Google Calendar Integration',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (!gcalSupported)
                  Text(
                    'Google Calendar sync is only supported in the Android and Linux apps.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  )
                else ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Enable Google Calendar Sync'),
                    value: gcal.enabled,
                    onChanged: isBusy
                        ? null
                        : (v) => _updateDraft(
                              _draft.copyWith(
                                googleCalendar: gcal.copyWith(enabled: v),
                              ),
                            ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Import todo.txt events as tasks'),
                    value: gcal.importCalendarTasks,
                    onChanged: isBusy
                        ? null
                        : (v) => _updateDraft(
                              _draft.copyWith(
                                googleCalendar:
                                    gcal.copyWith(importCalendarTasks: v),
                              ),
                            ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _targetCalController,
                    enabled: !isBusy,
                    decoration: const InputDecoration(
                      labelText: 'Target Calendar ID',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() => _dirty = true),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _readCalsController,
                    enabled: !isBusy,
                    decoration: const InputDecoration(
                      labelText:
                          'Read Calendar IDs (comma-separated, empty = all)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() => _dirty = true),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _markerController,
                    enabled: !isBusy,
                    decoration: const InputDecoration(
                      labelText: 'Ownership Marker',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() => _dirty = true),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (!widget.controller.usesAccountSignIn)
                        Chip(
                          avatar: Icon(
                            widget.controller.hasOAuthCredentials
                                ? Icons.verified_user_outlined
                                : Icons.key_off_outlined,
                            size: 16,
                          ),
                          label: Text(
                            widget.controller.hasOAuthCredentials
                                ? 'OAuth Credentials: ${widget.controller.clientIdPreview ?? 'Configured'}'
                                : 'OAuth Credentials: Not configured',
                          ),
                        )
                      else if (!widget.controller.hasOAuthCredentials)
                        const Chip(
                          avatar: Icon(Icons.key_off_outlined, size: 16),
                          label: Text('Google sign-in not configured in this build'),
                        ),
                      Chip(
                        avatar: Icon(
                          widget.controller.hasOAuthToken
                              ? Icons.check_circle_outline
                              : Icons.account_circle_outlined,
                          size: 16,
                        ),
                        label: Text(
                          !widget.controller.hasOAuthToken
                              ? 'Not signed in'
                              : widget.controller.usesAccountSignIn &&
                                      widget.controller.clientIdPreview != null
                                  ? 'Signed in as ${widget.controller.clientIdPreview}'
                                  : 'Signed in',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (!widget.controller.usesAccountSignIn)
                        OutlinedButton.icon(
                          onPressed: isAuthBusy ? null : _configureCredentials,
                          icon: const Icon(Icons.key_outlined, size: 18),
                          label: Text(
                            widget.controller.hasOAuthCredentials
                                ? 'Update OAuth Secrets'
                                : 'Enter OAuth Secrets',
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed: isAuthBusy ? null : _signInWithGoogle,
                        icon: const Icon(Icons.login, size: 18),
                        label: const Text('Sign In with Google'),
                      ),
                      if (widget.controller.hasOAuthToken)
                        TextButton.icon(
                          onPressed: isAuthBusy ? null : _signOut,
                          icon: const Icon(Icons.logout, size: 18),
                          label: const Text('Sign Out'),
                        ),
                      FilledButton.tonalIcon(
                        onPressed: isAuthBusy
                            ? null
                            : widget.controller.syncGoogleCalendar,
                        icon: const Icon(Icons.sync, size: 18),
                        label: const Text('Sync Now'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Recurring Time Slots (${_draft.timeSlots.length})',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    FilledButton.tonalIcon(
                      onPressed: isBusy ? null : _addSlot,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add Slot'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_draft.timeSlots.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('No recurring time slots configured.'),
                  )
                else
                  for (var i = 0; i < _draft.timeSlots.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_draft.timeSlots[i].name),
                      subtitle: Text(
                        '${_draft.timeSlots[i].days} • ${_draft.timeSlots[i].start}-${_draft.timeSlots[i].end} • '
                        '${_draft.timeSlots[i].slotType.wireValue} (${_draft.timeSlots[i].strictness.wireValue})'
                        '${_draft.timeSlots[i].contextFilter != null ? ' • @${_draft.timeSlots[i].contextFilter}' : ''}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Edit slot',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: isBusy
                                ? null
                                : () => _editSlot(i, _draft.timeSlots[i]),
                          ),
                          IconButton(
                            tooltip: 'Delete slot',
                            icon: Icon(
                              Icons.delete_outline,
                              color: Theme.of(context).colorScheme.error,
                            ),
                            onPressed: isBusy
                                ? null
                                : () {
                                    final updated = List<TimeSlotConfig>.from(
                                      _draft.timeSlots,
                                    )..removeAt(i);
                                    _updateDraft(
                                      _draft.copyWith(timeSlots: updated),
                                    );
                                  },
                          ),
                        ],
                      ),
                    ),
                  ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _StepperRow extends StatelessWidget {
  final String label;
  final int value;
  final int min;
  final int max;
  final int step;
  final bool enabled;
  final ValueChanged<int> onChanged;

  const _StepperRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    this.enabled = true,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(
          onPressed: (enabled && value - step >= min)
              ? () => onChanged(value - step)
              : null,
          icon: const Icon(Icons.remove_circle_outline),
        ),
        SizedBox(
          width: 44,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        IconButton(
          onPressed: (enabled && value + step <= max)
              ? () => onChanged(value + step)
              : null,
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );
  }
}

class _SlotEditorDialog extends StatefulWidget {
  final TimeSlotConfig initial;
  const _SlotEditorDialog({required this.initial});

  @override
  State<_SlotEditorDialog> createState() => _SlotEditorDialogState();
}

class _SlotEditorDialogState extends State<_SlotEditorDialog> {
  late TextEditingController _nameController;
  late TextEditingController _daysController;
  late TextEditingController _startController;
  late TextEditingController _endController;
  late TextEditingController _contextController;
  late SlotType _slotType;
  late Strictness _strictness;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initial.name);
    _daysController = TextEditingController(text: widget.initial.days);
    _startController = TextEditingController(text: widget.initial.start);
    _endController = TextEditingController(text: widget.initial.end);
    _contextController =
        TextEditingController(text: widget.initial.contextFilter ?? '');
    _slotType = widget.initial.slotType;
    _strictness = widget.initial.strictness;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _daysController.dispose();
    _startController.dispose();
    _endController.dispose();
    _contextController.dispose();
    super.dispose();
  }

  void _save() {
    final ctx = _contextController.text.trim().replaceFirst(RegExp(r'^@'), '');
    final candidate = TimeSlotConfig(
      name: _nameController.text.trim(),
      days: _daysController.text.trim(),
      start: _startController.text.trim(),
      end: _endController.text.trim(),
      slotType: _slotType,
      contextFilter:
          _slotType == SlotType.context && ctx.isNotEmpty ? ctx : null,
      strictness: _strictness,
    );
    try {
      if (candidate.name.isEmpty) {
        throw const ConfigValidationException('Slot name cannot be empty');
      }
      if (_slotType == SlotType.context && candidate.contextFilter == null) {
        throw const ConfigValidationException(
          'Context slots require a context filter (e.g. work)',
        );
      }
      candidate.timeBounds();
      candidate.activeWeekdays();
      Navigator.of(context).pop(candidate);
    } on ConfigValidationException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit Time Slot'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _daysController,
                decoration: const InputDecoration(
                  labelText: 'Days (e.g. Mon-Fri, Mon-Sun, Mon,Wed,Fri)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _startController,
                      decoration: const InputDecoration(
                        labelText: 'Start (HH:MM)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _endController,
                      decoration: const InputDecoration(
                        labelText: 'End (HH:MM)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<SlotType>(
                      initialValue: _slotType,
                      decoration: const InputDecoration(
                        labelText: 'Type',
                        border: OutlineInputBorder(),
                      ),
                      items: SlotType.values
                          .map((t) => DropdownMenuItem(
                                value: t,
                                child: Text(t.wireValue),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _slotType = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<Strictness>(
                      initialValue: _strictness,
                      decoration: const InputDecoration(
                        labelText: 'Strictness',
                        border: OutlineInputBorder(),
                      ),
                      items: Strictness.values
                          .map((s) => DropdownMenuItem(
                                value: s,
                                child: Text(s.wireValue),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _strictness = v);
                      },
                    ),
                  ),
                ],
              ),
              if (_slotType == SlotType.context) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _contextController,
                  decoration: const InputDecoration(
                    labelText: 'Context Filter (e.g. work)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('Save Slot'),
        ),
      ],
    );
  }
}
