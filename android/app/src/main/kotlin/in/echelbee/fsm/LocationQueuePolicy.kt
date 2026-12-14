package `in`.echelbee.fsm

/** Pure checks shared by the encrypted offline queue and its unit tests. */
internal object LocationQueuePolicy {
    fun shouldRequestScheduledFix(
        nowMillis: Long,
        lastAcknowledgedAtMillis: Long,
        lastAttemptAtMillis: Long,
        intervalMillis: Long,
        inFlight: Boolean,
    ): Boolean {
        if (inFlight) return false
        val latest = maxOf(lastAcknowledgedAtMillis, lastAttemptAtMillis)
        return latest <= 0L || nowMillis < latest || nowMillis - latest >= intervalMillis
    }

    fun shouldDeferRequestUntilAttendanceReady(
        checkInReady: Boolean,
        checkOutReady: Boolean,
        checkedOut: Boolean,
        overrideReady: Boolean,
        leaveReady: Boolean,
        holidayReady: Boolean,
        sessionReady: Boolean,
    ): Boolean =
        !checkInReady || !checkOutReady || !leaveReady || !holidayReady ||
            !sessionReady || (checkedOut && !overrideReady)

    fun locationFixRejection(
        capturedAtMillis: Long,
        nowMillis: Long,
        maximumAgeMillis: Long,
        accuracyMeters: Double,
        maximumAccuracyMeters: Double,
    ): String? {
        val age = nowMillis - capturedAtMillis
        return when {
            capturedAtMillis <= 0L || age < -30_000L || age > maximumAgeMillis ->
                "stale_location_fix"
            !accuracyMeters.isFinite() || accuracyMeters < 0.0 ->
                "inaccurate_location_fix"
            maximumAccuracyMeters > 0.0 && accuracyMeters > maximumAccuracyMeters ->
                "inaccurate_location_fix"
            else -> null
        }
    }

    fun mayReplayForSession(
        queuedUid: String?,
        queuedSessionId: String?,
        activeUid: String?,
        activeSessionId: String?,
    ): Boolean =
        !queuedUid.isNullOrBlank() &&
            !queuedSessionId.isNullOrBlank() &&
            queuedUid == activeUid &&
            queuedSessionId == activeSessionId

    fun nextConsecutiveFailureCount(
        previous: Int,
        failed: Boolean,
        threshold: Int,
        succeeded: Boolean = false,
    ): Int {
        if (succeeded) return 0
        val current = previous.coerceAtLeast(0)
        if (!failed) return current
        return (current + 1).coerceAtMost(threshold.coerceAtLeast(1))
    }

    fun isCurrentPendingRequest(
        expectedRequestId: String,
        storedRequestId: String?,
        storedStatus: String?,
    ): Boolean =
        expectedRequestId.isNotBlank() &&
            storedRequestId == expectedRequestId &&
            storedStatus == "pending"
}
