package com.binoy.macpdf.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.GoldenGateTokens
import com.binoy.macpdf.domain.model.MacPDFSwatches
import com.binoy.macpdf.ui.components.ColorPaletteRow
import com.binoy.macpdf.ui.components.SwatchSemantics
import com.binoy.macpdf.ui.theme.GoldenGateTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w412dp-h915dp-xxhdpi")
class ColorSwatchUiTest {
    @get:Rule
    val composeRule = createComposeRule()

    @Test
    fun swatchesRenderOuterRingOnlyWithZeroInnerDot() {
        var selectedColor by mutableStateOf(MacPDFSwatches.all[0].color) // Yellow
        var pickerOpenedCount = 0

        composeRule.setContent {
            GoldenGateTheme {
                ColorPaletteRow(
                    selectedColor = selectedColor,
                    onSelectColor = { selectedColor = it },
                    onOpenCustomPicker = { pickerOpenedCount += 1 }
                )
            }
        }

        // Yellow selected: outer ring active with 2.0 dp gap, NO inner dot
        composeRule.onNodeWithTag("swatch_Yellow")
            .assertIsSelected()
            .assert(SemanticsMatcher.expectValue(SwatchSemantics.HasCenterDot, false))
            .assert(SemanticsMatcher.expectValue(SwatchSemantics.OuterRingActive, true))
            .assert(
                SemanticsMatcher.expectValue(
                    SwatchSemantics.OuterRingGapDp,
                    GoldenGateTokens.SWATCH_SELECTED_GAP_DP
                )
            )

        // All other swatches unselected and zero inner dot
        for (entry in MacPDFSwatches.all.drop(1)) {
            composeRule.onNodeWithTag("swatch_${entry.name}")
                .assertIsNotSelected()
                .assert(SemanticsMatcher.expectValue(SwatchSemantics.HasCenterDot, false))
                .assert(SemanticsMatcher.expectValue(SwatchSemantics.OuterRingActive, false))
        }

        // Unselected rainbow wheel also has zero inner dot
        composeRule.onNodeWithTag("swatch_rainbow_wheel")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Selected, false))
            .assert(SemanticsMatcher.expectValue(SwatchSemantics.HasCenterDot, false))
            .assert(SemanticsMatcher.expectValue(SwatchSemantics.OuterRingActive, false))

        // Tap Blue swatch -> selection switches cleanly
        composeRule.onNodeWithTag("swatch_Blue").performScrollTo().performClick()
        composeRule.waitForIdle()
        assertEquals(MacPDFSwatches.all[5].color, selectedColor)

        composeRule.onNodeWithTag("swatch_Blue")
            .assertIsSelected()
            .assert(SemanticsMatcher.expectValue(SwatchSemantics.OuterRingActive, true))
            .assert(SemanticsMatcher.expectValue(SwatchSemantics.HasCenterDot, false))
        composeRule.onNodeWithTag("swatch_Yellow").assertIsNotSelected()

        // Tap rainbow wheel -> opens custom picker
        composeRule.onNodeWithTag("swatch_rainbow_wheel").performScrollTo().performClick()
        composeRule.waitForIdle()
        assertEquals(1, pickerOpenedCount)
    }

    @Test
    fun customColorActivatesRainbowOuterRingWithZeroCenterDot() {
        val customTeal = ColorRgba(0.15, 0.65, 0.55, 1.0)
        composeRule.setContent {
            GoldenGateTheme {
                ColorPaletteRow(
                    selectedColor = customTeal,
                    onSelectColor = {},
                    onOpenCustomPicker = {}
                )
            }
        }

        for (entry in MacPDFSwatches.all) {
            composeRule.onNodeWithTag("swatch_${entry.name}")
                .assertIsNotSelected()
                .assert(SemanticsMatcher.expectValue(SwatchSemantics.HasCenterDot, false))
        }

        composeRule.onNodeWithTag("swatch_rainbow_wheel")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Selected, true))
            .assert(SemanticsMatcher.expectValue(SwatchSemantics.OuterRingActive, true))
            .assert(
                SemanticsMatcher.expectValue(
                    SwatchSemantics.OuterRingGapDp,
                    GoldenGateTokens.SWATCH_SELECTED_GAP_DP
                )
            )
            .assert(SemanticsMatcher.expectValue(SwatchSemantics.HasCenterDot, false))
    }
}
