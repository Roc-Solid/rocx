package plate.phone

import android.app.Activity
import android.app.Application
import android.content.res.Configuration
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import dev.rocx.phone.Page
import dev.rocx.phone.PageHalf
import dev.rocx.phone.Updates
import java.lang.ref.WeakReference
import java.util.Locale

// The app opened where Plate can't be reached. A browser says so itself; here every page begins with
// what only the server knows (the root layout's reads: who asks, their language), so there is no page to
// draw, and the screen would stay empty. It says so instead, in the phone's language, with a way to try
// again: the app opened anew.
object Unreached : PageHalf() {
    private const val PATIENCE = 5_000L
    private const val FIRST = 700L
    private const val AGAIN = 500L

    private val clock = Handler(Looper.getMainLooper())
    private var shown = WeakReference<Activity>(null)
    private var said: View? = null
    private var since = 0L

    // Once a process, though the app may be left and opened again in it: each opening is an activity of its
    // own, with nothing said on it yet.
    override fun start(page: Page) {
        val kind = page.activity.javaClass
        page.activity.application.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            override fun onActivityStarted(on: Activity) {
                if (on.javaClass != kind || shown.get() === on) return
                shown = WeakReference(on)
                said = null
                clock.removeCallbacksAndMessages(null)
                since = SystemClock.uptimeMillis()
                clock.postDelayed({ look(page, on) }, FIRST)
            }

            override fun onActivityCreated(on: Activity, state: Bundle?) {}
            override fun onActivityResumed(on: Activity) {}
            override fun onActivityPaused(on: Activity) {}
            override fun onActivityStopped(on: Activity) {}
            override fun onActivitySaveInstanceState(on: Activity, state: Bundle) {}
            override fun onActivityDestroyed(on: Activity) {
                if (shown.get() === on) clock.removeCallbacksAndMessages(null)
            }
        })
    }

    // The page is there once it has its language, the server's to say (only late, maybe: what was said goes).
    // One with none is the page of an error, and nothing else is coming; with no page at all, it may be.
    private fun look(page: Page, activity: Activity) {
        if (page.first("html[lang]") != null) {
            said?.let { (it.parent as? ViewGroup)?.removeView(it) }
            said = null
            return
        }
        val failed = page.first("#main") != null
        if (said == null && (failed || SystemClock.uptimeMillis() - since > PATIENCE)) said = say(activity)
        clock.postDelayed({ look(page, activity) }, AGAIN)
    }

    private fun say(activity: Activity): View {
        val density = activity.resources.displayMetrics.density
        fun dp(size: Int) = (size * density).toInt()
        // The pages' own colours (routes/+layout.rocx), light or dark as the phone is.
        val night = activity.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val ink = (if (night) 0xffeef1ea else 0xff1d211c).toInt()
        val paper = (if (night) 0xff151814 else 0xfff6f5f0).toInt()
        val accent = (if (night) 0xff51cf66 else 0xff2b8a3e).toInt()
        val onAccent = (if (night) 0xff0b1a0e else 0xffffffff).toInt()
        val polish = Locale.getDefault().language == "pl"
        fun words(text: String, size: Float, bold: Boolean) = TextView(activity).apply {
            this.text = text
            gravity = Gravity.CENTER
            setTextColor(ink)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, size)
            if (bold) setTypeface(typeface, android.graphics.Typeface.BOLD)
        }
        val column = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            isClickable = true
            setBackgroundColor(paper)
            setPadding(dp(24), dp(24), dp(24), dp(24))
            addView(ImageView(activity).apply { setImageDrawable(activity.applicationInfo.loadIcon(activity.packageManager)) }, LinearLayout.LayoutParams(dp(72), dp(72)))
            addView(words(if (polish) "Nie można połączyć się z Plate" else "Plate can't be reached", 22f, true), LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(20) })
            addView(words(if (polish) "Sprawdź, czy telefon ma internet." else "Check that this phone is online.", 16f, false), LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(8) })
            addView(words(if (polish) "Spróbuj ponownie" else "Try again", 17f, true).apply {
                setTextColor(onAccent)
                background = GradientDrawable().apply {
                    setColor(accent)
                    cornerRadius = dp(28).toFloat()
                }
                setPadding(dp(28), dp(14), dp(28), dp(14))
                setOnClickListener { Updates.restart(activity) }
            }, LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(24) })
        }
        activity.findViewById<ViewGroup>(android.R.id.content).addView(column, FrameLayout.LayoutParams(-1, -1))
        return column
    }
}
