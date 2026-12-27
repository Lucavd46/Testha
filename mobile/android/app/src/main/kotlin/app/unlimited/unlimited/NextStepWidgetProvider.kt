package app.unlimited.unlimited

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.text.format.DateUtils
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/** Une étape gardée pour le widget. [title] et [location] sont absents en affichage discret : ils ne sont alors jamais écrits ici. */
data class NextStep(val title: String?, val location: String?, val start: Long, val end: Long, val depart: Long?, val route: String)

/** Ce que l'application a transmis en dernier. Effacé à la déconnexion. */
data class NextSteps(val account: String, val at: Long, val items: List<NextStep>)

object NextStepStore {
    private const val PREFS = "unlimited_next_step"
    private const val KEY = "steps"

    fun load(context: Context): NextSteps? {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null) ?: return null
        return try {
            parse(raw)
        } catch (_: JSONException) {
            null
        }
    }

    private fun parse(raw: String): NextSteps {
        val o = JSONObject(raw)
        val items = o.getJSONArray("items")
        return NextSteps(
            o.getString("account"),
            o.getLong("at"),
            (0 until items.length()).map { i ->
                val s = items.getJSONObject(i)
                NextStep(
                    s.optString("title").ifEmpty { null },
                    s.optString("location").ifEmpty { null },
                    s.getLong("start"),
                    s.getLong("end"),
                    if (s.has("depart")) s.getLong("depart") else null,
                    s.getString("route"),
                )
            },
        )
    }

    /** [raw] : JSON préparé par l'application. null efface tout. Écrit avant de redessiner : l'ancien contenu ne revient pas après un redémarrage. */
    fun save(context: Context, raw: String?) {
        val edit = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
        if (raw == null) edit.clear() else edit.putString(KEY, raw)
        edit.commit()
        NextStepWidgetProvider.refresh(context)
    }
}

/**
 * Widget « Prochaine étape ». Aucune requête réseau : il montre ce que l'application a transmis, avec l'heure de cette mise à jour.
 * Les heures sont calculées au moment du dessin, dans le fuseau du téléphone.
 */
class NextStepWidgetProvider : AppWidgetProvider() {
    companion object {
        const val EXTRA_ACCOUNT = "unlimited_account"
        private const val ACTION_TICK = "app.unlimited.unlimited.NEXT_STEP_TICK"
        /** Au-delà, l'affichage serait trompeur : on demande d'ouvrir l'application. */
        private const val TOO_OLD = 7 * DateUtils.DAY_IN_MILLIS

        fun ids(context: Context): IntArray =
            AppWidgetManager.getInstance(context).getAppWidgetIds(ComponentName(context, NextStepWidgetProvider::class.java))

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = ids(context)
            if (ids.isEmpty()) return
            val now = System.currentTimeMillis()
            val steps = NextStepStore.load(context)
            for (id in ids) manager.updateAppWidget(id, views(context, steps, now, id))
            schedule(context, steps, now)
        }

        private fun current(steps: NextSteps?, now: Long): NextStep? = steps?.items?.firstOrNull { it.end > now }

        private fun clock(time: Long): String {
            val c = Calendar.getInstance().apply { timeInMillis = time }
            return "%d h %02d".format(c.get(Calendar.HOUR_OF_DAY), c.get(Calendar.MINUTE))
        }

        private fun midnight(now: Long, days: Int): Long = Calendar.getInstance().apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            add(Calendar.DAY_OF_MONTH, days)
        }.timeInMillis

        /** En français comme le reste du cadre, même si le téléphone est dans une autre langue. */
        private fun format(pattern: String, time: Long): String = SimpleDateFormat(pattern, Locale.FRENCH).format(Date(time))

        private fun day(context: Context, time: Long, now: Long): String = when {
            time < midnight(now, 0) || time >= midnight(now, 7) -> format("d MMM", time)
            time < midnight(now, 1) -> context.getString(R.string.next_today)
            time < midnight(now, 2) -> context.getString(R.string.next_tomorrow)
            else -> format("EEEE", time).replaceFirstChar { it.uppercase() }
        }

        /** Le même dessin pour l'écran d'accueil et pour les essais. */
        fun views(context: Context, steps: NextSteps?, now: Long, id: Int): RemoteViews {
            val usable = steps?.takeIf { now - it.at < TOO_OLD }
            val step = current(usable, now)
            val head: String
            val lines: List<String?>
            if (usable == null) {
                head = context.getString(R.string.next_label)
                lines = listOf(context.getString(R.string.next_open_app), null)
            } else if (step == null) {
                head = context.getString(R.string.next_nothing)
                lines = listOf(null, null)
            } else {
                head = if (step.start <= now) context.getString(R.string.next_until, clock(step.end)) else context.getString(R.string.next_at, day(context, step.start, now), clock(step.start))
                val depart = step.depart?.takeIf { it > now }?.let { context.getString(R.string.next_leave, clock(it)) }
                lines = listOf(step.title ?: context.getString(R.string.next_label), listOfNotNull(depart, step.location).joinToString(" · ").ifEmpty { null })
            }
            val updated = usable?.let {
                if (it.at >= midnight(now, 0)) context.getString(R.string.next_updated, clock(it.at)) else context.getString(R.string.next_updated_old, day(context, it.at, now).lowercase(), clock(it.at))
            }
            val texts = listOf(R.id.next_head to head, R.id.next_title to lines[0], R.id.next_more to lines[1], R.id.next_updated to updated)
            return RemoteViews(context.packageName, R.layout.next_step_widget).apply {
                for ((view, text) in texts) {
                    setTextViewText(view, text ?: "")
                    setViewVisibility(view, if (text == null) View.GONE else View.VISIBLE)
                }
                setContentDescription(R.id.next_root, context.getString(R.string.widget_open, texts.mapNotNull { it.second }.joinToString(". ")))
                setOnClickPendingIntent(R.id.next_root, open(context, step?.route, usable?.account, id))
            }
        }

        /** Le compte est transmis avec l'écran : l'application refuse d'ouvrir le plan d'un autre compte. */
        private fun open(context: Context, route: String?, account: String?, id: Int): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                putExtra(ShortcutsWidgetProvider.EXTRA_ROUTE, route ?: "/calendar")
                if (account != null) putExtra(EXTRA_ACCOUNT, account)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            return PendingIntent.getActivity(context, id * 10 + 9, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }

        private fun tick(context: Context): PendingIntent = PendingIntent.getBroadcast(
            context, 0, Intent(context, NextStepWidgetProvider::class.java).setAction(ACTION_TICK), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        /** Prochain changement de texte : début, départ ou fin de l'étape, ou minuit. Alarme inexacte, qui n'allume pas le téléphone. */
        private fun schedule(context: Context, steps: NextSteps?, now: Long) {
            val alarms = context.getSystemService(AlarmManager::class.java) ?: return
            if (steps == null) return alarms.cancel(tick(context))
            val step = current(steps, now)
            val next = listOfNotNull(step?.start, step?.depart, step?.end, midnight(now, 1)).filter { it > now }.min()
            alarms.set(AlarmManager.RTC, next, tick(context))
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = refresh(context)

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_TICK, Intent.ACTION_TIMEZONE_CHANGED, Intent.ACTION_TIME_CHANGED, Intent.ACTION_LOCALE_CHANGED -> refresh(context)
        }
    }

    override fun onDisabled(context: Context) {
        context.getSystemService(AlarmManager::class.java)?.cancel(tick(context))
    }
}
