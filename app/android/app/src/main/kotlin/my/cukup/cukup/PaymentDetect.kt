package my.cukup.cukup

/**
 * The rules for payment notifications: which apps count, whether the text is money going out,
 * how much, where to, and with which card. Pure Kotlin with no Android classes, so it is unit tested
 * on the computer (src/test/.../PaymentDetectTest.kt). This is the only copy of these rules.
 */
object PaymentDetect {
    /** kind: wallet | bank | sms | card */
    data class Source(val name: String, val kind: String)

    /** A payment read from one notification. */
    data class Hit(val cents: Int, val shop: String?, val card: String?)

    /** A payment already noticed, kept to spot the same purchase reported by a second app. [merged]: the apps that already did. */
    data class Seen(val id: String, val at: Long, val app: String, val kind: String, val cents: Int, val shop: String?, val card: String?, val merged: Set<String> = emptySet())

    /** When a notification with this exact wording was first seen, and the time the app itself put on it. */
    data class Shown(val at: Long, val stamp: Long)

    private val smsPackages = setOf(
        "com.google.android.apps.messaging", "com.android.mms", "com.android.messaging", "com.samsung.android.messaging",
    )

    private val bankWords = Regex("\\b(uob|hsbc|cimb|gx ?bank|ryt|hong leong|hlb|ambank|am ?online)\\b", RegexOption.IGNORE_CASE)

    /** Which payment app a notification came from, or null for every other app. */
    fun sourceFor(pkg: String, label: String): Source? {
        val p = pkg.lowercase()
        val l = label.lowercase().trim()
        if (p in smsPackages) return Source("SMS", "sms")
        return when {
            p == "com.google.android.apps.walletnfcrel" || l == "google wallet" || (l == "wallet" && p.startsWith("com.google.")) -> Source("Google Wallet", "card")
            p.contains("tngdigital") || l.contains("touch 'n go") || l.contains("touch n go") || l.startsWith("tng") -> Source("TNG eWallet", "wallet")
            p.contains("shopee") || l.startsWith("shopee") -> Source("ShopeePay", "wallet")
            p.contains("grabtaxi") || l == "grab" -> Source("Grab", "wallet")
            p.contains("ambank") || p.contains("amonline") || l.startsWith("ambank") || l.startsWith("amonline") -> Source("AmBank", "bank")
            p.contains("uob") || l.startsWith("uob") -> Source("UOB", "bank")
            p.contains("hsbc") || l.startsWith("hsbc") -> Source("HSBC", "bank")
            p.contains("cimb") || l.startsWith("cimb") -> Source("CIMB", "bank")
            p.contains("gxbank") || p.contains("gxb.") || l.startsWith("gxbank") || l.startsWith("gx bank") -> Source("GXBank", "bank")
            p.contains("rytbank") || p.endsWith(".ryt") || p.contains(".ryt.") || l.startsWith("ryt") -> Source("Ryt Bank", "bank")
            p.contains("hongleong") || p.contains("hlb") || l.contains("hong leong") || l.startsWith("hlb") -> Source("HLB", "bank")
            else -> null
        }
    }

    private const val NUM = "([0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{1,2})?|[0-9]+(?:\\.[0-9]{1,2})?)"
    private val amount = Regex("(?:RM|MYR)\\s?$NUM", RegexOption.IGNORE_CASE)

    // Money coming in, codes and failures: never a spend, whatever else the text says.
    private val never = Regex(
        "\\b(received|receive|credited|refund(ed)?|reversal|reversed|otp|tac|verification code|top(ped)?[- ]?up|reload(ed)?|" +
            "fail(ed)?|unsuccessful|declined|rejected|request(ed|ing)?|login|log in|diterima|gagal)\\b",
        RegexOption.IGNORE_CASE,
    )

    // Usually an advert or a bill, but a real payment can mention them too ("You paid RM 12.00 and earned 12 points").
    private val soft = Regex(
        "\\b(cash ?back|rewards?|vouchers?|promo(tion)?s?|discounts?|sale|win|earn(ed)?|claim(ed)?|statement|due|reminder|limit)\\b|% off",
        RegexOption.IGNORE_CASE,
    )

    // Wording that says the money has gone: "paid RM 5", "RM 5 was charged", "payment of RM 5 to X successful".
    private val paid = Regex(
        "\\b(?:paid|spent|debited|deducted|charged|dibayar|ditolak)\\b[^\\n]{0,20}?(?:RM|MYR)\\s?$NUM" +
            "|(?:RM|MYR)\\s?$NUM\\s+(?:has been |have been |was |is |telah )?(?:paid|spent|debited|deducted|charged|dibayar|ditolak)\\b" +
            "|\\b(?:payment|transaction|transfer|pembayaran)\\s+(?:of\\s+)?(?:RM|MYR)\\s?$NUM\\s+(?:(?:to|at|kepada|di)\\s[^\\n]{1,40}?\\s)?(?:is |was )?(?:successful|completed|berjaya)\\b",
        RegexOption.IGNORE_CASE,
    )

    // An offer or a running total can use the same words: "RM 5 back when you've spent RM 50", "spent RM 200 of your RM 500 limit".
    private val offer = Regex(
        "\\b(get|enjoy|up to|activate|when you|if you|once you|min(imum)?\\.? spend|shop now|deals?|hurry|last chance|apply now|" +
            "so far|this month|of your|budget|will be)\\b|% off",
        RegexOption.IGNORE_CASE,
    )

    private val spend = Regex(
        "\\b(paid|payment|pay|spent|purchase(d)?|debited|deducted|charged|transaction|transfer(red)?|sent|withdraw(n|al)?|" +
            "pembayaran|bayaran|dibayar|ditolak|pindahan)\\b",
        RegexOption.IGNORE_CASE,
    )

    // Google Wallet after a tap: the title is the shop and the text is "MYR28.00 with Sample Points Visa".
    private val tap = Regex("^\\s*(?:RM|MYR)\\s?$NUM\\s+with\\s+(.+?)\\s*$", RegexOption.IGNORE_CASE)
    private val tapNotSpend = Regex("\\b(refund(ed)?|declined|fail(ed)?|unsuccessful|reversed|reversal|cancel(l)?ed)\\b", RegexOption.IGNORE_CASE)

    private fun cents(num: String): Int? {
        val v = num.replace(",", "").toDoubleOrNull() ?: return null
        val c = Math.round(v * 100)
        return if (c in 1..100_000_000) c.toInt() else null
    }

    /** The payment in this notification, or null when it is not money going out. */
    fun read(source: Source, title: String, text: String): Hit? {
        val all = "$title\n$text"
        if (source.kind == "card") {
            if (tapNotSpend.containsMatchIn(all)) return null
            val m = tap.find(text)
            if (m != null) {
                val c = cents(m.groupValues[1]) ?: return null
                return Hit(c, clean(title), m.groupValues[2].trim().trimEnd('.', '…').trim().ifEmpty { null })
            }
            // any other wording falls through to the general rules
        }
        if (source.kind == "sms" && !bankWords.containsMatchIn(all)) return null
        if (never.containsMatchIn(all)) return null
        // Clear wording wins over words like "points" or "voucher", and its own amount is the one that was paid (not a balance).
        val clear = if (offer.containsMatchIn(all)) null else paid.find(all)
        if (clear == null && (soft.containsMatchIn(all) || !spend.containsMatchIn(all))) return null
        val num = clear?.groupValues?.drop(1)?.firstOrNull { it.isNotEmpty() } ?: amount.find(all)?.groupValues?.get(1) ?: return null
        return Hit(cents(num) ?: return null, merchantFrom(title, text), null)
    }

    /**
     * Apps often post the same notification again (an update, or bringing an old one back). True when this one is not a
     * new payment. [stamp] is the time the app put on the notification: the same wording with the same stamp is the same
     * payment, however late it comes back; with a new stamp it is a second, identical payment, unless it follows at once.
     */
    fun isRepeat(last: Shown?, now: Long, stamp: Long): Boolean {
        if (last == null) return false
        val gap = now - last.at
        if (stamp > 0 && last.stamp == stamp) return gap < 24 * 3600 * 1000L
        return gap < if (stamp > 0 && last.stamp > 0) 10_000L else 120_000L
    }

    private val toShop = Regex(
        "\\b(?:paid|payment|pay|spent|purchase|purchased|transaction|transfer|transferred|sent|charged|pembayaran|bayaran|dibayar)\\b[^\\n]{0,60}?\\b(?:to|at|kepada|di)\\s+(.+)",
        RegexOption.IGNORE_CASE,
    )
    private val atShop = Regex("(?:\\bat\\b|@)\\s+(.+)", RegexOption.IGNORE_CASE)
    private val stop = Regex(
        "\\s+(?:on|via|using|with|from|for|ref|reference|is|was|has|have|dated|at|pada|melalui|telah|berjaya)\\b|\\s+\\d{1,2}[/:-]\\d|[.,;!?(\\n]|\\s+(?:RM|MYR)\\s?\\d",
        RegexOption.IGNORE_CASE,
    )
    private val notAShop = Regex("^(your|you|the|a|an|my|account|card|wallet)\\b", RegexOption.IGNORE_CASE)
    private val spaces = Regex("\\s+")

    private fun clean(raw: String): String? {
        var s = raw.replace(spaces, " ").trim().trim('"', '\'', '*', ' ')
        if (s.length > 40) s = s.substring(0, 40).trim()
        return if (s.length >= 2 && s.any { it.isLetter() } && !amount.containsMatchIn(s) && !notAShop.containsMatchIn(s)) s else null
    }

    /** The shop a payment went to, read from wording like "paid RM 5.00 to Mixue Kajang". Null when it is not said. */
    fun merchantFrom(title: String, text: String): String? {
        for (src in listOf(text, "$title $text")) {
            for (re in listOf(toShop, atShop)) {
                val m = re.find(src) ?: continue
                var s = m.groupValues[1]
                val cut = stop.find(s)
                if (cut != null) s = s.substring(0, cut.range.first)
                clean(s)?.let { return it }
            }
        }
        return null
    }

    const val MERGE_WINDOW_MS = 5 * 60 * 1000L

    /**
     * One purchase is often reported twice (the bank and Google Wallet, say). Returns the earlier sighting
     * when [app] is a different kind of app reporting the same amount within [windowMs]: a bank and a wallet, never two
     * wallets or two banks, which are two payments. An app that already reported a payment does not report it twice.
     */
    fun mergeTarget(recent: List<Seen>, app: String, kind: String, cents: Int, now: Long, windowMs: Long = MERGE_WINDOW_MS): Seen? =
        recent.lastOrNull { it.cents == cents && it.app != app && it.kind != kind && app !in it.merged && now - it.at in 0..windowMs }

    /** The key shop rules are stored under: lower case, single spaces. Must match AppDatabase.ruleKey in the Flutter app. */
    fun shopKey(shop: String): String = shop.lowercase().replace(spaces, " ").trim()

    private val kindOf = Regex("\"k\":\"(\\w+)\"")
    private val idOf = Regex("\"id\":\"([^\"]+)\"")
    private val timeOf = Regex("\"t\":(\\d+)")

    /**
     * How many payments seen between [from] and [to] (epoch ms) are still waiting: no Save or Delete on the banner
     * (an "act" line) and not dealt with in the app ([done]). Used by the 9 pm check.
     */
    fun unansweredBetween(lines: List<String>, done: Set<String>, from: Long, to: Long): Int {
        val pays = LinkedHashSet<String>()
        val acted = HashSet<String>()
        for (line in lines) {
            val k = kindOf.find(line)?.groupValues?.get(1) ?: continue
            val id = idOf.find(line)?.groupValues?.get(1) ?: continue
            when (k) {
                "pay" -> {
                    val t = timeOf.find(line)?.groupValues?.get(1)?.toLongOrNull() ?: continue
                    if (t in from until to) pays.add(id)
                }
                "act" -> acted.add(id)
            }
        }
        return pays.count { it !in acted && it !in done }
    }

    private val actOf = Regex("\"a\":\"(\\w+)\"")

    /**
     * What stays when the log gets too big: the last [keep] lines, and before those every line of a payment that still
     * waits for an answer (or whose banner Save the app has not picked up yet). At most [extra] payments, none older than [maxAgeMs].
     */
    fun trimLog(lines: List<String>, done: Set<String>, now: Long, keep: Int = 500, extra: Int = 100, maxAgeMs: Long = 60L * 24 * 3600 * 1000): List<String> {
        if (lines.size <= keep) return lines
        val early = lines.dropLast(keep)
        fun kind(l: String) = kindOf.find(l)?.groupValues?.get(1)
        fun id(l: String) = idOf.find(l)?.groupValues?.get(1)
        val refused = lines.filter { kind(it) == "act" && actOf.find(it)?.groupValues?.get(1) != "save" }.mapNotNull { id(it) }.toSet()
        val waiting = early.filter { kind(it) == "pay" && (timeOf.find(it)?.groupValues?.get(1)?.toLongOrNull() ?: 0L) >= now - maxAgeMs }
            .mapNotNull { id(it) }.filter { it !in done && it !in refused }.takeLast(extra).toSet()
        return early.filter { id(it) in waiting } + lines.takeLast(keep)
    }

    /** java.util.Calendar counts from Sunday = 1; Dart (and the reminder ids) from Monday = 1 to Sunday = 7. */
    fun isoWeekday(calendarDay: Int): Int = (calendarDay + 5) % 7 + 1

    /** cash | debit | ewallet | credit_card, or null when it is a card we have not been told about yet. */
    fun payType(kind: String, card: String?, cards: Map<String, String>): String? = when (kind) {
        "wallet" -> "ewallet"
        "card" -> card?.let { cards[it.lowercase()] }
        else -> "debit"
    }

    fun payLabel(type: String?): String? = when (type) {
        "ewallet" -> "E-wallet"
        "debit" -> "Debit"
        "credit_card" -> "Credit card"
        "cash" -> "Cash"
        else -> null
    }

    /** Hides long numbers (account, card, reference, codes) before anything is written to the log. */
    fun mask(s: String, strict: Boolean): String = s.replace(Regex(if (strict) "\\d{4,}" else "\\d{6,}"), "#")
}
