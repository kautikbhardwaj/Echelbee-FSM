package `in`.echelbee.fsm

import android.content.Context
import android.util.Log
import androidx.work.*
import com.google.android.gms.tasks.Tasks
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.Timestamp
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.Source
import java.util.concurrent.TimeUnit

/** Uploads already captured fixes. It never opens a location provider or a tracking service. */
class LocationSyncWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        val uid = inputData.getString("uid") ?: return Result.failure()
        val user = FirebaseAuth.getInstance().currentUser ?: return Result.success()
        if (user.uid != uid) return Result.success()
        return try {
            val db = FirebaseFirestore.getInstance()
            val token = Tasks.await(user.getIdToken(false), 20, TimeUnit.SECONDS)
            val sessionId = token.claims["fsmSession"] as? String ?: return Result.success()
            val session = Tasks.await(db.collection("activeEmployeeSessions").document(uid).get(Source.SERVER), 20, TimeUnit.SECONDS)
            if (session.getString("sessionId") != sessionId || session.getString("status") != "active") return Result.success()
            val directory = java.io.File(applicationContext.filesDir, "encrypted-location-queue/$uid")
            val files = directory.listFiles { f -> f.isFile && f.extension == "loc" }?.sortedByDescending { it.name }.orEmpty()
            var retryNeeded = false
            for (file in files) {
                try {
                if (isStopped) return Result.retry()
                val record = try { LocationOutbox.decrypt(file.readBytes()) }
                catch (error: Exception) {
                    Log.e(TAG, "Encrypted location retained for inspection", error)
                    continue
                }
                if (!LocationQueuePolicy.mayReplayForSession(record.optString("uid"), record.optString("authSessionId"), uid, sessionId)) continue
                val id = record.getString("captureId")
                val values = LocationOutbox.values(record) + mapOf(
                    "syncStatus" to "synced",
                    "serverSyncedAt" to FieldValue.serverTimestamp(),
                    "updatedAt" to FieldValue.serverTimestamp(),
                )
                val history = db.collection("locations").document(id)
                val current = db.collection("currentLocations").document(uid)
                val prior = Tasks.await(history.get(Source.SERVER), 20, TimeUnit.SECONDS)
                if (prior.exists()) {
                    check(prior.getString("userId") == uid && prior.getString("eventId") == id) {
                        "History identity mismatch"
                    }
                    when (prior.getString("syncStatus")) {
                        "synced" -> Unit
                        "pending" -> Tasks.await(history.update(mapOf(
                            "syncStatus" to "synced",
                            "serverSyncedAt" to FieldValue.serverTimestamp(),
                            "updatedAt" to FieldValue.serverTimestamp(),
                        )), 20, TimeUnit.SECONDS)
                        else -> error("Unexpected location history sync state")
                    }
                } else {
                    Tasks.await(history.set(values), 20, TimeUnit.SECONDS)
                }
                val at = values["capturedAt"] as Timestamp
                val latest = Tasks.await(current.get(Source.SERVER), 20, TimeUnit.SECONDS)
                val previous = latest.getTimestamp("capturedAt")
                if (previous == null || at > previous) {
                    Tasks.await(current.set(values - "deviceModel"), 20, TimeUnit.SECONDS)
                }
                applicationContext.getSharedPreferences("echelbee_location_tracking", Context.MODE_PRIVATE).edit()
                    .putLong("last_location_synced_at_$uid", System.currentTimeMillis())
                    .remove("failure_count_${uid}_location_not_updated")
                    .remove("first_failure_${uid}_location_not_updated")
                    .remove("failure_events_${uid}_location_not_updated").apply()
                if (!file.delete()) Log.w(TAG, "Uploaded location retained for idempotent retry")
                } catch (error: Exception) {
                    // A single rejected historical record must not block
                    // delivery of the remaining original-session captures.
                    retryNeeded = true
                    Log.w(TAG, "Retaining failed capture while continuing other uploads", error)
                }
            }
            if (retryNeeded) Result.retry() else Result.success()
        } catch (error: Exception) {
            Log.w(TAG, "Retaining encrypted location events until synchronization succeeds", error)
            Result.retry()
        }
    }

    companion object {
        private const val TAG = "EchElBeeLocationSync"
        fun schedule(context: Context, uid: String) {
            val job = OneTimeWorkRequestBuilder<LocationSyncWorker>()
                .setInputData(workDataOf("uid" to uid))
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .build()
            WorkManager.getInstance(context).enqueueUniqueWork("location-outbox-$uid", ExistingWorkPolicy.APPEND_OR_REPLACE, job)
        }
    }
}
