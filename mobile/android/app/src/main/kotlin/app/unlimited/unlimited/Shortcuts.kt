package app.unlimited.unlimited

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

/** Un raccourci du catalogue de l'application : nom affiché et écran Flutter. Aucune donnée personnelle. */
data class Shortcut(val id: String, val label: String, val route: String) {
    /** L'écran demandé est revérifié côté Flutter (liste blanche) avant toute ouverture. */
    fun intent(context: Context): Intent = Intent(context, MainActivity::class.java).apply {
        action = Intent.ACTION_VIEW
        putExtra(ShortcutsWidgetProvider.EXTRA_ROUTE, route)
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
    }

    companion object {
        fun from(map: Map<*, *>?): Shortcut? {
            val id = map?.get("id") as? String ?: return null
            val label = map["label"] as? String ?: return null
            val route = map["route"] as? String ?: return null
            return Shortcut(id, label, route)
        }
    }
}

/** Raccourcis choisis par la personne, partagés avec le widget et l'appui long sur l'icône. */
object ShortcutStore {
    private const val PREFS = "unlimited_shortcuts"
    private const val KEY = "items"

    /** Liste enregistrée, ou null tant que l'application n'a rien transmis (widget dans son état d'origine). */
    fun load(context: Context): List<Shortcut>? {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null) ?: return null
        return try {
            val array = JSONArray(raw)
            (0 until array.length()).map { i ->
                val o = array.getJSONObject(i)
                Shortcut(o.getString("id"), o.getString("label"), o.getString("route"))
            }.ifEmpty { null }
        } catch (_: org.json.JSONException) {
            null
        }
    }

    fun save(context: Context, items: List<Shortcut>) {
        if (items.isEmpty() || items == load(context)) return
        val array = JSONArray()
        items.forEach { array.put(JSONObject().put("id", it.id).put("label", it.label).put("route", it.route)) }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, array.toString()).apply()

        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(ComponentName(context, ShortcutsWidgetProvider::class.java))
        ShortcutsWidgetProvider.render(context, manager, ids, items)
        publishToLauncher(context, items)
    }

    /** Appui long sur l'icône de l'application (Android 7.1 et plus). */
    private fun publishToLauncher(context: Context, items: List<Shortcut>) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N_MR1) return
        val launcher = context.getSystemService(ShortcutManager::class.java) ?: return
        val infos = items.take(minOf(4, launcher.maxShortcutCountPerActivity)).mapIndexed { rank, s ->
            ShortcutInfo.Builder(context, s.id)
                .setShortLabel(s.label)
                .setLongLabel(s.label)
                .setIcon(Icon.createWithResource(context, R.mipmap.ic_launcher))
                .setIntent(s.intent(context))
                .setRank(rank)
                .build()
        }
        // Un raccourci épinglé puis retiré du choix reste utilisable : le système le garde.
        launcher.dynamicShortcuts = infos
    }
}
