package com.binoy.macpdf.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.Brightness4
import androidx.compose.material.icons.filled.Brightness7
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Save
import androidx.compose.material.icons.filled.SaveAs
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.SystemUpdate
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.binoy.macpdf.domain.model.ReadingTheme

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReaderTopBar(
    documentTitle: String,
    isDirty: Boolean,
    isReadOnly: Boolean,
    canUndo: Boolean,
    canRedo: Boolean,
    readingTheme: ReadingTheme,
    canSaveInPlace: Boolean,
    onBackClick: () -> Unit,
    onUndoClick: () -> Unit,
    onRedoClick: () -> Unit,
    onCycleReadingTheme: () -> Unit,
    onOpenPageGrid: () -> Unit,
    onOpenOutline: () -> Unit,
    onSaveClick: () -> Unit,
    onSaveAsClick: () -> Unit,
    onExportFlattenedClick: () -> Unit,
    onShareClick: () -> Unit,
    onCollapseHudClick: () -> Unit,
    modifier: Modifier = Modifier,
    isLandscape: Boolean = false,
    onCheckUpdatesClick: () -> Unit = {}
) {
    var menuExpanded by remember { mutableStateOf(false) }

    val actionsContent: @Composable () -> Unit = {
        val iconBtnSize = if (isLandscape) 34.dp else 38.dp
        val iconSize = if (isLandscape) 19.dp else 22.dp

        IconButton(
            onClick = onUndoClick,
            enabled = canUndo,
            modifier = Modifier
                .size(iconBtnSize)
                .testTag("btn_undo")
        ) {
            Icon(
                imageVector = Icons.AutoMirrored.Filled.Undo,
                contentDescription = "Undo",
                modifier = Modifier.size(iconSize)
            )
        }

        IconButton(
            onClick = onRedoClick,
            enabled = canRedo,
            modifier = Modifier
                .size(iconBtnSize)
                .testTag("btn_redo")
        ) {
            Icon(
                imageVector = Icons.AutoMirrored.Filled.Redo,
                contentDescription = "Redo",
                modifier = Modifier.size(iconSize)
            )
        }

        IconButton(
            onClick = onCycleReadingTheme,
            modifier = Modifier
                .size(iconBtnSize)
                .testTag("btn_reading_theme")
        ) {
            val themeIcon = when (readingTheme) {
                ReadingTheme.LIGHT -> Icons.Default.Brightness7
                ReadingTheme.DARK -> Icons.Default.Brightness4
                ReadingTheme.SEPIA -> Icons.AutoMirrored.Filled.MenuBook
            }
            Icon(
                imageVector = themeIcon,
                contentDescription = "Reading Theme: ${readingTheme.title}",
                modifier = Modifier.size(iconSize)
            )
        }

        IconButton(
            onClick = onCollapseHudClick,
            modifier = Modifier
                .size(iconBtnSize)
                .testTag("btn_toggle_hud")
        ) {
            Icon(
                imageVector = Icons.Default.KeyboardArrowUp,
                contentDescription = "Hide Toolbar",
                modifier = Modifier.size(iconSize)
            )
        }

        Box {
            IconButton(
                onClick = { menuExpanded = true },
                modifier = Modifier
                    .size(iconBtnSize)
                    .testTag("btn_reader_menu")
            ) {
                Icon(
                    imageVector = Icons.Default.MoreVert,
                    contentDescription = "More Actions",
                    modifier = Modifier.size(iconSize)
                )
            }

            DropdownMenu(
                expanded = menuExpanded,
                onDismissRequest = { menuExpanded = false }
            ) {
                DropdownMenuItem(
                    text = { Text("Outline / Bookmarks") },
                    leadingIcon = {
                        Icon(Icons.AutoMirrored.Filled.List, contentDescription = null)
                    },
                    onClick = {
                        menuExpanded = false
                        onOpenOutline()
                    }
                )
                DropdownMenuItem(
                    text = { Text("Page Grid") },
                    leadingIcon = {
                        Icon(Icons.Default.GridView, contentDescription = null)
                    },
                    onClick = {
                        menuExpanded = false
                        onOpenPageGrid()
                    }
                )
                HorizontalDivider()
                if (!isReadOnly) {
                    if (canSaveInPlace) {
                        DropdownMenuItem(
                            text = { Text("Save") },
                            leadingIcon = {
                                Icon(Icons.Default.Save, contentDescription = null)
                            },
                            onClick = {
                                menuExpanded = false
                                onSaveClick()
                            }
                        )
                    }
                    DropdownMenuItem(
                        text = { Text("Save As…") },
                        leadingIcon = {
                            Icon(Icons.Default.SaveAs, contentDescription = null)
                        },
                        onClick = {
                            menuExpanded = false
                            onSaveAsClick()
                        }
                    )
                    DropdownMenuItem(
                        text = { Text("Export Flattened PDF…") },
                        leadingIcon = {
                            Icon(Icons.Default.SaveAs, contentDescription = null)
                        },
                        onClick = {
                            menuExpanded = false
                            onExportFlattenedClick()
                        }
                    )
                }
                DropdownMenuItem(
                    text = { Text("Share PDF") },
                    leadingIcon = {
                        Icon(Icons.Default.Share, contentDescription = null)
                    },
                    onClick = {
                        menuExpanded = false
                        onShareClick()
                    }
                )
                HorizontalDivider()
                DropdownMenuItem(
                    text = { Text("Check for Updates") },
                    leadingIcon = {
                        Icon(Icons.Default.SystemUpdate, contentDescription = null)
                    },
                    modifier = Modifier.testTag("menu_check_updates"),
                    onClick = {
                        menuExpanded = false
                        onCheckUpdatesClick()
                    }
                )
                DropdownMenuItem(
                    text = { Text("Distraction-Free Mode") },
                    leadingIcon = {
                        Icon(Icons.Default.VisibilityOff, contentDescription = null)
                    },
                    onClick = {
                        menuExpanded = false
                        onCollapseHudClick()
                    }
                )
            }
        }
    }

    if (isLandscape) {
        Surface(
            modifier = modifier
                .fillMaxWidth()
                .testTag("reader_top_bar"),
            color = MaterialTheme.colorScheme.surface.copy(alpha = 0.96f)
        ) {
            Column {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .statusBarsPadding()
                        .displayCutoutPadding()
                        .height(44.dp)
                        .padding(horizontal = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    IconButton(
                        onClick = onBackClick,
                        modifier = Modifier
                            .size(34.dp)
                            .testTag("btn_back_home")
                    ) {
                        Icon(
                            imageVector = Icons.AutoMirrored.Filled.ArrowBack,
                            contentDescription = "Back to Home",
                            modifier = Modifier.size(19.dp)
                        )
                    }

                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.weight(1f)
                    ) {
                        Text(
                            text = documentTitle,
                            style = MaterialTheme.typography.titleSmall,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false)
                        )
                        if (isDirty) {
                            Spacer(modifier = Modifier.width(6.dp))
                            Box(
                                modifier = Modifier
                                    .size(7.dp)
                                    .clip(CircleShape)
                                    .background(MaterialTheme.colorScheme.primary)
                                    .testTag("dirty_indicator")
                            )
                        }
                        if (isReadOnly) {
                            Spacer(modifier = Modifier.width(5.dp))
                            Icon(
                                imageVector = Icons.Default.Lock,
                                contentDescription = "Read-only encrypted PDF",
                                modifier = Modifier.size(13.dp),
                                tint = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }

                    actionsContent()
                }
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            }
        }
    } else {
        Column(modifier = modifier.testTag("reader_top_bar")) {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = MaterialTheme.colorScheme.surface.copy(alpha = 0.96f),
                    titleContentColor = MaterialTheme.colorScheme.onSurface
                ),
                navigationIcon = {
                    IconButton(
                        onClick = onBackClick,
                        modifier = Modifier.testTag("btn_back_home")
                    ) {
                        Icon(
                            imageVector = Icons.AutoMirrored.Filled.ArrowBack,
                            contentDescription = "Back to Home"
                        )
                    }
                },
                title = {
                    Column {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = documentTitle,
                                style = MaterialTheme.typography.titleSmall,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false)
                            )
                            if (isDirty) {
                                Spacer(modifier = Modifier.width(6.dp))
                                Box(
                                    modifier = Modifier
                                        .size(8.dp)
                                        .clip(CircleShape)
                                        .background(MaterialTheme.colorScheme.primary)
                                        .testTag("dirty_indicator")
                                )
                            }
                            if (isReadOnly) {
                                Spacer(modifier = Modifier.width(6.dp))
                                Icon(
                                    imageVector = Icons.Default.Lock,
                                    contentDescription = "Read-only encrypted PDF",
                                    modifier = Modifier.size(14.dp),
                                    tint = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                        Text(
                            text = if (isReadOnly) {
                                "Read-only • ${readingTheme.title}"
                            } else if (isDirty) {
                                "Unsaved edits • ${readingTheme.title}"
                            } else {
                                readingTheme.title
                            },
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                },
                actions = { actionsContent() }
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        }
    }
}
