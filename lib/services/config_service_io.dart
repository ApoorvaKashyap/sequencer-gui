import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:toml/toml.dart';
import 'package:uuid/uuid.dart';

import '../models/config.dart';

class ConfigService {
  const ConfigService();

  /// Resolves the cross-platform config.toml path.
  /// On Linux, follows XDG (`$XDG_CONFIG_HOME/sequencer/config.toml` or `~/.config/sequencer/config.toml`)
  /// so it interoperates with the Rust CLI/TUI; on other platforms uses Application Support.
  Future<String> resolveConfigPath({String? explicitPath}) async {
    if (explicitPath != null && explicitPath.trim().isNotEmpty) {
      return explicitPath.trim();
    }
    if (Platform.isLinux) {
      final xdgConfig = Platform.environment['XDG_CONFIG_HOME'];
      final home = Platform.environment['HOME'];
      if (xdgConfig != null && xdgConfig.isNotEmpty) {
        return p.join(xdgConfig, 'sequencer', 'config.toml');
      }
      if (home != null && home.isNotEmpty) {
        return p.join(home, '.config', 'sequencer', 'config.toml');
      }
    }
    final supportDir = await getApplicationSupportDirectory();
    return p.join(supportDir.path, 'config.toml');
  }

  /// Resolves the default data directory for SQLite storage.
  Future<String> resolveDefaultDataDir() async {
    if (Platform.isLinux) {
      final xdgData = Platform.environment['XDG_DATA_HOME'];
      final home = Platform.environment['HOME'];
      if (xdgData != null && xdgData.isNotEmpty) {
        return p.join(xdgData, 'sequencer');
      }
      if (home != null && home.isNotEmpty) {
        return p.join(home, '.local', 'share', 'sequencer');
      }
    }
    final supportDir = await getApplicationSupportDirectory();
    return supportDir.path;
  }

  Future<AppConfig> defaultsForConfigPath(String configPath) async {
    final cfgDir = p.dirname(configPath);
    final dataDir = await resolveDefaultDataDir();
    return AppConfig.defaults(
      databasePath: p.join(dataDir, 'sequencer.db'),
      credentialsPath: p.join(cfgDir, 'credentials.json'),
      tokenPath: p.join(cfgDir, 'token.json'),
    );
  }

  /// Loads `config.toml` from [configPath], creating a default file if missing when [createIfMissing] is true.
  Future<AppConfig> loadOrCreate(
    String configPath, {
    bool createIfMissing = true,
  }) async {
    final file = File(configPath);
    if (!await file.exists()) {
      final defaults = await defaultsForConfigPath(configPath);
      defaults.validate();
      if (createIfMissing) {
        await save(configPath, defaults);
      }
      return defaults;
    }

    final raw = await file.readAsString();
    final doc = TomlDocument.parse(raw);
    final cfg = AppConfig.fromTomlMap(doc.toMap());
    return _expandEnvPaths(cfg);
  }

  Future<void> save(String configPath, AppConfig config) async {
    config.validate();
    final tomlStr = TomlDocument.fromMap(config.toTomlMap()).toString();
    await writeFileAtomic(
      configPath,
      tomlStr.codeUnits,
      restrictPermissions: false,
    );
  }

  AppConfig _expandEnvPaths(AppConfig cfg) {
    return cfg.copyWith(
      general: cfg.general.copyWith(
        databasePath: expandPathVars(cfg.general.databasePath),
      ),
      googleCalendar: cfg.googleCalendar.copyWith(
        credentialsPath: expandPathVars(cfg.googleCalendar.credentialsPath),
        tokenPath: expandPathVars(cfg.googleCalendar.tokenPath),
      ),
    );
  }

  static String expandPathVars(String path) {
    var out = path;
    final home = Platform.environment['HOME'] ?? '';
    final xdgData = Platform.environment['XDG_DATA_HOME'];
    final xdgConfig = Platform.environment['XDG_CONFIG_HOME'];

    if (out.contains(r'$XDG_DATA_HOME')) {
      final replacement = (xdgData != null && xdgData.isNotEmpty)
          ? xdgData
          : p.join(home, '.local', 'share');
      out = out.replaceAll(r'$XDG_DATA_HOME', replacement);
    }
    if (out.contains(r'$XDG_CONFIG_HOME')) {
      final replacement = (xdgConfig != null && xdgConfig.isNotEmpty)
          ? xdgConfig
          : p.join(home, '.config');
      out = out.replaceAll(r'$XDG_CONFIG_HOME', replacement);
    }
    if (out.startsWith('~/') && home.isNotEmpty) {
      out = p.join(home, out.substring(2));
    }
    return out;
  }
}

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

