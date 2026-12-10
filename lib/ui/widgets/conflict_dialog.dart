import 'package:material_ui/material_ui.dart';

import '../../models/calendar_models.dart';

enum ConflictResolutionChoice { acceptGcal, keepLocal }

class GcalConflictDialog extends StatelessWidget {
  final List<CalendarConflict> conflicts;

  const GcalConflictDialog({super.key, required this.conflicts});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('Google Calendar Move Conflicts (${conflicts.length})'),
      content: SizedBox(
        width: 560,
        height: 320,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The following Sequencer-owned events were moved in Google Calendar:',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                itemCount: conflicts.length,
                separatorBuilder: (_, _) => const Divider(height: 16),
                itemBuilder: (context, index) {
                  final c = conflicts[index];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.taskDescription,
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Local: ${c.localStart.formatShortDayTime()}-${c.localEnd.time.formatHhMm()}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        'GCal:  ${c.gcalStart.formatShortDayTime()}-${c.gcalEnd.time.formatHhMm()}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () =>
              Navigator.of(context).pop(ConflictResolutionChoice.keepLocal),
          child: const Text('Keep Local Schedule'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop(ConflictResolutionChoice.acceptGcal),
          child: const Text('Accept Google Calendar Times'),
        ),
      ],
    );
  }
}
