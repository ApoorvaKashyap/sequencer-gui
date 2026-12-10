import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sequencer/models/config.dart';
import 'package:sequencer/services/config_service.dart';

void main() {
  group('Config & ConfigService', () {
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

    test('loadOrCreate writes default config and reloads edits', () async {
      final dir = await Directory.systemTemp.createTemp('seq_cfg_test_');
      try {
        final cfgPath = p.join(dir.path, 'sequencer', 'config.toml');
        const svc = ConfigService();

        final cfg = await svc.loadOrCreate(cfgPath);
        expect(await File(cfgPath).exists(), isTrue);
        expect(cfg.timeSlots.length, 3);

        final updated = cfg.copyWith(
          general: cfg.general.copyWith(defaultBufferMinutes: 15),
        );
        await svc.save(cfgPath, updated);

        final reloaded = await svc.loadOrCreate(cfgPath);
        expect(reloaded.general.defaultBufferMinutes, 15);
      } finally {
        await dir.delete(recursive: true);
      }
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
  });
}
