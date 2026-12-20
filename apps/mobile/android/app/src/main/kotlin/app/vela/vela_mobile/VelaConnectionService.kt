package app.vela.vela_mobile

import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.IBinder
import androidx.core.app.NotificationCompat

/**
 * Keeps Vela's process (and with it the shared Flutter engine and its
 * realtime socket) alive while the app is in the background, so messages and
 * calls arrive without a push service. Optional: Settings → "Stay connected
 * in the background". Android requires the visible notification below.
 */
class VelaConnectionService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!VelaPlatform.backgroundEnabled(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val tap = PendingIntent.getActivity(this, 1, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notification = NotificationCompat.Builder(this, VelaPlatform.CHANNEL_BACKGROUND)
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentTitle("Vela is running")
            .setContentText("Ready to receive messages and calls")
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(tap)
            .build()
        try {
            // The service type (remoteMessaging) comes from the manifest.
            startForeground(NOTIFICATION_ID, notification)
        } catch (e: Exception) {
            // Not allowed right now (for example started from the background).
            stopSelf()
            return START_NOT_STICKY
        }
        // Restarted by Android after the process was killed: start the app's
        // engine again (without a screen) so the connection comes back.
        if (intent == null) VelaPlatform.engine(this)
        return START_STICKY
    }

    companion object {
        private const val NOTIFICATION_ID = 7001
    }
}
