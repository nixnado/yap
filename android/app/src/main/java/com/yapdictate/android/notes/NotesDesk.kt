package com.yapdictate.android.notes

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.yapdictate.android.core.YapNote
import com.yapdictate.android.core.YapNotes

/**
 * The notes laid side by side: a clean sheet first, then yours, the last touched nearest. They
 * keep their places while they're out, so nothing jumps as you write.
 */
@Stable
class NotesDesk(private val notes: YapNotes) {
    var pages by mutableStateOf<List<String>>(emptyList())
        private set
    private val open = HashMap<String, NoteEditing>()
    private var clean = YapNote()

    fun editing(id: String): NoteEditing =
        open.getOrPut(id) { NoteEditing(notes.find(id) ?: if (id == clean.id) clean else YapNote(id = id)) }

    /** Whose notes these are, when they're only somebody's. */
    var person: String? = null
        private set

    /** Lays them out afresh, all of them or only [person]'s. The page to start on: the last note touched, or the clean sheet. */
    fun lay(person: String? = null): Int {
        this.person = person
        open.clear()
        clean = sheet()
        val out = notes.notes.value.filter { person == null || it.person == person }
        pages = listOf(clean.id) + out.map { it.id }
        val last = out.maxByOrNull { it.updatedAtMillis } ?: return 0
        return pages.indexOf(last.id)
    }

    /** Keeps what's on page [id]. Once the clean sheet has something on it, another takes its place. */
    fun keep(id: String) {
        val note = editing(id).current()
        notes.put(note)
        if (id == clean.id && !note.isBlank) {
            clean = sheet()
            pages = listOf(clean.id) + pages
        }
    }

    private fun sheet() = YapNote(paper = notes.nextPaper(), person = person)

    fun pin(id: String) {
        editing(id).run { pinned = !pinned }
        keep(id)
    }

    /** Takes note [id] away; [putBack] undoes it. */
    fun remove(id: String): YapNote? {
        open.remove(id)
        pages = pages - id
        return notes.remove(id)
    }

    fun putBack(note: YapNote) {
        notes.put(note)
        if (note.id !in pages) pages = pages.toMutableList().apply { add(1.coerceAtMost(size), note.id) }
    }

    /** All put away: what was emptied goes, the rest is written down. */
    fun clear() {
        for ((id, editing) in open) {
            val note = editing.current()
            if (note.isBlank) notes.remove(id) else notes.put(note)
        }
        open.clear()
        notes.flush()
    }
}
