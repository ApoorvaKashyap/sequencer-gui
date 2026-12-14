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
      if (s == e) {
        throw ConfigValidationException(
          "Start and end times cannot be identical in slot '$name'",
        );
      }
      return (s, e);
    } on TaskParseException catch (e) {
      throw ConfigValidationException(
        "Invalid time in slot '$name': ${e.message}",
      );
    }
  }

  /// Expands day patterns like "Mon-Fri", "Mon,Wed,Fri", or mixed "Mon-Wed,Fri"
  /// (ranges may wrap, e.g. "Fri-Mon") into ISO weekdays (1=Mon..7=Sun).
  List<int> activeWeekdays() {
    final trimmed = days.trim();
    if (trimmed.isEmpty) {
      throw ConfigValidationException("Empty days pattern in slot '$name'");
    }
    final result = <int>[];
    for (final rawPart in trimmed.split(',')) {
      final part = rawPart.trim();
      if (part.isEmpty) {
        throw ConfigValidationException(
          "Empty entry in days pattern '$days' in slot '$name'",
        );
      }
      final dashIdx = part.indexOf('-');
      if (dashIdx == -1) {
        final day = _parseWeekday(part);
        if (!result.contains(day)) result.add(day);
        continue;
      }
      final startDay = _parseWeekday(part.substring(0, dashIdx));
      final endDay = _parseWeekday(part.substring(dashIdx + 1));
      var current = startDay;
      while (true) {
        if (!result.contains(current)) result.add(current);
        if (current == endDay) break;
        current = current == 7 ? 1 : current + 1;
      }
    }
    return result;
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

  Map<String, dynamic> toJson() => {
        'name': name,
        'days': days,
        'start': start,
        'end': end,
        'slot_type': slotType.wireValue,
        if (contextFilter != null && contextFilter!.isNotEmpty)
          'context_filter': contextFilter,
        'strictness': strictness.wireValue,
      };

  factory TimeSlotConfig.fromJson(Map<String, dynamic> map) {
    final name = _expectString(map['name'], 'time_slots[].name');
    final days = _expectString(map['days'], 'time_slots[].days');
    final start = _expectString(map['start'], 'time_slots[].start');
    final end = _expectString(map['end'], 'time_slots[].end');
    if (name == null || days == null || start == null || end == null) {
      throw const ConfigValidationException(
        'Time slot missing required fields (name, days, start, end)',
      );
    }
    final rawContext = _expectString(
      map['context_filter'],
      'time_slots[].context_filter',
    )?.trim();
    return TimeSlotConfig(
      name: sanitizeText(name).trim(),
      days: days.trim(),
      start: start.trim(),
      end: end.trim(),
      slotType: SlotType.fromWire(
        _expectString(map['slot_type'], 'time_slots[].slot_type'),
      ),
      contextFilter:
          (rawContext == null || rawContext.isEmpty) ? null : rawContext,
      strictness: Strictness.fromWire(
        _expectString(map['strictness'], 'time_slots[].strictness'),
      ),
    );
  }
}

String? _expectString(Object? value, String field) {
  if (value == null) return null;
  if (value is String) return value;
  throw ConfigValidationException("Expected string for '$field'");
}

int? _expectInt(Object? value, String field) {
  if (value == null) return null;
  if (value is int) return value;
  throw ConfigValidationException("Expected integer for '$field'");
}

bool? _expectBool(Object? value, String field) {
  if (value == null) return null;
  if (value is bool) return value;
  throw ConfigValidationException("Expected boolean for '$field'");
}

class GeneralConfig {
  final int defaultMinChunkMinutes;
  final int defaultBufferMinutes;

  const GeneralConfig({
    required this.defaultMinChunkMinutes,
    required this.defaultBufferMinutes,
  });

  factory GeneralConfig.defaults() => const GeneralConfig(
        defaultMinChunkMinutes: 15,
        defaultBufferMinutes: 5,
      );

  GeneralConfig copyWith({
    int? defaultMinChunkMinutes,
    int? defaultBufferMinutes,
  }) {
    return GeneralConfig(
      defaultMinChunkMinutes:
          defaultMinChunkMinutes ?? this.defaultMinChunkMinutes,
      defaultBufferMinutes: defaultBufferMinutes ?? this.defaultBufferMinutes,
    );
  }

  Map<String, dynamic> toJson() => {
        'default_min_chunk_minutes': defaultMinChunkMinutes,
        'default_buffer_minutes': defaultBufferMinutes,
      };

  factory GeneralConfig.fromJson(Map<String, dynamic>? map) {
    final d = GeneralConfig.defaults();
    if (map == null) return d;
    return GeneralConfig(
      defaultMinChunkMinutes: _expectInt(
            map['default_min_chunk_minutes'],
            'general.default_min_chunk_minutes',
          ) ??
          d.defaultMinChunkMinutes,
      defaultBufferMinutes: _expectInt(
            map['default_buffer_minutes'],
            'general.default_buffer_minutes',
          ) ??
          d.defaultBufferMinutes,
    );
  }
}

class GoogleCalendarConfig {
  final bool enabled;
  final String targetCalendarId;
  final List<String> readCalendarIds;
  final String ownershipMarker;
  final bool importCalendarTasks;

  const GoogleCalendarConfig({
    required this.enabled,
    required this.targetCalendarId,
    required this.readCalendarIds,
    required this.ownershipMarker,
    required this.importCalendarTasks,
  });

  factory GoogleCalendarConfig.defaults() => const GoogleCalendarConfig(
        enabled: false,
        targetCalendarId: 'primary',
        readCalendarIds: ['primary'],
        ownershipMarker: '[sequencer]',
        importCalendarTasks: false,
      );

  GoogleCalendarConfig copyWith({
    bool? enabled,
    String? targetCalendarId,
    List<String>? readCalendarIds,
    String? ownershipMarker,
    bool? importCalendarTasks,
  }) {
    return GoogleCalendarConfig(
      enabled: enabled ?? this.enabled,
      targetCalendarId: targetCalendarId ?? this.targetCalendarId,
      readCalendarIds: readCalendarIds ?? this.readCalendarIds,
      ownershipMarker: ownershipMarker ?? this.ownershipMarker,
      importCalendarTasks:
          importCalendarTasks ?? this.importCalendarTasks,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'target_calendar_id': targetCalendarId,
        'read_calendar_ids': readCalendarIds,
        'ownership_marker': ownershipMarker,
        'import_calendar_tasks': importCalendarTasks,
      };

  factory GoogleCalendarConfig.fromJson(Map<String, dynamic>? map) {
    final d = GoogleCalendarConfig.defaults();
    if (map == null) return d;
    final rawReadIds = map['read_calendar_ids'];
    final List<String> readIds;
    if (rawReadIds == null) {
      readIds = d.readCalendarIds;
    } else if (rawReadIds is List) {
      readIds = rawReadIds
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } else {
      throw const ConfigValidationException(
        "Expected list for 'google_calendar.read_calendar_ids'",
      );
    }
    return GoogleCalendarConfig(
      enabled:
          _expectBool(map['enabled'], 'google_calendar.enabled') ?? d.enabled,
      targetCalendarId: _expectString(
            map['target_calendar_id'],
            'google_calendar.target_calendar_id',
          ) ??
          d.targetCalendarId,
      readCalendarIds: readIds,
      ownershipMarker: _expectString(
            map['ownership_marker'],
            'google_calendar.ownership_marker',
          ) ??
          d.ownershipMarker,
      importCalendarTasks: _expectBool(
            map['import_calendar_tasks'],
            'google_calendar.import_calendar_tasks',
          ) ??
          d.importCalendarTasks,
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

  factory AppConfig.defaults() => AppConfig(
        general: GeneralConfig.defaults(),
        googleCalendar: GoogleCalendarConfig.defaults(),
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

  Map<String, dynamic> toJson() => {
        'general': general.toJson(),
        'google_calendar': googleCalendar.toJson(),
        'time_slots': timeSlots.map((s) => s.toJson()).toList(),
      };

  factory AppConfig.fromJson(Map<String, dynamic> map) {
    final rawGeneral = map['general'];
    if (rawGeneral != null && rawGeneral is! Map<String, dynamic>) {
      throw const ConfigValidationException("Expected object for 'general'");
    }
    final rawGcal = map['google_calendar'];
    if (rawGcal != null && rawGcal is! Map<String, dynamic>) {
      throw const ConfigValidationException(
        "Expected object for 'google_calendar'",
      );
    }
    final generalMap = rawGeneral as Map<String, dynamic>?;
    final gcalMap = rawGcal as Map<String, dynamic>?;
    final rawSlots = map['time_slots'];
    final slots = <TimeSlotConfig>[];
    if (rawSlots != null && rawSlots is! List) {
      throw const ConfigValidationException(
        "Expected list for 'time_slots'",
      );
    }
    if (rawSlots is List) {
      for (final item in rawSlots) {
        if (item is Map<String, dynamic>) {
          slots.add(TimeSlotConfig.fromJson(item));
        } else {
          throw const ConfigValidationException(
            "Each entry in 'time_slots' must be an object",
          );
        }
      }
    }
    final cfg = AppConfig(
      general: GeneralConfig.fromJson(generalMap),
      googleCalendar: GoogleCalendarConfig.fromJson(gcalMap),
      timeSlots: slots,
    );
    cfg.validate();
    return cfg;
  }
}
