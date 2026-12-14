import 'package:flutter_test/flutter_test.dart';
import 'package:sequencer/models/config.dart';
import 'package:sequencer/models/schedule.dart';
import 'package:sequencer/models/task.dart';
import 'package:sequencer/services/scheduler_service.dart';

AppConfig _sampleConfig() {
  final defaults = AppConfig.defaults();
  return AppConfig(
    general: defaults.general.copyWith(
      defaultBufferMinutes: 0,
      defaultMinChunkMinutes: 15,
    ),
    googleCalendar: defaults.googleCalendar,
    timeSlots: const [
      TimeSlotConfig(
        name: 'sleep',
        days: 'Mon-Sun',
        start: '23:00',
        end: '07:00',
        slotType: SlotType.blocked,
        strictness: Strictness.hard,
      ),
    ],
  );
}

void main() {
  group('SchedulerService', () {
    test('respects hard sleep block and priority order', () {
      final scheduler = SchedulerService(_sampleConfig());
      final low = Task.parseTodoLine('(C) Low priority task dur:1h', TaskSource.cli);
      final high = Task.parseTodoLine('(A) Urgent task dur:1h', TaskSource.cli);
      final now = CivilDateTime(2026, 12, 7, 6, 0);

      final proposal = scheduler.proposeSchedule(
        tasks: [low, high],
        existingSlots: const [],
        protectedBlocks: const [],
        now: now,
      );

      expect(proposal.slots.length, 2);
      final highSlot = proposal.slots.firstWhere((s) => s.taskId == high.id);
      final lowSlot = proposal.slots.firstWhere((s) => s.taskId == low.id);

      expect(highSlot.startTime.time, const ClockTime(7, 0));
      expect(highSlot.endTime.time, const ClockTime(8, 0));
      expect(lowSlot.startTime.time, const ClockTime(8, 0));
    });

    test('splits long task around protected calendar meeting', () {
      final scheduler = SchedulerService(_sampleConfig());
      final task =
          Task.parseTodoLine('(A) Deep work dur:2h split:yes', TaskSource.cli);
      final now = CivilDateTime(2026, 12, 7, 9, 0);
      final meeting = ProtectedBlock(
        title: 'Team Standup',
        startTime: CivilDateTime(2026, 12, 7, 10, 0),
        endTime: CivilDateTime(2026, 12, 7, 11, 0),
      );

      final proposal = scheduler.proposeSchedule(
        tasks: [task],
        existingSlots: const [],
        protectedBlocks: [meeting],
        now: now,
      );

      expect(proposal.slots.length, 2);
      expect(proposal.slots[0].startTime.time, const ClockTime(9, 0));
      expect(proposal.slots[0].endTime.time, const ClockTime(10, 0));
      expect(proposal.slots[1].startTime.time, const ClockTime(11, 0));
      expect(proposal.slots[1].endTime.time, const ClockTime(12, 0));
    });

    test('collects soft constraint warning when fallback is needed', () {
      final base = _sampleConfig();
      final cfg = base.copyWith(
        timeSlots: [
          ...base.timeSlots,
          const TimeSlotConfig(
            name: 'work',
            days: 'Mon-Sun',
            start: '07:00',
            end: '23:00',
            slotType: SlotType.context,
            contextFilter: 'work',
            strictness: Strictness.soft,
          ),
        ],
      );
      final scheduler = SchedulerService(cfg);
      final task = Task.parseTodoLine('(A) Errand @home dur:30m', TaskSource.cli);
      final now = CivilDateTime(2026, 12, 7, 8, 0);

      final proposal = scheduler.proposeSchedule(
        tasks: [task],
        existingSlots: const [],
        protectedBlocks: const [],
        now: now,
      );

      expect(proposal.slots.length, 1);
      expect(proposal.slots[0].hasSoftWarning, isTrue);
      expect(proposal.slots[0].warningReason, contains('prefers @work'));
    });

    test('paces splittable task chunks across days until deadline', () {
      final scheduler = SchedulerService(_sampleConfig());
      final task = Task.parseTodoLine(
        '(A) Big project dur:4h split:yes due:2026-12-10',
        TaskSource.cli,
      );
      final now = CivilDateTime(2026, 12, 7, 9, 0);

      final proposal = scheduler.proposeSchedule(
        tasks: [task],
        existingSlots: const [],
        protectedBlocks: const [],
        now: now,
      );

      expect(proposal.slots.length, 4);
      for (var i = 0; i < proposal.slots.length; i++) {
        final s = proposal.slots[i];
        expect(s.startTime.minutesUntil(s.endTime), 60);
        expect(s.startTime.date, CivilDate(2026, 12, 7 + i));
      }
    });

    test('does not emit redundant bump warnings for already-overdue tasks', () {
      final scheduler = SchedulerService(_sampleConfig());
      final task = Task.parseTodoLine(
        '(C) Overdue task dur:30m due:2026-12-01',
        TaskSource.cli,
      );
      final now = CivilDateTime(2026, 12, 7, 9, 0);

      final proposal = scheduler.proposeSchedule(
        tasks: [task],
        existingSlots: const [],
        protectedBlocks: const [],
        now: now,
      );

      expect(proposal.slots.length, 1);
      expect(
        proposal.warnings.where((w) => w.message.contains('Bumped effective priority')),
        isEmpty,
      );
      expect(
        proposal.warnings.where((w) => w.message.contains('past due date')),
        hasLength(1),
      );
    });

    test('paces multi-day tasks even when usable run crosses midnight', () {
      final defaults = AppConfig.defaults();
      final cfg = AppConfig(
        general: defaults.general.copyWith(
          defaultBufferMinutes: 0,
          defaultMinChunkMinutes: 15,
        ),
        googleCalendar: defaults.googleCalendar,
        timeSlots: const [],
      );
      final scheduler = SchedulerService(cfg);
      final task = Task.parseTodoLine(
        '(A) Continuous horizon dur:4h split:yes due:2026-12-10',
        TaskSource.cli,
      );
      final now = CivilDateTime(2026, 12, 7, 9, 0);

      final proposal = scheduler.proposeSchedule(
        tasks: [task],
        existingSlots: const [],
        protectedBlocks: const [],
        now: now,
      );

      expect(proposal.slots.length, 4);
      for (var i = 0; i < proposal.slots.length; i++) {
        expect(proposal.slots[i].startTime.date, CivilDate(2026, 12, 7 + i));
        expect(
          proposal.slots[i].startTime.minutesUntil(proposal.slots[i].endTime),
          60,
        );
      }
    });

    test('enforces buffer both before and after scheduled slots', () {
      final defaults = AppConfig.defaults();
      final cfg = AppConfig(
        general: defaults.general.copyWith(
          defaultBufferMinutes: 10,
          defaultMinChunkMinutes: 15,
        ),
        googleCalendar: defaults.googleCalendar,
        timeSlots: const [
          TimeSlotConfig(
            name: 'sleep',
            days: 'Mon-Sun',
            start: '23:00',
            end: '07:00',
            slotType: SlotType.blocked,
            strictness: Strictness.hard,
          ),
        ],
      );
      final scheduler = SchedulerService(cfg);
      final windowed = Task.parseTodoLine(
        '(A) Windowed dur:30m window:10:00-12:00',
        TaskSource.cli,
      );
      final earlier = Task.parseTodoLine(
        '(B) Earlier dur:1h split:no',
        TaskSource.cli,
      );
      final now = CivilDateTime(2026, 12, 7, 9, 0);

      final proposal = scheduler.proposeSchedule(
        tasks: [windowed, earlier],
        existingSlots: const [],
        protectedBlocks: const [],
        now: now,
      );

      final windowedSlot =
          proposal.slots.firstWhere((s) => s.taskId == windowed.id);
      final earlierSlot =
          proposal.slots.firstWhere((s) => s.taskId == earlier.id);

      expect(windowedSlot.startTime, CivilDateTime(2026, 12, 7, 10, 0));
      expect(
        earlierSlot.endTime.minutesUntil(windowedSlot.startTime) >= 10 ||
            windowedSlot.endTime.minutesUntil(earlierSlot.startTime) >= 10,
        isTrue,
      );
    });

    test('does not mark task ending at 24:00 on due date as overdue', () {
      final defaults = AppConfig.defaults();
      final cfg = AppConfig(
        general: defaults.general.copyWith(
          defaultBufferMinutes: 0,
          defaultMinChunkMinutes: 15,
        ),
        googleCalendar: defaults.googleCalendar,
        timeSlots: const [],
      );
      final scheduler = SchedulerService(cfg);
      final task = Task.parseTodoLine(
        '(A) Midnight finish dur:1h due:2026-12-07',
        TaskSource.cli,
      );
      final now = CivilDateTime(2026, 12, 7, 23, 0);

      final proposal = scheduler.proposeSchedule(
        tasks: [task],
        existingSlots: const [],
        protectedBlocks: const [],
        now: now,
      );

      expect(proposal.slots.single.endTime, CivilDateTime(2026, 12, 8, 0, 0));
      expect(
        proposal.warnings.where((w) => w.message.contains('past due date')),
        isEmpty,
      );
    });

    test('keeps an in-progress block in place and schedules only the remainder', () {
      final scheduler = SchedulerService(_sampleConfig());
      final task = Task.parseTodoLine('(A) Deep work dur:2h', TaskSource.cli);
      final inProgress = ScheduledSlot(
        id: 'running',
        taskId: task.id,
        startTime: CivilDateTime(2026, 12, 7, 9, 0),
        endTime: CivilDateTime(2026, 12, 7, 10, 0),
        chunkIndex: 0,
        gcalEventId: 'ev-running',
        hasSoftWarning: false,
      );

      final proposal = scheduler.proposeSchedule(
        tasks: [task],
        existingSlots: [inProgress],
        protectedBlocks: const [],
        now: CivilDateTime(2026, 12, 7, 9, 30),
      );

      expect(proposal.slots.first, inProgress);
      final rest = proposal.slots.skip(1).toList();
      final restMinutes = rest.fold<int>(
        0,
        (sum, s) => sum + s.startTime.minutesUntil(s.endTime),
      );
      expect(restMinutes, 60);
      expect(rest.first.startTime, CivilDateTime(2026, 12, 7, 10, 0));
      expect(rest.first.chunkIndex, 1);
    });

    test('ignores finished blocks when diffing and explains the reschedule', () {
      final scheduler = SchedulerService(_sampleConfig());
      final task = Task.parseTodoLine('(A) Missed dur:1h', TaskSource.cli);
      final finished = ScheduledSlot(
        id: 'done',
        taskId: task.id,
        startTime: CivilDateTime(2026, 12, 7, 8, 0),
        endTime: CivilDateTime(2026, 12, 7, 9, 0),
        chunkIndex: 0,
        hasSoftWarning: false,
      );
      final proposal = scheduler.proposeSchedule(
        tasks: [task],
        existingSlots: [finished],
        protectedBlocks: const [],
        now: CivilDateTime(2026, 12, 7, 10, 0),
      );
      expect(proposal.slots.map((s) => s.id), isNot(contains('done')));
      final diff = proposal.diffs.single;
      expect(diff.kind, DiffKind.moved);
      expect(diff.reason, contains('earlier block ended'));
    });

    AppConfig availableConfig(Strictness strictness) => _sampleConfig()
        .copyWith(timeSlots: [
      ..._sampleConfig().timeSlots,
      TimeSlotConfig(
        name: 'evening',
        days: 'Mon-Sun',
        start: '18:00',
        end: '20:00',
        slotType: SlotType.available,
        strictness: strictness,
      ),
    ]);

    test('soft available slot is preferred over other free time', () {
      final scheduler = SchedulerService(availableConfig(Strictness.soft));
      final task = Task.parseTodoLine('(A) Evening task dur:1h', TaskSource.cli);
      final proposal = scheduler.proposeSchedule(
        tasks: [task],
        existingSlots: const [],
        protectedBlocks: const [],
        now: CivilDateTime(2026, 12, 7, 9, 0),
      );
      final slot = proposal.slots.single;
      expect(slot.startTime, CivilDateTime(2026, 12, 7, 18, 0));
      expect(slot.hasSoftWarning, isFalse);
    });

    test('soft available slot falls back with a warning when task cannot fit', () {
      final scheduler = SchedulerService(availableConfig(Strictness.soft));
      final task = Task.parseTodoLine(
        '(A) Long atomic task dur:3h split:no',
        TaskSource.cli,
      );
      final proposal = scheduler.proposeSchedule(
        tasks: [task],
        existingSlots: const [],
        protectedBlocks: const [],
        now: CivilDateTime(2026, 12, 7, 9, 0),
      );
      final slot = proposal.slots.single;
      expect(slot.startTime, CivilDateTime(2026, 12, 7, 9, 0));
      expect(slot.hasSoftWarning, isTrue);
      expect(slot.warningReason, contains('outside configured available slots'));
    });

    test('hard available slot blocks all time outside it', () {
      final scheduler = SchedulerService(availableConfig(Strictness.hard));
      final fits = Task.parseTodoLine('(A) Fits dur:1h', TaskSource.cli);
      final tooLong = Task.parseTodoLine(
        '(B) Too long dur:3h split:no',
        TaskSource.cli,
      );
      final proposal = scheduler.proposeSchedule(
        tasks: [fits, tooLong],
        existingSlots: const [],
        protectedBlocks: const [],
        now: CivilDateTime(2026, 12, 7, 9, 0),
      );
      expect(proposal.slots.single.taskId, fits.id);
      expect(proposal.slots.single.startTime, CivilDateTime(2026, 12, 7, 18, 0));
      expect(
        proposal.warnings.any(
          (w) => w.taskId == tooLong.id && w.message.contains('Could not fit'),
        ),
        isTrue,
      );
    });
  });
}

