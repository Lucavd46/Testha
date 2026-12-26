package app.unlimited.unlimited

import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Activité principale. Reçoit l'écran demandé par un raccourci du widget d'écran d'accueil
 * (extra [ShortcutsWidgetProvider.EXTRA_ROUTE]) et le transmet à Flutter, qui vérifie
 * la valeur (liste blanche) et n'ouvre l'écran qu'une fois la personne connectée.
 */
class MainActivity : FlutterActivity() {
    private var pendingRoute: String? = null
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pendingRoute = intent?.getStringExtra(ShortcutsWidgetProvider.EXTRA_ROUTE)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.unlimited/launch").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeRoute" -> {
                        result.success(pendingRoute)
                        pendingRoute = null
                    }
                    // Raccourcis choisis dans l'application : widget et appui long sur l'icône.
                    "setShortcuts" -> {
                        val items = (call.arguments as? List<*>).orEmpty().mapNotNull { Shortcut.from(it as? Map<*, *>) }
                        ShortcutStore.save(this@MainActivity, items)
                        result.success(null)
                    }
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

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val route = intent.getStringExtra(ShortcutsWidgetProvider.EXTRA_ROUTE) ?: return
        channel?.invokeMethod("route", route)
    }
}
