import 'dart:math' as math;
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../models/config.dart';
import '../models/schedule.dart';
import '../models/task.dart';

const int _stepMinutes = 5;
const int _horizonDays = defaultPlanningHorizonDays;
const int _totalSteps = (_horizonDays * 24 * 60) ~/ _stepMinutes; // 4032

const int _cellIdeal = 0;
const int _cellSoft = 1;
const int _cellBlocked = 2;

class _CompiledTimeSlot {
  final String name;
  final int weekdayMask;
  final int startMins;
  final int endMins;
  final SlotType slotType;
  final String? contextFilterLower;
  final String? contextFilterRaw;
  final Strictness strictness;

  const _CompiledTimeSlot({
    required this.name,
    required this.weekdayMask,
    required this.startMins,
    required this.endMins,
    required this.slotType,
    this.contextFilterLower,
    this.contextFilterRaw,
    required this.strictness,
  });

  static List<_CompiledTimeSlot> compileAll(List<TimeSlotConfig> slots) {
    final out = <_CompiledTimeSlot>[];
    for (final slot in slots) {
      try {
        final (start, end) = slot.timeBounds();
        final days = slot.activeWeekdays();
        var mask = 0;
        for (final d in days) {
          mask |= _weekdayBit(d);
        }
        out.add(_CompiledTimeSlot(
          name: slot.name,
          weekdayMask: mask,
          startMins: start.totalMinutes,
          endMins: end.totalMinutes,
          slotType: slot.slotType,
          contextFilterLower: slot.contextFilter?.toLowerCase(),
          contextFilterRaw: slot.contextFilter,
          strictness: slot.strictness,
        ));
      } on ConfigValidationException {
        continue;
      }
    }
    return out;
  }

  bool matches(int minsOfDay, int dayBit, int prevDayBit) {
    if (startMins <= endMins) {
      return (weekdayMask & dayBit) != 0 &&
          minsOfDay >= startMins &&
          minsOfDay < endMins;
    }
    return ((weekdayMask & dayBit) != 0 && minsOfDay >= startMins) ||
        ((weekdayMask & prevDayBit) != 0 && minsOfDay < endMins);
  }
}

int _weekdayBit(int isoWeekday) => 1 << (isoWeekday - 1);

int _prevWeekdayBit(int dayBit) => dayBit == 1 ? (1 << 6) : (dayBit >> 1);

class _GridMeta {
  final Uint16List minsOfDay;
  final Uint8List dayBit;
  final Uint8List prevDayBit;
  final Uint8List baseBlocked;

  /// 1 when `available` slots are configured and this cell lies outside all of them.
  final Uint8List outsideAvailable;

  _GridMeta(int len)
      : minsOfDay = Uint16List(len),
        dayBit = Uint8List(len),
        prevDayBit = Uint8List(len),
        baseBlocked = Uint8List(len),
        outsideAvailable = Uint8List(len);
}

class _AllocatedChunk {
  final int startIdx;
  final int length;
  final bool hasSoft;

  const _AllocatedChunk(this.startIdx, this.length, this.hasSoft);
}

class SchedulerService {
  final AppConfig config;
  final Uuid _uuid;

  const SchedulerService(this.config, {this._uuid = const Uuid()});

  /// Computes a proposed schedule for all open tasks, respecting protected events,
  /// configured time slots, priorities, deadlines, and chunking rules.
  ScheduleProposal proposeSchedule({
    required List<Task> tasks,
    required List<ScheduledSlot> existingSlots,
    required List<ProtectedBlock> protectedBlocks,
    required CivilDateTime now,
  }) {
    final openTasks = tasks.where((t) => !t.completed).toList();
    final taskById = <String, Task>{for (final t in openTasks) t.id: t};
    final gridStart = _roundUpToStep(now, _stepMinutes);

    final compiledSlots = _CompiledTimeSlot.compileAll(config.timeSlots);
    final protectedMask = Uint8List(_totalSteps);

    // Blocks already in progress stay where they are; their time counts toward the task.
    final pinnedSlots = <ScheduledSlot>[];
    final pinnedMinutes = <String, int>{};
    final pinnedCounts = <String, int>{};
    for (final s in existingSlots) {
      if (taskById.containsKey(s.taskId) &&
          s.startTime < now &&
          s.endTime > now) {
        pinnedSlots.add(s);
        pinnedMinutes[s.taskId] =
            (pinnedMinutes[s.taskId] ?? 0) + s.startTime.minutesUntil(s.endTime);
        pinnedCounts[s.taskId] = (pinnedCounts[s.taskId] ?? 0) + 1;
        _markIntervalOccupied(protectedMask, gridStart, s.startTime, s.endTime);
      }
    }

    for (final block in protectedBlocks) {
      _markIntervalOccupied(
        protectedMask,
        gridStart,
        block.startTime,
        block.endTime,
      );
    }

    // `available` slots whitelist time: outside every hard one is blocked,
    // outside every available slot (hard or soft) is a soft-constraint fallback.
    final availableSlots = compiledSlots
        .where((s) => s.slotType == SlotType.available)
        .toList(growable: false);
    final hardAvailableSlots = availableSlots
        .where((s) => s.strictness == Strictness.hard)
        .toList(growable: false);

    final gridMeta = _GridMeta(_totalSteps);
    for (var idx = 0; idx < _totalSteps; idx++) {
      final dt = gridStart.addMinutes(idx * _stepMinutes);
      final mins = dt.hour * 60 + dt.minute;
      final dBit = _weekdayBit(dt.weekday);
      final pBit = _prevWeekdayBit(dBit);
      gridMeta.minsOfDay[idx] = mins;
      gridMeta.dayBit[idx] = dBit;
      gridMeta.prevDayBit[idx] = pBit;

      var blocked = protectedMask[idx] != 0 ||
          dt.isLocalDstGap ||
          dt.addMinutes(_stepMinutes).isLocalDstGap;
      if (!blocked) {
        for (final slot in compiledSlots) {
          if (slot.slotType == SlotType.blocked &&
              slot.strictness == Strictness.hard &&
              slot.matches(mins, dBit, pBit)) {
            blocked = true;
            break;
          }
        }
      }
      if (!blocked &&
          hardAvailableSlots.isNotEmpty &&
          !hardAvailableSlots.any((s) => s.matches(mins, dBit, pBit))) {
        blocked = true;
      }
      if (availableSlots.isNotEmpty &&
          !availableSlots.any((s) => s.matches(mins, dBit, pBit))) {
        gridMeta.outsideAvailable[idx] = 1;
      }
      gridMeta.baseBlocked[idx] = blocked ? 1 : 0;
    }

    // Track effective priorities ('A'..'Z', '[' = unprioritized, sorts after 'Z').
    final effectivePriorities = <String, int>{
      for (final t in openTasks)
        t.id: (t.priority != null && t.priority!.isNotEmpty)
            ? t.priority!.codeUnitAt(0)
            : 0x5B, // '['
    };

    final bumpWarnings = <ScheduleWarning>[];
    var finalSlots = <ScheduledSlot>[];
    var finalWarnings = <ScheduleWarning>[];

    // Allow up to 6 priority-bump passes to resolve deadline pressure.
    for (var pass = 0; pass < 6; pass++) {
      final (slots, warnings, missedDeadlineIds) = _runSinglePass(
        openTasks: openTasks,
        effectivePriorities: effectivePriorities,
        compiledSlots: compiledSlots,
        gridMeta: gridMeta,
        gridStart: gridStart,
        pinnedMinutes: pinnedMinutes,
        pinnedCounts: pinnedCounts,
      );

      finalSlots = [...pinnedSlots, ...slots];
      finalWarnings = warnings;

      if (missedDeadlineIds.isEmpty) break;

      var anyBumped = false;
      for (final taskId in missedDeadlineIds) {
        final prio = effectivePriorities[taskId];
        if (prio != null && prio > 0x41 /* 'A' */) {
          final newPrio = prio == 0x5B ? 0x5A /* 'Z' */ : prio - 1;
          effectivePriorities[taskId] = newPrio;
          anyBumped = true;

          final t = taskById[taskId];
          if (t != null) {
            bumpWarnings.add(ScheduleWarning(
              taskId: t.id,
              taskDescription: t.description,
              message:
                  'Bumped effective priority to (${String.fromCharCode(newPrio)}) to try to meet deadline ${t.dueDate?.formatIso() ?? ''}',
            ));
          }
        }
      }
      if (!anyBumped) break;
    }

    final allWarnings = <ScheduleWarning>[...bumpWarnings, ...finalWarnings];
    final diffs = _computeDiffs(openTasks, existingSlots, finalSlots, now);

    return ScheduleProposal(
      slots: finalSlots,
      diffs: diffs,
      warnings: allWarnings,
    );
  }

  (List<ScheduledSlot>, List<ScheduleWarning>, List<String>) _runSinglePass({
    required List<Task> openTasks,
    required Map<String, int> effectivePriorities,
    required List<_CompiledTimeSlot> compiledSlots,
    required _GridMeta gridMeta,
    required CivilDateTime gridStart,
    required Map<String, int> pinnedMinutes,
    required Map<String, int> pinnedCounts,
  }) {
    final sorted = List<Task>.from(openTasks)
      ..sort((a, b) {
        final pa = effectivePriorities[a.id] ?? 0x5B;
        final pb = effectivePriorities[b.id] ?? 0x5B;
        if (pa != pb) return pa.compareTo(pb);

        final aNoDue = a.dueDate == null;
        final bNoDue = b.dueDate == null;
        if (aNoDue != bNoDue) return aNoDue ? 1 : -1;
        if (a.dueDate != null && b.dueDate != null) {
          final dc = a.dueDate!.compareTo(b.dueDate!);
          if (dc != 0) return dc;
        }
        return a.createdDate.compareTo(b.createdDate);
      });

    final occupied = Uint8List.fromList(gridMeta.baseBlocked);
    final scratchOccupied = Uint8List(_totalSteps);
    final cellStates = Uint8List(_totalSteps);

    final bufferSteps =
        (config.general.defaultBufferMinutes + _stepMinutes - 1) ~/
            _stepMinutes;
    final globalMinChunk = math.max(config.general.defaultMinChunkMinutes, 5);

    final scheduledSlots = <ScheduledSlot>[];
    final warnings = <ScheduleWarning>[];
    final missedDeadlineIds = <String>[];

    for (final task in sorted) {
      final neededMinutes =
          task.durationMinutes - (pinnedMinutes[task.id] ?? 0);
      final totalNeededSteps =
          (neededMinutes + _stepMinutes - 1) ~/ _stepMinutes;
      if (totalNeededSteps <= 0) continue;
      final chunkIndexOffset = pinnedCounts[task.id] ?? 0;

      final minChunkMins = math.max(task.minChunkMinutes ?? globalMinChunk, 5);
      final minChunkSteps = task.isSplittable
          ? math.min(
              (minChunkMins + _stepMinutes - 1) ~/ _stepMinutes,
              totalNeededSteps,
            )
          : totalNeededSteps;

      var pacedMaxSteps = totalNeededSteps;
      if (task.isSplittable && task.dueDate != null) {
        final daysUntilDue = math.min(
          math.max(gridStart.date.daysUntil(task.dueDate!), 0) + 1,
          _horizonDays,
        );
        if (daysUntilDue > 1) {
          pacedMaxSteps = math.min(
            math.max(
              (totalNeededSteps + daysUntilDue - 1) ~/ daysUntilDue,
              minChunkSteps,
            ),
            totalNeededSteps,
          );
        }
      }

      // Precompute cell states for this task (contexts + preferred window).
      final taskContextsLower =
          task.contexts.map((c) => c.toLowerCase()).toList();
      for (var idx = 0; idx < _totalSteps; idx++) {
        if (occupied[idx] != 0) {
          cellStates[idx] = _cellBlocked;
        } else {
          cellStates[idx] = _evaluateCellState(
            gridMeta,
            idx,
            task,
            taskContextsLower,
            compiledSlots,
          );
        }
      }

      var remaining = totalNeededSteps;
      final taskChunks = <_AllocatedChunk>[];
      final bufSteps = math.max(bufferSteps, 0);

      void fillScratchWithChunks({bool blockUsedDays = false}) {
        scratchOccupied.setAll(0, occupied);
        for (final c in taskChunks) {
          if (blockUsedDays) {
            final startDayIdx = math.max(
              c.startIdx - (gridMeta.minsOfDay[c.startIdx] ~/ _stepMinutes),
              0,
            );
            final lastIdx = c.startIdx + c.length - 1;
            final minsIntoDay = gridMeta.minsOfDay[lastIdx];
            final stepsToNextDay = math.max(
              ((24 * 60 - minsIntoDay) + _stepMinutes - 1) ~/ _stepMinutes,
              1,
            );
            final endDayIdx = math.min(lastIdx + stepsToNextDay, _totalSteps);
            scratchOccupied.fillRange(startDayIdx, endDayIdx, 1);
          }
          final start = math.max(c.startIdx - bufSteps, 0);
          final end = math.min(c.startIdx + c.length + bufSteps, _totalSteps);
          scratchOccupied.fillRange(start, end, 1);
        }
      }

      if (pacedMaxSteps < totalNeededSteps) {
        remaining = _allocateRuns(
          availability: cellStates,
          occupied: occupied,
          gridMeta: gridMeta,
          remaining: remaining,
          minChunkSteps: minChunkSteps,
          maxChunkSteps: pacedMaxSteps,
          onePerDay: true,
          isSplittable: task.isSplittable,
          allowSoft: false,
          outChunks: taskChunks,
        );
        if (remaining > 0) {
          fillScratchWithChunks();
          remaining = _allocateRuns(
            availability: cellStates,
            occupied: scratchOccupied,
            gridMeta: gridMeta,
            remaining: remaining,
            minChunkSteps: minChunkSteps,
            maxChunkSteps: totalNeededSteps,
            onePerDay: false,
            isSplittable: task.isSplittable,
            allowSoft: false,
            outChunks: taskChunks,
          );
        }
      } else {
        remaining = _allocateRuns(
          availability: cellStates,
          occupied: occupied,
          gridMeta: gridMeta,
          remaining: remaining,
          minChunkSteps: minChunkSteps,
          maxChunkSteps: totalNeededSteps,
          onePerDay: false,
          isSplittable: task.isSplittable,
          allowSoft: false,
          outChunks: taskChunks,
        );
      }

      // Tier 1: Allow soft constraint violations if anything remains.
      if (remaining > 0) {
        if (pacedMaxSteps < totalNeededSteps) {
          fillScratchWithChunks(blockUsedDays: true);
          remaining = _allocateRuns(
            availability: cellStates,
            occupied: scratchOccupied,
            gridMeta: gridMeta,
            remaining: remaining,
            minChunkSteps: minChunkSteps,
            maxChunkSteps: pacedMaxSteps,
            onePerDay: true,
            isSplittable: task.isSplittable,
            allowSoft: true,
            outChunks: taskChunks,
          );
        }
        if (remaining > 0) {
          fillScratchWithChunks();
          remaining = _allocateRuns(
            availability: cellStates,
            occupied: scratchOccupied,
            gridMeta: gridMeta,
            remaining: remaining,
            minChunkSteps: minChunkSteps,
            maxChunkSteps: totalNeededSteps,
            onePerDay: false,
            isSplittable: task.isSplittable,
            allowSoft: true,
            outChunks: taskChunks,
          );
        }
      }

      taskChunks.sort((a, b) => a.startIdx.compareTo(b.startIdx));

      for (var chunkIdx = 0; chunkIdx < taskChunks.length; chunkIdx++) {
        final chunk = taskChunks[chunkIdx];
        final startWithBuffer = math.max(chunk.startIdx - bufSteps, 0);
        final endWithBuffer =
            math.min(chunk.startIdx + chunk.length + bufSteps, _totalSteps);
        occupied.fillRange(startWithBuffer, endWithBuffer, 1);

        final startTime = gridStart.addMinutes(chunk.startIdx * _stepMinutes);
        final endTime =
            gridStart.addMinutes((chunk.startIdx + chunk.length) * _stepMinutes);

        final softReason = chunk.hasSoft
            ? _collectSoftReasons(
                gridMeta,
                cellStates,
                chunk.startIdx,
                chunk.length,
                task,
                taskContextsLower,
                compiledSlots,
              )
            : null;

        if (softReason != null) {
          warnings.add(ScheduleWarning(
            taskId: task.id,
            taskDescription: task.description,
            message:
                'Soft constraint warning (${startTime.formatShortDayTime()} - ${endTime.time.formatHhMm()}): $softReason',
          ));
        }

        scheduledSlots.add(ScheduledSlot(
          id: _uuid.v4(),
          taskId: task.id,
          startTime: startTime,
          endTime: endTime,
          chunkIndex: chunkIdx + chunkIndexOffset,
          gcalEventId: null,
          hasSoftWarning: softReason != null,
          warningReason: softReason,
        ));
      }

      if (remaining > 0) {
        warnings.add(ScheduleWarning(
          taskId: task.id,
          taskDescription: task.description,
          message:
              'Could not fit ${remaining * _stepMinutes}m within the $_horizonDays-day horizon',
        ));
        if (task.dueDate != null) {
          final due = task.dueDate!;
          final deadlineDt =
              CivilDateTime(due.year, due.month, due.day).addMinutes(24 * 60);
          if (deadlineDt > gridStart) {
            missedDeadlineIds.add(task.id);
          }
        }
      } else if (task.dueDate != null && taskChunks.isNotEmpty) {
        final due = task.dueDate!;
        final deadlineDt =
            CivilDateTime(due.year, due.month, due.day).addMinutes(24 * 60);
        final last = taskChunks.last;
        final lastEnd =
            gridStart.addMinutes((last.startIdx + last.length) * _stepMinutes);
        if (lastEnd > deadlineDt) {
          if (deadlineDt > gridStart) {
            missedDeadlineIds.add(task.id);
          }
          warnings.add(ScheduleWarning(
            taskId: task.id,
            taskDescription: task.description,
            message:
                'Scheduled end (${lastEnd.date.formatIso()} ${lastEnd.time.formatHhMm()}) is past due date ${due.formatIso()}',
          ));
        }
      }
    }

    return (scheduledSlots, warnings, missedDeadlineIds);
  }

  static int _allocateRuns({
    required Uint8List availability,
    required Uint8List occupied,
    required _GridMeta gridMeta,
    required int remaining,
    required int minChunkSteps,
    required int maxChunkSteps,
    required bool onePerDay,
    required bool isSplittable,
    required bool allowSoft,
    required List<_AllocatedChunk> outChunks,
  }) {
    var i = 0;
    final n = availability.length;

    bool isUsable(int idx) {
      if (occupied[idx] != 0) return false;
      final st = availability[idx];
      return st == _cellIdeal || (allowSoft && st == _cellSoft);
    }

    while (i < n && remaining > 0) {
      if (!isUsable(i)) {
        i++;
        continue;
      }

      final runStart = i;
      var runEnd = i;
      while (runEnd < n && isUsable(runEnd)) {
        runEnd++;
      }
      final runLen = runEnd - runStart;

      final needed =
          isSplittable ? math.min(minChunkSteps, remaining) : remaining;
      if (runLen >= needed) {
        final cap = isSplittable
            ? math.min(remaining, math.max(maxChunkSteps, minChunkSteps))
            : remaining;
        final take = math.min(runLen, cap);
        var hasSoft = false;
        for (var k = runStart; k < runStart + take; k++) {
          if (availability[k] == _cellSoft) {
            hasSoft = true;
            break;
          }
        }
        outChunks.add(_AllocatedChunk(runStart, take, hasSoft));
        remaining -= take;

        if (onePerDay && remaining > 0) {
          final lastTakenIdx = runStart + take - 1;
          final minsIntoDay = gridMeta.minsOfDay[lastTakenIdx];
          final stepsToNextDay = math.max(
            ((24 * 60 - minsIntoDay) + _stepMinutes - 1) ~/ _stepMinutes,
            1,
          );
          i = lastTakenIdx + stepsToNextDay;
        } else {
          i = runStart + take;
        }
      } else {
        i = runEnd;
      }
    }

    return remaining;
  }

  static int _evaluateCellState(
    _GridMeta meta,
    int idx,
    Task task,
    List<String> taskContextsLower,
    List<_CompiledTimeSlot> compiledSlots,
  ) {
    if (meta.baseBlocked[idx] != 0) return _cellBlocked;

    final mins = meta.minsOfDay[idx];
    final dBit = meta.dayBit[idx];
    final pBit = meta.prevDayBit[idx];
    var isSoft = false;

    for (final slot in compiledSlots) {
      if (!slot.matches(mins, dBit, pBit)) continue;

      switch (slot.slotType) {
        case SlotType.blocked:
          if (slot.strictness == Strictness.hard) return _cellBlocked;
          isSoft = true;
        case SlotType.context:
          final reqCtx = slot.contextFilterLower;
          if (reqCtx != null && !taskContextsLower.contains(reqCtx)) {
            if (slot.strictness == Strictness.hard) return _cellBlocked;
            isSoft = true;
          }
        case SlotType.available:
          break;
      }
    }

    if (meta.outsideAvailable[idx] != 0) isSoft = true;

    if (!isSoft && task.preferredWindow != null) {
      final win = task.preferredWindow!;
      if (!win.contains(ClockTime(mins ~/ 60, mins % 60))) {
        isSoft = true;
      }
    }

    return isSoft ? _cellSoft : _cellIdeal;
  }

  static String? _collectSoftReasons(
    _GridMeta meta,
    Uint8List states,
    int startIdx,
    int length,
    Task task,
    List<String> taskContextsLower,
    List<_CompiledTimeSlot> compiledSlots,
  ) {
    final chunkReasons = <String>[];
    final cellReasons = <String>[];

    for (var idx = startIdx; idx < startIdx + length; idx++) {
      if (states[idx] != _cellSoft) continue;
      cellReasons.clear();

      final mins = meta.minsOfDay[idx];
      final dBit = meta.dayBit[idx];
      final pBit = meta.prevDayBit[idx];

      for (final slot in compiledSlots) {
        if (!slot.matches(mins, dBit, pBit)) continue;
        if (slot.slotType == SlotType.blocked &&
            slot.strictness == Strictness.soft) {
          cellReasons.add("inside soft-blocked slot '${slot.name}'");
        } else if (slot.slotType == SlotType.context &&
            slot.strictness == Strictness.soft &&
            slot.contextFilterLower != null) {
          if (!taskContextsLower.contains(slot.contextFilterLower)) {
            cellReasons.add(
              "slot '${slot.name}' prefers @${slot.contextFilterRaw}",
            );
          }
        }
      }

      if (meta.outsideAvailable[idx] != 0) {
        cellReasons.add('outside configured available slots');
      }

      if (task.preferredWindow != null) {
        final win = task.preferredWindow!;
        if (!win.contains(ClockTime(mins ~/ 60, mins % 60))) {
          cellReasons.add(
            'outside preferred window ${win.start.formatHhMm()}-${win.end.formatHhMm()}',
          );
        }
      }

      if (cellReasons.isNotEmpty) {
        final joined = cellReasons.join(', ');
        if (!chunkReasons.contains(joined)) {
          chunkReasons.add(joined);
        }
      }
    }

    return chunkReasons.isEmpty ? null : chunkReasons.join('; ');
  }

  static CivilDateTime _roundUpToStep(CivilDateTime dt, int stepMins) {
    final totalMins = dt.hour * 60 + dt.minute;
    final rem = totalMins % stepMins;
    final addMins = (rem == 0 && dt.second == 0) ? 0 : (stepMins - rem);
    final base = CivilDateTime(dt.year, dt.month, dt.day, dt.hour, dt.minute);
    return base.addMinutes(addMins);
  }

  static void _markIntervalOccupied(
    Uint8List occupied,
    CivilDateTime gridStart,
    CivilDateTime start,
    CivilDateTime end,
  ) {
    if (end <= gridStart) return;
    final startOffset = math.max(gridStart.minutesUntil(start), 0);
    final endOffset = math.max(gridStart.minutesUntil(end), 0);

    final startIdx = math.min(startOffset ~/ _stepMinutes, occupied.length);
    final endIdx = math.min(
      (endOffset + _stepMinutes - 1) ~/ _stepMinutes,
      occupied.length,
    );
    if (startIdx < endIdx) {
      occupied.fillRange(startIdx, endIdx, 1);
    }
  }

  static List<ScheduleDiff> _computeDiffs(
    List<Task> openTasks,
    List<ScheduledSlot> oldSlots,
    List<ScheduledSlot> newSlots,
    CivilDateTime now,
  ) {
    // Only current/future blocks are compared; finished blocks are kept as history.
    final oldByTask = <String, List<ScheduledSlot>>{};
    final pastByTask = <String, List<ScheduledSlot>>{};
    for (final s in oldSlots) {
      final target = s.endTime > now ? oldByTask : pastByTask;
      (target[s.taskId] ??= []).add(s);
    }
    for (final list in [...oldByTask.values, ...pastByTask.values]) {
      list.sort((a, b) => a.startTime.compareTo(b.startTime));
    }

    final newByTask = <String, List<ScheduledSlot>>{};
    for (final s in newSlots) {
      (newByTask[s.taskId] ??= []).add(s);
    }
    for (final list in newByTask.values) {
      list.sort((a, b) => a.startTime.compareTo(b.startTime));
    }

    final diffs = <ScheduleDiff>[];
    for (final task in openTasks) {
      final oldList = oldByTask[task.id];
      final newList = newByTask[task.id];

      final pastList = pastByTask[task.id];
      if (oldList == null && newList != null && pastList != null) {
        diffs.add(ScheduleDiff(
          taskId: task.id,
          taskDescription: task.description,
          kind: DiffKind.moved,
          oldSummary: formatSlotsSummary(pastList),
          newSummary: formatSlotsSummary(newList),
          reason: 'Rescheduled: an earlier block ended without the task being marked complete',
        ));
      } else if (oldList == null && newList != null) {
        diffs.add(ScheduleDiff(
          taskId: task.id,
          taskDescription: task.description,
          kind: DiffKind.added,
          newSummary: formatSlotsSummary(newList),
          reason: newList.length > 1
              ? 'Newly scheduled (split into ${newList.length} chunks)'
              : 'Newly scheduled in earliest available slot',
        ));
      } else if (oldList != null && newList == null) {
        diffs.add(ScheduleDiff(
          taskId: task.id,
          taskDescription: task.description,
          kind: DiffKind.deferred,
          oldSummary: formatSlotsSummary(oldList),
          reason:
              'Deferred: no available slot within horizon after higher-priority tasks',
        ));
      } else if (oldList != null && newList != null) {
        var same = oldList.length == newList.length;
        if (same) {
          for (var i = 0; i < oldList.length; i++) {
            if (oldList[i].startTime != newList[i].startTime ||
                oldList[i].endTime != newList[i].endTime) {
              same = false;
              break;
            }
          }
        }
        if (!same) {
          final (kind, reason) = oldList.length != newList.length
              ? (
                  DiffKind.resizedOrSplit,
                  'Re-chunked (${oldList.length} -> ${newList.length} blocks) to fit around higher-priority tasks',
                )
              : (
                  DiffKind.moved,
                  'Moved to accommodate higher-priority tasks or updated constraints',
                );

          diffs.add(ScheduleDiff(
            taskId: task.id,
            taskDescription: task.description,
            kind: kind,
            oldSummary: formatSlotsSummary(oldList),
            newSummary: formatSlotsSummary(newList),
            reason: reason,
          ));
        }
      }
    }

    return diffs;
  }

  static String formatSlotsSummary(List<ScheduledSlot> slots) {
    return slots.map((s) {
      final endStr = s.endTime.date != s.startTime.date
          ? s.endTime.formatShortDayTime()
          : s.endTime.time.formatHhMm();
      return '${s.startTime.formatShortDayTime()}-$endStr';
    }).join(', ');
  }
}
