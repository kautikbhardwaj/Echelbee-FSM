package `in`.echelbee.fsm

import android.Manifest
import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.CallLog
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import android.telephony.PhoneStateListener
import android.telephony.TelephonyManager
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import org.json.JSONArray
import org.json.JSONObject
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val channelName = "in.echelbee.fsm/monitoring"
    private var pendingCallData: Pair<String, String>? = null
    private var pendingCallResult: MethodChannel.Result? = null
    private var pendingWorkData: Triple<String, String, String>? = null
    private var pendingWorkResult: MethodChannel.Result? = null
    private var pendingWorkPunchInitiated = false
    private var pendingWorkMonitorCalls = true
    private var telephonyManager: TelephonyManager? = null
    private var phoneStateListener: PhoneStateListener? = null
    private var adminCallChannel: MethodChannel? = null
    private var adminTelephonyManager: TelephonyManager? = null
    private var adminPhoneStateListener: PhoneStateListener? = null
    private var adminCallPermissionResult: MethodChannel.Result? = null
    private var recordingFolderResult: MethodChannel.Result? = null
    private var adminCallWasActive = false
    private var adminCallStartedAt = 0L
    private var observedIncomingNumber = ""
    private var monitoredUid: String? = null
    private var monitoredName: String = ""

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CounterCaptureChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        CounterSyncWorker.schedule(this)
        AppUpdateChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "in.echelbee.fsm/documents")
            .setMethodCallHandler { call, result ->
                if (call.method == "openPdf") {
                    val path = call.arguments as? String
                    result.success(path != null && openPdf(path))
                } else {
                    result.notImplemented()
                }
            }
        adminCallChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "in.echelbee.fsm/adminCallIntake",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickRecordingFolder" -> pickRecordingFolder(result)
                    "getRecordingFolder" -> result.success(readRecordingFolderInfo())
                    "listCallRecordings" -> runOnBackground(result) { listCallRecordings() }
                    "copyCallRecordingToCache" -> {
                        val uri = call.argument<String>("uri")
                        if (uri.isNullOrBlank()) {
                            result.error("missing_uri", "Choose a call recording first.", null)
                        } else {
                            runOnBackground(result) { copyCallRecordingToCache(uri) }
                        }
                    }
                    "requestCallIntakePermissions" -> requestAdminCallPermissions(result)
                    "startCallIntake" -> {
                        val uid = FirebaseAuth.getInstance().currentUser?.uid
                        if (uid.isNullOrBlank()) {
                            result.error("sign_in_required", "Sign in as an administrator first.", null)
                        } else if (!hasAdminCallPermissions()) {
                            result.success(false)
                        } else {
                            registerAdminCallListener()
                            result.success(true)
                        }
                    }
                    "stopCallIntake" -> {
                        unregisterAdminCallListener()
                        result.success(true)
                    }
                    "getPendingCalls" -> result.success(readPendingAdminCalls())
                    "acknowledgeCall" -> {
                        removePendingAdminCall(call.argument<String>("callKey").orEmpty())
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "monitoringAccessStatus" -> result.success(monitoringAccessStatus())
                    "openMonitoringAccessSetting" -> {
                        val action = call.argument<String>("setting")
                        try {
                            val intent = when (action) {
                                "location" -> Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
                                "battery" -> Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))
                                "powerSaver" -> Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS)
                                "data" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N)
                                    Intent(Settings.ACTION_IGNORE_BACKGROUND_DATA_RESTRICTIONS_SETTINGS, Uri.parse("package:$packageName"))
                                    else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                                else -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (error: Exception) {
                            result.error("settings_unavailable", "Open this app's settings manually to finish background access setup.", null)
                        }
                    }
                    "queuePunchLocation" -> {
                        val uid = call.argument<String>("uid")
                        val values = call.argument<Map<String, Any?>>("values")
                        if (uid == null || FirebaseAuth.getInstance().currentUser?.uid != uid || values == null) {
                            result.error("invalid_location", "A signed-in employee is required.", null)
                        } else {
                            val record = values.toMutableMap()
                            for (key in listOf("capturedAt", "previousCapturedAt")) {
                                val millis = record[key] as? Number
                                if (millis != null) record[key] = com.google.firebase.Timestamp(java.util.Date(millis.toLong()))
                            }
                            val id = record["eventId"] as? String
                            if (id == null || record["userId"] != uid ||
                                record["source"] !in listOf("attendance_check_in", "attendance_check_out")) {
                                result.error("invalid_location", "Invalid punch location record.", null)
                            } else {
                                val saved = LocationOutbox.persist(this, uid, id, record)
                                if (saved == null) result.error("queue_failed", "Could not save the captured location.", null)
                                else { LocationSyncWorker.schedule(this, uid); result.success(true) }
                            }
                        }
                    }
                    "flushLocationOutbox" -> {
                        FirebaseAuth.getInstance().currentUser?.uid?.let { LocationSyncWorker.schedule(this, it) }
                        result.success(true)
                    }
                    "networkStatus" -> result.success(readNetworkStatus())
                    "getStableDeviceProfile" -> {
                        val uid = call.argument<String>("uid").orEmpty()
                        val androidId = Settings.Secure.getString(
                            contentResolver,
                            Settings.Secure.ANDROID_ID,
                        ).orEmpty()
                        if (uid.isBlank() || androidId.isBlank()) {
                            result.error("device_identity_unavailable", "A stable device identity is unavailable.", null)
                        } else {
                            val identity = "$uid:$androidId:$packageName".toByteArray(Charsets.UTF_8)
                            val digest = MessageDigest.getInstance("SHA-256").digest(identity)
                            val stableId = digest.joinToString("") { byte ->
                                (byte.toInt() and 0xff).toString(16).padStart(2, '0')
                            }
                            result.success(mapOf(
                                "deviceId" to stableId,
                                "deviceLabel" to "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
                            ))
                        }
                    }
                    "startWorkMonitoring" -> {
                        val uid = call.argument<String>("uid")
                        val name = call.argument<String>("employeeName") ?: "Employee"
                        val sessionId = call.argument<String>("sessionId")
                        val punchInitiated = call.argument<Boolean>("punchInitiated") == true
                        val monitorCalls = call.argument<Boolean>("monitorCalls") != false
                        if (uid.isNullOrBlank() || sessionId.isNullOrBlank() || FirebaseAuth.getInstance().currentUser?.uid != uid) {
                            result.error("auth_mismatch", "A signed-in employee is required.", null)
                        } else {
                            val prompted = getSharedPreferences("work_permission_prompts", MODE_PRIVATE)
                            val requested = mutableListOf<String>()
                            if (Build.VERSION.SDK_INT >= 33 &&
                                ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
                                !prompted.getBoolean("$uid:${Manifest.permission.POST_NOTIFICATIONS}", false)
                            ) requested.add(Manifest.permission.POST_NOTIFICATIONS)
                            if (monitorCalls && ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED &&
                                !prompted.getBoolean("$uid:${Manifest.permission.READ_PHONE_STATE}", false)) {
                                requested.add(Manifest.permission.READ_PHONE_STATE)
                            }
                            if (monitorCalls && ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALL_LOG) != PackageManager.PERMISSION_GRANTED &&
                                !prompted.getBoolean("$uid:${Manifest.permission.READ_CALL_LOG}", false)) {
                                requested.add(Manifest.permission.READ_CALL_LOG)
                            }
                            if (requested.isEmpty()) {
                                finishWorkMonitoring(uid, name, sessionId, punchInitiated, monitorCalls, result)
                            } else {
                                pendingWorkData = Triple(uid, name, sessionId)
                                pendingWorkResult = result
                                pendingWorkPunchInitiated = punchInitiated
                                pendingWorkMonitorCalls = monitorCalls
                                prompted.edit().apply {
                                    requested.forEach { permission -> putBoolean("$uid:$permission", true) }
                                }.apply()
                                requestPermissions(requested.toTypedArray(), REQUEST_WORK_MONITORING)
                            }
                        }
                    }
                    "stopLocation" -> {
                        stopService(Intent(this, EmployeeLocationService::class.java).setAction(EmployeeLocationService.ACTION_STOP))
                        result.success(true)
                    }
                    "startCallMonitoring" -> {
                        val uid = call.argument<String>("uid")
                        val name = call.argument<String>("employeeName") ?: ""
                        if (uid.isNullOrBlank()) {
                            result.error("missing_uid", "A signed-in employee is required.", null)
                        } else if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED) {
                            pendingCallData = uid to name
                            pendingCallResult = result
                            requestPermissions(arrayOf(Manifest.permission.READ_PHONE_STATE), REQUEST_CALL_PERMISSION)
                        } else {
                            registerCallListener(uid, name)
                            result.success(true)
                        }
                    }
                    "stopCallMonitoring" -> {
                        unregisterCallListener()
                        result.success(true)
                    }
                    "sendSupportAlertEmail" -> {
                        val uid = call.argument<String>("uid").orEmpty()
                        val alertId = call.argument<String>("alertId").orEmpty()
                        val type = call.argument<String>("alertType").orEmpty()
                        if (uid.isBlank() || alertId.isBlank() || type.isBlank()) {
                            result.success(false)
                        } else {
                            SupportMailSender.send(
                                uid,
                                alertId,
                                call.argument<String>("employeeName").orEmpty(),
                                type,
                                call.argument<String>("message").orEmpty(),
                                call.argument<Int>("denialCount"),
                            ) { sent -> runOnUiThread { result.success(sent) } }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun runOnBackground(result: MethodChannel.Result, task: () -> Any?) {
        Thread {
            try {
                val value = task()
                runOnUiThread { result.success(value) }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error("call_recording_error", error.message ?: "Could not read call recordings.", null)
                }
            }
        }.start()
    }

    private fun pickRecordingFolder(result: MethodChannel.Result) {
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            recordingFolderResult = result
            startActivityForResult(intent, REQUEST_ADMIN_FOLDER_PICKER)
        } catch (error: Exception) {
            recordingFolderResult = null
            result.error("folder_picker_unavailable", error.message ?: "Could not open the folder picker.", null)
        }
    }

    private fun readRecordingFolderInfo(): Map<String, Any?>? {
        val uriText = getSharedPreferences(ADMIN_CALL_PREFS, MODE_PRIVATE)
            .getString(ADMIN_CALL_FOLDER_URI, null) ?: return null
        val uri = Uri.parse(uriText)
        val name = try {
            val rootId = DocumentsContract.getTreeDocumentId(uri)
            val rootUri = DocumentsContract.buildDocumentUriUsingTree(uri, rootId)
            contentResolver.query(rootUri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
        } catch (_: Exception) { null }
        return mapOf("uri" to uriText, "name" to (name ?: "Selected call recordings folder"))
    }

    private fun listCallRecordings(): List<Map<String, Any?>> {
        val info = readRecordingFolderInfo() ?: return emptyList()
        val treeUri = Uri.parse(info["uri"] as String)
        val rootId = DocumentsContract.getTreeDocumentId(treeUri)
        val queue = ArrayDeque<String>()
        queue.add(rootId)
        val found = mutableListOf<Map<String, Any?>>()
        var visited = 0
        while (queue.isNotEmpty() && visited < 2000 && found.size < 500) {
            val parentId = queue.removeFirst()
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentId)
            contentResolver.query(
                childrenUri,
                arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE,
                    DocumentsContract.Document.COLUMN_SIZE,
                    DocumentsContract.Document.COLUMN_LAST_MODIFIED,
                ),
                null,
                null,
                null,
            )?.use { cursor ->
                val idColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                val sizeColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                val modifiedColumn = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
                while (cursor.moveToNext() && visited < 2000 && found.size < 500) {
                    visited++
                    if (idColumn < 0 || nameColumn < 0 || mimeColumn < 0) continue
                    val id = cursor.getString(idColumn) ?: continue
                    val name = cursor.getString(nameColumn) ?: continue
                    val mime = cursor.getString(mimeColumn).orEmpty()
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        queue.add(id)
                    } else if (isSupportedRecording(name, mime)) {
                        val uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, id)
                        found.add(
                            mapOf(
                                "uri" to uri.toString(),
                                "name" to name,
                                "mimeType" to mime,
                                "sizeBytes" to if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) cursor.getLong(sizeColumn) else 0L,
                                "modifiedAtMs" to if (modifiedColumn >= 0 && !cursor.isNull(modifiedColumn)) cursor.getLong(modifiedColumn) else 0L,
                            ),
                        )
                    }
                }
            }
        }
        return found.sortedByDescending { it["modifiedAtMs"] as? Long ?: 0L }
    }

    private fun isSupportedRecording(name: String, mime: String): Boolean {
        val lower = name.lowercase()
        return mime.startsWith("audio/") || listOf(
            ".m4a", ".mp3", ".3gp", ".amr", ".wav", ".aac", ".ogg", ".opus", ".mp4",
        ).any { lower.endsWith(it) }
    }

    private fun copyCallRecordingToCache(uriText: String): Map<String, Any?> {
        val uri = Uri.parse(uriText)
        val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
            ?: "call-recording-${System.currentTimeMillis()}.m4a"
        val safeName = name.replace(Regex("[^A-Za-z0-9._-]"), "_").takeLast(140)
        val targetDir = File(cacheDir, "admin_call_recordings").apply { mkdirs() }
        val target = File(targetDir, "${System.currentTimeMillis()}-$safeName")
        contentResolver.openInputStream(uri).use { input ->
            if (input == null) throw IllegalStateException("The selected recording could not be opened.")
            FileOutputStream(target).use { output -> input.copyTo(output) }
        }
        return mapOf("path" to target.absolutePath, "name" to name, "sizeBytes" to target.length())
    }

    private fun hasAdminCallPermissions(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALL_LOG) == PackageManager.PERMISSION_GRANTED

    private fun requestAdminCallPermissions(result: MethodChannel.Result) {
        val requested = mutableListOf<String>()
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED) {
            requested.add(Manifest.permission.READ_PHONE_STATE)
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALL_LOG) != PackageManager.PERMISSION_GRANTED) {
            requested.add(Manifest.permission.READ_CALL_LOG)
        }
        if (requested.isEmpty()) {
            result.success(mapOf("granted" to true))
        } else {
            adminCallPermissionResult = result
            requestPermissions(requested.toTypedArray(), REQUEST_ADMIN_CALL_PERMISSIONS)
        }
    }

    @Suppress("DEPRECATION")
    private fun registerAdminCallListener() {
        unregisterAdminCallListener()
        val manager = getSystemService(TELEPHONY_SERVICE) as TelephonyManager
        val listener = object : PhoneStateListener() {
            override fun onCallStateChanged(state: Int, phoneNumber: String?) {
                when (state) {
                    TelephonyManager.CALL_STATE_RINGING -> {
                        observedIncomingNumber = phoneNumber.orEmpty()
                        adminCallStartedAt = System.currentTimeMillis()
                    }
                    TelephonyManager.CALL_STATE_OFFHOOK -> {
                        adminCallWasActive = true
                        if (adminCallStartedAt == 0L) adminCallStartedAt = System.currentTimeMillis()
                    }
                    TelephonyManager.CALL_STATE_IDLE -> {
                        if (adminCallWasActive) {
                            val startedAt = adminCallStartedAt.takeIf { it > 0L }
                                ?: (System.currentTimeMillis() - 60_000L)
                            adminCallWasActive = false
                            adminCallStartedAt = 0L
                            Handler(Looper.getMainLooper()).postDelayed(
                                { captureEndedCall(startedAt) },
                                8_000L,
                            )
                        } else {
                            adminCallStartedAt = 0L
                        }
                    }
                }
            }
        }
        adminTelephonyManager = manager
        adminPhoneStateListener = listener
        manager.listen(listener, PhoneStateListener.LISTEN_CALL_STATE)
    }

    @Suppress("DEPRECATION")
    private fun unregisterAdminCallListener() {
        val manager = adminTelephonyManager
        val listener = adminPhoneStateListener
        if (manager != null && listener != null) manager.listen(listener, PhoneStateListener.LISTEN_NONE)
        adminTelephonyManager = null
        adminPhoneStateListener = null
        adminCallWasActive = false
        adminCallStartedAt = 0L
    }

    private fun captureEndedCall(startedAtMs: Long) {
        if (!hasAdminCallPermissions()) return
        try {
            val projection = arrayOf(
                CallLog.Calls._ID,
                CallLog.Calls.NUMBER,
                CallLog.Calls.TYPE,
                CallLog.Calls.DATE,
                CallLog.Calls.DURATION,
                CallLog.Calls.CACHED_NAME,
            )
            val selection = "${CallLog.Calls.DATE} >= ?"
            val selectionArgs = arrayOf((startedAtMs - 60_000L).toString())
            val call = contentResolver.query(
                CallLog.Calls.CONTENT_URI,
                projection,
                selection,
                selectionArgs,
                "${CallLog.Calls.DATE} DESC",
            )?.use { cursor ->
                if (cursor.moveToFirst()) callLogRow(cursor) else null
            }
            val event = call ?: mapOf(
                "callKey" to "${startedAtMs}-${observedIncomingNumber}",
                "phoneNumber" to observedIncomingNumber,
                "contactName" to "",
                "direction" to "incoming",
                "durationSeconds" to 0,
                "callAtMs" to startedAtMs,
            )
            enqueuePendingAdminCall(event)
            runOnUiThread { adminCallChannel?.invokeMethod("callEnded", event) }
            observedIncomingNumber = ""
        } catch (_: SecurityException) {
            // Permissions may be revoked while a call is in progress.
        } catch (_: Exception) {
            // Leave call intake running; pending calls can be retried later.
        }
    }

    private fun callLogRow(cursor: Cursor): Map<String, Any?> {
        val id = cursor.getLong(0)
        val number = cursor.getString(1).orEmpty()
        val type = cursor.getInt(2)
        val at = cursor.getLong(3)
        val duration = cursor.getLong(4)
        val name = cursor.getString(5).orEmpty()
        val direction = if (type == CallLog.Calls.OUTGOING_TYPE) "outgoing" else "incoming"
        return mapOf(
            "callKey" to "${id}-${at}",
            "phoneNumber" to number,
            "contactName" to name,
            "direction" to direction,
            "durationSeconds" to duration,
            "callAtMs" to at,
        )
    }

    private fun adminCallPreferences() = getSharedPreferences(ADMIN_CALL_PREFS, MODE_PRIVATE)

    private fun readPendingAdminCalls(): List<Map<String, Any?>> {
        val stored = adminCallPreferences().getString(ADMIN_CALL_PENDING, "[]") ?: "[]"
        return try {
            val json = JSONArray(stored)
            (0 until json.length()).map { index ->
                val objectValue = json.getJSONObject(index)
                objectValue.keys().asSequence().associateWith { key ->
                    objectValue.opt(key).let { if (it == JSONObject.NULL) null else it }
                }
            }
        } catch (_: Exception) { emptyList() }
    }

    private fun enqueuePendingAdminCall(event: Map<String, Any?>) {
        val pending = readPendingAdminCalls().toMutableList()
        val key = event["callKey"]?.toString().orEmpty()
        if (key.isEmpty() || pending.any { it["callKey"]?.toString() == key }) return
        pending.add(event)
        val json = JSONArray()
        pending.forEach { item ->
            val objectValue = JSONObject()
            item.forEach { (field, value) -> objectValue.put(field, value ?: JSONObject.NULL) }
            json.put(objectValue)
        }
        adminCallPreferences().edit().putString(ADMIN_CALL_PENDING, json.toString()).apply()
    }

    private fun removePendingAdminCall(callKey: String) {
        val remaining = readPendingAdminCalls().filter { it["callKey"]?.toString() != callKey }
        val json = JSONArray()
        remaining.forEach { item ->
            val objectValue = JSONObject()
            item.forEach { (field, value) -> objectValue.put(field, value ?: JSONObject.NULL) }
            json.put(objectValue)
        }
        adminCallPreferences().edit().putString(ADMIN_CALL_PENDING, json.toString()).apply()
    }

    private fun openPdf(path: String): Boolean {
        return try {
            val saved = Uri.parse(path)
            val uri = if (saved.scheme == "content") saved
                else FileProvider.getUriForFile(this, "$packageName.downloads", File(path))
            val intent = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/pdf")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: IllegalArgumentException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }

    private fun readNetworkStatus(): String {
        return try {
            val manager = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
            val network = manager.activeNetwork ?: return "offline"
            val capabilities = manager.getNetworkCapabilities(network) ?: return "offline"
            if (capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            ) "online" else "offline"
        } catch (_: Exception) {
            "unknown"
        }
    }

    private fun finishWorkMonitoring(
        uid: String,
        name: String,
        sessionId: String,
        punchInitiated: Boolean,
        monitorCalls: Boolean,
        result: MethodChannel.Result?,
    ) {
        val locationGranted =
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
                ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val callsGranted = monitorCalls &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED
        val numbersGranted = monitorCalls &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALL_LOG) == PackageManager.PERMISSION_GRANTED
        val permissionFailure = when {
            !locationGranted -> "location_permission_missing"
            else -> null
        }
        if (permissionFailure != null) {
            result?.success(
                mapOf(
                    "location" to locationGranted,
                    "calls" to callsGranted,
                    "numbers" to numbersGranted,
                    "started" to false,
                    "reason" to permissionFailure,
                ),
            )
            return
        }
        if (punchInitiated) {
            // A successful client punch is already durably queued by Flutter.
            // Start the foreground service now; it will still wait for the
            // authenticated attendance/session listeners before collecting.
            startEmployeeMonitoringService(
                uid, name, sessionId, callsGranted, numbersGranted, result,
            )
            return
        }
        val formatter = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("Asia/Kolkata")
        }
        val today = formatter.format(Date())
        val db = FirebaseFirestore.getInstance()
        db.collection("attendance").document("${uid}_${today}_in").get()
            .addOnSuccessListener { checkIn ->
                val activeCheckIn = checkIn.exists() && checkIn.getBoolean("voided") != true
                if (!activeCheckIn) {
                    result?.success(
                        mapOf(
                            "location" to true,
                            "calls" to callsGranted,
                            "numbers" to numbersGranted,
                            "started" to false,
                            "reason" to "not_checked_in",
                        ),
                    )
                    return@addOnSuccessListener
                }
                db.collection("attendance").document("${uid}_${today}_out").get()
                    .addOnSuccessListener { checkOut ->
                        val hasCheckedOut = checkOut.exists() && checkOut.getBoolean("voided") != true
                        if (hasCheckedOut) {
                            startMonitoringForValidException(
                                uid, today, name, sessionId, callsGranted, numbersGranted, result,
                            )
                        } else {
                            startEmployeeMonitoringService(
                                uid, name, sessionId, callsGranted, numbersGranted, result,
                            )
                        }
                    }
                    .addOnFailureListener { error ->
                        result?.error("attendance_check_failed", error.message ?: "Could not verify today's attendance.", null)
                    }
            }
            .addOnFailureListener { error ->
                result?.error("attendance_check_failed", error.message ?: "Could not verify today's attendance.", null)
            }
    }

    private fun startMonitoringForValidException(
        uid: String,
        workDate: String,
        name: String,
        sessionId: String,
        callsGranted: Boolean,
        numbersGranted: Boolean,
        result: MethodChannel.Result?,
    ) {
        FirebaseFirestore.getInstance().collection("attendance")
            .document("${uid}_${workDate}_out").get()
            .addOnSuccessListener { checkOut ->
                val checkOutAt = checkOut.getTimestamp("eventAt")?.toDate()?.time
                FirebaseFirestore.getInstance().collection("locationOverrides")
                    .document(uid).get()
                    .addOnSuccessListener { override ->
                        val enabledAt = override.getTimestamp("enabledAt")?.toDate()?.time
                        val expiresAt = override.getTimestamp("expiresAt")?.toDate()?.time
                        val now = System.currentTimeMillis()
                        val valid = checkOut.getBoolean("voided") != true &&
                            checkOut.getString("eventType") == "checkOut" &&
                            override.getString("status") == "active" &&
                            override.getString("workDate") == workDate &&
                            override.getString("attendanceSessionId") == "${uid}_${workDate}" &&
                            checkOutAt != null && enabledAt != null && enabledAt < checkOutAt &&
                            expiresAt != null && expiresAt > now &&
                            expiresAt <= enabledAt + 24L * 60L * 60L * 1000L
                        if (valid) {
                            startEmployeeMonitoringService(
                                uid, name, sessionId, callsGranted, numbersGranted, result,
                            )
                        } else {
                            result?.success(
                                mapOf(
                                    "location" to true,
                                    "calls" to callsGranted,
                                    "numbers" to numbersGranted,
                                    "started" to false,
                                    "reason" to "checked_out_without_active_exception",
                                ),
                            )
                        }
                    }
                    .addOnFailureListener { error ->
                        result?.error("exception_check_failed", error.message ?: "Could not verify the temporary location exception.", null)
                    }
            }
            .addOnFailureListener { error ->
                result?.error("attendance_check_failed", error.message ?: "Could not verify checkout.", null)
            }
    }

    private fun startEmployeeMonitoringService(
        uid: String,
        name: String,
        sessionId: String,
        callsGranted: Boolean,
        numbersGranted: Boolean,
        result: MethodChannel.Result?,
    ) {
        val intent = Intent(this, EmployeeLocationService::class.java)
            .setAction(EmployeeLocationService.ACTION_START)
            .putExtra(EmployeeLocationService.EXTRA_UID, uid)
            .putExtra(EmployeeLocationService.EXTRA_EMPLOYEE_NAME, name)
            .putExtra(EmployeeLocationService.EXTRA_SESSION_ID, sessionId)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ContextCompat.startForegroundService(this, intent)
            } else {
                startService(intent)
            }
            result?.success(
                mapOf(
                    "location" to true,
                    "calls" to callsGranted,
                    "numbers" to numbersGranted,
                    "started" to true,
                    "reason" to "tracking_started",
                ),
            )
        } catch (error: Exception) {
            result?.error("service_start_failed", error.message ?: "Could not start work monitoring.", null)
        }
    }

    private fun monitoringAccessStatus(): Map<String, Boolean> {
        fun granted(permission: String) = ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED
        val power = getSystemService(POWER_SERVICE) as PowerManager
        val network = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
        val location = getSystemService(LOCATION_SERVICE) as android.location.LocationManager
        val enabled = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) location.isLocationEnabled
            else location.isProviderEnabled(android.location.LocationManager.GPS_PROVIDER) || location.isProviderEnabled(android.location.LocationManager.NETWORK_PROVIDER)
        return mapOf(
            "preciseLocation" to granted(Manifest.permission.ACCESS_FINE_LOCATION),
            "backgroundLocation" to (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)),
            "systemLocation" to enabled,
            "batteryUnrestricted" to (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || power.isIgnoringBatteryOptimizations(packageName)),
            "powerSaverOff" to !power.isPowerSaveMode,
            "appBackgroundAllowed" to (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || !(getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager).isBackgroundRestricted),
            "backgroundData" to (Build.VERSION.SDK_INT < Build.VERSION_CODES.N || network.restrictBackgroundStatus != ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED),
            "notifications" to androidx.core.app.NotificationManagerCompat.from(this).areNotificationsEnabled(),
            "calls" to (granted(Manifest.permission.READ_PHONE_STATE) && granted(Manifest.permission.READ_CALL_LOG)),
        )
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        when (requestCode) {
            REQUEST_ADMIN_CALL_PERMISSIONS -> {
                val result = adminCallPermissionResult
                adminCallPermissionResult = null
                result?.success(mapOf("granted" to hasAdminCallPermissions()))
            }
            REQUEST_CALL_PERMISSION -> {
                val pending = pendingCallData
                val result = pendingCallResult
                pendingCallData = null
                pendingCallResult = null
                if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED && pending != null) {
                    registerCallListener(pending.first, pending.second)
                    result?.success(true)
                } else {
                    result?.success(false)
                }
            }
            REQUEST_WORK_MONITORING -> {
                val pending = pendingWorkData
                val result = pendingWorkResult
                val punchInitiated = pendingWorkPunchInitiated
                val monitorCalls = pendingWorkMonitorCalls
                pendingWorkData = null
                pendingWorkResult = null
                pendingWorkPunchInitiated = false
                pendingWorkMonitorCalls = true
                if (pending != null) finishWorkMonitoring(pending.first, pending.second, pending.third, punchInitiated, monitorCalls, result)
                else result?.error("missing_request", "Could not start scheduled monitoring.", null)
            }
        }
    }

    @Deprecated("Deprecated in Android, but required for the Storage Access Framework picker result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_ADMIN_FOLDER_PICKER) return
        val result = recordingFolderResult
        recordingFolderResult = null
        if (resultCode != RESULT_OK || data?.data == null) {
            result?.success(null)
            return
        }
        val treeUri = data.data!!
        try {
            val readWriteFlags = data.flags and
                (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            contentResolver.takePersistableUriPermission(treeUri, readWriteFlags)
            adminCallPreferences().edit().putString(ADMIN_CALL_FOLDER_URI, treeUri.toString()).apply()
            result?.success(readRecordingFolderInfo())
        } catch (error: Exception) {
            result?.error("folder_permission_failed", error.message ?: "Could not keep access to this folder.", null)
        }
    }

    @Suppress("DEPRECATION")
    private fun registerCallListener(uid: String, employeeName: String) {
        unregisterCallListener()
        val manager = getSystemService(TELEPHONY_SERVICE) as TelephonyManager
        val listener = object : PhoneStateListener() {
            override fun onCallStateChanged(state: Int, phoneNumber: String?) {
                val label = when (state) {
                    TelephonyManager.CALL_STATE_RINGING -> "ringing"
                    TelephonyManager.CALL_STATE_OFFHOOK -> "in_progress"
                    else -> "ended_or_idle"
                }
                FirebaseFirestore.getInstance().collection("callEvents").add(
                    mapOf(
                        "userId" to uid,
                        "employeeName" to employeeName,
                        "state" to label,
                        "eventAt" to FieldValue.serverTimestamp(),
                    ),
                )
            }
        }
        monitoredUid = uid
        monitoredName = employeeName
        telephonyManager = manager
        phoneStateListener = listener
        manager.listen(listener, PhoneStateListener.LISTEN_CALL_STATE)
    }

    @Suppress("DEPRECATION")
    private fun unregisterCallListener() {
        val listener = phoneStateListener
        val manager = telephonyManager
        if (listener != null && manager != null) manager.listen(listener, PhoneStateListener.LISTEN_NONE)
        phoneStateListener = null
        telephonyManager = null
        monitoredUid = null
        monitoredName = ""
    }

    override fun onDestroy() {
        unregisterCallListener()
        unregisterAdminCallListener()
        super.onDestroy()
    }

    companion object {
        private const val ADMIN_CALL_PREFS = "admin_call_intake"
        private const val ADMIN_CALL_FOLDER_URI = "recording_folder_uri"
        private const val ADMIN_CALL_PENDING = "pending_calls"
        private const val REQUEST_ADMIN_FOLDER_PICKER = 6204
        private const val REQUEST_ADMIN_CALL_PERMISSIONS = 6205
        private const val REQUEST_CALL_PERMISSION = 6202
        private const val REQUEST_WORK_MONITORING = 6203
    }
}
