package com.vaultbrain.core.notifications

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.hilt.work.HiltWorker
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import com.vaultbrain.core.common.security.DecoySessionState
import com.vaultbrain.core.database.repository.VaultRepository
import dagger.assisted.Assisted
import dagger.assisted.AssistedInject
import java.util.Calendar

@HiltWorker
class MorningDigestWorker @AssistedInject constructor(
    @Assisted context: Context,
    @Assisted params: WorkerParameters,
    private val vaultRepository: VaultRepository
) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        if (DecoySessionState.isDecoy.value) return Result.success()

        val now = System.currentTimeMillis()
        val endOfDay = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 23)
            set(Calendar.MINUTE, 59)
            set(Calendar.SECOND, 59)
            set(Calendar.MILLISECOND, 999)
        }.timeInMillis

        val expiringSoon = vaultRepository.getExpiringSoon(now, 5)
            .filter { !it.isStealth && !it.isArchived }
        if (DecoySessionState.isDecoy.value) return Result.success()

        val itemsExpiringToday = expiringSoon.filter { it.expiryDate != null && it.expiryDate!! <= endOfDay }

        if (itemsExpiringToday.isNotEmpty()) {
            postDigestNotification(itemsExpiringToday.size)
        }

        return Result.success()
    }

    private fun postDigestNotification(count: Int) {
        val context = applicationContext
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val notificationManager = context.getSystemService(NotificationManager::class.java) ?: return

        val channelId = "morning_digest"
        if (notificationManager.getNotificationChannel(channelId) == null) {
            val channel = NotificationChannel(
                channelId,
                "Morning Digest",
                NotificationManager.IMPORTANCE_DEFAULT
            )
            notificationManager.createNotificationChannel(channel)
        }

        val intent = Intent().apply {
            setClassName(context.packageName, "com.vaultbrain.app.MainActivity")
            action = "com.nemory.app.ACTION_VIEW_EXPIRING"
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(context.getString(R.string.notif_digest_title))
            .setContentText(context.resources.getQuantityString(R.plurals.notif_digest_body, count, count))
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        runCatching { NotificationManagerCompat.from(context).notify(DIGEST_NOTIFICATION_ID, notification) }
    }

    companion object {
        const val DIGEST_NOTIFICATION_ID = 8181
    }
}
