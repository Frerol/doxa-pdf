# 05 — UX Design

## 1. Design principles

1. **The page is the interface.** Chrome is minimal while reading and toolbars auto-hide. Tools appear where the hand already is.
2. **One gesture to mark up.** The highlighter, pen and eraser are always one tap away when a document is open.
3. **Predictable input.** The stylus always writes with the current pen. Fingers read (scroll, zoom, tap), and finger tools are picked from the toolbar. Mouse/keyboard follow desktop conventions.
4. **Familiar, not copied.** Reading and annotating should feel very close to the most popular commercial mobile PDF readers, so people switching to Doxa feel at home ([§8](#8-familiar-layout-and-workflows)). The visual identity stays Doxa's own: Material 3, own logo, icons and colours ([Vision §3](01-vision-and-scope.md#3-product-inspiration-and-originality)).

## 2. Screen map

```mermaid
flowchart LR
  Home[Home / Library<br/>Recents · Favorites · Folders] --> Reader
  Reader[Reader] --> Outline[Outline panel]
  Reader --> Thumbs[Thumbnails]
  Reader --> Search[Search panel]
  Reader --> Review[Annotations review panel]
  Reader --> Bookmarks[Bookmarks panel]
  Reader --> ViewOptions[View options<br/>layout, page colours]
  Home --> Settings[Settings<br/>search · General · Viewing · Tabs · Annotating · Stylus · Dictionaries · About]
```

View options saves layout, cover page, tap zones, keep zoom and page colours as global defaults. Right-to-left page order is per document.

**Library file actions** (FR-FILE-011, maintainer decision 2026-11-26): each document in Recents, Favorites and a library folder has a
⋮ menu with **Rename**, **Move** and **Delete**. Long-press selects several documents and shows a selection bar with the same actions
for the whole selection (except Rename), plus **Select all**; while selecting, a tap selects, and Back or a tab change ends selection. Rename keeps the `.pdf` extension and the reading state. Delete always asks first.
Move opens Doxa's own folder picker: the library folders on the same storage, then their subfolders level by level, and
**Move here**. It is offered only for documents inside a library folder, because the system can move only between folders the app has access to.

## 3. Reader layout by size class

| Size class | Layout |
|---|---|
| **Compact** (phones) | Top app bar, a bottom action bar in portrait, and the annotation tools as a **second row at the top** (§7, "Phones"). Panels open as full-screen pages. |
| **Medium** (small tablets, split screen) | Tabs row + annotation toolbar **fixed at the top**. The side panel docks on the left when it fits, otherwise it opens as a modal sheet. |
| **Expanded** (large tablets, desktop) | Tabs row, annotation toolbar **fixed at the top**, a **side panel docked on the left** (bookmarks, contents, annotations) and a full-screen thumbnail grid (§7). |

### Annotation toolbar (all sizes)
`[Smart highlighter] [Underline] [Strikeout] [Squiggly] [Pen] [Highlighter pen] [Shapes] [Eraser] [Select] [Lasso] [Note] [Text box] [Stamp] | [Undo] [Redo] | [Hide ⌃]`

The tools and their behaviour are in §7, "Annotation toolbar (maintainer decisions 2026-11-28)".

- A long press on a tool opens its options (color palette, width, opacity, pressure); a tap on the active tool leaves it
  (maintainer decision 2026-12-08, #280). Tapping the active preset also opens its options.
- Tool state is **sticky** until the user switches tools or presses Esc or the back gesture.
- The current color appears as the tool's tint, so the state is visible at a glance.

## 4. Key interactions

| Scenario | Touch | Stylus | Mouse/keyboard |
|---|---|---|---|
| Scroll/zoom | Drag / pinch | — (the stylus never pans) | Wheel / Ctrl+wheel |
| Select text | Long-press, then handles | Long-press or side button | Click-drag |
| Look up a word | Select it → **Dictionary** (popup; bottom sheet on phones) | Same | Select → Dictionary (context menu) |
| Highlight (tool active) | Select text → menu (a finger never annotates) | Drag over text | Drag |
| Write | — (a finger never annotates) | Pen tool | Pen tool + drag |
| Erase | Eraser tool | Eraser tip / side button | Eraser tool, or `E` |
| Undo | Two-finger tap (optional), toolbar | — | Ctrl+Z / Ctrl+Shift+Z |
| Edit annotation | Tap → context bar | Tap | Click, Delete key |

Default desktop shortcuts: `H` highlight, `U` underline, `P` pen, `E` eraser, `L` lasso, `N` note, `Esc` back to view,
`Ctrl+F` search, `Ctrl+O` open, `Ctrl+W` close tab, `Ctrl+Tab` next tab, `F11` fullscreen, `Ctrl+0/1/2` zoom presets.

## 5. Visual design

- Material 3 with a **Doxa purple seed color** (`#7048E8`) and dynamic color on Android 12+.
- Default palette for study markup, chosen for legibility under multiply blend and tuned for color-vision deficiencies: yellow, green, blue, pink, orange, purple. Users can relabel colors (for example "Definition", "Exam", "Doubt"), and the labels drive review-panel filtering.
- App icon and brand assets are original. The icon is the italic lowercase delta (δ, for δόξα) of EB Garamond (weight 600),
  in four colours, magenta → green → purple → orange, with hard cuts (#78). Sources are in [`assets/brand/`](../../assets/brand/)
  (dark, light, transparent, splash, single-colour), rebuilt by `tools/generate_brand_glyph.py`. On Android the app icon is a closed
  book on Doxa purple, with a GFS Neohellenic delta in the same four colours on its dark cover (maintainer decision 2026-12-28).

### The Doxa look (maintainer decision 2026-11-26, #80)

Chosen from five directions: the **Dashboard** home and the **Night** reader. The mockups are on a private design canvas that the
maintainer keeps; this section is what the app follows.

- **One font family:** Manrope (SIL OFL 1.1, bundled; source in `app/assets/fonts/README.md`) for the whole interface. Headings are
  heavy (800) and slightly tight. PDF pages keep their own fonts.
- **Colours:** neutral surfaces, the same with dynamic colour on or off; only the accent follows the seed or the wallpaper.

  | Role | Light | Dark |
  |---|---|---|
  | Background | `#F5F6FA` | `#161A23` |
  | Cards, list rows | `#FFFFFF` | `#1E2330` |
  | Raised controls | `#E8EAF0` | `#262C3A` |
  | Behind the PDF page | `#E8EAF0` | `#10131A` |
  | Text / secondary text | `#161A23` / `#5A6070` | `#E6E8EF` / `#9AA3B5` |
  | Lines | `#DDE0E8` | `#262C3A` |

  The four brand colours (magenta `#D6336C`, green `#2BAE66`, purple `#7048E8`, orange `#F08C00`) mark folders and tabs, never
  text on their own. Text keeps a 4.5:1 contrast.
- **Shapes:** cards 18–24 px corners, buttons and fields 14 px, dialogs 24 px; no elevation shadows on cards.
- **Home (Dashboard):** no tabs. One screen holds a large **Continue reading** card (cover, title, page, a progress ring and
  "Continue on p. N"), **Favorites** as a shelf of covers, **Folders** as tiles (with Add folder), and **Recents** as rows. Each
  section has "See all", which opens its full list (the current lists, with search, sort and multi-selection).
- **Reader (Night):** a compact app bar (back, side-panel button, title, page number in tabular figures, tools). Under it, the tab
  row has browser-like tabs with a top stripe in the document's colour. Both hide together in full screen.
  - The **side panel** and the **thumbnail grid** follow "Reader navigation and chrome" in §7.
- **App theme and page colour are separate:** light and dark change the bars, tabs and panels. The page follows its own colour
  option in View options (normal, night, sepia, custom).

## 6. Accessibility

- Semantic labels on every control, with tooltips on desktop.
- Full keyboard navigation and a visible focus indicator.
- Respects OS text scaling and reduced motion. High-contrast theme.
- Annotation colors are never the only signal: the review panel also shows type icons and color labels.

## 7. Decisions from the MVP session (2026-11-24)
- **No explicit annotate mode for the stylus**: the S Pen always writes. Finger tools (markup, notes, shapes) are chosen in the toolbar, and otherwise the finger only reads.
- **Toolbar fixed at the top** on tablets. Phones also put the tools in a row at the top (changed 2026-11-26, §7 "Phones"); the bottom holds the tool's presets.
  Changed 2026-11-28: on tablets and desktop the toolbar can be docked to any edge (§7, "Annotation toolbar").
- **Tabs on tablets** as well as desktop.
- **Tabs (FR-FILE-007), maintainer decisions 2026-11-26:**
  - On medium and expanded widths the tab row sits **under the reader's app bar** and hides with it. Each tab has its own close button,
    and a long press drags a tab to another place.
  - On phones a button in the reader's app bar shows how many tabs are open. It opens a **grid of the tabs' first pages**; a tap shows
    a tab, and ✕ closes it.
  - The open tabs come back after a restart. Each document reopens when its tab is first shown, and a file that is gone closes its tab with a message.
  - Opening a document from home **adds a tab**. A document that is already open shows its tab instead.
  - Back returns home and keeps the tabs.
  - There is **no fixed tab limit**. Only the active tab keeps its document open in the engine; the others keep their place and reopen
    there when shown, limiting memory use when several large books are open as tabs (NFR-PERF-006).

### Reader navigation and chrome (maintainer decisions 2026-11-26)
Generic requirements for the reader, written from observations of the reference layout (§8) and the maintainer's choices.
Each point below is the target for alpha 1 unless it names a feature that is not built yet; a feature that is not built is never shown.

**Bars and taps**
- A **single tap in the middle** of the page hides the app bar, the tab row, the scrubber, the history control and the
  system bars together (the page indicator stays, below); the next tap shows them again. This works in every mode, not only in full screen (#95). At fit zoom the page re-fits to the taller area.
- Bars **never hide on scroll**.
- With the edge-tap option on, a tap within about the outer **10–15% of the screen width** turns to the previous or next page (or spread)
  and does not toggle the bars.

**Save and close (FR-SAVE-001, FR-SAVE-003, FR-SAVE-005)**
- The reader's **⋮** menu offers **Save** (enabled when there are unsaved changes), **Save a copy…** (Android), and a checked
  **Autosave** item that shows and toggles the setting for this document. The library remembers the choice. A null choice follows
  the global autosave setting.
- While autosave is off and the document has unsaved changes, the app bar shows a **Save** button and a dot precedes the document
  title in the tab row and the phone's tab grid. Saving writes the changes to the original and clears both indicators.
- Closing a tab with unsaved changes while autosave is off asks whether to **Save**, **Discard**, or **Cancel**. On Android,
  **Save a copy…** writes the edited PDF through the system picker, leaves the original untouched, discards the recovery journal
  and closes the tab. Cancelling the picker keeps the tab open with its unsaved changes.

**Page indicator, scrubber and history**
- The **page indicator** sits at the top left of the page area, under the tab row: the page label, then the position and total, for
  example "iv (6 / 120)". In a spread it names the last visible page. At fit zoom in paged layouts it is a plain strip; when zoomed in or
  scrolling continuously it becomes a small floating pill over the page. The page number leaves the app bar.
  It **stays visible when the bars hide and in full screen**, at the same place, below the tool row when the row is drawn over the page
  there (maintainer decision 2026-11-30, #222).
- A **scrubber grip** sits on the bottom edge of the page area. Its position across the width maps to the page. Dragging it turns pages live
  and updates the indicator, with a thin track shown only while dragging and no preview bubble. In vertical scrolling it moves to the right
  edge and works as a fast-scroll handle. Its range follows the page area, so it shrinks when the side panel is open.
- After a jump (contents entry, thumbnail, link, search result) a small **back/forward control** appears at the bottom left. It walks the
  jump history like a browser and fades to a faint state when idle.

**Zoom**
- No zoom buttons, percentage or slider in the bars. **Pinch** zooms freely.
- **Double tap** toggles between fit and about 2.5× around the tapped point.
- **Fit page** or **fit width** is a setting (Settings → Viewing), default fit width (#120). Pinching out stops when the whole page is on the
  screen, with either fit (maintainer decision 2026-12-28, #425), unless **Zoom out past the fit** is on. A double tap goes back to the chosen fit. **Keep zoom when turning pages** is a setting, on by default.
- Desktop keeps its keyboard zoom shortcuts (§4).

**Side panel** (bookmarks, contents, annotations)
- Opens and closes with its app-bar button. It docks **on the left** (maintainer choice), below the tab row, so the app bar and tabs stay
  full width above it. It takes about a quarter of the width in landscape and about two fifths in portrait on tablets; on phones it is a full-screen sheet.
- It **docks, never overlays**: no scrim, and the page area narrows. At fit zoom the page re-fits to the narrower area. When zoomed in, the
  zoom and position are kept and the page is clipped at the panel. Closing it gives the width back with the same zoom and position.
- Three icon tabs switch its content, in this order: **Bookmarks**, **Contents**, **Annotations**. The header shows the section name and a close
  button, plus the section's own tools (search, and expand/collapse all for contents; sort and filter for annotations).
- Contents rows show the title on the left and the **page label** on the right; nested entries are indented under a chevron that expands them.
- **Editing the contents (FR-BOOK-003, maintainer decision 2026-12-27):** a pencil in the section's tools turns the edit mode on, so that
  reading never changes anything by accident.
  - A tap on an entry offers Rename, Set to current page and Delete. Deleting takes the entries below it too, and a message offers to undo.
  - A handle beside each entry drags it: on the edge of another entry to change the order, on its middle to put it inside.
  - "Add entry" makes one for the current page, with the selected text as its title when there is any.
  - A phone shows the same mode in its full-screen panel. Undo and redo of the tool row work on these edits too.
- Tapping an entry jumps there and **keeps the panel open** on tablets (it closes on phones). A tap on the page toggles the bars and leaves
  the panel open; when the bars hide, the panel takes the full height.

**Thumbnails**
- A separate app-bar button opens a **full-screen thumbnail grid** that replaces the reader, with its own bar and back arrow (the tab row is hidden).
- The grid adapts to the width: about 4 columns in portrait and 6 in landscape on the reference tablet. Each thumbnail has its page label
  centred at the bottom edge, and the current page's label uses the accent colour.
- Tapping a thumbnail opens that page and closes the grid, keeping the zoom. The back arrow and system Back close the grid and stay in the document.
- A **long press** selects a page (#397, ADR-0026). While selecting, a tap or long press adds or takes away a page. Selected thumbnails
  have a check mark and an outline. The bar shows the count and **Remove**, greyed out when every page is selected. The close button,
  Back and taking away the last selected page all return to the ordinary grid.
- **Remove** acts at once and offers **Undo** in a message while that removal is still the last step. Outside selection the grid's bar
  has **Undo**, enabled when the last step changes pages. The grid stays near the same place as pages are removed or restored.
- **Rotate** (#430), before Remove, turns the selected pages a quarter turn clockwise, each tap one step to undo. The selection stays, so
  tapping again turns them further.
- Note pages are inserted from the grid ("Note pages and page flaps" below).

**View options**
- A **centred dialog** over a dimmed reader (about half the width in landscape, three quarters in portrait). Changes apply live behind it.
  It closes with **OK**, a tap outside or Back (maintainer decision after the tablet check of #127, 2026-11-27).
- In order: **Layout** as a row of choice tiles (single page, two pages, cover + two pages, and reflow when it exists); **Scrolling** as
  three choices: page by page, vertical or horizontal (two-page layouts are always page by page); **Page colour** as three presets
  (normal, night, sepia) and a "more" button that opens paper/text combinations and custom colours (a colour wheel and a hex code, #128);
  **Actions** (crop) when they are built. Rotating is in the thumbnail grid, above.
- Choice tiles are as large as their content, and all tiles of a row share the size of the largest one.
- Two pages pair from the first page: (1, 2), (3, 4). Cover + two pages shows page 1 alone on the right half, then (2, 3), (4, 5), and a lone last
  page on the left half. Turning moves by spread.

**Settings**
- A **search field** at the top that filters settings as the user types.
- Categories in order: **General, Viewing, Tabs, Annotating, Stylus** (plus Dictionaries and About, which Doxa has). Each category is one
  scrolling page with section headers; there are no deeper sub-pages.
- Each row has a title, a one-line description and a trailing switch; a choice opens a small dialog with radio options.
- Doxa's own settings content stays ours: categories and controls follow this structure, and the texts are written by us.

**Phones** (compact width; observed in portrait at about 360 × 800 dp and in landscape at about 800 × 360 dp)
- Same as above: the middle tap that hides everything, the page indicator pill, the back/forward control, double tap, no zoom buttons, and the
  centred view-options dialog. In landscape the dialog scrolls, and its OK button stays pinned at the bottom.
- **Default layout:** continuous vertical scrolling, with the scrubber grip on the right edge. Portrait fits the width, and landscape fits the
  page height. When the bars hide in landscape, the page re-fits to the full height.
- **Portrait bars:** the top bar holds back, the tool-set selector, undo, the tab counter and the overflow menu. A **bottom bar** holds four
  actions: thumbnails, search, reading mode and the navigation list. Both hide with the middle tap.
- **Landscape bars:** there is no bottom bar. Its actions join the top bar, and the top bar draws over the page.
- **Tabs:** there is no tab row. A counter opens the tab grid of §7 "Tabs": two columns of cards, each with the name, a close button and the
  current page, with long-press drag to reorder.
- **Navigation list and thumbnails** are **full-screen pages** in both orientations, with a back arrow, the same section tabs (contents
  first) and the same rows. Tapping an entry or a thumbnail **closes the page** and jumps. Thumbnails use 3 columns in portrait and 6 in landscape.
- **Annotation tools:** choosing a tool set adds a **second row under the top bar**, never at the bottom. Undo moves into that row.
  - **Portrait:** the row scrolls sideways. A selected tool replaces the bottom bar with a **preset bar**: four presets of that tool and a close button.
  - **Landscape:** all tools fit in the row. The presets open inline in the row, next to the selected tool, and tapping the selected tool again deselects it.
  - The chevron on the active preset opens a **style sheet**: a live preview, then colour, thickness and opacity. A bottom sheet in portrait, a
    centred panel about half the width in landscape. The colour row opens a palette page inside the same sheet.
  - The page indicator and the back/forward control hide while a tool is active.
- **Text selection:** two handles and a floating menu under the selection, with copy, translate, dictionary and more, and the markup actions
  (highlight, underline, squiggly, strikeout). The menu uses two rows in portrait and one row in landscape. A tap elsewhere clears it.
- **Search:** the top bar becomes the search field. Previous and next sit in a pill at the bottom right (where the back/forward control is,
  at the bottom left). A results list opens as a full-width page under the field, with section, snippet and page.
- **Settings:** the categories are a list, and each one opens its own page.
- **Back:** unlike the reference, system Back first clears a text selection, then leaves the active tool, and only then leaves the document.
  The reference closes the document straight away in those states, which loses context.

### Annotation toolbar (maintainer decisions 2026-11-28, #149)
Observed in two leading commercial tablet readers through a behaviour specification (clean-room §3); Doxa follows their layout and flows
with its own icons (Tabler Icons and our own tool glyphs, ADR-0014), colours and words.

- **Position:** the tool row sits under the app bar by default. On medium and expanded widths a handle at its end drags it to the **top,
  bottom, left or right** edge, with drop zones shown while dragging; on a side edge it becomes a vertical rail. The edge is remembered.
  Phones keep the row at the top (§7 "Phones").
- **Tools, in order:** smart highlighter, underline, strikeout, squiggly, pen, highlighter pen, shapes, eraser, select, lasso, note, text box, stamp; then undo
  and redo; then a button that folds the row away. Every markup type is its own button, none hide in a submenu.
  - **A finger never annotates** (maintainer decision 2026-11-28): with any tool it scrolls, zooms and selects text, and the
    selection menu marks the text. The stylus (and the mouse on desktop) annotates, so there is no stylus-only switch.
  - The **smart highlighter** highlights the words a drag passes over, snapping to whole words with a preview, like the other markup
    tools; a drag that does not start on text marks nothing (maintainer decision 2026-11-28). Free highlighter strokes are the
    highlighter pen's. Highlights are drawn with rounded corners.
  - The **smart pen** is out of the row until a clearer design is found (maintainer decision 2026-11-28, #188).
  - The **text box** (FR-NOTE-003, FR-NOTE-007) sits after the note (maintainer decision 2026-11-29, #194).
  - A text markup tool also highlights by dragging over text (FR-MARK-004), snapping to whole words.
- **Undo and redo** are both always in the tool row, greyed out when unavailable.
- **Hiding:** the row stays when a tap hides the bars, and in full screen, drawn over the page. Its last button folds it into a small
  tab in the middle of its edge; the tab brings it back, and the active tool stays active (maintainer decision 2026-11-28).
- **Colours:** highlights offer light highlighter colours; underline, strikeout, squiggly and the pens offer darker line colours.
- **Active tool:** a tonal rounded square behind it. Every tool's glyph shows the colour of its current preset (FR-ANNO-009, ADR-0014).
- **Presets:** each tool has **four presets**. Selecting a tool shows them in a small **options bar** that floats over the page right beside the
  tool's button, below it when the row is at the top (maintainer decision 2026-12-27); phones in portrait keep them in the preset bar at the
  bottom. The options bar's last button, or tapping the active preset again, opens its **style panel**; editing it changes that preset in
  place (FR-INK-009).
- **Style panel:** always a **live preview** at the top.
  - Pens: colour, width (slider plus the exact value), opacity, **pressure on/off** (FR-INK-002), pen type (nib shapes that change how
    width follows pressure), line style (solid, dashed, dotted), a straight-line switch, and stroke stabilisation (the optional arc-length
    smoothing of ADR-0006, never a One-Euro filter). Pen types (maintainer decision 2026-11-28): **ballpoint** (a little thinner under a
    light touch), **fountain** (hairline to full width) and **marker** (almost constant width).
  - Text markup: type, colour, opacity (FR-MARK-008).
  - Colour: a page of preset swatches, a custom colour picker, and recent colours.
- **Eraser:** whole-stroke or partial erasing (FR-INK-005), sizes as its presets, and an "ink only" switch so it does not erase text
  markup. The S Pen side button erases with the same settings (FR-INK-006). Maintainer decisions (2026-11-29):
  - Until the pen lifts, what will be erased turns faint, under the eraser's circle; it goes when the pen lifts (one undo step).
  - Whole-stroke erasing removes the touched stroke only (after a partial pass, the piece that was left), as other readers do.
  - The eraser reaches a stroke's visible edge, not only its centreline, so a wide highlighter erases where it is touched.
- **Move and select (#280, #424):** a hand. A pen tap selects a markup (its menu) or handwriting (the lasso's box and menu); the box's handles
  move, resize and rotate the handwriting, and a tap on nothing clears the selection. A pen drag outside the box moves the page, as a finger
  does with any tool (maintainer decision 2026-12-28). With **no tool** chosen the pen writes with the pen's chosen preset;
  a finger tap near an annotation selects it with any tool (maintainer decisions 2026-12-07/08). The box of a selection and its handles take
  **a finger and the stylus with any tool** (maintainer decision 2026-12-27); a tap or a stroke outside the box lets the selection go. The pen's default first preset is blue.
- **Lasso (FR-INK-008):** a box with handles to move, resize and **rotate**, and a pop-up with style (colour, width, opacity, line style and fill where supported), copy, delete, and
  **bring forward / send back**. Maintainer decisions (2026-11-29):
  - The lasso selects **ink only** (pen and highlighter pen strokes; notes and text boxes when they come). Text markup belongs to its text
    and stays edited by tapping it (its menu).
  - **Paste:** after copying, a long press of the stylus on an empty spot with the lasso shows "Paste"; the copy lands there, selected, on
    any page or in another open document.
    Maintainer decision (2026-12-27, #347): a **finger's** long press does the same with any tool, or none, but only where there is no text
    under it: on text it selects the text, as always.
- **After a markup** the tool stays active (FR-MARK-003) and the new markup is not selected, so passages can be marked one after another.
  Tapping a markup later opens its menu (FR-MARK-005).

- **Colour modes (FR-VIEW-023, #169):** Doxa's annotations adapt to the page's colour on screen, by how dark the paper is (maintainer
  decision 2026-11-29): on a dark page (night, a dark custom scheme) black ink turns white, navy turns light blue, and a yellow highlight
  becomes a dark amber band that lightens the text above it; on a light page (normal, sepia, a light custom scheme) nothing changes.
  Annotations of other apps are still drawn with the page and tinted like it.

- **Tool settings (maintainer decisions 2026-11-29):**
  - **Area highlight (FR-MARK-009, #202):** a "Rectangle" mode in the text highlighter's style panel. With it on, dragging draws a highlight
    rectangle, for figures and scanned pages; the tool row gets no new tool.
  - **No text on the page (FR-TEXT-007, #203):** a text markup tool used on a page without a text layer says so and points to the rectangle
    mode and the highlighter pen (and to OCR once it comes in alpha 4).
  - **Author name (FR-ANNO-006, #204):** a field in Settings, empty by default; new annotations carry it in `/T` once it is filled.
  - **Default tool behaviours (FR-SET-003):** fixed, with no setting for now: the tool stays on, a finger never
    annotates, and the pressure curve is each preset's pen type. Autosave is a setting, for the app and per document (#279).
  - **Notes on markups (FR-NOTE-002):** see "Notes, drawing extras and review" below.

### Notes, drawing extras and review (maintainer decisions 2026-12-01, #228)
Every answer to #228's questionnaire was its recommended option, except where the insertion of note pages (18) is concerned.

**Notes**
- **Sticky notes (FR-NOTE-001):** a speech bubble in the preset's colour, the same size on screen at every zoom; a tap opens the note.
- **The note editor (FR-NOTE-001, 002):** a card next to the icon on tablets, a bottom sheet on phones, as the other menus.
- **A note on a markup (FR-NOTE-002):** a "Note" button in the markup menu. Maintainer decisions after trying it on the tablet (2026-12-10, #233):
  - A tap on a markup with a note shows its menu with a **card of the note under it** (the first lines); a tap on the card opens the editor.
  - The markup shows a **small circle with an ellipsis** (…) in its colour, unlike the sticky note's bubble, at the **start** of its text and
    **semi-transparent** (50 %), so it hides little of the text; the menu's "Note" button shows the same circle. A tap on the mark opens the note too.
- **Text boxes (FR-NOTE-003, 007):** three bundled free fonts (the app's sans serif, a free serif, a free monospace; each new font passes the
  licence check) plus the system fonts. A tap with the tool creates a box and opens the keyboard; a drag sets its width.
  A tap on an existing box selects it, with handles to move it and change its width and a menu with Edit, Style and Delete; a second tap opens
  the keyboard, so a stray tap while reading does not (maintainer decision 2026-12-27).

**Drawing extras**
- **Shapes (FR-NOTE-004, FR-NOTE-013):** one "Shapes" tool in the row, after the highlighter pen. Its options show every shape (maintainer
  decision 2026-12-27): line, polyline, rectangle, ellipse and cloud; a menu of arrows (filled, open, circle and bar tips, on one end or both; FR-NOTE-014); and a menu with triangle, diamond, trapezium, pentagon, hexagon,
  heptagon and octagon, each menu's button showing the one used last. Each shape keeps its own style. No fill by default; the style panel offers a
  fill in the light highlighter colours, with opacity.
  - A drag of the stylus or the mouse draws the shape, shown live; a finger still scrolls. The tool stays on.
  - A line or an arrow within 3° (as when the lasso turns a selection) of level, upright or 45° takes that angle, drawn with the tool or recognised from the pen (maintainer
    request 2026-12-27).
  - **Polyline:** each press of the stylus adds a corner. A tap on the last corner (a dot) finishes the line, one on the first (a ring) closes
    it. The whole is one undo step; while it is drawn, undo takes back a corner. Another tool, or leaving the document, keeps what is drawn.
  - A tap selects a shape by its outline, and from inside only when it has a fill, so the text inside an empty box stays reachable.
  - Shapes are drawn under the ink. The eraser removes a shape whole, by its outline: handwriting over a fill can be erased without it.
  - The lasso turns lines and arrows like ink. Rectangles and ellipses have no angle in the PDF: they stay upright, and a quarter turn swaps
    their sides.
- **Shape recognition (FR-INK-010):** holding the pen still for **0.5 s** at the end of a stroke turns it into the shape, with a short
  vibration; on by default, switched in the pen's style panel.
  - Only the pen does it, not the highlighter pen. The shape takes the stroke's colour, width, opacity and line style, with no fill, and
    replaces it in one undo step.
  - A rectangle or an ellipse that leans up to 15° is made upright. One drawn at a greater slant becomes a polygon with that angle
    (ADR-0021); an almost round ellipse is always made upright.
  - A triangle keeps its corners; a side that leans up to 7.5° is made level (maintainer request 2026-12-27).
- **Stamps (FR-NOTE-006):** a "Stamp" button after the text box; ✓, ✗, ? and ! as its presets; "Important", "Review" and the user's text
  stamps in its style panel. Maintainer decisions (2026-12-16, #345):
  - A tap places the preset's stamp centred on it, with the stylus, the mouse or a finger, as with the note tool; a finger drag still scrolls.
    The tool stays on, one stamp per tap. On a page shown rotated the stamp stands upright, as a text box does.
  - Symbols are 24 pt squares; text stamps are 20 pt high and as wide as their text. The lasso resizes a placed stamp.
  - ✓ green, ✗ red, ? blue, ! orange; "Important" and "Review" red. Picking a stamp in the style panel gives the preset that colour,
    which the swatches can change.
  - A built-in text is placed in the app's language, and the stamp keeps it.

**Review**
- **Annotations panel (FR-ANNO-003):** each row has the type icon in the annotation's colour, the text excerpt (two lines, or a thumbnail of
  ink), the note in italics (one line) and the page at the right, grouped by page. Filters as chips at the top (colours or labels, type,
  author); the order (page or date) in a menu. A tap goes to the annotation and opens its menu; a long press starts a multiple selection
  (delete, recolour, export). Its bar holds Select all, Colour and Delete; Lock or Unlock and Export are in its ⋮ menu, so the bar fits
  the docked panel (maintainer decision, 2026-12-10).
  A row's icon and ink keep their real colour; when it has less than 3:1 contrast with the panel (black ink at night, a pale yellow by day),
  they get a thin outline in the panel's text colour. The filter chips' swatches are always outlined (maintainer decision, 2026-12-10).
- **Colour labels (FR-MARK-011):** edited in Settings › Annotations › "Colour labels" and by a long press on a swatch in a style panel; the
  label shows under the swatch. The markup and selection menus show the label of their colour in a small tag above the bar, at its start,
  so the bar stays as wide as without it (maintainer decision 2026-12-12, after trying it on the tablet).
- **Show or hide all annotations (FR-ANNO-004):** a "Hide annotations" switch in View options. Doxa's annotations stop being drawn and the
  pages render again without other apps'. It lasts while the document is open and is not saved; the file does not change. While hidden,
  the tools mark nothing: picking one says "Annotations are hidden. Show them to annotate." with a **Show** action.
- **Lock (FR-ANNO-008):** "Lock" in the markup menu, the lasso menu and the panel; a locked annotation looks the same on the page.
  Maintainer decisions after trying it on the tablet (2026-12-10, #243):
  - A locked annotation's menu offers **Unlock** (an open padlock) and nothing that changes it; no closed padlock besides, as Unlock already
    says it is locked. A locked markup's menu also opens its note, read only.
  - The lasso and the eraser skip locked ink, so a **tap on locked ink** opens a small menu with Unlock.
  - A **sticky note** is locked from its own editor too; a locked note opens read only, with Unlock in place of Delete.
  - The lock is the PDF `/F` Locked bit: a request to other readers, not a protection. Some ignore it (Acrobat for Android, tried 2026-12-10).

**Navigation and output**
- **Bookmarks (FR-BOOK-001):** a ribbon button in the reader's app bar, filled on a bookmarked page; a long press names the bookmark.
- **Search results (FR-TEXT-003):** a "Search" tab in the side panel while search is open; a bottom sheet on phones.
- **Export (FR-ANNO-005):** "⋮ › Export annotations" opens a sheet of options (Markdown or plain text, by section or by page, ink or not,
  colours or labels), then **Share** (the Android share sheet) or **Save…** (a `.md` or `.txt` file through the system picker).
  The document's name without `.pdf` is the title and the file name; sections come from the outline, page references use the page labels.
- **A PDF that is not saved (FR-FILE-010, #343):** a digitally signed or read-only PDF is never saved over. A short message says why and that the changes
  can be saved in a copy, and offers **Save a copy**; it stays until dismissed, and autosave shows it once per document. Closing the tab asks the same, without "Save".
  Once a copy is saved, nothing is left to save or recover for the original.
- **Print (FR-SAVE-007):** "⋮ › Print" asks "With annotations" or "Without annotations", then opens the system print dialog.

**Text recognition (FR-UTIL-001, maintainer decisions 2026-12-28, [ADR-0027](../adr/0027-ocr-jobs.md))**
- "⋮ › Recognise text…" offers **this page** or **the whole document**. The message about a page without text offers it too.
- A thin strip in the reader shows the progress ("Recognising 12 of 80") and **Cancel**. Reading and annotating go on. The job pauses while
  the app is not on the screen. Cancel keeps the batches of 20 pages already written.
- Pages with text are skipped. On a single page with only invisible text, Doxa asks before recognising it again.
- A page scanned upside down or on its side is recognised too, and its text runs the way it is read (#414).
- It is not an undo step: "⋮ › Remove recognised text" takes out what Doxa wrote, after a confirmation.

**Note pages and page flaps (FR-NOTE-005, FR-NOTE-012)**
- **Pages are inserted and removed only from the thumbnail grid** (maintainer, 2026-12-28): the reader's ⋮ menu has no page actions.
- **A note page is a real page** of the PDF, its pattern drawn as page content (question 19; ADR-0019).
- **Inserting one (question 18, maintainer's own answer):** the thumbnail grid offers the page styles (blank, ruled, grid, dotted) as
  new pages to **drag into place** between the thumbnails. A button in the grid's bar shows or hides the styles.
  A tap on a style adds the page after the current one, for those who cannot drag. Undo takes the page away again. The button and
  styles hide while pages are selected and return when selection ends.
- **A flap (maintainer's idea, 2026-12-01):** an existing page can get a **flap**, more room to write beside it: the page grows on one side
  and keeps its content where it was (#275, in a beta). The user **chooses the side** (right, left or bottom) and the **pattern** (blank or
  the note page styles), and **resizes the flap by dragging its edge**. The flap action goes in the thumbnail selection bar when one
  page is selected. How it is added and removed is detailed in #275.

## 8. Familiar layout and workflows

Maintainer decision (2026-11-24): the viewer should **strongly resemble the layout and workflows of the leading commercial mobile PDF readers** without being an exact copy.

| Resemble (layout, flows, conventions) | Keep original (identity) |
|---|---|
| Screen structure: top app bar, document tabs, annotation toolbar at the top, side/bottom panels | Name, logo, app icon, splash |
| Tool order and grouping in the annotation toolbar; long-press for tool options | Icon set (Tabler Icons and our own tool glyphs, [ADR-0014](../adr/0014-tabler-icons-and-tool-glyphs.md)), illustrations |
| Viewing modes, page navigation, thumbnail grid, outline and annotation list panels | Colour palette (Doxa seed colour) and typography |
| Gestures: pinch/double-tap zoom, swipe paging, tap to show/hide chrome | UI texts and help content (written by us) |
| Annotation selection handles, context menu actions, colour/thickness pickers | Store listing, screenshots and marketing |

Why: familiar workflows lower the switching cost, while copying trade dress (the distinctive overall look) or branding would create trademark and
copyright risk (R10) and could mislead users about affiliation. **No other product is named in this repository.** Detailed screen-by-screen references
are agreed with the maintainer outside the repo and recorded here only as generic requirements.

## 9. Getting a dictionary

Maintainer decision (2026-11-25), amended by [ADR-0010](../adr/0010-dictionary-downloads-in-app.md) (2026-11-26): dictionaries are never
bundled, and a student must never have to search the web for one. Getting the first one takes two taps inside Doxa (FR-TEXT-008, FR-TEXT-009, FR-TEXT-012).

1. **Empty state.** Tapping **Dictionary** with no dictionary installed opens the usual popup (bottom sheet on phones) with a short explanation
   and two actions: **Get dictionaries** and **Import file**. Settings → Dictionaries shows the same explanation and **Get dictionaries**
   action, with the import controls described below.
2. **Get dictionaries** opens Doxa's own list of the packs it builds, fetched only when the list opens (ADR-0010). Portuguese and English come
   first; translation packs belong to the separate Translate action (#100). Each entry gives its language, size, source and licence and says
   whether it is installed. Without a network the list says so and still offers the import actions.
3. **Download in one tap.** A tap shows the size and starts the download, asking first on a metered connection. The download shows its progress
   and can be cancelled. Doxa checks the SHA-256, then imports, validates and enables the pack, and confirms with a snackbar.
   No looked-up word ever leaves the device ([NFR-SEC-001](02-requirements.md#25-security--privacy-sec)).
4. **Manual paths stay.** `docs/dictionaries.md` lists the same packs for the browser, and opening a downloaded `.zip` offers Doxa in
   "Open with". **Import file** opens the system picker, which starts in Downloads when possible.

The packs are **built by Doxa** from free sources (Wiktionary via Wiktextract, CC BY-SA; WordNet for a compact English option), converted to
StarDict by a script in `tools/` and published as release assets with their SHA-256, attribution and license file. Built packs keep the
quality, the links and the attribution under our control. Users can still import any other StarDict dictionary.

Import is forgiving: a `.zip` with nested folders, a folder, or loose files all work, and a missing companion file (`.idx`, `.dict`) is
named in a clear error. **Import file** takes a `.zip` or several loose files. **Import folder** takes an unpacked dictionary.
Settings → Dictionaries shows the two import actions side by side as icons with tooltips in the app bar and as labelled buttons above the
dictionary list and in the empty state. Each import ends with one snackbar: what was added, then the first problem. Settings → Dictionaries
lists each dictionary with its name, size and source, and lets the user enable, disable, reorder and remove it.
