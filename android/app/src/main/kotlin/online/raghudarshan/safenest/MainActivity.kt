package online.raghudarshan.safenest

import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity, not FlutterActivity: local_auth (the app lock's
// fingerprint / face unlock) shows androidx BiometricPrompt, which needs a
// FragmentActivity host and fails with "no_fragment_activity" otherwise.
class MainActivity : FlutterFragmentActivity() {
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
    }
}
