// What an app may have from `androidx`, and need not have: this package brings none of it along.
package ai.telenow.sdk.help

import android.view.View
import androidx.appcompat.widget.Toolbar
import androidx.compose.ui.node.RootForTest
import androidx.core.widget.NestedScrollView
import androidx.recyclerview.widget.RecyclerView

internal object Androidx {
    private val list = find { RecyclerView::class.java }
    private val scroll = find { NestedScrollView::class.java }
    private val bar = find { Toolbar::class.java }
    private val compose = find { RootForTest::class.java }

    // The class itself is kept and asked: the compiler leaves out a look at a class that nothing comes of.
    private inline fun find(type: () -> Class<*>): Class<*>? = try { type() } catch (_: NoClassDefFoundError) { null }

    fun isCompose(view: View) = compose?.isInstance(view) == true

    fun isLazy(view: View) = list?.isInstance(view) == true

    fun isToolbar(view: View): Boolean = bar?.isInstance(view) == true

    fun titleOf(view: View): CharSequence? = if (isToolbar(view)) (view as Toolbar).title else null

    /** `false`: it is none of these. */
    fun glide(view: View, x: Int, y: Int): Boolean {
        when {
            isLazy(view) -> (view as RecyclerView).smoothScrollBy(x, y)
            scroll?.isInstance(view) == true -> (view as NestedScrollView).smoothScrollBy(x, y)
            else -> return false
        }
        return true
    }

    fun scrollToEnd(view: View, ahead: Boolean): Boolean {
        if (!isLazy(view)) return false
        val list = view as RecyclerView
        list.scrollToPosition(if (ahead) (list.adapter?.itemCount ?: 1) - 1 else 0)
        return true
    }
}
