import 'package:material_ui/material_ui.dart';

import '../../models/calendar_models.dart';
import '../../models/schedule.dart';

enum ConflictResolutionChoice { acceptGcal, keepLocal }

class GcalConflictDialog extends StatelessWidget {
  final List<CalendarConflict> conflicts;

  const GcalConflictDialog({super.key, required this.conflicts});

  static String _formatRange(CivilDateTime start, CivilDateTime end) {
    final endStr = end.date != start.date
        ? end.formatShortDayTime()
        : end.time.formatHhMm();
    return '${start.formatShortDayTime()}-$endStr';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: AlertDialog(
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
                          'Local: ${_formatRange(c.localStart, c.localEnd)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          'GCal:  ${_formatRange(c.gcalStart, c.gcalEnd)}',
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
      ),
    );
  }
}
