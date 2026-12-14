import 'task.dart';

/// Default scheduling & Google Calendar sync planning horizon in days.
const int defaultPlanningHorizonDays = 14;

/// Timezone-naive civil date-time (`YYYY-MM-DDTHH:MM:SS`).
/// Backed by a UTC [DateTime] for exact calendar-minute arithmetic without DST drift.
class CivilDateTime implements Comparable<CivilDateTime> {
  final DateTime _utc;

  CivilDateTime(int year, int month, int day, [int hour = 0, int minute = 0, int second = 0])
      : _utc = DateTime.utc(year, month, day, hour, minute, second);

  CivilDateTime._raw(this._utc);

  factory CivilDateTime.nowLocal() {
    final now = DateTime.now();
    return CivilDateTime(now.year, now.month, now.day, now.hour, now.minute, now.second);
  }

  factory CivilDateTime.fromDateAndTime(CivilDate date, ClockTime time) =>
      CivilDateTime(date.year, date.month, date.day, time.hour, time.minute);

  factory CivilDateTime.parseIso(String input) {
    final s = input.trim();
    // Expect YYYY-MM-DDTHH:MM:SS (or YYYY-MM-DDTHH:MM)
    final tIdx = s.indexOf('T');
    if (tIdx != 10) {
      throw FormatException("Invalid CivilDateTime '$input'");
    }
    final date = CivilDate.parseIso(s.substring(0, 10));
    final timePart = s.substring(11);
    final parts = timePart.split(':');
    if (parts.length < 2 || parts.length > 3) {
      throw FormatException("Invalid CivilDateTime '$input'");
    }
    final hh = int.parse(parts[0]);
    final mm = int.parse(parts[1]);
    final ss = parts.length == 3 ? int.parse(parts[2]) : 0;
    if (hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59) {
      throw FormatException("Invalid CivilDateTime '$input'");
    }
    return CivilDateTime(date.year, date.month, date.day, hh, mm, ss);
  }

  int get year => _utc.year;
  int get month => _utc.month;
  int get day => _utc.day;
  int get hour => _utc.hour;
  int get minute => _utc.minute;
  int get second => _utc.second;

  /// ISO-8601 weekday: 1 = Monday .. 7 = Sunday.
  int get weekday => _utc.weekday;

  CivilDate get date => CivilDate(year, month, day);
  ClockTime get time => ClockTime(hour, minute);

  CivilDateTime addMinutes(int minutes) =>
      CivilDateTime._raw(_utc.add(Duration(minutes: minutes)));

  int minutesUntil(CivilDateTime other) =>
      other._utc.difference(_utc).inMinutes;

  /// Returns true if this wall-clock time falls in a local timezone spring-forward gap.
  bool get isLocalDstGap {
    final local = DateTime(year, month, day, hour, minute, second);
    return local.year != year ||
        local.month != month ||
        local.day != day ||
        local.hour != hour ||
        local.minute != minute;
  }

  /// Formats as `YYYY-MM-DDTHH:MM:SS` for SQLite storage.
  String formatIso() =>
      '${date.formatIso()}T${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}:${second.toString().padLeft(2, '0')}';

  String formatShortDayTime() {
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final dayName = names[weekday - 1];
    return '$dayName ${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')} ${time.formatHhMm()}';
  }

  /// Converts this civil wall-clock time to an RFC3339 string with local UTC offset.
  String toLocalRfc3339() {
    var candidate = this;
    for (var step = 0; step <= 36; step++) {
      if (!candidate.isLocalDstGap) {
        final local = DateTime(
          candidate.year,
          candidate.month,
          candidate.day,
          candidate.hour,
          candidate.minute,
          candidate.second,
        );
        final offset = local.timeZoneOffset;
        final sign = offset.isNegative ? '-' : '+';
        final absMins = offset.inMinutes.abs();
        final offH = (absMins ~/ 60).toString().padLeft(2, '0');
        final offM = (absMins % 60).toString().padLeft(2, '0');
        return '${candidate.formatIso()}$sign$offH:$offM';
      }
      candidate = candidate.addMinutes(5);
    }
    return '${formatIso()}+00:00';
  }

  @override
  int compareTo(CivilDateTime other) => _utc.compareTo(other._utc);

  bool operator <(CivilDateTime other) => _utc.isBefore(other._utc);
  bool operator <=(CivilDateTime other) => !other._utc.isBefore(_utc);
  bool operator >(CivilDateTime other) => _utc.isAfter(other._utc);
  bool operator >=(CivilDateTime other) => !other._utc.isAfter(_utc);

  @override
  bool operator ==(Object other) =>
      other is CivilDateTime && _utc == other._utc;

  @override
  int get hashCode => _utc.hashCode;

  @override
  String toString() => formatIso();
}

/// A concrete scheduled time block assigned to a task (or a chunk of a split task).
class ScheduledSlot {
  final String id;
  final String taskId;
  final CivilDateTime startTime;
  final CivilDateTime endTime;
  final int chunkIndex;
  final String? gcalEventId;
  final bool hasSoftWarning;
  final String? warningReason;

  const ScheduledSlot({
    required this.id,
    required this.taskId,
    required this.startTime,
    required this.endTime,
    required this.chunkIndex,
    this.gcalEventId,
    required this.hasSoftWarning,
    this.warningReason,
  });

  ScheduledSlot copyWith({
    String? id,
    String? taskId,
    CivilDateTime? startTime,
    CivilDateTime? endTime,
    int? chunkIndex,
    String? gcalEventId,
    bool clearGcalEventId = false,
    bool? hasSoftWarning,
    String? warningReason,
  }) {
    return ScheduledSlot(
      id: id ?? this.id,
      taskId: taskId ?? this.taskId,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      chunkIndex: chunkIndex ?? this.chunkIndex,
      gcalEventId:
          clearGcalEventId ? null : (gcalEventId ?? this.gcalEventId),
      hasSoftWarning: hasSoftWarning ?? this.hasSoftWarning,
      warningReason: warningReason ?? this.warningReason,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'task_id': taskId,
        'start_time': startTime.formatIso(),
        'end_time': endTime.formatIso(),
        'chunk_index': chunkIndex,
        'gcal_event_id': gcalEventId,
        'has_soft_warning': hasSoftWarning,
        'warning_reason': warningReason,
      };

  factory ScheduledSlot.fromJson(Map<String, dynamic> json) {
    return ScheduledSlot(
      id: json['id'] as String,
      taskId: json['task_id'] as String,
      startTime: CivilDateTime.parseIso(json['start_time'] as String),
      endTime: CivilDateTime.parseIso(json['end_time'] as String),
      chunkIndex: (json['chunk_index'] as num).toInt(),
      gcalEventId: json['gcal_event_id'] as String?,
      hasSoftWarning: (json['has_soft_warning'] as bool?) ?? false,
      warningReason: json['warning_reason'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ScheduledSlot &&
      id == other.id &&
      taskId == other.taskId &&
      startTime == other.startTime &&
      endTime == other.endTime &&
      chunkIndex == other.chunkIndex &&
      gcalEventId == other.gcalEventId &&
      hasSoftWarning == other.hasSoftWarning &&
      warningReason == other.warningReason;

  @override
  int get hashCode => Object.hash(
        id,
        taskId,
        startTime,
        endTime,
        chunkIndex,
        gcalEventId,
        hasSoftWarning,
        warningReason,
      );
}

/// An external protected event (e.g., a Google Calendar meeting not owned by Sequencer).
class ProtectedBlock {
  final String title;
  final CivilDateTime startTime;
  final CivilDateTime endTime;

  const ProtectedBlock({
    required this.title,
    required this.startTime,
    required this.endTime,
  });
}

enum DiffKind {
  added,
  moved,
  resizedOrSplit,
  deferred,
}

class ScheduleDiff {
  final String taskId;
  final String taskDescription;
  final DiffKind kind;
  final String? oldSummary;
  final String? newSummary;
  final String reason;

  const ScheduleDiff({
    required this.taskId,
    required this.taskDescription,
    required this.kind,
    this.oldSummary,
    this.newSummary,
    required this.reason,
  });
}

class ScheduleWarning {
  final String taskId;
  final String taskDescription;
  final String message;

  const ScheduleWarning({
    required this.taskId,
    required this.taskDescription,
    required this.message,
  });
}

class ScheduleProposal {
  final List<ScheduledSlot> slots;
  final List<ScheduleDiff> diffs;
  final List<ScheduleWarning> warnings;

  const ScheduleProposal({
    required this.slots,
    required this.diffs,
    required this.warnings,
  });
}

