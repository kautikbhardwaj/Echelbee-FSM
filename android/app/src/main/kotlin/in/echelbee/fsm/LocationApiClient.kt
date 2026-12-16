package `in`.echelbee.fsm

import com.google.firebase.Timestamp
import com.google.firebase.firestore.FieldValue
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import org.json.JSONArray
import org.json.JSONObject

/** Sends an already captured location event to the authenticated MilesWeb API. */
internal object LocationApiClient {
    fun upload(token: String, uid: String, eventId: String, values: Map<String, Any?>) {
        require(token.isNotBlank() && uid.isNotBlank() && eventId.isNotBlank()) { "A signed-in employee is required." }
        require(values["userId"] == uid && values["eventId"] == eventId) { "Location event identity does not match." }

        val capturedAt = values["capturedAt"] as? Timestamp
            ?: throw IllegalArgumentException("Location capture time is missing.")
        val payload = JSONObject()
        values.forEach { (key, value) ->
            if (value !is FieldValue && key !in setOf("serverSyncedAt", "createdAt", "updatedAt")) {
                payload.put(key, jsonValue(value))
            }
        }
        val event = JSONObject()
            .put("eventId", eventId)
            .put("type", "location_capture")
            .put("occurredAt", timestampIso(capturedAt.toDate()))
            .put("payload", payload)
        val connection = (URL("https://echelbee.in/fsm-api/primarySyncEvent").openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 20_000
            readTimeout = 30_000
            doOutput = true
            useCaches = false
            setRequestProperty("Authorization", "Bearer $token")
            setRequestProperty("Content-Type", "application/json")
        }
        try {
            val body = JSONObject().put("event", event).toString().toByteArray(Charsets.UTF_8)
            connection.outputStream.use { it.write(body) }
            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val response = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            val accepted = status in 200..299 && runCatching {
                JSONObject(response).optJSONObject("data")?.optBoolean("accepted") == true
            }.getOrDefault(false)
            if (!accepted) throw IllegalStateException("Location sync was not acknowledged by the server.")
        } finally {
            connection.disconnect()
        }
    }

    private fun jsonValue(value: Any?): Any? = when (value) {
        null -> JSONObject.NULL
        is Timestamp -> timestampIso(value.toDate())
        is FieldValue -> JSONObject.NULL
        is Map<*, *> -> JSONObject().apply {
            value.forEach { (key, item) -> if (key != null) put(key.toString(), jsonValue(item)) }
        }
        is Iterable<*> -> JSONArray().apply { value.forEach { put(jsonValue(it)) } }
        is Array<*> -> JSONArray().apply { value.forEach { put(jsonValue(it)) } }
        is String, is Number, is Boolean, is JSONObject, is JSONArray -> value
        else -> value.toString()
    }

    private fun timestampIso(value: Date): String = SimpleDateFormat(
        "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",
        Locale.US,
    ).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(value)
}
