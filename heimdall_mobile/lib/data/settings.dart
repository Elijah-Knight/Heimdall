import 'package:flutter/services.dart';

import 'api_client.dart';

const appVersion = '1.0.0+1';

class AppSettings {
  final String baseUrl;
  final int refreshSeconds;
  final String authToken;
  final bool credentialsUnavailable;
  const AppSettings({
    this.baseUrl = 'http://10.0.2.2:8765',
    this.refreshSeconds = 5,
    this.authToken = '',
    this.credentialsUnavailable = false,
  });
}

class SettingsStore {
  static const channel = MethodChannel('com.heimdall/settings');
  Future<AppSettings> load() async {
    final values = await channel.invokeMapMethod<String, dynamic>('load') ?? {};
    final url = values['api_base_url'] as String?;
    final interval = values['refresh_seconds'] as int?;
    return AppSettings(
      baseUrl: url == null
          ? const AppSettings().baseUrl
          : normalizeBaseUrl(url),
      refreshSeconds: interval != null && interval >= 2 && interval <= 300
          ? interval
          : 5,
      authToken: values['auth_token'] as String? ?? '',
      credentialsUnavailable: values['credential_error'] as bool? ?? false,
    );
  }

  Future<void> save(AppSettings settings) async {
    if (!validTokenFormat(settings.authToken)) {
      throw const ApiException(
        'Enter the 64-character authentication token from your backend configuration.',
      );
    }
    if (settings.refreshSeconds < 2 || settings.refreshSeconds > 300) {
      throw const ApiException(
        'Choose a refresh interval between 2 and 300 seconds.',
      );
    }
    bool? saved;
    try {
      saved = await channel.invokeMethod<bool>('save', {
        'api_base_url': normalizeBaseUrl(settings.baseUrl),
        'refresh_seconds': settings.refreshSeconds,
        'auth_token': settings.authToken,
      });
    } on PlatformException {
      throw const ApiException(
        'Secure credential storage is unavailable. Re-enter the token or clear app data.',
      );
    }
    if (saved != true) {
      throw const ApiException(
        'The settings could not be saved on this device.',
      );
    }
  }
}
