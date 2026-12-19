import 'package:flutter/foundation.dart';

class AppConfig {
  static const String appName = 'Vela';

  static String get apiBaseUrl {
    const envUrl = String.fromEnvironment('VELA_API_URL');
    if (envUrl.isNotEmpty) return envUrl;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:3000/api/v1';
    }
    return 'http://localhost:3000/api/v1';
  }
}
