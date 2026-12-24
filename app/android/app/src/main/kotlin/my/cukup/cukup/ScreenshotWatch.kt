package my.cukup.cukup

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions

/**
 * "Notice payment screenshots": when you take a screenshot of an order or payment page, a banner offers to log it. It lives
 * inside the payment listener, so nothing extra runs in the background. The screenshot is read on this phone; its text
 * goes to your server only after Check and save. Off until you turn it on, and it needs access to your photos.
 */
object ScreenshotWatch {
    const val EXTRA_SHOT = "screenshot_uri"
    const val ACTION_NOT_THIS = "my.cukup.cukup.SCREENSHOT_NOT_THIS"
    private const val CHANNEL = "payment_screenshots"
    private const val SETTLE_MS = 1_200L // the file is written in steps
    private const val FRESH_S = 60L
    private const val GONE_AFTER_MS = 30 * 60 * 1000L
    private val main = Handler(Looper.getMainLooper())
    private var observer: ContentObserver? = null

    /** "all", "some" (only photos you picked, which never includes a new screenshot) or "none". */
    fun access(c: Context): String {
        fun has(p: String) = c.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED
        return when {
            Build.VERSION.SDK_INT < 33 -> if (has(Manifest.permission.READ_EXTERNAL_STORAGE)) "all" else "none"
            has(Manifest.permission.READ_MEDIA_IMAGES) -> "all"
            Build.VERSION.SDK_INT >= 34 && has(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) -> "some"
            else -> "none"
        }
    }

    fun wanted(): Array<String> = when {
        Build.VERSION.SDK_INT >= 34 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
        Build.VERSION.SDK_INT >= 33 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES)
        else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
    }

    @Synchronized
    fun start(c: Context) {
        if (observer != null || Build.VERSION.SDK_INT < 29) return
        val app = c.applicationContext
        val look = Runnable { Thread { try { newest(app) } catch (e: Exception) { /* this one is missed: it can still be shared to Cukup */ } }.start() }
        val o = object : ContentObserver(main) {
            override fun onChange(selfChange: Boolean) {
                main.removeCallbacks(look)
                main.postDelayed(look, SETTLE_MS)
            }
        }
        try {
            app.contentResolver.registerContentObserver(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, true, o)
            observer = o
        } catch (e: Exception) {
            // no banner for screenshots
        }
    }

    @Synchronized
    fun stop(c: Context) {
        observer?.let { try { c.applicationContext.contentResolver.unregisterContentObserver(it) } catch (e: Exception) {} }
        observer = null
    }

    /** The screenshot taken just now, if there is one that was not looked at yet. */
    private fun newest(c: Context) {
        if (MainActivity.visible || !DetectCtx.load(c).shots || access(c) != "all") return // Cukup's own screens are not purchases
        val prefs = c.getSharedPreferences("cukup_shots", Context.MODE_PRIVATE)
        var id = -1L
        c.contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            arrayOf(MediaStore.Images.Media._ID),
            "${MediaStore.Images.Media.RELATIVE_PATH} LIKE ? AND ${MediaStore.Images.Media.DATE_ADDED} >= ?",
            arrayOf("%Screenshots%", "${System.currentTimeMillis() / 1000 - FRESH_S}"),
            "${MediaStore.Images.Media._ID} DESC",
        )?.use { if (it.moveToFirst()) id = it.getLong(0) }
        synchronized(this) {
            if (id < 0 || id <= prefs.getLong("last", -1L)) return
            prefs.edit().putLong("last", id).apply()
        }
        val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
        val reader = TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build()) // reads Latin letters as well
        reader.process(InputImage.fromFilePath(c, uri))
            .addOnSuccessListener { text ->
                val pieces = text.textBlocks.flatMap { it.lines }.mapNotNull { l -> l.boundingBox?.let { ScreenshotRules.Piece(l.text, it.left, it.top, it.bottom) } }
                val found = ScreenshotRules.read(ScreenshotRules.rows(pieces))
                if (found != null && !ScreenshotRules.alreadyNoticed(PaymentInbox.recent(c), found.cents, System.currentTimeMillis())) show(c, id, uri, found)
            }
            .addOnCompleteListener { reader.close() }
    }

    private fun notifId(id: Long) = 2_000_000 + (id % 500_000).toInt()

    private fun show(c: Context, id: Long, uri: Uri, found: ScreenshotRules.Found) {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Payment screenshots", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Pops up when a screenshot you took looks like something you paid for"
        })
        val code = notifId(id)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val open = PendingIntent.getActivity(
            c, code,
            Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP).putExtra(EXTRA_SHOT, uri.toString()),
            flags,
        )
        val no = PendingIntent.getBroadcast(c, code, Intent(c, PaymentRecheck::class.java).setAction(ACTION_NOT_THIS).putExtra(EXTRA_SHOT, uri.toString()), flags)
        val b = Notification.Builder(c, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_cukup)
            .setContentTitle(if (found.label == null) "Log this purchase?" else "Log this? ${found.label}")
            .setContentText("Cukup fills it in from your screenshot. You check it.")
            .setContentIntent(open)
            .setAutoCancel(true)
            .setTimeoutAfter(GONE_AFTER_MS)
            .setCategory(Notification.CATEGORY_STATUS)
            .addAction(Notification.Action.Builder(null, "Check and save", open).build())
            .addAction(Notification.Action.Builder(null, "Not this", no).build())
        try {
            nm.notify(code, b.build())
        } catch (e: SecurityException) {
            // notifications are off for Cukup
        }
    }

    /** The banner was answered. */
    fun dismiss(c: Context, uri: String?) {
        val id = uri?.substringAfterLast('/')?.toLongOrNull() ?: return
        (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notifId(id))
    }
}
