package com.binoy.macpdf.data.pdf

import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.MacPDFAnnotation
import com.binoy.macpdf.domain.model.MacPDFAnnotationTag
import com.binoy.macpdf.domain.model.MarkupSubtype
import com.binoy.macpdf.domain.model.PdfPoint
import com.binoy.macpdf.domain.model.PdfQuad
import com.binoy.macpdf.domain.model.PdfRect
import com.binoy.macpdf.domain.model.ShapeKind
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
data class MacPDFSavedPageState(
    val version: Int,
    val annotations: List<MacPDFSavedAnnotation>
)

@Serializable
data class MacPDFSavedAnnotation(
    val type: String,
    val bounds: List<Double>,
    val color: List<Double>,
    val interiorColor: List<Double>? = null,
    val lineWidth: Double? = null,
    val tag: String? = null,
    val quads: List<List<Double>>? = null,
    val paths: List<List<List<Double>>>? = null,
    val contents: String? = null,
    val fontSize: Double? = null,
    val fontColor: List<Double>? = null,
    val alignment: Int? = null
)

object MacPDFStateJson {
    @OptIn(ExperimentalSerializationApi::class)
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        explicitNulls = false
    }

    fun encodePageState(annotations: List<MacPDFAnnotation>): ByteArray? {
        val saved = annotations.mapNotNull { serialize(it) }
        if (saved.isEmpty()) return null
        val state = MacPDFSavedPageState(version = 1, annotations = saved)
        return json.encodeToString(MacPDFSavedPageState.serializer(), state).toByteArray(Charsets.UTF_8)
    }

    fun decodePageState(bytes: ByteArray): List<MacPDFAnnotation>? {
        return try {
            val str = bytes.toString(Charsets.UTF_8)
            val state = json.decodeFromString(MacPDFSavedPageState.serializer(), str)
            if (state.version != 1) return null
            state.annotations.mapNotNull { deserialize(it) }
        } catch (_: Exception) {
            null
        }
    }

    fun serialize(ann: MacPDFAnnotation): MacPDFSavedAnnotation? {
        val b = ann.bounds.normalized()
        val boundsArr = listOf(b.minX, b.minY, b.normalizedWidth, b.normalizedHeight)

        return when (ann) {
            is MacPDFAnnotation.Markup -> {
                val quadsArr = ann.quads.map { it.toDoubleList() }
                MacPDFSavedAnnotation(
                    type = ann.typeName,
                    bounds = boundsArr,
                    color = ann.color.toList(),
                    quads = quadsArr
                )
            }
            is MacPDFAnnotation.Shape -> {
                val interiorArr = ann.interiorColor?.let { ic ->
                    if (ic.a > 0.001) ic.toList() else null
                }
                MacPDFSavedAnnotation(
                    type = ann.typeName,
                    bounds = boundsArr,
                    color = ann.color.toList(),
                    interiorColor = interiorArr,
                    lineWidth = ann.lineWidth,
                    tag = ann.tag?.takeIf { it.isNotEmpty() }
                )
            }
            is MacPDFAnnotation.Ink -> {
                val pathsArr = ann.paths.takeIf { it.isNotEmpty() }?.map { poly ->
                    poly.map { pt -> listOf(pt.x, pt.y) }
                }
                MacPDFSavedAnnotation(
                    type = "Ink",
                    bounds = boundsArr,
                    color = ann.color.toList(),
                    lineWidth = ann.lineWidth,
                    tag = ann.tag?.takeIf { it.isNotEmpty() },
                    paths = pathsArr
                )
            }
            is MacPDFAnnotation.FreeText -> {
                // Invariant per SPEC.md §4.2: color MUST be [0,0,0,0] and visible color in fontColor
                MacPDFSavedAnnotation(
                    type = "FreeText",
                    bounds = boundsArr,
                    color = listOf(0.0, 0.0, 0.0, 0.0),
                    lineWidth = 0.0,
                    contents = ann.contents,
                    fontSize = ann.fontSize,
                    fontColor = ann.fontColor.toList(),
                    alignment = ann.alignment
                )
            }
        }
    }

    fun deserialize(s: MacPDFSavedAnnotation): MacPDFAnnotation? {
        if (s.bounds.size != 4) return null
        val bounds = PdfRect(s.bounds[0], s.bounds[1], s.bounds[2], s.bounds[3]).normalized()
        val color = ColorRgba.fromList(s.color) ?: ColorRgba.YELLOW
        val lw = s.lineWidth ?: 2.0

        return when (s.type) {
            "Highlight", "Underline", "StrikeOut" -> {
                val subtype = when (s.type) {
                    "Highlight" -> MarkupSubtype.HIGHLIGHT
                    "Underline" -> MarkupSubtype.UNDERLINE
                    else -> MarkupSubtype.STRIKEOUT
                }
                val parsedQuads = s.quads?.mapNotNull { PdfQuad.fromDoubleList(it) }.orEmpty()
                val effectiveQuads = if (parsedQuads.isNotEmpty()) parsedQuads else listOf(PdfQuad.fromRect(bounds))
                val effectiveColor = if (subtype == MarkupSubtype.HIGHLIGHT) {
                    val op = if (color.a < 0.99) {
                        color.a
                    } else {
                        com.binoy.macpdf.domain.model.AnnotationGeometry.highlightOpacity(color)
                    }
                    color.withAlpha(op)
                } else {
                    color.withAlpha(1.0)
                }
                MacPDFAnnotation.Markup(
                    subtype = subtype,
                    bounds = bounds,
                    color = effectiveColor,
                    quads = effectiveQuads
                )
            }
            "Square", "Circle" -> {
                val kind = if (s.type == "Circle") ShapeKind.CIRCLE else ShapeKind.BOX
                val interior = s.interiorColor?.let { ColorRgba.fromList(it) }?.takeIf { it.a > 0.001 }
                MacPDFAnnotation.Shape(
                    shapeKind = kind,
                    bounds = bounds,
                    color = color,
                    interiorColor = interior,
                    lineWidth = lw,
                    tag = s.tag
                )
            }
            "Ink" -> {
                val paths = s.paths?.mapNotNull { poly ->
                    val pts = poly.mapNotNull { pt ->
                        if (pt.size >= 2) PdfPoint(pt[0], pt[1]) else null
                    }
                    if (pts.isEmpty()) null else pts
                }.orEmpty()
                val effectiveColor = if (MacPDFAnnotationTag.isMarker(s.tag)) {
                    val op = if (color.a < 0.99) {
                        color.a
                    } else {
                        com.binoy.macpdf.domain.model.AnnotationGeometry.markerOpacity(color)
                    }
                    color.withAlpha(op)
                } else {
                    color
                }
                MacPDFAnnotation.Ink(
                    bounds = bounds,
                    color = effectiveColor,
                    lineWidth = lw,
                    tag = s.tag,
                    paths = paths
                )
            }
            "FreeText" -> {
                val fontColor = s.fontColor?.let { ColorRgba.fromList(it) } ?: ColorRgba.BLACK
                MacPDFAnnotation.FreeText(
                    bounds = bounds,
                    contents = s.contents ?: "",
                    fontSize = s.fontSize ?: 16.0,
                    fontColor = fontColor,
                    alignment = s.alignment ?: 0
                )
            }
            else -> null
        }
    }
}
