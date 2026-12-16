package com.food_gram_app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/** ホーム画面ショートカット（Share）。 */
class MyAppWidgetProvider : HomeWidgetProvider() {
  override fun onUpdate(
    context: Context,
    appWidgetManager: AppWidgetManager,
    appWidgetIds: IntArray,
    widgetData: SharedPreferences,
  ) {
    updateWidgets(
      context = context,
      appWidgetManager = appWidgetManager,
      appWidgetIds = appWidgetIds,
      layoutId = R.layout.widget_share_layout,
    )
  }
}

/** ホーム画面ショートカット（Eat）。 */
class MyAppWidgetProvider2 : HomeWidgetProvider() {
  override fun onUpdate(
    context: Context,
    appWidgetManager: AppWidgetManager,
    appWidgetIds: IntArray,
    widgetData: SharedPreferences,
  ) {
    updateWidgets(
      context = context,
      appWidgetManager = appWidgetManager,
      appWidgetIds = appWidgetIds,
      layoutId = R.layout.widget_eat_layout,
    )
  }
}

/** ホーム画面ショートカット（Search）。 */
class MyAppWidgetProvider3 : HomeWidgetProvider() {
  override fun onUpdate(
    context: Context,
    appWidgetManager: AppWidgetManager,
    appWidgetIds: IntArray,
    widgetData: SharedPreferences,
  ) {
    updateWidgets(
      context = context,
      appWidgetManager = appWidgetManager,
      appWidgetIds = appWidgetIds,
      layoutId = R.layout.widget_search_layout,
    )
  }
}

/** ホーム画面ショートカット（中サイズ）。 */
class MyAppWidgetProvider4 : HomeWidgetProvider() {
  override fun onUpdate(
    context: Context,
    appWidgetManager: AppWidgetManager,
    appWidgetIds: IntArray,
    widgetData: SharedPreferences,
  ) {
    updateWidgets(
      context = context,
      appWidgetManager = appWidgetManager,
      appWidgetIds = appWidgetIds,
      layoutId = R.layout.widget_layout,
    )
  }
}

private fun updateWidgets(
  context: Context,
  appWidgetManager: AppWidgetManager,
  appWidgetIds: IntArray,
  layoutId: Int,
) {
  val launchIntent = HomeWidgetLaunchIntent.getActivity(
    context,
    MainActivity::class.java,
  )
  appWidgetIds.forEach { widgetId ->
    val views = RemoteViews(context.packageName, layoutId).apply {
      setOnClickPendingIntent(R.id.food_image, launchIntent)
    }
    appWidgetManager.updateAppWidget(widgetId, views)
  }
}
