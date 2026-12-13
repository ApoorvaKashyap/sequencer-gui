import 'package:material_ui/material_ui.dart';

import '../../models/task.dart';
import '../../state/app_controller.dart';
import '../theme/sequencer_theme.dart';

class TasksView extends StatefulWidget {
  final AppController controller;
  final VoidCallback onAddTask;

  const TasksView({
    super.key,
    required this.controller,
    required this.onAddTask,
  });

  @override
  State<TasksView> createState() => _TasksViewState();
}

class _TasksViewState extends State<TasksView> {
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _completeTask(Task task) async {
    try {
      await widget.controller.completeTask(task);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to complete task: $e')),
        );
      }
    }
  }

  Future<void> _confirmDelete(Task task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Task?'),
        content: Text(
          "Permanently delete '${task.description}' and its scheduled blocks?",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await widget.controller.deleteTask(task);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to delete task: $e')),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasks = widget.controller.tasks;
    final isBusy = widget.controller.isBusy;
    final filtered = _searchQuery.trim().isEmpty
        ? tasks
        : tasks.where((t) {
            final q = _searchQuery.toLowerCase();
            return t.description.toLowerCase().contains(q) ||
                t.rawTodoLine.toLowerCase().contains(q);
          }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Filter tasks, +projects, @contexts...',
                    border: const OutlineInputBorder(),
                    isDense: true,
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear filter',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                            icon: const Icon(Icons.clear, size: 18),
                          )
                        : null,
                  ),
                  onChanged: (v) => setState(() => _searchQuery = v),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: isBusy ? null : widget.onAddTask,
                icon: const Icon(Icons.add),
                label: const Text('Add Task'),
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.checklist_rounded,
                        size: 48,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tasks.isEmpty
                            ? 'No open tasks in queue.'
                            : 'No tasks match "$_searchQuery".',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final task = filtered[idx];
                    return _TaskCard(
                      task: task,
                      isBusy: isBusy,
                      onComplete: () => _completeTask(task),
                      onDelete: () => _confirmDelete(task),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _TaskCard extends StatelessWidget {
  final Task task;
  final bool isBusy;
  final VoidCallback onComplete;
  final VoidCallback onDelete;

  const _TaskCard({
    required this.task,
    required this.isBusy,
    required this.onComplete,
    required this.onDelete,
  });

  Color _priorityColor(ColorScheme cs, SequencerColors ext) {
    return switch (task.priority) {
      'A' => cs.error,
      'B' => ext.warning,
      'C' => cs.primary,
      _ => cs.outline,
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = Theme.of(context).extension<SequencerColors>()!;
    final prioColor = _priorityColor(cs, ext);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: prioColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: prioColor.withValues(alpha: 0.5)),
              ),
              child: Text(
                task.priority ?? '-',
                style: TextStyle(
                  color: prioColor,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.description,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      _MetaBadge(
                        icon: Icons.timer_outlined,
                        label: '${task.durationMinutes}m',
                      ),
                      if (task.dueDate != null)
                        _MetaBadge(
                          icon: Icons.event_outlined,
                          label: 'Due ${task.dueDate!.formatIso()}',
                        ),
                      if (task.preferredWindow != null)
                        _MetaBadge(
                          icon: Icons.schedule_outlined,
                          label:
                              '${task.preferredWindow!.start.formatHhMm()}-${task.preferredWindow!.end.formatHhMm()}',
                        ),
                      if (!task.isSplittable)
                        const _MetaBadge(
                          icon: Icons.lock_clock_outlined,
                          label: 'Atomic',
                        )
                      else if (task.minChunkMinutes != null)
                        _MetaBadge(
                          icon: Icons.view_stream_outlined,
                          label: 'Min ${task.minChunkMinutes}m',
                        ),
                      for (final p in task.projects)
                        Chip(
                          label: Text('+$p'),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                        ),
                      for (final c in task.contexts)
                        Chip(
                          label: Text('@$c'),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Mark completed',
              onPressed: isBusy ? null : onComplete,
              icon: Icon(Icons.check_circle_outline, color: cs.primary),
            ),
            IconButton(
              tooltip: 'Delete task',
              onPressed: isBusy ? null : onDelete,
              icon: Icon(Icons.delete_outline, color: cs.error),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetaBadge extends StatelessWidget {
  final IconData icon;
  final String label;

  const _MetaBadge({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: cs.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}
