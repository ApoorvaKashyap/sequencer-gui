import 'package:material_ui/material_ui.dart';

import '../../models/schedule.dart';
import '../../services/scheduler_service.dart';
import '../../state/app_controller.dart';
import '../theme/sequencer_theme.dart';

class PreviewView extends StatelessWidget {
  final AppController controller;

  const PreviewView({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final proposal = controller.proposal;
    final isBusy = controller.isBusy;
    if (proposal == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.preview_outlined,
              size: 48,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              'No pending schedule proposal.',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: isBusy ? null : controller.generateProposal,
              icon: const Icon(Icons.auto_fix_high),
              label: const Text('Generate Schedule Proposal'),
            ),
          ],
        ),
      );
    }

    final diffTaskIds = {for (final d in proposal.diffs) d.taskId};
    final unchangedEntries = <(String taskId, String description, String summary)>[];
    final slotsByTask = <String, List<ScheduledSlot>>{};
    for (final s in proposal.slots) {
      (slotsByTask[s.taskId] ??= []).add(s);
    }
    for (final task in controller.tasks) {
      if (!diffTaskIds.contains(task.id)) {
        final taskSlots = slotsByTask[task.id];
        if (taskSlots != null && taskSlots.isNotEmpty) {
          unchangedEntries.add((
            task.id,
            task.description,
            SchedulerService.formatSlotsSummary(taskSlots),
          ));
        }
      }
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                '${proposal.diffs.length} change(s) • ${proposal.warnings.length} warning(s)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Wrap(
                spacing: 8,
                children: [
                  if (controller.deferredTaskIds.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: isBusy ? null : controller.undoDeferrals,
                      icon: const Icon(Icons.undo, size: 18),
                      label: Text(
                        'Undo Deferrals (${controller.deferredTaskIds.length})',
                      ),
                    ),
                  OutlinedButton(
                    onPressed: isBusy ? null : controller.discardProposal,
                    child: const Text('Discard'),
                  ),
                  FilledButton.icon(
                    onPressed: isBusy ? null : controller.applyProposal,
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('Apply Schedule'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (proposal.warnings.isNotEmpty) ...[
                _WarningsCard(warnings: proposal.warnings),
                const SizedBox(height: 16),
              ],
              if (proposal.diffs.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No changes relative to current schedule.'),
                  ),
                )
              else
                for (final diff in proposal.diffs) ...[
                  _DiffCard(
                    diff: diff,
                    isBusy: isBusy,
                    onDefer: diff.kind == DiffKind.deferred
                        ? null
                        : () => controller.deferTaskInProposal(diff.taskId),
                  ),
                  const SizedBox(height: 8),
                ],
              if (unchangedEntries.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'Unchanged Scheduled Tasks (${unchangedEntries.length})',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 8),
                for (final entry in unchangedEntries) ...[
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.$2,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  entry.$3,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          TextButton.icon(
                            onPressed: isBusy
                                ? null
                                : () =>
                                    controller.deferTaskInProposal(entry.$1),
                            icon: const Icon(
                              Icons.pause_circle_outline,
                              size: 18,
                            ),
                            label: const Text('Defer'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _WarningsCard extends StatelessWidget {
  final List<ScheduleWarning> warnings;
  const _WarningsCard({required this.warnings});

  @override
  Widget build(BuildContext context) {
    final ext = Theme.of(context).extension<SequencerColors>()!;
    return Card(
      color: ext.warningContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: ext.warning),
                const SizedBox(width: 8),
                Text(
                  'Scheduling Warnings (${warnings.length})',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: ext.onWarningContainer,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final w in warnings)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• ${w.taskDescription}: ${w.message}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: ext.onWarningContainer,
                      ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DiffCard extends StatelessWidget {
  final ScheduleDiff diff;
  final bool isBusy;
  final VoidCallback? onDefer;

  const _DiffCard({
    required this.diff,
    required this.isBusy,
    this.onDefer,
  });

  (String label, Color color) _badge(ColorScheme cs, SequencerColors ext) {
    return switch (diff.kind) {
      DiffKind.added => ('ADDED', ext.success),
      DiffKind.moved => ('MOVED', cs.primary),
      DiffKind.resizedOrSplit => ('SPLIT', ext.warning),
      DiffKind.deferred => ('DEFERRED', cs.error),
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = Theme.of(context).extension<SequencerColors>()!;
    final (label, color) = _badge(cs, ext);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: color.withValues(alpha: 0.5)),
              ),
              child: Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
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
                    diff.taskDescription,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  if (diff.oldSummary != null)
                    Text(
                      'Was: ${diff.oldSummary}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  if (diff.newSummary != null)
                    Text(
                      'Now: ${diff.newSummary}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    diff.reason,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            if (onDefer != null)
              TextButton.icon(
                onPressed: isBusy ? null : onDefer,
                icon: const Icon(Icons.pause_circle_outline, size: 18),
                label: const Text('Defer'),
              ),
          ],
        ),
      ),
    );
  }
}
