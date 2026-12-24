package online.raghudarshan.safenest

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity, not FlutterActivity: local_auth (the app lock's
// fingerprint / face unlock) shows androidx BiometricPrompt, which needs a
// FragmentActivity host and fails with "no_fragment_activity" otherwise.
class MainActivity : FlutterFragmentActivity() {
    // A safenest://connect link that opened the app (the button on the
    // /connect page the phone's camera opens from the computer's QR code).
    //
    // This class only CARRIES the link to Dart, as text. What happens next is
    // decided in lib/pair_link.dart: the link opens a screen and nothing more.
    // It never connects by itself.
    private var pairLinks: MethodChannel? = null
    private var launchLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Only a fresh opening counts. An activity rebuilt after the system
        // stopped it, or reopened from Recents, is handed the OLD intent
        // again, and its code was used or expired long ago.
        val replayed = savedInstanceState != null ||
            (intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (!replayed) launchLink = linkIn(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = linkIn(intent) ?: return
        val channel = pairLinks
        if (channel == null) launchLink = link else channel.invokeMethod("onLink", link)
    }

    /// The link in this intent, when it is one of ours. Anything else is null.
    private fun linkIn(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val data = intent.data ?: return null
        if (data.scheme != "safenest" || data.host != "connect") return null
        return data.toString()
    }

    // FLAG_SECURE while a screen showing secrets (the vault) is open: keeps the
    // passwords out of screenshots, screen recordings, casting, and the
    // thumbnail Recents captures on the way out. Driven from Dart by
    // lib/secure_screen.dart; every other screen stays capturable.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "safenest/secure_screen")
            .setMethodCallHandler { call, result ->
                if (call.method == "set") {
                    val on = call.arguments as? Boolean ?: false
                    runOnUiThread {
                        if (on) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }

        pairLinks = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "safenest/pair_link").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "initial") {
                    // Handed over once: asking again must not replay it.
                    result.success(launchLink)
                    launchLink = null
                } else {
                    result.notImplemented()
                }
            }
        }
    }
}
