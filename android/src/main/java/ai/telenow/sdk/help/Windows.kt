// The windows of the app: its activity, dialogs, menus. Each is a tree of views of its own, and Android has no list of them
// for an app before version 10.
package ai.telenow.sdk.help

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.os.Build
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager.LayoutParams
import android.view.inspector.WindowInspector

internal object Windows {
    /** Those that the user sees, from the back to the front. */
    fun seen(): List<View> = all().filter { it !is Ours && it.isAttachedToWindow && it.isShown && it.windowVisibility == View.VISIBLE }

    private fun all(): List<View> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return WindowInspector.getGlobalWindowViews()
        return try {
            val type = Class.forName("android.view.WindowManagerGlobal")
            val views = type.getDeclaredField("mViews").apply { isAccessible = true }.get(type.getMethod("getInstance").invoke(null))
            (views as? List<*>)?.filterIsInstance<View>() ?: emptyList()
        } catch (_: ReflectiveOperationException) {
            emptyList()
        }
    }

    /** Those that the user can touch: what is behind a dialog or an open menu is not for them now. */
    fun open(seen: List<View>): List<View> = seen.drop(maxOf(0, seen.indexOfLast(::takesAll)))

    private fun takesAll(window: View): Boolean {
        val params = window.layoutParams as? LayoutParams ?: return true
        return params.flags and (LayoutParams.FLAG_NOT_FOCUSABLE or LayoutParams.FLAG_NOT_TOUCH_MODAL or LayoutParams.FLAG_NOT_TOUCHABLE) == 0
    }

    /** An activity or a dialog, and no menu or hint that hangs on one. */
    fun isOwn(window: View) = typeOf(window) in listOf(LayoutParams.TYPE_BASE_APPLICATION, LayoutParams.TYPE_APPLICATION)
    fun isDialog(window: View) = typeOf(window) == LayoutParams.TYPE_APPLICATION
    private fun typeOf(window: View) = (window.layoutParams as? LayoutParams)?.type

    fun contentOf(window: View): ViewGroup? = window.findViewById(android.R.id.content)

    fun activityOf(window: View): Activity? {
        var context: Context? = (contentOf(window)?.getChildAt(0) ?: window).context
        while (context is ContextWrapper) {
            if (context is Activity) return context
            context = context.baseContext
        }
        return null
    }

    /** What the keyboard covers of the window, from below. */
    @Suppress("DEPRECATION")
    fun keyboard(window: View): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) return window.rootWindowInsets?.getInsets(WindowInsets.Type.ime())?.bottom ?: 0
        val insets = window.rootWindowInsets ?: return 0
        // Before, a keyboard was only known by its height.
        return (insets.systemWindowInsetBottom).takeIf { it > insets.stableInsetBottom + 100 * window.resources.displayMetrics.density } ?: 0
    }

    /** The bar with the phone's own buttons. */
    @Suppress("DEPRECATION")
    fun bar(window: View): Int = window.rootWindowInsets?.stableInsetBottom ?: 0
}

/** On the screen of the phone. */
internal fun boxOf(view: View): Box {
    val at = IntArray(2)
    view.getLocationOnScreen(at)
    return Box(at[0].toFloat(), at[1].toFloat(), at[0] + view.width * view.scaleX, at[1] + view.height * view.scaleY)
}

internal fun isIn(view: View, group: View): Boolean {
    var one: Any? = view
    while (one is View) {
        if (one === group) return true
        one = one.parent
    }
    return false
}
