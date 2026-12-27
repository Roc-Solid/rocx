package dev.rocx.phone

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.util.Log
import android.view.View
import android.view.ViewTreeObserver

/**
 * The native host (librocx.so: native/core and native/android), as Kotlin sees it. `start` and
 * `event` go to it, on the main thread; it calls `apply` once a flush, with the flush's ops, which
 * the activity's applier walks. The app's Roc is a WebAssembly module it is given (D-267).
 */
object Rocx {
    init {
        System.loadLibrary("rocx")
    }

    /**
     * Whether this is the dev client (`rocx dev --android`, the manifest's `rocx.dev`): the app comes
     * from the dev server (`reload`), where an app's APK has it (`assets/rocx/app.wasm`).
     */
    @Volatile var dev: Boolean = false

    /**
     * An app's: starts `module` (its wasm), or, when it runs already (the activity made again), sends
     * its screen again, `module` unread. "" once it runs, else why not.
     */
    @JvmStatic external fun start(module: ByteArray?, origin: String, path: String): String

    /** Whether the app runs: a start now needs no module. */
    @JvmStatic external fun started(): Boolean

    /** The dev client's: starts a build in place of the last; "" once it runs, else why not. */
    @JvmStatic external fun reload(module: ByteArray, origin: String, path: String): String

    /** The dev client's: the platform it runs apps for, and its Roc compiler. */
    @JvmStatic external fun fingerprint(): String

    /** The dev client's: a line of the log, to logcat and to the dev server (`rocx dev`'s terminal). */
    @JvmStatic external fun log(priority: Int, text: String)

    /** A line of the log (tag `rocx`): the dev client's goes to the dev server too. */
    @JvmStatic fun say(priority: Int, text: String) {
        if (dev) log(priority, text) else Log.println(priority, "rocx", text)
    }

    @JvmStatic external fun send(id: Long, name: String, value: String)

    /** A frame of the display (D-142, [Frames]): whether more are wanted. */
    @JvmStatic external fun tick(frameTimeNanos: Long): Boolean

    /** A hardware keyboard's key (D-142, [Keys]): whether a handler took it. */
    @JvmStatic external fun key(id: Long, name: String, value: String): Boolean

    /** The host wants the display's frames (D-142): something moves. */
    @JvmStatic fun frames() = Frames.want()

    /** The screen's size in dp, less its system bars (D-137: media queries, viewport units, layout). */
    @JvmStatic external fun viewport(width: Float, height: Float)

    /**
     * The host's layout measuring a text view (D-137), on the main thread while it lays a flush out:
     * its size at a width (`mode` 0: at most `width` dp; 1: max-content; 2: min-content), in dp, as
     * two floats' bits in a long (width high).
     */
    @JvmStatic fun measure(id: Long, mode: Int, width: Float): Long {
        val (w, h) = applier?.measure(id, mode, width) ?: Pair(0f, 0f)
        return (java.lang.Float.floatToRawIntBits(w).toLong() shl 32) or (java.lang.Float.floatToRawIntBits(h).toLong() and 0xffffffffL)
    }

    /**
     * What the shell asks the host (D-139), on the main thread: `cookie` (the `cookie` header the
     * app's jar sends to a URL: a video's player), `attr` (`<id>\n<name>`: an element's attribute as
     * `=<value>`, "" when it has none), `reload` (the page again, where it is). "" for nothing.
     */
    @JvmStatic external fun ask(what: String, arg: String): String

    /** A request of the shell's (an element's phone half's), answered by [fetched]. */
    @JvmStatic external fun fetch(token: Long, method: String, url: String, headers: String, body: ByteArray?)

    /** The host's answer to [fetch] (status 0: none came, the body saying why), on the main thread. */
    @JvmStatic fun fetched(token: Long, status: Int, headers: String, body: ByteArray) = Host.answered(token, status, headers, body)

    /** A file input's picker (D-139, [Picker]). */
    @JvmStatic fun pick(view: Long, accept: String, multiple: Boolean): Boolean {
        val activity = applier?.activity ?: return false
        return Picker.open(activity, view, accept, multiple)
    }

    /** An event on a custom element or inside it, for the app's phone half of it ([Elements]). */
    @JvmStatic fun element(view: Long, tag: String, event: String, target: Long, value: String) {
        val activity = applier?.activity ?: return
        Elements.event(activity, view, tag, event, target, value)
    }

    /** The app's page halves (D-141, [Pages]): 0 lets an event on, 1 stops it, 2 holds it. */
    @JvmStatic fun page(hook: String, event: String, target: Long, value: String, submitter: Long, token: Long): Int = Pages.hook(hook, event, target, value, submitter, token)

    /** The screen's density, pixels a CSS px (D-139: `srcset`). */
    @JvmStatic fun density(): Float = applier?.activity?.resources?.displayMetrics?.density ?: 1f

    /** Where files the app may lose are kept (D-139: images, picked files). */
    @JvmStatic fun cacheDir(): String = applier?.activity?.cacheDir?.path ?: ""

    /**
     * Where what outlives the process is kept (the app's files: the cookie jar), and the app's
     * context, whose class loader finds the certificate check's Kotlin half (rustls-platform-verifier's,
     * for `https://`), before `start`.
     */
    @JvmStatic external fun files(dir: String, context: android.content.Context)

    /**
     * Certificate authorities the app trusts beside the phone's (rocx build's `--trust ca.pem`, the
     * APK's `assets/rocx/trust.pem`), before `start`. False when it holds no certificate.
     */
    @JvmStatic external fun trust(pem: ByteArray): Boolean

    /**
     * One of the app's stylesheets compiled at build time (D-156: the APK's `assets/rocx/<name>.rcss`),
     * before `start`: a page's `<link>` to `<name>` is read from it, not fetched and parsed. False
     * when the host can't read it (it fetches that stylesheet instead).
     */
    @JvmStatic external fun sheet(name: String, table: ByteArray): Boolean

    /** Android's back: the app's history's entry before (D-138); false at the first. */
    @JvmStatic external fun back(): Boolean

    /** The scrolling screen (the activity's): kept on the history entry a navigation leaves, and
     * scrolled to the top, or back to where an entry was, after one. */
    var screen: View? = null

    /** How far the screen is scrolled, in dp, as rocx-native's views are measured (D-198). */
    @JvmStatic fun scrollX(): Float = (screen?.scrollX?.toFloat() ?: 0f) / density()

    @JvmStatic fun scrollY(): Float = (screen?.scrollY?.toFloat() ?: 0f) / density()

    /** After the batch that made the page: once it is laid out (its height known), so the scroll
     * isn't cut short. In dp, as `scrollX` and `scrollY` say it. */
    @JvmStatic fun scrollTo(x: Float, y: Float) {
        val view = screen ?: return
        view.viewTreeObserver.addOnPreDrawListener(object : ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                view.viewTreeObserver.removeOnPreDrawListener(this)
                view.scrollTo((x * density()).toInt(), (y * density()).toInt())
                return true
            }
        })
        view.invalidate()
    }

    /** `Browser.call!("focus", …)`'s phone half: the first of these views there is takes the focus,
     * a field's keyboard up. A button can take it in touch mode only for this: one that always could
     * would spend its next tap on taking the focus, and wouldn't be clicked. */
    @JvmStatic fun focus(ids: LongArray): Boolean {
        val view = ids.asList().mapNotNull { applier?.view(it) }.firstOrNull() ?: return false
        val inTouchMode = view.isFocusableInTouchMode
        view.isFocusableInTouchMode = true
        view.requestFocus()
        view.isFocusableInTouchMode = inTouchMode
        if (view is android.widget.EditText) {
            val keyboard = view.context.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager
            keyboard.showSoftInput(view, android.view.inputmethod.InputMethodManager.SHOW_IMPLICIT)
        } else {
            // Once it is laid out: what a handler's writes show has its place only then.
            view.post { Focus.show(screen as? android.widget.ScrollView, view) }
        }
        return true
    }

    /** `Browser.call!("reveal", …)`'s: the first of these views there is scrolled into view. */
    @JvmStatic fun reveal(ids: LongArray): Boolean {
        val view = ids.asList().mapNotNull { applier?.view(it) }.firstOrNull() ?: return false
        view.post { view.requestRectangleOnScreen(android.graphics.Rect(0, 0, view.width, view.height), false) }
        return true
    }

    /** What is elsewhere (another site's page, `mailto:`, `tel:`), opened by the system. */
    @JvmStatic fun open(url: String): Boolean {
        val activity = applier?.activity ?: return false
        return try {
            activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE))
            true
        } catch (_: ActivityNotFoundException) {
            say(Log.WARN, "nothing on this phone opens $url")
            false
        }
    }

    /**
     * A browser tab over the app to sign in through (D-144): a Custom Tab, an ACTION_VIEW intent
     * with the Custom Tabs session extra (a null binder in a Bundle: no androidx needed), started in
     * the app's task, so the activity coming back by the app's URI (`singleTask`) closes it. The
     * phone's default browser if it shows Custom Tabs, else the first that does; without one, the
     * page in a browser ([open]).
     */
    @JvmStatic fun tab(url: String): Boolean {
        val activity = applier?.activity ?: return false
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE)
        val session = Bundle()
        session.putBinder("android.support.customtabs.extra.SESSION", null)
        intent.putExtras(session)
        // Which app opened it (Chrome sends `Referer: android-app://<package>/`, which no web page
        // can): the server takes a transfer ticket only from a tab an app opened.
        intent.putExtra(Intent.EXTRA_REFERRER, Uri.parse("android-app://${activity.packageName}"))
        // The page's title over its address, no share button: it is the app's sign-in.
        intent.putExtra("android.support.customtabs.extra.TITLE_VISIBILITY", 1)
        intent.putExtra("androidx.browser.customtabs.extra.SHARE_STATE", 2)
        tabsBrowser(activity)?.let { intent.setPackage(it) }
        return try {
            activity.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            open(url)
        }
    }

    /**
     * Google's own account sheet (D-150), when the app was built with it (`dev.rocx.google.Google`,
     * a dex of its own, found by name) on a phone that has Credential Manager (Android 14 and
     * later): the class, else none.
     */
    private val googleSheet: Class<*>? by lazy {
        try {
            Class.forName("dev.rocx.google.Google").takeIf { it.getMethod("available").invoke(null) == true }
        } catch (_: Throwable) {
            null
        }
    }

    /** Whether the app can sign in with Google's own account sheet on this phone (D-150). */
    @JvmStatic fun hasGoogle(): Boolean = googleSheet != null

    /**
     * Google's account sheet shown (D-150), asking for an ID token for `clientId` with `nonce`; its
     * outcome comes back to the host (`ask("google-signed", …)`). Whether it could be shown (false:
     * the host signs in through a tab).
     */
    @JvmStatic fun google(clientId: String, nonce: String): Boolean {
        val activity = applier?.activity ?: return false
        val sheet = googleSheet ?: return false
        return try {
            sheet.getMethod("signIn", android.app.Activity::class.java, String::class.java, String::class.java).invoke(null, activity, clientId, nonce) == true
        } catch (failure: Throwable) {
            say(Log.WARN, "Google's sheet failed: ${failure.message}")
            false
        }
    }

    /** The browser that shows Custom Tabs: the default one if it does, else the first that does. */
    private fun tabsBrowser(activity: android.app.Activity): String? {
        val packages = activity.packageManager
        val tabs = packages.queryIntentServices(Intent("android.support.customtabs.action.CustomTabsService"), 0).map { it.serviceInfo.packageName }
        val default = packages.resolveActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com")), PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName
        return if (default != null && default in tabs) default else tabs.firstOrNull()
    }

    /**
     * An event on a view: the handlers run, the flush, and the screen's ops applied, all before
     * this returns. A tap's time is logged (logcat, tag `rocx`).
     */
    @JvmStatic fun event(id: Long, name: String, value: String) {
        val started = System.nanoTime()
        send(id, name, value)
        if (name == "click") say(Log.INFO, "tap on #$id: handled and the screen patched in ${"%.2f".format((System.nanoTime() - started) / 1e6)} ms")
    }

    /**
     * `Browser.call!(name, arg)`'s native half, once a handler is done (`Calls`): whether there is
     * a handler by that name. `arg` is its JSON; `origin` the app's server, a path's.
     */
    @JvmStatic fun call(name: String, arg: String, origin: String): Boolean {
        val activity = applier?.activity ?: return false
        // The app's page halves first (D-141: its scripts' `window.rocxEffects`), then the shell's.
        return Pages.call(name, arg) || Calls.call(activity, name, arg, origin)
    }

    /**
     * `Browser.ask!(name, arg)`'s native half, where Roc asks (D-159, `Calls.answer`): the answer as
     * JSON, or null when the phone has none by that name. `arg` is its JSON. Roc waits for it.
     */
    @JvmStatic fun answer(name: String, arg: String, origin: String): String? {
        val context = applier?.activity ?: return null
        return Calls.answer(context, name, arg, origin)
    }

    /** The app ended and started again (D-268, [Updates]): whether it could be. */
    @JvmStatic fun restart(): Boolean = applier?.activity?.let { Updates.restart(it) } ?: false

    /** The system's languages, most wanted first, as BCP 47 tags with commas (D-164: `Browser.languages!`). */
    @JvmStatic fun languages(): String = android.os.LocaleList.getDefault().toLanguageTags()

    /** The applier the screen's ops go to (the activity's, while there is one). */
    var applier: Applier? = null

    @JvmStatic fun apply(ops: ByteArray) {
        applier?.apply(ops)
    }
}
