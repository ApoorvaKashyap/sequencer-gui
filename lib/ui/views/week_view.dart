import 'package:material_ui/material_ui.dart';

import '../../models/schedule.dart';
import '../../models/task.dart';
import '../../state/app_controller.dart';
import '../theme/sequencer_theme.dart';

class WeekView extends StatelessWidget {
  final AppController controller;
  final VoidCallback onAddTask;

  const WeekView({
    super.key,
    required this.controller,
    required this.onAddTask,
  });

  @override
  Widget build(BuildContext context) {
    final start = controller.weekStartDate;
    final days = List<CivilDate>.generate(7, (i) => start.addDays(i));
    final taskById = <String, Task>{
      for (final t in controller.tasks) t.id: t,
    };
    final entriesByDay = _groupEntriesByDay(
      days: days,
      slots: controller.slots,
      protectedBlocks: controller.gcalState.protectedBlocks,
      taskById: taskById,
    );

    return Column(
      children: [
        _WeekHeader(
          startDate: start,
          endDate: days.last,
          isBusy: controller.isBusy,
          onPrevWeek: () => controller.shiftWeekDays(-7),
          onPrevDay: () => controller.shiftWeekDays(-1),
          onToday: controller.jumpToToday,
          onNextDay: () => controller.shiftWeekDays(1),
          onNextWeek: () => controller.shiftWeekDays(7),
          onAddTask: onAddTask,
          onSchedule: controller.generateProposal,
        ),
        const Divider(height: 1),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 900) {
                return _DesktopWeekColumns(
                  days: days,
                  entriesByDay: entriesByDay,
                );
              }
              return _MobileDayView(
                days: days,
                selectedOffset: controller.selectedDayOffset,
                onSelectOffset: controller.setSelectedDayOffset,
                entriesByDay: entriesByDay,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _WeekHeader extends StatelessWidget {
  final CivilDate startDate;
  final CivilDate endDate;
  final bool isBusy;
  final VoidCallback onPrevWeek;
  final VoidCallback onPrevDay;
  final VoidCallback onToday;
  final VoidCallback onNextDay;
  final VoidCallback onNextWeek;
  final VoidCallback onAddTask;
  final VoidCallback onSchedule;

  const _WeekHeader({
    required this.startDate,
    required this.endDate,
    required this.isBusy,
    required this.onPrevWeek,
    required this.onPrevDay,
    required this.onToday,
    required this.onNextDay,
    required this.onNextWeek,
    required this.onAddTask,
    required this.onSchedule,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 2,
            children: [
              IconButton(
                tooltip: 'Previous week',
                onPressed: onPrevWeek,
                icon: const Icon(Icons.keyboard_double_arrow_left),
              ),
              IconButton(
                tooltip: 'Previous day',
                onPressed: onPrevDay,
                icon: const Icon(Icons.chevron_left),
              ),
              TextButton(
                onPressed: onToday,
                child: const Text('Today'),
              ),
              IconButton(
                tooltip: 'Next day',
                onPressed: onNextDay,
                icon: const Icon(Icons.chevron_right),
              ),
              IconButton(
                tooltip: 'Next week',
                onPressed: onNextWeek,
                icon: const Icon(Icons.keyboard_double_arrow_right),
              ),
              const SizedBox(width: 8),
              Text(
                '${startDate.formatIso()} — ${endDate.formatIso()}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: isBusy ? null : onAddTask,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Task'),
              ),
              FilledButton.tonalIcon(
                onPressed: isBusy ? null : onSchedule,
                icon: const Icon(Icons.auto_fix_high, size: 18),
                label: const Text('Propose Schedule'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DayEntry implements Comparable<_DayEntry> {
  final CivilDate day;
  final CivilDateTime start;
  final CivilDateTime end;
  final String title;
  final String? priority;
  final bool isProtected;
  final bool hasSoftWarning;
  final String? warningReason;
  final int? chunkIndex;

  const _DayEntry({
    required this.day,
    required this.start,
    required this.end,
    required this.title,
    this.priority,
    required this.isProtected,
    this.hasSoftWarning = false,
    this.warningReason,
    this.chunkIndex,
  });

  String get formattedTimeRange {
    final startStr = start.time.formatHhMm();
    final endStr =
        end.date.compareTo(day) > 0 ? '24:00' : end.time.formatHhMm();
    return '$startStr–$endStr';
  }

  @override
  int compareTo(_DayEntry other) => start.compareTo(other.start);
}

Map<CivilDate, List<_DayEntry>> _groupEntriesByDay({
  required List<CivilDate> days,
  required List<ScheduledSlot> slots,
  required List<ProtectedBlock> protectedBlocks,
  required Map<String, Task> taskById,
}) {
  final map = <CivilDate, List<_DayEntry>>{
    for (final d in days) d: <_DayEntry>[],
  };

  void addSpanning({
    required CivilDateTime rawStart,
    required CivilDateTime rawEnd,
    required String title,
    String? priority,
    required bool isProtected,
    bool hasSoftWarning = false,
    String? warningReason,
    int? chunkIndex,
  }) {
    if (rawEnd <= rawStart) return;
    for (final d in days) {
      final dayStart = CivilDateTime(d.year, d.month, d.day);
      final nextDay = d.addDays(1);
      final nextDayStart = CivilDateTime(nextDay.year, nextDay.month, nextDay.day);
      if (rawStart < nextDayStart && rawEnd > dayStart) {
        final clippedStart = rawStart > dayStart ? rawStart : dayStart;
        final clippedEnd = rawEnd < nextDayStart ? rawEnd : nextDayStart;
        map[d]!.add(_DayEntry(
          day: d,
          start: clippedStart,
          end: clippedEnd,
          title: title,
          priority: priority,
          isProtected: isProtected,
          hasSoftWarning: hasSoftWarning,
          warningReason: warningReason,
          chunkIndex: chunkIndex,
        ));
      }
    }
  }

  for (final slot in slots) {
    final task = taskById[slot.taskId];
    addSpanning(
      rawStart: slot.startTime,
      rawEnd: slot.endTime,
      title: task?.description ?? '(Scheduled task)',
      priority: task?.priority,
      isProtected: false,
      hasSoftWarning: slot.hasSoftWarning,
      warningReason: slot.warningReason,
      chunkIndex: slot.chunkIndex,
    );
  }

  for (final block in protectedBlocks) {
    addSpanning(
      rawStart: block.startTime,
      rawEnd: block.endTime,
      title: block.title,
      isProtected: true,
    );
  }

  for (final list in map.values) {
    list.sort();
  }
  return map;
}

class _DesktopWeekColumns extends StatelessWidget {
  final List<CivilDate> days;
  final Map<CivilDate, List<_DayEntry>> entriesByDay;

  const _DesktopWeekColumns({
    required this.days,
    required this.entriesByDay,
  });

  @override
  Widget build(BuildContext context) {
    final today = CivilDate.today();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < days.length; i++) ...[
          if (i > 0) const VerticalDivider(width: 1),
          Expanded(
            child: _DayColumn(
              day: days[i],
              isToday: days[i] == today,
              entries: entriesByDay[days[i]] ?? const [],
            ),
          ),
        ],
      ],
    );
  }
}

class _DayColumn extends StatelessWidget {
  final CivilDate day;
  final bool isToday;
  final List<_DayEntry> entries;

  const _DayColumn({
    required this.day,
    required this.isToday,
    required this.entries,
  });

  static const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dayLabel = _dayNames[day.weekday - 1];

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          color: isToday
              ? cs.primaryContainer.withValues(alpha: 0.45)
              : cs.surfaceContainerLow,
          child: Column(
            children: [
              Text(
                dayLabel,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: isToday ? cs.primary : cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              Text(
                '${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: isToday ? cs.primary : cs.onSurface,
                      fontWeight: isToday ? FontWeight.bold : FontWeight.w500,
                    ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: entries.isEmpty
              ? Center(
                  child: Text(
                    'Free',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(6),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, idx) =>
                      _ScheduleBlockCard(entry: entries[idx]),
                ),
        ),
      ],
    );
  }
}

class _MobileDayView extends StatelessWidget {
  final List<CivilDate> days;
  final int selectedOffset;
  final ValueChanged<int> onSelectOffset;
  final Map<CivilDate, List<_DayEntry>> entriesByDay;

  const _MobileDayView({
    required this.days,
    required this.selectedOffset,
    required this.onSelectOffset,
    required this.entriesByDay,
  });

  static const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final selectedDay = days[selectedOffset.clamp(0, 6)];
    final entries = entriesByDay[selectedDay] ?? const [];

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              for (var i = 0; i < days.length; i++) ...[
                ChoiceChip(
                  label: Text('${_dayNames[days[i].weekday - 1]} ${days[i].day}'),
                  selected: i == selectedOffset,
                  onSelected: (_) => onSelectOffset(i),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: entries.isEmpty
              ? Center(
                  child: Text(
                    'No scheduled blocks for ${selectedDay.formatIso()}',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) =>
                      _ScheduleBlockCard(entry: entries[idx]),
                ),
        ),
      ],
    );
  }
}

class _ScheduleBlockCard extends StatelessWidget {
  final _DayEntry entry;
  const _ScheduleBlockCard({required this.entry});

  (Color bg, Color fg, Color border) _colors(
    ColorScheme cs,
    SequencerColors ext,
  ) {
    if (entry.isProtected) {
      return (cs.surfaceContainerHigh, cs.onSurfaceVariant, cs.outlineVariant);
    }
    return switch (entry.priority) {
      'A' => (ext.indigoTint, ext.onIndigoTint, cs.primary),
      'B' => (ext.lavenderTint, ext.onLavenderTint, cs.tertiary),
      'C' => (ext.mintTint, ext.onMintTint, cs.secondary),
      _ => (ext.skyTint, ext.onSkyTint, cs.primaryContainer),
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = Theme.of(context).extension<SequencerColors>()!;
    final (bg, fg, border) = _colors(cs, ext);
    final timeRange = entry.formattedTimeRange;
    final fullLabel =
        '${entry.priority != null ? "(${entry.priority}) " : ""}${entry.title}';

    final card = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        border: Border(left: BorderSide(color: border, width: 3.5)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  timeRange,
                  style: SequencerTheme.monoStyle.copyWith(
                    fontSize: 11,
                    color: fg.withValues(alpha: 0.85),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (entry.hasSoftWarning)
                Icon(
                  Icons.warning_amber_rounded,
                  size: 15,
                  color: ext.warning,
                ),
              if (entry.isProtected)
                Icon(Icons.lock_outline, size: 14, color: fg),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            fullLabel,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
    );

    final tooltipMsg = entry.warningReason != null
        ? '$timeRange • $fullLabel\nSoft constraint: ${entry.warningReason}'
        : '$timeRange • $fullLabel';
    return Tooltip(
      message: tooltipMsg,
      child: card,
    );
  }
}
