package io.github.digster.sonic.core.model

import java.text.Collator

/** What shows and playlists are listed by. */
enum class LibraryOrder {
    /** What was used last, first. */
    RECENTS,

    /** What came into the library last, first. */
    ADDED,

    /** What last had something new, first: a show an episode, a playlist a change. */
    UPDATED,

    /** By name, from A. */
    ALPHABETICAL,
}

/** What sorting asks of a show, a playlist or a folder. Times are epoch milliseconds. */
data class LibrarySortKey(
    val id: String,
    val name: String,
    val addedAt: Long?,
    val usedAt: Long?,
    val updatedAt: Long?,
)

/**
 * The order shows and playlists are listed in, and which way round. The rule and its
 * cases are shared with the Mac (fixtures/library-sort).
 */
data class LibrarySort(
    val order: LibraryOrder = LibraryOrder.RECENTS,
    /** The other way round than the order has by itself. */
    val reversed: Boolean = false,
) {
    /** Whether it goes up: from A to Z, or from the oldest to the latest. */
    val ascending: Boolean get() = (order == LibraryOrder.ALPHABETICAL) != reversed

    /** What choosing [order] leads to: the one already chosen turns round. */
    fun choosing(order: LibraryOrder) = LibrarySort(order, reversed = order == this.order && !reversed)

    /** [items] in this order. */
    fun <T> sorted(
        items: List<T>,
        key: (T) -> LibrarySortKey,
    ): List<T> {
        val names = Collator.getInstance()
        val byName = Comparator<LibrarySortKey> { a, b -> names.compare(a.name, b.name) }
        val order =
            if (order == LibraryOrder.ALPHABETICAL) {
                if (reversed) byName.reversed() else byName
            } else {
                val dates = if (reversed) naturalOrder<Long>() else reverseOrder()
                // What has no date is last, whichever way round.
                compareBy(nullsLast(dates), ::date).then(byName)
            }.then(compareBy(CodePointOrder) { it.id })
        // The keys are made once: a comparison is made many times over.
        return items.map { it to key(it) }.sortedWith { a, b -> order.compare(a.second, b.second) }.map { it.first }
    }

    private fun date(key: LibrarySortKey): Long? =
        when (order) {
            // Following a show, or making a playlist, is using it.
            LibraryOrder.RECENTS -> listOfNotNull(key.addedAt, key.usedAt).maxOrNull()

            LibraryOrder.ADDED -> key.addedAt

            LibraryOrder.UPDATED -> key.updatedAt

            LibraryOrder.ALPHABETICAL -> null
        }
}
