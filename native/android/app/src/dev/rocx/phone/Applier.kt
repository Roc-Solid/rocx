package dev.rocx.phone

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.os.Process
import android.os.SystemClock
import android.text.Editable
import android.text.InputType
import android.text.Spanned
import android.text.TextWatcher
import android.text.method.NumberKeyListener
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.CheckBox
import android.widget.CompoundButton
import android.widget.RadioButton
import android.text.InputFilter
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ScrollView
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max
import kotlin.math.min

/**
 * Applies a batch of the native host's ops (native/core/src/native.rs) to Android views: one call
 * a batch. Views are kept by the host's ids. The host lays the views out (D-137: Taffy) and sends
 * each one's frame (FRAME): a box is a [Box], which puts its children where their frames say; text
 * is a [TextBox] (styled runs, measured here for the host's layout: [measure]); a box that scrolls
 * is a ScrollView or a HorizontalScrollView around a [Box] as big as what it holds (EXTENT); an
 * `<svg>` is a [SvgView]; fields and checkboxes are the platform's own. Every view's CSS paint is a
 * [CssPaint]. Fixed views are on the screen's layer, over the page, which scrolls (`screen`).
 */
class Applier(val activity: Activity, private val screen: ViewGroup) {
    private val views = HashMap<Long, View>()
    private val kinds = HashMap<Long, String>()
    /** A scrolling view's content: where its children go. */
    private val contents = HashMap<Long, Box>()
    private val density = activity.resources.displayMetrics.density
    /** While a batch is applied: what the applier does to a field isn't the user's typing. */
    private var applying = false
    /** Another applier has the screen ([leave]). */
    private var replaced = false
    private var batches = 0
    private var rootId = 0L
    private var lastViewport = Pair(0f, 0f)

    init {
        // The screen's size in dp (less its system bars): at once from the window, then from each
        // layout of the screen (insets known, a rotation).
        // The window's size less its system bars, known before the first layout (API 30), so the
        // first render is at the right size and isn't made again once the screen is laid out.
        val window = activity.windowManager.currentWindowMetrics
        val bars = window.windowInsets.getInsetsIgnoringVisibility(android.view.WindowInsets.Type.systemBars())
        viewport((window.bounds.width() - bars.left - bars.right) / density, (window.bounds.height() - bars.top - bars.bottom) / density)
        screen.addOnLayoutChangeListener { view, left, top, right, bottom, _, _, _, _ ->
            val w = (right - left - view.paddingLeft - view.paddingRight) / density
            val h = (bottom - top - view.paddingTop - view.paddingBottom) / density
            if (w > 0f && h > 0f) view.post { viewport(w, h) }
        }
        // Sticky views keep to their edge as the page (or their scroll view) scrolls.
        screen.viewTreeObserver.addOnScrollChangedListener { stick() }
        // Someone asked their phone for no animations (D-142): `prefers-reduced-motion: reduce`.
        Rocx.ask("reduced-motion", if (android.animation.ValueAnimator.areAnimatorsEnabled()) "0" else "1")
        // A new applier (the dev client's next build): the last one's layer goes.
        (screen.parent as? ViewGroup)?.let { parent ->
            for (at in parent.childCount - 1 downTo 0) if (parent.getChildAt(at).tag == "rocx:layer") parent.removeViewAt(at)
        }
    }

    private fun viewport(w: Float, h: Float) {
        if (Pair(w, h) == lastViewport) return
        lastViewport = Pair(w, h)
        Rocx.viewport(w, h)
    }

    /**
     * Another applier takes the screen (the dev client's next build). Its views are taken off while the
     * new build mounts, and one that has the focus says it lost it: to an engine at work, about a view
     * the new build doesn't have. So they say nothing from here on, whatever is still applied here
     * (the last build is asked for a render as the new applier says the screen's size).
     */
    fun leave() {
        replaced = true
        applying = true
    }

    fun apply(ops: ByteArray) {
        val started = SystemClock.uptimeMillis()
        applying = true
        try {
            walk(ByteBuffer.wrap(ops).order(ByteOrder.LITTLE_ENDIAN))
        } finally {
            applying = replaced
        }
        if (stickies.isNotEmpty()) screen.post { stick() }
        // The field the keyboard was up for is gone (a navigation made the page anew): the keyboard
        // goes with it, as a browser's does when the focused field is removed (D-141). What has the
        // focus says itself whether it takes text: a page's field, and a view an app's half put on
        // the page, such as a web view while a field of its page has the focus.
        if (activity.currentFocus?.onCheckIsTextEditor() != true && screen.rootWindowInsets?.isVisible(android.view.WindowInsets.Type.ime()) == true) {
            val keyboard = activity.getSystemService(android.view.inputmethod.InputMethodManager::class.java)
            keyboard?.hideSoftInputFromWindow(screen.windowToken, 0)
        }
        batches++
        // A picture of the whole page, for comparing with a browser's (`--es snapshot <ms>`: that
        // long after the second batch, to the app's external files, page.png, at twice CSS px).
        if (batches == 2) activity.intent?.getStringExtra("snapshot")?.toLongOrNull()?.let { wait -> screen.postDelayed({ snapshot() }, wait) }
        if (batches <= 2) {
            Rocx.say(Log.INFO, "batch $batches: ${ops.size} bytes, ${views.size} views, applied in ${SystemClock.uptimeMillis() - started} ms, ${SystemClock.uptimeMillis() - Process.getStartUptimeMillis()} ms after the process started")
        }
    }

    /** The view the host's id names, if there is one (`Rocx.focus`, `Rocx.reveal`). */
    fun view(id: Long): View? = views[id]

    /** The host's id of a view (0: none of the page's: D-142, the focused one a key goes to). */
    fun idOf(view: View?): Long {
        if (view == null) return 0L
        for ((id, each) in views) if (each === view) return id
        return 0L
    }

    /** Each view with its id (D-141: the element under a finger, [Pages.touched]). */
    fun each(action: (Long, View) -> Unit) = views.forEach(action)

    private fun text(buffer: ByteBuffer): String {
        val bytes = ByteArray(buffer.int)
        buffer.get(bytes)
        return String(bytes, Charsets.UTF_8)
    }

    private fun walk(buffer: ByteBuffer) {
        while (buffer.hasRemaining()) {
            when (val op = buffer.get().toInt()) {
                1 -> {
                    val id = buffer.long
                    val kind = text(buffer)
                    val tag = text(buffer)
                    create(id, kind, tag)
                }
                2 -> {
                    val id = buffer.long
                    val key = text(buffer)
                    set(id, key, text(buffer))
                }
                3 -> {
                    val id = buffer.long
                    val ids = LongArray(buffer.int) { buffer.long }
                    children(id, ids)
                }
                4 -> destroy(buffer.long)
                5 -> root(buffer.long)
                6 -> activity.title = text(buffer)
                7 -> {
                    val id = buffer.long
                    frame(id, buffer.float, buffer.float, buffer.float, buffer.float)
                }
                8 -> {
                    val id = buffer.long
                    extent(id, buffer.float, buffer.float)
                }
                9 -> {
                    val id = buffer.long
                    moved(id, buffer.float, buffer.float, buffer.float, buffer.float)
                }
                10 -> {
                    val id = buffer.long
                    val holes = LongArray(buffer.int) { buffer.long }
                    snapshot(id, holes)
                }
                else -> throw IllegalStateException("rocx: unknown op $op")
            }
        }
    }

    private fun create(id: Long, kind: String, tag: String) {
        val context = activity
        val view: View = when (kind) {
            "box" -> Box(context)
            "text" -> TextBox(context, density)
            "scrolly", "scrollxy" -> ScrollView(context).apply {
                isNestedScrollingEnabled = true
                isVerticalScrollBarEnabled = false
                overScrollMode = View.OVER_SCROLL_IF_CONTENT_SCROLLS
                val content = Box(context)
                if (kind == "scrollxy") {
                    addView(HorizontalScrollView(context).apply {
                        isHorizontalScrollBarEnabled = false
                        addView(content)
                    }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
                } else {
                    addView(content)
                }
                contents[id] = content
            }
            "scrollx" -> HorizontalScrollView(context).apply {
                isHorizontalScrollBarEnabled = false
                overScrollMode = View.OVER_SCROLL_IF_CONTENT_SCROLLS
                val content = Box(context)
                addView(content)
                contents[id] = content
            }
            "input", "textarea" -> EditText(context).apply {
                background = null
                setPadding(0, 0, 0, 0)
                includeFontPadding = false
                if (kind == "input") {
                    isSingleLine = true
                    imeOptions = EditorInfo.IME_ACTION_DONE
                    gravity = Gravity.CENTER_VERTICAL or Gravity.START
                } else {
                    inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
                    gravity = Gravity.TOP or Gravity.START
                }
                addTextChangedListener(object : TextWatcher {
                    override fun beforeTextChanged(text: CharSequence?, start: Int, count: Int, after: Int) {}
                    override fun onTextChanged(text: CharSequence?, start: Int, before: Int, count: Int) {}
                    override fun afterTextChanged(text: Editable?) {
                        if (!applying && fieldTypes[id] !in DateFields.types) Rocx.event(id, "input", text?.toString() ?: "")
                    }
                })
                setOnEditorActionListener { _, _, _ ->
                    Rocx.event(id, "keydown", "Enter")
                    false
                }
                // D-139: `change` when it loses the focus with other text than it had, as a browser's.
                setOnFocusChangeListener { _, focused ->
                    if (applying) return@setOnFocusChangeListener
                    val now = text?.toString() ?: ""
                    if (focused) focusedWith[id] = now else if (focusedWith.remove(id).let { it != null && it != now }) Rocx.event(id, "change", now)
                    if (focused) postDelayed({ Focus.keepInView(Rocx.screen as? ScrollView) }, 250)
                    Rocx.event(id, if (focused) "focus" else "blur", now)
                }
            }
            "checkbox", "radio" -> (if (kind == "radio") RadioButton(context) else CheckBox(context)).apply {
                // A browser's look, as big as its box (D-141).
                ControlDrawable.on(this, kind == "radio")
                setOnCheckedChangeListener { _, checked ->
                    if (!applying) {
                        Rocx.event(id, "click", checked.toString())
                        Rocx.event(id, "input", checked.toString())
                        Rocx.event(id, "change", checked.toString())
                    }
                }
            }
            "select" -> SelectBox(context, density, id)
            "image" -> ImageBox(context, density)
            "video" -> VideoBox(context, density, id)
            "svg" -> SvgView(context)
            "layer" -> Box(context).also { layer ->
                layer.tag = "rocx:layer"
                attachLayer(layer)
            }
            else -> Box(context)
        }
        if (kind != "layer") view.tag = "rocx:$id:<$tag>"
        views[id] = view
        kinds[id] = kind
    }

    /** The screen's layer, over the page and as big as the screen (its system bars' insets kept). */
    private fun attachLayer(layer: Box) {
        val parent = screen.parent as? ViewGroup
        if (parent == null) {
            screen.post { if (layer.parent == null) attachLayer(layer) }
            return
        }
        parent.addView(layer, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        // A bar at the screen's edge is drawn on under the system's (CssPaint): again, as the insets change.
        layer.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> for (at in 0 until layer.childCount) layer.getChildAt(at).invalidate() }
        layer.setPadding(screen.paddingLeft, screen.paddingTop, screen.paddingRight, screen.paddingBottom)
        screen.addOnLayoutChangeListener { view, _, _, _, _, _, _, _, _ ->
            if (layer.paddingTop != view.paddingTop || layer.paddingLeft != view.paddingLeft) layer.setPadding(view.paddingLeft, view.paddingTop, view.paddingRight, view.paddingBottom)
        }
    }

    private fun px(dp: Float): Int = (dp * density + 0.5f).toInt()

    /** The view's CSS paint, made when it first needs one. */
    private fun paintOf(view: View): CssPaint {
        (view.background as? CssPaint)?.let { return it }
        val paint = CssPaint(density)
        view.background = paint
        return paint
    }

    private fun set(id: Long, key: String, value: String) {
        val view = views[id] ?: return
        if (key.startsWith("style.")) {
            style(id, view, key.removePrefix("style."), value)
            if (view is TextBox) view.set(key, value)
            return
        }
        when (key) {
            "text", "runs" -> if (view is TextBox) view.set(key, value)
            "value" -> when {
                view is SelectBox -> view.option(key, value)
                view is EditText && fieldTypes[id] in DateFields.types -> {
                    dateValues[id] = value
                    view.setText(if (value.isEmpty()) "" else DateFields.shown(activity, fieldTypes[id] ?: "date", value))
                }
                // What the app set, unless it is what is typed already: the cursor stays where it was.
                view is EditText && view.text.toString() != value -> {
                    val at = view.selectionEnd
                    // Only what differs: `setText` would end what the keyboard is doing, and a letter
                    // typed meanwhile would be lost (a field that writes each letter as a capital).
                    val now = view.text
                    val same = now.commonPrefixWith(value).length
                    val tail = now.drop(same).commonSuffixWith(value.drop(same)).length
                    now.replace(same, now.length - tail, value, same, value.length - tail)
                    view.setSelection(if (view.hasFocus() && at <= value.length) at else value.length)
                }
            }
            "options" -> if (view is SelectBox) view.option(key, value)
            "dblclick" -> if (value == "true") doubles.add(id) else doubles.remove(id)
            // D-142: a link or a button a keyboard's Tab reaches (not a tap: Android's touch mode),
            // its `focus` and `blur` told to the page (`:focus-visible`), Enter on it a click.
            "focusable" -> if (view !is EditText) {
                val on = value == "true"
                view.isFocusable = on
                view.onFocusChangeListener = if (on) View.OnFocusChangeListener { _, focused -> if (!applying) Rocx.event(id, if (focused) "focus" else "blur", "") } else null
            }
            "maxlength", "readonly", "required", "autofocus", "inputmode", "enterkeyhint", "min", "max", "autocomplete", "autocapitalize", "invalid", "multiple", "appearance" -> field(id, view, key, value)
            "svg" -> if (view is SvgView) view.drawing(value)
            "placeholder" -> if (view is EditText) view.hint = value
            "disabled" -> view.isEnabled = value != "true"
            "checked" -> if (view is CompoundButton) view.isChecked = value == "true"
            "accent" -> if (view is CompoundButton) (view.buttonDrawable as? ControlDrawable)?.let { drawable ->
                drawable.accent = if (value.isEmpty()) null else Color.parseColor(value)
                drawable.invalidateSelf()
            }
            "alt" -> view.contentDescription = value
            // D-161: an element's `aria-label`, what TalkBack says of the view.
            "label" -> view.contentDescription = value.ifEmpty { null }
            "press" -> Press.on(view, value)
            "src", "fit", "position", "natural", "poster", "controls", "muted", "loop", "autoplay" -> when (view) {
                is ImageBox -> view.set(key, value)
                is VideoBox -> view.set(key, value)
            }
            "click" -> if (view !is EditText && view !is CompoundButton && view !is SelectBox) {
                if (value == "true") {
                    view.setOnClickListener {
                        if (applying) return@setOnClickListener
                        Rocx.event(id, "click", "")
                        // A second tap soon after on a view that listens for it: `dblclick` (D-139).
                        val now = SystemClock.uptimeMillis()
                        if (doubles.contains(id) && now - (lastTap[id] ?: 0L) < 350L) {
                            lastTap.remove(id)
                            Rocx.event(id, "dblclick", "")
                        } else {
                            lastTap[id] = now
                        }
                    }
                } else {
                    view.setOnClickListener(null)
                    view.isClickable = false
                }
            }
            // A view that hears a finger's pointer events ([Touches]), with its `touch-action`.
            "pointer" -> if (value.isEmpty()) Touches.pointers.remove(view) else Touches.pointers[view] = value
            // A scroll view whose scroll the app listens to (on:scroll, on:viewport): `scroll` with
            // `top,left` in dp, at most once a frame.
            "watch" -> if (value == "true") {
                var asked = false
                view.setOnScrollChangeListener { scrolled, _, _, _, _ ->
                    if (!asked) {
                        asked = true
                        scrolled.postOnAnimation {
                            asked = false
                            val inner = (scrolled as? ViewGroup)?.getChildAt(0)
                            val left = if (scrolled is HorizontalScrollView) scrolled.scrollX else (inner as? HorizontalScrollView)?.scrollX ?: 0
                            Rocx.event(id, "scroll", "${scrolled.scrollY / density},${left / density}")
                        }
                    }
                }
            } else view.setOnScrollChangeListener(null)
            "canvas" -> CssPaint.colour(value)?.let { colour ->
                Dialogs.dark = Color.red(colour) * 0.299 + Color.green(colour) * 0.587 + Color.blue(colour) * 0.114 < 128
                screen.setBackgroundColor(colour)
                activity.window.decorView.setBackgroundColor(colour)
                // The system bars' icons dark on a light page, light on a dark one.
                val light = (0.299 * Color.red(colour) + 0.587 * Color.green(colour) + 0.114 * Color.blue(colour)) > 150
                val bars = android.view.WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or android.view.WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
                activity.window.insetsController?.setSystemBarsAppearance(if (light) bars else 0, bars)
            }
            "type" -> if (view is EditText) {
                val was = fieldTypes[id]
                fieldTypes[id] = value
                if (value in DateFields.types) {
                    // Opened by a tap (DateFields), never typed in.
                    view.isFocusable = false
                    view.isClickable = true
                    view.setOnClickListener { if (view.isEnabled) DateFields.open(activity, id, value, dateValues[id] ?: "", Pair(fieldProps[id]?.get("min"), fieldProps[id]?.get("max"))) }
                    if (was != value) view.setText(dateValues[id]?.let { DateFields.shown(activity, value, it) } ?: "")
                } else {
                    retype(id, view)
                    if (value == "search") view.imeOptions = EditorInfo.IME_ACTION_SEARCH
                }
            }
        }
    }

    private fun style(id: Long, view: View, name: String, value: String) {
        when (name) {
            "background", "gradient", "border", "borderStyle", "radius", "shadow", "ring", "outline" -> {
                val paint = paintOf(view)
                paint.set(name, value)
                // Corners alone draw nothing, but clip what is inside (an image, a box that clips).
                if (paint.empty && !paint.hasCorners() && view !is EditText) view.background = null
            }
            "clip" -> if (view is Box) view.clip = value == "true" else (contents[id]?.let { view.clipToOutline = value == "true" })
            // D-142: what moves is the host's (motion.rs): each frame of an animation sets these
            // as any change does, at once.
            "opacity" -> view.alpha = value.toFloatOrNull() ?: 1f
            "visibility" -> view.visibility = if (value == "hidden") View.INVISIBLE else View.VISIBLE
            "transform" -> {
                val parts = value.split(" ").mapNotNull { it.toFloatOrNull() }
                val to = if (parts.size == 7) parts else listOf(0f, 0f, 1f, 1f, 0f, view.pivotX / density, view.pivotY / density)
                if (parts.size == 7) cssTranslationY[id] = to[1] * density else cssTranslationY.remove(id)
                view.pivotX = to[5] * density
                view.pivotY = to[6] * density
                view.translationX = to[0] * density
                view.translationY = to[1] * density
                view.scaleX = to[2]
                view.scaleY = to[3]
                view.rotation = to[4]
                if (stickies.containsKey(id)) stick()
            }
            "inset" -> {
                val parts = value.split(" ").mapNotNull { it.toFloatOrNull() }
                if (parts.size == 4) view.setPadding(px(parts[3]), px(parts[0]), px(parts[1]), px(parts[2])) else view.setPadding(0, 0, 0, 0)
            }
            "untouchable" -> if (value == "true") Touches.untouchable.add(view) else Touches.untouchable.remove(view)
            "sticky" -> {
                val parts = value.split(" ")
                if (parts.size == 2) stickies[id] = Pair(parts[0] == "top", parts[1].toFloatOrNull() ?: 0f) else {
                    stickies.remove(id)
                    view.translationY = cssTranslationY[id] ?: 0f
                }
            }
        }
        if (view is EditText) field(view, name, value)
    }

    /** A field's text look: its size, colour, weight, family, hint colour. */
    private fun field(view: EditText, name: String, value: String) {
        when (name) {
            "fontSize" -> value.toFloatOrNull()?.let { view.setTextSize(TypedValue.COMPLEX_UNIT_DIP, it) }
            "color" -> CssPaint.colour(value)?.let { view.setTextColor(it) }
            "hint" -> CssPaint.colour(value)?.let { view.setHintTextColor(it) }
            "fontWeight", "italic", "fontFamily" -> {
                val look = fieldLooks.getOrPut(view) { HashMap() }
                look[name] = value
                val base = when (look["fontFamily"]) {
                    "mono" -> Typeface.MONOSPACE
                    "serif" -> Typeface.SERIF
                    else -> Typeface.SANS_SERIF
                }
                view.typeface = Typeface.create(base, (look["fontWeight"]?.toIntOrNull() ?: 400).coerceIn(1, 1000), look["italic"] == "true")
            }
            "letterSpacing" -> value.toFloatOrNull()?.let { if (view.textSize > 0f) view.letterSpacing = it * density / view.textSize }
            "textAlign" -> view.gravity = (view.gravity and Gravity.VERTICAL_GRAVITY_MASK) or when (value) {
                "center" -> Gravity.CENTER_HORIZONTAL
                "right", "end" -> Gravity.END
                else -> Gravity.START
            }
        }
    }

    /** Each field's type, the HTML value of a date field (it shows the locale's), the text it had
     * when it took the focus (`change` on blur), and the attributes the host set (D-139). */
    private val fieldTypes = HashMap<Long, String>()
    private val dateValues = HashMap<Long, String>()
    private val focusedWith = HashMap<Long, String>()
    private val fieldProps = HashMap<Long, HashMap<String, String>>()
    /** Views with a `dblclick` handler, and when each was last tapped. */
    private val doubles = HashSet<Long>()
    private val lastTap = HashMap<Long, Long>()

    /** The keyboard a field's `type` (and `inputmode`) asks for. */
    private fun inputType(type: String, mode: String?): Int = when (mode) {
        "numeric" -> InputType.TYPE_CLASS_NUMBER
        "decimal" -> InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_DECIMAL
        "tel" -> InputType.TYPE_CLASS_PHONE
        "email" -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS
        "url" -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
        "none" -> InputType.TYPE_NULL
        else -> when (type) {
            "password" -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
            "email" -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS
            "number" -> InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_DECIMAL or InputType.TYPE_NUMBER_FLAG_SIGNED
            "tel" -> InputType.TYPE_CLASS_PHONE
            "url" -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            else -> InputType.TYPE_CLASS_TEXT
        }
    }

    /** An `<input>`'s keyboard, as its attributes are now. As Chrome's on Android: `autocomplete="off"`
     * is one without suggestions, and `autocapitalize` says which letters it starts as capitals. */
    private fun retype(id: Long, view: EditText) {
        if (kinds[id] != "input" || fieldTypes[id] in DateFields.types) return
        val props = fieldProps[id]
        if (props?.get("readonly") == "true") return
        var wanted = inputType(fieldTypes[id] ?: "text", props?.get("inputmode"))
        if (wanted == InputType.TYPE_CLASS_TEXT) {
            if (props?.get("autocomplete") == "off") wanted = wanted or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            wanted = wanted or when (props?.get("autocapitalize")) {
                "characters" -> InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS
                "words" -> InputType.TYPE_TEXT_FLAG_CAP_WORDS
                "sentences", "on" -> InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
                else -> 0
            }
        }
        if (view.inputType != wanted) {
            val decimal = InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_DECIMAL
            if (wanted and decimal == decimal) view.keyListener = Decimals(wanted) else view.inputType = wanted
        }
    }

    /**
     * What a field of decimals takes: digits, a sign, and one decimal point, typed as the keyboard has
     * it. Many keyboards have a comma there in a language that writes one (`1,5`), which Android's own
     * listener drops without a word; the field's value has a point either way, as a browser's
     * `<input type="number">` gives it.
     */
    private class Decimals(private val type: Int) : NumberKeyListener() {
        override fun getInputType(): Int = type
        override fun getAcceptedChars(): CharArray = "0123456789.,-".toCharArray()
        override fun filter(source: CharSequence, start: Int, end: Int, dest: Spanned, dstart: Int, dend: Int): CharSequence? {
            val kept = super.filter(source, start, end, dest, dstart, dend)
            val typed = (kept ?: source.subSequence(start, end)).toString()
            if (',' !in typed) return kept
            val pointed = dest.withIndex().any { (at, each) -> each == '.' && (at < dstart || at >= dend) }
            return typed.replace(",", if (pointed) "" else ".")
        }
    }

    /** A field's attribute (D-139): its length, read-only, the keyboard's Enter key, autofill, its
     * focus on arrival, the message a form that wasn't sent left beside it. */
    private fun field(id: Long, view: View, key: String, value: String) {
        val props = fieldProps.getOrPut(id) { HashMap() }
        if (value.isEmpty()) props.remove(key) else props[key] = value
        if (view is CompoundButton && key == "appearance") {
            // `appearance: none`: the CSS paints it.
            if (value == "none") view.buttonDrawable = null
            return
        }
        if (view !is EditText) return
        when (key) {
            "maxlength" -> view.filters = value.toIntOrNull()?.takeIf { it >= 0 }?.let { arrayOf<InputFilter>(InputFilter.LengthFilter(it)) } ?: arrayOf()
            "readonly" -> if (fieldTypes[id] !in DateFields.types) {
                val readonly = value == "true"
                view.showSoftInputOnFocus = !readonly
                view.isCursorVisible = !readonly
                if (readonly) view.keyListener = null else if (view.keyListener == null) retype(id, view)
            }
            "inputmode", "autocapitalize" -> retype(id, view)
            "enterkeyhint" -> view.imeOptions = when (value) {
                "go" -> EditorInfo.IME_ACTION_GO
                "search" -> EditorInfo.IME_ACTION_SEARCH
                "send" -> EditorInfo.IME_ACTION_SEND
                "next" -> EditorInfo.IME_ACTION_NEXT
                "previous" -> EditorInfo.IME_ACTION_PREVIOUS
                else -> EditorInfo.IME_ACTION_DONE
            }
            "autocomplete" -> {
                when (value) {
                    "email" -> View.AUTOFILL_HINT_EMAIL_ADDRESS
                    "username" -> View.AUTOFILL_HINT_USERNAME
                    "current-password", "new-password" -> View.AUTOFILL_HINT_PASSWORD
                    "name" -> View.AUTOFILL_HINT_NAME
                    "tel" -> View.AUTOFILL_HINT_PHONE
                    "postal-code" -> View.AUTOFILL_HINT_POSTAL_CODE
                    else -> null
                }?.let { view.setAutofillHints(it) }
                retype(id, view)
            }
            "autofocus" -> if (value == "true") view.post {
                if (view.isAttachedToWindow && view.requestFocus()) {
                    val keyboard = activity.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager
                    keyboard.showSoftInput(view, android.view.inputmethod.InputMethodManager.SHOW_IMPLICIT)
                }
            }
            "invalid" -> view.error = value.ifEmpty { null }
        }
    }

    private fun snapshot() {
        val root = views[rootId] ?: return
        val scale = 2f / density
        val bitmap = android.graphics.Bitmap.createBitmap((root.width * scale).toInt().coerceAtLeast(1), (root.height * scale).toInt().coerceAtLeast(1), android.graphics.Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(bitmap)
        (screen.background as? android.graphics.drawable.ColorDrawable)?.let { canvas.drawColor(it.color) }
        canvas.scale(scale, scale)
        root.draw(canvas)
        val file = java.io.File(activity.getExternalFilesDir(null), "page.png")
        file.outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
        Rocx.say(Log.INFO, "snapshot: ${file.path} (${bitmap.width}x${bitmap.height})")
    }

    /** `position: sticky` views: their edge (top or not) and its offset in dp. */
    private val stickies = HashMap<Long, Pair<Boolean, Float>>()
    /** A view's CSS translation, which a sticky one's shift adds to. */
    private val cssTranslationY = HashMap<Long, Float>()

    /**
     * Each sticky view moved to keep `top` (or `bottom`) from its scroll view's edge, within its
     * parent: CSS's sticky positioning, done as the scroll goes.
     */
    private fun stick() {
        for ((id, edge) in stickies) {
            val view = views[id] ?: continue
            // Its place in the content of the nearest scroll view, and its parent's bottom there.
            var y = view.top.toFloat()
            var at: View = view
            var scroller: View? = null
            val parentBottom = ((view.parent as? View)?.height ?: 0).toFloat()
            while (true) {
                val parent = at.parent as? View ?: break
                if (parent is ScrollView) {
                    scroller = parent
                    break
                }
                // Places are in the scroll view's content: its own place in the scroll view (the
                // screen's padding for its system bars) isn't counted.
                val above = parent.parent
                if (above is ScrollView) {
                    scroller = above
                    break
                }
                y += parent.top
                at = parent
            }
            val scrolled = scroller ?: continue
            val top = view.top.toFloat()
            val parentTop = y - top
            val base = cssTranslationY[id] ?: 0f
            val shift = if (edge.first) {
                val want = scrolled.scrollY + edge.second * density - y
                want.coerceIn(0f, max(0f, parentTop + parentBottom - y - view.height))
            } else {
                // `bottom`: kept that far above the scroll view's bottom edge, no higher than its
                // parent's top.
                val visible = scrolled.height - scrolled.paddingTop - scrolled.paddingBottom
                val want = scrolled.scrollY + visible - edge.second * density - (y + view.height)
                want.coerceIn(min(0f, parentTop - y), 0f)
            }
            view.translationY = base + shift
        }
    }

    /** Where a view's children go: a scrolling view's content, or the view. */
    private fun holder(id: Long): ViewGroup? = contents[id] ?: views[id] as? ViewGroup

    private fun children(id: Long, ids: LongArray) {
        val parent = holder(id) ?: return
        var at = 0
        for (childId in ids) {
            val child = views[childId] ?: continue
            if (parent.getChildAt(at) !== child) {
                (child.parent as? ViewGroup)?.removeView(child)
                parent.addView(child, at)
            }
            at++
        }
        while (parent.childCount > at) parent.removeViewAt(parent.childCount - 1)
    }

    private fun frame(id: Long, x: Float, y: Float, w: Float, h: Float) {
        val view = views[id] ?: return
        val frame = view.frame ?: Frame(0, 0, 0, 0)
        // Edges rounded on the screen's pixels, so neighbours meet.
        val left = px(x)
        val top = px(y)
        frame.x = left
        frame.y = top
        frame.width = (px(x + w) - left).coerceAtLeast(0)
        frame.height = (px(y + h) - top).coerceAtLeast(0)
        if (id == rootId) {
            rootFrame = Pair(frame.width, frame.height)
            extentOf(view, frame)
        }
        view.layoutParams = frame
        if (kinds[id] == "layer") view.layoutParams = FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
    }

    private var rootExtent = Pair(0, 0)

    /** The root's own frame's size, as the host's layout last gave it (its extent may be bigger). */
    private var rootFrame = Pair(0, 0)

    /** The root is as big as its frame or what it holds, whichever is bigger: from its own frame each
     * time, so a page that got shorter (a calendar's quiet days hidden) doesn't keep its old length. */
    private fun extentOf(view: View, frame: Frame) {
        frame.width = maxOf(rootFrame.first, rootExtent.first)
        frame.height = maxOf(rootFrame.second, rootExtent.second)
    }

    /**
     * A navigation's view transition (D-142, SNAPSHOT): the screen as it is now (the page left, its
     * fixed layer too) pictured, cleared where its named views are (`view-transition-name`: they
     * stay, live, and show through), and put over everything as view `id`, which the host's frames
     * fade and then take away (DESTROY).
     */
    private fun snapshot(id: Long, holes: LongArray) {
        val started = System.nanoTime()
        views[id]?.let { destroy(id) }
        val parent = screen.parent as? ViewGroup ?: return
        if (parent.width <= 0 || parent.height <= 0) return
        // A recording of the screen's drawing (a display list, which the render thread draws), not
        // its pixels: no raster of the whole page on the main thread.
        val recorded = android.graphics.Picture()
        val canvas = recorded.beginRecording(parent.width, parent.height)
        (screen.background as? android.graphics.drawable.ColorDrawable)?.let { canvas.drawColor(it.color) }
        parent.draw(canvas)
        recorded.endRecording()
        val origin = IntArray(2)
        val at = IntArray(2)
        parent.getLocationInWindow(origin)
        val cut = holes.toList().mapNotNull { hole ->
            val view = views[hole]?.takeIf { it.isShown } ?: return@mapNotNull null
            view.getLocationInWindow(at)
            val left = (at[0] - origin[0]).toFloat()
            val top = (at[1] - origin[1]).toFloat()
            android.graphics.RectF(left, top, left + view.width * view.scaleX, top + view.height * view.scaleY)
        }
        val picture = PagePicture(activity, recorded, cut)
        parent.addView(picture, FrameLayout.LayoutParams(parent.width, parent.height))
        views[id] = picture
        kinds[id] = "page"
        Rocx.say(Log.DEBUG, "the page left pictured in ${"%.2f".format((System.nanoTime() - started) / 1e6)} ms")
    }

    /** The page left (D-142): its drawing replayed, but where its named views are, which show through. */
    private class PagePicture(context: android.content.Context, private val recorded: android.graphics.Picture, private val holes: List<android.graphics.RectF>) : View(context) {
        init {
            isClickable = false
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            tag = "rocx:page"
            // Faded as one picture, on the render thread.
            setLayerType(View.LAYER_TYPE_HARDWARE, null)
        }

        override fun onDraw(canvas: android.graphics.Canvas) {
            canvas.save()
            for (hole in holes) canvas.clipOutRect(hole)
            canvas.drawPicture(recorded)
            canvas.restore()
        }
    }

    /**
     * A frame mid-transition (D-142, MOVE): the view put there and laid out at once, its parent not
     * laid out again (what the change moves around it went to its place already, at its FRAME).
     */
    private fun moved(id: Long, x: Float, y: Float, w: Float, h: Float) {
        val view = views[id] ?: return
        val frame = view.frame
        if (frame == null) {
            frame(id, x, y, w, h)
            return
        }
        val left = px(x)
        val top = px(y)
        frame.x = left
        frame.y = top
        frame.width = (px(x + w) - left).coerceAtLeast(0)
        frame.height = (px(y + h) - top).coerceAtLeast(0)
        val parent = view.parent as? ViewGroup ?: return
        view.measure(View.MeasureSpec.makeMeasureSpec(frame.width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(frame.height, View.MeasureSpec.EXACTLY))
        val at = parent.paddingLeft + left
        val down = parent.paddingTop + top
        view.layout(at, down, at + frame.width, down + frame.height)
    }

    private fun extent(id: Long, w: Float, h: Float) {
        if (id == rootId) {
            rootExtent = Pair(px(w), px(h))
            views[id]?.let { view -> view.frame?.let { frame -> extentOf(view, frame); view.layoutParams = frame } }
            return
        }
        val content = contents[id] ?: return
        content.layoutParams = Frame(0, 0, px(w), px(h))
    }

    /** A text view's size for the host's layout (`Rocx.measure`). */
    fun measure(id: Long, mode: Int, width: Float): Pair<Float, Float> {
        val view = views[id] as? TextBox ?: return Pair(0f, 0f)
        return view.measureText(mode, width)
    }

    private fun destroy(id: Long) {
        val view = views.remove(id) ?: return
        kinds.remove(id)
        fieldTypes.remove(id)
        dateValues.remove(id)
        focusedWith.remove(id)
        fieldProps.remove(id)
        contents.remove(id)
        (view.parent as? ViewGroup)?.removeView(view)
    }

    private fun root(id: Long) {
        val view = views[id] ?: return
        rootId = id
        (view.parent as? ViewGroup)?.removeView(view)
        screen.removeAllViews()
        screen.addView(view)
    }

    /** A field's font properties, as the host last set them. */
    private val fieldLooks = java.util.WeakHashMap<EditText, HashMap<String, String>>()
}
