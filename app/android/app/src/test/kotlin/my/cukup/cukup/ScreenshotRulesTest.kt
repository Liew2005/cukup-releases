package my.cukup.cukup

import my.cukup.cukup.ScreenshotRules.Found
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Made-up pages, worded the way the apps word theirs. */
class ScreenshotRulesTest {
    private fun read(page: String) = ScreenshotRules.read(page.trimIndent().lines())

    @Test
    fun orderPages() {
        assertEquals(
            Found("RM 51.70", 5170),
            read(
                """
                Order Details
                Kedai Contoh
                Kabel USB-C 1m x2 RM25.90
                Merchandise Subtotal RM51.80
                Shipping Subtotal RM4.90
                Shopee Voucher -RM5.00
                Order Total RM51.70
                Payment Method SPayLater
                """,
            ),
        )
        assertEquals(Found("RM 1,234.50", 123450), read("Butiran Pesanan\nJumlah Bayaran\nRM1,234.50\nKaedah Pembayaran FPX"))
        assertEquals(Found("¥86.00", null), read("订单详情\n衬衫 ¥99.00\n运费 ¥0.00\n优惠 -¥13.00\n实付款 ¥86.00"))
        assertEquals(Found("RM 14.00", 1400), read("Booking ID A-123\nFare RM14.00\nPaid with GrabPay"))
    }

    @Test
    fun severalAmountsWithoutATotalStillAsks() {
        assertEquals(Found(null, null), read("Order ID 123\nCable RM10.00\nLamp RM30.00\nPayment Method Card"))
    }

    @Test
    fun otherScreenshotsAreLeftAlone() {
        assertNull(read("Ali\nbro dinner tonight?\nyou paid RM 20 right\nok later i transfer"))
        assertNull(read("12.12 Sale!\nRM10 OFF min spend RM50\nClaim voucher now"))
        assertNull(read("Kabel USB-C 1m\nRM25.90\nTotal sold 2k\nDelivered by 28 Dec\nAdd to cart\nBuy now"))
        assertNull(read("Order Details\nPayment Method SPayLater")) // no amount at all
        assertNull(read("Top 10 phones of 2026"))
    }

    @Test
    fun aLabelAndItsAmountShareARow() {
        val pieces = listOf(
            ScreenshotRules.Piece("RM45.90", 800, 102, 138),
            ScreenshotRules.Piece("Order Total", 40, 100, 140),
            ScreenshotRules.Piece("Payment Method", 40, 200, 240),
            ScreenshotRules.Piece("SPayLater", 780, 204, 238),
        )
        assertEquals(listOf("Order Total RM45.90", "Payment Method SPayLater"), ScreenshotRules.rows(pieces))
    }

    @Test
    fun quietWhenTheNotificationWasJustSeen() {
        val seen = listOf(PaymentDetect.Seen("a", 1_000_000L, "ShopeePay", "wallet", 4590, null, null))
        assertTrue(ScreenshotRules.alreadyNoticed(seen, 4590, 1_060_000L))
        assertFalse(ScreenshotRules.alreadyNoticed(seen, 4590, 1_000_000L + 11 * 60_000L))
        assertFalse(ScreenshotRules.alreadyNoticed(seen, 4600, 1_060_000L))
        assertFalse(ScreenshotRules.alreadyNoticed(seen, null, 1_060_000L))
    }
}
