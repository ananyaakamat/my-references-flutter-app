import 'package:url_launcher/url_launcher.dart';

class UrlLauncherHelper {
  static bool isValidWebUrl(String value) {
    final trimmed = value.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return false;
    }
    return uri.scheme.toLowerCase() == 'http' ||
        uri.scheme.toLowerCase() == 'https';
  }

  static Future<bool> launchWebUrl(String value) async {
    final trimmed = value.trim();
    if (!isValidWebUrl(trimmed)) {
      return false;
    }

    try {
      final uri = Uri.parse(trimmed);
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
