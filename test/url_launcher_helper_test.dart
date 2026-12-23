import 'package:flutter_test/flutter_test.dart';
import 'package:my_records/core/utils/url_launcher_helper.dart';

void main() {
  group('UrlLauncherHelper.isValidWebUrl', () {
    test('accepts valid http and https URLs', () {
      expect(
        UrlLauncherHelper.isValidWebUrl('https://example.com/page'),
        isTrue,
      );
      expect(
        UrlLauncherHelper.isValidWebUrl('http://example.com'),
        isTrue,
      );
    });

    test('rejects ordinary text and malformed URLs', () {
      expect(UrlLauncherHelper.isValidWebUrl('example.com'), isFalse);
      expect(UrlLauncherHelper.isValidWebUrl('ftp://example.com'), isFalse);
      expect(UrlLauncherHelper.isValidWebUrl('https://'), isFalse);
      expect(UrlLauncherHelper.isValidWebUrl('not a URL'), isFalse);
    });
  });
}
