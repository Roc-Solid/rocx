package dev.rocx.phone

import android.graphics.Rect
import android.view.View
import android.view.ViewGroup
import android.widget.ScrollView

/**
 * The focused field kept in view above the keyboard (D-139), as a browser scrolls a focused input
 * into view when the keyboard comes up: the screen (a ScrollView whose bottom padding is the
 * keyboard's height, RocxActivity's insets) scrolled so the field shows whole, with a margin. A bar
 * the page fixes to the screen's top or bottom (its tabs) is over the page there, so the field is kept
 * clear of it.
 */
object Focus {
    fun keepInView(screen: ScrollView?) {
        val scroller = screen ?: return
        val focused = scroller.findFocus() ?: return
        val rect = Rect()
        focused.getDrawingRect(rect)
        scroller.offsetDescendantRectToMyCoords(focused, rect)
        val margin = (16 * scroller.resources.displayMetrics.density).toInt()
        val bars = bars(scroller)
        val top = scroller.scrollY + scroller.paddingTop + bars.first
        val bottom = scroller.scrollY + scroller.height - scroller.paddingBottom - bars.second
        when {
            rect.height() + 2 * margin > bottom - top -> scroller.smoothScrollBy(0, rect.top - margin - top)
            rect.bottom + margin > bottom -> scroller.smoothScrollBy(0, rect.bottom + margin - bottom)
            rect.top - margin < top -> scroller.smoothScrollBy(0, rect.top - margin - top)
        }
    }

    /** What the app gave the focus (`Browser.focus!`), in the middle of the screen when some of it is off
     * it, as a browser's `focus()` scrolls to it. */
    fun show(screen: ScrollView?, view: View) {
        val scroller = screen ?: return
        if (generateSequence(view.parent) { it.parent }.none { it === scroller }) return
        val rect = Rect()
        view.getDrawingRect(rect)
        scroller.offsetDescendantRectToMyCoords(view, rect)
        val bars = bars(scroller)
        val top = scroller.scrollY + scroller.paddingTop + bars.first
        val bottom = scroller.scrollY + scroller.height - scroller.paddingBottom - bars.second
        if (rect.top < top || rect.bottom > bottom) scroller.smoothScrollBy(0, rect.centerY() - (top + bottom) / 2)
    }

    /** Whether `bar`, on the screen's layer, goes across the screen and takes a small part of it: a dialog, or a button in a corner, isn't one. */
    fun isBar(layer: ViewGroup, bar: View): Boolean =
        bar.width >= layer.width * 3 / 4 && bar.height <= (layer.height - layer.paddingTop - layer.paddingBottom) / 3

    /** How far the page's fixed bars reach in from the top and the bottom of the room it shows in. */
    private fun bars(scroller: ScrollView): Pair<Int, Int> {
        val layer = (scroller.parent as? ViewGroup)?.findViewWithTag<ViewGroup>("rocx:layer") ?: return Pair(0, 0)
        val room = scroller.height - scroller.paddingTop - scroller.paddingBottom
        var above = 0
        var below = 0
        for (at in 0 until layer.childCount) {
            val bar = layer.getChildAt(at)
            if (bar.visibility != View.VISIBLE || !isBar(layer, bar)) continue
            if (bar.top - layer.paddingTop <= 0) above = maxOf(above, bar.height)
            else if (bar.bottom - layer.paddingTop >= room) below = maxOf(below, bar.height)
        }
        return Pair(above, below)
    }
}
