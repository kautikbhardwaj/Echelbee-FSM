package `in`.echelbee.fsm
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import androidx.core.app.NotificationCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

class FsmMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val notice = message.notification ?: return
        val intent = Intent(this, MainActivity::class.java).apply { addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP) }
        val pending = PendingIntent.getActivity(this, message.messageId.hashCode(), intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(this, "fsm_work_updates").setSmallIcon(R.mipmap.ic_launcher).setContentTitle(notice.title ?: "Ech El Bee").setContentText(notice.body ?: "").setStyle(NotificationCompat.BigTextStyle().bigText(notice.body)).setAutoCancel(true).setContentIntent(pending).build()
        try { getSystemService(NotificationManager::class.java).notify(message.messageId.hashCode(), notification) } catch (_: SecurityException) { /* In-app inbox remains available when notification permission is denied. */ }
    }
}
