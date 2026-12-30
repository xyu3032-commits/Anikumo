package com.anikumo.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * B392 (#20): the "收藏快捷入口" home-screen widget.
 * Dart (HomeWidgetPublisher.publishFavorites) writes
 * favorite titles across the four zones into the
 * plugin's shared preferences (guest / locked-hidden
 * filtered there); this provider only renders them.
 * Tapping opens the app.
 */
class FavoritesWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val title = widgetData.getString("fw_title", null) ?: "我的收藏"
        val lines = widgetData.getString("fw_lines", null) ?: ""
        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            4,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.favorites_widget)
            views.setTextViewText(R.id.fw_title, title)
            views.setTextViewText(R.id.fw_lines, lines)
            views.setOnClickPendingIntent(R.id.fw_root, pendingIntent)
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}
