package com.anikumo.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.view.KeyEvent
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * Batch 289 (#14): the "播放控制" home-screen widget.
 * Display data is published from Dart
 * (HomeWidgetPublisher.publishPlayer) into the
 * plugin's shared preferences; this provider only
 * renders it.
 *
 * The transport buttons never talk to Dart: each one
 * broadcasts an ACTION_MEDIA_BUTTON key event to
 * audio_service's MediaButtonReceiver — the exact
 * route headset and Bluetooth buttons take — so they
 * drive the app's live media session (play / pause /
 * previous / next) even while the app sits in the
 * background. When no session is active the system
 * drops the key event (the session simply does not
 * advertise the action), and tapping the widget body
 * still opens the app.
 */
class PlayerWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val title = widgetData.getString("pw_title", null) ?: "未在播放"
        val subtitle = widgetData.getString("pw_subtitle", null) ?: ""
        val playing = widgetData.getBoolean("pw_playing", false)
        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val launchPendingIntent = PendingIntent.getActivity(
            context,
            2,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.player_widget)
            views.setTextViewText(R.id.pw_title, title)
            views.setTextViewText(R.id.pw_subtitle, subtitle)
            views.setImageViewResource(
                R.id.pw_toggle,
                if (playing) {
                    android.R.drawable.ic_media_pause
                } else {
                    android.R.drawable.ic_media_play
                },
            )
            views.setOnClickPendingIntent(R.id.pw_root, launchPendingIntent)
            views.setOnClickPendingIntent(
                R.id.pw_prev,
                mediaButtonPendingIntent(context, KeyEvent.KEYCODE_MEDIA_PREVIOUS, 21),
            )
            views.setOnClickPendingIntent(
                R.id.pw_toggle,
                mediaButtonPendingIntent(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, 22),
            )
            views.setOnClickPendingIntent(
                R.id.pw_next,
                mediaButtonPendingIntent(context, KeyEvent.KEYCODE_MEDIA_NEXT, 23),
            )
            appWidgetManager.updateAppWidget(id, views)
        }
    }

    private fun mediaButtonPendingIntent(
        context: Context,
        keyCode: Int,
        requestCode: Int,
    ): PendingIntent {
        val intent = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
            component = ComponentName(
                context.packageName,
                "com.ryanheise.audioservice.MediaButtonReceiver",
            )
            putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
        }
        return PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
