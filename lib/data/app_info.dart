import 'package:flutter/services.dart';

/// Метаданные установленного APK, а не вручную указанная версия в интерфейсе.
class AppBuildInfo {
  const AppBuildInfo(this.version, this.build, this.package);
  final String version;
  final String build;
  final String package;
  static const channel = MethodChannel('agroup_storekeeper/app_info');

  static Future<AppBuildInfo?> load() async {
    try {
      final values = await channel.invokeMapMethod<String, dynamic>(
        'getBuildInfo',
      );
      if (values == null) return null;
      return AppBuildInfo(
        '${values['version'] ?? ''}',
        '${values['build'] ?? ''}',
        '${values['package'] ?? ''}',
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
