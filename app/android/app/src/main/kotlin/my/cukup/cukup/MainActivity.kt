package my.cukup.cukup

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Receives a screenshot from the Android share sheet and hands its path to Flutter. */
class MainActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null
    private var pending: String? = null
    private var pendingConfirm: String? = null // a detected payment whose banner was tapped

    companion object {
        @Volatile
        var visible = false // Cukup is on the screen: a screenshot taken now is of Cukup itself
    }

    override fun onResume() {
        super.onResume()
        visible = true
    }

    override fun onPause() {
        visible = false
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cukup/share")
        ch.setMethodCallHandler { call, result ->
            if (call.method == "take") {
                result.success(pending)
                pending = null
            } else if (call.method == "install") {
                result.success(installApk(call.arguments as String))
            } else if (call.method == "detectAccess") {
                result.success(androidx.core.app.NotificationManagerCompat.getEnabledListenerPackages(this).contains(packageName))
            } else if (call.method == "detectSettings") {
                result.success(open(Intent(android.provider.Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)))
            } else if (call.method == "appInfo") {
                result.success(open(Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))))
            } else if (call.method == "takeConfirm") {
                result.success(pendingConfirm)
                pendingConfirm = null
            } else if (call.method == "photoAccess") {
                result.success(ScreenshotWatch.access(this))
            } else if (call.method == "askPhotos") {
                requestPermissions(ScreenshotWatch.wanted(), 4107)
                result.success(true)
            } else if (call.method == "canOverlay") {
                result.success(PaymentForce.canOverlay(this))
            } else if (call.method == "overlaySettings") {
                result.success(open(Intent(android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))))
            } else if (call.method == "later") {
                PaymentForce.later(this, call.arguments as String)
                result.success(true)
            } else if (call.method == "shown") {
                PaymentForce.shown(this, call.arguments as String)
                result.success(true)
            } else if (call.method == "health") {
                result.success(Health.read(this))
            } else if (call.method == "covered") {
                PaymentForce.covered(this, call.arguments as String)
                result.success(true)
            } else if (call.method == "leave") {
                moveTaskToBack(true) // back to the app that was open before the Confirm screen
                result.success(true)
            } else if (call.method == "evening") {
                PaymentForce.scheduleEvening(this)
                result.success(true)
            } else if (call.method == "detectCancel") {
                PaymentInbox.markAnswered(this, call.arguments as String)
                PaymentPrompt.cancel(this, call.arguments as String)
                result.success(true)
            } else {
                result.notImplemented()
            }
        }
        channel = ch
        pending = copyShared(intent)
        pendingConfirm = takeConfirmExtra(intent)
    }

    private fun takeConfirmExtra(i: Intent?): String? {
        val id = i?.getStringExtra(PaymentPrompt.EXTRA_CONFIRM) ?: return null
        val forced = i.getBooleanExtra(PaymentForce.EXTRA_FORCED, false)
        i.removeExtra(PaymentPrompt.EXTRA_CONFIRM) // so a rotation or restart does not open it twice
        i.removeExtra(PaymentForce.EXTRA_FORCED)
        return if (forced) "!$id" else id // "!" tells Flutter it opened on its own, so it must be answered
    }

    private fun open(i: Intent): Boolean = try {
        startActivity(i)
        true
    } catch (e: Exception) {
        false
    }

    /** Opens the system installer for a downloaded update. Returns "ok", "needs_permission" or "error". */
    private fun installApk(path: String): String {
        return try {
            if (!packageManager.canRequestPackageInstalls()) {
                // First time only: Android asks the user to allow installs from Cukup.
                startActivity(Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                return "needs_permission"
            }
            val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.updates", File(path))
            val i = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(i)
            "ok"
        } catch (e: Exception) {
            "error"
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val confirm = takeConfirmExtra(intent)
        if (confirm != null) {
            // two cards asked for before Flutter picked up the first: keep both
            val before = pendingConfirm
            pendingConfirm = if (before != null && before.startsWith("!") && confirm.startsWith("!")) "$before,${confirm.substring(1)}" else confirm
            channel?.invokeMethod("confirm", null)
        }
        val path = copyShared(intent)
        if (path != null) {
            pending = path
            channel?.invokeMethod("shared", null)
        }
    }

    @Suppress("DEPRECATION")
    private fun copyShared(i: Intent?): String? {
        // the banner for a screenshot: only ever an image from the phone's own gallery
        val shot = i?.getStringExtra(ScreenshotWatch.EXTRA_SHOT)?.takeIf { it.startsWith("content://media/") }
        if (shot != null) {
            i.removeExtra(ScreenshotWatch.EXTRA_SHOT)
            ScreenshotWatch.dismiss(this, shot)
        } else if (i == null || i.action != Intent.ACTION_SEND) {
            return null
        }
        val uri = shot?.let { Uri.parse(it) } ?: i.getParcelableExtra<Uri>(Intent.EXTRA_STREAM) ?: return null
        return try {
            val out = File(cacheDir, "shared-${System.currentTimeMillis()}.img")
            contentResolver.openInputStream(uri)?.use { input -> out.outputStream().use { input.copyTo(it) } } ?: return null
            i.action = Intent.ACTION_MAIN // so a rotation or restart does not import it twice
            out.absolutePath
        } catch (e: Exception) {
            null
        }
    }
}
