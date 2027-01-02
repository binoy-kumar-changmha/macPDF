package com.binoy.macpdf.data.pdf

import android.content.Context
import com.binoy.macpdf.domain.model.AnnotationGeometry
import com.binoy.macpdf.domain.model.ColorRgba
import com.binoy.macpdf.domain.model.MacPDFAnnotation
import com.binoy.macpdf.domain.model.MacPDFAnnotationTag
import com.binoy.macpdf.domain.model.MarkupSubtype
import com.binoy.macpdf.domain.model.PdfPoint
import com.binoy.macpdf.domain.model.PdfQuad
import com.binoy.macpdf.domain.model.PdfRect
import com.binoy.macpdf.domain.model.ShapeKind
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.cos.COSArray
import com.tom_roush.pdfbox.cos.COSDictionary
import com.tom_roush.pdfbox.cos.COSName
import com.tom_roush.pdfbox.cos.COSNumber
import com.tom_roush.pdfbox.cos.COSStream
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.pdmodel.PDPageContentStream
import com.tom_roush.pdfbox.pdmodel.common.PDRectangle
import com.tom_roush.pdfbox.pdmodel.encryption.InvalidPasswordException
import com.tom_roush.pdfbox.pdmodel.font.PDType0Font
import com.tom_roush.pdfbox.pdmodel.graphics.color.PDColor
import com.tom_roush.pdfbox.pdmodel.interactive.annotation.PDAnnotation
import com.tom_roush.pdfbox.pdmodel.interactive.annotation.PDAnnotationSquareCircle
import com.tom_roush.pdfbox.pdmodel.interactive.annotation.PDAnnotationTextMarkup
import com.tom_roush.pdfbox.pdmodel.interactive.documentnavigation.outline.PDOutlineItem
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.text.TextPosition
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min

data class PdfOutlineEntry(
    val title: String,
    val pageIndex: Int?,
    val level: Int,
    val children: List<PdfOutlineEntry> = emptyList()
)

data class PdfTextWord(
    val text: String,
    val quad: PdfQuad,
    val bounds: PdfRect,
    val lineIndex: Int
)

data class PreparedPdfDocument(
    val cleanBaseBytes: ByteArray,
    val annotationsByPage: Map<Int, List<MacPDFAnnotation>>,
    val pageGeometries: List<PdfPageGeometry>,
    val outline: List<PdfOutlineEntry>,
    val isEncrypted: Boolean,
    val renderableBytes: ByteArray
)

sealed class PdfLoadOutcome {
    data class Success(val document: PreparedPdfDocument) : PdfLoadOutcome()
    data object PasswordRequired : PdfLoadOutcome()
    data object InvalidPassword : PdfLoadOutcome()
    data class Error(val message: String, val cause: Throwable? = null) : PdfLoadOutcome()
}

object PdfBoxBridge {
    private val initialized = AtomicBoolean(false)

    private val managedSubtypeNames = setOf(
        "Highlight", "Underline", "StrikeOut", "Ink", "Square", "Circle", "FreeText"
    )

    fun ensureInitialized(context: Context?) {
        if (context != null && initialized.compareAndSet(false, true)) {
            PDFBoxResourceLoader.init(context.applicationContext)
        }
    }

    /**
     * Loads an arbitrary PDF (classic xref, PDF 1.5+ ObjStm/XRefStm, incremental updates,
     * third-party /Annots, or MacPDF dual-layer), returning a normalized classic-xref `cleanBaseBytes`
     * + editable [MacPDFAnnotation]s + page geometries + outline.
     */
    fun loadAndPrepare(
        rawBytes: ByteArray,
        password: String? = null,
        context: Context? = null
    ): PdfLoadOutcome {
        ensureInitialized(context)

        // Fast-path for classic MacPDF dual-layer files without encryption or incremental /Prev
        if (password == null && ClassicPdfCodec.hasMacPdfState(rawBytes)) {
            val decoded = ClassicPdfCodec.decode(rawBytes)
            if (decoded != null) {
                return try {
                    PDDocument.load(decoded.cleanBaseBytes).use { pdDoc ->
                        val geometries = extractPageGeometries(pdDoc)
                        val outline = extractOutline(pdDoc)
                        PdfLoadOutcome.Success(
                            PreparedPdfDocument(
                                cleanBaseBytes = decoded.cleanBaseBytes,
                                annotationsByPage = decoded.annotationsByPage,
                                pageGeometries = geometries,
                                outline = outline,
                                isEncrypted = false,
                                renderableBytes = rawBytes
                            )
                        )
                    }
                } catch (e: Exception) {
                    PdfLoadOutcome.Error("Failed to read MacPDF document: ${e.message}", e)
                }
            }
        }

        return try {
            val pdDoc = if (password != null) {
                PDDocument.load(rawBytes, password)
            } else {
                PDDocument.load(rawBytes)
            }

            pdDoc.use { doc ->
                val wasEncrypted = doc.isEncrypted
                val geometries = extractPageGeometries(doc)
                val outline = extractOutline(doc)

                // Check if /MacPDFState exists inside an incrementally updated or XRefStm PDF
                val macPdfByPage = extractMacPdfStateViaPdfBox(doc)
                val annotationsByPage = linkedMapOf<Int, List<MacPDFAnnotation>>()

                if (macPdfByPage.isNotEmpty()) {
                    annotationsByPage.putAll(macPdfByPage)
                    stripMacPdfStructuresViaPdfBox(doc)
                } else {
                    // Import existing standard managed /Annots before stripping them from cleanBase
                    for (pageIdx in 0 until doc.numberOfPages) {
                        val page = doc.getPage(pageIdx)
                        val existing = page.annotations.orEmpty()
                        val imported = mutableListOf<MacPDFAnnotation>()
                        val unmanaged = mutableListOf<PDAnnotation>()

                        for (pdAnn in existing) {
                            val sub = pdAnn.subtype
                            if (sub != null && sub in managedSubtypeNames) {
                                val converted = importStandardAnnotation(pdAnn)
                                if (converted != null) {
                                    imported.add(converted)
                                } else {
                                    unmanaged.add(pdAnn)
                                }
                            } else {
                                unmanaged.add(pdAnn)
                            }
                        }

                        if (imported.isNotEmpty()) {
                            annotationsByPage[pageIdx] = imported
                            page.setAnnotations(unmanaged)
                        }
                    }
                }

                // Force classic xref + remove security so ClassicPdfCodec and Android PdfRenderer work cleanly
                doc.document.setIsXRefStream(false)
                doc.setAllSecurityToBeRemoved(true)
                val cleanOut = ByteArrayOutputStream(max(4096, rawBytes.size))
                doc.save(cleanOut)
                val cleanBaseBytes = cleanOut.toByteArray()

                val renderableBytes = if (wasEncrypted) {
                    cleanBaseBytes
                } else {
                    rawBytes
                }

                PdfLoadOutcome.Success(
                    PreparedPdfDocument(
                        cleanBaseBytes = cleanBaseBytes,
                        annotationsByPage = annotationsByPage,
                        pageGeometries = geometries,
                        outline = outline,
                        isEncrypted = wasEncrypted,
                        renderableBytes = renderableBytes
                    )
                )
            }
        } catch (_: InvalidPasswordException) {
            if (password == null) PdfLoadOutcome.PasswordRequired else PdfLoadOutcome.InvalidPassword
        } catch (e: Exception) {
            PdfLoadOutcome.Error("Failed to open PDF: ${e.message}", e)
        }
    }

    fun extractPageGeometries(pdDoc: PDDocument): List<PdfPageGeometry> {
        val result = ArrayList<PdfPageGeometry>(pdDoc.numberOfPages)
        for (i in 0 until pdDoc.numberOfPages) {
            val page = pdDoc.getPage(i)
            val m = page.mediaBox ?: PDRectangle.LETTER
            val c = page.cropBox ?: m
            result.add(
                PdfPageGeometry(
                    pageIndex = i,
                    mediaBox = m.toPdfRect(),
                    cropBox = c.toPdfRect(),
                    rotation = page.rotation
                )
            )
        }
        return result
    }

    fun extractOutline(pdDoc: PDDocument): List<PdfOutlineEntry> {
        val outline = pdDoc.documentCatalog?.documentOutline ?: return emptyList()
        val pageMap = HashMap<COSDictionary, Int>(pdDoc.numberOfPages)
        for (i in 0 until pdDoc.numberOfPages) {
            pageMap[pdDoc.getPage(i).cosObject] = i
        }

        fun walk(firstChild: PDOutlineItem?, level: Int): List<PdfOutlineEntry> {
            val list = mutableListOf<PdfOutlineEntry>()
            var cur = firstChild
            var guard = 0
            while (cur != null && guard < 2000) {
                guard += 1
                val pageIdx = try {
                    cur.findDestinationPage(pdDoc)?.let { pageMap[it.cosObject] }
                } catch (_: Exception) {
                    null
                }
                val children = walk(cur.firstChild, level + 1)
                list.add(
                    PdfOutlineEntry(
                        title = cur.title ?: "",
                        pageIndex = pageIdx,
                        level = level,
                        children = children
                    )
                )
                cur = cur.nextSibling
            }
            return list
        }

        return walk(outline.firstChild, 0)
    }

    /**
     * Extracts words on [pageIndex] with bounding [PdfQuad]s mapped cleanly into
     * unrotated bottom-up PDF page space (matching macOS `PDFSelection` quads).
     */
    fun extractTextWords(
        pdfBytes: ByteArray,
        pageIndex: Int,
        geometry: PdfPageGeometry? = null,
        context: Context? = null
    ): List<PdfTextWord> {
        ensureInitialized(context)
        return try {
            PDDocument.load(pdfBytes).use { doc ->
                extractTextWords(doc, pageIndex, geometry)
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun extractTextWords(
        pdDoc: PDDocument,
        pageIndex: Int,
        geometry: PdfPageGeometry? = null
    ): List<PdfTextWord> {
        if (pageIndex < 0 || pageIndex >= pdDoc.numberOfPages) return emptyList()
        val page = pdDoc.getPage(pageIndex)
        val geom = geometry ?: PdfPageGeometry(
            pageIndex = pageIndex,
            mediaBox = (page.mediaBox ?: PDRectangle.LETTER).toPdfRect(),
            cropBox = (page.cropBox ?: page.mediaBox ?: PDRectangle.LETTER).toPdfRect(),
            rotation = page.rotation
        )
        val mapper = PdfPageCoordinateMapper(geom)
        val words = mutableListOf<PdfTextWord>()

        val stripper = object : PDFTextStripper() {
            private var lineCounter = 0

            override fun writeLineSeparator() {
                lineCounter += 1
                super.writeLineSeparator()
            }

            override fun writeString(text: String?, textPositions: MutableList<TextPosition>?) {
                if (textPositions.isNullOrEmpty()) return
                var tokenStart = -1
                for (i in textPositions.indices) {
                    val tp = textPositions[i]
                    val ch = tp.unicode ?: ""
                    val isSpace = ch.isBlank()
                    if (!isSpace && tokenStart < 0) {
                        tokenStart = i
                    } else if (isSpace && tokenStart >= 0) {
                        emitWord(textPositions.subList(tokenStart, i), lineCounter)
                        tokenStart = -1
                    }
                }
                if (tokenStart >= 0) {
                    emitWord(textPositions.subList(tokenStart, textPositions.size), lineCounter)
                }
            }

            private fun emitWord(positions: List<TextPosition>, lineIdx: Int) {
                if (positions.isEmpty()) return
                val sb = StringBuilder(positions.size)
                var minLeft = Double.POSITIVE_INFINITY
                var maxRight = Double.NEGATIVE_INFINITY
                var minTop = Double.POSITIVE_INFINITY
                var maxBottom = Double.NEGATIVE_INFINITY
                var refPageW = geom.displayWidthPoints
                var refPageH = geom.displayHeightPoints

                for (tp in positions) {
                    sb.append(tp.unicode ?: "")
                    val pw = tp.pageWidth.toDouble()
                    val ph = tp.pageHeight.toDouble()
                    if (pw > 1.0 && ph > 1.0) {
                        refPageW = pw
                        refPageH = ph
                    }
                    val left = tp.xDirAdj.toDouble()
                    val right = left + max(0.5, tp.widthDirAdj.toDouble())
                    val fontSz = max(4.0, tp.fontSizeInPt.toDouble())
                    val ascent = max(tp.heightDir.toDouble(), fontSz * 0.85)
                    val descent = max(tp.heightDir.toDouble() * 0.22, fontSz * 0.22)
                    val top = tp.yDirAdj.toDouble() - ascent
                    val bottom = tp.yDirAdj.toDouble() + descent

                    minLeft = min(minLeft, left)
                    maxRight = max(maxRight, right)
                    minTop = min(minTop, top)
                    maxBottom = max(maxBottom, bottom)
                }

                val wordStr = sb.toString().trim()
                if (wordStr.isEmpty() || maxRight <= minLeft || maxBottom <= minTop) return

                val tl = mapper.displayToPdf(minLeft, minTop, refPageW, refPageH)
                val tr = mapper.displayToPdf(maxRight, minTop, refPageW, refPageH)
                val bl = mapper.displayToPdf(minLeft, maxBottom, refPageW, refPageH)
                val br = mapper.displayToPdf(maxRight, maxBottom, refPageW, refPageH)
                val quad = PdfQuad(tl = tl, tr = tr, bl = bl, br = br)
                words.add(
                    PdfTextWord(
                        text = wordStr,
                        quad = quad,
                        bounds = quad.boundingRect(),
                        lineIndex = lineIdx
                    )
                )
            }
        }

        stripper.sortByPosition = true
        stripper.startPage = pageIndex + 1
        stripper.endPage = pageIndex + 1
        stripper.getText(pdDoc)
        return words
    }

    /**
     * Builds per-line [PdfQuad]s covering words intersected by a user drag from [startPdfPoint]
     * to [endPdfPoint] (in PDF page user space).
     */
    fun selectWordQuads(
        words: List<PdfTextWord>,
        startPdfPoint: PdfPoint,
        endPdfPoint: PdfPoint
    ): List<PdfQuad> {
        if (words.isEmpty()) return emptyList()

        fun nearestWordIndex(pt: PdfPoint): Int? {
            var bestIdx = -1
            var bestDist = Double.POSITIVE_INFINITY
            for (i in words.indices) {
                val r = words[i].bounds
                if (r.insetBy(-4.0, -4.0).contains(pt)) return i
                val dx = max(0.0, max(r.minX - pt.x, pt.x - r.maxX))
                val dy = max(0.0, max(r.minY - pt.y, pt.y - r.maxY))
                val dist = dx * dx + dy * dy * 4.0 // prefer same line vertically
                if (dist < bestDist) {
                    bestDist = dist
                    bestIdx = i
                }
            }
            return if (bestIdx >= 0 && bestDist <= 36.0 * 36.0) bestIdx else null
        }

        val i0 = nearestWordIndex(startPdfPoint) ?: return emptyList()
        val i1 = nearestWordIndex(endPdfPoint) ?: i0
        val lo = min(i0, i1)
        val hi = max(i0, i1)

        val selected = words.subList(lo, hi + 1)
        // Merge words on the same visual line into clean continuous line quads
        val byLine = selected.groupBy { it.lineIndex }
        return byLine.values.map { lineWords ->
            var tl = lineWords.first().quad.tl
            var tr = lineWords.first().quad.tr
            var bl = lineWords.first().quad.bl
            var br = lineWords.first().quad.br
            var unionBox = lineWords.first().bounds
            for (w in lineWords.drop(1)) {
                unionBox = unionBox.union(w.bounds)
                val q = w.quad
                // Check if page is unrotated/180 or rotated 90/270
                tl = PdfPoint(min(tl.x, q.tl.x), max(tl.y, q.tl.y))
                tr = PdfPoint(max(tr.x, q.tr.x), max(tr.y, q.tr.y))
                bl = PdfPoint(min(bl.x, q.bl.x), min(bl.y, q.bl.y))
                br = PdfPoint(max(br.x, q.br.x), min(br.y, q.br.y))
            }
            if (lineWords.size == 1) lineWords.first().quad else PdfQuad.fromRect(unionBox)
        }
    }

    /**
     * Provides a PDFBox-backed [NonWinAnsiTextRenderer] using a system TrueType font
     * (`PDType0Font`) when available, so non-WinAnsi Unicode text renders cleanly in `/MacPDFOv`.
     */
    fun createNonWinAnsiRenderer(context: Context? = null): NonWinAnsiTextRenderer {
        ensureInitialized(context)
        val fontFile = findSystemTrueTypeFont()
        return NonWinAnsiTextRenderer { ann, mediaBox ->
            if (fontFile == null) return@NonWinAnsiTextRenderer null
            try {
                PDDocument().use { doc ->
                    val page = PDPage(
                        PDRectangle(
                            mediaBox.minX.toFloat(),
                            mediaBox.minY.toFloat(),
                            mediaBox.normalizedWidth.toFloat(),
                            mediaBox.normalizedHeight.toFloat()
                        )
                    )
                    doc.addPage(page)
                    val font = PDType0Font.load(doc, fontFile)
                    val b = ann.bounds.normalized()
                    val contentWidth = max(1.0, b.normalizedWidth - AnnotationGeometry.FREE_TEXT_INSET_X * 2.0)
                    val lines = AnnotationGeometry.wrapTextLines(ann.contents, ann.fontSize, contentWidth)
                    val lineHeight = ann.fontSize * 1.2
                    var baselineY = b.maxY - AnnotationGeometry.FREE_TEXT_INSET_Y - ann.fontSize * 0.85

                    PDPageContentStream(doc, page).use { cs ->
                        cs.setNonStrokingColor(
                            ann.fontColor.r.toFloat().coerceIn(0f, 1f),
                            ann.fontColor.g.toFloat().coerceIn(0f, 1f),
                            ann.fontColor.b.toFloat().coerceIn(0f, 1f)
                        )
                        for (line in lines) {
                            val drawText = filterEncodable(font, line)
                            val lineW = try {
                                (font.getStringWidth(drawText) / 1000.0) * ann.fontSize
                            } catch (_: Exception) {
                                AnnotationGeometry.estimateHelveticaWidth(drawText, ann.fontSize)
                            }
                            val lineX = when (ann.alignment) {
                                1 -> b.minX + AnnotationGeometry.FREE_TEXT_INSET_X + max(0.0, (contentWidth - lineW) * 0.5)
                                2 -> b.maxX - AnnotationGeometry.FREE_TEXT_INSET_X - lineW
                                else -> b.minX + AnnotationGeometry.FREE_TEXT_INSET_X
                            }
                            cs.beginText()
                            cs.setFont(font, ann.fontSize.toFloat())
                            cs.newLineAtOffset(lineX.toFloat(), baselineY.toFloat())
                            cs.showText(drawText)
                            cs.endText()
                            baselineY -= lineHeight
                        }
                    }

                    doc.document.setIsXRefStream(false)
                    val baos = ByteArrayOutputStream()
                    doc.save(baos)
                    baos.toByteArray()
                }
            } catch (_: Exception) {
                null
            }
        }
    }

    private fun filterEncodable(font: PDType0Font, text: String): String {
        val sb = StringBuilder(text.length)
        for (ch in text) {
            val s = ch.toString()
            try {
                font.encode(s)
                sb.append(ch)
            } catch (_: Exception) {
                sb.append('?')
            }
        }
        return sb.toString()
    }

    private fun findSystemTrueTypeFont(): File? {
        val candidates = listOf(
            "/system/fonts/NotoSans-Regular.ttf",
            "/system/fonts/Roboto-Regular.ttf",
            "/system/fonts/DroidSans.ttf",
            "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
            "/System/Library/Fonts/Supplemental/Arial.ttf",
            "/Library/Fonts/Arial.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
        )
        return candidates.map(::File).firstOrNull { it.isFile && it.canRead() }
    }

    private fun extractMacPdfStateViaPdfBox(doc: PDDocument): Map<Int, List<MacPDFAnnotation>> {
        val stateName = COSName.getPDFName("MacPDFState")
        val map = linkedMapOf<Int, List<MacPDFAnnotation>>()
        for (i in 0 until doc.numberOfPages) {
            val page = doc.getPage(i)
            val item = page.cosObject.getDictionaryObject(stateName)
            if (item is COSStream) {
                val raw = item.createInputStream().use { it.readBytes() }
                val decoded = MacPDFStateJson.decodePageState(raw)
                if (!decoded.isNullOrEmpty()) {
                    map[i] = decoded
                }
            }
        }
        return map
    }

    private fun stripMacPdfStructuresViaPdfBox(doc: PDDocument) {
        val stateName = COSName.getPDFName("MacPDFState")
        val ovName = COSName.getPDFName("MacPDFOv")
        val wrapperName = COSName.getPDFName("MacPDFWrapper")

        for (i in 0 until doc.numberOfPages) {
            val page = doc.getPage(i)
            page.cosObject.removeItem(stateName)

            val contentsItem = page.cosObject.getDictionaryObject(COSName.CONTENTS)
            if (contentsItem is COSArray) {
                val kept = COSArray()
                for (j in 0 until contentsItem.size()) {
                    val elem = contentsItem.get(j)
                    val resolved = contentsItem.getObject(j)
                    val isWrapper = (resolved as? COSDictionary)?.containsKey(wrapperName) == true
                    if (!isWrapper) {
                        kept.add(elem)
                    }
                }
                page.cosObject.setItem(COSName.CONTENTS, kept)
            }

            val resDict = page.resources?.cosObject
            if (resDict != null) {
                val xo = resDict.getDictionaryObject(COSName.XOBJECT) as? COSDictionary
                if (xo != null && xo.containsKey(ovName)) {
                    val newRes = COSDictionary(resDict)
                    val newXo = COSDictionary(xo)
                    newXo.removeItem(ovName)
                    if (newXo.size() == 0) {
                        newRes.removeItem(COSName.XOBJECT)
                    } else {
                        newRes.setItem(COSName.XOBJECT, newXo)
                    }
                    page.cosObject.setItem(COSName.RESOURCES, newRes)
                }
            }
        }
    }

    private fun importStandardAnnotation(ann: PDAnnotation): MacPDFAnnotation? {
        val subtype = ann.subtype ?: return null
        val rect = ann.rectangle?.toPdfRect() ?: return null
        val color = pdColorToRgba(ann.color, 1.0)
        val nm = ann.cosObject.getString(COSName.NM)?.takeIf { it.isNotEmpty() }

        return when (subtype) {
            "Highlight", "Underline", "StrikeOut" -> {
                val markupType = when (subtype) {
                    "Highlight" -> MarkupSubtype.HIGHLIGHT
                    "Underline" -> MarkupSubtype.UNDERLINE
                    else -> MarkupSubtype.STRIKEOUT
                }
                val tm = ann as? PDAnnotationTextMarkup
                val qp = tm?.quadPoints
                val quads = if (qp != null && qp.size >= 8) {
                    val list = mutableListOf<PdfQuad>()
                    var i = 0
                    while (i + 7 < qp.size) {
                        val pts = listOf(
                            PdfPoint(qp[i].toDouble(), qp[i + 1].toDouble()),
                            PdfPoint(qp[i + 2].toDouble(), qp[i + 3].toDouble()),
                            PdfPoint(qp[i + 4].toDouble(), qp[i + 5].toDouble()),
                            PdfPoint(qp[i + 6].toDouble(), qp[i + 7].toDouble())
                        )
                        val minX = pts.minOf { it.x }
                        val maxX = pts.maxOf { it.x }
                        val minY = pts.minOf { it.y }
                        val maxY = pts.maxOf { it.y }
                        list.add(PdfQuad.fromRect(PdfRect.fromMinMax(minX, minY, maxX, maxY)))
                        i += 8
                    }
                    list
                } else {
                    listOf(PdfQuad.fromRect(rect))
                }
                val ca = tm?.constantOpacity?.toDouble()
                val effColor = if (markupType == MarkupSubtype.HIGHLIGHT) {
                    val op = if (ca != null && ca in 0.01..0.99) ca else AnnotationGeometry.highlightOpacity(color)
                    color.withAlpha(op)
                } else {
                    color.withAlpha(1.0)
                }
                MacPDFAnnotation.Markup(
                    subtype = markupType,
                    bounds = rect,
                    color = effColor,
                    quads = quads
                )
            }
            "Square", "Circle" -> {
                val sc = ann as? PDAnnotationSquareCircle
                val lw = sc?.borderStyle?.width?.toDouble() ?: 2.0
                val ic = sc?.interiorColor?.let { pdColorToRgba(it, 1.0) }
                val kind = if (subtype == "Circle") ShapeKind.CIRCLE else ShapeKind.BOX
                MacPDFAnnotation.Shape(
                    shapeKind = kind,
                    bounds = rect,
                    color = color,
                    interiorColor = ic?.takeIf { it.a > 0.001 },
                    lineWidth = lw,
                    tag = nm
                )
            }
            "Ink" -> {
                val bsDict = ann.cosObject.getDictionaryObject(COSName.BS) as? COSDictionary
                val lw = (bsDict?.getDictionaryObject(COSName.W) as? COSNumber)?.floatValue()?.toDouble() ?: 2.0
                val inkListArr = ann.cosObject.getDictionaryObject(COSName.INKLIST) as? COSArray
                val paths = mutableListOf<List<PdfPoint>>()
                if (inkListArr != null) {
                    for (idx in 0 until inkListArr.size()) {
                        val polyArr = inkListArr.getObject(idx) as? COSArray ?: continue
                        val pts = mutableListOf<PdfPoint>()
                        var i = 0
                        while (i + 1 < polyArr.size()) {
                            val x = (polyArr.getObject(i) as? COSNumber)?.floatValue()?.toDouble()
                            val y = (polyArr.getObject(i + 1) as? COSNumber)?.floatValue()?.toDouble()
                            if (x != null && y != null) {
                                pts.add(PdfPoint(x, y))
                            }
                            i += 2
                        }
                        if (pts.isNotEmpty()) paths.add(pts)
                    }
                }
                if (paths.isEmpty()) return null
                MacPDFAnnotation.Ink(
                    bounds = rect,
                    color = color,
                    lineWidth = lw,
                    tag = nm,
                    paths = paths
                )
            }
            "FreeText" -> {
                val text = ann.contents ?: ""
                val da = ann.cosObject.getString(COSName.DA) ?: ""
                val fontSize = Regex("([0-9]+(?:\\.[0-9]+)?)\\s+Tf").find(da)?.groupValues?.get(1)?.toDoubleOrNull() ?: 16.0
                val alignment = ann.cosObject.getInt(COSName.Q, 0).coerceIn(0, 4)
                val fontColor = parseDaColor(da) ?: ColorRgba.BLACK
                MacPDFAnnotation.FreeText(
                    bounds = rect,
                    contents = text,
                    fontSize = fontSize,
                    fontColor = fontColor,
                    alignment = alignment
                )
            }
            else -> null
        }
    }

    private fun parseDaColor(da: String): ColorRgba? {
        val rgb = Regex("([0-9.]+)\\s+([0-9.]+)\\s+([0-9.]+)\\s+rg").find(da)
        if (rgb != null) {
            val r = rgb.groupValues[1].toDoubleOrNull() ?: return null
            val g = rgb.groupValues[2].toDoubleOrNull() ?: return null
            val b = rgb.groupValues[3].toDoubleOrNull() ?: return null
            return ColorRgba(r, g, b, 1.0)
        }
        val gray = Regex("([0-9.]+)\\s+g").find(da)
        if (gray != null) {
            val v = gray.groupValues[1].toDoubleOrNull() ?: return null
            return ColorRgba(v, v, v, 1.0)
        }
        return null
    }

    private fun pdColorToRgba(pdColor: PDColor?, alpha: Double): ColorRgba {
        val comp = pdColor?.components ?: return ColorRgba.YELLOW.withAlpha(alpha)
        return when (comp.size) {
            1 -> {
                val g = comp[0].toDouble().coerceIn(0.0, 1.0)
                ColorRgba(g, g, g, alpha)
            }
            3 -> ColorRgba(
                comp[0].toDouble().coerceIn(0.0, 1.0),
                comp[1].toDouble().coerceIn(0.0, 1.0),
                comp[2].toDouble().coerceIn(0.0, 1.0),
                alpha
            )
            4 -> {
                val c = comp[0].toDouble()
                val m = comp[1].toDouble()
                val y = comp[2].toDouble()
                val k = comp[3].toDouble()
                val r = (1.0 - c) * (1.0 - k)
                val g = (1.0 - m) * (1.0 - k)
                val b = (1.0 - y) * (1.0 - k)
                ColorRgba(r.coerceIn(0.0, 1.0), g.coerceIn(0.0, 1.0), b.coerceIn(0.0, 1.0), alpha)
            }
            else -> ColorRgba.YELLOW.withAlpha(alpha)
        }
    }

    private fun PDRectangle.toPdfRect(): PdfRect =
        PdfRect.fromMinMax(
            min(lowerLeftX.toDouble(), upperRightX.toDouble()),
            min(lowerLeftY.toDouble(), upperRightY.toDouble()),
            max(lowerLeftX.toDouble(), upperRightX.toDouble()),
            max(lowerLeftY.toDouble(), upperRightY.toDouble())
        )
}
