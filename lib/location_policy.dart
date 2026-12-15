/// Shared, deterministic policy helpers for work-location capture.
///
/// Android Firestore rules remain the server-side authority. These helpers
/// keep the Flutter admin UI and unit-tested policy decisions consistent.
class LocationPolicySettings {
  const LocationPolicySettings({
    this.intervalMinutes = 7,
    this.requestTimeoutSeconds = 45,
    this.failureThreshold = 3,
    this.maximumFixAgeSeconds = 120,
    this.maximumAccuracyMeters = 1000,
    this.minimumMovementMeters = 25,
  });

  final int intervalMinutes;
  final int requestTimeoutSeconds;
  final int failureThreshold;
  final int maximumFixAgeSeconds;
  final int maximumAccuracyMeters;
  final int minimumMovementMeters;

  factory LocationPolicySettings.fromMap(Map<String, Object?> values) =>
      LocationPolicySettings(
        intervalMinutes: _boundedInt(
          values['locationFetchIntervalMinutes'],
          7,
          1,
          1440,
        ),
        requestTimeoutSeconds: _boundedInt(
          values['locationRequestTimeoutSeconds'],
          45,
          5,
          1000,
        ),
        failureThreshold: _boundedInt(
          values['locationFailureThreshold'],
          3,
          1,
          10,
        ),
        maximumFixAgeSeconds: _boundedInt(
          values['maximumLocationFixAgeSeconds'],
          120,
          15,
          1800,
        ),
        maximumAccuracyMeters: _boundedInt(
          values['minimumLocationAccuracyMeters'],
          300,
          0,
          5000,
        ),
        minimumMovementMeters: _boundedInt(
          values['locationMovementThresholdMeters'],
          25,
          1,
          1000,
        ),
      );

  static int _boundedInt(Object? value, int fallback, int min, int max) {
    final number = value is num ? value.toInt() : fallback;
    return number.clamp(min, max).toInt();
  }
}

class LocationWindow {
  const LocationWindow({
    required this.sessionActive,
    required this.eligibleWorkDay,
    required this.checkedIn,
    required this.checkedOut,
    required this.now,
    this.checkoutAt,
    this.overrideEnabledAt,
    this.overrideExpiresAt,
    this.overrideWorkDateMatches = false,
    this.overrideSessionMatches = false,
  });

  final bool sessionActive;
  final bool eligibleWorkDay;
  final bool checkedIn;
  final bool checkedOut;
  final DateTime now;
  final DateTime? checkoutAt;
  final DateTime? overrideEnabledAt;
  final DateTime? overrideExpiresAt;
  final bool overrideWorkDateMatches;
  final bool overrideSessionMatches;

  bool get canTrack {
    if (!sessionActive || !eligibleWorkDay || !checkedIn) return false;
    if (!checkedOut) return true;
    final enabledAt = overrideEnabledAt;
    final expiresAt = overrideExpiresAt;
    final checkout = checkoutAt;
    if (enabledAt == null || expiresAt == null || checkout == null) {
      return false;
    }
    final hardExpiry = enabledAt.add(const Duration(hours: 24));
    return overrideWorkDateMatches &&
        overrideSessionMatches &&
        enabledAt.isBefore(checkout) &&
        enabledAt.isBefore(now) &&
        expiresAt.isAfter(now) &&
        !expiresAt.isAfter(hardExpiry);
  }
}

String? locationFixRejection({
  required double latitude,
  required double longitude,
  required double accuracyMeters,
  required DateTime capturedAt,
  required DateTime now,
  required LocationPolicySettings settings,
}) {
  if (!latitude.isFinite || latitude < -90 || latitude > 90) {
    return 'invalid_coordinates';
  }
  if (!longitude.isFinite || longitude < -180 || longitude > 180) {
    return 'invalid_coordinates';
  }
  if (!accuracyMeters.isFinite || accuracyMeters < 0) {
    return 'invalid_accuracy';
  }
  final age = now.difference(capturedAt);
  if (age < const Duration(seconds: -30) ||
      age > Duration(seconds: settings.maximumFixAgeSeconds)) {
    return 'stale_location_fix';
  }
  if (settings.maximumAccuracyMeters > 0 &&
      accuracyMeters > settings.maximumAccuracyMeters) {
    return 'inaccurate_location_fix';
  }
  return null;
}

bool canReplaceLatestLocation({
  required DateTime incomingCaptureTime,
  required DateTime? existingCaptureTime,
}) =>
    existingCaptureTime == null ||
    !incomingCaptureTime.isBefore(existingCaptureTime);
