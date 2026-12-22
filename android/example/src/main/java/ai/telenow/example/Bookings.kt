// The visits, as an ordinary list of views. Nothing in here knows of the agent, and it can read and use the list all the same.
package ai.telenow.example

import android.content.Context
import android.view.ViewGroup
import android.widget.TextView
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView

fun visitList(context: Context) = RecyclerView(context).apply {
    layoutManager = LinearLayoutManager(context)
    adapter = VisitAdapter()
}

private class VisitAdapter : RecyclerView.Adapter<VisitAdapter.Row>() {
    class Row(val text: TextView) : RecyclerView.ViewHolder(text)

    private val visits = (1..60).map { "Visit $it" }.toMutableList()

    override fun getItemCount() = visits.size

    override fun onCreateViewHolder(list: ViewGroup, type: Int): Row {
        val text = TextView(list.context).apply {
            textSize = 16f
            val room = (16 * resources.displayMetrics.density).toInt()
            setPadding(room, room, room, room)
            layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        }
        return Row(text).also { row ->
            text.setOnClickListener {
                val at = row.bindingAdapterPosition
                if (at == RecyclerView.NO_POSITION) return@setOnClickListener
                visits.removeAt(at)
                notifyItemRemoved(at)
            }
        }
    }

    override fun onBindViewHolder(row: Row, at: Int) { row.text.text = row.text.context.getString(R.string.cancel, visits[at]) }
}
