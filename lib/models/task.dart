import 'package:uuid/uuid.dart';

/// Maximum allowed task duration in minutes (30 days) to prevent arithmetic overflow and grid exhaustion.
const int maxDurationMinutes = 30 * 24 * 60;

/// Strips control and escape characters so untrusted text cannot inject control sequences.
String sanitizeText(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if (rune == 0x0A || rune == 0x0D || rune == 0x09) {
      buffer.writeCharCode(0x20);
    } else if (!_isControlRune(rune)) {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

bool _isControlRune(int rune) =>
    (rune >= 0x00 && rune <= 0x1F) || (rune >= 0x7F && rune <= 0x9F);

class TaskParseException implements Exception {
  final String message;
  const TaskParseException(this.message);

  @override
  String toString() => message;
}

/// Timezone-naive HH:MM clock time.
class ClockTime implements Comparable<ClockTime> {
  final int hour;
  final int minute;

  const ClockTime(this.hour, this.minute);

  int get totalMinutes => hour * 60 + minute;

  String formatHhMm() =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  static ClockTime parseHhMm(String input) {
    final trimmed = input.trim();
    final parts = trimmed.split(':');
    if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) {
      throw TaskParseException("Invalid time '$input' (expected HH:MM)");
    }
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      throw TaskParseException("Invalid time '$input' (expected HH:MM)");
    }
    return ClockTime(h, m);
  }

  @override
  int compareTo(ClockTime other) => totalMinutes.compareTo(other.totalMinutes);

  @override
  bool operator ==(Object other) =>
      other is ClockTime && hour == other.hour && minute == other.minute;

  @override
  int get hashCode => Object.hash(hour, minute);

  @override
  String toString() => formatHhMm();
}

/// Timezone-naive YYYY-MM-DD civil date.
class CivilDate implements Comparable<CivilDate> {
  final int year;
  final int month;
  final int day;

  const CivilDate(this.year, this.month, this.day);

  factory CivilDate.today() {
    final now = DateTime.now();
    return CivilDate(now.year, now.month, now.day);
  }

  factory CivilDate.fromDateTime(DateTime dt) =>
      CivilDate(dt.year, dt.month, dt.day);

  DateTime toUtcMidnight() => DateTime.utc(year, month, day);

  /// ISO-8601 weekday: 1 = Monday .. 7 = Sunday.
  int get weekday => toUtcMidnight().weekday;

  CivilDate addDays(int days) {
    final next = DateTime.utc(year, month, day + days);
    return CivilDate(next.year, next.month, next.day);
  }

  int daysUntil(CivilDate other) =>
      other.toUtcMidnight().difference(toUtcMidnight()).inDays;

  String formatIso() =>
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';

  static CivilDate parseIso(String input) {
    final trimmed = input.trim();
    final parts = trimmed.split('-');
    if (parts.length != 3 ||
        parts[0].length != 4 ||
        parts[1].length != 2 ||
        parts[2].length != 2) {
      throw TaskParseException(
        "Invalid date format '$input' (expected YYYY-MM-DD)",
      );
    }
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null || m < 1 || m > 12 || d < 1) {
      throw TaskParseException(
        "Invalid date format '$input' (expected YYYY-MM-DD)",
      );
    }
    final check = DateTime.utc(y, m, d);
    if (check.year != y || check.month != m || check.day != d) {
      throw TaskParseException(
        "Invalid date format '$input' (expected YYYY-MM-DD)",
      );
    }
    return CivilDate(y, m, d);
  }

  @override
  int compareTo(CivilDate other) {
    final yc = year.compareTo(other.year);
    if (yc != 0) return yc;
    final mc = month.compareTo(other.month);
    if (mc != 0) return mc;
    return day.compareTo(other.day);
  }

  @override
  bool operator ==(Object other) =>
      other is CivilDate &&
      year == other.year &&
      month == other.month &&
      day == other.day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() => formatIso();
}

class TimeWindow {
  final ClockTime start;
  final ClockTime end;

  const TimeWindow({required this.start, required this.end});

  bool contains(ClockTime t) {
    if (start.totalMinutes <= end.totalMinutes) {
      return t.totalMinutes >= start.totalMinutes &&
          t.totalMinutes < end.totalMinutes;
    }
    return t.totalMinutes >= start.totalMinutes ||
        t.totalMinutes < end.totalMinutes;
  }

  @override
  bool operator ==(Object other) =>
      other is TimeWindow && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);
}

enum TaskSource {
  cli('cli'),
  tui('tui'),
  gui('gui'),
  gcal('gcal');

  final String wireValue;
  const TaskSource(this.wireValue);

  static TaskSource fromWire(String value) {
    return switch (value) {
      'tui' => TaskSource.tui,
      'gui' => TaskSource.gui,
      'gcal' => TaskSource.gcal,
      _ => TaskSource.cli,
    };
  }
}

class Task {
  final String id;
  final String description;
  final String? priority; // 'A'..'Z'
  final bool completed;
  final CivilDate createdDate;
  final CivilDate? completedDate;
  final CivilDate? dueDate;
  final int durationMinutes;
  final bool isSplittable;
  final int? minChunkMinutes;
  final TimeWindow? preferredWindow;
  final List<String> projects;
  final List<String> contexts;
  final TaskSource source;
  final String rawTodoLine;

  /// Stable identity of the external item this task was imported from
  /// (e.g. `gcal:<eventId>`), or null for locally created tasks.
  final String? importKey;

  const Task({
    required this.id,
    required this.description,
    this.priority,
    required this.completed,
    required this.createdDate,
    this.completedDate,
    this.dueDate,
    required this.durationMinutes,
    required this.isSplittable,
    this.minChunkMinutes,
    this.preferredWindow,
    required this.projects,
    required this.contexts,
    required this.source,
    required this.rawTodoLine,
    this.importKey,
  });

  /// Key used to de-duplicate imports: the import identity when known,
  /// otherwise the raw todo.txt line (legacy rows and manual tasks).
  String get dedupeKey => importKey ?? rawTodoLine;

  Task copyWith({
    String? id,
    String? description,
    String? priority,
    bool clearPriority = false,
    bool? completed,
    CivilDate? createdDate,
    CivilDate? completedDate,
    bool clearCompletedDate = false,
    CivilDate? dueDate,
    bool clearDueDate = false,
    int? durationMinutes,
    bool? isSplittable,
    int? minChunkMinutes,
    bool clearMinChunkMinutes = false,
    TimeWindow? preferredWindow,
    bool clearPreferredWindow = false,
    List<String>? projects,
    List<String>? contexts,
    TaskSource? source,
    String? rawTodoLine,
    String? importKey,
  }) {
    return Task(
      id: id ?? this.id,
      description: description ?? this.description,
      priority: clearPriority ? null : (priority ?? this.priority),
      completed: completed ?? this.completed,
      createdDate: createdDate ?? this.createdDate,
      completedDate:
          clearCompletedDate ? null : (completedDate ?? this.completedDate),
      dueDate: clearDueDate ? null : (dueDate ?? this.dueDate),
      durationMinutes: durationMinutes ?? this.durationMinutes,
      isSplittable: isSplittable ?? this.isSplittable,
      minChunkMinutes: clearMinChunkMinutes
          ? null
          : (minChunkMinutes ?? this.minChunkMinutes),
      preferredWindow: clearPreferredWindow
          ? null
          : (preferredWindow ?? this.preferredWindow),
      projects: projects ?? this.projects,
      contexts: contexts ?? this.contexts,
      source: source ?? this.source,
      rawTodoLine: rawTodoLine ?? this.rawTodoLine,
      importKey: importKey ?? this.importKey,
    );
  }

  /// Parses an extended todo.txt line into a [Task].
  ///
  /// Example:
  /// `(A) Write report +work @office due:2026-12-31 dur:2h30m split:yes window:09:00-17:00`
  factory Task.parseTodoLine(
    String input,
    TaskSource source, {
    Uuid? uuid,
    bool allowCompleted = true,
  }) {
    final sanitized = sanitizeText(input);
    final rawTodoLine = sanitized.trim();
    if (rawTodoLine.isEmpty) {
      throw const TaskParseException('Task description cannot be empty');
    }

    final tokens = rawTodoLine.split(RegExp(r'\s+'));
    var idx = 0;

    // 1. Optional completion marker: "x"
    var completed = false;
    if (idx < tokens.length && tokens[idx] == 'x') {
      if (!allowCompleted) {
        throw const TaskParseException(
          'New tasks cannot start with completion marker "x"',
        );
      }
      completed = true;
      idx++;
    }

    // 2. Optional priority: "(A)" through "(Z)"
    String? priority;
    if (idx < tokens.length && _isPriorityToken(tokens[idx])) {
      priority = tokens[idx].substring(1, 2);
      idx++;
    }

    // 3. Optional dates (completed_date and/or created_date)
    final today = CivilDate.today();
    CivilDate? completedDate;
    var createdDate = today;

    if (completed && idx < tokens.length) {
      final parsed = _tryParseIsoDate(tokens[idx]);
      if (parsed != null) {
        completedDate = parsed;
        idx++;
      }
    }
    if (idx < tokens.length) {
      final parsed = _tryParseIsoDate(tokens[idx]);
      if (parsed != null) {
        createdDate = parsed;
        idx++;
      }
    }

    // 4. Parse remaining tokens for description, +projects, @contexts, and key:value tags
    final descParts = <String>[];
    final projects = <String>[];
    final contexts = <String>[];
    CivilDate? dueDate;
    var durationMinutes = 30;
    var isSplittable = true;
    int? minChunkMinutes;
    TimeWindow? preferredWindow;

    for (; idx < tokens.length; idx++) {
      final token = tokens[idx];
      if (token.startsWith('+') && token.length > 1) {
        projects.add(token.substring(1));
        continue;
      }
      if (token.startsWith('@') && token.length > 1) {
        contexts.add(token.substring(1));
        continue;
      }
      final colonIdx = token.indexOf(':');
      if (colonIdx > 0) {
        final key = token.substring(0, colonIdx);
        final val = token.substring(colonIdx + 1);
        switch (key) {
          case 'due':
            dueDate = CivilDate.parseIso(val);
            continue;
          case 'dur':
            durationMinutes = parseDurationMinutes(val);
            continue;
          case 'minchunk':
            minChunkMinutes = parseDurationMinutes(val);
            continue;
          case 'split':
            isSplittable = _parseBool(val);
            continue;
          case 'window':
            preferredWindow = parseWindow(val);
            continue;
        }
      }
      descParts.add(token);
    }

    final description = descParts.join(' ');
    if (description.isEmpty) {
      throw const TaskParseException('Task description cannot be empty');
    }

    return Task(
      id: (uuid ?? const Uuid()).v4(),
      description: description,
      priority: priority,
      completed: completed,
      createdDate: createdDate,
      completedDate: completedDate,
      dueDate: dueDate,
      durationMinutes: durationMinutes,
      isSplittable: isSplittable,
      minChunkMinutes: minChunkMinutes,
      preferredWindow: preferredWindow,
      projects: List.unmodifiable(projects),
      contexts: List.unmodifiable(contexts),
      source: source,
      rawTodoLine: rawTodoLine,
    );
  }

  /// Creates a task directly from structured fields without re-parsing [description] as todo.txt.
  factory Task.fromStructured({
    required String description,
    String? priority,
    CivilDate? dueDate,
    int durationMinutes = 30,
    bool isSplittable = true,
    int? minChunkMinutes,
    TimeWindow? preferredWindow,
    List<String> projects = const [],
    List<String> contexts = const [],
    TaskSource source = TaskSource.gui,
    Uuid? uuid,
  }) {
    final cleanDesc = sanitizeText(description).trim();
    if (cleanDesc.isEmpty) {
      throw const TaskParseException('Task description cannot be empty');
    }
    final draft = Task(
      id: (uuid ?? const Uuid()).v4(),
      description: cleanDesc,
      priority: priority,
      completed: false,
      createdDate: CivilDate.today(),
      dueDate: dueDate,
      durationMinutes: durationMinutes,
      isSplittable: isSplittable,
      minChunkMinutes: isSplittable ? minChunkMinutes : null,
      preferredWindow: preferredWindow,
      projects: List.unmodifiable(projects),
      contexts: List.unmodifiable(contexts),
      source: source,
      rawTodoLine: '',
    );
    return draft.copyWith(rawTodoLine: draft.toTodoLine());
  }

  /// Formats the task back into an extended todo.txt string.
  String toTodoLine() {
    final parts = <String>[];
    if (completed) parts.add('x');
    if (priority != null) parts.add('($priority)');
    if (completedDate != null) parts.add(completedDate!.formatIso());
    parts.add(createdDate.formatIso());
    parts.add(description);

    for (final p in projects) {
      parts.add('+$p');
    }
    for (final c in contexts) {
      parts.add('@$c');
    }
    if (dueDate != null) {
      parts.add('due:${dueDate!.formatIso()}');
    }
    parts.add('dur:${durationMinutes}m');
    if (!isSplittable) {
      parts.add('split:no');
    }
    if (minChunkMinutes != null) {
      parts.add('minchunk:${minChunkMinutes}m');
    }
    if (preferredWindow != null) {
      parts.add(
        'window:${preferredWindow!.start.formatHhMm()}-${preferredWindow!.end.formatHhMm()}',
      );
    }
    return parts.join(' ');
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'description': description,
        'priority': priority,
        'completed': completed,
        'created_date': createdDate.formatIso(),
        'completed_date': completedDate?.formatIso(),
        'due_date': dueDate?.formatIso(),
        'duration_minutes': durationMinutes,
        'is_splittable': isSplittable,
        'min_chunk_minutes': minChunkMinutes,
        'preferred_window_start': preferredWindow?.start.formatHhMm(),
        'preferred_window_end': preferredWindow?.end.formatHhMm(),
        'projects': projects,
        'contexts': contexts,
        'source': source.wireValue,
        'raw_todo_line': rawTodoLine,
        'import_key': importKey,
      };

  factory Task.fromJson(Map<String, dynamic> json) {
    final winStart = json['preferred_window_start'] as String?;
    final winEnd = json['preferred_window_end'] as String?;
    final preferredWindow = (winStart != null && winEnd != null)
        ? TimeWindow(
            start: ClockTime.parseHhMm(winStart),
            end: ClockTime.parseHhMm(winEnd),
          )
        : null;

    return Task(
      id: json['id'] as String,
      description: json['description'] as String,
      priority: json['priority'] as String?,
      completed: json['completed'] as bool,
      createdDate: CivilDate.parseIso(json['created_date'] as String),
      completedDate: (json['completed_date'] as String?) != null
          ? CivilDate.parseIso(json['completed_date'] as String)
          : null,
      dueDate: (json['due_date'] as String?) != null
          ? CivilDate.parseIso(json['due_date'] as String)
          : null,
      durationMinutes: (json['duration_minutes'] as num).toInt(),
      isSplittable: json['is_splittable'] as bool,
      minChunkMinutes: (json['min_chunk_minutes'] as num?)?.toInt(),
      preferredWindow: preferredWindow,
      projects: List.unmodifiable(
        ((json['projects'] as List?) ?? const []).map((e) => e.toString()),
      ),
      contexts: List.unmodifiable(
        ((json['contexts'] as List?) ?? const []).map((e) => e.toString()),
      ),
      source: TaskSource.fromWire((json['source'] as String?) ?? 'gui'),
      rawTodoLine: json['raw_todo_line'] as String,
      importKey: json['import_key'] as String?,
    );
  }

  static bool _isPriorityToken(String tok) {
    if (tok.length != 3) return false;
    final c = tok.codeUnitAt(1);
    return tok.codeUnitAt(0) == 0x28 &&
        tok.codeUnitAt(2) == 0x29 &&
        c >= 0x41 &&
        c <= 0x5A;
  }

  static CivilDate? _tryParseIsoDate(String tok) {
    try {
      return CivilDate.parseIso(tok);
    } on TaskParseException {
      return null;
    }
  }

  static int parseDurationMinutes(String input) {
    final s = input.trim().toLowerCase();
    if (s.isEmpty) {
      throw TaskParseException(
        "Invalid duration format '$input' (expected e.g. 90m, 2h, 1h30m)",
      );
    }

    var totalMinutes = 0;
    final numBuf = StringBuffer();

    for (var i = 0; i < s.length; i++) {
      final ch = s.codeUnitAt(i);
      if (ch >= 0x30 && ch <= 0x39) {
        numBuf.writeCharCode(ch);
      } else if (ch == 0x68 || ch == 0x6D) {
        final numStr = numBuf.toString();
        if (numStr.isEmpty) {
          throw TaskParseException(
            "Invalid duration format '$input' (expected e.g. 90m, 2h, 1h30m)",
          );
        }
        final val = int.tryParse(numStr);
        if (val == null || val > maxDurationMinutes) {
          throw TaskParseException(
            "Invalid duration format '$input' (expected e.g. 90m, 2h, 1h30m)",
          );
        }
        numBuf.clear();
        final addMins = ch == 0x68 ? val * 60 : val;
        totalMinutes += addMins;
        if (totalMinutes > maxDurationMinutes) {
          throw TaskParseException(
            "Invalid duration format '$input' (expected e.g. 90m, 2h, 1h30m)",
          );
        }
      } else {
        throw TaskParseException(
          "Invalid duration format '$input' (expected e.g. 90m, 2h, 1h30m)",
        );
      }
    }

    if (numBuf.isNotEmpty ||
        totalMinutes <= 0 ||
        totalMinutes > maxDurationMinutes) {
      throw TaskParseException(
        "Invalid duration format '$input' (expected e.g. 90m, 2h, 1h30m)",
      );
    }
    return totalMinutes;
  }

  static bool _parseBool(String input) {
    return switch (input.trim().toLowerCase()) {
      'yes' || 'true' || '1' => true,
      'no' || 'false' || '0' => false,
      _ => throw TaskParseException(
          "Invalid boolean value '$input' for split (expected yes/no or true/false)",
        ),
    };
  }

  static TimeWindow parseWindow(String input) {
    final dashIdx = input.indexOf('-');
    if (dashIdx <= 0 || dashIdx >= input.length - 1) {
      throw TaskParseException(
        "Invalid time window '$input' (expected HH:MM-HH:MM)",
      );
    }
    final startStr = input.substring(0, dashIdx);
    final endStr = input.substring(dashIdx + 1);
    try {
      final start = ClockTime.parseHhMm(startStr);
      final end = ClockTime.parseHhMm(endStr);
      if (start == end) {
        throw TaskParseException(
          "Invalid time window '$input' (start and end cannot be equal)",
        );
      }
      return TimeWindow(
        start: start,
        end: end,
      );
    } on TaskParseException catch (e) {
      throw TaskParseException(
        e.message.startsWith('Invalid time window')
            ? e.message
            : "Invalid time window '$input' (expected HH:MM-HH:MM)",
      );
    }
  }
}

