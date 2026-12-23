package io.github.digster.sonic.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import io.github.digster.sonic.R
import io.github.digster.sonic.core.feed.Funding
import io.github.digster.sonic.core.feed.Person
import io.github.digster.sonic.core.model.SecureAddress

/** Who is behind a show or in an episode, on one line that scrolls sideways; a tap opens a person's page. */
@Composable
fun PeopleRow(
    people: List<Person>,
    modifier: Modifier = Modifier,
) {
    val links = LocalUriHandler.current
    Row(
        modifier.horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        people.forEach { person ->
            val link = person.link
            Row(
                Modifier
                    .clip(CircleShape)
                    .then(if (link != null) Modifier.clickable { links.openUri(link) } else Modifier)
                    .padding(vertical = 4.dp)
                    .padding(end = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Portrait(person)
                Column {
                    Text(person.name, style = MaterialTheme.typography.labelLarge, maxLines = 1)
                    Text(
                        person.role.replaceFirstChar(Char::titlecase),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

/** A person's picture, over their initial, which stays when there is none. */
@Composable
private fun Portrait(person: Person) {
    Box(
        Modifier.size(40.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            person.name.take(1).uppercase(),
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        person.imageUrl?.let {
            AsyncImage(
                SecureAddress.of(it),
                null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.matchParentSize(),
            )
        }
    }
}

/** Opens the publisher's page for supporting the show, or a menu when there are several. */
@Composable
fun SupportButton(
    funding: List<Funding>,
    modifier: Modifier = Modifier,
) {
    val links = LocalUriHandler.current
    var choosing by remember { mutableStateOf(false) }
    val general = stringResource(R.string.support_show)
    Box(modifier) {
        OutlinedButton(
            onClick = { if (funding.size == 1) links.openUri(funding.single().url) else choosing = true },
            contentPadding = ButtonDefaults.ButtonWithIconContentPadding,
        ) {
            Icon(
                Icons.Filled.FavoriteBorder,
                contentDescription = null,
                modifier = Modifier.size(ButtonDefaults.IconSize),
            )
            Text(general, Modifier.padding(start = ButtonDefaults.IconSpacing), maxLines = 1)
        }
        DropdownMenu(expanded = choosing, onDismissRequest = { choosing = false }) {
            funding.forEach { way ->
                // In the publisher's words, which can be any; the address says where it leads without them.
                DropdownMenuItem(text = { Text(way.text ?: way.url) }, onClick = {
                    choosing = false
                    links.openUri(way.url)
                })
            }
        }
    }
}
