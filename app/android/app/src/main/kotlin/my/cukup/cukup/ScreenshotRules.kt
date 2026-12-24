package my.cukup.cukup

/**
 * Decides whether a screenshot looks like something you paid for online, and for how much. Plain Kotlin, no Android
 * classes, tested in src/test/.../ScreenshotRulesTest.kt. It only decides about the banner: the real reading happens
 * after Check and save is tapped (app/lib/data/scan_service.dart).
 */
object ScreenshotRules {
    /** A piece of text and where it is on the screen. */
    data class Piece(val text: String, val left: Int, val top: Int, val bottom: Int)

    /** [label]: "RM 45.90" or "¥86.00", or null when it is not clear which amount was paid. [cents] only for ringgit. */
    data class Found(val label: String?, val cents: Int?)

    private const val NUM = "([0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{1,2})?|[0-9]+(?:\\.[0-9]{1,2})?)"
    private val ringgit = Regex("(?:\\bRM|\\bMYR)\\s?$NUM", RegexOption.IGNORE_CASE)
    private val yuan = Regex("(?:[¥￥]|\\bCNY|\\bRMB)\\s?$NUM", RegexOption.IGNORE_CASE)

    // One of these is enough: the page is about a payment that was made or is about to be.
    private val sure = listOf(
        "order total", "total payment", "total paid", "amount paid", "payment successful", "payment completed", "payment details", "order placed", "order confirmed",
        "booking confirmed", "paid successfully", "transfer successful", "transaction successful", "spaylater", "e-?receipt",
        "jumlah bayaran", "jumlah pesanan", "pembayaran berjaya", "bayaran berjaya", "transaksi berjaya",
        "实付", "支付成功", "付款成功", "交易成功",
    ).map { Regex(it, RegexOption.IGNORE_CASE) }

    // Two different ones of these are needed.
    private val likely = listOf(
        "\\border (?:id|no|number|sn|details|summary|time)\\b", "payment method", "paid (?:to|with|by|via)", "\\btotal\\b", "\\breceipt\\b", "\\binvoice\\b", "transaction (?:id|no|date)",
        "reference (?:id|no)", "booking (?:id|no|ref)", "\\bfare\\b", "to (?:ship|receive)", "\\bdelivered\\b",
        "no\\.? pesanan", "butiran pesanan", "kaedah (?:pem)?bayaran", "\\bjumlah\\b", "\\bresit\\b",
        "订单", "支付方式", "付款", "合计", "交易",
    ).map { Regex(it, RegexOption.IGNORE_CASE) }

    // A shop's page for a product: something to buy, not something bought.
    private val shopping = Regex("add to cart|buy now|tambah ke troli|beli sekarang|加入购物车|立即购买", RegexOption.IGNORE_CASE)

    private val finalLine = Regex("order total|total (?:payment|paid|amount|payable)|grand total|amount paid|jumlah (?:bayaran|pesanan|keseluruhan)|实付|应付|合计|总计", RegexOption.IGNORE_CASE)
    private val notFinal = Regex("sub\\s*-?\\s*total|shipping|delivery|voucher|discount|saved|coins?|cashback|instal|balance|limit|penghantaran|baucar|diskaun|baki|运费|优惠|小计", RegexOption.IGNORE_CASE)

    /** Text on the same row belongs together: the label is on the left of the screen and its amount on the right. */
    fun rows(pieces: List<Piece>): List<String> {
        val rows = ArrayList<MutableList<Piece>>()
        for (p in pieces.sortedBy { (it.top + it.bottom) / 2 }) {
            val row = rows.lastOrNull()
            if (row != null) {
                val mid = row.sumOf { (it.top + it.bottom) / 2 } / row.size
                val height = row.sumOf { it.bottom - it.top } / row.size
                if (Math.abs((p.top + p.bottom) / 2 - mid) < height * 0.6) {
                    row.add(p)
                    continue
                }
            }
            rows.add(mutableListOf(p))
        }
        return rows.map { r -> r.sortedBy { it.left }.joinToString(" ") { it.text } }
    }

    private fun cents(num: String): Int? {
        val c = Math.round((num.replace(",", "").toDoubleOrNull() ?: return null) * 100)
        return if (c in 1..100_000_000) c.toInt() else null
    }

    private fun amountOn(line: String?, re: Regex): Int? = line?.let { re.findAll(it).lastOrNull() }?.let { cents(it.groupValues[1]) }

    /** What was paid in the end, or null when no line says so. */
    private fun paid(lines: List<String>, re: Regex): Int? {
        for ((i, l) in lines.withIndex()) {
            if (!finalLine.containsMatchIn(l) || notFinal.containsMatchIn(l)) continue
            (amountOn(l, re) ?: amountOn(lines.getOrNull(i + 1), re))?.let { return it }
        }
        // only one amount on the whole page: that is the one
        val all = lines.flatMap { l -> re.findAll(l).mapNotNull { cents(it.groupValues[1]) }.toList() }.toSet()
        return all.singleOrNull()
    }

    /** Null when this is not a page about a payment. */
    fun read(lines: List<String>): Found? {
        val all = lines.joinToString("\n")
        val rm = ringgit.containsMatchIn(all)
        if (!rm && !yuan.containsMatchIn(all)) return null
        val certain = sure.any { it.containsMatchIn(all) }
        if (!certain && (shopping.containsMatchIn(all) || likely.count { it.containsMatchIn(all) } < 2)) return null
        if (rm) {
            val c = paid(lines, ringgit) ?: return Found(null, null)
            return Found(String.format(java.util.Locale.US, "RM %,.2f", c / 100.0), c)
        }
        val y = paid(lines, yuan) ?: return Found(null, null)
        return Found(String.format(java.util.Locale.US, "¥%,.2f", y / 100.0), null)
    }

    const val JUST_NOTICED_MS = 10 * 60 * 1000L

    /** A payment of this amount was noticed from its notification moments ago: no need to ask a second time. */
    fun alreadyNoticed(recent: List<PaymentDetect.Seen>, cents: Int?, now: Long): Boolean = cents != null && recent.any { it.cents == cents && now - it.at in 0..JUST_NOTICED_MS }
}
