package `in`.echelbee.fsm

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONObject

/** Private AES-GCM queue. Never remove a submission until the server acknowledges it. */
class CounterOutbox(context: Context) {
    private val directory = File(context.noBackupFilesDir, "counter-outbox-v1").also { it.mkdirs() }
    private val alias = "echelbee_counter_outbox_v1"
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT).setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private fun prefix(uid: String) = MessageDigest.getInstance("SHA-256").digest(uid.toByteArray()).joinToString("") { "%02x".format(it) }
    @Synchronized fun put(uid: String, id: String, value: JSONObject) {
        require(Regex("^[a-f0-9]{1,180}$").matches(id))
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        val envelope = JSONObject().put("userId", uid).put("payload", value).toString().toByteArray()
        val target = File(directory, prefix(uid) + "_" + id)
        val temporary = File(directory, target.name + ".pending")
        temporary.outputStream().use { it.write(cipher.iv.size); it.write(cipher.iv); it.write(cipher.doFinal(envelope)); it.flush() }
        if (!temporary.renameTo(target)) { temporary.copyTo(target, overwrite = true); temporary.delete() }
    }
    fun list(uid: String): List<File> = directory.listFiles()?.filter { it.name.startsWith(prefix(uid) + "_") && !it.name.endsWith(".pending") } ?: emptyList()
    fun read(file: File, uid: String): JSONObject {
        val bytes = file.readBytes(); val size = bytes[0].toInt() and 255
        require(size == 12 && bytes.size > 29)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes.copyOfRange(1, 1 + size))) }
        val data = JSONObject(String(cipher.doFinal(bytes.copyOfRange(1 + size, bytes.size)), Charsets.UTF_8))
        require(data.getString("userId") == uid)
        return data.getJSONObject("payload")
    }
}
