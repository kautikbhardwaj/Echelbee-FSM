package `in`.echelbee.fsm

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import com.google.firebase.Timestamp
import com.google.firebase.firestore.FieldValue
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets
import java.security.KeyStore
import java.util.Date
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONObject

internal object LocationOutbox {
    private const val TAG = "EchElBeeLocationOutbox"
    fun persist(
        context: android.content.Context,
        uid: String,
        captureId: String,
        values: Map<String, Any?>,
    ): java.io.File? {
        return try {
            val capturedAt = values["capturedAt"] as? Timestamp ?: return null
            val record = JSONObject()
                .put("uid", uid)
                .put("captureId", captureId)
            values.forEach { (key, value) ->
                if (key in setOf("serverSyncedAt", "createdAt", "updatedAt")) return@forEach
                when (value) {
                    is Timestamp -> record.put("${key}EpochMillis", value.toDate().time)
                    null -> record.put(key, JSONObject.NULL)
                    is String, is Number, is Boolean -> record.put(key, value)
                    else -> Log.w(TAG, "Skipping unsupported offline location field $key")
                }
            }
            val directory = java.io.File(context.filesDir, "encrypted-location-queue/$uid")
            if (!directory.exists() && !directory.mkdirs()) return null
            val encodedId = Base64.encodeToString(
                captureId.toByteArray(StandardCharsets.UTF_8),
                Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING,
            )
            val target = java.io.File(
                directory,
                "${capturedAt.toDate().time.toString().padStart(13, '0')}-$encodedId.loc",
            )
            if (target.exists()) return target
            val temporary = java.io.File(directory, "${target.name}.tmp")
            temporary.writeBytes(encryptLocationQueueRecord(context, record.toString()))
            if (!temporary.renameTo(target)) {
                temporary.copyTo(target, overwrite = true)
                temporary.delete()
            }
            target
        } catch (error: Exception) {
            Log.e(TAG, "Could not persist encrypted location queue record", error)
            null
        }
    }

    private fun encryptLocationQueueRecord(context: android.content.Context, clearText: String): ByteArray {
        val key = locationQueueKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val iv = cipher.iv
        val encrypted = cipher.doFinal(clearText.toByteArray(StandardCharsets.UTF_8))
        return ByteBuffer.allocate(4 + iv.size + encrypted.size)
            .putInt(iv.size)
            .put(iv)
            .put(encrypted)
            .array()
    }

    fun decrypt(encrypted: ByteArray): JSONObject {
        val buffer = ByteBuffer.wrap(encrypted)
        val ivLength = buffer.int
        require(ivLength in 12..16 && buffer.remaining() > ivLength) { "Invalid encrypted location record" }
        val iv = ByteArray(ivLength).also(buffer::get)
        val cipherText = ByteArray(buffer.remaining()).also(buffer::get)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, locationQueueKey(), GCMParameterSpec(128, iv))
        val clearText = cipher.doFinal(cipherText).toString(StandardCharsets.UTF_8)
        return JSONObject(clearText)
    }

    private fun locationQueueKey(): SecretKey {
        val alias = "echelbee_fsm_location_queue_aes_v1"
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (keyStore.containsAlias(alias)) return keyStore.getKey(alias, null) as SecretKey
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .build(),
        )
        return generator.generateKey()
    }

    fun values(record: JSONObject): Map<String, Any?> {
        val capturedAt = Timestamp(Date(record.getLong("capturedAtEpochMillis")))
        val values = mutableMapOf<String, Any?>(
            "userId" to record.getString("userId"),
            "authSessionId" to record.getString("authSessionId"),
            "employeeName" to record.optString("employeeName", "Employee"),
            "employeeId" to record.optString("employeeId"),
            "workDate" to record.getString("workDate"),
            "attendanceSessionId" to record.getString("attendanceSessionId"),
            "source" to record.getString("source"),
            "latitude" to record.getDouble("latitude"),
            "longitude" to record.getDouble("longitude"),
            "accuracyMeters" to record.getDouble("accuracyMeters"),
            "capturedAt" to capturedAt,
            "serverSyncedAt" to FieldValue.serverTimestamp(),
            "createdAt" to FieldValue.serverTimestamp(),
            "fetchStatus" to record.optString("fetchStatus", "success"),
            "devicePlatform" to record.optString("devicePlatform", "android"),
            "deviceModel" to record.optString("deviceModel"),
            "deviceIdentifier" to record.optString("deviceIdentifier"),
            "networkStatus" to record.optString("networkStatus", "offline"),
            "locationServicesEnabled" to record.optBoolean("locationServicesEnabled", false),
            "trackingStatus" to record.optString("trackingStatus", "active"),
            "syncStatus" to "pending",
            "updatedAt" to FieldValue.serverTimestamp(),
            "eventId" to record.optString("eventId"),
        )
        if (!record.isNull("requestId")) values["requestId"] = record.optString("requestId")
        if (record.has("distanceFromPreviousMeters")) {
            values["distanceFromPreviousMeters"] = if (record.isNull("distanceFromPreviousMeters"))
                null else record.optDouble("distanceFromPreviousMeters")
        }
        if (!record.isNull("locationChangeStatus")) {
            values["locationChangeStatus"] = record.optString("locationChangeStatus")
        }
        if (!record.isNull("locationChanged")) {
            values["locationChanged"] = record.optBoolean("locationChanged")
        }
        if (record.has("previousCapturedAtEpochMillis")) {
            values["previousCapturedAt"] = Timestamp(Date(record.getLong("previousCapturedAtEpochMillis")))
        }
        if (record.has("previousLatitude")) values["previousLatitude"] = record.optDouble("previousLatitude")
        if (record.has("previousLongitude")) values["previousLongitude"] = record.optDouble("previousLongitude")
        return values
    }

}
