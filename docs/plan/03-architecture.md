# 03 — Architecture

## 1. Principles

1. **The study loop is the hot path.** Reading, markup and ink get dedicated rendering paths. Nothing else may add latency to them.
2. **PDF is the source of truth for annotations.** No proprietary sidecar format. App-only data (recents, progress, presets) lives in a local database.
3. **The engine sits behind an interface.** The UI never calls PDFium directly ([NFR-MAINT-004](02-requirements.md#26-maintainability-maint)).
4. **PDFium is single-threaded.** All native calls go through one engine worker with a priority queue.
5. **Pure Dart where possible.** Native code only for PDFium and platform features Flutter lacks (low-latency ink, SAF).

## 2. Repository layout

A monorepo using Dart pub workspaces ([ADR-0004](../adr/0004-monorepo-with-pub-workspaces.md)):

```
doxa-pdf/
├── app/                       # Flutter application (android/, lib/; linux/ and windows/ come with M5 and M6)
│   └── lib/
│       ├── features/          # reader/, annotate/, library/, dictionary/, settings/
│       ├── l10n/              # ARB files (en, pt) and generated strings
│       ├── src/               # app shell, theme, icons
│       └── main.dart
├── packages/
│   ├── doxa_core/             # Pure Dart domain: models, geometry, commands, undo/redo, annotation serialization
│   ├── doxa_engine/           # Engine interface + PDFium implementation (FFI, worker isolate, appearance-stream writer)
│   ├── pdfium_ffi/            # ffigen-generated bindings + native library loading/bundling
│   ├── doxa_ink/              # Stroke model, smoothing, pressure → outline geometry, hit testing, erasing
│   ├── doxa_dict/             # Pure Dart offline dictionaries: StarDict parsing, index, lookup (ADR-0009)
│   └── doxa_platform/         # Plugin: SAF/file access, folders, intents, printing, dictionary imports, text recognition (Android)
├── tools/                     # Scripts: fetch/verify PDFium, test corpus, release helpers
├── test_corpus/               # Small, license-cleared PDFs used in tests (large corpus fetched on demand)
└── docs/
```

Dependency rule: `app → doxa_engine, doxa_ink, doxa_platform → doxa_core`; `app → doxa_dict` (pure Dart, depends on nothing in the workspace). `doxa_core` depends on nothing Flutter-specific,
so it stays testable with plain `dart test`.

## 3. Layered view

```mermaid
flowchart TB
  subgraph UI["Presentation (app/)"]
    Reader[Reader view<br/>page layout, gestures]
    Tools[Tool bars<br/>markup, pen, eraser, lasso]
    Panels[Panels<br/>outline, thumbnails, review, search]
    Library[Library<br/>recents, favorites, folders]
  end
  subgraph APP["Application (controllers)"]
    Session[ReaderController<br/>viewport, tiles, history]
    Cmd[AnnotationSession<br/>commands, undo, journal,<br/>autosave, atomic write]
    Tabs[ReaderTabs<br/>open documents]
  end
  subgraph DOMAIN["Domain (doxa_core, doxa_ink)"]
    Models[Annotation models<br/>Markup, Ink, Note, Shape]
    Geo[Geometry, text quads]
    Ink[Stroke smoothing,<br/>outline generation]
  end
  subgraph INFRA["Infrastructure"]
    Engine[doxa_engine<br/>PDFium worker isolate]
    DB[(App DB<br/>drift / SQLite)]
    Plat[doxa_platform<br/>files, intents, stylus]
  end
  UI --> APP --> DOMAIN
  APP --> INFRA
  INFRA --> DOMAIN
```

### Technology choices

| Concern | Choice | Notes |
|---|---|---|
| UI | Flutter (stable channel, pinned with FVM) | [ADR-0001](../adr/0001-flutter-as-ui-framework.md) |
| PDF engine | PDFium through Dart FFI | [ADR-0002](../adr/0002-pdfium-as-pdf-engine.md), details in [04](04-pdf-engine.md) |
| State management | Plain controllers: `ChangeNotifier`, `ValueNotifier`, `ListenableBuilder` | Testable, no BuildContext coupling. Riverpod was planned, but nothing has needed it so far |
| Navigation | Flutter's `Navigator` | "Open file" intents arrive through `doxa_platform`. go_router was planned, but nothing has needed it so far |
| Local DB | drift (SQLite) | Library, progress, open tabs, bookmarks, presets, colour labels, stamps, journal |
| Settings | A typed `AppSettings` in `settings.json`, not shared_preferences | Readable before the database opens |
| i18n | `flutter_localizations` + ARB + `intl` | en, pt-BR, es, fr, de at 1.0.0 |
| Logging | `debugPrint` for now | A rotating local file that the user can attach to bug reports is planned, not built |

## 4. Engine worker and rendering pipeline

PDFium has global state and is not thread-safe. One **engine isolate** owns every PDFium handle.
The UI talks to it through a typed request/response protocol with priorities and cancellation.

```mermaid
sequenceDiagram
  participant V as Reader view
  participant S as ReaderController (UI isolate)
  participant E as Engine isolate (PDFium)
  participant C as TileCache (LRU)
  V->>S: viewport changed (pages, zoom, dpr)
  S->>C: lookup tiles
  C-->>S: hits / misses
  S->>E: render(page, rect, scale) [priority: visible > prefetch]
  Note over S,E: stale requests cancelled when viewport moves
  E-->>S: RGBA buffer (TransferableTypedData)
  S->>C: store ui.Image
  S-->>V: repaint
```

- **Two levels of detail**: a low-resolution full-page image (fast first paint, used while zooming) plus 256–512 px **tiles** at the current zoom.
- **Annotations are not baked into tiles.** Page content is rendered with PDFium *without* the annotation flag. Annotations of types Doxa owns
  (markup, ink, notes, shapes) are drawn by Flutter as vectors from the domain model. Edits then show up instantly, with no tile re-render
  (NFR-PERF-005). Foreign annotations are baked into the tiles by a separate **read-only render instance** of the document, in which Doxa's own
  annotations are hidden in memory ([ADR-0005](../adr/0005-rendering-pipeline-and-foreign-annotations.md), [Spike A](../spikes/A-rendering.md)).
- **Night/sepia** modes are applied as color filters on page tiles only. Doxa's annotations keep their own colours, adapted on screen to how dark the page is (FR-VIEW-023).
- Long operations (search, text extraction, export) are chunked per page and yield, so render requests can interleave.

## 5. Annotation data flow

```mermaid
flowchart LR
  Input[Pointer / selection] --> Tool[Active tool controller]
  Tool -->|creates| Cmd[Command<br/>e.g. AddHighlight]
  Cmd --> Model[Domain model<br/>per page]
  Cmd --> Undo[AnnotationHistory<br/>undo, redo]
  Cmd --> Journal[(Journal<br/>drift)]
  Model --> Overlay[Flutter annotation layer]
  Model -->|debounced| Sync[Engine: apply to PDFium doc<br/>+ write appearance stream]
  Sync --> SaveC[AnnotationSession<br/>full save → temp → verify → atomic replace]
  SaveC -->|success| JClear[Clear journal entries]
```

- **Commands** are small, serializable and invertible (`AddAnnotations`, `UpdateAnnotation`, `DeleteAnnotations`, `MoveAnnotations`,
  `ReorderAnnotations`, `EraseStrokeSegments`, `SetOutline`, `InsertPages`, `RemovePages`, `RemoveOriginalPages`,
  `RestoreOriginalPages`, `RotatePages`, and `CommandGroup` for several as one step).
  The history, the crash journal and the engine sync all consume the same command objects.
- **Page commands** ([ADR-0019](../adr/0019-note-pages.md)) shift everything kept by page: annotations, outline, bookmarks, reading position,
  history, search and tiles. They go to the engine first, unlike other commands, because the reader cannot show a page the engine does not have.
  Removing original pages is undone from a copy of the document ([ADR-0026](../adr/0026-removing-pages.md)). `RotatePages` shifts nothing: what is on a page turns with it.
- **Recognised text** ([ADR-0027](../adr/0027-ocr-jobs.md)) is not a command: it has no undo step and is not in the journal. An `OcrJob` of the
  `AnnotationSession` renders each page in the engine, reads it through `doxa_platform` and writes the words in batches of 20 pages.
- **The outline** is written by Doxa after PDFium's full save ([ADR-0018](../adr/0018-writing-the-outline.md)).
- **Identity**: every annotation gets a stable `/NM` (UUID) so commands target it across reloads. Missing `/NM` values on foreign annotations are assigned in memory and only written when that annotation is edited.
- **Unknown keys are preserved.** Edits patch specific keys and never rebuild foreign annotations from scratch (FR-ANNO-002).
- **Appearance streams** ([ADR-0008](../adr/0008-annotation-save-strategy.md)): ink, shapes drawn as ink, stamps, text boxes and area highlights carry an AP of our own. Text markup is written without AP, and readers generate it, except lines on turned text ([ADR-0025](../adr/0025-turned-markup-lines.md)). The editing document is never rendered with `FPDF_ANNOT`, because that makes PDFium rewrite foreign annotations. See [04 §4](04-pdf-engine.md#4-writing-annotations).

## 6. Ink architecture

Ink is the hardest real-time path, so it has its own pipeline in `doxa_ink`:

1. **Input**: a raw `Listener` (not gesture arenas) receives pointer events with `kind`, `pressure`, `tilt` and `buttons`. Coalesced and predicted samples come in where the platform provides them.
2. **Palm rejection**: in stylus-only mode, touch pointers go to scroll/zoom and stylus pointers go to the active tool. When a stylus is detected, the mode turns on automatically (FR-INK-006).
3. **Live layer**: the in-progress stroke is drawn incrementally on a dedicated `RepaintBoundary` above the page, so only the new segment is drawn each frame.
4. **Smoothing**: none by default. The S Pen's raw input is clean ([Spike B](../spikes/B-ink.md)). Optional light arc-length smoothing (2–4 px) is available, but not a One-Euro filter. Then pressure-to-width mapping through the user's curve, then a variable-width outline polygon (perfect-freehand style).
5. **Commit**: on pointer up, the stroke becomes a command. Strokes drawn within a short window on the same page are grouped into one Ink annotation (FR-INK-011).
6. **No native fast path**: Spike B measured 5–7 ms event → raster (≈ 15–20 ms end-to-end) in pure Flutter, so the planned Android
   front-buffer overlay is not built ([ADR-0006](../adr/0006-ink-rendering-in-flutter.md)). Committed ink must live in the **tile cache**.
   Replaying it as vectors every frame does not scale, and erasing and editing invalidate only the affected tiles.

Storage: `/InkList` keeps the smoothed centerline points (for compatibility and editing), `/BS /W` keeps the base width, and the
**appearance stream** draws the true variable-width filled outline. Raw pressure samples go in a private key (`/DoxaPressure`),
so Doxa can re-edit strokes losslessly while other readers still display the appearance.

## 7. Persistence

| Data | Where | Notes |
|---|---|---|
| Annotations | Inside the PDF | Source of truth |
| Recognised text | Inside the PDF | Invisible text with a `DoxaOCR` mark, so that it can be removed again ([ADR-0027](../adr/0027-ocr-jobs.md)) |
| Unsaved operations | `journal_sessions`, `journal_entries` tables | Replayed on crash recovery, cleared after a successful save |
| Copies to undo page removals | `page-undo/` in the app's data folder | One full copy per removal, deleted when neither the undo history nor the journal needs it ([ADR-0026](../adr/0026-removing-pages.md)) |
| Library: recents, favorites, progress, last view state | `documents` table | Keyed by **document identity** (below) |
| Library folders, open tabs | `folders`, `open_tabs` tables | |
| Bookmarks | `bookmarks` table | By document and page; they follow inserted and removed pages. Writing them as outline entries is not built |
| Tool presets, colour labels, own stamps | `presets`, `colour_labels`, `custom_stamps` tables | |
| Settings | `settings.json` in the app's data folder | Import and export: FR-SET-005 |

**Document identity**: a hash of (size + first 64 KB + last 64 KB). The PDF `/ID` is inside those last bytes in almost every file. This survives renames and moves, and
the app uses it to re-associate progress. Locations are stored separately: a path on desktop, a persisted SAF URI permission on Android.

## 8. Platform integration (`doxa_platform`)

| Capability | Android | Windows | Linux |
|---|---|---|---|
| Open/save | SAF `ACTION_OPEN_DOCUMENT` + persistable permissions, write via `ContentResolver` | Native file dialogs, direct paths | XDG portals (works in Flatpak) |
| "Open with" | `VIEW` intent filter for `application/pdf` | File association via installer + single-instance IPC | `.desktop` `MimeType=application/pdf` + D-Bus single instance |
| Stylus | MotionEvent pressure/tilt/buttons through Flutter's `Listener`, no native overlay ([ADR-0006](../adr/0006-ink-rendering-in-flutter.md)) | Pointer events with pen pressure (desktop stylus spike in M6, R2) | GTK tablet events (desktop stylus spike in M5, R2) |
| Atomic save | Write temp in cache → copy into URI with truncation (fallback, see risks) | `ReplaceFileW` | `rename(2)` in the same directory |

## 9. Error handling & observability

- Engine errors map to typed results and failures (`PasswordRequired`, `WrongPassword`, `OpenFailed`, `SaveFailed`, `PdfEngineException` with its
  `EngineErrorKind`) that the UI turns into friendly messages.
- **Nothing is sent automatically.** A local log file and a "Report a problem" action that builds a report the user can review and attach
  (NFR-SEC-005) are planned, not built.
