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
  });
}

