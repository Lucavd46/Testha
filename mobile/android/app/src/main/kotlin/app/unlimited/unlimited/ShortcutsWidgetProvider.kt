package app.unlimited.unlimited

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * Widget d'écran d'accueil « Raccourcis UNLIMITED » (mode autonomie maximale).
 * Trois grands boutons, sans geste complexe : un appui ouvre directement l'écran.
 * Le widget n'affiche aucune donnée personnelle (rien de lisible sur l'écran d'accueil).
 */
class ShortcutsWidgetProvider : AppWidgetProvider() {
    companion object {
        const val EXTRA_ROUTE = "unlimited_route"

        /** Bouton → écran Flutter (doit rester dans le catalogue de raccourcis côté Dart). */
        val BUTTONS = listOf(
            R.id.widget_day to "/assistant/briefing",
            R.id.widget_planning to "/calendar",
            R.id.widget_copilot to "/assistant",
        )
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) {
            val views = RemoteViews(context.packageName, R.layout.shortcuts_widget)
            BUTTONS.forEachIndexed { index, (viewId, route) ->
                val intent = Intent(context, MainActivity::class.java).apply {
                    action = Intent.ACTION_VIEW
                    putExtra(EXTRA_ROUTE, route)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                }
                val pending = PendingIntent.getActivity(
                    context,
                    id * 10 + index,
                    intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                views.setOnClickPendingIntent(viewId, pending)
            }
            manager.updateAppWidget(id, views)
        }
    }
}
