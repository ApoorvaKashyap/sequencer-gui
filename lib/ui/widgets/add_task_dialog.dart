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
  final _projectsController = TextEditingController();
  final _contextsController = TextEditingController();
  final _windowController = TextEditingController();

  String? _priority;
  CivilDate? _dueDate;
  bool _isSplittable = true;

  Task? _previewTask;
  String? _previewError;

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
    _projectsController.dispose();
    _contextsController.dispose();
    _windowController.dispose();
    super.dispose();
  }

  void _updateRawPreview() {
    final text = _rawController.text.trim();
    if (text.isEmpty) {
      setState(() {
        _previewTask = null;
        _previewError = null;
      });
      return;
    }
    try {
      final parsed = Task.parseTodoLine(text, TaskSource.gui);
      setState(() {
        _previewTask = parsed;
        _previewError = null;
      });
    } on TaskParseException catch (e) {
      setState(() {
        _previewTask = null;
        _previewError = e.message;
      });
    }
  }

  String? _buildStructuredLine() {
    final desc = sanitizeText(_descController.text).trim();
    if (desc.isEmpty) {
      setState(() => _previewError = 'Task description cannot be empty');
      return null;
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
    final dur = _durController.text.trim();
    if (dur.isNotEmpty) {
      parts.add('dur:$dur');
    }
    if (!_isSplittable) {
      parts.add('split:no');
    }
    final win = _windowController.text.trim();
    if (win.isNotEmpty) {
      parts.add('window:$win');
    }

    final line = parts.join(' ');
    try {
      Task.parseTodoLine(line, TaskSource.gui);
      return line;
    } on TaskParseException catch (e) {
      setState(() => _previewError = e.message);
      return null;
    }
  }

  void _submit() {
    if (_tabController.index == 0) {
      final raw = _rawController.text.trim();
      if (raw.isEmpty) {
        setState(() => _previewError = 'Task line cannot be empty');
        return;
      }
      try {
        Task.parseTodoLine(raw, TaskSource.gui);
        Navigator.of(context).pop(raw);
      } on TaskParseException catch (e) {
        setState(() => _previewError = e.message);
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
              height: 290,
              child: TabBarView(
                controller: _tabController,
                children: [
                  // Tab 1: Raw todo.txt
                  Column(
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
                      if (_previewError != null)
                        Text(
                          _previewError!,
                          style: TextStyle(color: theme.colorScheme.error),
                        )
                      else if (_previewTask != null)
                        _TaskParsePreview(task: _previewTask!),
                    ],
                  ),
                  // Tab 2: Structured Form
                  SingleChildScrollView(
                    child: Column(
                      children: [
                        TextField(
                          controller: _descController,
                          decoration: const InputDecoration(
                            labelText: 'Description *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String?>(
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
                                onChanged: (val) =>
                                    setState(() => _priority = val),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _durController,
                                decoration: const InputDecoration(
                                  labelText: 'Duration (e.g. 90m, 2h)',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _projectsController,
                                decoration: const InputDecoration(
                                  labelText: 'Projects (+work, +q4)',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _contextsController,
                                decoration: const InputDecoration(
                                  labelText: 'Contexts (@office, @home)',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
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
                                onPressed: () =>
                                    setState(() => _dueDate = null),
                                icon: const Icon(Icons.clear),
                              ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _windowController,
                                decoration: const InputDecoration(
                                  labelText: 'Window (09:00-17:00)',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Allow splitting across chunks'),
                          value: _isSplittable,
                          onChanged: (v) => setState(() => _isSplittable = v),
                        ),
                        if (_previewError != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _previewError!,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ),
                      ],
                    ),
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
