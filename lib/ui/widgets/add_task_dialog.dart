import 'package:material_ui/material_ui.dart';

import '../../models/task.dart';

class AddTaskDialog extends StatefulWidget {
  const AddTaskDialog({super.key});

  @override
  State<AddTaskDialog> createState() => _AddTaskDialogState();
}

class _AddTaskDialogState extends State<AddTaskDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _rawController = TextEditingController();
  final _descController = TextEditingController();
  final _durController = TextEditingController(text: '30m');
  final _minChunkController = TextEditingController();
  final _projectsController = TextEditingController();
  final _contextsController = TextEditingController();
  final _windowController = TextEditingController();

  String? _priority;
  CivilDate? _dueDate;
  bool _isSplittable = true;

  Task? _previewTask;
  String? _rawError;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _rawController.addListener(_updateRawPreview);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _rawController.dispose();
    _descController.dispose();
    _durController.dispose();
    _minChunkController.dispose();
    _projectsController.dispose();
    _contextsController.dispose();
    _windowController.dispose();
    super.dispose();
  }

  void _updateRawPreview() {
    if (!mounted) return;
    final text = _rawController.text.trim();
    if (text.isEmpty) {
      setState(() {
        _previewTask = null;
        _rawError = null;
      });
      return;
    }
    try {
      final parsed = Task.parseTodoLine(
        text,
        TaskSource.gui,
        allowCompleted: false,
      );
      setState(() {
        _previewTask = parsed;
        _rawError = null;
      });
    } on TaskParseException catch (e) {
      setState(() {
        _previewTask = null;
        _rawError = e.message;
      });
    }
  }

  String? _buildStructuredLine() {
    final desc = sanitizeText(_descController.text).trim();
    if (desc.isEmpty) {
      setState(() => _formError = 'Task description cannot be empty');
      return null;
    }

    final durCompact = _durController.text.replaceAll(RegExp(r'\s+'), '');
    if (durCompact.isNotEmpty) {
      try {
        Task.parseDurationMinutes(durCompact);
      } on TaskParseException catch (e) {
        setState(() => _formError = e.message);
        return null;
      }
    }

    final minChunkCompact =
        _minChunkController.text.replaceAll(RegExp(r'\s+'), '');
    if (_isSplittable && minChunkCompact.isNotEmpty) {
      try {
        Task.parseDurationMinutes(minChunkCompact);
      } on TaskParseException catch (e) {
        setState(() => _formError = e.message);
        return null;
      }
    }

    final winCompact = _windowController.text.replaceAll(RegExp(r'\s+'), '');
    if (winCompact.isNotEmpty) {
      try {
        Task.parseTodoLine('task window:$winCompact', TaskSource.gui);
      } on TaskParseException catch (e) {
        setState(() => _formError = e.message);
        return null;
      }
    }

    final parts = <String>[];
    if (_priority != null) parts.add('($_priority)');
    parts.add(desc);

    for (final rawProj in _projectsController.text.split(RegExp(r'[\s,]+'))) {
      final p = rawProj.trim().replaceFirst(RegExp(r'^\+'), '');
      if (p.isNotEmpty) parts.add('+$p');
    }
    for (final rawCtx in _contextsController.text.split(RegExp(r'[\s,]+'))) {
      final c = rawCtx.trim().replaceFirst(RegExp(r'^@'), '');
      if (c.isNotEmpty) parts.add('@$c');
    }
    if (_dueDate != null) {
      parts.add('due:${_dueDate!.formatIso()}');
    }
    if (durCompact.isNotEmpty) {
      parts.add('dur:$durCompact');
    }
    if (!_isSplittable) {
      parts.add('split:no');
    } else if (minChunkCompact.isNotEmpty) {
      parts.add('minchunk:$minChunkCompact');
    }
    if (winCompact.isNotEmpty) {
      parts.add('window:$winCompact');
    }

    final line = parts.join(' ');
    try {
      Task.parseTodoLine(line, TaskSource.gui, allowCompleted: false);
      setState(() => _formError = null);
      return line;
    } on TaskParseException catch (e) {
      setState(() => _formError = e.message);
      return null;
    }
  }

  void _submit() {
    if (_tabController.index == 0) {
      final raw = _rawController.text.trim();
      if (raw.isEmpty) {
        setState(() => _rawError = 'Task line cannot be empty');
        return;
      }
      try {
        Task.parseTodoLine(raw, TaskSource.gui, allowCompleted: false);
        Navigator.of(context).pop(raw);
      } on TaskParseException catch (e) {
        setState(() => _rawError = e.message);
      }
    } else {
      final line = _buildStructuredLine();
      if (line != null) {
        Navigator.of(context).pop(line);
      }
    }
  }

  Future<void> _pickDueDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate != null
          ? DateTime(_dueDate!.year, _dueDate!.month, _dueDate!.day)
          : now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
    );
    if (picked != null) {
      setState(() {
        _dueDate = CivilDate(picked.year, picked.month, picked.day);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Add Task'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TabBar(
              controller: _tabController,
              tabs: const [
                Tab(text: 'todo.txt Syntax'),
                Tab(text: 'Structured Form'),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 320,
              child: TabBarView(
                controller: _tabController,
                children: [
                  // Tab 1: Raw todo.txt
                  SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _rawController,
                          autofocus: true,
                          maxLength: 512,
                          decoration: const InputDecoration(
                            labelText: 'Extended todo.txt line',
                            hintText:
                                '(A) Write report +work @office dur:2h due:2026-12-31 split:yes',
                            border: OutlineInputBorder(),
                          ),
                          onSubmitted: (_) => _submit(),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Supported tags: (A)-(Z), +project, @context, dur:90m/2h, due:YYYY-MM-DD, split:yes/no, minchunk:15m, window:HH:MM-HH:MM',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_rawError != null)
                          Text(
                            _rawError!,
                            style: TextStyle(color: theme.colorScheme.error),
                          )
                        else if (_previewTask != null)
                          _TaskParsePreview(task: _previewTask!),
                      ],
                    ),
                  ),
                  // Tab 2: Structured Form
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final isCompact = constraints.maxWidth < 400;
                      final priorityField = DropdownButtonFormField<String?>(
                        initialValue: _priority,
                        decoration: const InputDecoration(
                          labelText: 'Priority',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('None'),
                          ),
                          for (var c = 65; c <= 90; c++)
                            DropdownMenuItem<String?>(
                              value: String.fromCharCode(c),
                              child: Text('(${String.fromCharCode(c)})'),
                            ),
                        ],
                        onChanged: (val) => setState(() => _priority = val),
                      );
                      final durField = TextField(
                        controller: _durController,
                        decoration: const InputDecoration(
                          labelText: 'Duration (e.g. 90m, 2h)',
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _submit(),
                      );
                      final projectsField = TextField(
                        controller: _projectsController,
                        decoration: const InputDecoration(
                          labelText: 'Projects (+work, +q4)',
                          border: OutlineInputBorder(),
                        ),
                      );
                      final contextsField = TextField(
                        controller: _contextsController,
                        decoration: const InputDecoration(
                          labelText: 'Contexts (@office, @home)',
                          border: OutlineInputBorder(),
                        ),
                      );
                      final dueDateRow = Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _pickDueDate,
                              icon: const Icon(Icons.calendar_today, size: 18),
                              label: Text(
                                _dueDate == null
                                    ? 'Set Due Date'
                                    : 'Due: ${_dueDate!.formatIso()}',
                              ),
                            ),
                          ),
                          if (_dueDate != null)
                            IconButton(
                              tooltip: 'Clear due date',
                              onPressed: () => setState(() => _dueDate = null),
                              icon: const Icon(Icons.clear),
                            ),
                        ],
                      );
                      final windowField = TextField(
                        controller: _windowController,
                        decoration: const InputDecoration(
                          labelText: 'Window (09:00-17:00)',
                          border: OutlineInputBorder(),
                        ),
                      );

                      return SingleChildScrollView(
                        child: Column(
                          children: [
                            TextField(
                              controller: _descController,
                              decoration: const InputDecoration(
                                labelText: 'Description *',
                                border: OutlineInputBorder(),
                              ),
                              onSubmitted: (_) => _submit(),
                            ),
                            const SizedBox(height: 12),
                            if (isCompact) ...[
                              priorityField,
                              const SizedBox(height: 12),
                              durField,
                            ] else
                              Row(
                                children: [
                                  Expanded(child: priorityField),
                                  const SizedBox(width: 12),
                                  Expanded(child: durField),
                                ],
                              ),
                            const SizedBox(height: 12),
                            if (isCompact) ...[
                              projectsField,
                              const SizedBox(height: 12),
                              contextsField,
                            ] else
                              Row(
                                children: [
                                  Expanded(child: projectsField),
                                  const SizedBox(width: 12),
                                  Expanded(child: contextsField),
                                ],
                              ),
                            const SizedBox(height: 12),
                            if (isCompact) ...[
                              dueDateRow,
                              const SizedBox(height: 12),
                              windowField,
                            ] else
                              Row(
                                children: [
                                  Expanded(child: dueDateRow),
                                  const SizedBox(width: 12),
                                  Expanded(child: windowField),
                                ],
                              ),
                            const SizedBox(height: 8),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Allow splitting across chunks'),
                              value: _isSplittable,
                              onChanged: (v) =>
                                  setState(() => _isSplittable = v),
                            ),
                            if (_isSplittable) ...[
                              const SizedBox(height: 8),
                              TextField(
                                controller: _minChunkController,
                                decoration: const InputDecoration(
                                  labelText: 'Min chunk (optional, e.g. 15m)',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ],
                            if (_formError != null) ...[
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  _formError!,
                                  style:
                                      TextStyle(color: theme.colorScheme.error),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Add Task'),
        ),
      ],
    );
  }
}

class _TaskParsePreview extends StatelessWidget {
  final Task task;
  const _TaskParsePreview({required this.task});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${task.priority != null ? "(${task.priority}) " : ""}${task.description}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              Chip(label: Text('${task.durationMinutes}m')),
              Chip(label: Text(task.isSplittable ? 'Splittable' : 'Atomic')),
              if (task.minChunkMinutes != null)
                Chip(label: Text('Min ${task.minChunkMinutes}m')),
              if (task.dueDate != null)
                Chip(label: Text('Due ${task.dueDate!.formatIso()}')),
              if (task.preferredWindow != null)
                Chip(
                  label: Text(
                    '${task.preferredWindow!.start.formatHhMm()}-${task.preferredWindow!.end.formatHhMm()}',
                  ),
                ),
              for (final p in task.projects) Chip(label: Text('+$p')),
              for (final c in task.contexts) Chip(label: Text('@$c')),
            ],
          ),
        ],
      ),
    );
  }
}
