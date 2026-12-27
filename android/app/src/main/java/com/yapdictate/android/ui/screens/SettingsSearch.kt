package com.yapdictate.android.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.yapdictate.android.core.SettingEntry
import com.yapdictate.android.core.SettingsIndex
import com.yapdictate.android.core.Trick
import com.yapdictate.android.ui.components.yapSegmentedItemColors

internal class SettingsDoor(val page: SettingsPage, val trick: Trick?)

/** Type what you want to change, and go to where it is. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun SettingsSearch(query: String, onQuery: (String) -> Unit, onOpen: (SettingsDoor) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val keyboard = LocalSoftwareKeyboardController.current
    fun open(entry: SettingEntry) {
        keyboard?.hide()
        onOpen(SettingsDoor(SettingsPage.entries.firstOrNull { it.name == entry.page } ?: SettingsPage.Hub, entry.trick))
    }
    val found = remember(query) { SettingsIndex.find(query) }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        TextField(
            query, onQuery, Modifier.fillMaxWidth(), placeholder = { Text("What do you want to change?") }, leadingIcon = { Icon(Icons.Rounded.Search, null) },
            trailingIcon = { if (query.isNotEmpty()) IconButton({ onQuery("") }) { Icon(Icons.Rounded.Close, "Clear") } },
            singleLine = true, shape = CircleShape, keyboardOptions = KeyboardOptions(imeAction = ImeAction.Go), keyboardActions = KeyboardActions { found.firstOrNull()?.let(::open) },
            colors = TextFieldDefaults.colors(focusedContainerColor = colors.surfaceContainerHigh, unfocusedContainerColor = colors.surfaceContainerHigh, focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent)
        )
        if (query.isNotBlank()) {
            if (found.isEmpty()) Text("Nothing by that name", Modifier.fillMaxWidth().padding(24.dp), style = MaterialTheme.typography.titleMediumEmphasized, color = colors.onSurfaceVariant, textAlign = TextAlign.Center)
            Column(verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
                found.forEachIndexed { i, entry ->
                    SegmentedListItem(
                        onClick = { open(entry) }, shapes = ListItemDefaults.segmentedShapes(i, found.size), colors = yapSegmentedItemColors(),
                        supportingContent = { Text(if (entry.trick != null) "In the Playground" else SettingsPage.entries.first { it.name == entry.page }.title) },
                        trailingContent = { Icon(Icons.Rounded.ChevronRight, null) }
                    ) { Text(entry.title, style = MaterialTheme.typography.titleMediumEmphasized) }
                }
            }
        }
    }
}
