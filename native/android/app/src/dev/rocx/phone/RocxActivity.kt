package dev.rocx.phone

import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import android.view.ViewTreeObserver
import android.view.WindowInsets
import android.widget.ScrollView
import android.window.OnBackInvokedDispatcher

/**
 * The app's one activity: a scrolling screen whose content is the app's root view, made by the
 * applier from the native host's ops. The server is the manifest's `rocx.origin`, or the intent's
 * `origin` extra (`rocx run --origin http://…`).
 */
class RocxActivity : Activity() {
    /** The dev client's loop, when this is the dev client. */
    private var dev: DevClient? = null

    override fun onCreate(saved: Bundle?) {
        super.onCreate(saved)
        val created = SystemClock.uptimeMillis()
        val screen = ScrollView(this)
        screen.isFillViewport = true
        // The window takes the focus a field lets go of (Touches.kt): Android would mark it as focused
        // once a key is pressed (a keyboard's, Back), a grey over the whole page.
        window.decorView.defaultFocusHighlightEnabled = false
        screen.defaultFocusHighlightEnabled = false
        // The system bars: the app draws below them (edge to edge is the default from API 35).
        screen.setOnApplyWindowInsetsListener { view, insets ->
            val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.ime())
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            // The keyboard up (D-139): the focused field kept in view above it.
            if (insets.isVisible(WindowInsets.Type.ime())) view.post { Focus.keepInView(screen) }
            WindowInsets.CONSUMED
        }
        val meta = packageManager.getActivityInfo(componentName, PackageManager.GET_META_DATA).metaData
        val loading = SystemClock.uptimeMillis()
        // The first use of Rocx loads librocx.so.
        Rocx.dev = meta?.getBoolean("rocx.dev") ?: false
        Rocx.applier = Applier(this, screen)
        Rocx.screen = screen
        // The screen's own scroll (D-198), told at most once a frame: what watches where it is on
        // the screen (on:inview, on:passing) hears it.
        var scrollAsked = false
        screen.setOnScrollChangeListener { _, _, _, _, _ ->
            if (!scrollAsked) {
                scrollAsked = true
                screen.postOnAnimation {
                    scrollAsked = false
                    Rocx.event(0, "screen:scroll", "")
                }
            }
        }
        val loaded = SystemClock.uptimeMillis()
        // Navigation (D-138): the cookie jar in the app's files, and back through the app's history
        // before the app closes (Android 13's back callback; onBackPressed before it). HTTPS
        // (D-165): the app's context, for Android's certificate check.
        Rocx.files(filesDir.path, applicationContext)
        // The certificate authorities it was built to trust beside the phone's (`--trust`, D-165).
        for (name in assets.list("rocx").orEmpty()) {
            if (name == "trust.pem" && !Rocx.trust(assets.open("rocx/$name").use { it.readBytes() })) Log.e("rocx", "assets/rocx/trust.pem holds no certificate")
        }
        // Signing in through a browser tab (D-144): the server's handoff path (the manifest's
        // `rocx.handoff`, packages/auth's `/auth/app`; empty: none), and the URI the tab sends the app
        // back by, `<package>:<path>/back` (the intent filter's scheme).
        val handoff = meta?.getString("rocx.handoff") ?: "/auth/app"
        Rocx.ask("handoff", "$handoff\n$packageName:${handoff.trimEnd('/')}/back")
        // Signing in with Google's own account sheet (D-150): the app's sign-in with Google (the
        // manifest's `rocx.google`, rocx's from the app's mobile.properties; empty: none),
        // when the APK has the sheet's part and the phone Credential Manager (Android 14 and later).
        val google = meta?.getString("rocx.google") ?: ""
        if (google.isNotEmpty() && Rocx.hasGoogle()) Rocx.ask("google", google)
        if (Build.VERSION.SDK_INT >= 33) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT) {
                // An app's page half first (D-141: an open menu closed, as Escape closes it).
                if (!Pages.back() && !Rocx.back()) finish()
            }
        }
        if (Rocx.dev) {
            val client = DevClient(this, screen)
            dev = client
            val content = client.layout()
            content.setOnApplyWindowInsetsListener { view, insets ->
                val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.ime())
                view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                WindowInsets.CONSUMED
            }
            screen.setOnApplyWindowInsetsListener(null)
            setContentView(content)
            client.begin(given(intent))
            return
        }
        setContentView(screen)
        val origin = intent.getStringExtra("origin") ?: meta?.getString("rocx.origin") ?: "http://10.0.2.2:8080"
        // Where it opens: `/`, or the intent's `path` extra (`rocx run --path /login`).
        val path = intent.getStringExtra("path") ?: "/"
        // The app's page halves (D-141) start before its first page is asked for.
        Pages.start(this, origin, path)
        val runs = Rocx.started()
        val said = if (runs) Rocx.start(null, origin, path) else Updates.start(this, meta, origin, path)
        if (said.isNotEmpty()) {
            Log.e("rocx", "the app can't start: $said")
            val shown = android.widget.TextView(this)
            shown.text = "This app can't start.\n\n$said"
            screen.removeAllViews()
            screen.addView(shown)
            return
        }
        if (runs) Pages.again()
        // Opened by a browser tab sending the app back (the system ended the app while the tab was
        // open): its ticket, traded once the first page is in.
        returned(intent)
        val started = SystemClock.uptimeMillis()
        screen.viewTreeObserver.addOnPreDrawListener(object : ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                screen.viewTreeObserver.removeOnPreDrawListener(this)
                val drawn = SystemClock.uptimeMillis()
                Log.i("rocx", "first frame: ${drawn - created} ms after onCreate (librocx.so loaded in ${loaded - loading} ms; the app mounted and its first batch applied in ${started - loaded} ms)")
                return true
            }
        })
    }

    /** The app on the screen (D-268): time to look for an update, now and then. */
    override fun onStart() {
        super.onStart()
        Updates.shown()
    }

    override fun onStop() {
        super.onStop()
        Updates.left()
    }

    @Deprecated("Android 13's OnBackInvokedCallback takes it from there")
    override fun onBackPressed() {
        if (!Pages.back() && !Rocx.back()) super.onBackPressed()
    }

    /** A touch goes to what is drawn where it lands, even hanging out of its box; the app's page halves hear `pointerdown` (D-141). */
    override fun dispatchTouchEvent(event: android.view.MotionEvent): Boolean {
        if (Touches.dispatch(this, event)) return true
        return super.dispatchTouchEvent(event)
    }

    /** A hardware keyboard's keys go to the page as a browser's do (D-142). */
    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean {
        if (Keys.dispatch(this, event)) return true
        return super.dispatchKeyEvent(event)
    }

    @Deprecated("the picker's result (D-139), as startActivityForResult gives it")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (!Picker.result(this, requestCode, resultCode, data)) super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // A browser tab sending the app back (D-144): the tab is gone (this activity is the task's
        // root, singleTask), and the app trades its ticket for a session.
        if (returned(intent)) return
        // rocx dev launching the client again, or its page's link, with its server.
        given(intent)?.let { dev?.begin(it) }
    }

    /** Whether `intent` is the app's URI, a browser tab sending it back (D-144), given to the host. */
    private fun returned(intent: android.content.Intent): Boolean {
        val uri = intent.data?.takeIf { it.scheme == packageName } ?: return false
        return Rocx.ask("returned", uri.toString()) == "1"
    }

    /** The server an intent names: rocx dev's `origin` extra, or its page's `rocx-dev://connect?origin=…`. */
    private fun given(intent: android.content.Intent): String? =
        intent.getStringExtra("origin") ?: intent.data?.takeIf { it.scheme == "rocx-dev" }?.getQueryParameter("origin")

    override fun onDestroy() {
        dev?.stop()
        if (Rocx.applier?.activity === this) {
            Rocx.applier = null
            Rocx.screen = null
        }
        super.onDestroy()
        // Closed, not made again: an update that waits starts at the next opening (D-268).
        if (isFinishing) Updates.closed()
    }
}
