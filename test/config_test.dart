import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sequencer/models/config.dart';
import 'package:sequencer/services/database_service.dart';
import 'package:sequencer/services/file_utils_io.dart';

void main() {
  group('AppConfig & SQLite settings persistence', () {
    test('rejects invalid time slot bounds and weekdays', () {
      final cfg = AppConfig.defaults();
      final badTime = AppConfig(
        general: cfg.general,
        googleCalendar: cfg.googleCalendar,
        timeSlots: const [
          TimeSlotConfig(
            name: 'broken',
            days: 'Mon-Fri',
            start: '25:00',
            end: '17:00',
            slotType: SlotType.blocked,
            strictness: Strictness.hard,
          ),
        ],
      );
      expect(() => badTime.validate(), throwsA(isA<ConfigValidationException>()));

      final badDay = AppConfig(
        general: cfg.general,
        googleCalendar: cfg.googleCalendar,
        timeSlots: const [
          TimeSlotConfig(
            name: 'broken_days',
            days: 'Mon-Funday',
            start: '09:00',
            end: '17:00',
            slotType: SlotType.blocked,
            strictness: Strictness.hard,
          ),
        ],
      );
      expect(() => badDay.validate(), throwsA(isA<ConfigValidationException>()));
    });

    test('loads default settings and persists UTF-8 edits in SQLite', () async {
      final db = await DatabaseService.connect(inMemory: true);
      try {
        final cfg = await db.loadConfig();
        expect(cfg.timeSlots.length, 3);

        final updated = cfg.copyWith(
          general: cfg.general.copyWith(defaultBufferMinutes: 15),
          timeSlots: const [
            TimeSlotConfig(
              name: 'Café & Focus — 日本語',
              days: 'Mon-Fri',
              start: '09:00',
              end: '12:00',
              slotType: SlotType.context,
              contextFilter: 'focus',
              strictness: Strictness.soft,
            ),
          ],
        );
        await db.saveConfig(updated);

        final reloaded = await db.loadConfig();
        expect(reloaded.general.defaultBufferMinutes, 15);
        expect(reloaded.timeSlots.single.name, 'Café & Focus — 日本語');
      } finally {
        await db.close();
      }
    });

    test('rejects identical start/end bounds and normalizes empty context_filter', () {
      final cfg = AppConfig.defaults();
      final zeroLen = cfg.copyWith(
        timeSlots: const [
          TimeSlotConfig(
            name: 'zero',
            days: 'Mon-Fri',
            start: '09:00',
            end: '09:00',
            slotType: SlotType.blocked,
            strictness: Strictness.hard,
          ),
        ],
      );
      expect(() => zeroLen.validate(), throwsA(isA<ConfigValidationException>()));

      final parsedSlot = TimeSlotConfig.fromJson({
        'name': 'empty_ctx',
        'days': 'Mon-Fri',
        'start': '09:00',
        'end': '12:00',
        'slot_type': 'context',
        'context_filter': '   ',
        'strictness': 'soft',
      });
      expect(parsedSlot.contextFilter, isNull);
    });

    test('writeFileAtomic sets 0600 permissions on POSIX', () async {
      final dir = await Directory.systemTemp.createTemp('seq_perm_test_');
      try {
        final tokenPath = p.join(dir.path, 'token.json');
        await writeFileAtomic(
          tokenPath,
          '{"access_token":"secret"}'.codeUnits,
          restrictPermissions: true,
        );
        if (Platform.isLinux || Platform.isMacOS) {
          final stat = await FileStat.stat(tokenPath);
          expect(stat.mode & 0x1FF, 0x180); // 0600
        }
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('expands mixed, wrapping, and list day patterns', () {
      TimeSlotConfig slot(String days) => TimeSlotConfig(
            name: 's',
            days: days,
            start: '09:00',
            end: '10:00',
            slotType: SlotType.blocked,
            strictness: Strictness.hard,
          );
      expect(slot('Mon-Wed,Fri').activeWeekdays(), [1, 2, 3, 5]);
      expect(slot('Fri-Mon').activeWeekdays(), [5, 6, 7, 1]);
      expect(slot('Mon, Wed , Mon').activeWeekdays(), [1, 3]);
      expect(slot('Sat-Sun, Wed').activeWeekdays(), [6, 7, 3]);
      expect(
        () => slot('Mon,,Tue').activeWeekdays(),
        throwsA(isA<ConfigValidationException>()),
      );
    });
  });
}
