package `in`.echelbee.fsm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LocationQueuePolicyTest {
    @Test
    fun scheduledFailuresRequireAnActualDueAttemptRatherThanEveryRefresh() {
        assertFalse(LocationQueuePolicy.shouldRequestScheduledFix(100_000, 99_000, 0, 7 * 60_000L, false))
        assertFalse(LocationQueuePolicy.shouldRequestScheduledFix(100_000, 0, 0, 7 * 60_000L, true))
        assertTrue(LocationQueuePolicy.shouldRequestScheduledFix(100_000, 0, 0, 7 * 60_000L, false))
        assertFalse(LocationQueuePolicy.shouldRequestScheduledFix(100_000, 0, 99_000, 7 * 60_000L, false))
        assertTrue(LocationQueuePolicy.shouldRequestScheduledFix(520_000, 0, 100_000, 7 * 60_000L, false))
    }

    @Test
    fun adminFetchWaitsUntilAttendanceAndRequiredExceptionAreLoaded() {
        assertTrue(
            LocationQueuePolicy.shouldDeferRequestUntilAttendanceReady(
                checkInReady = false,
                checkOutReady = true,
                checkedOut = false,
                overrideReady = true,
                leaveReady = true,
                holidayReady = true,
                sessionReady = true,
            ),
        )
        assertTrue(
            LocationQueuePolicy.shouldDeferRequestUntilAttendanceReady(
                checkInReady = true,
                checkOutReady = true,
                checkedOut = true,
                overrideReady = false,
                leaveReady = true,
                holidayReady = true,
                sessionReady = true,
            ),
        )
        assertFalse(
            LocationQueuePolicy.shouldDeferRequestUntilAttendanceReady(
                checkInReady = true,
                checkOutReady = true,
                checkedOut = false,
                overrideReady = false,
                leaveReady = true,
                holidayReady = true,
                sessionReady = true,
            ),
        )
        assertTrue(
            LocationQueuePolicy.shouldDeferRequestUntilAttendanceReady(
                checkInReady = true,
                checkOutReady = true,
                checkedOut = false,
                overrideReady = true,
                leaveReady = false,
                holidayReady = true,
                sessionReady = true,
            ),
        )
    }

    @Test
    fun currentFixMustBeFreshAndWithinAccuracyLimit() {
        assertEquals(
            null,
            LocationQueuePolicy.locationFixRejection(99_000L, 100_000L, 30_000L, 20.0, 100.0),
        )
        assertEquals(
            "stale_location_fix",
            LocationQueuePolicy.locationFixRejection(1L, 100_000L, 30_000L, 20.0, 100.0),
        )
        assertEquals(
            "inaccurate_location_fix",
            LocationQueuePolicy.locationFixRejection(99_000L, 100_000L, 30_000L, 101.0, 100.0),
        )
    }

    @Test
    fun queuedLocationReplaysOnlyForItsOriginalAuthenticatedSession() {
        assertTrue(LocationQueuePolicy.mayReplayForSession("employee-a", "session-1", "employee-a", "session-1"))
        assertFalse(LocationQueuePolicy.mayReplayForSession("employee-a", "session-1", "employee-b", "session-2"))
        assertFalse(LocationQueuePolicy.mayReplayForSession("employee-a", "session-1", "employee-a", "session-2"))
        assertFalse(LocationQueuePolicy.mayReplayForSession("employee-a", null, "employee-a", "session-1"))
    }

    @Test
    fun failureCounterResetsAfterSuccessAndIgnoresOutsideWindowResults() {
        assertEquals(0, LocationQueuePolicy.nextConsecutiveFailureCount(2, failed = false, threshold = 3, succeeded = true))
        assertEquals(2, LocationQueuePolicy.nextConsecutiveFailureCount(2, failed = false, threshold = 3))
        assertEquals(3, LocationQueuePolicy.nextConsecutiveFailureCount(2, failed = true, threshold = 3))
        assertEquals(3, LocationQueuePolicy.nextConsecutiveFailureCount(3, failed = true, threshold = 3))
    }

    @Test
    fun lateOrSupersededRequestCannotBeTreatedAsCurrent() {
        assertTrue(LocationQueuePolicy.isCurrentPendingRequest("r-1", "r-1", "pending"))
        assertFalse(LocationQueuePolicy.isCurrentPendingRequest("r-1", "r-2", "pending"))
        assertFalse(LocationQueuePolicy.isCurrentPendingRequest("r-1", "r-1", "timed_out"))
    }
}
