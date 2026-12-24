package my.cukup.cukup

import android.app.AlarmManager
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import java.io.File
import java.util.Calendar
import java.util.TimeZone

/**
 * "Ask right after I pay": opens the Confirm screen over whatever app is in front as soon as a payment is detected,
 * brings it back 10 minutes after Later, and sends one evening reminder for anything still unanswered.
 * Android lets an app open a screen on its own only when "Display over other apps" is allowed for it.
 */
object PaymentForce {
    const val EXTRA_FORCED = "confirm_forced"
    const val LIST = "@list" // opens Home, where the unanswered payments wait
    const val ACTION_RECHECK = "my.cukup.cukup.DETECTED_RECHECK"
    const val ACTION_EVENING = "my.cukup.cukup.DETECTED_EVENING"
    private const val EVENING_CHANNEL = "detected_evening"
    private const val EVENING_ID = 6990
    private const val LATER_MS = 10 * 60 * 1000L
    private const val EVENING_HOUR = 21
    private const val WAITING = "waiting" // detections that arrived while the phone was locked
    private const val LATERS = "later" // "id:time" of every Later still running
    private const val NUDGE_BASE = 50 // Flutter's "Anything to log today?" is this plus the weekday, Monday 1 to Sunday 7 (lib/data/notifications.dart)
    private val comebacks = HashSet<String>() // detections already brought back once after being covered
    private val shown = HashSet<String>() // detections whose card really came up
    const val OPEN_DELAY_MS = 6_000L // lets TNG or the bank app show its confirmation page first
    private const val COMEBACK_MS = 3_000L
    private const val PROOF_MS = 8_000L // a card that has not shown itself by then was blocked
    private val main = android.os.Handler(android.os.Looper.getMainLooper())

    // Lists kept on disk, so a restart or Android closing the app does not lose them.
    private fun prefs(c: Context) = c.getSharedPreferences("cukup_force", Context.MODE_PRIVATE)
    private fun list(c: Context, key: String): List<String> = (prefs(c).getString(key, "") ?: "").split(',').filter { it.isNotEmpty() }
    private fun save(c: Context, key: String, l: List<String>) = prefs(c).edit().putString(key, l.joinToString(",")).apply()

    /** The card will open by itself for new payments, so the banner can stay quiet. */
    fun willOpen(c: Context): Boolean = DetectCtx.load(c).forced && canOverlay(c)

    fun canOverlay(c: Context): Boolean = Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(c)

    private fun locked(c: Context): Boolean = try {
        (c.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).isKeyguardLocked
    } catch (e: Exception) {
        false
    }

    /** Saved or deleted on the banner, or in the app. */
    fun answered(c: Context, id: String): Boolean = PaymentInbox.isAnswered(c, id) || id in DetectCtx.load(c).done

    /** A new payment (after [OPEN_DELAY_MS]), its Later ran out, or it was covered: open the Confirm screen. */
    fun ask(c: Context, id: String, delayMs: Long = 0L) {
        if (delayMs > 0) {
            val app = c.applicationContext
            main.postDelayed({ ask(app, id) }, delayMs)
            return
        }
        if (!DetectCtx.load(c).forced || !canOverlay(c) || answered(c, id)) return
        if (locked(c)) {
            synchronized(this) { save(c, WAITING, (list(c, WAITING) - id) + id) }
            return
        }
        open(c, listOf(id))
    }

    /** The phone was unlocked: ask about every payment that arrived while it was locked. Flutter shows one card after another, or a list for three or more. */
    fun unlocked(c: Context) {
        val ids = synchronized(this) { list(c, WAITING).also { if (it.isNotEmpty()) save(c, WAITING, emptyList()) } }.filter { !answered(c, it) }
        if (ids.isNotEmpty() && willOpen(c)) open(c, ids)
    }

    /** Flutter: the card (or the list) is on the screen, so the banner has done its job. */
    fun shown(c: Context, id: String) {
        synchronized(shown) { shown.add(id) }
        PaymentPrompt.cancel(c, id)
    }

    fun isShown(id: String): Boolean = synchronized(shown) { id in shown }

    /** The Confirm screen was pushed into the background right after opening: bring it back once. */
    fun covered(c: Context, id: String) {
        synchronized(comebacks) { if (!comebacks.add(id)) return }
        synchronized(shown) { shown.remove(id) } // it has to prove itself again, or the banner takes over
        ask(c, id, COMEBACK_MS)
    }

    private fun open(c: Context, ids: List<String>) {
        val app = c.applicationContext
        try {
            c.startActivity(
                Intent(c, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    .putExtra(PaymentPrompt.EXTRA_CONFIRM, ids.joinToString(","))
                    .putExtra(EXTRA_FORCED, true),
            )
        } catch (e: Exception) {
            // Android refused: the banner below asks instead
        }
        // Android does not say when it blocks a screen from opening. No sign of the card: drop the banner down properly.
        main.postDelayed({
            if (!locked(app)) {
                val recent = PaymentInbox.recent(app)
                for (id in ids) if (!isShown(id) && !answered(app, id)) recent.firstOrNull { it.id == id }?.let { PaymentPrompt.show(app, it, quiet = false, loud = true) }
            }
        }, PROOF_MS)
    }

    private fun alarms(c: Context) = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    private fun broadcast(c: Context, action: String, code: Int, id: String? = null): PendingIntent {
        val i = Intent(c, PaymentRecheck::class.java).setAction(action)
        if (id != null) i.putExtra("id", id)
        return PendingIntent.getBroadcast(c, code, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    /** Later: ask again in about 10 minutes. Inexact, so no exact-alarm permission is needed. */
    fun later(c: Context, id: String) {
        val at = System.currentTimeMillis() + LATER_MS
        synchronized(this) { save(c, LATERS, list(c, LATERS).filter { !it.startsWith("$id:") } + "$id:$at") }
        alarm(c, id, at)
    }

    private fun alarm(c: Context, id: String, at: Long) {
        try {
            alarms(c).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, broadcast(c, ACTION_RECHECK, PaymentPrompt.notifId(id), id))
        } catch (e: Exception) {
            // no alarm: it still waits on Home and in the evening check
        }
    }

    /** Later ran out. */
    fun laterDue(c: Context, id: String) {
        synchronized(this) { save(c, LATERS, list(c, LATERS).filter { !it.startsWith("$id:") }) }
        synchronized(shown) { shown.remove(id) } // that was the first time: if Android blocks it now, the banner takes over
        ask(c, id)
    }

    /** The listener (re)started, for example after the phone did: set every running Later again. One that ran out meanwhile comes in 15 seconds. */
    fun restore(c: Context) {
        val left = synchronized(this) { list(c, LATERS).filter { !answered(c, it.substringBefore(':')) }.also { save(c, LATERS, it) } }
        for (e in left) alarm(c, e.substringBefore(':'), maxOf(e.substringAfter(':').toLongOrNull() ?: 0L, System.currentTimeMillis() + 15_000))
    }

    private fun kl(): Calendar = Calendar.getInstance(TimeZone.getTimeZone("Asia/Kuala_Lumpur"))

    /** Sets (or clears) tonight's 9 pm check. Called when the listener starts, when the app opens, and after each check. */
    fun scheduleEvening(c: Context) {
        val pi = broadcast(c, ACTION_EVENING, EVENING_ID)
        try {
            if (!DetectCtx.load(c).evening) {
                alarms(c).cancel(pi)
                return
            }
            val at = kl().apply {
                set(Calendar.HOUR_OF_DAY, EVENING_HOUR); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
                if (timeInMillis <= System.currentTimeMillis() + 60_000) add(Calendar.DAY_OF_MONTH, 1)
            }
            alarms(c).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.timeInMillis, pi)
        } catch (e: Exception) {
            // no alarm this time
        }
    }

    /** 9 pm: one notification if any payment since 9 pm yesterday is still unanswered. */
    fun evening(c: Context) {
        try {
            val ctx = DetectCtx.load(c)
            if (!ctx.evening) return
            val f = File(c.filesDir, "detected.jsonl")
            val lines = if (f.exists()) f.readLines() else emptyList()
            val from = kl().apply { set(Calendar.HOUR_OF_DAY, EVENING_HOUR); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0) }.timeInMillis - 24 * 3600 * 1000L
            val n = PaymentDetect.unansweredBetween(lines, ctx.done, from, System.currentTimeMillis() + 1)
            if (n > 0) {
                notifyEvening(c, n)
                skipNudge(c)
            }
        } catch (e: Exception) {
            // skip tonight
        } finally {
            scheduleEvening(c)
        }
    }

    /** One reminder an evening is enough: when this check has something to say, tonight's "Anything to log today?" stays away. */
    private fun skipNudge(c: Context) {
        try {
            val nudge = NUDGE_BASE + PaymentDetect.isoWeekday(kl().get(Calendar.DAY_OF_WEEK))
            (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(nudge)
            val i = Intent().setClassName(c, "com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver")
            PendingIntent.getBroadcast(c, nudge, i, PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)?.let { alarms(c).cancel(it) }
        } catch (e: Exception) {
            // both reminders come tonight
        }
    }

    private fun notifyEvening(c: Context, n: Int) {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.createNotificationChannel(NotificationChannel(EVENING_CHANNEL, "Evening check", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "At 9 pm, if any of today's payments are not saved yet"
        })
        val open = PendingIntent.getActivity(
            c, EVENING_ID,
            Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP).putExtra(PaymentPrompt.EXTRA_CONFIRM, LIST),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val title = if (n == 1) "1 payment not saved yet" else "$n payments not saved yet"
        val b = Notification.Builder(c, EVENING_CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_cukup)
            .setContentTitle(title)
            .setContentText("Tap to save or delete them before you forget.")
            .setContentIntent(open)
            .setAutoCancel(true)
        try {
            nm.notify(EVENING_ID, b.build())
        } catch (e: SecurityException) {
            // notifications are off for Cukup
        }
    }
}

/** Later ran out, or it is 9 pm. */
class PaymentRecheck : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        when (i.action) {
            PaymentForce.ACTION_RECHECK -> i.getStringExtra("id")?.let { PaymentForce.laterDue(c, it) }
            PaymentForce.ACTION_EVENING -> PaymentForce.evening(c)
            ScreenshotWatch.ACTION_NOT_THIS -> ScreenshotWatch.dismiss(c, i.getStringExtra(ScreenshotWatch.EXTRA_SHOT))
        }
    }
}
