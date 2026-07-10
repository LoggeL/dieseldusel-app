import 'package:dieseldusel/services/updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('semantic update comparison', () {
    test('compares major, minor, and patch versions', () {
      expect(AppUpdater.isNewerVersion('1.10.4', '1.10.3'), isTrue);
      expect(AppUpdater.isNewerVersion('1.11.0', '1.10.9'), isTrue);
      expect(AppUpdater.isNewerVersion('2.0.0', '1.99.99'), isTrue);
      expect(AppUpdater.isNewerVersion('1.10.3', '1.10.3'), isFalse);
      expect(AppUpdater.isNewerVersion('1.10.2', '1.10.3'), isFalse);
    });

    test('orders prereleases according to SemVer', () {
      expect(AppUpdater.isNewerVersion('1.10.3', '1.10.3-beta.2'), isTrue);
      expect(
        AppUpdater.isNewerVersion('1.10.3-beta.2', '1.10.3-beta.1'),
        isTrue,
      );
      expect(AppUpdater.isNewerVersion('1.10.3-beta.1', '1.10.3'), isFalse);
    });

    test('rejects malformed versions instead of coercing them to zero', () {
      expect(AppUpdater.isNewerVersion('latest', '1.10.3'), isFalse);
      expect(AppUpdater.isNewerVersion('1.10', '1.10.3'), isFalse);
      expect(AppUpdater.isNewerVersion('1.010.4', '1.10.3'), isFalse);
    });
  });
}
