package `in`.echelbee.fsm

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.messaging.FirebaseMessaging
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

class CounterCaptureChannel(private val context: Context, messenger: BinaryMessenger) {
    init {
        if (Build.VERSION.SDK_INT >= 26) {
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel("fsm_work_updates", "Work and payroll updates", NotificationManager.IMPORTANCE_DEFAULT)
            )
        }
        MethodChannel(messenger, "in.echelbee.fsm/counterCapture").setMethodCallHandler { call, result ->
            when (call.method) {
                "configureTestEnvironment" -> {
                    if (BuildConfig.DEBUG) {
                        SupportMailSender.isolatedTest = true
                        context.getSharedPreferences("fsm_debug_testing", Context.MODE_PRIVATE).edit().putBoolean("useEmulators", true).apply()
                        result.success(true)
                    } else result.notImplemented()
                }
                "recognize" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null || bytes.size > 12 * 1024 * 1024) result.error("invalid_image", "Use a photo smaller than 12 MB.", null)
                    else {
                        val bitmap = CounterImageDecoder.decode(bytes)
                        if (bitmap == null) result.error("invalid_image", "This image could not be read.", null)
                        else {
                            val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
                            recognizer.process(InputImage.fromBitmap(bitmap, 0)).addOnSuccessListener { text ->
                                result.success(mapOf("text" to text.text, "confidence" to null, "lines" to text.textBlocks.flatMap { block -> block.lines.map { line ->
                                    val box = line.boundingBox
                                    mapOf("text" to line.text, "bounds" to mapOf("left" to (box?.left ?: 0), "top" to (box?.top ?: 0), "width" to (box?.width() ?: 0), "height" to (box?.height() ?: 0), "slope" to (line.cornerPoints?.let { pts -> if(pts.size>1 && pts[1].x!=pts[0].x) (pts[1].y-pts[0].y).toDouble()/(pts[1].x-pts[0].x) else 0.0 } ?: 0.0)))
                                } }))
                                recognizer.close(); bitmap.recycle()
                            }.addOnFailureListener { result.error("ocr_failed", "The photo could not be read. Enter the reading manually.", null); recognizer.close(); bitmap.recycle() }
                        }
                    }
                }
                "enqueue" -> {
                    val uid = FirebaseAuth.getInstance().currentUser?.uid
                    val json = call.argument<String>("payload")
                    if (uid == null || json == null || json.length > 60 * 1024 * 1024) result.error("invalid_submission", "Sign in and submit a smaller set of photos.", null)
                    else try {
                        val data = JSONObject(json)
                        val key = data.getString("idempotencyKey")
                        CounterOutbox(context).put(uid, key, data)
                        CounterSyncWorker.schedule(context)
                        result.success(mapOf("queued" to true))
                    } catch (_: Exception) { result.error("queue_failed", "The encrypted submission could not be saved. Keep this form open and retry.", null) }
                }
                "queueStatus" -> {
                    val uid = FirebaseAuth.getInstance().currentUser?.uid
                    if (uid == null) result.success(mapOf("pending" to 0))
                    else { CounterSyncWorker.schedule(context); result.success(mapOf("pending" to CounterOutbox(context).list(uid).size)) }
                }
                "getNotificationToken" -> FirebaseMessaging.getInstance().token.addOnSuccessListener { result.success(it) }.addOnFailureListener { result.error("notification_unavailable", "Notification registration is unavailable.", null) }
                else -> result.notImplemented()
            }
        }
    }
}
