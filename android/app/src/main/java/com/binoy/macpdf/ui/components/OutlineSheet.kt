package com.binoy.macpdf.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.binoy.macpdf.data.pdf.PdfOutlineEntry

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OutlineSheet(
    outline: List<PdfOutlineEntry>,
    onSelectPage: (Int) -> Unit,
    onDismiss: () -> Unit
) {
    val flatEntries = remember(outline) { flattenOutline(outline) }

    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .height(420.dp)
                .padding(horizontal = 16.dp)
        ) {
            Text(
                text = "Table of Contents",
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.padding(bottom = 10.dp)
            )

            if (flatEntries.isEmpty()) {
                Text(
                    text = "This PDF does not contain an outline / table of contents.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(vertical = 24.dp)
                )
            } else {
                LazyColumn(
                    contentPadding = PaddingValues(bottom = 24.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    items(flatEntries) { entry ->
                        val pageIdx = entry.pageIndex
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = pageIdx != null) {
                                    if (pageIdx != null) {
                                        onSelectPage(pageIdx)
                                        onDismiss()
                                    }
                                }
                                .padding(
                                    start = (entry.level.coerceAtMost(5) * 16).dp,
                                    top = 10.dp,
                                    bottom = 10.dp,
                                    end = 8.dp
                                ),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                text = entry.title.ifBlank { "Section" },
                                style = MaterialTheme.typography.bodyMedium,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f)
                            )
                            if (pageIdx != null) {
                                Spacer(modifier = Modifier.width(8.dp))
                                Text(
                                    text = "p. ${pageIdx + 1}",
                                    style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.primary
                                )
                            }
                        }
                        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.45f))
                    }
                }
            }
        }
    }
}

private fun flattenOutline(entries: List<PdfOutlineEntry>): List<PdfOutlineEntry> {
    val result = mutableListOf<PdfOutlineEntry>()
    fun walk(list: List<PdfOutlineEntry>) {
        for (item in list) {
            result.add(item)
            if (item.children.isNotEmpty()) {
                walk(item.children)
            }
        }
    }
    walk(entries)
    return result
}
