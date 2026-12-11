import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/android_app_updates.dart';

void main() {
  final metadata = <String, dynamic>{
    'versionCode': 34,
    'versionName': '1.1.23',
    'sizeBytes': 77851510,
    'sha256': 'a' * 64,
    'releaseNotes': 'Android app updates',
  };

  test('uses only the official APK path for the validated build number', () {
    final release = AndroidRelease.fromMap({
      ...metadata,
      'downloadUrl': 'https://elsewhere.invalid/some.apk',
    });
    expect(
      release.downloadUri.toString(),
      'https://echelbee.in/fsm-portal/app-updates/EchElBeeFSM_build_34.apk',
    );
    expect(release.toMap(), metadata);
  });

  test('rejects invalid checksums, builds, and APK sizes', () {
    for (final change in [
      {'sha256': 'abcd'},
      {'versionCode': 0},
      {'versionCode': '34'},
      {'versionName': '1.2.3/invalid'},
      {'sizeBytes': 0},
      {'sizeBytes': 157286401},
    ]) {
      expect(
        () => AndroidRelease.fromMap({...metadata, ...change}),
        throwsFormatException,
      );
    }
  });
}
