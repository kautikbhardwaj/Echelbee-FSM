package `in`.echelbee.fsm

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.BitmapFactory
import android.location.Location
import android.location.LocationManager
import android.location.LocationListener
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.telephony.PhoneStateListener
import android.telephony.TelephonyManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.CurrentLocationRequest
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import com.google.firebase.firestore.MetadataChanges
import com.google.firebase.firestore.Source
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.Timestamp
import com.google.firebase.firestore.DocumentReference
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.ListenerRegistration
import java.text.SimpleDateFormat
import java.util.concurrent.atomic.AtomicBoolean
import org.json.JSONObject
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone

class EmployeeLocationService : Service() {
    private var employeeUid: String? = null
    private var employeeName: String = "Employee"
    private var employeeSessionId: String? = null
    private var sessionDataReady = false
    private var employeeSessionActive = false
    private var processedRequestId: String? = null
    private var pendingRequestId: String? = null
    private var requestWriteInFlight = false
    private var encryptedQueueDrainInFlight = false
    private var encryptedQueueDrainRequested = false
    private var scheduledFixInFlight = false
    private var lastScheduledAttemptAt = 0L
    private var scheduledFixCancellation: CancellationTokenSource? = null
    private var employeeId: String = ""
    private var employeeDesignation: String = ""
    private var employeeDeviceId: String = ""
    private var workStartMinute: Int = WEEKDAY_START_MINUTES
    private var workEndMinute: Int = WEEKDAY_END_MINUTES
    private var saturdayEndMinute: Int = SATURDAY_CUTOFF_MINUTES
    private var locationCallback: LocationCallback? = null
    private var adminFixCallback: LocationCallback? = null
    private var nativeFixListener: LocationListener? = null
    private var adminNativeFixListener: LocationListener? = null
    private var adminRequestStartedElapsedNanos = 0L
    private var adminRequestTimeout: Runnable? = null
    private var adminResponseHandled: AtomicBoolean? = null
    private var shiftWakeLock: PowerManager.WakeLock? = null
    private var shiftWakeLockRenewAt = 0L
    private var locationUpdatesActive = false
    private var locationStartPending = false
    private var requestListener: ListenerRegistration? = null
    private var locationOverrideListener: ListenerRegistration? = null
    private var attendanceListener: ListenerRegistration? = null
    private var checkInListener: ListenerRegistration? = null
    private var attendanceListenDate: String? = null
    private var checkedInToday = false
    private var checkedOutToday = false
    private var checkedOutAtMillis: Long? = null
    private var checkInDataReady = false
    private var checkOutDataReady = false
    private var locationOverrideDataReady = false
    private var locationOverrideStatus: String? = null
    private var locationOverrideWorkDate: String? = null
    private var locationOverrideSessionId: String? = null
    private var locationOverrideEnabledAtMillis: Long? = null
    private var locationOverrideExpiresAtMillis: Long? = null
    private var locationOverrideExpiryElapsedMillis: Long? = null
    private var notificationShowsTracking = false
    private var leaveListener: ListenerRegistration? = null
    private var holidayListener: ListenerRegistration? = null
    private var settingsListener: ListenerRegistration? = null
    private var sessionListener: ListenerRegistration? = null
    private var updateIntervalMs = DEFAULT_UPDATE_INTERVAL_MS
    private var locationRequestTimeoutMs = DEFAULT_LOCATION_REQUEST_TIMEOUT_MS
    private var maximumLocationFixAgeMs = DEFAULT_MAX_LOCATION_FIX_AGE_MS
    private var minimumLocationAccuracyMeters = DEFAULT_MIN_LOCATION_ACCURACY_METERS
    private var locationMovementThresholdMeters = DEFAULT_MOVEMENT_THRESHOLD_METERS
    private var failedFetchThreshold = DEFAULT_FAILURE_THRESHOLD
    private var approvedLeaveRanges: List<Pair<String, String>> = emptyList()
    private var holidayDates: Set<String> = emptySet()
    private var weeklyOffDays: Set<Int> = setOf(0)
    private var leaveDataReady = false
    private var holidayDataReady = false
    private var telephonyManager: TelephonyManager? = null
    private var phoneStateListener: PhoneStateListener? = null
    private var activeCallRef: DocumentReference? = null
    private var activeCallStartedMillis: Long? = null
    private var incomingNumber: String = ""
    private val handler = Handler(Looper.getMainLooper())
    private val db by lazy { FirebaseFirestore.getInstance() }
    private var providerReceiverRegistered = false
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var lastProviderEnabled: Boolean? = null
    private val providerReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val enabled = isDeviceLocationEnabled()
            if (lastProviderEnabled == enabled) return
            lastProviderEnabled = enabled
            val uid = employeeUid ?: return
            // Provider changes invalidate existing fused callbacks. Restart only
            // inside the authorized attendance window, and request a fresh fix
            // immediately on recovery rather than waiting another full interval.
            stopLocationUpdates()
            lastScheduledAttemptAt = 0L
            refreshSchedule()
            if (enabled && isLocationTrackingTime()) checkLocationFailure(uid, force = true)
        }
    }

    override fun onCreate() {
        super.onCreate()
        lastProviderEnabled = isDeviceLocationEnabled()
        ContextCompat.registerReceiver(this, providerReceiver,
            IntentFilter().apply {
                addAction(LocationManager.PROVIDERS_CHANGED_ACTION)
                addAction(LocationManager.MODE_CHANGED_ACTION)
            }, ContextCompat.RECEIVER_NOT_EXPORTED)
        providerReceiverRegistered = true
        registerNetworkCallback()
    }

    private fun registerNetworkCallback() {
        val manager = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: android.net.Network, capabilities: NetworkCapabilities) {
                if (capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) syncAfterNetworkRecovery()
            }

            override fun onBlockedStatusChanged(network: android.net.Network, blocked: Boolean) {
                if (!blocked) syncAfterNetworkRecovery()
            }

            override fun onAvailable(network: android.net.Network) {
                syncAfterNetworkRecovery()
            }

            private fun syncAfterNetworkRecovery() {
                handler.post {
                    val uid = employeeUid ?: return@post
                    Log.i(TAG, "Network became available; syncing queued location captures")
                    flushEncryptedLocationQueue(uid)
                    reconcilePendingLocationSync(uid)
                    if (isLocationTrackingTime()) {
                        maintainShiftWakeLock(true)
                        checkLocationFailure(uid, force = true)
                    }
                }
            }
        }
        try {
            val request = NetworkRequest.Builder()
                .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .build()
            manager.registerNetworkCallback(request, callback)
            networkCallback = callback
        } catch (error: Exception) {
            Log.w(TAG, "Could not register the immediate location-sync network callback", error)
        }
    }

    private val scheduleRefresh = object : Runnable {
        override fun run() {
            refreshSchedule()
            employeeUid?.let { flushEncryptedLocationQueue(it) }
            if (employeeUid != null) handler.postDelayed(this, SCHEDULE_CHECK_MS)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val preferences = getSharedPreferences(PREFERENCES, MODE_PRIVATE)
        if (intent?.action == ACTION_STOP) {
            preferences.edit().remove(EXTRA_UID).remove(EXTRA_EMPLOYEE_NAME)
                .remove(EXTRA_SESSION_ID).apply()
            stopTracking()
            stopSelf()
            return START_NOT_STICKY
        }
        val uid = intent?.getStringExtra(EXTRA_UID) ?: preferences.getString(EXTRA_UID, null)
        val sessionId = intent?.getStringExtra(EXTRA_SESSION_ID)
            ?: preferences.getString(EXTRA_SESSION_ID, null)
        if (uid.isNullOrBlank() || sessionId.isNullOrBlank() ||
            FirebaseAuth.getInstance().currentUser?.uid != uid
        ) {
            Log.w(TAG, "Scheduled monitoring stopped: no matching signed-in employee")
            stopTracking()
            stopSelf()
            return START_NOT_STICKY
        }
        val name = intent?.getStringExtra(EXTRA_EMPLOYEE_NAME)
            ?: preferences.getString(EXTRA_EMPLOYEE_NAME, "Employee")
            ?: "Employee"
        if (employeeUid == uid && employeeSessionId == sessionId) {
            employeeName = name
            Log.i(TAG, "Monitoring service is already active for the current employee session")
            refreshSchedule()
            return START_STICKY
        }
        LocationSyncWorker.schedule(this, uid)
        preferences.edit().putString(EXTRA_UID, uid)
            .putString(EXTRA_EMPLOYEE_NAME, name)
            .putString(EXTRA_SESSION_ID, sessionId)
            .apply()
        employeeUid = uid
        employeeName = name
        employeeSessionId = sessionId
        db.collection("users").document(uid).get()
            .addOnSuccessListener { profile ->
                employeeId = profile.getString("employeeId").orEmpty()
                employeeDesignation = profile.getString("designation").orEmpty()
            }
        ensureNotificationChannel()
        notificationShowsTracking = false
        val notification = buildNotification(false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        clearSubscriptions()
        listenForSession(uid, sessionId)
        listenForScheduleChanges(uid)
        listenForLocationOverride(uid)
        listenForAdminRequests(uid)
        reconcilePendingLocationSync(uid)
        flushEncryptedLocationQueue(uid)
        handler.removeCallbacks(scheduleRefresh)
        handler.post(scheduleRefresh)
        return START_STICKY
    }

    private fun listenForSession(uid: String, sessionId: String) {
        sessionListener = db.collection("activeEmployeeSessions").document(uid)
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
                if (error != null) {
                    if (error is com.google.firebase.firestore.FirebaseFirestoreException &&
                        error.code == com.google.firebase.firestore.FirebaseFirestoreException.Code.PERMISSION_DENIED
                    ) {
                        Log.w(TAG, "Employee session access was revoked; stopping background monitoring")
                        stopTracking()
                        stopSelf()
                    } else {
                        Log.w(TAG, "Could not refresh the employee session; waiting for connectivity", error)
                    }
                    return@addSnapshotListener
                }
                val active = snapshot?.exists() == true &&
                    snapshot.getString("sessionId") == sessionId &&
                    snapshot.getString("status") == "active"
                // A newly claimed login can first receive the previous session
                // from disk. Pause until the server confirms it instead of
                // shutting down the service on that stale initial snapshot.
                if (!active && snapshot?.metadata?.isFromCache == true) {
                    sessionDataReady = false
                    employeeSessionActive = false
                    refreshSchedule()
                    return@addSnapshotListener
                }
                sessionDataReady = true
                employeeSessionActive = active
                employeeDeviceId = snapshot?.getString("hardwareDeviceId").orEmpty()
                if (!active) {
                    Log.i(TAG, "Employee session is no longer active; stopping background monitoring")
                    stopTracking()
                    stopSelf()
                } else {
                    refreshSchedule()
                }
            }
    }

    private fun listenForScheduleChanges(uid: String) {
        leaveDataReady = false
        holidayDataReady = false
        leaveListener = db.collection("leaveRequests")
            .whereEqualTo("userId", uid)
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    leaveDataReady = false
                    Log.e(TAG, "Could not check approved leave", error)
                    refreshSchedule()
                    return@addSnapshotListener
                }
                approvedLeaveRanges = snapshot?.documents.orEmpty().mapNotNull { document ->
                    val data = document.data ?: return@mapNotNull null
                    if (data["status"] != "approved") return@mapNotNull null
                    if(data["leavePortion"] in listOf("half","first_half","second_half") || (data["dayPortion"] as? Number)?.toDouble()==0.5 || data["halfDay"]==true) return@mapNotNull null
                    val start = data["startDate"] as? String ?: return@mapNotNull null
                    val end = data["endDate"] as? String ?: return@mapNotNull null
                    start to end
                }
                leaveDataReady = true
                refreshSchedule()
            }
        holidayListener = db.collection("holidays").whereEqualTo("isDeleted", false).addSnapshotListener { snapshot, error ->
            if (error != null) {
                holidayDataReady = false
                Log.e(TAG, "Could not check company holidays", error)
                refreshSchedule()
                return@addSnapshotListener
            }
            holidayDates = snapshot?.documents.orEmpty().mapNotNull { document ->
                document.getString("date")
            }.toSet()
            holidayDataReady = true
            refreshSchedule()
        }
        settingsListener = db.collection("appSettings").document("organization")
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    Log.e(TAG, "Could not load Admin location interval", error)
                    return@addSnapshotListener
                }
                weeklyOffDays = (snapshot?.get("weeklyOffDays") as? List<*>)?.mapNotNull { (it as? Number)?.toInt()?.takeIf { day -> day in 0..6 } }?.toSet() ?: setOf(0)
                workStartMinute = (snapshot?.getLong("workStartMinute") ?: WEEKDAY_START_MINUTES.toLong()).toInt()
                workEndMinute = (snapshot?.getLong("workEndMinute") ?: WEEKDAY_END_MINUTES.toLong()).toInt()
                saturdayEndMinute = (snapshot?.getLong("saturdayEndMinute") ?: SATURDAY_CUTOFF_MINUTES.toLong()).toInt()
                val minutes = snapshot?.getLong("locationFetchIntervalMinutes")
                    ?: DEFAULT_INTERVAL_MINUTES
                val nextInterval = minutes.coerceIn(1L, MAX_INTERVAL_MINUTES) * 60_000L
                failedFetchThreshold = (snapshot?.getLong("locationFailureThreshold")
                    ?: DEFAULT_FAILURE_THRESHOLD.toLong()).coerceIn(1L, 10L).toInt()
                locationRequestTimeoutMs = (snapshot?.getLong("locationRequestTimeoutSeconds")
                    ?: DEFAULT_LOCATION_REQUEST_TIMEOUT_MS / 1000L).coerceIn(5L, 300L) * 1000L
                maximumLocationFixAgeMs = (snapshot?.getLong("maximumLocationFixAgeSeconds")
                    ?: DEFAULT_MAX_LOCATION_FIX_AGE_MS / 1000L).coerceIn(15L, 1800L) * 1000L
                minimumLocationAccuracyMeters = (snapshot?.getLong("minimumLocationAccuracyMeters")
                    ?: DEFAULT_MIN_LOCATION_ACCURACY_METERS.toLong()).coerceIn(0L, 5000L).toDouble()
                locationMovementThresholdMeters = (snapshot?.getLong("locationMovementThresholdMeters")
                    ?: DEFAULT_MOVEMENT_THRESHOLD_METERS.toLong()).coerceIn(1L, 1000L).toFloat()
                if (nextInterval != updateIntervalMs) {
                    updateIntervalMs = nextInterval
                    if (locationUpdatesActive || locationStartPending) {
                        stopLocationUpdates()
                        if (isLocationTrackingTime() && isDeviceLocationEnabled()) {
                            startLocationUpdates(uid)
                        }
                    }
                }
                refreshSchedule()
            }
    }

    private fun listenForAdminRequests(uid: String) {
        requestListener = db.collection("locationRequests").document(uid)
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    Log.e(TAG, "Could not listen for Admin location requests", error)
                    return@addSnapshotListener
                }
                val data = snapshot?.data ?: return@addSnapshotListener
                val requestId = data["requestId"] as? String ?: return@addSnapshotListener
                if (data["status"] == "pending" && requestId != processedRequestId) {
                    Log.i(TAG, "Received pending Admin location request $requestId")
                    pendingRequestId = requestId
                    processAdminRequest(uid, requestId)
                }
            }
    }

    private fun listenForLocationOverride(uid: String) {
        locationOverrideDataReady = false
        locationOverrideListener = db.collection("locationOverrides").document(uid)
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    locationOverrideDataReady = false
                    Log.w(TAG, "Could not refresh the temporary location exception", error)
                    refreshSchedule()
                    return@addSnapshotListener
                }
                val data = snapshot?.data
                locationOverrideDataReady = true
                locationOverrideStatus = data?.get("status") as? String
                locationOverrideWorkDate = data?.get("workDate") as? String
                locationOverrideSessionId = data?.get("attendanceSessionId") as? String
                locationOverrideEnabledAtMillis = (data?.get("enabledAt") as? Timestamp)
                    ?.toDate()?.time
                locationOverrideExpiresAtMillis = (data?.get("expiresAt") as? Timestamp)
                    ?.toDate()?.time
                val remaining = (locationOverrideExpiresAtMillis ?: 0L) - System.currentTimeMillis()
                locationOverrideExpiryElapsedMillis = if (locationOverrideStatus == "active") {
                    SystemClock.elapsedRealtime() + remaining.coerceAtLeast(0L)
                } else null
                refreshSchedule()
            }
    }

    private fun processAdminRequest(uid: String, requestId: String) {
        if (requestId == processedRequestId) return
        pendingRequestId = requestId
        if (LocationQueuePolicy.shouldDeferRequestUntilAttendanceReady(
                checkInReady = checkInDataReady,
                checkOutReady = checkOutDataReady,
                checkedOut = checkedOutToday,
                overrideReady = locationOverrideDataReady,
                leaveReady = leaveDataReady,
                holidayReady = holidayDataReady,
                sessionReady = sessionDataReady,
            )
        ) {
            Log.i(TAG, "Deferring admin location request until attendance and exception state are loaded")
            return
        }
        if (!isLocationTrackingTime()) {
            processedRequestId = requestId
            pendingRequestId = null
            acknowledgeUnavailableRequest(uid, requestId, "outside_monitoring_window", null, null)
            return
        }
        if (!isDeviceLocationEnabled()) {
            processedRequestId = requestId
            pendingRequestId = null
            acknowledgeUnavailableRequest(
                uid,
                requestId,
                "device_location_off",
                "location_services_off",
                "The employee’s device location setting was off when the configured failure threshold was reached.",
            )
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED
        ) {
            processedRequestId = requestId
            pendingRequestId = null
            acknowledgeUnavailableRequest(
                uid,
                requestId,
                "location_permission_missing",
                "location_not_updated",
                "The phone did not provide a location fix because location permission was unavailable.",
            )
            return
        }
        processedRequestId = requestId
        val responseHandled = AtomicBoolean(false)
        adminRequestStartedElapsedNanos = SystemClock.elapsedRealtimeNanos()
        adminResponseHandled = responseHandled
        val timeout = Runnable {
            finishAdminRequestFailure(
                uid,
                requestId,
                responseHandled,
                "request_timeout",
                "location_not_updated",
                "The phone did not return a fresh location within the configured response window.",
            )
        }
        adminRequestTimeout = timeout
        handler.postDelayed(timeout, locationRequestTimeoutMs)
        // Start the live provider immediately. getCurrentLocation can wait for
        // an inactive background cache until the request has already expired.
        Log.i(TAG, "Starting live provider for Admin request $requestId")
        startAdminFixUpdates(uid, requestId, responseHandled, timeout)
    }

    private fun isAcceptableAdminFix(location: Location): Boolean =
        LocationQueuePolicy.locationFixRejection(
            capturedAtMillis = location.time,
            nowMillis = System.currentTimeMillis(),
            maximumAgeMillis = maximumLocationFixAgeMs,
            accuracyMeters = location.accuracy.toDouble(),
            maximumAccuracyMeters = minimumLocationAccuracyMeters,
        ) == null

    private fun startAdminFixUpdates(
        uid: String,
        requestId: String,
        responseHandled: AtomicBoolean,
        timeout: Runnable,
    ) {
        if (responseHandled.get() || adminFixCallback != null) return
        if (!isLocationTrackingTime()) {
            finishAdminRequestFailure(
                uid, requestId, responseHandled, "outside_monitoring_window", null, null,
            )
            return
        }
        val callback = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                if (responseHandled.get()) return
                if (!isLocationTrackingTime()) {
                    finishAdminRequestFailure(
                        uid, requestId, responseHandled, "outside_monitoring_window", null, null,
                    )
                    return
                }
                val freshFix = result.locations
                    .filter(::isAcceptableAdminFix)
                    .minByOrNull { it.accuracy }
                if (freshFix != null) {
                    completeAdminLocationRequest(uid, requestId, freshFix, responseHandled, timeout)
                }
            }
        }
        adminFixCallback = callback
        startNativeFixUpdates(uid, forAdmin = true) { fix ->
            if (!responseHandled.get() && fix.elapsedRealtimeNanos >= adminRequestStartedElapsedNanos && isAcceptableAdminFix(fix)) {
                completeAdminLocationRequest(uid, requestId, fix, responseHandled, timeout)
            }
        }
        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 3_000L)
            .setMinUpdateIntervalMillis(1_000L)
            .setMaxUpdateDelayMillis(0L)
            .setMaxUpdateAgeMillis(0L)
            .setWaitForAccurateLocation(false)
            .build()
        try {
            LocationServices.getFusedLocationProviderClient(this)
                .requestLocationUpdates(request, callback, Looper.getMainLooper())
                .addOnSuccessListener {
                    Log.i(TAG, "Waiting for a fresh, accurate device fix for admin request $requestId")
                }
                .addOnFailureListener { error ->
                    Log.e(TAG, "Could not start a fresh admin location request", error)
                    finishAdminRequestFailure(
                        uid,
                        requestId,
                        responseHandled,
                        "no_location_fix",
                        "location_not_updated",
                        "The phone could not start a fresh location request.",
                    )
                }
        } catch (error: SecurityException) {
            Log.e(TAG, "Location permission changed during admin fetch", error)
            finishAdminRequestFailure(
                uid,
                requestId,
                responseHandled,
                "location_permission_missing",
                "location_not_updated",
                "Location permission was unavailable while the Admin request was running.",
            )
        }
    }

    private fun completeAdminLocationRequest(
        uid: String,
        requestId: String,
        location: Location,
        responseHandled: AtomicBoolean,
        timeout: Runnable,
    ) {
        if (!responseHandled.compareAndSet(false, true)) return
        handler.removeCallbacks(timeout)
        if (adminRequestTimeout === timeout) adminRequestTimeout = null
        stopAdminFixUpdates()
        adminResponseHandled = null
        if (pendingRequestId == requestId) pendingRequestId = null
        saveLocation(uid, location, requestId)
    }

    private fun finishAdminRequestFailure(
        uid: String,
        requestId: String,
        responseHandled: AtomicBoolean,
        failureReason: String,
        alertType: String?,
        alertMessage: String?,
    ) {
        if (!responseHandled.compareAndSet(false, true)) return
        adminRequestTimeout?.let(handler::removeCallbacks)
        adminRequestTimeout = null
        stopAdminFixUpdates()
        adminResponseHandled = null
        if (pendingRequestId == requestId) pendingRequestId = null
        acknowledgeUnavailableRequest(uid, requestId, failureReason, alertType, alertMessage)
    }

    private fun stopAdminFixUpdates() {
        adminNativeFixListener?.let { (getSystemService(LOCATION_SERVICE) as LocationManager).removeUpdates(it) }
        adminNativeFixListener = null
        val callback = adminFixCallback ?: return
        LocationServices.getFusedLocationProviderClient(this).removeLocationUpdates(callback)
        adminFixCallback = null
    }

    private fun acknowledgeUnavailableRequest(
        uid: String,
        requestId: String,
        failureReason: String,
        alertType: String?,
        alertMessage: String?,
    ) {
        val request = db.collection("locationRequests").document(uid)
        val requestHistory = db.collection("locationRequestEvents").document(requestId)
        db.runTransaction { transaction ->
            val snapshot = transaction.get(request)
            val historySnapshot = transaction.get(requestHistory)
            val data = snapshot.data ?: return@runTransaction 0
            if (!LocationQueuePolicy.isCurrentPendingRequest(
                    expectedRequestId = requestId,
                    storedRequestId = data["requestId"] as? String,
                    storedStatus = data["status"] as? String,
                )
            ) {
                return@runTransaction 0
            }
            val countsAsFailure = failureReason != "outside_monitoring_window"
            val oldCount = (data["consecutiveFailureCount"] as? Long)?.toInt() ?: 0
            val nextCount = LocationQueuePolicy.nextConsecutiveFailureCount(
                previous = oldCount,
                failed = countsAsFailure,
                threshold = 10,
            )
            if (countsAsFailure) {
                val attemptRef = db.collection("locationAttemptEvents")
                    .document("employee_manual_$requestId")
                transaction.set(
                    attemptRef,
                    mapOf(
                        "userId" to uid,
                        "employeeName" to employeeName,
                        "employeeId" to employeeId,
                        "attemptId" to "employee_manual_$requestId",
                        "requestId" to requestId,
                        "attemptNumber" to nextCount,
                        "source" to "employee_manual_response",
                        "status" to "failed",
                        "failureType" to "location_not_updated",
                        "failureReason" to failureReason,
                        "locationServicesEnabled" to isDeviceLocationEnabled(),
                        "mobileDataEnabled" to isMobileDataEnabled(),
                        "requestedByUid" to data["requestedByUid"],
                        "sessionId" to employeeSessionId,
                        "eventAt" to FieldValue.serverTimestamp(),
                        "createdAt" to FieldValue.serverTimestamp(),
                    ),
                )
            }
            transaction.update(
                request,
                mapOf(
                    "status" to if (countsAsFailure) "unavailable" else "outside_window",
                    "responseRequestId" to requestId,
                    "respondedAt" to FieldValue.serverTimestamp(),
                    "failureReason" to failureReason,
                    "consecutiveFailureCount" to nextCount,
                ),
            )
            if (historySnapshot.exists() && historySnapshot.getString("status") == "pending") {
                transaction.update(requestHistory, mapOf(
                    "status" to if (countsAsFailure) "unavailable" else "outside_window",
                    "responseRequestId" to requestId,
                    "failureReason" to failureReason,
                    "respondedAt" to FieldValue.serverTimestamp(),
                    "locationServicesEnabled" to isDeviceLocationEnabled(),
                    "mobileDataEnabled" to isMobileDataEnabled(),
                ))
            }
            nextCount
        }.addOnSuccessListener { failureCount ->
            if (pendingRequestId == requestId) pendingRequestId = null
        }.addOnFailureListener { error ->
            Log.e(TAG, "Could not record failed Admin location fetch", error)
        }
    }

    private fun dateKeyNow(): String {
        return dateKeyFor(Date())
    }

    private fun dateKeyFor(date: Date): String {
        val formatter = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        formatter.timeZone = TimeZone.getTimeZone("Asia/Kolkata")
        return formatter.format(date)
    }

    private fun isWithinWorkHours(): Boolean {
        val calendar = Calendar.getInstance(TimeZone.getTimeZone("Asia/Kolkata"))
        val weekday = calendar.get(Calendar.DAY_OF_WEEK)
        val minutes = calendar.get(Calendar.HOUR_OF_DAY) * 60 + calendar.get(Calendar.MINUTE)
        return when (weekday) {
            Calendar.MONDAY, Calendar.TUESDAY, Calendar.WEDNESDAY, Calendar.THURSDAY, Calendar.FRIDAY ->
                minutes >= workStartMinute && minutes < workEndMinute
            Calendar.SATURDAY -> minutes >= workStartMinute && minutes < saturdayEndMinute
            else -> false
        }
    }

    private fun isEligibleWorkDay(): Boolean {
        if (!leaveDataReady || !holidayDataReady) return false
        if(weeklyOffDays.contains(Calendar.getInstance(TimeZone.getTimeZone("Asia/Kolkata")).get(Calendar.DAY_OF_WEEK)-1))return false
        val today = dateKeyNow()
        if (holidayDates.contains(today)) return false
        if (approvedLeaveRanges.any { (start, end) -> today >= start && today <= end }) return false
        return true
    }

    private fun isMonitoringTime(): Boolean =
        !checkedOutToday && isEligibleWorkDay() && isWithinWorkHours()

    private fun isMobileDataMonitoringTime(): Boolean =
        sessionDataReady && employeeSessionActive && checkInDataReady && checkOutDataReady &&
            checkedInToday && !checkedOutToday && isEligibleWorkDay()

    private fun isLocationTrackingTime(): Boolean {
        if (!sessionDataReady || !employeeSessionActive) return false
        if (!checkInDataReady || !checkOutDataReady) return false
        if (!checkedInToday || !isEligibleWorkDay()) return false
        if (!checkedOutToday) return true
        if (!locationOverrideDataReady || locationOverrideStatus != "active") return false
        val uid = employeeUid ?: return false
        val today = trackingWorkDate()
        val enabledAt = locationOverrideEnabledAtMillis ?: return false
        val expiresAt = locationOverrideExpiresAtMillis ?: return false
        val elapsedExpiry = locationOverrideExpiryElapsedMillis ?: return false
        val checkoutAt = checkedOutAtMillis ?: return false
        return locationOverrideWorkDate == today &&
            locationOverrideSessionId == "${uid}_$today" &&
            enabledAt < checkoutAt &&
            expiresAt > System.currentTimeMillis() &&
            SystemClock.elapsedRealtime() < elapsedExpiry &&
            expiresAt <= enabledAt + MAX_LOCATION_EXCEPTION_MS
    }

    private fun trackingWorkDate(): String {
        val expires = locationOverrideExpiresAtMillis ?: return dateKeyNow()
        val enabled = locationOverrideEnabledAtMillis ?: return dateKeyNow()
        val day = locationOverrideWorkDate
        return if (locationOverrideStatus == "active" && !day.isNullOrBlank() &&
            expires > System.currentTimeMillis() && expires <= enabled + MAX_LOCATION_EXCEPTION_MS
        ) day else dateKeyNow()
    }

    private fun listenForTodayAttendance(uid: String) {
        val today = trackingWorkDate()
        if (attendanceListenDate == today && attendanceListener != null && checkInListener != null) return
        attendanceListener?.remove()
        checkInListener?.remove()
        attendanceListener = null
        checkInListener = null
        attendanceListenDate = today
        checkedInToday = false
        checkedOutToday = false
        checkedOutAtMillis = null
        checkInDataReady = false
        checkOutDataReady = false
        checkInListener = db.collection("attendance").document("${uid}_${today}_in")
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    checkInDataReady = false
                    Log.e(TAG, "Could not check today's check-in", error)
                    refreshSchedule()
                    return@addSnapshotListener
                }
                checkedInToday = snapshot?.exists() == true && snapshot.getBoolean("voided") != true
                checkInDataReady = true
                refreshSchedule()
            }
        attendanceListener = db.collection("attendance").document("${uid}_${today}_out")
            .addSnapshotListener(MetadataChanges.INCLUDE) { snapshot, error ->
                if (error != null) {
                    checkOutDataReady = false
                    Log.e(TAG, "Could not check today's checkout", error)
                    refreshSchedule()
                    return@addSnapshotListener
                }
                checkedOutToday = snapshot?.exists() == true && snapshot.getBoolean("voided") != true
                checkedOutAtMillis = if (checkedOutToday) {
                    snapshot?.getTimestamp("eventAt")?.toDate()?.time
                } else null
                // An old cached checkout may have been voided/regularized on
                // the server. Do not terminate the service before reconciling.
                checkOutDataReady = !checkedOutToday || snapshot?.metadata?.isFromCache != true ||
                    snapshot?.metadata?.hasPendingWrites() == true
                refreshSchedule()
            }
    }

    private fun refreshSchedule() {
        val uid = employeeUid ?: return
        if (FirebaseAuth.getInstance().currentUser?.uid != uid) {
            stopTracking()
            stopSelf()
            return
        }
        listenForTodayAttendance(uid)
        val pendingRequest = pendingRequestId
        if (pendingRequest != null &&
            !LocationQueuePolicy.shouldDeferRequestUntilAttendanceReady(
                checkInReady = checkInDataReady,
                checkOutReady = checkOutDataReady,
                checkedOut = checkedOutToday,
                overrideReady = locationOverrideDataReady,
                leaveReady = leaveDataReady,
                holidayReady = holidayDataReady,
                sessionReady = sessionDataReady,
            )
        ) {
            // Resolve the request against the now-loaded shift state before a
            // checkout branch can stop the service and discard its listener.
            processAdminRequest(uid, pendingRequest)
        }
        val locationNow = isLocationTrackingTime()
        if (checkInDataReady && checkOutDataReady && checkedOutToday && !locationNow) {
            Log.i(TAG, "Checkout completed without a valid pre-enabled exception; stopping location monitoring")
            stopTracking()
            stopSelf()
            return
        }
        if (checkInDataReady && checkedInToday && leaveDataReady && holidayDataReady && !isEligibleWorkDay()) {
            Log.i(TAG, "Work monitoring stopped because this date is an approved leave or company holiday")
            stopTracking()
            stopSelf()
            return
        }
        maintainShiftWakeLock(locationNow)
        updateMonitoringNotification(locationNow)
        if (locationNow) {
            checkLocationFailure(uid)
            if (isDeviceLocationEnabled()) {
                startLocationUpdates(uid)
            } else {
                stopLocationUpdates()
            }
            pendingRequestId?.let { processAdminRequest(uid, it) }
        } else {
            stopLocationUpdates()
        }
        if (isMobileDataMonitoringTime()) checkMobileDataFailure(uid)
        else clearFailure(uid, "mobile_data_off")
        if (isMonitoringTime()) registerCallStateListener(uid)
        else if (activeCallRef == null) unregisterCallStateListener()
    }

    private fun checkLocationFailure(uid: String, force: Boolean = false) {
        val now = System.currentTimeMillis()
        val lastAcknowledged = getSharedPreferences(PREFERENCES, MODE_PRIVATE)
            .getLong("last_location_synced_at_$uid", 0L)
        if (scheduledFixInFlight || (!force && !LocationQueuePolicy.shouldRequestScheduledFix(
                now, lastAcknowledged, lastScheduledAttemptAt, updateIntervalMs, scheduledFixInFlight,
            ))) return
        lastScheduledAttemptAt = now
        if (!isDeviceLocationEnabled()) {
            recordTimedFailure(
                uid, "location_not_updated", now,
                "device_location_off",
            )
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED
        ) {
            recordTimedFailure(uid, "location_not_updated", now, "location_permission_missing")
            return
        }
        // A passive balanced-power listener can stop delivering when the phone
        // is stationary. Request an actual fresh fix before recording a failure.
        scheduledFixInFlight = true
        val cancellation = CancellationTokenSource()
        scheduledFixCancellation = cancellation
        val request = CurrentLocationRequest.Builder()
            .setPriority(Priority.PRIORITY_HIGH_ACCURACY)
            .setMaxUpdateAgeMillis(0L)
            .setDurationMillis(locationRequestTimeoutMs)
            .build()
        LocationServices.getFusedLocationProviderClient(this)
            .getCurrentLocation(request, cancellation.token)
            .addOnSuccessListener { location ->
                if (scheduledFixCancellation !== cancellation) return@addOnSuccessListener
                scheduledFixInFlight = false
                scheduledFixCancellation = null
                if (!isLocationTrackingTime()) return@addOnSuccessListener
                if (location != null) saveLocation(uid, location)
                else recordTimedFailure(uid, "location_not_updated", System.currentTimeMillis(), "location_provider_timeout")
            }
            .addOnFailureListener { failure ->
                if (scheduledFixCancellation !== cancellation) return@addOnFailureListener
                scheduledFixInFlight = false
                scheduledFixCancellation = null
                if (isLocationTrackingTime()) recordTimedFailure(
                    uid, "location_not_updated", System.currentTimeMillis(),
                    if (failure is SecurityException) "location_permission_missing" else "location_provider_error",
                )
            }
    }

    private fun checkMobileDataFailure(uid: String) {
        val now = System.currentTimeMillis()
        when (isMobileDataEnabled()) {
            true -> {
                clearFailure(uid, "mobile_data_off")
                val prefs = getSharedPreferences(PREFERENCES, MODE_PRIVATE)
                val key = "mobile_health_at_$uid"
                val now = System.currentTimeMillis()
                if (now - prefs.getLong(key, 0L) >= updateIntervalMs) {
                    prefs.edit().putLong(key, now).apply()
                    db.collection("monitoringHealth").document(uid).set(mapOf(
                        "userId" to uid, "sessionId" to employeeSessionId,
                        "mobileDataEnabled" to true, "reportedAt" to FieldValue.serverTimestamp(),
                    )).addOnFailureListener { error -> Log.w(TAG, "Connectivity recovery will retry", error) }
                }
            }
            false -> recordTimedFailure(
                uid, "mobile_data_off", now,
                "Mobile data was switched off for three scheduled checks during work hours.",
            )
            null -> Unit
        }
    }

    private fun isMobileDataEnabled(): Boolean? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            !packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY)) return null
        return try {
            (getSystemService(TELEPHONY_SERVICE) as TelephonyManager).isDataEnabled
        } catch (error: Exception) {
            Log.w(TAG, "Could not inspect mobile-data setting", error)
            null
        }
    }

    private fun recordTimedFailure(uid: String, type: String, now: Long, message: String) {
        val preferences = getSharedPreferences(PREFERENCES, MODE_PRIVATE)
        val key = "last_check_${uid}_$type"
        val last = preferences.getLong(key, 0L)
        if (last > 0L && now - last < updateIntervalMs) return
        val countKey = "failure_count_${uid}_$type"
        val count = preferences.getInt(countKey, 0) + 1
        val eventKey = "failure_events_${uid}_$type"
        val timestamp = SimpleDateFormat("yyyy-MM-dd HH:mm:ss 'IST'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("Asia/Kolkata")
        }.format(Date(now))
        val previousEvents = preferences.getString(eventKey, "").orEmpty()
        val nextEvents = (previousEvents.split('\n').filter { it.isNotBlank() } + timestamp).takeLast(100)
        preferences.edit()
            .putLong(key, now)
            .putInt(countKey, count)
            .putString(eventKey, nextEvents.joinToString("\n"))
            .putString("first_failure_${uid}_$type", preferences.getString("first_failure_${uid}_$type", timestamp) ?: timestamp)
            .apply()
        val requestId = "${uid}_${type}_${now}"
        val sessionId = employeeSessionId
        val locationEnabled = isDeviceLocationEnabled()
        val mobileDataEnabled = isMobileDataEnabled()
        db.collection("locationAttemptEvents").document(requestId).set(
            mapOf(
                "userId" to uid,
                "employeeName" to employeeName,
                "employeeId" to employeeId,
                "attemptId" to requestId,
                "attemptNumber" to count,
                "source" to "automatic",
                "requestId" to null,
                "requestedByUid" to null,
                "status" to "failed",
                "failureType" to type,
                "failureReason" to message,
                "locationServicesEnabled" to locationEnabled,
                "mobileDataEnabled" to mobileDataEnabled,
                "sessionId" to sessionId,
                "eventAt" to Timestamp(Date(now)),
                "createdAt" to FieldValue.serverTimestamp(),
            ),
        ).addOnFailureListener { error ->
            Log.w(TAG, "Could not save location monitoring attempt; Firestore will retry when online", error)
        }

    }

    private fun clearFailure(uid: String, type: String) {
        val preferences = getSharedPreferences(PREFERENCES, MODE_PRIVATE)
        preferences.edit()
            .remove("failure_count_${uid}_$type")
            .putLong("last_check_${uid}_$type", System.currentTimeMillis())
            .apply()
        val incidentKey = "active_incident_${uid}_$type"
        val incidentId = preferences.getString(incidentKey, null)
        preferences.edit().remove("first_failure_${uid}_$type").remove("failure_events_${uid}_$type").apply()
        if (incidentId.isNullOrBlank()) return
        db.collection("supportAlerts").document(incidentId).update(
            mapOf(
                "status" to "resolved",
                "resolvedAt" to FieldValue.serverTimestamp(),
                "recoveredAt" to FieldValue.serverTimestamp(),
            ),
        ).addOnSuccessListener {
            preferences.edit()
                .remove(incidentKey)
                .remove("first_failure_${uid}_$type")
                .remove("failure_events_${uid}_$type")
                .apply()
        }.addOnFailureListener { error ->
            Log.w(TAG, "Could not record recovery for $type", error)
        }
    }

    private fun isDeviceLocationEnabled(): Boolean {
        val manager = getSystemService(LOCATION_SERVICE) as LocationManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            manager.isLocationEnabled
        } else {
            try {
                manager.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                    manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            } catch (_: Exception) {
                false
            }
        }
    }

    /** Keep the active, visible work session runnable when the display sleeps.
     * Each lease is bounded, renewed only while the attendance policy permits
     * collection, and explicitly released on checkout, revocation or teardown.
     * Doze network access still requires the user's battery exemption.
     */
    private fun maintainShiftWakeLock(tracking: Boolean) {
        if (!tracking) {
            shiftWakeLock?.let { if (it.isHeld) it.release() }
            shiftWakeLock = null
            shiftWakeLockRenewAt = 0L
            return
        }
        val now = SystemClock.elapsedRealtime()
        val lock = shiftWakeLock ?: (getSystemService(POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$TAG:active-shift")
            .apply { setReferenceCounted(false); shiftWakeLock = this }
        if (!lock.isHeld || now >= shiftWakeLockRenewAt) {
            lock.acquire(10L * 60_000L)
            shiftWakeLockRenewAt = now + 5L * 60_000L
        }
    }

    /** Android providers provide an independent path on devices where the
     * Google fused provider stalls in background. Every callback still uses
     * the same session/window/accuracy validation and durable online outbox.
     */
    private fun startNativeFixUpdates(uid: String, forAdmin: Boolean, onFix: (Location) -> Unit) {
        if ((!forAdmin && nativeFixListener != null) || (forAdmin && adminNativeFixListener != null)) return
        val manager = getSystemService(LOCATION_SERVICE) as LocationManager
        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                if (employeeUid == uid && isLocationTrackingTime()) onFix(location)
            }
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}
            @Deprecated("Legacy Android callback")
            override fun onStatusChanged(provider: String?, status: Int, extras: android.os.Bundle?) {}
        }
        var registered = false
        for (provider in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
            try {
                if (manager.isProviderEnabled(provider)) {
                    manager.requestLocationUpdates(provider, if (forAdmin) 1_000L else updateIntervalMs, 0f, listener, Looper.getMainLooper())
                    registered = true
                }
            } catch (error: Exception) {
                Log.w(TAG, "Android location provider unavailable: $provider", error)
            }
        }
        if (registered) {
            if (forAdmin) adminNativeFixListener = listener else nativeFixListener = listener
        }
    }

    private fun startLocationUpdates(uid: String) {
        if (locationUpdatesActive || locationStartPending) return
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED
        ) {
            Log.w(TAG, "Scheduled location skipped: location permission is missing")
            return
        }
        startNativeFixUpdates(uid, forAdmin = false) { fix -> saveLocation(uid, fix) }
        val client = LocationServices.getFusedLocationProviderClient(this)
        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, updateIntervalMs)
            .setMinUpdateIntervalMillis(updateIntervalMs)
            .setMaxUpdateDelayMillis(0L)
            .setMaxUpdateAgeMillis(0L)
            .setWaitForAccurateLocation(false)
            .build()
        val callback = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                val fix = result.lastLocation ?: return
                if (isLocationTrackingTime()) saveLocation(uid, fix)
            }
        }
        locationCallback = callback
        locationStartPending = true
        client.requestLocationUpdates(request, callback, Looper.getMainLooper())
            .addOnSuccessListener {
                if (locationCallback !== callback) {
                    client.removeLocationUpdates(callback)
                    return@addOnSuccessListener
                }
                locationStartPending = false
                locationUpdatesActive = true
                Log.i(TAG, "Scheduled location updates started for $uid")
            }
            .addOnFailureListener { error ->
                if (locationCallback !== callback) return@addOnFailureListener
                locationStartPending = false
                locationCallback = null
                Log.e(TAG, "Could not start location updates", error)
            }
        client.getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, CancellationTokenSource().token)
            .addOnSuccessListener { location ->
                if (location != null && isLocationTrackingTime()) saveLocation(uid, location)
                else Log.w(TAG, "Initial scheduled fix was empty or outside work hours")
            }
            .addOnFailureListener { error -> Log.e(TAG, "Initial location request failed", error) }
    }

    private fun stopLocationUpdates() {
        nativeFixListener?.let { (getSystemService(LOCATION_SERVICE) as LocationManager).removeUpdates(it) }
        nativeFixListener = null
        scheduledFixCancellation?.cancel()
        scheduledFixCancellation = null
        scheduledFixInFlight = false
        val callback = locationCallback
        if (callback != null) {
            LocationServices.getFusedLocationProviderClient(this).removeLocationUpdates(callback)
        }
        locationCallback = null
        locationUpdatesActive = false
        locationStartPending = false
    }

    private fun saveLocation(uid: String, location: Location, requestId: String? = null) {
        if (FirebaseAuth.getInstance().currentUser?.uid != uid || !isLocationTrackingTime()) return
        val now = System.currentTimeMillis()
        val invalidReason = LocationQueuePolicy.locationFixRejection(
            capturedAtMillis = location.time,
            nowMillis = now,
            maximumAgeMillis = maximumLocationFixAgeMs,
            accuracyMeters = location.accuracy.toDouble(),
            maximumAccuracyMeters = minimumLocationAccuracyMeters,
        )
        if (invalidReason != null) {
            if (requestId != null) {
                acknowledgeUnavailableRequest(
                    uid,
                    requestId,
                    invalidReason,
                    "location_not_updated",
                    "The phone did not return a location fix that met the configured freshness and accuracy requirements.",
                )
            } else {
                recordTimedFailure(
                    uid,
                    "location_not_updated",
                    now,
                    if (invalidReason == "stale_location_fix") "The received location fix was stale."
                    else "The received location fix did not meet the configured accuracy limit.",
                )
            }
            return
        }
        val capturedAt = Timestamp(Date(if (location.time > 0L) location.time else System.currentTimeMillis()))
        val preferences = getSharedPreferences(PREFERENCES, MODE_PRIVATE)
        val hasPrevious = preferences.contains("last_location_at_$uid")
        val previousAt = preferences.getLong("last_location_at_$uid", 0L)
        val previousLatitude = preferences.getFloat("last_latitude_$uid", 0f).toDouble()
        val previousLongitude = preferences.getFloat("last_longitude_$uid", 0f).toDouble()
        val previousAccuracy = preferences.getFloat("last_accuracy_$uid", 0f)
        val movement = if (hasPrevious) {
            val previous = Location("previous").apply {
                latitude = previousLatitude
                longitude = previousLongitude
                accuracy = previousAccuracy
            }
            val distance = previous.distanceTo(location)
            val confidenceThreshold = maxOf(locationMovementThresholdMeters, previous.accuracy + location.accuracy)
            val status = when {
                distance > confidenceThreshold -> "changed"
                confidenceThreshold >= 200f -> "unable_to_determine"
                else -> "unchanged"
            }
            mapOf<String, Any?>(
                "distanceFromPreviousMeters" to distance.toDouble(),
                "locationChangeStatus" to status,
                "locationChanged" to (status == "changed"),
                "previousCapturedAt" to Timestamp(Date(previousAt)),
                "previousLatitude" to previousLatitude,
                "previousLongitude" to previousLongitude,
            )
        } else {
            mapOf<String, Any?>(
                "distanceFromPreviousMeters" to null,
                "locationChangeStatus" to "unknown",
                "locationChanged" to null,
            )
        }
        preferences.edit()
            .putFloat("last_latitude_$uid", location.latitude.toFloat())
            .putFloat("last_longitude_$uid", location.longitude.toFloat())
            .putFloat("last_accuracy_$uid", location.accuracy)
            .putLong("last_location_at_$uid", capturedAt.toDate().time)
            .apply()
        val captureId = if (requestId != null) {
            "${uid}_request_$requestId"
        } else {
            "${uid}_auto_${capturedAt.toDate().time}"
        }
        val values = mutableMapOf<String, Any?>(
            "userId" to uid,
            "authSessionId" to employeeSessionId.orEmpty(),
            "employeeName" to employeeName,
            "employeeId" to employeeId,
            "workDate" to (attendanceListenDate ?: dateKeyFor(capturedAt.toDate())),
            "attendanceSessionId" to "${uid}_${attendanceListenDate ?: dateKeyFor(capturedAt.toDate())}",
            "source" to if (requestId != null) "admin_fetch" else "automatic",
            "latitude" to location.latitude,
            "longitude" to location.longitude,
            "accuracyMeters" to location.accuracy.toDouble(),
            "capturedAt" to capturedAt,
            "serverSyncedAt" to FieldValue.serverTimestamp(),
            "createdAt" to FieldValue.serverTimestamp(),
            "fetchStatus" to "success",
            "devicePlatform" to "android",
            "deviceModel" to "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
            "deviceIdentifier" to employeeDeviceId,
            "networkStatus" to networkStatusLabel(),
            "locationServicesEnabled" to isDeviceLocationEnabled(),
            "trackingStatus" to "active",
            "syncStatus" to "pending",
            "updatedAt" to FieldValue.serverTimestamp(),
            "requestId" to requestId,
            "eventId" to captureId,
        ).also { it.putAll(movement) }
        val encryptedQueueFile = LocationOutbox.persist(this, uid, captureId, values)
        LocationSyncWorker.schedule(this, uid)
        if (!isNetworkAvailable()) {
            if (encryptedQueueFile != null) {
                Log.i(TAG, "Location capture queued in encrypted app storage while offline")
            } else {
                Log.e(TAG, "Could not encrypt offline location capture; no network fallback is available")
            }
            return
        }
        // Submit a fresh capture immediately, independently of older retries.
        // Persist first for crash safety; delete only after server acknowledgement.
        uploadLocationCapture(uid, captureId, values, encryptedQueueFile, requestId)

    }

    /** A queue item is removed only after history and latest-location state are acknowledged. */
    private fun uploadLocationCapture(
        uid: String,
        captureId: String,
        values: Map<String, Any?>,
        queueFile: java.io.File?,
        requestId: String?,
        queueSessionId: String? = null,
        onComplete: ((Boolean) -> Unit)? = null,
    ) {
        if (FirebaseAuth.getInstance().currentUser?.uid != uid ||
            (queueSessionId != null && !LocationQueuePolicy.mayReplayForSession(
                queuedUid = uid,
                queuedSessionId = queueSessionId,
                activeUid = employeeUid,
                activeSessionId = employeeSessionId,
            ))
        ) {
            Log.w(TAG, "Location upload retained because the signed-in employee session changed")
            onComplete?.invoke(false)
            return
        }
        val wakeLock = try {
            (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$TAG:location-upload")
                .apply {
                    setReferenceCounted(false)
                    acquire(60_000L)
                }
        } catch (error: Exception) {
            Log.w(TAG, "Could not hold the CPU awake for this location upload", error)
            null
        }
        var uploadFinished = false
        var uploadDeadline: Runnable? = null
        fun finishUpload(success: Boolean) {
            if (uploadFinished) return
            uploadFinished = true
            uploadDeadline?.let(handler::removeCallbacks)
            try {
                if (wakeLock?.isHeld == true) wakeLock.release()
            } catch (error: RuntimeException) {
                Log.w(TAG, "Could not release the location upload wake lock", error)
            }
            onComplete?.invoke(success)
        }
        // Firebase can wait indefinitely for connectivity. Bound this attempt
        // so a stalled old item cannot hold the outbox drain forever.
        uploadDeadline = Runnable {
            Log.w(TAG, "Location upload acknowledgement timed out; retaining capture for retry")
            finishUpload(false)
        }.also { handler.postDelayed(it, 45_000L) }
        val history = db.collection("locations").document(captureId)
        val syncedValues = values + mapOf(
            "syncStatus" to "synced",
            "serverSyncedAt" to FieldValue.serverTimestamp(),
            "updatedAt" to FieldValue.serverTimestamp(),
        )
        fun confirmCurrentLocation() {
            updateCurrentLocationFromQueue(uid, syncedValues - "deviceModel") { currentConfirmed ->
                if (!currentConfirmed) {
                    Log.w(TAG, "Location retained locally because current-location sync was not confirmed")
                    finishUpload(false)
                    return@updateCurrentLocationFromQueue
                }
                queueFile?.let { if (it.exists() && !it.delete()) Log.w(TAG, "Synced encrypted location record remains on disk") }
                getSharedPreferences(PREFERENCES, MODE_PRIVATE).edit()
                    .putLong("last_location_synced_at_$uid", System.currentTimeMillis()).apply()
                clearFailure(uid, "location_not_updated")
                if (!requestId.isNullOrBlank()) fulfillQueuedAdminRequest(uid, requestId, values)
                finishUpload(true)
            }
        }
        history.set(syncedValues)
            .addOnSuccessListener { confirmCurrentLocation() }
            .addOnFailureListener { error ->
                // A retry may encounter a history record already accepted by
                // Firestore. Confirm that exact event, or complete an older
                // pending acknowledgement, without a network-only transaction.
                history.get(Source.SERVER)
                    .addOnSuccessListener { existing ->
                        if (!existing.exists() || existing.getString("userId") != uid ||
                            existing.getString("eventId") != captureId
                        ) {
                            Log.w(TAG, "Could not confirm location history; encrypted queue entry retained", error)
                            recordTimedFailure(uid, "location_not_updated", System.currentTimeMillis(), "location_upload_unavailable")
                            finishUpload(false)
                        } else if (existing.getString("syncStatus") == "synced") {
                            confirmCurrentLocation()
                        } else if (existing.getString("syncStatus") == "pending") {
                            history.update(mapOf(
                                "syncStatus" to "synced",
                                "serverSyncedAt" to FieldValue.serverTimestamp(),
                                "updatedAt" to FieldValue.serverTimestamp(),
                            )).addOnSuccessListener { confirmCurrentLocation() }
                                .addOnFailureListener { updateError ->
                                    Log.w(TAG, "Could not acknowledge pending location history; queue retained", updateError)
                                    finishUpload(false)
                                }
                        } else {
                            Log.w(TAG, "Location history has an unexpected sync state; queue retained")
                            finishUpload(false)
                        }
                    }
                    .addOnFailureListener { readError ->
                        Log.w(TAG, "Could not confirm location history; encrypted queue entry retained", readError)
                        recordTimedFailure(uid, "location_not_updated", System.currentTimeMillis(), "location_upload_unavailable")
                        finishUpload(false)
                    }
            }

    }

    private fun flushEncryptedLocationQueue(uid: String) {
        if (encryptedQueueDrainInFlight) {
            encryptedQueueDrainRequested = true
            return
        }
        if (!isNetworkAvailable()) return
        val directory = java.io.File(filesDir, "encrypted-location-queue/$uid")
        val records = directory.listFiles { file -> file.isFile && file.extension == "loc" }
            ?.sortedByDescending { it.name }
            .orEmpty()
        if (records.isEmpty()) return
        encryptedQueueDrainInFlight = true

        fun finishDrain() {
            encryptedQueueDrainInFlight = false
            if (encryptedQueueDrainRequested) {
                encryptedQueueDrainRequested = false
                if (isNetworkAvailable()) handler.post { flushEncryptedLocationQueue(uid) }
            }
        }

        fun uploadAt(index: Int) {
            if (index >= records.size || !isNetworkAvailable() || employeeUid != uid) {
                finishDrain()
                return
            }
            val file = records[index]
            val record = try {
                LocationOutbox.decrypt(file.readBytes())
            } catch (error: Exception) {
                Log.e(TAG, "Encrypted location queue record could not be opened; retaining it", error)
                uploadAt(index + 1)
                return
            }
            val queuedSessionId = record.optString("authSessionId")
                .takeIf { it.isNotBlank() }
            if (!LocationQueuePolicy.mayReplayForSession(
                    queuedUid = record.optString("uid"),
                    queuedSessionId = queuedSessionId,
                    activeUid = uid,
                    activeSessionId = employeeSessionId,
                )
            ) {
                Log.w(TAG, "Encrypted location queue session mismatch; retaining the record")
                uploadAt(index + 1)
                return
            }
            val captureId = record.optString("captureId")
            if (captureId.isBlank()) {
                uploadAt(index + 1)
                return
            }
            val values = LocationOutbox.values(record)
            uploadLocationCapture(
                uid = uid,
                captureId = captureId,
                values = values,
                queueFile = file,
                requestId = if (record.isNull("requestId")) null else record.optString("requestId"),
                queueSessionId = queuedSessionId,
                onComplete = { stored ->
                    // Retain a rejected item, but do not starve newer/other captures.
                    uploadAt(index + 1)
                },
            )
        }
        uploadAt(0)
    }

    private fun updateCurrentLocationFromQueue(
        uid: String,
        values: Map<String, Any?>,
        onComplete: (Boolean) -> Unit,
    ) {
        val capturedAt = values["capturedAt"] as? Timestamp ?: return onComplete(false)
        val reference = db.collection("currentLocations").document(uid)
        val currentValues = (values - "deviceModel") + mapOf(
            "syncStatus" to "synced",
            "serverSyncedAt" to FieldValue.serverTimestamp(),
            "updatedAt" to FieldValue.serverTimestamp(),
        )
        reference.set(currentValues)
            .addOnSuccessListener { onComplete(true) }
            .addOnFailureListener { error ->
                // A later capture may have reached the server first. In that
                // case this event remains in history, while the current card
                // already reflects an equal or newer location.
                reference.get(Source.SERVER)
                    .addOnSuccessListener { current ->
                        val latestAt = current.getTimestamp("capturedAt")
                        val confirmed = current.exists() && latestAt != null && latestAt >= capturedAt
                        if (!confirmed) Log.w(TAG, "Current location is not acknowledged yet; encrypted queue retained", error)
                        onComplete(confirmed)
                    }
                    .addOnFailureListener { readError ->
                        Log.w(TAG, "Could not confirm current location; encrypted queue retained", readError)
                        onComplete(false)
                    }
            }

    }

    private fun fulfillQueuedAdminRequest(uid: String, requestId: String, record: Map<String, Any?>) {
        val request = db.collection("locationRequests").document(uid)
        val requestHistory = db.collection("locationRequestEvents").document(requestId)
        db.runTransaction { transaction ->
            val snapshot = transaction.get(request)
            val history = transaction.get(requestHistory)
            val latitude = record["latitude"] as? Number
            val longitude = record["longitude"] as? Number
            val accuracy = record["accuracyMeters"] as? Number
            if (LocationQueuePolicy.isCurrentPendingRequest(
                    expectedRequestId = requestId,
                    storedRequestId = snapshot.getString("requestId"),
                    storedStatus = snapshot.getString("status"),
                ) &&
                history.getString("status") == "pending" &&
                latitude != null && longitude != null && accuracy != null
            ) {
                transaction.update(
                    request,
                    mapOf(
                        "status" to "fulfilled",
                        "failureReason" to FieldValue.delete(),
                        "responseRequestId" to requestId,
                        "respondedAt" to FieldValue.serverTimestamp(),
                        "latitude" to latitude.toDouble(),
                        "longitude" to longitude.toDouble(),
                        "accuracyMeters" to accuracy.toDouble(),
                        "consecutiveFailureCount" to LocationQueuePolicy.nextConsecutiveFailureCount(
                            previous = snapshot.getLong("consecutiveFailureCount")?.toInt() ?: 0,
                            failed = false,
                            threshold = failedFetchThreshold,
                            succeeded = true,
                        ),
                    ),
                )
                transaction.update(requestHistory, mapOf(
                    "status" to "fulfilled",
                    "responseRequestId" to requestId,
                    "respondedAt" to FieldValue.serverTimestamp(),
                    "responseAccuracyMeters" to accuracy.toDouble(),
                    "failureReason" to FieldValue.delete(),
                ))
            }
            LocationQueuePolicy.isCurrentPendingRequest(
                expectedRequestId = requestId,
                storedRequestId = snapshot.getString("requestId"),
                storedStatus = snapshot.getString("status"),
            )
        }.addOnFailureListener { error ->
            Log.e(TAG, "Could not fulfill queued admin location request", error)
        }
    }

    private fun reconcilePendingLocationSync(uid: String) {
        db.collection("locations")
            .whereEqualTo("userId", uid)
            .whereEqualTo("syncStatus", "pending")
            .limit(200)
            .get()
            .addOnSuccessListener { snapshot ->
                snapshot.documents.forEach { document ->
                    val data = document.data ?: return@forEach
                    if (data["userId"] != uid) return@forEach
                    updateCurrentLocationFromQueue(uid, data) { latestConfirmed ->
                        if (latestConfirmed) {
                            document.reference.update("syncStatus", "synced")
                                .addOnFailureListener { error ->
                                    Log.w(TAG, "Could not mark reconciled location history as synced", error)
                                }
                        }
                    }
                }
            }
            .addOnFailureListener { error ->
                Log.w(TAG, "Could not check queued location records", error)
            }
    }

    private fun isNetworkAvailable(): Boolean {
        return try {
            val manager = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
            val network = manager.activeNetwork ?: return false
            val capabilities = manager.getNetworkCapabilities(network) ?: return false
            // Android's validation probe can be blocked while Firebase is
            // reachable. The server acknowledgement decides upload success.
            capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        } catch (_: Exception) {
            false
        }
    }

    private fun networkStatusLabel(): String = try {
        val manager = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
        val capabilities = manager.activeNetwork?.let { manager.getNetworkCapabilities(it) }
        when {
            capabilities == null -> "offline"
            capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) -> "online"
            capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) -> "unknown"
            else -> "offline"
        }
    } catch (_: Exception) { "unknown" }

    @Suppress("DEPRECATION")
    private fun registerCallStateListener(uid: String) {
        if (phoneStateListener != null ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED
        ) return
        val manager = getSystemService(TELEPHONY_SERVICE) as TelephonyManager
        val listener = object : PhoneStateListener() {
            override fun onCallStateChanged(state: Int, phoneNumber: String?) {
                val suppliedNumber = phoneNumber?.trim().orEmpty()
                if (suppliedNumber.isNotEmpty() &&
                    ContextCompat.checkSelfPermission(this@EmployeeLocationService, Manifest.permission.READ_CALL_LOG) == PackageManager.PERMISSION_GRANTED
                ) incomingNumber = suppliedNumber
                when (state) {
                    TelephonyManager.CALL_STATE_RINGING -> Unit
                    TelephonyManager.CALL_STATE_OFFHOOK -> {
                        if (activeCallRef == null && isMonitoringTime()) {
                            startCallEvent(uid, suppliedNumber.ifEmpty { incomingNumber })
                        }
                    }
                    TelephonyManager.CALL_STATE_IDLE -> {
                        finishCallEvent()
                        incomingNumber = ""
                        if (!isMonitoringTime()) unregisterCallStateListener()
                    }
                }
            }
        }
        telephonyManager = manager
        phoneStateListener = listener
        manager.listen(listener, PhoneStateListener.LISTEN_CALL_STATE)
    }

    private fun startCallEvent(uid: String, number: String) {
        val ref = db.collection("callEvents").document()
        val startedMillis = System.currentTimeMillis()
        activeCallRef = ref
        activeCallStartedMillis = startedMillis
        ref.set(
            mapOf(
                "userId" to uid,
                "employeeName" to employeeName,
                "phoneNumber" to number,
                "state" to "in_progress",
                "startedAt" to FieldValue.serverTimestamp(),
                "endedAt" to null,
                "durationSeconds" to 0,
                "eventAt" to FieldValue.serverTimestamp(),
            ),
        ).addOnFailureListener { error ->
            Log.e(TAG, "Could not record call start", error)
            if (activeCallRef == ref) {
                activeCallRef = null
                activeCallStartedMillis = null
            }
        }
    }

    private fun finishCallEvent() {
        val ref = activeCallRef ?: return
        val started = activeCallStartedMillis ?: System.currentTimeMillis()
        val duration = ((System.currentTimeMillis() - started) / 1000L).coerceAtLeast(0L)
        activeCallRef = null
        activeCallStartedMillis = null
        ref.update(
            mapOf(
                "state" to "ended",
                "endedAt" to FieldValue.serverTimestamp(),
                "durationSeconds" to duration,
            ),
        ).addOnFailureListener { error -> Log.e(TAG, "Could not record call end", error) }
    }

    @Suppress("DEPRECATION")
    private fun unregisterCallStateListener() {
        val listener = phoneStateListener
        val manager = telephonyManager
        if (listener != null && manager != null) manager.listen(listener, PhoneStateListener.LISTEN_NONE)
        phoneStateListener = null
        telephonyManager = null
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL_ID, "Ech El Bee work monitoring", NotificationManager.IMPORTANCE_LOW)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    private fun buildNotification(tracking: Boolean): Notification {
        val exceptionActive = tracking && checkedOutToday
        val expiryText = locationOverrideExpiresAtMillis?.let { expires ->
            SimpleDateFormat("HH:mm 'IST'", Locale.US).apply {
                timeZone = TimeZone.getTimeZone("Asia/Kolkata")
            }.format(Date(expires))
        }
        val content = when {
            exceptionActive && !expiryText.isNullOrBlank() ->
                "Admin-approved work location window ends at $expiryText."
            tracking -> "Location updates are running during the permitted work period."
            else -> "No location or mobile-data checks are running now."
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_echelbee)
            .setContentTitle(if (tracking) "Ech El Bee location is active" else "Ech El Bee monitoring is paused")
            .setContentText(content)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setLargeIcon(BitmapFactory.decodeResource(resources, R.mipmap.ic_launcher))
            .build()
    }

    private fun updateMonitoringNotification(tracking: Boolean) {
        if (notificationShowsTracking == tracking) return
        notificationShowsTracking = tracking
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, buildNotification(tracking))
    }

    private fun clearSubscriptions() {
        maintainShiftWakeLock(false)
        stopLocationUpdates()
        adminRequestTimeout?.let(handler::removeCallbacks)
        adminRequestTimeout = null
        adminResponseHandled?.set(true)
        adminResponseHandled = null
        stopAdminFixUpdates()
        pendingRequestId = null
        processedRequestId = null
        locationCallback?.let { LocationServices.getFusedLocationProviderClient(this).removeLocationUpdates(it) }
        locationCallback = null
        locationUpdatesActive = false
        locationStartPending = false
        requestListener?.remove()
        requestListener = null
        locationOverrideListener?.remove()
        locationOverrideListener = null
        attendanceListener?.remove()
        attendanceListener = null
        checkInListener?.remove()
        checkInListener = null
        attendanceListenDate = null
        checkedInToday = false
        checkedOutToday = false
        checkedOutAtMillis = null
        checkInDataReady = false
        checkOutDataReady = false
        locationOverrideDataReady = false
        locationOverrideStatus = null
        locationOverrideWorkDate = null
        locationOverrideSessionId = null
        locationOverrideEnabledAtMillis = null
        locationOverrideExpiresAtMillis = null
        locationOverrideExpiryElapsedMillis = null
        leaveListener?.remove()
        leaveListener = null
        holidayListener?.remove()
        holidayListener = null
        settingsListener?.remove()
        settingsListener = null
        sessionListener?.remove()
        sessionListener = null
        sessionDataReady = false
        employeeSessionActive = false
    }

    private fun stopTracking() {
        employeeUid?.let { LocationSyncWorker.schedule(this, it) }
        handler.removeCallbacks(scheduleRefresh)
        clearSubscriptions()
        if (activeCallRef != null) finishCallEvent()
        unregisterCallStateListener()
        employeeUid = null
        employeeSessionId = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) stopForeground(STOP_FOREGROUND_REMOVE)
        else @Suppress("DEPRECATION") stopForeground(true)
    }

    override fun onDestroy() {
        stopTracking()
        networkCallback?.let { callback ->
            try {
                (getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager)
                    .unregisterNetworkCallback(callback)
            } catch (error: Exception) {
                Log.w(TAG, "Could not unregister the location-sync network callback", error)
            }
            networkCallback = null
        }
        if (providerReceiverRegistered) {
            unregisterReceiver(providerReceiver)
            providerReceiverRegistered = false
        }
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "in.echelbee.fsm.location.START"
        const val ACTION_STOP = "in.echelbee.fsm.location.STOP"
        const val EXTRA_UID = "employeeUid"
        const val EXTRA_EMPLOYEE_NAME = "employeeName"
        const val EXTRA_SESSION_ID = "employeeSessionId"
        private const val CHANNEL_ID = "echelbee_work_monitoring"
        private const val NOTIFICATION_ID = 4207
        private const val DEFAULT_INTERVAL_MINUTES = 7L
        private const val DEFAULT_FAILURE_THRESHOLD = 3
        private const val DEFAULT_LOCATION_REQUEST_TIMEOUT_MS = 45_000L
        private const val DEFAULT_MAX_LOCATION_FIX_AGE_MS = 120_000L
        private const val DEFAULT_MIN_LOCATION_ACCURACY_METERS = 1000.0
        private const val DEFAULT_MOVEMENT_THRESHOLD_METERS = 25f
        private const val MAX_INTERVAL_MINUTES = 1440L
        private const val MAX_LOCATION_EXCEPTION_MS = 24L * 60L * 60L * 1000L
        private const val WEEKDAY_START_MINUTES = 9 * 60 + 30
        private const val WEEKDAY_END_MINUTES = 17 * 60 + 45
        private const val SATURDAY_CUTOFF_MINUTES = 14 * 60 + 30
        private const val DEFAULT_UPDATE_INTERVAL_MS = DEFAULT_INTERVAL_MINUTES * 60_000L
        private const val SCHEDULE_CHECK_MS = 15L * 1000L
        private const val PREFERENCES = "echelbee_location_tracking"
        private const val TAG = "EchElBeeLocation"
    }
}
