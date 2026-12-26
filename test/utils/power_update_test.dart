import 'package:PiliPlus/utils/update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stable tags use numeric version order and skip same release', () {
    expect(Update.isNewerRelease('v2.2.4', '2.2.4'), isFalse);
    expect(Update.isNewerRelease('v2.2.10', '2.2.9'), isTrue);
    expect(Update.isNewerRelease('2.3.0', '2.2.9'), isTrue);
    expect(Update.isNewerRelease('v2.2.3', '2.2.4'), isFalse);
    expect(Update.isNewerRelease('v3.0.0-beta', '2.2.4'), isFalse);
  });
}
