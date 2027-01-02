package com.binoy.macpdf.data.pdf

import com.binoy.macpdf.domain.model.AnnotationGeometry
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.MacPDFAnnotation
import com.binoy.macpdf.domain.model.MarkupSubtype
import com.binoy.macpdf.domain.model.PdfPoint
import com.binoy.macpdf.domain.model.PdfRect
import com.binoy.macpdf.domain.model.ShapeKind
import java.io.ByteArrayOutputStream
import java.util.Locale
import java.util.zip.Deflater
import java.util.zip.Inflater
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

fun interface NonWinAnsiTextRenderer {
    /**
     * Renders a [MacPDFAnnotation.FreeText] whose text contains characters outside CP1252/WinAnsi
     * into a 1-page classic-xref PDF (e.g., via PDFBox PDType0Font) so its subsetted font
     * resources and content operators can be embedded into `/MacPDFOv`.
     */
    fun renderToClassicPdf(annotation: MacPDFAnnotation.FreeText, mediaBox: PdfRect): ByteArray?
}

object WinAnsiEncoder {
    private val cp1252Extras: Map<Char, Int> = mapOf(
        '\u20AC' to 0x80, // €
        '\u201A' to 0x82, // ‚
        '\u0192' to 0x83, // ƒ
        '\u201E' to 0x84, // „
        '\u2026' to 0x85, // …
        '\u2020' to 0x86, // †
        '\u2021' to 0x87, // ‡
        '\u02C6' to 0x88, // ˆ
        '\u2030' to 0x89, // ‰
        '\u0160' to 0x8A, // Š
        '\u2039' to 0x8B, // ‹
        '\u0152' to 0x8C, // Œ
        '\u017D' to 0x8E, // Ž
        '\u2018' to 0x91, // ‘
        '\u2019' to 0x92, // ’
        '\u201C' to 0x93, // “
        '\u201D' to 0x94, // ”
        '\u2022' to 0x95, // •
        '\u2013' to 0x96, // –
        '\u2014' to 0x97, // —
        '\u02DC' to 0x98, // ˜
        '\u2122' to 0x99, // ™
        '\u0161' to 0x9A, // š
        '\u203A' to 0x9B, // ›
        '\u0153' to 0x9C, // œ
        '\u017E' to 0x9E, // ž
        '\u0178' to 0x9F  // Ÿ
    )

    fun charToWinAnsiByte(ch: Char): Int? {
        val code = ch.code
        if (code in 0x20..0x7E) return code
        if (code in 0xA0..0xFF) return code
        return cp1252Extras[ch]
    }

    fun isWinAnsiRepresentable(text: String): Boolean {
        for (ch in text) {
            if (ch == '\n' || ch == '\r' || ch == '\t') continue
            if (charToWinAnsiByte(ch) == null) return false
        }
        return true
    }

    fun sanitizeToWinAnsi(text: String): String {
        val sb = StringBuilder(text.length)
        for (ch in text) {
            if (ch == '\n' || ch == '\r') {
                sb.append(ch)
            } else if (ch == '\t') {
                sb.append(' ')
            } else if (charToWinAnsiByte(ch) != null) {
                sb.append(ch)
            } else {
                sb.append('?')
            }
        }
        return sb.toString()
    }

    fun encodePdfLiteral(text: String): String {
        val safe = sanitizeToWinAnsi(text)
        val sb = StringBuilder(safe.length + 8)
        sb.append('(')
        for (ch in safe) {
            val b = charToWinAnsiByte(ch) ?: continue
            when (b) {
                '('.code -> sb.append("\\(")
                ')'.code -> sb.append("\\)")
                '\\'.code -> sb.append("\\\\")
                in 0x20..0x7E -> sb.append(b.toChar())
                else -> sb.append(String.format(Locale.US, "\\%03o", b))
            }
        }
        sb.append(')')
        return sb.toString()
    }
}

object ClassicPdfCodec {
    const val STATE_KEY = "/MacPDFState"
    const val OVERLAY_KEY = "/MacPDFOv"
    const val OVERLAY_FLAG = "/MacPDFOverlay"
    const val WRAPPER_FLAG = "/MacPDFWrapper"

    private const val KAPPA = 0.5522847498

    data class DecodedDualLayer(
        val cleanBaseBytes: ByteArray,
        val annotationsByPage: Map<Int, List<MacPDFAnnotation>>
    )

    data class PdfObj(
        val objNum: Int,
        val gen: Int,
        val rawBytes: ByteArray
    )

    data class ParsedPdf(
        val headerBytes: ByteArray,
        val objects: MutableMap<Int, PdfObj>,
        val trailerBytes: ByteArray,
        val rootObjNum: Int,
        val maxObjNum: Int
    )

    data class LeafPage(
        val objNum: Int,
        val resourcesBytes: ByteArray?,
        val inheritedResourcesBytes: ByteArray?,
        val mediaBoxBytes: ByteArray?,
        val inheritedMediaBoxBytes: ByteArray?
    )

    private data class DictEntry(
        val key: String,
        val keyStart: Int,
        val valStart: Int,
        val valEnd: Int
    )

    private data class TopLevelDict(
        val start: Int,
        val end: Int,
        val entries: List<DictEntry>
    )

    private data class XRefEntry(
        val objNum: Int,
        val gen: Int,
        val offset: Int
    )

    private data class IndirectRef(
        val objNum: Int,
        val gen: Int,
        val endIndex: Int
    )

    fun hasMacPdfState(bytes: ByteArray): Boolean =
        findToken(bytes, STATE_KEY.toByteArray(Charsets.US_ASCII), 0, bytes.size) >= 0

    fun isClassicXrefPdf(bytes: ByteArray): Boolean = parseClassicPdf(bytes) != null

    /**
     * Decodes `/MacPDFState` annotations and strips `/MacPDFState`, `/MacPDFWrapper`,
     * and `/MacPDFOv` from [bytes], returning a clean base PDF ready for re-encoding.
     * Returns `null` if [bytes] does not contain `/MacPDFState` or is not a classic-xref PDF.
     */
    fun decode(bytes: ByteArray): DecodedDualLayer? {
        if (!hasMacPdfState(bytes)) return null
        val pdf = parseClassicPdf(bytes) ?: return null
        val leafPages = collectLeafPages(pdf)
        if (leafPages.isEmpty()) return null

        val objects = pdf.objects
        val annotationsByPage = linkedMapOf<Int, List<MacPDFAnnotation>>()
        var foundAnyState = false

        for ((pageIndex, leaf) in leafPages.withIndex()) {
            val pageObj = objects[leaf.objNum] ?: continue
            val pageDict = extractTopLevelDict(pageObj.rawBytes) ?: continue

            var pageModified = false
            var decodedAnns: List<MacPDFAnnotation>? = null

            val stateEntry = pageDict.entries.firstOrNull { it.key == STATE_KEY }
            if (stateEntry != null) {
                val stateVal = pageObj.rawBytes.copyOfRange(stateEntry.valStart, stateEntry.valEnd)
                val refNum = parseIndirectRefObjNum(stateVal) ?: return null
                val stateObj = objects[refNum] ?: return null
                val rawPayload = extractDecodedStreamBytes(stateObj.rawBytes, objects) ?: return null
                val restored = MacPDFStateJson.decodePageState(rawPayload) ?: return null
                decodedAnns = restored
                foundAnyState = true
                pageModified = true
            }

            if (!decodedAnns.isNullOrEmpty()) {
                annotationsByPage[pageIndex] = decodedAnns
            }

            var cleanedContentsValue: ByteArray? = null
            val cEntry = pageDict.entries.firstOrNull { it.key == "/Contents" }
            if (cEntry != null) {
                val rawContents = pageObj.rawBytes.copyOfRange(cEntry.valStart, cEntry.valEnd)
                val refs = extractContentRefStrings(rawContents, objects)
                val kept = mutableListOf<String>()
                var removedAnyWrapper = false
                for (ref in refs) {
                    val rNum = parseIndirectRefObjNum(ref.toByteArray(Charsets.US_ASCII))
                    val rObj = if (rNum != null) objects[rNum] else null
                    val rDict = if (rObj != null) extractTopLevelDict(rObj.rawBytes) else null
                    if (rDict != null && rDict.entries.any { it.key == WRAPPER_FLAG }) {
                        removedAnyWrapper = true
                        continue
                    }
                    kept.add(ref)
                }
                if (removedAnyWrapper) {
                    pageModified = true
                    cleanedContentsValue = when {
                        kept.isEmpty() -> null
                        kept.size == 1 -> kept[0].toByteArray(Charsets.US_ASCII)
                        else -> ("[ " + kept.joinToString(" ") + " ]").toByteArray(Charsets.US_ASCII)
                    }
                } else {
                    cleanedContentsValue = rawContents
                }
            }

            var updatedInlineResources: ByteArray? = null
            val resEntry = pageDict.entries.firstOrNull { it.key == "/Resources" }
            if (resEntry != null) {
                val resRaw = pageObj.rawBytes.copyOfRange(resEntry.valStart, resEntry.valEnd)
                val resRefNum = parseIndirectRefObjNum(resRaw)
                if (resRefNum != null) {
                    val resObj = objects[resRefNum]
                    val stripped = if (resObj != null) stripOverlayFromResources(resObj.rawBytes, objects) else null
                    if (stripped != null && stripped.first) {
                        pageModified = true
                        updatedInlineResources = stripped.second
                    }
                } else {
                    val stripped = stripOverlayFromResources(resRaw, objects)
                    if (stripped != null && stripped.first) {
                        pageModified = true
                        updatedInlineResources = stripped.second
                    }
                }
            }

            if (pageModified) {
                val rebuilt = ByteArrayOutputStream()
                rebuilt.write("<<".toByteArray(Charsets.US_ASCII))
                for (entry in pageDict.entries) {
                    if (entry.key == STATE_KEY) continue
                    if (entry.key == "/Contents") {
                        if (cleanedContentsValue != null) {
                            rebuilt.write(" /Contents ".toByteArray(Charsets.US_ASCII))
                            rebuilt.write(cleanedContentsValue)
                        }
                        continue
                    }
                    if (entry.key == "/Resources" && updatedInlineResources != null) {
                        rebuilt.write(" /Resources ".toByteArray(Charsets.US_ASCII))
                        rebuilt.write(updatedInlineResources)
                        continue
                    }
                    rebuilt.write(' '.code)
                    rebuilt.write(pageObj.rawBytes, entry.keyStart, entry.valEnd - entry.keyStart)
                }
                rebuilt.write(" >>".toByteArray(Charsets.US_ASCII))

                val full = ByteArrayOutputStream()
                full.write("${leaf.objNum} ${pageObj.gen} obj\n".toByteArray(Charsets.US_ASCII))
                full.write(rebuilt.toByteArray())
                full.write("\nendobj\n".toByteArray(Charsets.US_ASCII))
                objects[leaf.objNum] = PdfObj(leaf.objNum, pageObj.gen, full.toByteArray())
            }
        }

        if (!foundAnyState) return null

        val reachable = collectReachableObjects(pdf.rootObjNum, pdf.trailerBytes, objects)
        val retained = objects.filterKeys { it in reachable }.toMutableMap()

        val cleanBase = assembleClassicPdf(
            headerBytes = pdf.headerBytes,
            objects = retained,
            totalSize = pdf.maxObjNum + 1,
            trailerBytes = pdf.trailerBytes
        ) ?: return null

        return DecodedDualLayer(cleanBase, annotationsByPage)
    }

    /**
     * Encodes [cleanBaseBytes] + [annotationsByPage] into a universal dual-layer PDF
     * (`/MacPDFOv` non-isolated `/BM /Multiply` Form XObject + `/MacPDFWrapper` + optional `/MacPDFState`).
     */
    fun encode(
        cleanBaseBytes: ByteArray,
        annotationsByPage: Map<Int, List<MacPDFAnnotation>>,
        includeEditableState: Boolean = true,
        nonWinAnsiTextRenderer: NonWinAnsiTextRenderer? = null
    ): ByteArray? {
        val basePdf = parseClassicPdf(cleanBaseBytes) ?: return null
        val leafPages = collectLeafPages(basePdf)
        if (leafPages.isEmpty()) return null

        val hasAny = annotationsByPage.values.any { it.isNotEmpty() }
        if (!hasAny) {
            return cleanBaseBytes
        }

        val objects = basePdf.objects.toMutableMap()
        var nextObjNum = basePdf.maxObjNum + 1

        fun allocObjNum(): Int {
            val n = nextObjNum
            nextObjNum += 1
            return n
        }

        fun putObject(objNum: Int, body: ByteArray) {
            val gen = objects[objNum]?.gen ?: 0
            val full = ByteArrayOutputStream(body.size + 32)
            full.write("$objNum $gen obj\n".toByteArray(Charsets.US_ASCII))
            full.write(body)
            if (body.isEmpty() || body.last() != 0x0A.toByte()) {
                full.write(0x0A)
            }
            full.write("endobj\n".toByteArray(Charsets.US_ASCII))
            objects[objNum] = PdfObj(objNum, gen, full.toByteArray())
        }

        // Shared /MacPDFWrapper streams matching macOS byte-for-byte
        val qStartBytes = "q\n".toByteArray(Charsets.US_ASCII)
        val qStartObj = allocObjNum()
        putObject(
            qStartObj,
            makeStreamBody("$WRAPPER_FLAG true /Length ${qStartBytes.size}", qStartBytes)
        )

        val qEndBytes = "\nQ\nq $OVERLAY_KEY Do Q\n".toByteArray(Charsets.US_ASCII)
        val qEndObj = allocObjNum()
        putObject(
            qEndObj,
            makeStreamBody("$WRAPPER_FLAG true /Length ${qEndBytes.size}", qEndBytes)
        )

        for ((pageIndex, leaf) in leafPages.withIndex()) {
            val anns = annotationsByPage[pageIndex].orEmpty()
            if (anns.isEmpty()) continue
            val pageObj = objects[leaf.objNum] ?: continue
            val pageDict = extractTopLevelDict(pageObj.rawBytes) ?: continue
            val mediaBox = extractMediaBox(leaf, objects)

            val overlayStream = buildOverlayFormXObject(
                annotations = anns,
                mediaBox = mediaBox,
                nonWinAnsiTextRenderer = nonWinAnsiTextRenderer,
                objects = objects,
                allocObjNum = ::allocObjNum,
                putObject = ::putObject
            )
            val formObjNum = allocObjNum()
            putObject(formObjNum, overlayStream)

            // Emit a NEW page-local /Resources object so shared indirect /Resources dicts are NEVER mutated
            val effectiveResBytes = resolveEffectiveDictBytes(
                leaf.resourcesBytes ?: leaf.inheritedResourcesBytes,
                objects
            ) ?: "<< >>".toByteArray(Charsets.US_ASCII)

            val newResourcesBytes = mergeXObjectIntoResources(
                resourcesDictBytes = effectiveResBytes,
                key = OVERLAY_KEY,
                value = "$formObjNum 0 R",
                objects = objects
            )
            val newResObjNum = allocObjNum()
            putObject(newResObjNum, newResourcesBytes)

            val contentRefs = mutableListOf<String>()
            val cEntry = pageDict.entries.firstOrNull { it.key == "/Contents" }
            if (cEntry != null) {
                contentRefs.addAll(
                    extractContentRefStrings(
                        pageObj.rawBytes.copyOfRange(cEntry.valStart, cEntry.valEnd),
                        objects
                    )
                )
            }
            val wrappedContents = buildString {
                append("[ ")
                append(qStartObj).append(" 0 R ")
                if (contentRefs.isNotEmpty()) {
                    append(contentRefs.joinToString(" ")).append(" ")
                }
                append(qEndObj).append(" 0 R ]")
            }

            var stateObjNum: Int? = null
            if (includeEditableState) {
                val jsonBytes = MacPDFStateJson.encodePageState(anns)
                if (jsonBytes != null) {
                    val sNum = allocObjNum()
                    putObject(
                        sNum,
                        makeStreamBody("$STATE_KEY true /Length ${jsonBytes.size}", jsonBytes)
                    )
                    stateObjNum = sNum
                }
            }

            val newPageDict = ByteArrayOutputStream()
            newPageDict.write("<<".toByteArray(Charsets.US_ASCII))
            for (entry in pageDict.entries) {
                if (entry.key == "/Resources" || entry.key == "/Contents" || entry.key == STATE_KEY) {
                    continue
                }
                newPageDict.write(' '.code)
                newPageDict.write(pageObj.rawBytes, entry.keyStart, entry.valEnd - entry.keyStart)
            }
            newPageDict.write(" /Resources $newResObjNum 0 R /Contents $wrappedContents".toByteArray(Charsets.US_ASCII))
            if (stateObjNum != null) {
                newPageDict.write(" $STATE_KEY $stateObjNum 0 R".toByteArray(Charsets.US_ASCII))
            }
            newPageDict.write(" >>".toByteArray(Charsets.US_ASCII))
            putObject(leaf.objNum, newPageDict.toByteArray())
        }

        return assembleClassicPdf(
            headerBytes = basePdf.headerBytes,
            objects = objects,
            totalSize = nextObjNum,
            trailerBytes = basePdf.trailerBytes
        )
    }

    // MARK: - Overlay Vector Stream Emitter (/MacPDFOv)

    private fun buildOverlayFormXObject(
        annotations: List<MacPDFAnnotation>,
        mediaBox: PdfRect,
        nonWinAnsiTextRenderer: NonWinAnsiTextRenderer?,
        objects: Map<Int, PdfObj>,
        allocObjNum: () -> Int,
        putObject: (Int, ByteArray) -> Unit
    ): ByteArray {
        val sb = StringBuilder(2048)
        val multiplyAlphas = linkedMapOf<String, Double>()
        var usesNormalGs = false
        var usesWinAnsiHelvetica = false
        val extraFonts = linkedMapOf<String, String>() // fontName -> indirect ref string

        fun gsForMultiply(alpha: Double): String {
            val clamped = alpha.coerceIn(0.0, 1.0)
            val key = String.format(Locale.US, "/GSM_%04d", (clamped * 10000.0).toInt())
            multiplyAlphas.putIfAbsent(key, clamped)
            return key
        }

        fun ensureNormalGs(): String {
            usesNormalGs = true
            return "/GSN"
        }

        val highlights = annotations.filterIsInstance<MacPDFAnnotation.Markup>()
            .filter { it.subtype == MarkupSubtype.HIGHLIGHT }
        val multiplyShapes = annotations.filterIsInstance<MacPDFAnnotation.Shape>()
            .filter { it.isHighlightFill }
        val multiplyMarkers = annotations.filterIsInstance<MacPDFAnnotation.Ink>()
            .filter { it.isMarker }

        val others = annotations.filter { ann ->
            when (ann) {
                is MacPDFAnnotation.Markup -> ann.subtype != MarkupSubtype.HIGHLIGHT
                is MacPDFAnnotation.Shape -> !ann.isHighlightFill
                is MacPDFAnnotation.Ink -> !ann.isMarker
                is MacPDFAnnotation.FreeText -> true
            }
        }

        // 1. Highlights (Multiply)
        for (ann in highlights) {
            val op = if (ann.color.a < 0.99) ann.color.a else AnnotationGeometry.highlightOpacity(ann.color)
            val gsName = gsForMultiply(op)
            sb.append("q\n")
            sb.append("$gsName gs\n")
            sb.append("${fmtColor(ann.color)} rg\n")
            for (quad in ann.quads) {
                val r = quad.boundingRect()
                if (r.normalizedWidth <= 0.2 || r.normalizedHeight <= 0.2) continue
                val pts = listOf(quad.tl, quad.tr, quad.bl, quad.br)
                val isAxisAligned = pts.all {
                    (abs(it.x - r.minX) < 0.6 || abs(it.x - r.maxX) < 0.6) &&
                        (abs(it.y - r.minY) < 0.6 || abs(it.y - r.maxY) < 0.6)
                }
                if (isAxisAligned) {
                    val rad = min(2.5, r.normalizedHeight * 0.16)
                    appendRoundedRectPath(sb, r, rad)
                    sb.append("f\n")
                } else {
                    // Standard PDF quad order: tl, tr, bl, br -> polygon order tl, tr, br, bl
                    sb.append("${fmt(quad.tl.x)} ${fmt(quad.tl.y)} m\n")
                    sb.append("${fmt(quad.tr.x)} ${fmt(quad.tr.y)} l\n")
                    sb.append("${fmt(quad.br.x)} ${fmt(quad.br.y)} l\n")
                    sb.append("${fmt(quad.bl.x)} ${fmt(quad.bl.y)} l\n")
                    sb.append("h f\n")
                }
            }
            sb.append("Q\n")
        }

        // 2. Multiply Shapes
        for (shape in multiplyShapes) {
            appendShapeOps(sb, shape, ::gsForMultiply, ::ensureNormalGs)
        }

        // 3. Multiply Markers
        for (marker in multiplyMarkers) {
            if (marker.paths.isEmpty()) continue
            val op = if (marker.color.a < 0.99) marker.color.a else AnnotationGeometry.markerOpacity(marker.color)
            val gsName = gsForMultiply(op)
            val lw = max(1.0, marker.lineWidth)
            sb.append("q\n")
            sb.append("$gsName gs\n")
            sb.append("${fmtColor(marker.color)} RG\n")
            sb.append("${fmt(lw)} w 1 J 1 j\n")
            appendStrokePolylines(sb, marker.paths)
            sb.append("Q\n")
        }

        // 4-7. Underlines, StrikeOuts, Outline Shapes, Pen Ink, CurvedArrow, FreeText
        for (ann in others) {
            when (ann) {
                is MacPDFAnnotation.Markup -> {
                    val strikeOut = (ann.subtype == MarkupSubtype.STRIKEOUT)
                    val gsName = ensureNormalGs()
                    sb.append("q\n")
                    sb.append("$gsName gs\n")
                    sb.append("${fmtColor(ann.color)} RG 1 J\n")
                    for (quad in ann.quads) {
                        val r = quad.boundingRect()
                        if (r.normalizedWidth <= 0.5) continue
                        val h = r.normalizedHeight
                        val lw = max(1.0, min(3.0, h * 0.08))
                        val y = if (strikeOut) (r.minY + h * 0.48) else (r.minY + max(0.8, lw * 0.6))
                        sb.append("${fmt(lw)} w\n")
                        sb.append("${fmt(r.minX)} ${fmt(y)} m ${fmt(r.maxX)} ${fmt(y)} l S\n")
                    }
                    sb.append("Q\n")
                }
                is MacPDFAnnotation.Shape -> {
                    appendShapeOps(sb, ann, ::gsForMultiply, ::ensureNormalGs)
                }
                is MacPDFAnnotation.Ink -> {
                    if (ann.paths.isEmpty()) continue
                    val gsName = ensureNormalGs()
                    if (ann.isArrow && ann.paths.size >= 2) {
                        val lw = max(1.5, ann.lineWidth)
                        val c = fmtColor(ann.color)
                        sb.append("q\n")
                        sb.append("$gsName gs\n")
                        sb.append("$c RG $c rg\n")
                        sb.append("${fmt(lw)} w 1 J 1 j\n")
                        val shaft = ann.paths[0]
                        if (shaft.size >= 2) {
                            appendStrokePolylines(sb, listOf(shaft))
                        }
                        val head = ann.paths[1]
                        if (head.size >= 3) {
                            sb.append("${fmt(head[0].x)} ${fmt(head[0].y)} m ")
                            sb.append("${fmt(head[1].x)} ${fmt(head[1].y)} l ")
                            sb.append("${fmt(head[2].x)} ${fmt(head[2].y)} l h f\n")
                        }
                        sb.append("Q\n")
                    } else {
                        val lw = max(0.5, ann.lineWidth)
                        sb.append("q\n")
                        sb.append("$gsName gs\n")
                        sb.append("${fmtColor(ann.color)} RG\n")
                        sb.append("${fmt(lw)} w 1 J 1 j\n")
                        appendStrokePolylines(sb, ann.paths)
                        sb.append("Q\n")
                    }
                }
                is MacPDFAnnotation.FreeText -> {
                    val text = ann.contents
                    val b = ann.bounds.normalized()
                    if (text.isEmpty() || b.normalizedWidth <= 1.0 || b.normalizedHeight <= 1.0) continue

                    val isWinAnsi = WinAnsiEncoder.isWinAnsiRepresentable(text)
                    var handledViaType0 = false
                    if (!isWinAnsi && nonWinAnsiTextRenderer != null) {
                        val snippetBytes = nonWinAnsiTextRenderer.renderToClassicPdf(ann, mediaBox)
                        if (snippetBytes != null) {
                            val snippetPdf = parseClassicPdf(snippetBytes)
                            val snippetPage = snippetPdf?.let { collectLeafPages(it).firstOrNull() }
                            val snippetPageObj = snippetPage?.let { snippetPdf.objects[it.objNum] }
                            val snippetPageDict = snippetPageObj?.let { extractTopLevelDict(it.rawBytes) }
                            if (snippetPdf != null && snippetPageObj != null && snippetPageDict != null) {
                                val content = extractSingleStream(snippetPdf, snippetPageObj.rawBytes, snippetPageDict.entries)
                                val resEntry = snippetPageDict.entries.firstOrNull { it.key == "/Resources" }
                                val resRaw = if (resEntry != null) {
                                    snippetPageObj.rawBytes.copyOfRange(resEntry.valStart, resEntry.valEnd)
                                } else {
                                    null
                                }
                                if (content != null && resRaw != null) {
                                    val remap = remapReachableObjects(resRaw, snippetPdf, allocObjNum, putObject)
                                    val remappedRes = rewriteIndirectRefs(resRaw, remap)
                                    val extractedFonts = extractFontEntries(remappedRes, objects)
                                    val fontRename = linkedMapOf<String, String>()
                                    for ((origKey, refVal) in extractedFonts) {
                                        val newKey = "/FU${extraFonts.size + 1}"
                                        extraFonts[newKey] = refVal
                                        fontRename[origKey] = newKey
                                    }
                                    var streamStr = content.first.toString(Charsets.ISO_8859_1)
                                    for ((oldK, newK) in fontRename) {
                                        val pattern = Regex("(?<![A-Za-z0-9_])${Regex.escape(oldK)}(?=[\\s/(\\[<])")
                                        streamStr = pattern.replace(streamStr, newK)
                                    }
                                    val gsName = ensureNormalGs()
                                    sb.append("q\n$gsName gs\n")
                                    sb.append(streamStr)
                                    if (!streamStr.endsWith("\n")) sb.append('\n')
                                    sb.append("Q\n")
                                    handledViaType0 = true
                                }
                            }
                        }
                    }

                    if (!handledViaType0) {
                        usesWinAnsiHelvetica = true
                        val gsName = ensureNormalGs()
                        val contentWidth = max(1.0, b.normalizedWidth - AnnotationGeometry.FREE_TEXT_INSET_X * 2.0)
                        val lines = AnnotationGeometry.wrapTextLines(text, ann.fontSize, contentWidth)
                        val lineHeight = ann.fontSize * 1.2
                        var baselineY = b.maxY - AnnotationGeometry.FREE_TEXT_INSET_Y - ann.fontSize * 0.85

                        sb.append("q\n")
                        sb.append("$gsName gs\n")
                        sb.append("${fmt(b.minX)} ${fmt(b.minY)} ${fmt(b.normalizedWidth)} ${fmt(b.normalizedHeight)} re W n\n")
                        sb.append("${fmtColor(ann.fontColor)} rg\n")
                        sb.append("BT\n")
                        for (line in lines) {
                            val safeLine = WinAnsiEncoder.sanitizeToWinAnsi(line)
                            val lineW = AnnotationGeometry.estimateHelveticaWidth(safeLine, ann.fontSize)
                            val lineX = when (ann.alignment) {
                                1 -> b.minX + AnnotationGeometry.FREE_TEXT_INSET_X + max(0.0, (contentWidth - lineW) * 0.5)
                                2 -> b.maxX - AnnotationGeometry.FREE_TEXT_INSET_X - lineW
                                else -> b.minX + AnnotationGeometry.FREE_TEXT_INSET_X
                            }
                            sb.append("/F1 ${fmt(ann.fontSize)} Tf\n")
                            sb.append("1 0 0 1 ${fmt(lineX)} ${fmt(baselineY)} Tm\n")
                            sb.append("${WinAnsiEncoder.encodePdfLiteral(safeLine)} Tj\n")
                            baselineY -= lineHeight
                        }
                        sb.append("ET\n")
                        sb.append("Q\n")
                    }
                }
            }
        }

        val rawStreamBytes = sb.toString().toByteArray(Charsets.ISO_8859_1)
        val compressed = deflateZlib(rawStreamBytes)
        val useFlate = compressed.size + 24 < rawStreamBytes.size
        val payload = if (useFlate) compressed else rawStreamBytes

        // Build /MacPDFOv Resources (NO /Group on Form XObject!)
        val resSb = StringBuilder("<<")
        if (multiplyAlphas.isNotEmpty() || usesNormalGs) {
            resSb.append(" /ExtGState <<")
            if (usesNormalGs) {
                resSb.append(" /GSN << /Type /ExtGState /BM /Normal /ca 1.0 /CA 1.0 >>")
            }
            for ((k, alpha) in multiplyAlphas) {
                val aStr = fmt(alpha)
                resSb.append(" $k << /Type /ExtGState /BM /Multiply /ca $aStr /CA $aStr >>")
            }
            resSb.append(" >>")
        }
        if (usesWinAnsiHelvetica || extraFonts.isNotEmpty()) {
            resSb.append(" /Font <<")
            if (usesWinAnsiHelvetica) {
                resSb.append(" /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>")
            }
            for ((fontKey, fontRef) in extraFonts) {
                resSb.append(" $fontKey $fontRef")
            }
            resSb.append(" >>")
        }
        resSb.append(" >>")

        val bBoxStr = "[${fmt(mediaBox.minX)} ${fmt(mediaBox.minY)} ${fmt(mediaBox.maxX)} ${fmt(mediaBox.maxY)}]"
        val filterClause = if (useFlate) " /Filter /FlateDecode" else ""
        val dictHeader = "<< /Type /XObject /Subtype /Form /FormType 1 /BBox $bBoxStr /Matrix [1 0 0 1 0 0] $OVERLAY_FLAG true /Resources $resSb$filterClause /Length ${payload.size} >>\nstream\n"
        val out = ByteArrayOutputStream(dictHeader.length + payload.size + 16)
        out.write(dictHeader.toByteArray(Charsets.US_ASCII))
        out.write(payload)
        out.write("\nendstream".toByteArray(Charsets.US_ASCII))
        return out.toByteArray()
    }

    private fun appendShapeOps(
        sb: StringBuilder,
        shape: MacPDFAnnotation.Shape,
        gsForMultiply: (Double) -> String,
        ensureNormalGs: () -> String
    ) {
        val lw = max(0.0, shape.lineWidth)
        val inset = max(1.0, lw / 2.0 + 1.0)
        val r = shape.bounds.normalized().insetBy(inset, inset)
        if (r.normalizedWidth <= 0.5 || r.normalizedHeight <= 0.5) return

        val isCircle = (shape.shapeKind == ShapeKind.CIRCLE)
        val isHighlightFill = shape.isHighlightFill

        sb.append("q\n")
        if (isHighlightFill) {
            val baseFill = shape.interiorColor ?: shape.color
            val op = if (baseFill.a < 0.99) baseFill.a else AnnotationGeometry.shapeHighlightOpacity(baseFill)
            sb.append("${gsForMultiply(op)} gs\n")
            sb.append("${fmtColor(baseFill)} rg\n")
            if (isCircle) {
                appendEllipsePath(sb, r)
                sb.append("f\n")
            } else {
                sb.append("${fmt(r.minX)} ${fmt(r.minY)} ${fmt(r.normalizedWidth)} ${fmt(r.normalizedHeight)} re f\n")
            }
        }

        if (lw > 0.0) {
            val strokeGs = if (isHighlightFill) {
                gsForMultiply(AnnotationGeometry.SHAPE_HIGHLIGHT_STROKE_ALPHA)
            } else {
                ensureNormalGs()
            }
            sb.append("$strokeGs gs\n")
            sb.append("${fmtColor(shape.color)} RG\n")
            sb.append("${fmt(lw)} w\n")
            if (isCircle) {
                appendEllipsePath(sb, r)
                sb.append("S\n")
            } else {
                sb.append("${fmt(r.minX)} ${fmt(r.minY)} ${fmt(r.normalizedWidth)} ${fmt(r.normalizedHeight)} re S\n")
            }
        }
        sb.append("Q\n")
    }

    private fun appendRoundedRectPath(sb: StringBuilder, r: PdfRect, radius: Double) {
        val x0 = r.minX
        val y0 = r.minY
        val x1 = r.maxX
        val y1 = r.maxY
        val rad = min(radius, min(r.normalizedWidth, r.normalizedHeight) * 0.5)
        if (rad <= 0.05) {
            sb.append("${fmt(x0)} ${fmt(y0)} ${fmt(r.normalizedWidth)} ${fmt(r.normalizedHeight)} re\n")
            return
        }
        val c = rad * KAPPA
        sb.append("${fmt(x0 + rad)} ${fmt(y0)} m\n")
        sb.append("${fmt(x1 - rad)} ${fmt(y0)} l\n")
        sb.append("${fmt(x1 - rad + c)} ${fmt(y0)} ${fmt(x1)} ${fmt(y0 + rad - c)} ${fmt(x1)} ${fmt(y0 + rad)} c\n")
        sb.append("${fmt(x1)} ${fmt(y1 - rad)} l\n")
        sb.append("${fmt(x1)} ${fmt(y1 - rad + c)} ${fmt(x1 - rad + c)} ${fmt(y1)} ${fmt(x1 - rad)} ${fmt(y1)} c\n")
        sb.append("${fmt(x0 + rad)} ${fmt(y1)} l\n")
        sb.append("${fmt(x0 + rad - c)} ${fmt(y1)} ${fmt(x0)} ${fmt(y1 - rad + c)} ${fmt(x0)} ${fmt(y1 - rad)} c\n")
        sb.append("${fmt(x0)} ${fmt(y0 + rad)} l\n")
        sb.append("${fmt(x0)} ${fmt(y0 + rad - c)} ${fmt(x0 + rad - c)} ${fmt(y0)} ${fmt(x0 + rad)} ${fmt(y0)} c\n")
        sb.append("h\n")
    }

    /**
     * Exact 4-cubic-Bézier approximation of an axis-aligned ellipse inside [r].
     */
    private fun appendEllipsePath(sb: StringBuilder, r: PdfRect) {
        val cx = r.midX
        val cy = r.midY
        val rx = r.normalizedWidth * 0.5
        val ry = r.normalizedHeight * 0.5
        val ox = rx * KAPPA
        val oy = ry * KAPPA

        sb.append("${fmt(cx + rx)} ${fmt(cy)} m\n")
        sb.append("${fmt(cx + rx)} ${fmt(cy + oy)} ${fmt(cx + ox)} ${fmt(cy + ry)} ${fmt(cx)} ${fmt(cy + ry)} c\n")
        sb.append("${fmt(cx - ox)} ${fmt(cy + ry)} ${fmt(cx - rx)} ${fmt(cy + oy)} ${fmt(cx - rx)} ${fmt(cy)} c\n")
        sb.append("${fmt(cx - rx)} ${fmt(cy - oy)} ${fmt(cx - ox)} ${fmt(cy - ry)} ${fmt(cx)} ${fmt(cy - ry)} c\n")
        sb.append("${fmt(cx + ox)} ${fmt(cy - ry)} ${fmt(cx + rx)} ${fmt(cy - oy)} ${fmt(cx + rx)} ${fmt(cy)} c\n")
        sb.append("h\n")
    }

    private fun appendStrokePolylines(sb: StringBuilder, paths: List<List<PdfPoint>>) {
        for (pts in paths) {
            if (pts.isEmpty()) continue
            sb.append("${fmt(pts[0].x)} ${fmt(pts[0].y)} m\n")
            if (pts.size == 1) {
                sb.append("${fmt(pts[0].x + 0.1)} ${fmt(pts[0].y + 0.1)} l\n")
            } else {
                for (i in 1 until pts.size) {
                    sb.append("${fmt(pts[i].x)} ${fmt(pts[i].y)} l\n")
                }
            }
            sb.append("S\n")
        }
    }

    private fun fmt(v: Double): String = String.format(Locale.US, "%.4f", v)

    private fun fmtColor(c: ColorRgba): String =
        "${fmt(c.r.coerceIn(0.0, 1.0))} ${fmt(c.g.coerceIn(0.0, 1.0))} ${fmt(c.b.coerceIn(0.0, 1.0))}"

    // MARK: - Classic XRef Parser & Assembler

    fun parseClassicPdf(bytes: ByteArray): ParsedPdf? {
        if (bytes.size < 32 ||
            bytes[0] != 0x25.toByte() || bytes[1] != 0x50.toByte() ||
            bytes[2] != 0x44.toByte() || bytes[3] != 0x46.toByte() || bytes[4] != 0x2D.toByte()
        ) {
            return null
        }

        val startXrefOffset = findLastToken(bytes, "startxref".toByteArray(Charsets.US_ASCII), 1024)
        if (startXrefOffset < 0) return null
        val xrefOffset = readInt(bytes, startXrefOffset + 9, bytes.size)?.first ?: return null

        val xrefTok = "xref".toByteArray(Charsets.US_ASCII)
        if (xrefOffset < 0 || xrefOffset + 4 >= bytes.size ||
            !matchBytes(bytes, xrefOffset, xrefTok) ||
            !isPdfDelimiterOrWhitespace(bytes[xrefOffset + 4])
        ) {
            return null
        }

        val trailerIdx = findToken(bytes, "trailer".toByteArray(Charsets.US_ASCII), xrefOffset, startXrefOffset)
        if (trailerIdx < 0) return null

        val trailerBytes = bytes.copyOfRange(trailerIdx, startXrefOffset)
        val tDictStart = findToken(trailerBytes, "<<".toByteArray(Charsets.US_ASCII), 0, trailerBytes.size)
        if (tDictStart < 0) return null
        val tDictEnd = findMatchingDictEnd(trailerBytes, tDictStart, trailerBytes.size) ?: return null
        val tEntries = parseTopLevelDictEntries(trailerBytes, tDictStart, tDictEnd)
        if (tEntries.any { it.key == "/Encrypt" || it.key == "/Prev" || it.key == "/XRefStm" }) {
            return null
        }
        val rootEntry = tEntries.firstOrNull { it.key == "/Root" } ?: return null
        val rootObjNum = parseIndirectRefObjNum(trailerBytes.copyOfRange(rootEntry.valStart, rootEntry.valEnd))
            ?: return null

        val parsedXref = parseXrefTable(bytes, xrefOffset + 4, trailerIdx) ?: return null
        val inUse = parsedXref.first.sortedBy { it.offset }
        if (inUse.isEmpty()) return null

        val firstOffset = inUse[0].offset
        if (firstOffset <= 0 || firstOffset >= xrefOffset) return null
        val headerBytes = bytes.copyOfRange(0, firstOffset)

        val objects = HashMap<Int, PdfObj>(inUse.size * 2)
        var maxObjNum = parsedXref.second

        for (i in inUse.indices) {
            val entry = inUse[i]
            val start = entry.offset
            val rawEnd = if (i + 1 < inUse.size) inUse[i + 1].offset else xrefOffset
            if (start < 0 || start >= rawEnd || rawEnd > bytes.size) return null
            val objBytes = trimObjectSlice(bytes, start, rawEnd)
            objects[entry.objNum] = PdfObj(entry.objNum, entry.gen, objBytes)
            if (entry.objNum > maxObjNum) maxObjNum = entry.objNum
        }

        return ParsedPdf(headerBytes, objects, trailerBytes, rootObjNum, maxObjNum)
    }

    private fun assembleClassicPdf(
        headerBytes: ByteArray,
        objects: Map<Int, PdfObj>,
        totalSize: Int,
        trailerBytes: ByteArray
    ): ByteArray? {
        val out = ByteArrayOutputStream(headerBytes.size + objects.size * 128 + 1024)
        out.write(headerBytes)

        val inUse = BooleanArray(totalSize)
        val offsets = IntArray(totalSize)
        val gens = IntArray(totalSize) { 65535 }
        val freeList = mutableListOf<Int>()

        for (objNum in 0 until totalSize) {
            val obj = objects[objNum]
            if (obj != null) {
                inUse[objNum] = true
                offsets[objNum] = out.size()
                gens[objNum] = obj.gen
                out.write(obj.rawBytes)
                if (obj.rawBytes.isEmpty() || obj.rawBytes.last() != 0x0A.toByte()) {
                    out.write(0x0A)
                }
            } else {
                freeList.add(objNum)
            }
        }

        val nextFree = HashMap<Int, Int>(freeList.size)
        for (idx in freeList.indices) {
            val cur = freeList[idx]
            val nxt = if (idx + 1 < freeList.size) freeList[idx + 1] else 0
            nextFree[cur] = nxt
        }

        val xrefOffset = out.size()
        out.write("xref\n0 $totalSize\n".toByteArray(Charsets.US_ASCII))
        for (objNum in 0 until totalSize) {
            val line = if (inUse[objNum]) {
                String.format(Locale.US, "%010d %05d n \n", offsets[objNum], gens[objNum])
            } else {
                val gen = if (objNum == 0) 65535 else 0
                val nxt = nextFree[objNum] ?: 0
                String.format(Locale.US, "%010d %05d f \n", nxt, gen)
            }
            out.write(line.toByteArray(Charsets.US_ASCII))
        }

        val updatedTrailer = updateTrailerSize(trailerBytes, totalSize) ?: trailerBytes
        out.write(updatedTrailer)
        if (updatedTrailer.isEmpty() || updatedTrailer.last() != 0x0A.toByte()) {
            out.write(0x0A)
        }
        out.write("startxref\n$xrefOffset\n%%EOF\n".toByteArray(Charsets.US_ASCII))
        return out.toByteArray()
    }

    // MARK: - Page Tree Traversal & MediaBox

    fun collectLeafPages(pdf: ParsedPdf): List<LeafPage> {
        val rootObj = pdf.objects[pdf.rootObjNum] ?: return emptyList()
        val rootDict = extractTopLevelDict(rootObj.rawBytes) ?: return emptyList()
        val pagesEntry = rootDict.entries.firstOrNull { it.key == "/Pages" } ?: return emptyList()
        val pagesObjNum = parseIndirectRefObjNum(
            rootObj.rawBytes.copyOfRange(pagesEntry.valStart, pagesEntry.valEnd)
        ) ?: return emptyList()

        val leaves = mutableListOf<LeafPage>()
        val visited = HashSet<Int>()
        walkPageTree(
            nodeNum = pagesObjNum,
            inheritedResources = null,
            inheritedMediaBox = null,
            objects = pdf.objects,
            visited = visited,
            leaves = leaves
        )
        return leaves
    }

    private fun walkPageTree(
        nodeNum: Int,
        inheritedResources: ByteArray?,
        inheritedMediaBox: ByteArray?,
        objects: Map<Int, PdfObj>,
        visited: MutableSet<Int>,
        leaves: MutableList<LeafPage>
    ) {
        if (nodeNum in visited) return
        val obj = objects[nodeNum] ?: return
        val dict = extractTopLevelDict(obj.rawBytes) ?: return
        visited.add(nodeNum)

        val ownRes = dict.entries.firstOrNull { it.key == "/Resources" }
            ?.let { obj.rawBytes.copyOfRange(it.valStart, it.valEnd) }
        val ownMedia = dict.entries.firstOrNull { it.key == "/MediaBox" }
            ?.let { obj.rawBytes.copyOfRange(it.valStart, it.valEnd) }

        val effectiveRes = ownRes ?: inheritedResources
        val effectiveMedia = ownMedia ?: inheritedMediaBox

        val kidsEntry = dict.entries.firstOrNull { it.key == "/Kids" }
        if (kidsEntry != null) {
            val kidsVal = obj.rawBytes.copyOfRange(kidsEntry.valStart, kidsEntry.valEnd)
            val resolvedKids = parseIndirectRefObjNum(kidsVal)?.let { refNum ->
                objects[refNum]?.let { bodyAfterObjHeader(it.rawBytes) }
            } ?: kidsVal
            for (childNum in extractAllIndirectRefObjNums(resolvedKids)) {
                walkPageTree(childNum, effectiveRes, effectiveMedia, objects, visited, leaves)
            }
        } else {
            leaves.add(
                LeafPage(
                    objNum = nodeNum,
                    resourcesBytes = ownRes,
                    inheritedResourcesBytes = inheritedResources,
                    mediaBoxBytes = ownMedia,
                    inheritedMediaBoxBytes = inheritedMediaBox
                )
            )
        }
    }

    private fun extractMediaBox(leaf: LeafPage, objects: Map<Int, PdfObj>): PdfRect {
        val raw = leaf.mediaBoxBytes ?: leaf.inheritedMediaBoxBytes
        if (raw != null) {
            val resolved = parseIndirectRefObjNum(raw)?.let { refNum ->
                objects[refNum]?.let { bodyAfterObjHeader(it.rawBytes) }
            } ?: raw
            val nums = parseNumberArray(resolved)
            if (nums.size >= 4) {
                return PdfRect.fromMinMax(
                    min(nums[0], nums[2]),
                    min(nums[1], nums[3]),
                    max(nums[0], nums[2]),
                    max(nums[1], nums[3])
                )
            }
        }
        return PdfRect(0.0, 0.0, 612.0, 792.0)
    }

    private fun parseNumberArray(bytes: ByteArray): List<Double> {
        val str = bytes.toString(Charsets.ISO_8859_1)
            .replace("[", " ")
            .replace("]", " ")
        return str.trim()
            .split(Regex("\\s+"))
            .mapNotNull { it.toDoubleOrNull() }
    }

    // MARK: - Overlay Extraction & Resource Merging

    private fun extractSingleStream(
        ovPdf: ParsedPdf,
        pageDictBytes: ByteArray,
        entries: List<DictEntry>
    ): Pair<ByteArray, ByteArray?>? {
        val cEntry = entries.firstOrNull { it.key == "/Contents" } ?: return null
        val cVal = pageDictBytes.copyOfRange(cEntry.valStart, cEntry.valEnd)
        val refs = extractContentRefStrings(cVal, ovPdf.objects)
        if (refs.isEmpty()) return null
        val combined = ByteArrayOutputStream()
        for (ref in refs) {
            val rNum = parseIndirectRefObjNum(ref.toByteArray(Charsets.US_ASCII)) ?: return null
            val sObj = ovPdf.objects[rNum] ?: return null
            val decoded = extractDecodedStreamBytes(sObj.rawBytes, ovPdf.objects) ?: return null
            combined.write(decoded)
            combined.write(0x0A)
        }
        return combined.toByteArray() to null
    }

    private fun extractFontEntries(resourcesBytes: ByteArray, objects: Map<Int, PdfObj>): List<Pair<String, String>> {
        val resolvedRes = resolveEffectiveDictBytes(resourcesBytes, objects) ?: return emptyList()
        val resStart = findToken(resolvedRes, "<<".toByteArray(Charsets.US_ASCII), 0, resolvedRes.size)
        if (resStart < 0) return emptyList()
        val resEnd = findMatchingDictEnd(resolvedRes, resStart, resolvedRes.size) ?: return emptyList()
        val entries = parseTopLevelDictEntries(resolvedRes, resStart, resEnd)
        val fontEntry = entries.firstOrNull { it.key == "/Font" } ?: return emptyList()
        val rawFont = resolvedRes.copyOfRange(fontEntry.valStart, fontEntry.valEnd)
        val resolvedFont = resolveEffectiveDictBytes(rawFont, objects) ?: return emptyList()
        val fs = findToken(resolvedFont, "<<".toByteArray(Charsets.US_ASCII), 0, resolvedFont.size)
        if (fs < 0) return emptyList()
        val fe = findMatchingDictEnd(resolvedFont, fs, resolvedFont.size) ?: return emptyList()
        val fEntries = parseTopLevelDictEntries(resolvedFont, fs, fe)
        return fEntries.map { entry ->
            entry.key to resolvedFont.copyOfRange(entry.valStart, entry.valEnd).toString(Charsets.ISO_8859_1)
        }
    }

    private fun remapReachableObjects(
        seedBytes: ByteArray,
        ovPdf: ParsedPdf,
        allocObjNum: () -> Int,
        putObject: (Int, ByteArray) -> Unit
    ): Map<Int, Int> {
        val remap = linkedMapOf<Int, Int>()
        val queue = ArrayDeque<Int>()

        for (refNum in extractAllIndirectRefObjNums(seedBytes)) {
            if (refNum !in remap && ovPdf.objects[refNum] != null) {
                remap[refNum] = allocObjNum()
                queue.addLast(refNum)
            }
        }

        while (queue.isNotEmpty()) {
            val oldNum = queue.removeFirst()
            val obj = ovPdf.objects[oldNum] ?: continue
            val headerEnd = findObjBodyStart(obj.rawBytes)
            val scanEnd = findStreamKeywordOffset(obj.rawBytes)
                ?: findLastEndObj(obj.rawBytes, headerEnd)
                ?: obj.rawBytes.size
            val nonStreamSlice = obj.rawBytes.copyOfRange(headerEnd, scanEnd)
            for (dep in extractAllIndirectRefObjNums(nonStreamSlice)) {
                if (dep !in remap && ovPdf.objects[dep] != null) {
                    remap[dep] = allocObjNum()
                    queue.addLast(dep)
                }
            }
        }

        for ((oldNum, newNum) in remap) {
            val obj = ovPdf.objects[oldNum] ?: continue
            val headerEnd = findObjBodyStart(obj.rawBytes)
            val streamStart = findStreamKeywordOffset(obj.rawBytes)
            if (streamStart != null) {
                val dictSlice = obj.rawBytes.copyOfRange(headerEnd, streamStart)
                val rewrittenDict = rewriteIndirectRefs(dictSlice, remap)
                val endObjEnd = findLastEndObj(obj.rawBytes, streamStart) ?: obj.rawBytes.size
                val body = ByteArrayOutputStream(rewrittenDict.size + (endObjEnd - streamStart))
                body.write(rewrittenDict)
                body.write(obj.rawBytes, streamStart, endObjEnd - streamStart)
                putObject(newNum, body.toByteArray())
            } else {
                val endObjEnd = findLastEndObj(obj.rawBytes, headerEnd) ?: obj.rawBytes.size
                val bodySlice = obj.rawBytes.copyOfRange(headerEnd, endObjEnd)
                putObject(newNum, rewriteIndirectRefs(bodySlice, remap))
            }
        }
        return remap
    }

    private fun resolveEffectiveDictBytes(directOrRef: ByteArray?, objects: Map<Int, PdfObj>): ByteArray? {
        if (directOrRef == null) return null
        val refNum = parseIndirectRefObjNum(directOrRef)
        if (refNum != null) {
            val obj = objects[refNum] ?: return null
            val body = bodyAfterObjHeader(obj.rawBytes)
            val end = findLastEndObj(body, 0) ?: body.size
            return body.copyOfRange(0, end)
        }
        return directOrRef
    }

    private fun mergeXObjectIntoResources(
        resourcesDictBytes: ByteArray,
        key: String,
        value: String,
        objects: Map<Int, PdfObj>
    ): ByteArray {
        val dStart = findToken(resourcesDictBytes, "<<".toByteArray(Charsets.US_ASCII), 0, resourcesDictBytes.size)
        val dEnd = if (dStart >= 0) findMatchingDictEnd(resourcesDictBytes, dStart, resourcesDictBytes.size) else null
        if (dStart < 0 || dEnd == null) {
            return "<< /XObject << $key $value >> >>".toByteArray(Charsets.US_ASCII)
        }
        val entries = parseTopLevelDictEntries(resourcesDictBytes, dStart, dEnd)

        val xObjBytes = ByteArrayOutputStream()
        xObjBytes.write("<<".toByteArray(Charsets.US_ASCII))
        var existingXObjEntries = emptyList<DictEntry>()
        var sourceXObjBuffer = ByteArray(0)

        val xoEntry = entries.firstOrNull { it.key == "/XObject" }
        if (xoEntry != null) {
            val rawXO = resourcesDictBytes.copyOfRange(xoEntry.valStart, xoEntry.valEnd)
            val resolved = resolveEffectiveDictBytes(rawXO, objects)
            if (resolved != null) {
                val xs = findToken(resolved, "<<".toByteArray(Charsets.US_ASCII), 0, resolved.size)
                val xe = if (xs >= 0) findMatchingDictEnd(resolved, xs, resolved.size) else null
                if (xs >= 0 && xe != null) {
                    sourceXObjBuffer = resolved
                    existingXObjEntries = parseTopLevelDictEntries(resolved, xs, xe)
                }
            }
        }
        for (e in existingXObjEntries) {
            if (e.key == key) continue
            xObjBytes.write(' '.code)
            xObjBytes.write(sourceXObjBuffer, e.keyStart, e.valEnd - e.keyStart)
        }
        xObjBytes.write(" $key $value >>".toByteArray(Charsets.US_ASCII))

        val out = ByteArrayOutputStream()
        out.write("<<".toByteArray(Charsets.US_ASCII))
        for (e in entries) {
            if (e.key == "/XObject") continue
            out.write(' '.code)
            out.write(resourcesDictBytes, e.keyStart, e.valEnd - e.keyStart)
        }
        out.write(" /XObject ".toByteArray(Charsets.US_ASCII))
        out.write(xObjBytes.toByteArray())
        out.write(" >>".toByteArray(Charsets.US_ASCII))
        return out.toByteArray()
    }

    private fun stripOverlayFromResources(
        rawBytes: ByteArray,
        objects: Map<Int, PdfObj>
    ): Pair<Boolean, ByteArray>? {
        val d = extractTopLevelDict(rawBytes) ?: return null
        val xoEntry = d.entries.firstOrNull { it.key == "/XObject" }
            ?: return false to rawBytes.copyOfRange(d.start, d.end)
        val rawXO = rawBytes.copyOfRange(xoEntry.valStart, xoEntry.valEnd)
        val resolvedXO = resolveEffectiveDictBytes(rawXO, objects)
            ?: return false to rawBytes.copyOfRange(d.start, d.end)
        val xs = findToken(resolvedXO, "<<".toByteArray(Charsets.US_ASCII), 0, resolvedXO.size)
        val xe = if (xs >= 0) findMatchingDictEnd(resolvedXO, xs, resolvedXO.size) else null
        if (xs < 0 || xe == null) {
            return false to rawBytes.copyOfRange(d.start, d.end)
        }
        val xoEntries = parseTopLevelDictEntries(resolvedXO, xs, xe)
        if (xoEntries.none { it.key == OVERLAY_KEY }) {
            return false to rawBytes.copyOfRange(d.start, d.end)
        }
        val remainingXO = xoEntries.filter { it.key != OVERLAY_KEY }

        val out = ByteArrayOutputStream()
        out.write("<<".toByteArray(Charsets.US_ASCII))
        for (e in d.entries) {
            if (e.key == "/XObject") continue
            out.write(' '.code)
            out.write(rawBytes, e.keyStart, e.valEnd - e.keyStart)
        }
        if (remainingXO.isNotEmpty()) {
            out.write(" /XObject <<".toByteArray(Charsets.US_ASCII))
            for (e in remainingXO) {
                out.write(' '.code)
                out.write(resolvedXO, e.keyStart, e.valEnd - e.keyStart)
            }
            out.write(" >>".toByteArray(Charsets.US_ASCII))
        }
        out.write(" >>".toByteArray(Charsets.US_ASCII))
        return true to out.toByteArray()
    }

    private fun extractContentRefStrings(valueBytes: ByteArray, objects: Map<Int, PdfObj>): List<String> {
        val trimmedStart = skipWhitespaceAndComments(valueBytes, 0, valueBytes.size)
        if (trimmedStart >= valueBytes.size) return emptyList()
        if (valueBytes[trimmedStart] == '['.code.toByte()) {
            return extractAllIndirectRefs(valueBytes).map { "${it.objNum} ${it.gen} R" }
        }
        val ref = matchIndirectRef(valueBytes, trimmedStart, valueBytes.size)
        if (ref != null && skipWhitespaceAndComments(valueBytes, ref.endIndex, valueBytes.size) == valueBytes.size) {
            val obj = objects[ref.objNum]
            if (obj != null) {
                val body = bodyAfterObjHeader(obj.rawBytes)
                val bStart = skipWhitespaceAndComments(body, 0, body.size)
                if (bStart < body.size && body[bStart] == '['.code.toByte()) {
                    return extractAllIndirectRefs(body).map { "${it.objNum} ${it.gen} R" }
                }
            }
            return listOf("${ref.objNum} ${ref.gen} R")
        }
        return emptyList()
    }

    private fun makeStreamBody(dictEntries: String, streamBytes: ByteArray): ByteArray {
        val out = ByteArrayOutputStream(dictEntries.length + streamBytes.size + 32)
        out.write("<< $dictEntries >>\nstream\n".toByteArray(Charsets.US_ASCII))
        out.write(streamBytes)
        out.write("\nendstream".toByteArray(Charsets.US_ASCII))
        return out.toByteArray()
    }

    private fun parseRawStream(objBytes: ByteArray, objects: Map<Int, PdfObj>): Pair<ByteArray, ByteArray>? {
        val d = extractTopLevelDict(objBytes) ?: return null
        val dictEnd = d.end
        val afterDict = skipWhitespaceAndComments(objBytes, dictEnd, objBytes.size)
        val streamTok = "stream".toByteArray(Charsets.US_ASCII)
        if (afterDict + 6 >= objBytes.size || !matchBytes(objBytes, afterDict, streamTok) ||
            (objBytes[afterDict + 6] != 0x0A.toByte() && objBytes[afterDict + 6] != 0x0D.toByte())
        ) {
            return null
        }
        var dataStart = afterDict + 6
        if (objBytes[dataStart] == 0x0D.toByte()) {
            dataStart += 1
            if (dataStart < objBytes.size && objBytes[dataStart] == 0x0A.toByte()) dataStart += 1
        } else if (objBytes[dataStart] == 0x0A.toByte()) {
            dataStart += 1
        }

        val lenEntry = d.entries.firstOrNull { it.key == "/Length" }
        if (lenEntry != null) {
            val lenVal = objBytes.copyOfRange(lenEntry.valStart, lenEntry.valEnd)
            val resolvedLenBytes = parseIndirectRefObjNum(lenVal)?.let { refNum ->
                objects[refNum]?.let { bodyAfterObjHeader(it.rawBytes) }
            } ?: lenVal
            val parsedLen = readInt(resolvedLenBytes, 0, resolvedLenBytes.size)
            if (parsedLen != null &&
                skipWhitespaceAndComments(resolvedLenBytes, parsedLen.second, resolvedLenBytes.size) == resolvedLenBytes.size &&
                parsedLen.first >= 0 &&
                dataStart + parsedLen.first <= objBytes.size
            ) {
                return objBytes.copyOfRange(d.start, dictEnd) to
                    objBytes.copyOfRange(dataStart, dataStart + parsedLen.first)
            }
        }

        val endIdx = findLastToken(objBytes, "endstream".toByteArray(Charsets.US_ASCII), dataStart, objBytes.size)
        if (endIdx < 0) return null
        var dataEnd = endIdx
        if (dataEnd >= dataStart + 2 && objBytes[dataEnd - 2] == 0x0D.toByte() && objBytes[dataEnd - 1] == 0x0A.toByte()) {
            dataEnd -= 2
        } else if (dataEnd >= dataStart + 1 && (objBytes[dataEnd - 1] == 0x0A.toByte() || objBytes[dataEnd - 1] == 0x0D.toByte())) {
            dataEnd -= 1
        }
        return objBytes.copyOfRange(d.start, dictEnd) to objBytes.copyOfRange(dataStart, dataEnd)
    }

    fun extractDecodedStreamBytes(objBytes: ByteArray, objects: Map<Int, PdfObj>): ByteArray? {
        val parsed = parseRawStream(objBytes, objects) ?: return null
        val dictBytes = parsed.first
        val rawBytes = parsed.second
        val d = extractTopLevelDict(dictBytes) ?: return rawBytes
        if (d.entries.any { it.key == "/DecodeParms" }) return null
        val filterEntry = d.entries.firstOrNull { it.key == "/Filter" } ?: return rawBytes
        val rawFilter = dictBytes.copyOfRange(filterEntry.valStart, filterEntry.valEnd)
        val resolvedFilter = parseIndirectRefObjNum(rawFilter)?.let { refNum ->
            objects[refNum]?.let { bodyAfterObjHeader(it.rawBytes) }
        } ?: rawFilter
        val normalized = resolvedFilter.toString(Charsets.ISO_8859_1).trim()
        if (normalized == "/FlateDecode") {
            return inflateZlib(rawBytes)
        }
        if (normalized.startsWith("[") && normalized.endsWith("]")) {
            val inner = normalized.substring(1, normalized.length - 1).trim()
            if (inner == "/FlateDecode") {
                return inflateZlib(rawBytes)
            }
        }
        return null
    }

    private fun inflateZlib(input: ByteArray): ByteArray? {
        if (input.isEmpty()) return ByteArray(0)
        val inflater = Inflater()
        return try {
            inflater.setInput(input)
            val out = ByteArrayOutputStream(max(256, input.size * 2))
            val buf = ByteArray(16384)
            while (!inflater.finished()) {
                val count = inflater.inflate(buf)
                if (count > 0) {
                    out.write(buf, 0, count)
                } else if (inflater.needsInput() || inflater.needsDictionary()) {
                    break
                }
            }
            out.toByteArray()
        } catch (_: Exception) {
            null
        } finally {
            inflater.end()
        }
    }

    private fun deflateZlib(input: ByteArray): ByteArray {
        val deflater = Deflater(Deflater.DEFAULT_COMPRESSION)
        return try {
            deflater.setInput(input)
            deflater.finish()
            val out = ByteArrayOutputStream(input.size)
            val buf = ByteArray(8192)
            while (!deflater.finished()) {
                val count = deflater.deflate(buf)
                if (count > 0) out.write(buf, 0, count)
            }
            out.toByteArray()
        } finally {
            deflater.end()
        }
    }

    private fun collectReachableObjects(
        rootObjNum: Int,
        trailerBytes: ByteArray,
        objects: Map<Int, PdfObj>
    ): Set<Int> {
        val reachable = HashSet<Int>()
        val queue = ArrayDeque<Int>()

        fun enqueue(n: Int) {
            if (n !in reachable && objects[n] != null) {
                reachable.add(n)
                queue.addLast(n)
            }
        }

        enqueue(rootObjNum)
        val dStart = findToken(trailerBytes, "<<".toByteArray(Charsets.US_ASCII), 0, trailerBytes.size)
        val dEnd = if (dStart >= 0) findMatchingDictEnd(trailerBytes, dStart, trailerBytes.size) else null
        if (dStart >= 0 && dEnd != null) {
            for (ref in extractAllIndirectRefObjNums(trailerBytes.copyOfRange(dStart, dEnd))) {
                enqueue(ref)
            }
        }

        while (queue.isNotEmpty()) {
            val cur = queue.removeFirst()
            val obj = objects[cur] ?: continue
            val headerEnd = findObjBodyStart(obj.rawBytes)
            val scanEnd = findStreamKeywordOffset(obj.rawBytes)
                ?: findLastEndObj(obj.rawBytes, headerEnd)
                ?: obj.rawBytes.size
            for (dep in extractAllIndirectRefObjNums(obj.rawBytes.copyOfRange(headerEnd, scanEnd))) {
                enqueue(dep)
            }
        }
        return reachable
    }

    // MARK: - Indirect Reference Scanning & Rewriting

    private fun extractAllIndirectRefObjNums(bytes: ByteArray): List<Int> =
        extractAllIndirectRefs(bytes).map { it.objNum }

    private fun extractAllIndirectRefs(bytes: ByteArray): List<IndirectRef> {
        val result = mutableListOf<IndirectRef>()
        var i = 0
        val end = bytes.size
        while (i < end) {
            val b = bytes[i]
            if (b == '%'.code.toByte()) {
                while (i < end && bytes[i] != 0x0A.toByte() && bytes[i] != 0x0D.toByte()) i += 1
                continue
            }
            if (b == '('.code.toByte()) {
                i = scanLiteralStringEnd(bytes, i, end)
                continue
            }
            if (b == '<'.code.toByte() && i + 1 < end && bytes[i + 1] == '<'.code.toByte()) {
                i += 2
                continue
            }
            if (b == '<'.code.toByte()) {
                i = scanHexStringEnd(bytes, i, end)
                continue
            }
            if (b == '/'.code.toByte()) {
                i = scanNameEnd(bytes, i, end)
                continue
            }
            if (b in 0x30..0x39 && (i == 0 || isPdfDelimiterOrWhitespace(bytes[i - 1]))) {
                val ref = matchIndirectRef(bytes, i, end)
                if (ref != null) {
                    result.add(ref)
                    i = ref.endIndex
                    continue
                }
            }
            i += 1
        }
        return result
    }

    private fun rewriteIndirectRefs(bytes: ByteArray, remap: Map<Int, Int>): ByteArray {
        if (remap.isEmpty()) return bytes
        val out = ByteArrayOutputStream(bytes.size + 64)
        var i = 0
        val end = bytes.size
        while (i < end) {
            val b = bytes[i]
            if (b == '%'.code.toByte()) {
                val start = i
                while (i < end && bytes[i] != 0x0A.toByte() && bytes[i] != 0x0D.toByte()) i += 1
                out.write(bytes, start, i - start)
                continue
            }
            if (b == '('.code.toByte()) {
                val next = scanLiteralStringEnd(bytes, i, end)
                out.write(bytes, i, next - i)
                i = next
                continue
            }
            if (b == '<'.code.toByte() && i + 1 < end && bytes[i + 1] == '<'.code.toByte()) {
                out.write('<'.code)
                out.write('<'.code)
                i += 2
                continue
            }
            if (b == '<'.code.toByte()) {
                val next = scanHexStringEnd(bytes, i, end)
                out.write(bytes, i, next - i)
                i = next
                continue
            }
            if (b == '/'.code.toByte()) {
                val next = scanNameEnd(bytes, i, end)
                out.write(bytes, i, next - i)
                i = next
                continue
            }
            if (b in 0x30..0x39 && (i == 0 || isPdfDelimiterOrWhitespace(bytes[i - 1]))) {
                val ref = matchIndirectRef(bytes, i, end)
                if (ref != null) {
                    val mapped = remap[ref.objNum]
                    if (mapped != null) {
                        out.write("$mapped 0 R".toByteArray(Charsets.US_ASCII))
                    } else {
                        out.write(bytes, i, ref.endIndex - i)
                    }
                    i = ref.endIndex
                    continue
                }
            }
            out.write(b.toInt())
            i += 1
        }
        return out.toByteArray()
    }

    private fun matchIndirectRef(bytes: ByteArray, start: Int, end: Int): IndirectRef? {
        val first = readInt(bytes, start, end) ?: return null
        val n = first.first
        val after1 = first.second
        if (n < 0 || after1 >= end || !isPdfWhitespace(bytes[after1])) return null

        val ws1 = skipWhitespaceAndComments(bytes, after1, end)
        val second = readInt(bytes, ws1, end) ?: return null
        val g = second.first
        val after2 = second.second
        if (g < 0 || after2 >= end || !isPdfWhitespace(bytes[after2])) return null

        val ws2 = skipWhitespaceAndComments(bytes, after2, end)
        if (ws2 >= end || bytes[ws2] != 'R'.code.toByte()) return null
        if (ws2 + 1 < end && !isPdfDelimiterOrWhitespace(bytes[ws2 + 1])) return null
        return IndirectRef(n, g, ws2 + 1)
    }

    private fun parseIndirectRefObjNum(bytes: ByteArray): Int? {
        val s = skipWhitespaceAndComments(bytes, 0, bytes.size)
        val ref = matchIndirectRef(bytes, s, bytes.size) ?: return null
        val trailing = skipWhitespaceAndComments(bytes, ref.endIndex, bytes.size)
        return if (trailing == bytes.size) ref.objNum else null
    }

    // MARK: - Low-Level PDF Lexical Helpers

    private fun parseXrefTable(bytes: ByteArray, start: Int, end: Int): Pair<List<XRefEntry>, Int>? {
        var pos = skipWhitespaceAndComments(bytes, start, end)
        val entries = mutableListOf<XRefEntry>()
        var maxObjNum = 0

        while (pos < end) {
            val firstPair = readInt(bytes, pos, end) ?: break
            val countPair = readInt(bytes, firstPair.second, end) ?: break
            val firstObj = firstPair.first
            val count = countPair.first
            if (firstObj < 0 || count < 0 || firstObj > Int.MAX_VALUE - count) return null
            pos = skipWhitespaceAndComments(bytes, countPair.second, end)
            for (i in 0 until count) {
                val offPair = readInt(bytes, pos, end) ?: return null
                val genPair = readInt(bytes, offPair.second, end) ?: return null
                val flagPos = skipWhitespaceAndComments(bytes, genPair.second, end)
                if (flagPos >= end) return null
                val flag = bytes[flagPos]
                pos = skipWhitespaceAndComments(bytes, flagPos + 1, end)
                val objNum = firstObj + i
                if (objNum > maxObjNum) maxObjNum = objNum
                if (flag == 'n'.code.toByte() && offPair.first > 0) {
                    entries.add(XRefEntry(objNum, genPair.first, offPair.first))
                }
            }
        }
        return if (entries.isEmpty()) null else (entries to maxObjNum)
    }

    private fun extractTopLevelDict(bytes: ByteArray): TopLevelDict? {
        val bodyStart = findObjBodyStart(bytes)
        val pos = skipWhitespaceAndComments(bytes, bodyStart, bytes.size)
        if (pos + 1 >= bytes.size || bytes[pos] != '<'.code.toByte() || bytes[pos + 1] != '<'.code.toByte()) {
            return null
        }
        val dEnd = findMatchingDictEnd(bytes, pos, bytes.size) ?: return null
        return TopLevelDict(pos, dEnd, parseTopLevelDictEntries(bytes, pos, dEnd))
    }

    private fun bodyAfterObjHeader(objBytes: ByteArray): ByteArray {
        val start = findObjBodyStart(objBytes)
        val end = findLastEndObj(objBytes, start) ?: objBytes.size
        return objBytes.copyOfRange(start, end)
    }

    private fun findObjBodyStart(bytes: ByteArray): Int {
        val idx = findToken(bytes, "obj".toByteArray(Charsets.US_ASCII), 0, min(bytes.size, 40))
        if (idx >= 0 &&
            (idx == 0 || isPdfWhitespace(bytes[idx - 1])) &&
            (idx + 3 == bytes.size || isPdfDelimiterOrWhitespace(bytes[idx + 3]))
        ) {
            return idx + 3
        }
        return 0
    }

    private fun findStreamKeywordOffset(bytes: ByteArray): Int? {
        val d = extractTopLevelDict(bytes) ?: return null
        val after = skipWhitespaceAndComments(bytes, d.end, bytes.size)
        if (after + 6 <= bytes.size &&
            matchBytes(bytes, after, "stream".toByteArray(Charsets.US_ASCII)) &&
            (after + 6 == bytes.size || bytes[after + 6] == 0x0A.toByte() || bytes[after + 6] == 0x0D.toByte())
        ) {
            return after
        }
        return null
    }

    private fun findLastEndObj(bytes: ByteArray, start: Int): Int? {
        val idx = findLastToken(bytes, "endobj".toByteArray(Charsets.US_ASCII), start, bytes.size)
        return if (idx >= 0) idx else null
    }

    private fun updateTrailerSize(trailer: ByteArray, newSize: Int): ByteArray? {
        val dStart = findToken(trailer, "<<".toByteArray(Charsets.US_ASCII), 0, trailer.size)
        if (dStart < 0) return null
        val dEnd = findMatchingDictEnd(trailer, dStart, trailer.size) ?: return null
        val entries = parseTopLevelDictEntries(trailer, dStart, dEnd)
        val sizeEntry = entries.firstOrNull { it.key == "/Size" } ?: return null
        val out = ByteArrayOutputStream(trailer.size + 8)
        out.write(trailer, 0, sizeEntry.valStart)
        out.write(newSize.toString().toByteArray(Charsets.US_ASCII))
        out.write(trailer, sizeEntry.valEnd, trailer.size - sizeEntry.valEnd)
        return out.toByteArray()
    }

    private fun parseTopLevelDictEntries(bytes: ByteArray, dictStart: Int, dictEnd: Int): List<DictEntry> {
        val entries = mutableListOf<DictEntry>()
        var pos = dictStart + 2
        val limit = dictEnd - 2
        while (pos < limit) {
            pos = skipWhitespaceAndComments(bytes, pos, limit)
            if (pos >= limit || bytes[pos] != '/'.code.toByte()) break
            val keyStart = pos
            val keyEnd = scanNameEnd(bytes, pos, limit)
            val key = bytes.copyOfRange(keyStart, keyEnd).toString(Charsets.ISO_8859_1)
            val valStart = skipWhitespaceAndComments(bytes, keyEnd, limit)
            if (valStart >= limit) break
            val valEnd = scanPdfValueEnd(bytes, valStart, limit)
            entries.add(DictEntry(key, keyStart, valStart, valEnd))
            pos = valEnd
        }
        return entries
    }

    private fun findMatchingDictEnd(bytes: ByteArray, start: Int, end: Int): Int? {
        if (start + 1 >= end || bytes[start] != '<'.code.toByte() || bytes[start + 1] != '<'.code.toByte()) {
            return null
        }
        var depth = 0
        var i = start
        while (i < end) {
            val b = bytes[i]
            if (b == '%'.code.toByte()) {
                while (i < end && bytes[i] != 0x0A.toByte() && bytes[i] != 0x0D.toByte()) i += 1
                continue
            }
            if (b == '('.code.toByte()) {
                i = scanLiteralStringEnd(bytes, i, end)
                continue
            }
            if (b == '<'.code.toByte() && i + 1 < end && bytes[i + 1] == '<'.code.toByte()) {
                depth += 1
                i += 2
                continue
            }
            if (b == '>'.code.toByte() && i + 1 < end && bytes[i + 1] == '>'.code.toByte()) {
                depth -= 1
                i += 2
                if (depth == 0) return i
                continue
            }
            if (b == '<'.code.toByte()) {
                i = scanHexStringEnd(bytes, i, end)
                continue
            }
            i += 1
        }
        return null
    }

    private fun scanPdfValueEnd(bytes: ByteArray, start: Int, end: Int): Int {
        if (start >= end) return end
        val b = bytes[start]
        if (b == '<'.code.toByte() && start + 1 < end && bytes[start + 1] == '<'.code.toByte()) {
            return findMatchingDictEnd(bytes, start, end) ?: end
        }
        if (b == '<'.code.toByte()) return scanHexStringEnd(bytes, start, end)
        if (b == '('.code.toByte()) return scanLiteralStringEnd(bytes, start, end)
        if (b == '['.code.toByte()) {
            var depth = 0
            var i = start
            while (i < end) {
                val c = bytes[i]
                if (c == '%'.code.toByte()) {
                    while (i < end && bytes[i] != 0x0A.toByte() && bytes[i] != 0x0D.toByte()) i += 1
                    continue
                } else if (c == '('.code.toByte()) {
                    i = scanLiteralStringEnd(bytes, i, end)
                    continue
                } else if (c == '<'.code.toByte() && i + 1 < end && bytes[i + 1] == '<'.code.toByte()) {
                    i = findMatchingDictEnd(bytes, i, end) ?: end
                    continue
                } else if (c == '<'.code.toByte()) {
                    i = scanHexStringEnd(bytes, i, end)
                    continue
                } else if (c == '['.code.toByte()) {
                    depth += 1
                } else if (c == ']'.code.toByte()) {
                    depth -= 1
                    if (depth == 0) return i + 1
                }
                i += 1
            }
            return end
        }
        if (b == '/'.code.toByte()) return scanNameEnd(bytes, start, end)
        val ref = matchIndirectRef(bytes, start, end)
        if (ref != null) return ref.endIndex
        var i = start
        while (i < end && !isPdfDelimiterOrWhitespace(bytes[i])) i += 1
        return i
    }

    private fun scanLiteralStringEnd(bytes: ByteArray, start: Int, end: Int): Int {
        var depth = 0
        var i = start
        while (i < end) {
            val b = bytes[i]
            if (b == '\\'.code.toByte()) {
                i += 2
                continue
            }
            if (b == '('.code.toByte()) depth += 1
            else if (b == ')'.code.toByte()) {
                depth -= 1
                if (depth == 0) return i + 1
            }
            i += 1
        }
        return end
    }

    private fun scanHexStringEnd(bytes: ByteArray, start: Int, end: Int): Int {
        var i = start + 1
        while (i < end) {
            if (bytes[i] == '>'.code.toByte()) return i + 1
            i += 1
        }
        return end
    }

    private fun scanNameEnd(bytes: ByteArray, start: Int, end: Int): Int {
        var i = start + 1
        while (i < end && !isPdfDelimiterOrWhitespace(bytes[i])) i += 1
        return i
    }

    private fun trimObjectSlice(bytes: ByteArray, start: Int, end: Int): ByteArray {
        var sliceEnd = end
        val endObjIdx = findLastToken(bytes, "endobj".toByteArray(Charsets.US_ASCII), start, end)
        if (endObjIdx >= 0 && endObjIdx + 6 <= end) {
            sliceEnd = endObjIdx + 6
        }
        return bytes.copyOfRange(start, sliceEnd)
    }

    private fun skipWhitespaceAndComments(bytes: ByteArray, from: Int, end: Int): Int {
        var i = from
        while (i < end) {
            val b = bytes[i]
            if (b == '%'.code.toByte()) {
                while (i < end && bytes[i] != 0x0A.toByte() && bytes[i] != 0x0D.toByte()) i += 1
            } else if (isPdfWhitespace(b)) {
                i += 1
            } else {
                break
            }
        }
        return i
    }

    private fun isPdfWhitespace(b: Byte): Boolean =
        b == 0x00.toByte() || b == 0x09.toByte() || b == 0x0A.toByte() ||
            b == 0x0C.toByte() || b == 0x0D.toByte() || b == 0x20.toByte()

    private fun isPdfDelimiter(b: Byte): Boolean =
        b == 0x28.toByte() || b == 0x29.toByte() || b == 0x3C.toByte() || b == 0x3E.toByte() ||
            b == 0x5B.toByte() || b == 0x5D.toByte() || b == 0x7B.toByte() || b == 0x7D.toByte() ||
            b == 0x2F.toByte() || b == 0x25.toByte()

    private fun isPdfDelimiterOrWhitespace(b: Byte): Boolean =
        isPdfWhitespace(b) || isPdfDelimiter(b)

    private fun readInt(bytes: ByteArray, from: Int, end: Int): Pair<Int, Int>? {
        var i = skipWhitespaceAndComments(bytes, from, end)
        if (i >= end) return null
        var neg = false
        if (bytes[i] == '-'.code.toByte()) {
            neg = true
            i += 1
        } else if (bytes[i] == '+'.code.toByte()) {
            i += 1
        }
        val digitStart = i
        var value = 0
        while (i < end && bytes[i] in 0x30..0x39) {
            val digit = bytes[i] - 0x30
            if (value > (Int.MAX_VALUE - digit) / 10) return null
            value = value * 10 + digit
            i += 1
        }
        if (i == digitStart) return null
        return (if (neg) -value else value) to i
    }

    private fun matchBytes(bytes: ByteArray, idx: Int, token: ByteArray): Boolean {
        if (idx < 0 || idx + token.size > bytes.size) return false
        for (j in token.indices) {
            if (bytes[idx + j] != token[j]) return false
        }
        return true
    }

    private fun findToken(bytes: ByteArray, token: ByteArray, start: Int, end: Int): Int {
        if (token.isEmpty() || end - start < token.size) return -1
        val limit = end - token.size
        var i = start
        while (i <= limit) {
            if (matchBytes(bytes, i, token)) return i
            i += 1
        }
        return -1
    }

    private fun findLastToken(bytes: ByteArray, token: ByteArray, start: Int, end: Int): Int {
        if (token.isEmpty() || end - start < token.size) return -1
        var i = end - token.size
        while (i >= start) {
            if (matchBytes(bytes, i, token)) return i
            i -= 1
        }
        return -1
    }

    private fun findLastToken(bytes: ByteArray, token: ByteArray, fromEndLimit: Int): Int {
        if (token.isEmpty() || bytes.size < token.size) return -1
        val minStart = max(0, bytes.size - fromEndLimit)
        var i = bytes.size - token.size
        while (i >= minStart) {
            if (matchBytes(bytes, i, token)) return i
            i -= 1
        }
        return -1
    }
}
