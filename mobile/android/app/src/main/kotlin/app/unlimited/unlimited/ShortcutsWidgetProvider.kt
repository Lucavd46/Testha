package app.unlimited.unlimited

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.view.View
import android.widget.RemoteViews

/**
 * Widget d'écran d'accueil « Raccourcis UNLIMITED » (mode autonomie maximale).
 * Jusqu'à trois grands boutons, sans geste complexe : un appui ouvre directement l'écran.
 * Ce sont les trois premiers raccourcis choisis dans l'application (Profil → Affichage → Mode autonomie).
 * Le widget n'affiche aucune donnée personnelle, seulement des noms d'écrans.
 */
class ShortcutsWidgetProvider : AppWidgetProvider() {
    companion object {
        const val EXTRA_ROUTE = "unlimited_route"
        private val BUTTONS = listOf(R.id.widget_first, R.id.widget_second, R.id.widget_third)

        /** Avant la première ouverture de l'application (doit rester dans le catalogue côté Dart). */
        private fun defaults(context: Context) = listOf(
            Shortcut("day", context.getString(R.string.widget_day), "/assistant/briefing"),
            Shortcut("planning", context.getString(R.string.widget_planning), "/calendar"),
            Shortcut("copilot", context.getString(R.string.widget_copilot), "/assistant"),
        )

        fun render(context: Context, manager: AppWidgetManager, ids: IntArray, chosen: List<Shortcut>?) {
            val items = (chosen ?: defaults(context)).take(BUTTONS.size)
            for (id in ids) {
                val views = RemoteViews(context.packageName, R.layout.shortcuts_widget)
                BUTTONS.forEachIndexed { index, viewId ->
                    val item = items.getOrNull(index)
                    views.setViewVisibility(viewId, if (item == null) View.GONE else View.VISIBLE)
                    if (item == null) return@forEachIndexed
                    views.setTextViewText(viewId, item.label)
                    views.setContentDescription(viewId, context.getString(R.string.widget_open, item.label))
                    val pending = PendingIntent.getActivity(
                        context,
                        id * 10 + index,
                        item.intent(context),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    )
                    views.setOnClickPendingIntent(viewId, pending)
                }
                manager.updateAppWidget(id, views)
            }
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        render(context, manager, ids, ShortcutStore.load(context))
    }
}
