package com.svrtuition.app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.os.Bundle
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * "SVR Today" home-screen widget. The Flutter app writes plain strings through home_widget
 * (lib/lib/home_widget_sync.dart); this provider only lays them out. Every value has a default, so a widget
 * placed before the app ever ran (or after sign-out) shows "Open SVR Tuition ..." instead of crashing.
 * Rows open svrtuition://<role>/<page>, routed by the app's existing deep-link handler.
 */
class SvrHomeWidgetProvider : HomeWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        for (id in appWidgetIds) render(context, appWidgetManager, id, widgetData)
    }

    override fun onAppWidgetOptionsChanged(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int, newOptions: Bundle) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        try {
            render(context, appWidgetManager, appWidgetId, HomeWidgetPlugin.getData(context))
        } catch (e: Exception) {
            Log.w(TAG, "resize render failed", e)
        }
    }

    private fun render(context: Context, manager: AppWidgetManager, id: Int, data: SharedPreferences) {
        try {
            val minWidth = manager.getAppWidgetOptions(id)?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0) ?: 0
            val small = minWidth in 1..179
            val views = RemoteViews(context.packageName, if (small) R.layout.svr_widget_small else R.layout.svr_widget_medium)

            fun str(key: String): String = try { data.getString(key, null) ?: "" } catch (_: ClassCastException) { "" }

            val signedIn = str("svr_signed_in") == "1"
            val base = str("svr_base").ifBlank { "svrtuition://" }
            val stale = signedIn && str("svr_date").isNotBlank() && str("svr_date") != todayIst()

            views.setTextViewText(R.id.svr_title, str("svr_title").ifBlank { context.getString(R.string.svr_widget_label) })
            views.setTextViewText(R.id.svr_streak, if (signedIn) str("svr_streak") else "")

            when {
                !signedIn -> {
                    views.setTextViewText(R.id.svr_classes, context.getString(if (str("svr_signed_in") == "0") R.string.svr_widget_sign_in else R.string.svr_widget_open_app))
                    views.setTextViewText(R.id.svr_homework, "")
                    views.setTextViewText(R.id.svr_fee, "")
                }
                stale -> {
                    views.setTextViewText(R.id.svr_classes, context.getString(R.string.svr_widget_open_app))
                    views.setTextViewText(R.id.svr_homework, "")
                    views.setTextViewText(R.id.svr_fee, "")
                }
                else -> {
                    views.setTextViewText(R.id.svr_classes, str("svr_classes"))
                    views.setTextViewText(R.id.svr_homework, if (small) str("svr_homework_count").let { if (it == "0" || it.isBlank()) "" else "Homework: $it" } else str("svr_homework"))
                    views.setTextViewText(R.id.svr_fee, str("svr_fee"))
                    views.setTextColor(R.id.svr_fee, context.getColor(if (str("svr_fee_due") == "1") R.color.svr_widget_due else R.color.svr_widget_ok))
                }
            }
            if (!small) {
                views.setTextViewText(R.id.svr_updated, if (signedIn && !stale) str("svr_updated") else "")
                val showDetail = if (signedIn && !stale) View.VISIBLE else View.GONE
                views.setViewVisibility(R.id.svr_classes_label, showDetail)
                views.setViewVisibility(R.id.svr_homework_box, showDetail)
            }

            // Taps: each row opens its page; anything else opens the role's home.
            val student = base.endsWith("student")
            fun open(path: String) = HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, if (signedIn) Uri.parse(base + path) else null)
            views.setOnClickPendingIntent(android.R.id.background, open(""))
            if (signedIn) {
                views.setOnClickPendingIntent(R.id.svr_classes, open("/calendar"))
                views.setOnClickPendingIntent(R.id.svr_homework, open(if (student) "/homework" else ""))
                views.setOnClickPendingIntent(R.id.svr_fee, open("/payments"))
                views.setOnClickPendingIntent(R.id.svr_streak, open("/rewards"))
            }
            manager.updateAppWidget(id, views)
        } catch (e: Exception) {
            Log.w(TAG, "render failed", e) // never crash the launcher's widget host
        }
    }

    private fun todayIst(): String = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { timeZone = TimeZone.getTimeZone("Asia/Kolkata") }.format(Date())

    companion object {
        private const val TAG = "SvrHomeWidget"
    }
}
