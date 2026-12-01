import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// The installed app version, such as "1.1.0+3". Empty where the platform
/// cannot say, as in widget tests.
class AppVersion {
  const AppVersion(this.value);

  final String value;

  /// "1.1.0 (3)", the way Play shows it.
  String get label {
    final parts = value.split('+');
    if (parts.length != 2 || parts[1].isEmpty) return value;
    return '${parts[0]} (${parts[1]})';
  }
}

Future<AppVersion> loadAppVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
    return AppVersion('${info.version}+${info.buildNumber}');
  } catch (e) {
    debugPrint('App version unavailable: $e');
    return const AppVersion('');
  }
}

/// One of the values the security rules accept for `os`.
String get platformName {
  if (kIsWeb) return 'web';
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => 'android',
    TargetPlatform.iOS => 'ios',
    _ => 'other',
  };
}
