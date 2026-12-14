package `in`.echelbee.fsm

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.google.android.gms.tasks.Tasks
import com.google.firebase.auth.FirebaseAuth
import java.net.URL
import java.net.HttpURLConnection
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject

class CounterSyncWorker(context: Context, parameters: WorkerParameters) : Worker(context, parameters) {
    override fun doWork(): Result {
        val user = FirebaseAuth.getInstance().currentUser ?: return Result.success()
        val outbox = CounterOutbox(applicationContext)
        try {
            for (file in outbox.list(user.uid)) {
                if (FirebaseAuth.getInstance().currentUser?.uid != user.uid) return Result.retry()
                val payload = outbox.read(file, user.uid)
                val id = payload.getString("idempotencyKey")
                val photos = payload.optJSONArray("photos") ?: JSONArray()
                val attachments = payload.optJSONArray("attachmentIds") ?: JSONArray()
                for (i in attachments.length() until photos.length()) {
                    val response = post("machineAttachmentUpload", JSONObject().put("filename", "counter.jpg").put("base64", photos.getString(i)))
                    attachments.put(response.getString("attachmentId")); payload.put("attachmentIds", attachments)
                    outbox.put(user.uid, id, payload)
                }
                val request = JSONObject(payload.toString()).apply { remove("photos") }
                val confirmed = post("counterSubmit", request)
                if (!confirmed.has("submissionId") || confirmed.getString("submissionId").isBlank()) return Result.retry()
                file.delete()
            }
            return Result.success()
        } catch (_: Exception) { return Result.retry() }
    }
    private fun post(action: String, body: JSONObject): JSONObject {
        val user = FirebaseAuth.getInstance().currentUser ?: error("Sign in required")
        val token = Tasks.await(user.getIdToken(false), 30, TimeUnit.SECONDS).token ?: error("Token unavailable")
        val testMode = BuildConfig.DEBUG && applicationContext.getSharedPreferences("fsm_debug_testing", Context.MODE_PRIVATE).getBoolean("useEmulators", false)
        val base = if (testMode) "http://10.0.2.2:3001" else "https://echelbee.in"
        val connection = URL("$base/fsm-api/$action").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"; connection.connectTimeout = 30000; connection.readTimeout = 60000; connection.instanceFollowRedirects = false
            connection.setRequestProperty("Authorization", "Bearer $token"); connection.setRequestProperty("Content-Type", "application/json"); connection.doOutput = true
            connection.outputStream.use { it.write(body.toString().toByteArray()) }
            if (connection.responseCode !in 200..299) error("Server did not acknowledge upload")
            val response = JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
            return response.getJSONObject("data")
        } finally { connection.disconnect() }
    }
    companion object {
        fun schedule(context: Context) {
            val work = OneTimeWorkRequestBuilder<CounterSyncWorker>().setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()).setBackoffCriteria(androidx.work.BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS).build()
            WorkManager.getInstance(context).enqueueUniqueWork("fsm-counter-upload", ExistingWorkPolicy.KEEP, work)
        }
    }
}
