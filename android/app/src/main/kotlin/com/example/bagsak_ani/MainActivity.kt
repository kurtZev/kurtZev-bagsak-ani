package com.example.bagsak_ani

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        createNotificationChannel()
    }

    // FCM messages from the Django backend (see notifications/fcm_service.py)
    // are sent with android.notification.channel_id = "bagsakani_general".
    // On Android 8+ (API 26+), a notification referencing an unregistered
    // channel is silently dropped by the system, so this channel must exist
    // before any push notification arrives.
    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                "bagsakani_general",
                "BagSakAni Notifications",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Order updates, chat messages, and alerts from BagSakAni"
                enableVibration(true)
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager?.createNotificationChannel(channel)
        }
    }
}
