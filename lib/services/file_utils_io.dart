import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Atomically writes [bytes] to [targetPath] via a sibling temp file.
/// When [restrictPermissions] is true on POSIX systems, enforces `0600` permissions.
Future<void> writeFileAtomic(
  String targetPath,
  List<int> bytes, {
  bool restrictPermissions = false,
}) async {
  final target = File(targetPath);
  final parent = target.parent;
  if (!await parent.exists()) {
    await parent.create(recursive: true);
  }

  final fileName = p.basename(targetPath);
  final tmpPath = p.join(parent.path, '.$fileName.tmp.${const Uuid().v4()}');
  final tmpFile = File(tmpPath);

  try {
    await tmpFile.create(exclusive: true);
    if (restrictPermissions && (Platform.isLinux || Platform.isMacOS)) {
      final chmodResult = await Process.run('chmod', ['600', tmpPath]);
      if (chmodResult.exitCode != 0) {
        throw FileSystemException(
          'Failed to set 0600 permissions on temporary file: ${chmodResult.stderr}',
          tmpPath,
        );
      }
    }
    await tmpFile.writeAsBytes(bytes, flush: true);
    await tmpFile.rename(targetPath);
  } catch (e) {
    if (await tmpFile.exists()) {
      await tmpFile.delete().catchError((_) => tmpFile);
    }
    rethrow;
  }
}
