package ai.telenow.sdk.help

/** An app that is nothing but numbers. */
internal class FakeApp : AroundScreen {
    override var screens = emptyList<AppScreen>()
    override var open: ((String) -> Unit)? = {}
    override var inFront = true
    override var bottom = 800f
    override val density = 1f
    var here: String? = "Home"
    var parts: () -> List<Part> = { emptyList() }
    var looks = 0
    var hidden = 0
    var begun = false
    var ringed: Part? = null

    override fun begins() { begun = true }
    override fun ends() { begun = false }
    override fun hideKeyboard() { hidden++ }
    override fun ring(part: Part?) { ringed = part }
    override fun look(): Seen {
        looks++
        return Seen(here, parts())
    }
}

internal class FakeList(override val key: String, override val box: Box, val end: Float = 1000f, override val lazy: Boolean = false) : Area {
    override val sideways = false
    var offset = 0f
    /** It glides, and is there after it was asked for this many times. */
    var late = 0
    private var goal = 0f
    override fun more(ahead: Boolean): Boolean {
        if (late > 0 && --late == 0) offset = goal
        return if (ahead) offset < end else offset > 0
    }
    override fun scroll(by: Float) { offset = (offset + by).coerceIn(0f, end) }
    override fun scrollToEnd(ahead: Boolean) {
        goal = if (ahead) end else 0f
        if (late == 0) offset = goal
    }
}

internal fun at(top: Float, left: Float = 0f) = Box(left, top, left + 100, top + 40)

internal fun button(label: String, top: Float, left: Float = 0f, areas: List<Area> = emptyList(), press: () -> Unit = {}) =
    Part(label, Kind.BUTTON, label, at(top, left), areas = areas, press = press)

internal fun field(label: String, top: Float, isPrivate: Boolean = false, writes: (String) -> String = { it }, into: (String) -> Unit) =
    Part(label, Kind.FIELD, label, at(top), state = if (isPrivate) emptyList() else listOf("empty"), isPrivate = isPrivate, fill = { text ->
        writes(text).also { into("$label=$it") }
    })

internal fun choice(label: String, top: Float, options: List<String>) =
    Part(label, Kind.CHOICE, label, at(top), state = listOf("empty"), options = options, fill = { it })
