package my.cukup.cukup

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONObject
import java.io.File
import java.util.Locale

/**
 * Append-only list of what the listener saw, one JSON object per line, in the app's private files folder.
 * Flutter only reads it (lib/data/detected.dart). Kinds:
 *   pay   a payment            skip  ignored, kept for tuning
 *   merge a second app reporting a payment already listed
 *   act   Save / Delete tapped on the banner
 */
object PaymentInbox {
    private const val NAME = "detected.jsonl"
    private const val MAX_BYTES = 300_000L
    private val shown = LinkedHashMap<String, PaymentDetect.Shown>()
    private var loaded = false
    private val recent = ArrayList<PaymentDetect.Seen>()
    private val answered = HashSet<String>()

    private fun file(c: Context) = File(c.filesDir, NAME)

    @Synchronized
    fun append(c: Context, o: JSONObject) {
        val f = file(c)
        f.appendText(o.toString() + "\n")
        if (f.length() > MAX_BYTES) {
            // written next to it and swapped in, so the app never reads half a file
            val t = File(c.filesDir, "$NAME.tmp")
            t.writeText(PaymentDetect.trimLog(f.readLines(), DetectCtx.load(c).done, System.currentTimeMillis()).joinToString("\n") + "\n")
            t.renameTo(f)
        }
    }

    /** True when this exact notification was already handled (see PaymentDetect.isRepeat). */
    @Synchronized
    fun isRepeat(key: String, now: Long, stamp: Long): Boolean {
        val last = shown.remove(key)
        val again = PaymentDetect.isRepeat(last, now, stamp)
        shown[key] = PaymentDetect.Shown(if (again) last!!.at else now, stamp)
        while (shown.size > 40) shown.remove(shown.keys.first())
        return again
    }

    /** After the app process restarts, rebuild what was recently seen from the end of the file. */
    private fun load(c: Context) {
        if (loaded) return
        loaded = true
        try {
            val f = file(c)
            if (!f.exists()) return
            for (line in f.readLines().takeLast(80)) {
                val j = try { JSONObject(line) } catch (e: Exception) { continue }
                when (j.optString("k")) {
                    "pay" -> recent.add(PaymentDetect.Seen(j.optString("id"), j.optLong("t"), j.optString("app"), j.optString("kind"), j.optInt("cents"), j.optString("shop").ifEmpty { null }, j.optString("card").ifEmpty { null }))
                    "act" -> answered.add(j.optString("id"))
                    "merge" -> {
                        val at = recent.indexOfFirst { it.id == j.optString("id") }
                        if (at >= 0) recent[at] = recent[at].let { it.copy(shop = it.shop ?: j.optString("shop").ifEmpty { null }, card = it.card ?: j.optString("card").ifEmpty { null }, merged = it.merged + j.optString("app")) }
                    }
                }
            }
        } catch (e: Exception) {
            // unreadable file: start with an empty memory
        }
    }

    @Synchronized
    fun recent(c: Context): List<PaymentDetect.Seen> {
        load(c)
        return recent.toList()
    }

    @Synchronized
    fun remember(c: Context, s: PaymentDetect.Seen) {
        load(c)
        recent.removeAll { it.id == s.id }
        recent.add(s)
        while (recent.size > 40) recent.removeAt(0)
    }

    @Synchronized
    fun markAnswered(c: Context, id: String) {
        load(c)
        answered.add(id)
    }

    @Synchronized
    fun isAnswered(c: Context, id: String): Boolean {
        load(c)
        return id in answered
    }
}

/**
 * What the banner needs to guess a category and a payment type. Flutter writes detect_ctx.json whenever
 * categories, shop rules or remembered cards change; this side only reads it.
 */
class DetectCtx(
    val cats: Map<Int, String>,
    val rules: Map<String, Int>,
    val cards: Map<String, String>,
    val location: Boolean = false,
    val forced: Boolean = false, // "Ask right after I pay"
    val evening: Boolean = true, // the 9 pm check
    val done: Set<String> = emptySet(), // detections saved or deleted in the app
    val shots: Boolean = false, // "Notice payment screenshots"
) {
    fun categoryFor(shop: String?): String {
        val id = shop?.let { rules[PaymentDetect.shopKey(it)] }
        return id?.let { cats[it] } ?: "Other"
    }

    companion object {
        fun load(c: Context): DetectCtx {
            val cats = HashMap<Int, String>()
            val rules = HashMap<String, Int>()
            val cards = HashMap<String, String>()
            var location = false
            var forced = false
            var evening = true
            val done = HashSet<String>()
            var shots = false
            try {
                val f = File(c.filesDir, "detect_ctx.json")
                if (f.exists()) {
                    val j = JSONObject(f.readText())
                    j.optJSONObject("cats")?.let { o -> for (k in o.keys()) k.toIntOrNull()?.let { cats[it] = o.optString(k) } }
                    j.optJSONObject("rules")?.let { o -> for (k in o.keys()) rules[k] = o.optInt(k) }
                    j.optJSONObject("cards")?.let { o -> for (k in o.keys()) cards[k] = o.optString(k) }
                    location = j.optBoolean("location", false)
                    forced = j.optBoolean("forced", false)
                    evening = j.optBoolean("evening", true)
                    shots = j.optBoolean("shots", false)
                    j.optJSONArray("done")?.let { a -> for (n in 0 until a.length()) done.add(a.optString(n)) }
                }
            } catch (e: Exception) {
                // missing or half-written: guess without it
            }
            return DetectCtx(cats, rules, cards, location, forced, evening, done, shots)
        }
    }
}

/** Reads payment notifications from the wallet and bank apps and offers to save each one. Nothing leaves the phone. */
class PaymentListener : NotificationListenerService() {
    private val unlock = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) = PaymentForce.unlocked(c)
    }
    private var listening = false

    override fun onListenerConnected() {
        super.onListenerConnected()
        try {
            if (!listening) {
                androidx.core.content.ContextCompat.registerReceiver(this, unlock, android.content.IntentFilter(Intent.ACTION_USER_PRESENT), androidx.core.content.ContextCompat.RECEIVER_NOT_EXPORTED)
                listening = true
            }
        } catch (e: Exception) {
            // without it, a payment made while locked waits for the banner or Later
        }
        Health.connected(this, true)
        ScreenshotWatch.start(this)
        PaymentForce.scheduleEvening(this)
        PaymentForce.restore(this) // a restart clears alarms: Later still comes back
    }

    override fun onListenerDisconnected() {
        if (listening) {
            try { unregisterReceiver(unlock) } catch (e: Exception) {}
            listening = false
        }
        Health.connected(this, false)
        ScreenshotWatch.stop(this)
        try {
            if (android.os.Build.VERSION.SDK_INT >= 24) requestRebind(android.content.ComponentName(this, PaymentListener::class.java))
        } catch (e: Exception) {
            // Android reconnects it by itself later
        }
        super.onListenerDisconnected()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        try {
            Health.alive(this)
            if (sbn != null) handle(sbn)
        } catch (e: Exception) {
            // never let a strange notification crash the listener
        }
    }

    private fun label(pkg: String): String = try {
        packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString()
    } catch (e: Exception) {
        ""
    }

    private fun handle(sbn: StatusBarNotification) {
        if (sbn.packageName == packageName) return
        val n = sbn.notification ?: return
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
        val source = PaymentDetect.sourceFor(sbn.packageName, label(sbn.packageName)) ?: return
        val ex = n.extras ?: return
        val title = ex.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim() ?: ""
        val text = (ex.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: ex.getCharSequence(Notification.EXTRA_TEXT))?.toString()?.trim() ?: ""
        if (title.isEmpty() && text.isEmpty()) return
        val now = System.currentTimeMillis()
        if (PaymentInbox.isRepeat(sbn.key + "|" + title + "|" + text, now, n.`when`)) return

        val hit = PaymentDetect.read(source, title, text)
        if (hit == null) {
            // Private messages are never logged. For wallet and bank apps the skipped text helps tune the rules.
            if (source.kind != "sms") {
                PaymentInbox.append(this, JSONObject().apply {
                    put("k", "skip"); put("t", now); put("pkg", sbn.packageName); put("app", source.name); put("kind", source.kind)
                    put("title", PaymentDetect.mask(title, true)); put("text", PaymentDetect.mask(text, true))
                })
            }
            return
        }

        // The same purchase reported by a second app: one payment, not two.
        val earlier = PaymentDetect.mergeTarget(PaymentInbox.recent(this), source.name, source.kind, hit.cents, now)
        if (earlier != null) {
            PaymentInbox.append(this, JSONObject().apply {
                put("k", "merge"); put("id", earlier.id); put("t", now); put("app", source.name)
                hit.shop?.let { put("shop", it) }
                hit.card?.let { put("card", it) }
            })
            val better = earlier.copy(shop = earlier.shop ?: hit.shop, card = earlier.card ?: hit.card, kind = if (earlier.card == null && hit.card != null) "card" else earlier.kind)
            PaymentInbox.remember(this, better.copy(merged = earlier.merged + source.name))
            // new details on the banner, unless it was answered or the card is already up
            if (better != earlier && !PaymentInbox.isAnswered(this, earlier.id) && !PaymentForce.isShown(earlier.id)) PaymentPrompt.show(this, better, quiet = true)
            return
        }

        val id = "n" + now.toString(36) + Integer.toString((sbn.key + text).hashCode() and 0xffff, 36)
        PaymentInbox.append(this, JSONObject().apply {
            put("k", "pay"); put("id", id); put("t", now); put("pkg", sbn.packageName); put("app", source.name); put("kind", source.kind)
            put("title", PaymentDetect.mask(title, false)); put("text", PaymentDetect.mask(text, false)); put("cents", hit.cents)
            hit.shop?.let { put("shop", it) }
            hit.card?.let { put("card", it) }
        })
        val seen = PaymentDetect.Seen(id, now, source.name, source.kind, hit.cents, hit.shop, hit.card)
        PaymentInbox.remember(this, seen)
        PaymentPrompt.show(this, seen, quiet = false)
        PaymentLocation.capture(this, id, DetectCtx.load(this)) // where you were, if "Save where I paid" is on
        PaymentForce.ask(this, id, PaymentForce.OPEN_DELAY_MS) // "Ask right after I pay": the Confirm screen, once the payment app is done
    }
}

/** Is the listener alive? Shown in Settings > Detect payments, so a silent stop does not go unnoticed. */
object Health {
    private var savedAt = 0L

    private fun prefs(c: Context) = c.getSharedPreferences("cukup_listener", Context.MODE_PRIVATE)

    fun connected(c: Context, on: Boolean) {
        val now = System.currentTimeMillis()
        prefs(c).edit().putBoolean("on", on).putLong(if (on) "at" else "lost", now).apply()
    }

    /** Any notification at all reached us: written down at most once a minute. */
    fun alive(c: Context) {
        val now = System.currentTimeMillis()
        if (now - savedAt < 60_000) return
        savedAt = now
        prefs(c).edit().putBoolean("on", true).putLong("at", now).apply()
    }

    fun read(c: Context): Map<String, Any> = prefs(c).let { mapOf("on" to it.getBoolean("on", false), "at" to it.getLong("at", 0L)) }
}

/**
 * The banner that drops from the top of the screen: "RM 28.00 · Sample Auto" with the guessed category and how it
 * was paid, and Save / Delete. Nothing is recorded until Save. Tapping the banner opens the Confirm sheet in the app.
 */
object PaymentPrompt {
    private const val CHANNEL = "detected_v2"
    private const val OLD_CHANNEL = "detected_payments"
    private const val QUIET_CHANNEL = "detected_quiet" // when the full-screen card will open: no banner dropping down
    const val ACTION_SAVE = "my.cukup.cukup.DETECTED_SAVE"
    const val ACTION_IGNORE = "my.cukup.cukup.DETECTED_IGNORE"
    const val EXTRA_CONFIRM = "confirm_detected_id"

    fun notifId(id: String) = 7000 + (id.hashCode() and 0xfffff)

    /** [loud]: drop down even though the full-screen card should have opened (it did not). */
    fun show(c: Context, s: PaymentDetect.Seen, quiet: Boolean, loud: Boolean = false) {
        if (android.os.Build.VERSION.SDK_INT < 26) return
        val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.deleteNotificationChannel(OLD_CHANNEL)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Detected payments", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Pops up when Cukup notices a payment, so you can save or delete it"
        })
        nm.createNotificationChannel(NotificationChannel(QUIET_CHANNEL, "Detected payments (quiet)", NotificationManager.IMPORTANCE_LOW).apply {
            description = "Used while Ask right after I pay is on: the full-screen card asks, so this waits quietly in the shade"
        })
        val quietly = !loud && PaymentForce.willOpen(c)
        val ctx = DetectCtx.load(c)
        val pay = PaymentDetect.payType(s.kind, s.card, ctx.cards)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val code = notifId(s.id)
        val open = PendingIntent.getActivity(
            c, code,
            Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP).putExtra(EXTRA_CONFIRM, s.id),
            flags,
        )
        // Each button needs its own request code, or Android hands back the same PendingIntent for all of them.
        fun action(label: String, a: String, payType: String?, slot: Int): Notification.Action {
            val i = Intent(c, PaymentActionReceiver::class.java).setAction(a).putExtra("id", s.id)
            if (payType != null) i.putExtra("pay", payType)
            return Notification.Action.Builder(null, label, PendingIntent.getBroadcast(c, code * 4 + slot, i, flags)).build()
        }
        val amount = String.format(Locale.US, "RM %,.2f", s.cents / 100.0)
        val body = listOfNotNull(ctx.categoryFor(s.shop), s.card ?: PaymentDetect.payLabel(pay), s.app).joinToString(" · ")
        val b = Notification.Builder(c, if (quietly) QUIET_CHANNEL else CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_cukup)
            .setContentTitle("$amount · ${s.shop ?: s.app}")
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(if (s.kind == "card" && pay == null) "$body\nIs this card credit or debit? Cukup will remember." else body))
            .setContentIntent(open)
            .setAutoCancel(true)
            .setOnlyAlertOnce(quiet)
            .setCategory(Notification.CATEGORY_STATUS)
        if (s.kind == "card" && pay == null) {
            b.addAction(action("Credit", ACTION_SAVE, "credit_card", 0))
            b.addAction(action("Debit", ACTION_SAVE, "debit", 1))
        } else {
            b.addAction(action("Save", ACTION_SAVE, null, 0))
        }
        b.addAction(action("Delete", ACTION_IGNORE, null, 2))
        try {
            nm.notify(code, b.build())
        } catch (e: SecurityException) {
            // notifications are off for Cukup: the payment still waits on the Home screen
        }
    }

    fun cancel(c: Context, id: String) {
        if (android.os.Build.VERSION.SDK_INT < 26) return
        (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notifId(id))
    }
}

/** Save / Delete tapped on the banner. The choice is written down, then the app's own code is started in the background to act on it. */
class PaymentActionReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        val id = i.getStringExtra("id") ?: return
        val a = when (i.action) {
            PaymentPrompt.ACTION_SAVE -> "save"
            PaymentPrompt.ACTION_IGNORE -> "ignore"
            else -> return
        }
        PaymentInbox.append(c, JSONObject().apply {
            put("k", "act"); put("id", id); put("a", a); put("via", "banner"); put("t", System.currentTimeMillis())
            i.getStringExtra("pay")?.let { put("pay", it) }
        })
        PaymentInbox.markAnswered(c, id)
        PaymentPrompt.cancel(c, id)
        if (a == "save") saveNow(c)
    }

    /**
     * Asks the app's own code to run for a moment without a screen (lib/data/background.dart), so the entry, the widget
     * and the server are up to date straight away. If Android refuses, the app does the same when it next opens.
     */
    private fun saveNow(c: Context) {
        try {
            c.sendBroadcast(
                Intent().setClassName(c, "es.antonborri.home_widget.HomeWidgetBackgroundReceiver")
                    .setAction("es.antonborri.home_widget.action.BACKGROUND")
                    .setData(android.net.Uri.parse("cukup://detected/save")),
            )
        } catch (e: Exception) {
            // saved on next open instead
        }
    }
}
