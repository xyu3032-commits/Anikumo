package com.anikumo.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * B384 (#21): the "今日更新" home-screen widget.
 * Dart (HomeWidgetPublisher.publishUpdates) writes the
 * last 24 hours of update reminders into the plugin's
 * shared preferences; this provider only renders them.
 * Tapping opens the app.
 */
class UpdatesWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val title = widgetData.getString("uw_title", null) ?: "今日更新"
        val lines = widgetData.getString("uw_lines", null) ?: ""
        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            3,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.updates_widget)
            views.setTextViewText(R.id.uw_title, title)
            views.setTextViewText(R.id.uw_lines, lines)
            views.setOnClickPendingIntent(R.id.uw_root, pendingIntent)
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}
