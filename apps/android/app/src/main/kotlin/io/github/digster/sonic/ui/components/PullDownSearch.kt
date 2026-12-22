package io.github.digster.sonic.ui.components

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animate
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.model.SearchTerms
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * A search field that waits above a list, out of sight, until the list is
 * pulled down past its top (as in Spotify) or its button is tapped. It goes
 * again when the list scrolls up, unless it holds text or the cursor.
 *
 * Show it with [PullDownSearch] around the list; open it from a button with [open].
 */
@Stable
class PullDownSearchState(
    initialText: String = "",
    initiallyShown: Boolean = false,
) {
    /** What was typed. */
    var text by mutableStateOf(initialText)
        internal set

    /** [text] as the words to look for. */
    val terms: SearchTerms by derivedStateOf { SearchTerms.of(text) }

    /** How much of the field is on screen, from 0 (none) to 1. */
    internal var shown by mutableFloatStateOf(if (initiallyShown) 1f else 0f)

    /** Whether any of the field is on screen. */
    val isShown: Boolean by derivedStateOf { shown > 0f }

    internal var focused by mutableStateOf(false)

    /** Set by [open]: the field takes the cursor once it is composed. */
    internal var wantsFocus by mutableStateOf(false)

    /** The field's whole height, measured once it is on screen. Read only while handling a drag. */
    internal var heightPx = 0f

    /** The part of the field on screen, for what has to sit below it. */
    internal val shownPx: Int get() = (shown * heightPx).roundToInt()

    /** Bumped by every move, so an animation can tell that a finger took over. */
    private var moves = 0

    /** Shows the field and puts the cursor in it. */
    suspend fun open() {
        wantsFocus = true
        settle(1f)
    }

    /** Empties the field and puts it away. */
    suspend fun close() {
        text = ""
        focused = false
        settle(0f)
    }

    private suspend fun settle(target: Float) {
        val run = ++moves
        animate(shown, target) { value, _ -> if (moves == run) shown = value }
    }

    /** Moves the field by [delta] pixels as far as it goes; gives back what it used. */
    private fun drag(delta: Float): Float {
        if (heightPx <= 0f) return 0f
        val before = shown
        val after = (before + delta / heightPx).coerceIn(0f, 1f)
        if (after == before) return 0f
        moves++
        shown = after
        // All of it at either end, so rounding leaves no sliver for the list to scroll.
        return (after - before) * heightPx
    }

    /**
     * Between the list and whatever is around it. A pull reaches the field only
     * once the list is at its top, and goes on to pull-to-refresh only once the
     * whole field is out: a short pull searches, a long one also refreshes. A
     * fling that runs into the top does neither.
     */
    internal val connection =
        object : NestedScrollConnection {
            override fun onPreScroll(
                available: Offset,
                source: NestedScrollSource,
            ): Offset {
                val putsAway = source == NestedScrollSource.UserInput && available.y < 0 && text.isEmpty() && !focused
                return if (putsAway) Offset(0f, drag(available.y)) else Offset.Zero
            }

            override fun onPostScroll(
                consumed: Offset,
                available: Offset,
                source: NestedScrollSource,
            ): Offset {
                val bringsOut = source == NestedScrollSource.UserInput && available.y > 0
                return if (bringsOut) Offset(0f, drag(available.y)) else Offset.Zero
            }

            /** The finger lifted halfway: go the way that is nearer. */
            override suspend fun onPreFling(available: Velocity): Velocity {
                if (shown > 0f && shown < 1f) settle(if (shown >= 0.5f) 1f else 0f)
                return Velocity.Zero
            }
        }

    companion object {
        val Saver: Saver<PullDownSearchState, Any> =
            listSaver(
                save = { listOf(it.text, it.shown >= 0.5f) },
                restore = { PullDownSearchState(it[0] as String, it[1] as Boolean) },
            )
    }
}

@Composable
fun rememberPullDownSearchState(): PullDownSearchState =
    rememberSaveable(saver = PullDownSearchState.Saver) { PullDownSearchState() }

/** The app bar's button for [state]: for those who do not pull, or cannot. */
@Composable
fun PullDownSearchButton(
    state: PullDownSearchState,
    description: String,
) {
    val scope = rememberCoroutineScope()
    IconButton(onClick = { scope.launch { state.open() } }) {
        Icon(Icons.Filled.Search, contentDescription = description)
    }
}

/**
 * The scroll position for a list that a search narrows: the whole list keeps
 * its own, so it is as it was once the search is over, and what was found
 * starts at its top with every change to the words.
 */
@Composable
fun rememberSearchedListState(terms: SearchTerms): LazyListState {
    val whole = rememberLazyListState()
    val found = remember(terms) { LazyListState() }
    return if (terms.isEmpty) whole else found
}

/** [rememberSearchedListState], for a grid. */
@Composable
fun rememberSearchedGridState(terms: SearchTerms): LazyGridState {
    val whole = rememberLazyGridState()
    val found = remember(terms) { LazyGridState() }
    return if (terms.isEmpty) whole else found
}

/** In place of a list in which nothing matches [text]; [action] offers another way on. */
@Composable
fun NoMatches(
    text: String,
    modifier: Modifier = Modifier,
    action: (@Composable () -> Unit)? = null,
) {
    Column(
        modifier.fillMaxSize().padding(32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            stringResource(R.string.no_matches, text.trim()),
            style = MaterialTheme.typography.titleMedium,
            textAlign = TextAlign.Center,
        )
        action?.invoke()
    }
}

/**
 * [content] (a list) with [state]'s field above it. Put pull-to-refresh, if
 * there is any, around this: see [PullDownSearchState.connection].
 */
@Composable
fun PullDownSearch(
    state: PullDownSearchState,
    placeholder: String,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    // A pull needs the height before the field was ever measured: a text field and its padding.
    if (state.heightPx == 0f) state.heightPx = with(LocalDensity.current) { FIELD_HEIGHT.toPx() }

    fun close() {
        focus.clearFocus()
        scope.launch { state.close() }
    }
    BackHandler(enabled = state.isShown && (state.text.isNotEmpty() || state.focused), onBack = ::close)
    Column(modifier.nestedScroll(state.connection)) {
        if (state.isShown) SearchField(state, placeholder, onClose = ::close)
        Box(Modifier.weight(1f).fillMaxWidth()) { content() }
    }
}

@Composable
private fun SearchField(
    state: PullDownSearchState,
    placeholder: String,
    onClose: () -> Unit,
) {
    val requester = remember { FocusRequester() }
    val focus = LocalFocusManager.current
    LaunchedEffect(state.wantsFocus) {
        if (state.wantsFocus) {
            requester.requestFocus()
            state.wantsFocus = false
        }
    }
    TextField(
        value = state.text,
        onValueChange = { state.text = it },
        placeholder = { Text(placeholder) },
        leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
        trailingIcon = {
            // Empties the field first; an empty one it puts away.
            val empty = state.text.isEmpty()
            IconButton(onClick = { if (empty) onClose() else state.text = "" }) {
                Icon(
                    Icons.Filled.Clear,
                    contentDescription = stringResource(if (empty) R.string.search_close else R.string.search_clear),
                )
            }
        },
        singleLine = true,
        // The list follows every letter, so the key only puts the keyboard away.
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
        shape = CircleShape,
        colors =
            TextFieldDefaults.colors(
                focusedIndicatorColor = Color.Transparent,
                unfocusedIndicatorColor = Color.Transparent,
                disabledIndicatorColor = Color.Transparent,
            ),
        modifier =
            Modifier
                .clipToBounds()
                // It slides down from behind the bar above. Only layout reads how far, so a drag recomposes nothing.
                .layout { measurable, constraints ->
                    val field = measurable.measure(constraints)
                    state.heightPx = field.height.toFloat()
                    layout(field.width, state.shownPx) { field.place(0, state.shownPx - field.height) }
                }.padding(horizontal = 16.dp, vertical = 8.dp)
                .fillMaxWidth()
                .focusRequester(requester)
                .onFocusChanged { state.focused = it.isFocused },
    )
}

private val FIELD_HEIGHT = 72.dp
