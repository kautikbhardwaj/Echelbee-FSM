package `in`.echelbee.fsm

import android.util.Log
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestore
import com.google.android.gms.tasks.Tasks
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.net.HttpURLConnection
import java.net.URL
import java.util.Date
import java.util.Locale
import java.util.TimeZone

internal object SupportMailSender {
    @Volatile var isolatedTest = false
    private const val ENDPOINT = "https://echelbee.in/fsm-portal/api/support-alert.php"

    fun send(
        uid: String,
        alertId: String,
        employeeName: String,
        alertType: String,
        message: String,
        denialCount: Int?,
        completed: (Boolean) -> Unit,
    ) {
        sendDetailed(
            uid = uid,
            alertId = alertId,
            employeeName = employeeName,
            employeeId = "",
            alertType = alertType,
            message = message,
            denialCount = denialCount,
            failureThreshold = 3,
            failedAttempts = org.json.JSONArray(),
            completed = completed,
        )
    }

    fun sendDetailed(
        uid: String,
        alertId: String,
        employeeName: String,
        employeeId: String,
        alertType: String,
        message: String,
        denialCount: Int?,
        failureThreshold: Int,
        failedAttempts: org.json.JSONArray,
        completed: (Boolean) -> Unit,
    ) {
        if (BuildConfig.DEBUG && isolatedTest) { completed(false); return }
        val user = FirebaseAuth.getInstance().currentUser
        if (user?.uid != uid) {
            completed(false)
            return
        }
        user.getIdToken(false).addOnSuccessListener { tokenResult ->
            val token = tokenResult.token
            if (token.isNullOrBlank()) {
                completed(false)
                return@addOnSuccessListener
            }
            Thread {
                var connection: HttpURLConnection? = null
                val sent = try {
                    connection = URL(ENDPOINT).openConnection() as HttpURLConnection
                    connection.requestMethod = "POST"
                    connection.connectTimeout = 10000
                    connection.readTimeout = 15000
                    connection.doOutput = true
                    connection.setRequestProperty("Content-Type", "application/json")
                    val profile=try { Tasks.await(FirebaseFirestore.getInstance().collection("users").document(uid).get(),8,TimeUnit.SECONDS) }catch(_:Exception){null}
                    val payload = JSONObject()
                        .put("idToken", token)
                        .put("uid", uid)
                        .put("alertId", alertId)
                        .put("employeeName", employeeName)
                        .put("employeeId", employeeId)
                        .put("username",profile?.getString("username").orEmpty())
                        .put("department",profile?.getString("department").orEmpty())
                        .put("designation",profile?.getString("designation").orEmpty())
                        .put("alertType", alertType)
                        .put("message", message)
                        .put("failureThreshold", failureThreshold)
                        .put("failedAttempts", failedAttempts)
                        .put(
                            "occurredAt",
                            SimpleDateFormat("yyyy-MM-dd HH:mm:ss 'IST'", Locale.US).apply {
                                timeZone = TimeZone.getTimeZone("Asia/Kolkata")
                            }.format(Date()),
                        )
                    if (denialCount != null) payload.put("denialCount", denialCount)
                    connection.outputStream.use { it.write(payload.toString().toByteArray(Charsets.UTF_8)) }
                    connection.responseCode == 200 && connection.inputStream.bufferedReader().use {
                        JSONObject(it.readText()).optBoolean("sent", false)
                    }
                } catch (error: Exception) {
                    Log.w("EchElBeeSupportMail", "Support email will retry after connectivity returns", error)
                    false
                } finally {
                    connection?.disconnect()
                }
                completed(sent)
            }.start()
        }.addOnFailureListener { error ->
            Log.w("EchElBeeSupportMail", "Could not get a signed-in token", error)
            completed(false)
        }
    }
}
