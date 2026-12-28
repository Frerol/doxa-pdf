# ADR-0026 — Removing pages, with undo from a copy of the document

- **Status:** Accepted (maintainer decision 2026-12-28)
- **Date:** 2026-12-28

## Context

Alpha 4 lets the user remove pages from a PDF (#397, part of FR-UTIL-002). [ADR-0019](0019-note-pages.md) already has `RemovePages`,
`PdfEngine.deletePages` and the shift of everything kept by page, but only for empty note pages whose insertion is undone: those can be
drawn again from their size and style. An original page cannot, and it has content, annotations, bookmarks, links and outline entries.

The maintainer decided (2026-12-28) that pages are inserted and removed only from the thumbnail grid.

Measured with the pinned PDFium 160.0.8179.0 on Linux, on `navigation.pdf` (6 pages) and a 102 MB book of 1,275 pages:

- After `FPDFPage_Delete` and a full save, the page object is gone from the file, even when an outline entry still points to it. That
  entry is left with a broken destination.
- `FPDF_ImportPages` puts the page back from a copy, but not whole: on `navigation.pdf` the link on the page lost its destination, and
  the outline entry to the page stayed broken.
- For the book, a full save to disk took about 0.5 s, and deleting one page and saving about 0.2 s. `qpdf --check` finds no errors in the
  small files.

## Decision

1. **In the grid.** A long press on a thumbnail starts a selection; taps then add or take away pages. The bar shows how many are selected
   and a Remove button, disabled when every page is selected. There is no confirmation: the pages go at once, and a message offers Undo.
   The grid's bar also gets an Undo button, for insertions too. Outside a selection a tap still opens the page. Actions on one page, such
   as the flap (#275), and later rotate, duplicate and move, go in the same bar.
2. **One command.** Removing any set of pages, adjacent or not, is one step to undo and one engine call on both instances. The command
   holds the page indexes, the id of the copy below and the bookmarks on those pages. Undoing note page insertions stays as it is.
3. **Undo from a copy.** Before the removal, the engine writes the editing instance, unsaved annotations included, with the usual full
   save to a file in the app's private storage (not the cache, which the system may clear). Undo loads both instances from it. Undo runs
   in reverse order, so by then every later edit is undone and the copy is the state to return to, with its links, outline and labels.
   Redo removes the pages again.
4. **How long a copy lives.** Until its step leaves the undo history or the document closes, and in any case while the journal
   ([ADR-0013](0013-annotation-journal-and-autosave.md)) names it. At launch, copies no journal names are deleted. If the copy cannot be
   written, for example with a full disk, nothing is removed and a message says why.
5. **After a crash or a kill.** With the removal unsaved, the file still has the pages: replaying the journal removes them again, and
   the whole recovery is one step to undo, as today. If the removal was saved and then undone, the journal names the copy, and replay
   loads it. If the file was changed by another app, page removals and restorations are not replayed, and the prompt reports them.
   Once a removal is saved and the document closed, the pages cannot be brought back, as with any other edit.
6. **Outline entries** to a removed page point to the next page that remains. If the next entry in the outline already starts at or
   before that page, or no page remains after it, the whole section is gone: the entry is removed, unless it has entries under it that
   stay, in which case it takes the target of the first of them.
7. **Links** to a removed page stay on their pages and do nothing. Doxa does not edit the links of the PDF.
8. **Page labels.** The pages that remain keep their labels, as in ADR-0019.
9. **PDFs with limits.**
   - Read-only and signed: pages can be removed, and Doxa offers "Save a copy" as for annotations (FR-FILE-010). The original is untouched.
   - Encrypted: allowed, and the copy keeps the encryption. With page labels it is refused with a message, as note pages are. The outline
     cannot be written (ADR-0018), so entries to removed pages do nothing.

## Consequences

- Undo brings back exactly what was there, without a second way of storing pages. Reordering, rotating and duplicating can use the same
  copy when their inverse is not simple.
- Each removal costs a full copy of the document on disk while it can be undone: 102 MB for the book above, once per step. It also adds
  that write to the time of the removal; the time on the tablet is still to be measured.
- The copy holds the user's document in the app's private storage, a removed page included, until it is deleted.
- The journal gets new commands, so its `format` goes up; sessions written before are still read.
- Tests: undo, redo and recovery with links, annotations, bookmarks and outline; pages that are not adjacent; a save between removal and
  undo; a failed copy; cleaning up at launch; encrypted and signed files.

## Alternatives considered

- **Keeping only the removed pages and importing them back:** much smaller, but loses link destinations and leaves the outline broken,
  as measured above.
- **Keeping the copy in memory:** no file to clean up, but a large book costs its whole size per removal, and a crash loses it when the
  journal needs it.
- **Marking pages as removed and deleting them only on save:** undo is trivial until the save, but autosave saves after 5 s, and every part
  that counts pages would need two numberings.
- **Asking for confirmation instead of undo:** one more tap each time, and it does not help who notices the mistake afterwards.
- **Removing every outline entry to a removed page:** simpler, but removing only the first page of a chapter would lose the chapter.
