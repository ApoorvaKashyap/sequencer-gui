import '../models/config.dart';

class ConfigService {
  const ConfigService();

  Future<String> resolveConfigPath({String? explicitPath}) async =>
      explicitPath?.trim() ?? 'memory://config.toml';

  Future<AppConfig> loadOrCreate(
    String configPath, {
    bool createIfMissing = true,
  }) async {
    return AppConfig.defaults();
  }

  Future<void> save(String configPath, AppConfig config) async {
    config.validate();
  }
}

Future<void> writeFileAtomic(
  String targetPath,
  List<int> bytes, {
  bool restrictPermissions = false,
}) async {}

