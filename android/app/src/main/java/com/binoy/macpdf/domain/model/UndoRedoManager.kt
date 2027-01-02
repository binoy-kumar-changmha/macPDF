package com.binoy.macpdf.domain.model

sealed class AnnotationAction {
    abstract val pageIndex: Int

    data class Add(
        override val pageIndex: Int,
        val annotations: List<MacPDFAnnotation>
    ) : AnnotationAction()

    data class Remove(
        override val pageIndex: Int,
        val annotations: List<MacPDFAnnotation>
    ) : AnnotationAction()

    data class Replace(
        override val pageIndex: Int,
        val removed: List<MacPDFAnnotation>,
        val added: List<MacPDFAnnotation>
    ) : AnnotationAction()

    data class Update(
        override val pageIndex: Int,
        val previous: List<MacPDFAnnotation>,
        val updated: List<MacPDFAnnotation>
    ) : AnnotationAction()
}

/**
 * Bounded multi-step undo/redo history operating over immutable page-annotation maps.
 */
class UndoRedoManager(private val maxHistory: Int = 200) {
    private val undoStack = ArrayDeque<AnnotationAction>()
    private val redoStack = ArrayDeque<AnnotationAction>()

    val canUndo: Boolean get() = undoStack.isNotEmpty()
    val canRedo: Boolean get() = redoStack.isNotEmpty()

    fun record(action: AnnotationAction) {
        undoStack.addLast(action)
        while (undoStack.size > maxHistory) {
            undoStack.removeFirst()
        }
        redoStack.clear()
    }

    fun clear() {
        undoStack.clear()
        redoStack.clear()
    }

    fun undo(
        annotationsByPage: Map<Int, List<MacPDFAnnotation>>
    ): Pair<Map<Int, List<MacPDFAnnotation>>, Int?>? {
        if (undoStack.isEmpty()) return null
        val action = undoStack.removeLast()
        redoStack.addLast(action)
        val updated = applyInverse(action, annotationsByPage)
        return updated to action.pageIndex
    }

    fun redo(
        annotationsByPage: Map<Int, List<MacPDFAnnotation>>
    ): Pair<Map<Int, List<MacPDFAnnotation>>, Int?>? {
        if (redoStack.isEmpty()) return null
        val action = redoStack.removeLast()
        undoStack.addLast(action)
        val updated = applyForward(action, annotationsByPage)
        return updated to action.pageIndex
    }

    private fun applyForward(
        action: AnnotationAction,
        state: Map<Int, List<MacPDFAnnotation>>
    ): Map<Int, List<MacPDFAnnotation>> {
        val current = state[action.pageIndex].orEmpty().toMutableList()
        when (action) {
            is AnnotationAction.Add -> {
                val existingIds = current.map { it.id }.toSet()
                for (ann in action.annotations) {
                    if (ann.id !in existingIds) current.add(ann)
                }
            }
            is AnnotationAction.Remove -> {
                val removeIds = action.annotations.map { it.id }.toSet()
                current.removeAll { it.id in removeIds }
            }
            is AnnotationAction.Replace -> {
                val removeIds = action.removed.map { it.id }.toSet()
                current.removeAll { it.id in removeIds }
                current.addAll(action.added)
            }
            is AnnotationAction.Update -> {
                val byId = action.updated.associateBy { it.id }
                for (i in current.indices) {
                    val replacement = byId[current[i].id]
                    if (replacement != null) {
                        current[i] = replacement
                    }
                }
            }
        }
        return updatePageMap(state, action.pageIndex, current)
    }

    private fun applyInverse(
        action: AnnotationAction,
        state: Map<Int, List<MacPDFAnnotation>>
    ): Map<Int, List<MacPDFAnnotation>> {
        val current = state[action.pageIndex].orEmpty().toMutableList()
        when (action) {
            is AnnotationAction.Add -> {
                val removeIds = action.annotations.map { it.id }.toSet()
                current.removeAll { it.id in removeIds }
            }
            is AnnotationAction.Remove -> {
                val existingIds = current.map { it.id }.toSet()
                for (ann in action.annotations) {
                    if (ann.id !in existingIds) current.add(ann)
                }
            }
            is AnnotationAction.Replace -> {
                val removeIds = action.added.map { it.id }.toSet()
                current.removeAll { it.id in removeIds }
                current.addAll(action.removed)
            }
            is AnnotationAction.Update -> {
                val byId = action.previous.associateBy { it.id }
                for (i in current.indices) {
                    val replacement = byId[current[i].id]
                    if (replacement != null) {
                        current[i] = replacement
                    }
                }
            }
        }
        return updatePageMap(state, action.pageIndex, current)
    }

    private fun updatePageMap(
        state: Map<Int, List<MacPDFAnnotation>>,
        pageIndex: Int,
        pageList: List<MacPDFAnnotation>
    ): Map<Int, List<MacPDFAnnotation>> {
        val next = state.toMutableMap()
        if (pageList.isEmpty()) {
            next.remove(pageIndex)
        } else {
            next[pageIndex] = pageList
        }
        return next
    }
}
