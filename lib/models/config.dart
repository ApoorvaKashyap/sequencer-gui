import 'task.dart';

class ConfigValidationException implements Exception {
  final String message;
  const ConfigValidationException(this.message);

  @override
  String toString() => message;
}

enum SlotType {
  blocked('blocked'),
  available('available'),
  context('context');

  final String wireValue;
  const SlotType(this.wireValue);

  static SlotType fromWire(String? value) {
    return switch (value?.toLowerCase()) {
      'blocked' => SlotType.blocked,
      'available' => SlotType.available,
      'context' => SlotType.context,
      _ => throw ConfigValidationException("Unknown slot_type: '$value'"),
    };
  }
}

enum Strictness {
  hard('hard'),
  soft('soft');

  final String wireValue;
  const Strictness(this.wireValue);

  static Strictness fromWire(String? value) {
    return switch (value?.toLowerCase()) {
      'hard' => Strictness.hard,
      'soft' => Strictness.soft,
      _ => throw ConfigValidationException("Unknown strictness: '$value'"),
    };
  }
}

class TimeSlotConfig {
  final String name;
  final String days;
  final String start;
  final String end;
  final SlotType slotType;
  final String? contextFilter;
  final Strictness strictness;

  const TimeSlotConfig({
    required this.name,
    required this.days,
    required this.start,
    required this.end,
    required this.slotType,
    this.contextFilter,
    required this.strictness,
  });

  TimeSlotConfig copyWith({
    String? name,
    String? days,
    String? start,
    String? end,
    SlotType? slotType,
    String? contextFilter,
    bool clearContextFilter = false,
    Strictness? strictness,
  }) {
    return TimeSlotConfig(
      name: name ?? this.name,
      days: days ?? this.days,
      start: start ?? this.start,
      end: end ?? this.end,
      slotType: slotType ?? this.slotType,
      contextFilter:
          clearContextFilter ? null : (contextFilter ?? this.contextFilter),
      strictness: strictness ?? this.strictness,
    );
  }

  /// Parses [start] and [end] HH:MM strings into [ClockTime] bounds.
  (ClockTime, ClockTime) timeBounds() {
    try {
      final s = ClockTime.parseHhMm(start);
      final e = ClockTime.parseHhMm(end);
      return (s, e);
    } on TaskParseException catch (e) {
      throw ConfigValidationException(
        "Invalid time in slot '$name': ${e.message}",
      );
    }
  }

  /// Expands day patterns like "Mon-Fri", "Mon-Sun", or "Mon,Wed,Fri" into ISO weekdays (1=Mon..7=Sun).
  List<int> activeWeekdays() {
    final trimmed = days.trim();
    if (trimmed.isEmpty) {
      throw ConfigValidationException("Empty days pattern in slot '$name'");
    }
    final dashIdx = trimmed.indexOf('-');
    if (dashIdx != -1) {
      final startDay = _parseWeekday(trimmed.substring(0, dashIdx));
      final endDay = _parseWeekday(trimmed.substring(dashIdx + 1));
      final result = <int>[];
      var current = startDay;
      while (true) {
        result.add(current);
        if (current == endDay) break;
        current = current == 7 ? 1 : current + 1;
      }
      return result;
    }

    return trimmed
        .split(',')
        .map((part) => _parseWeekday(part.trim()))
        .toList();
  }

  static int _parseWeekday(String s) {
    return switch (s.trim().toLowerCase()) {
      'mon' || 'monday' => DateTime.monday,
      'tue' || 'tuesday' => DateTime.tuesday,
      'wed' || 'wednesday' => DateTime.wednesday,
      'thu' || 'thursday' => DateTime.thursday,
      'fri' || 'friday' => DateTime.friday,
      'sat' || 'saturday' => DateTime.saturday,
      'sun' || 'sunday' => DateTime.sunday,
      _ => throw ConfigValidationException("Unknown weekday: '$s'"),
    };
  }

  Map<String, dynamic> toTomlMap() => {
        'name': name,
        'days': days,
        'start': start,
        'end': end,
        'slot_type': slotType.wireValue,
        if (contextFilter != null && contextFilter!.isNotEmpty)
          'context_filter': contextFilter,
        'strictness': strictness.wireValue,
      };

  factory TimeSlotConfig.fromTomlMap(Map<String, dynamic> map) {
    final name = map['name'] as String?;
    final days = map['days'] as String?;
    final start = map['start'] as String?;
    final end = map['end'] as String?;
    if (name == null || days == null || start == null || end == null) {
      throw const ConfigValidationException(
        'Time slot missing required fields (name, days, start, end)',
      );
    }
    return TimeSlotConfig(
      name: sanitizeText(name).trim(),
      days: days.trim(),
      start: start.trim(),
      end: end.trim(),
      slotType: SlotType.fromWire(map['slot_type'] as String?),
      contextFilter: (map['context_filter'] as String?)?.trim(),
      strictness: Strictness.fromWire(map['strictness'] as String?),
    );
  }
}

class GeneralConfig {
  final String databasePath;
  final int defaultMinChunkMinutes;
  final int defaultBufferMinutes;
  final bool autoScheduleOnCli;

  const GeneralConfig({
    required this.databasePath,
    required this.defaultMinChunkMinutes,
    required this.defaultBufferMinutes,
    required this.autoScheduleOnCli,
  });

  factory GeneralConfig.defaults({String databasePath = 'sequencer.db'}) =>
      GeneralConfig(
        databasePath: databasePath,
        defaultMinChunkMinutes: 15,
        defaultBufferMinutes: 5,
        autoScheduleOnCli: true,
      );

  GeneralConfig copyWith({
    String? databasePath,
    int? defaultMinChunkMinutes,
    int? defaultBufferMinutes,
    bool? autoScheduleOnCli,
  }) {
    return GeneralConfig(
      databasePath: databasePath ?? this.databasePath,
      defaultMinChunkMinutes:
          defaultMinChunkMinutes ?? this.defaultMinChunkMinutes,
      defaultBufferMinutes: defaultBufferMinutes ?? this.defaultBufferMinutes,
      autoScheduleOnCli: autoScheduleOnCli ?? this.autoScheduleOnCli,
    );
  }

  Map<String, dynamic> toTomlMap() => {
        'database_path': databasePath,
        'default_min_chunk_minutes': defaultMinChunkMinutes,
        'default_buffer_minutes': defaultBufferMinutes,
        'auto_schedule_on_cli': autoScheduleOnCli,
      };

  factory GeneralConfig.fromTomlMap(Map<String, dynamic>? map) {
    final d = GeneralConfig.defaults();
    if (map == null) return d;
    return GeneralConfig(
      databasePath: (map['database_path'] as String?) ?? d.databasePath,
      defaultMinChunkMinutes:
          (map['default_min_chunk_minutes'] as int?) ??
              d.defaultMinChunkMinutes,
      defaultBufferMinutes:
          (map['default_buffer_minutes'] as int?) ?? d.defaultBufferMinutes,
      autoScheduleOnCli:
          (map['auto_schedule_on_cli'] as bool?) ?? d.autoScheduleOnCli,
    );
  }
}

class GoogleCalendarConfig {
  final bool enabled;
  final String targetCalendarId;
  final List<String> readCalendarIds;
  final String credentialsPath;
  final String tokenPath;
  final String ownershipMarker;
  final bool importCalendarTasks;

  const GoogleCalendarConfig({
    required this.enabled,
    required this.targetCalendarId,
    required this.readCalendarIds,
    required this.credentialsPath,
    required this.tokenPath,
    required this.ownershipMarker,
    required this.importCalendarTasks,
  });

  factory GoogleCalendarConfig.defaults({
    String credentialsPath = 'credentials.json',
    String tokenPath = 'token.json',
  }) =>
      GoogleCalendarConfig(
        enabled: false,
        targetCalendarId: 'primary',
        readCalendarIds: const ['primary'],
        credentialsPath: credentialsPath,
        tokenPath: tokenPath,
        ownershipMarker: '[sequencer]',
        importCalendarTasks: false,
      );

  GoogleCalendarConfig copyWith({
    bool? enabled,
    String? targetCalendarId,
    List<String>? readCalendarIds,
    String? credentialsPath,
    String? tokenPath,
    String? ownershipMarker,
    bool? importCalendarTasks,
  }) {
    return GoogleCalendarConfig(
      enabled: enabled ?? this.enabled,
      targetCalendarId: targetCalendarId ?? this.targetCalendarId,
      readCalendarIds: readCalendarIds ?? this.readCalendarIds,
      credentialsPath: credentialsPath ?? this.credentialsPath,
      tokenPath: tokenPath ?? this.tokenPath,
      ownershipMarker: ownershipMarker ?? this.ownershipMarker,
      importCalendarTasks:
          importCalendarTasks ?? this.importCalendarTasks,
    );
  }

  Map<String, dynamic> toTomlMap() => {
        'enabled': enabled,
        'target_calendar_id': targetCalendarId,
        'read_calendar_ids': readCalendarIds,
        'credentials_path': credentialsPath,
        'token_path': tokenPath,
        'ownership_marker': ownershipMarker,
        'import_calendar_tasks': importCalendarTasks,
      };

  factory GoogleCalendarConfig.fromTomlMap(Map<String, dynamic>? map) {
    final d = GoogleCalendarConfig.defaults();
    if (map == null) return d;
    final rawReadIds = map['read_calendar_ids'];
    final readIds = rawReadIds is List
        ? rawReadIds.map((e) => e.toString()).toList()
        : d.readCalendarIds;
    return GoogleCalendarConfig(
      enabled: (map['enabled'] as bool?) ?? d.enabled,
      targetCalendarId:
          (map['target_calendar_id'] as String?) ?? d.targetCalendarId,
      readCalendarIds: readIds,
      credentialsPath:
          (map['credentials_path'] as String?) ?? d.credentialsPath,
      tokenPath: (map['token_path'] as String?) ?? d.tokenPath,
      ownershipMarker:
          (map['ownership_marker'] as String?) ?? d.ownershipMarker,
      importCalendarTasks:
          (map['import_calendar_tasks'] as bool?) ?? d.importCalendarTasks,
    );
  }
}

class AppConfig {
  final GeneralConfig general;
  final GoogleCalendarConfig googleCalendar;
  final List<TimeSlotConfig> timeSlots;

  const AppConfig({
    required this.general,
    required this.googleCalendar,
    required this.timeSlots,
  });

  factory AppConfig.defaults({
    String databasePath = 'sequencer.db',
    String credentialsPath = 'credentials.json',
    String tokenPath = 'token.json',
  }) =>
      AppConfig(
        general: GeneralConfig.defaults(databasePath: databasePath),
        googleCalendar: GoogleCalendarConfig.defaults(
          credentialsPath: credentialsPath,
          tokenPath: tokenPath,
        ),
        timeSlots: defaultTimeSlots(),
      );

  static List<TimeSlotConfig> defaultTimeSlots() => const [
        TimeSlotConfig(
          name: 'sleep',
          days: 'Mon-Sun',
          start: '23:00',
          end: '07:00',
          slotType: SlotType.blocked,
          strictness: Strictness.hard,
        ),
        TimeSlotConfig(
          name: 'work',
          days: 'Mon-Fri',
          start: '09:00',
          end: '17:00',
          slotType: SlotType.context,
          contextFilter: 'work',
          strictness: Strictness.soft,
        ),
        TimeSlotConfig(
          name: 'gym',
          days: 'Mon,Wed,Fri',
          start: '06:00',
          end: '08:00',
          slotType: SlotType.context,
          contextFilter: 'fitness',
          strictness: Strictness.soft,
        ),
      ];

  AppConfig copyWith({
    GeneralConfig? general,
    GoogleCalendarConfig? googleCalendar,
    List<TimeSlotConfig>? timeSlots,
  }) {
    return AppConfig(
      general: general ?? this.general,
      googleCalendar: googleCalendar ?? this.googleCalendar,
      timeSlots: timeSlots ?? this.timeSlots,
    );
  }

  void validate() {
    if (general.defaultMinChunkMinutes < 5) {
      throw ConfigValidationException(
        'default_min_chunk_minutes must be at least 5 (got ${general.defaultMinChunkMinutes})',
      );
    }
    if (general.defaultBufferMinutes < 0) {
      throw ConfigValidationException(
        'default_buffer_minutes must be non-negative (got ${general.defaultBufferMinutes})',
      );
    }
    for (final slot in timeSlots) {
      if (slot.name.trim().isEmpty) {
        throw const ConfigValidationException('Time slot name cannot be empty');
      }
      slot.timeBounds();
      slot.activeWeekdays();
    }
  }

  Map<String, dynamic> toTomlMap() => {
        'general': general.toTomlMap(),
        'google_calendar': googleCalendar.toTomlMap(),
        'time_slots': timeSlots.map((s) => s.toTomlMap()).toList(),
      };

  factory AppConfig.fromTomlMap(Map<String, dynamic> map) {
    final generalMap = map['general'] as Map<String, dynamic>?;
    final gcalMap = map['google_calendar'] as Map<String, dynamic>?;
    final rawSlots = map['time_slots'];
    final slots = <TimeSlotConfig>[];
    if (rawSlots is List) {
      for (final item in rawSlots) {
        if (item is Map<String, dynamic>) {
          slots.add(TimeSlotConfig.fromTomlMap(item));
        }
      }
    }
    final cfg = AppConfig(
      general: GeneralConfig.fromTomlMap(generalMap),
      googleCalendar: GoogleCalendarConfig.fromTomlMap(gcalMap),
      timeSlots: slots,
    );
    cfg.validate();
    return cfg;
  }
}

