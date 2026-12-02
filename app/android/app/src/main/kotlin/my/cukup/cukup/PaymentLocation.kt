package my.cukup.cukup

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import org.json.JSONObject

/**
 * Notes where the phone was when a payment notification arrived, if "Save where I paid" is on and location is allowed.
 * Writes a `loc` line for the detection into the inbox; Flutter attaches it to the entry and looks up the place name.
 * Reads the location once per payment: it never tracks.
 */
object PaymentLocation {
    private const val FRESH_MS = 2 * 60 * 1000L
    private const val USABLE_MS = 15 * 60 * 1000L
    private const val WAIT_MS = 15_000L

    private fun allowed(c: Context): Boolean =
        c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            c.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun write(c: Context, id: String, l: Location) {
        PaymentInbox.append(c, JSONObject().apply {
            put("k", "loc"); put("id", id); put("t", System.currentTimeMillis())
            put("lat", l.latitude); put("lng", l.longitude)
            if (l.hasAccuracy()) put("acc", l.accuracy.toDouble())
        })
    }

    fun capture(c: Context, id: String, ctx: DetectCtx) {
        if (!ctx.location || !allowed(c)) return
        try {
            val lm = c.getSystemService(Context.LOCATION_SERVICE) as LocationManager
            val providers = buildList {
                if (Build.VERSION.SDK_INT >= 31) add(LocationManager.FUSED_PROVIDER)
                add(LocationManager.GPS_PROVIDER); add(LocationManager.NETWORK_PROVIDER); add(LocationManager.PASSIVE_PROVIDER)
            }
            val now = System.currentTimeMillis()
            val last = providers.mapNotNull { p -> try { lm.getLastKnownLocation(p) } catch (e: Exception) { null } }.maxByOrNull { it.time }
            if (last != null && now - last.time < FRESH_MS) return write(c, id, last)
            if (Build.VERSION.SDK_INT < 30) {
                if (last != null && now - last.time < USABLE_MS) write(c, id, last)
                return
            }
            val provider = when {
                Build.VERSION.SDK_INT >= 31 && lm.isProviderEnabled(LocationManager.FUSED_PROVIDER) -> LocationManager.FUSED_PROVIDER
                lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) -> LocationManager.NETWORK_PROVIDER
                lm.isProviderEnabled(LocationManager.GPS_PROVIDER) -> LocationManager.GPS_PROVIDER
                else -> null
            }
            if (provider == null) {
                if (last != null && now - last.time < USABLE_MS) write(c, id, last)
                return
            }
            val cancel = CancellationSignal()
            var done = false
            Handler(Looper.getMainLooper()).postDelayed({
                if (!done) {
                    done = true
                    cancel.cancel()
                    if (last != null && System.currentTimeMillis() - last.time < USABLE_MS) write(c, id, last)
                }
            }, WAIT_MS)
            lm.getCurrentLocation(provider, cancel, c.mainExecutor) { loc ->
                if (done) return@getCurrentLocation
                done = true
                when {
                    loc != null -> write(c, id, loc)
                    last != null && System.currentTimeMillis() - last.time < USABLE_MS -> write(c, id, last)
                }
            }
        } catch (e: Exception) {
            // no location this time: the payment is still offered, just without a place
        }
    }
}
