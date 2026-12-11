import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/location_policy.dart';

void main() {
  group('LocationPolicySettings', () {
    test('uses safe defaults and clamps invalid configuration', () {
      final defaults = LocationPolicySettings.fromMap(const {});
      expect(defaults.intervalMinutes, 7);
      expect(defaults.requestTimeoutSeconds, 45);
      expect(defaults.failureThreshold, 3);
      expect(defaults.maximumFixAgeSeconds, 120);
      expect(defaults.maximumAccuracyMeters, 300);

      final clamped = LocationPolicySettings.fromMap({
        'locationFetchIntervalMinutes': 0,
        'locationRequestTimeoutSeconds': 999,
        'locationFailureThreshold': -1,
        'maximumLocationFixAgeSeconds': 1,
        'minimumLocationAccuracyMeters': 9000,
        'locationMovementThresholdMeters': 0,
      });
      expect(clamped.intervalMinutes, 1);
      expect(clamped.requestTimeoutSeconds, 300);
      expect(clamped.failureThreshold, 1);
      expect(clamped.maximumFixAgeSeconds, 15);
      expect(clamped.maximumAccuracyMeters, 5000);
      expect(clamped.minimumMovementMeters, 1);
    });
  });

  group('LocationWindow', () {
    final now = DateTime.utc(2026, 12, 8, 15);
    final checkout = DateTime.utc(2026, 12, 8, 12);
    final enabled = DateTime.utc(2026, 12, 8, 10);
    final expiry = DateTime.utc(2026, 12, 9, 10);

    LocationWindow window({
      bool session = true,
      bool workday = true,
      bool checkedIn = true,
      bool checkedOut = false,
      DateTime? enabledAt,
      DateTime? expiresAt,
      DateTime? checkoutAt,
      bool dateMatches = true,
      bool sessionMatches = true,
    }) => LocationWindow(
      sessionActive: session,
      eligibleWorkDay: workday,
      checkedIn: checkedIn,
      checkedOut: checkedOut,
      now: now,
      checkoutAt: checkoutAt,
      overrideEnabledAt: enabledAt,
      overrideExpiresAt: expiresAt,
      overrideWorkDateMatches: dateMatches,
      overrideSessionMatches: sessionMatches,
    );

    test('tracks only for an active employee shift on an eligible day', () {
      expect(window().canTrack, isTrue);
      expect(window(session: false).canTrack, isFalse);
      expect(window(workday: false).canTrack, isFalse);
      expect(window(checkedIn: false).canTrack, isFalse);
    });

    test('does not track after checkout without a pre-enabled exception', () {
      expect(window(checkedOut: true, checkoutAt: checkout).canTrack, isFalse);
      expect(
        window(
          checkedOut: true,
          checkoutAt: checkout,
          enabledAt: DateTime.utc(2026, 12, 8, 13),
          expiresAt: expiry,
        ).canTrack,
        isFalse,
      );
    });

    test('allows only a matching exception enabled before checkout', () {
      expect(
        window(
          checkedOut: true,
          checkoutAt: checkout,
          enabledAt: enabled,
          expiresAt: expiry,
        ).canTrack,
        isTrue,
      );
      expect(
        window(
          checkedOut: true,
          checkoutAt: checkout,
          enabledAt: enabled,
          expiresAt: expiry,
          dateMatches: false,
        ).canTrack,
        isFalse,
      );
      expect(
        window(
          checkedOut: true,
          checkoutAt: checkout,
          enabledAt: enabled,
          expiresAt: expiry,
          sessionMatches: false,
        ).canTrack,
        isFalse,
      );
    });

    test('stops after fixed expiry and rejects expiry beyond 24 hours', () {
      expect(
        window(
          checkedOut: true,
          checkoutAt: checkout,
          enabledAt: enabled,
          expiresAt: DateTime.utc(2026, 12, 8, 14),
        ).canTrack,
        isFalse,
      );
      expect(
        window(
          checkedOut: true,
          checkoutAt: checkout,
          enabledAt: enabled,
          expiresAt: enabled.add(const Duration(hours: 24, seconds: 1)),
        ).canTrack,
        isFalse,
      );
    });
  });

  group('locationFixRejection', () {
    final now = DateTime.utc(2026, 12, 8, 15);
    const settings = LocationPolicySettings(
      maximumFixAgeSeconds: 120,
      maximumAccuracyMeters: 300,
    );

    String? reject({
      double latitude = 26.9124,
      double longitude = 75.7873,
      double accuracy = 25,
      DateTime? capturedAt,
    }) => locationFixRejection(
      latitude: latitude,
      longitude: longitude,
      accuracyMeters: accuracy,
      capturedAt: capturedAt ?? now.subtract(const Duration(seconds: 20)),
      now: now,
      settings: settings,
    );

    test('accepts a fresh, accurate fix', () => expect(reject(), isNull));
    test('rejects invalid coordinates', () {
      expect(reject(latitude: 91), 'invalid_coordinates');
      expect(reject(longitude: -181), 'invalid_coordinates');
    });
    test('rejects invalid accuracy', () {
      expect(reject(accuracy: double.nan), 'invalid_accuracy');
      expect(reject(accuracy: -1), 'invalid_accuracy');
    });
    test('rejects stale or implausibly future-dated fixes', () {
      expect(
        reject(capturedAt: now.subtract(const Duration(minutes: 3))),
        'stale_location_fix',
      );
      expect(
        reject(capturedAt: now.add(const Duration(minutes: 1))),
        'stale_location_fix',
      );
    });
    test('rejects fixes beyond the configured accuracy limit', () {
      expect(reject(accuracy: 301), 'inaccurate_location_fix');
    });
  });

  test('an older queued fix cannot replace a newer current fix', () {
    final current = DateTime.utc(2026, 12, 8, 12);
    expect(
      canReplaceLatestLocation(
        incomingCaptureTime: current.subtract(const Duration(minutes: 1)),
        existingCaptureTime: current,
      ),
      isFalse,
    );
    expect(
      canReplaceLatestLocation(
        incomingCaptureTime: current.add(const Duration(minutes: 1)),
        existingCaptureTime: current,
      ),
      isTrue,
    );
    expect(
      canReplaceLatestLocation(
        incomingCaptureTime: current,
        existingCaptureTime: null,
      ),
      isTrue,
    );
  });
}
