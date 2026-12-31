package app.unlimited.unlimited

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Build
import android.widget.FrameLayout
import android.widget.TextView
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Activité principale. Reçoit l'écran demandé par un raccourci du widget d'écran d'accueil
 * (extra [ShortcutsWidgetProvider.EXTRA_ROUTE]) et le transmet à Flutter, qui vérifie
 * la valeur (liste blanche) et n'ouvre l'écran qu'une fois la personne connectée.
 */
class MainActivity : FlutterFragmentActivity() {
    // Ne pas exposer les pièces et les trajets dans la vue des tâches récentes.
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 33) {
            setRecentsScreenshotEnabled(false)
        }
    }

    private var pendingRoute: Map<String, String?>? = null
    private var pendingText: String? = null
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pendingRoute = route(intent)
        pendingText = sharedText(intent)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.unlimited/launch").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeRoute" -> {
                        result.success(pendingRoute)
                        pendingRoute = null
                    }
                    "takeText" -> {
                        result.success(pendingText)
                        pendingText = null
                    }
                    // Raccourcis choisis dans l'application : widget et appui long sur l'icône.
                    "setShortcuts" -> {
                        val items = (call.arguments as? List<*>).orEmpty().mapNotNull { Shortcut.from(it as? Map<*, *>) }
                        ShortcutStore.save(this@MainActivity, items)
                        result.success(null)
                    }
                    // Widget « Prochaine étape » : texte déjà choisi par l'application, ou null pour tout effacer.
                    "setNextStep" -> {
                        NextStepStore.save(this@MainActivity, call.arguments as? String)
                        result.success(null)
                    }
                    "nextStepWidgets" -> result.success(NextStepWidgetProvider.ids(this@MainActivity).size)
                    // Android demande lui-même à la personne de confirmer : aucun appui long, aucun glisser.
                    "pinNextStep" -> result.success(pinNextStep())
                    "nextStepTexts" -> result.success(nextStepTexts((call.arguments as? Number)?.toLong()))
                    // Montrées dans un retour de bêta, jamais envoyées sans que la personne coche la case.
                    "appInfo" -> result.success(
                        mapOf(
                            "app" to (packageManager.getPackageInfo(packageName, 0).versionName ?: ""),
                            "android" to Build.VERSION.RELEASE,
                        ),
                    )
                    // Copies laissées par la feuille de partage (dossier du plugin share_plus).
                    "clearShared" -> {
                        File(cacheDir, "share_plus").deleteRecursively()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** Écran demandé, et compte pour lequel le widget l'avait préparé. Lu une seule fois. */
    private fun route(intent: Intent?): Map<String, String?>? {
        val route = intent?.getStringExtra(ShortcutsWidgetProvider.EXTRA_ROUTE) ?: return null
        val account = intent.getStringExtra(NextStepWidgetProvider.EXTRA_ACCOUNT)
        intent.removeExtra(ShortcutsWidgetProvider.EXTRA_ROUTE)
        return mapOf("route" to route, "account" to account)
    }

    private fun pinNextStep(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val manager = AppWidgetManager.getInstance(this)
        return manager.isRequestPinAppWidgetSupported && manager.requestPinAppWidget(ComponentName(this, NextStepWidgetProvider::class.java), null, null)
    }

    /** Versions d'essai seulement : textes du vrai dessin du widget à l'heure donnée, pour les parcours automatiques. */
    private fun nextStepTexts(now: Long?): List<String>? {
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0) return null
        val root = NextStepWidgetProvider.views(this, NextStepStore.load(this), now ?: System.currentTimeMillis(), 0).apply(this, FrameLayout(this))
        return listOf(R.id.next_head, R.id.next_title, R.id.next_more, R.id.next_updated).map { root.findViewById<TextView>(it).text.toString() }
    }

    /** Texte partagé depuis une autre application, lu une seule fois : une activité recréée ne le redonne pas. */
    private fun sharedText(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND || intent.type != "text/plain") return null
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.take(8000)
        intent.removeExtra(Intent.EXTRA_TEXT)
        return text?.ifBlank { null }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        sharedText(intent)?.let { channel?.invokeMethod("text", it) }
        route(intent)?.let { channel?.invokeMethod("route", it) }
    }
}
