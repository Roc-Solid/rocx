package plate.phone

import dev.rocx.phone.Page
import dev.rocx.phone.PageHalf
import java.util.TimeZone

// The phone's time zone, in the `zone` cookie, as static/zone.js sets it in a browser: before the first page
// is asked for, so the first day shown is today where the phone is.
object PlateZone : PageHalf() {
    override fun start(page: Page) {
        page.cookie = "zone=${TimeZone.getDefault().id}; Path=/; Max-Age=31536000; SameSite=Lax"
    }
}
