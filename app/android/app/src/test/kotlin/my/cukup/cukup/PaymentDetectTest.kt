package my.cukup.cukup

import my.cukup.cukup.PaymentDetect.Seen
import my.cukup.cukup.PaymentDetect.Source
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class PaymentDetectTest {
    private val wallet = Source("TNG eWallet", "wallet")
    private val bank = Source("CIMB", "bank")
    private val sms = Source("SMS", "sms")
    private val gwallet = Source("Google Wallet", "card")

    @Test
    fun readsMoneyGoingOut() {
        assertEquals(1250, PaymentDetect.read(wallet, "Payment Successful", "You have paid RM 12.50 to Mixue Kajang.")?.cents)
        assertEquals(123400, PaymentDetect.read(bank, "Transaction alert", "RM1,234.00 was spent at AEON BIG on your card ending 1234")?.cents)
        assertEquals(800, PaymentDetect.read(bank, "DuitNow", "You transferred MYR 8 to KEDAI MAKAN ALI")?.cents)
        assertEquals(790, PaymentDetect.read(wallet, "Pembayaran berjaya", "Pembayaran RM7.90 kepada 99 Speedmart")?.cents)
    }

    @Test
    fun ignoresMoneyComingInCodesAdvertsAndFailures() {
        assertNull(PaymentDetect.read(wallet, "Money received", "You received RM 20.00 from Ali"))
        assertNull(PaymentDetect.read(wallet, "Reload", "Reload of RM 50.00 successful"))
        assertNull(PaymentDetect.read(bank, "OTP", "Your TAC for payment of RM 50.00 is 123456"))
        assertNull(PaymentDetect.read(wallet, "Cashback", "You earned RM 0.50 cashback on your payment"))
        assertNull(PaymentDetect.read(wallet, "Vouchers", "Pay with ShopeePay and get RM 5 off"))
        assertNull(PaymentDetect.read(bank, "Declined", "Your payment of RM 30.00 was declined"))
        assertNull(PaymentDetect.read(bank, "Hello", "Thanks for using our app"))
        assertNull(PaymentDetect.read(wallet, "Paid", "Your payment went through")) // no amount
    }

    @Test
    fun textMessagesCountOnlyFromABank() {
        assertNull(PaymentDetect.read(sms, "Ali", "I paid RM 10 for lunch"))
        assertEquals(4500, PaymentDetect.read(sms, "CIMB", "CIMB: RM 45.00 spent at SHELL on card 4321")?.cents)
        assertEquals(1500, PaymentDetect.read(sms, "62666", "AmBank: RM15.00 charged at GRAB on your card")?.cents)
    }

    @Test
    fun googleWalletTap() {
        // the notification from the phone: title is the shop, text is the amount and the card
        val hit = PaymentDetect.read(gwallet, "SAMPLE AUTO CAR SERVICE", "MYR28.00 with Sample Points Visa")
        assertNotNull(hit)
        assertEquals(2800, hit!!.cents)
        assertEquals("SAMPLE AUTO CAR SERVICE", hit.shop)
        assertEquals("Sample Points Visa", hit.card)
        assertEquals(1234567, PaymentDetect.read(gwallet, "Harvey Norman", "RM 12,345.67 with Visa 1234")?.cents)
        assertNull(PaymentDetect.read(gwallet, "Shell", "MYR50.00 with AmBank Visa was declined"))
        assertNull(PaymentDetect.read(gwallet, "Google Wallet", "Add a card to pay faster"))
    }

    @Test
    fun findsTheShop() {
        assertEquals("Mixue Kajang", PaymentDetect.merchantFrom("Payment Successful", "You have paid RM 12.50 to Mixue Kajang."))
        assertEquals("AEON BIG", PaymentDetect.merchantFrom("Transaction alert", "RM1,234.00 was spent at AEON BIG on your card ending 1234"))
        assertEquals("KK Mart", PaymentDetect.merchantFrom("", "Payment of RM5.00 to KK Mart via DuitNow QR"))
        assertEquals("99 Speedmart", PaymentDetect.merchantFrom("", "Pembayaran RM7.90 kepada 99 Speedmart berjaya"))
        assertNull(PaymentDetect.merchantFrom("Payment Successful", "RM 12.50 has been deducted"))
        assertNull(PaymentDetect.merchantFrom("", "You paid RM 3.00 to your account"))
    }

    @Test
    fun samePurchaseFromTwoAppsIsOnePayment() {
        val t = 1_000_000_000L
        val seen = listOf(Seen("a", t, "AmBank", "bank", 2800, null, null))
        assertEquals("a", PaymentDetect.mergeTarget(seen, "Google Wallet", "card", 2800, t + 60_000)?.id) // other app, same amount, a minute later
        assertNull(PaymentDetect.mergeTarget(seen, "AmBank", "bank", 2800, t + 60_000)) // same app twice is two payments
        assertNull(PaymentDetect.mergeTarget(seen, "Google Wallet", "card", 2900, t + 60_000)) // different amount
        assertNull(PaymentDetect.mergeTarget(seen, "Google Wallet", "card", 2800, t + 6 * 60_000)) // too long after
    }

    @Test
    fun twoWalletsOrTwoBanksAreTwoPayments() {
        val t = 1_000_000_000L
        val tng = Seen("a", t, "TNG eWallet", "wallet", 500, null, null)
        assertNull(PaymentDetect.mergeTarget(listOf(tng), "Grab", "wallet", 500, t + 60_000))
        assertNull(PaymentDetect.mergeTarget(listOf(Seen("b", t, "CIMB", "bank", 500, null, null)), "UOB", "bank", 500, t + 60_000))
        assertEquals("a", PaymentDetect.mergeTarget(listOf(tng), "CIMB", "bank", 500, t + 60_000)?.id)
        assertNull(PaymentDetect.mergeTarget(listOf(tng.copy(merged = setOf("CIMB"))), "CIMB", "bank", 500, t + 60_000)) // CIMB already reported that one: this is another
    }

    @Test
    fun clearWordingWinsOverPointsAndVouchers() {
        assertEquals(1200, PaymentDetect.read(wallet, "Payment", "You paid RM 12.00 to Tealive. You earned 12 points!")?.cents)
        assertEquals(2550, PaymentDetect.read(wallet, "ShopeePay", "RM25.50 was paid to KFC with a RM5 voucher")?.cents)
        assertEquals(500, PaymentDetect.read(bank, "Alert", "Balance RM100.00. You paid RM5.00 to Mixue")?.cents) // not the balance
        assertEquals(990, PaymentDetect.read(wallet, "TNG", "Payment of RM9.90 to 99 Speedmart successful. Claim your reward")?.cents)
    }

    @Test
    fun advertsBillsAndRunningTotalsAreStillIgnored() {
        // both from the phone, 23 December 2026
        assertNull(PaymentDetect.read(Source("Grab", "wallet"), "Activate PayLater by Grab now!", "Ready for your next getaway? Enjoy up to 10% OFF exclusive deals from Agoda, Klook, Traveloka and more!"))
        assertNull(PaymentDetect.read(Source("ShopeePay", "wallet"), "SPayLater: Ready for the 25th Payday Sale? Make sure you're all set to shop with SPayLater!", "Your SPayLater bill of RM1,444.45 is due on 01-01-2027"))
        assertNull(PaymentDetect.read(wallet, "Rewards", "Get RM 5 cashback when you've paid RM 50 at KFC"))
        assertNull(PaymentDetect.read(bank, "Card", "You have spent RM200.00 of your RM500.00 limit"))
        assertNull(PaymentDetect.read(bank, "Reminder", "Your payment of RM80.00 is due tomorrow"))
        assertNull(PaymentDetect.read(bank, "Declined", "You paid RM 12.00 to KFC: payment declined"))
    }

    @Test
    fun theSameNotificationAgainIsNotANewPayment() {
        val first = PaymentDetect.Shown(1_000_000L, 999_000L)
        assertEquals(false, PaymentDetect.isRepeat(null, 1_000_000L, 999_000L))
        assertEquals(true, PaymentDetect.isRepeat(first, 1_000_000L + 3 * 3600_000L, 999_000L)) // brought back hours later: same stamp
        assertEquals(true, PaymentDetect.isRepeat(first, 1_004_000L, 1_003_000L)) // posted twice at once
        assertEquals(false, PaymentDetect.isRepeat(first, 1_060_000L, 1_059_000L)) // same shop, same price, a minute later: a second payment
        assertEquals(true, PaymentDetect.isRepeat(PaymentDetect.Shown(1_000_000L, 0L), 1_060_000L, 0L)) // no stamp: judged by time
        assertEquals(false, PaymentDetect.isRepeat(PaymentDetect.Shown(1_000_000L, 0L), 1_130_000L, 0L))
    }

    @Test
    fun paymentTypeAndCards() {
        assertEquals("ewallet", PaymentDetect.payType("wallet", null, emptyMap()))
        assertEquals("debit", PaymentDetect.payType("bank", null, emptyMap()))
        assertNull(PaymentDetect.payType("card", "Sample Points Visa", emptyMap())) // not told yet: ask
        assertEquals("credit_card", PaymentDetect.payType("card", "Sample Points Visa", mapOf("sample points visa" to "credit_card")))
        assertEquals("mixue kajang", PaymentDetect.shopKey("  Mixue   KAJANG "))
    }

    @Test
    fun hidesLongNumbers() {
        assertEquals("Ref # paid RM 12.50", PaymentDetect.mask("Ref 12345678 paid RM 12.50", false))
        assertEquals("Code # card 1234", PaymentDetect.mask("Code 123456 card 1234", false))
        assertEquals("Code # card #", PaymentDetect.mask("Code 123456 card 1234", true))
    }

    @Test
    fun knowsTheApps() {
        assertEquals("Google Wallet", PaymentDetect.sourceFor("com.google.android.apps.walletnfcrel", "Wallet")?.name)
        assertEquals("TNG eWallet", PaymentDetect.sourceFor("my.com.tngdigital.ewallet", "Touch 'n Go eWallet")?.name)
        assertEquals("AmBank", PaymentDetect.sourceFor("com.ambank.ambankonline", "AmOnline")?.name)
        assertEquals("sms", PaymentDetect.sourceFor("com.google.android.apps.messaging", "Messages")?.kind)
        assertNull(PaymentDetect.sourceFor("com.whatsapp", "WhatsApp"))
        assertNull(PaymentDetect.sourceFor("com.everything.app", "Everything")) // "ryt" inside another word must not match
    }

    @Test
    fun trimmingTheLogKeepsWhatStillWaits() {
        val day = 24 * 3600 * 1000L
        val now = 100 * day
        fun pay(id: String, t: Long) = """{"k":"pay","id":"$id","t":$t,"cents":500}"""
        val early = listOf(
            pay("waiting", now - day), """{"k":"merge","id":"waiting","t":1,"app":"CIMB"}""", """{"k":"loc","id":"waiting","lat":3.0,"lng":101.0}""",
            pay("done", now - day),
            pay("deleted", now - day), """{"k":"act","id":"deleted","a":"delete","t":1}""",
            pay("tapped", now - day), """{"k":"act","id":"tapped","a":"save","t":1}""",
            pay("ancient", now - 61 * day),
            """{"k":"skip","t":5,"app":"x"}""",
        )
        val late = (1..20).map { """{"k":"skip","t":$it,"app":"x"}""" }
        val kept = PaymentDetect.trimLog(early + late, setOf("done"), now, keep = 20)
        assertEquals(listOf(early[0], early[1], early[2], early[6], early[7]) + late, kept)
        assertEquals(early, PaymentDetect.trimLog(early, emptySet(), now, keep = 20)) // small enough: untouched
        val many = (1..30).map { pay("p$it", now) }
        assertEquals((26..30).map { pay("p$it", now) } + late, PaymentDetect.trimLog(many + late, emptySet(), now, keep = 20, extra = 5))
    }

    @Test
    fun weekdaysMatchTheReminderIds() {
        assertEquals(1, PaymentDetect.isoWeekday(java.util.Calendar.MONDAY))
        assertEquals(6, PaymentDetect.isoWeekday(java.util.Calendar.SATURDAY))
        assertEquals(7, PaymentDetect.isoWeekday(java.util.Calendar.SUNDAY))
    }

    @Test
    fun countsTodaysUnansweredPayments() {
        val lines = listOf(
            """{"k":"pay","id":"a","t":1000,"cents":500}""",
            """{"k":"pay","id":"b","t":2000,"cents":600}""",
            """{"k":"act","id":"b","a":"save","t":2100}""",
            """{"k":"pay","id":"c","t":3000,"cents":700}""",
            """{"k":"pay","id":"old","t":10,"cents":100}""",
            """{"k":"skip","t":2500,"app":"x"}""",
            "half a line",
        )
        assertEquals(2, PaymentDetect.unansweredBetween(lines, emptySet(), 1000, 5000))
        assertEquals(1, PaymentDetect.unansweredBetween(lines, setOf("c"), 1000, 5000))
        assertEquals(0, PaymentDetect.unansweredBetween(lines, setOf("a", "c"), 1000, 5000))
    }
}