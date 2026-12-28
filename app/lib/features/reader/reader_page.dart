// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_platform/doxa_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/doxa_theme.dart';
import '../../src/icons/dictionary_icon.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../annotate/annotation_at.dart';
import '../annotate/annotation_lock.dart';
import '../annotate/annotation_toolbar.dart';
import '../annotate/annotation_tools.dart';
import '../annotate/eraser_input.dart';
import '../annotate/lasso_input.dart';
import '../annotate/lasso_menu.dart';
import '../annotate/markup_handles.dart';
import '../annotate/markup_input.dart';
import '../annotate/markup_menu.dart';
import '../annotate/note_editor.dart';
import '../annotate/note_input.dart';
import '../annotate/pen_input.dart';
import '../annotate/pen_keyboard.dart';
import '../annotate/polyline_input.dart';
import '../annotate/shape_input.dart';
import '../annotate/stamp_input.dart';
import '../annotate/stamp_preview.dart';
import '../annotate/text_box_editing.dart';
import '../annotate/text_box_input.dart';
import '../annotate/text_box_overlay.dart';
import '../annotate/tool_glyph.dart';
import '../annotate/tool_input.dart';
import '../dictionary/dictionary_library.dart';
import '../dictionary/dictionary_popup.dart';
import '../library/document_identity.dart';
import '../library/library_database.dart';
import '../library/library_repository.dart';
import '../library/original_backups.dart';
import '../settings/app_settings.dart';
import '../settings/settings_page.dart';
import 'annotation_export_sheet.dart';
import 'annotation_session.dart';
import 'color_mode.dart';
import 'document_print.dart';
import 'frame_probe.dart';
import 'navigation_panel.dart';
import 'reader_bookmarks.dart';
import 'reader_chrome.dart';
import 'reader_controller.dart';
import 'reader_geometry.dart';
import 'reader_view.dart';
import 'search_results_list.dart';
import 'search_session.dart';
import 'tesseract_recogniser.dart';
import 'text_recognition_ui.dart';
import 'text_selection.dart';
import 'thumbnail_grid.dart';
import 'view_options.dart';

/// Opens external links in another app; injectable for tests.
typedef UriOpener = Future<bool> Function(String uri);

Future<bool> _openWithPlatform(String uri) => DoxaPlatform().openUri(uri);

Future<void> _keepScreenOnWithPlatform(bool keepOn) =>
    DoxaPlatform().setKeepScreenOn(keepOn);

/// Tesseract where the platform has it (ADR-0007); null elsewhere.
OcrRecogniser? _platformRecogniser() {
  if (defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    return TesseractRecogniser(DoxaPlatform().textRecognition);
  } on UnsupportedError {
    return null;
  }
}

/// Receives where the reader is (FR-VIEW-006): the position, the
/// per-document right-to-left order (FR-VIEW-019) and the page count.
typedef ReadingStateListener = void Function(
  ReadingPosition position,
  bool rightToLeft,
  int pageCount,
);

/// Called once the document is open, with what is needed to render it
/// (for example a library thumbnail).
typedef DocumentOpenedListener = void Function(
  PdfEngine engine,
  DocumentHandle document,
  DocumentInfo info,
);

/// A document kept open with its annotation session after its reader went
/// away, so a tab keeps its edits and undo history while the library is
/// shown (#292). The tab's next reader takes it back; [close] gives it up.
final class KeptDocument {
  KeptDocument._(this._controller, this._host, this._autosave, this._close);

  final ReaderController _controller;
  final _SessionHost _host;
  final bool? _autosave;
  final Future<void> Function() _close;
  bool _taken = false;

  /// Closes the document and its session, unless a reader took it back.
  Future<void> close() async {
    if (_taken) return;
    _taken = true;
    await _close();
  }
}

/// The reader an annotation session reports to; none while its document
/// is kept (#292).
final class _SessionHost {
  _ReaderPageState? state;
}

/// Opens a document and shows it in the reader (issues #47, #48, #52).
class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.engine,
    required this.source,
    required this.title,
    this.decoder = decodeBitmap,
    this.openUri = _openWithPlatform,
    this.settings,
    this.releaseSource,
    this.keepScreenOn = _keepScreenOnWithPlatform,
    this.initialPosition,
    this.initialRightToLeft = false,
    this.onReadingState,
    this.onOpened,
    this.tabRow,
    this.onGiveUp,
    this.tabsButton,
    this.library,
    this.libraryId,
    this.journalLocation,
    this.openedIdentity,
    this.onAnnotationSession,
    this.kept,
    this.onKeep,
    this.active = true,
    this.tools,
    this.recogniser = _platformRecogniser,
  });

  final Future<PdfEngine> engine;
  final DocumentSource source;
  final String title;

  /// Releases a platform source after its last engine operation.
  final Future<void> Function()? releaseSource;
  final BitmapDecoder decoder;
  final UriOpener openUri;

  /// App settings for page colours, layout defaults, and screen wake lock.
  final SettingsController? settings;

  /// Keeps the screen on or lets it sleep (FR-VIEW-013); injectable.
  final Future<void> Function(bool keepOn) keepScreenOn;

  /// Where to open the document, and in which page order (FR-VIEW-006).
  final ReadingPosition? initialPosition;
  final bool initialRightToLeft;

  /// Called a moment after the page changes, when the app goes to the
  /// background, and when the reader closes.
  final ReadingStateListener? onReadingState;
  final DocumentOpenedListener? onOpened;

  /// The open documents (FR-FILE-007), shown under the app bar and hidden
  /// with it.
  final PreferredSizeWidget? tabRow;

  /// Closes the document when the user gives up opening it (a cancelled
  /// password prompt). Without it, the page's route is removed.
  final VoidCallback? onGiveUp;

  /// Opens the other tabs on phones (FR-FILE-007); first in the app bar.
  final Widget? tabsButton;

  final LibraryRepository? library;
  final int? libraryId;
  final String? journalLocation;
  final String? openedIdentity;
  final ValueChanged<AnnotationSession?>? onAnnotationSession;

  /// The document a previous reader of this tab kept (#292), shown
  /// instead of opening [source] again.
  final KeptDocument? kept;

  /// Takes the document when the reader goes away while its session has
  /// edits that only a save, undo or redo reaches (#292). Without it, the
  /// document is closed.
  final ValueChanged<KeptDocument>? onKeep;
  final bool active;

  /// The annotation tool row (§7, "Annotation toolbar"); none when null.
  final AnnotationTools? tools;

  /// Recognises text in scanned pages (FR-UTIL-001); injectable.
  final OcrRecogniser? Function() recogniser;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

enum _Failure { password, wrongPassword, cancelled, open, unreadable, format }

class _ReaderPageState extends State<ReaderPage> {
  PdfEngine? _engine;
  ReaderController? _controller;
  SearchSession? _search;
  MarkupInput? _markup;
  TextSelectionController? _selection;

  /// What the active text markup tool does on the page (#180).
  ToolInput? _input;
  PenInput? _pen;
  LassoInput? _lasso;
  PolylineInput? _polyline;

  /// The markup whose menu is open (FR-MARK-005).
  ({int page, String id})? _tappedMarkup;

  /// The sticky note (FR-NOTE-001), or the markup whose note
  /// (FR-NOTE-002), is open in the note editor.
  ({int page, String id})? _openNote;

  /// The locked ink whose menu is open, to unlock it (FR-ANNO-008).
  ({int page, String id})? _lockedInk;

  /// The note tool's input, which also places notes on a finger tap.
  NoteInput? _notes;
  StampInput? _stamps;

  /// The text box selected or typed in (FR-NOTE-003), and the tool's input.
  TextBoxEditing? _boxes;
  TextBoxInput? _boxInput;

  /// Opens the note editor on a sticky note or on a markup's note.
  void _showNote(Annotation note) {
    if (!mounted) return;
    _selection?.clear();
    _lasso?.clear();
    _boxes?.finish();
    setState(() {
      _tappedMarkup = _lockedInk = null;
      _openNote = (page: note.pageIndex, id: note.id);
    });
  }

  /// Records an edit made in the review panel (FR-ANNO-003), or null when
  /// the document takes none. The page's menus, editor and lasso close
  /// first: they hold what the edit may change.
  Future<void> Function(AnnotationCommand)? _panelRecorder(ReaderController c) {
    final record = _recorder(c);
    if (record == null) return null;
    return (command) {
      _selection?.clear();
      _lasso?.clear();
      _boxes?.finish();
      if (mounted) {
        setState(() => _tappedMarkup = _openNote = _lockedInk = null);
      }
      return record(command);
    };
  }

  /// Scrolls to [a], picked in the review panel (FR-ANNO-003), and opens
  /// what a tap on it opens: a markup's menu, a note's editor, ink's lasso
  /// box (or, when locked, its unlock menu). Other apps' annotations and
  /// read-only documents are only shown.
  Future<void> _showAnnotation(ReaderController c, Annotation a) async {
    await c.reveal(a.pageIndex, a.rect);
    if (!mounted || _controller != c) return;
    _selection?.clear();
    _lasso?.clear();
    _boxes?.finish();
    setState(() => _tappedMarkup = _openNote = _lockedInk = null);
    if (!a.byDoxa || _recorder(c) == null) return;
    switch (a) {
      case TextNote():
        _showNote(a);
      case TextMarkup(:final id, pageIndex: final page):
        setState(() => _tappedMarkup = (page: page, id: id));
      case final Annotation a when a.isLocked && lockedMenuFor(a):
        setState(() => _lockedInk = (page: a.pageIndex, id: a.id));
      case InkAnnotation() || StampAnnotation() || ShapeAnnotation():
        _lasso?.select(a.pageIndex, [a]);
      case final TextBoxAnnotation box:
        _boxes?.select(box);
      default:
        break;
    }
  }

  AnnotationTool? _lastTool;

  /// Records annotation commands, or null when the document cannot take
  /// them (still opening its editing instance, or read-only).
  void _onToolChanged() {
    // The select tool and the lasso share the selection (#280).
    final active = widget.tools?.active;
    if (active != AnnotationTool.lasso && active != AnnotationTool.select) {
      _lasso?.clear();
    }
    if (active != _lastTool) _boxes?.finish();
    _lastTool = active;
    if (active == AnnotationTool.textBox) {
      final font = widget.tools!.preset(AnnotationTool.textBox)!.font;
      unawaited(widget.tools!.fonts.load([font]));
    }
    if (active != null && (_controller?.allAnnotationsHidden.value ?? false)) {
      _showAnnotationsHiddenHint();
    }
  }

  /// While every annotation is hidden (FR-ANNO-004), the tools do nothing:
  /// [_recorder] gives none. Overlays of a shown annotation close.
  void _onAnnotationsHidden() {
    if (!mounted) return;
    final hidden = _controller?.allAnnotationsHidden.value ?? false;
    setState(() {
      if (hidden) _tappedMarkup = _openNote = _lockedInk = null;
    });
    if (hidden) {
      _lasso?.clear();
      _boxes?.finish();
      if (widget.tools?.active != null) _showAnnotationsHiddenHint();
    } else {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
    }
  }

  /// Says the tools wait for the annotations to show, with a way to show
  /// them.
  void _showAnnotationsHiddenHint() {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.annotationsHiddenHint),
          action: SnackBarAction(
            label: l10n.annotationsShow,
            onPressed: () => _controller?.setAllAnnotationsHidden(false),
          ),
        ),
      );
  }

  void _showNoTextHint(AnnotationTools tools, int page) {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    final session = _controller?.annotationSession;
    final messenger = ScaffoldMessenger.of(context)..removeCurrentSnackBar();
    if (session == null ||
        _recogniser == null ||
        (session.ocrJob?.isActive ?? false)) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.markupNoText),
          action: SnackBarAction(
            label: l10n.markupUseRectangle,
            onPressed: () => _useAreaHighlighter(tools),
          ),
        ),
      );
      return;
    }
    // A SnackBar takes only one action of its own.
    Widget action(String label, VoidCallback onPressed) => TextButton(
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      onPressed: () {
        messenger.hideCurrentSnackBar();
        onPressed();
      },
      child: Text(label),
    );
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.markupNoTextRecognise),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              children: [
                action(
                  l10n.markupUseRectangle,
                  () => _useAreaHighlighter(tools),
                ),
                action(
                  l10n.ocrRecognise,
                  () => unawaited(_recogniseText(session, page: page)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  late final OcrRecogniser? _recogniser = widget.recogniser();

  /// Whether the document has text that "Remove recognised text" takes out.
  bool _hasRecognisedText = false;
  CancelToken? _ocrScan;

  /// Looks for recognised text, behind everything else the engine does.
  Future<void> _scanForRecognisedText() async {
    _ocrScan?.cancel();
    final scan = _ocrScan = CancelToken();
    try {
      final found = await _controller?.annotationSession?.hasOcr(cancel: scan);
      if (found != null && !scan.isCancelled) _hasRecognisedText = found;
    } on Object {
      // The document closed, or its pages changed: that scans again.
    }
  }

  void _say(String text) {
    if (!mounted || !widget.active) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Asks for the page or the document, and recognises its text (ADR-0027).
  Future<void> _chooseOcrScope(AnnotationSession session) async {
    final controller = _controller!;
    final page = controller.page.value;
    final l10n = AppLocalizations.of(context);
    final scope = await showOcrScopeDialog(
      context,
      pageIndicatorText(l10n, controller, page),
    );
    if (scope == null || !mounted) return;
    await _recogniseText(session, page: scope == OcrScope.page ? page : null);
  }

  Future<void> _recogniseText(AnnotationSession session, {int? page}) async {
    final recogniser = _recogniser;
    if (recogniser == null) return;
    final l10n = AppLocalizations.of(context);
    if (AnnotationSession.recognising) return _say(l10n.ocrBusy);
    final OcrJob job;
    try {
      var replace = false;
      if (page != null) {
        final status = await session.classifyOcrPage(page);
        if (!mounted) return;
        if (status.text == OcrTextKind.other) return _say(l10n.ocrPageHasText);
        if (status.text == OcrTextKind.removableInvisible) {
          replace = await confirmOcrChange(
            context,
            title: l10n.ocrAgainTitle,
            message: l10n.ocrAgainMessage,
            action: l10n.ocrAgainAction,
          );
          if (!replace || !mounted) return;
        }
      }
      job = session.startOcr(
        recogniser,
        page: page,
        currentPage: _controller?.page.value,
        replaceInvisible: replace,
      );
    } on Object {
      return _say(l10n.ocrFailed);
    }
    setState(() {}); // Shows the strip.
    // Through the host: the job can outlive this reader (#292).
    final host = _host;
    unawaited(job.completed.then((_) => host?.state?._onOcrEnded(job)));
  }

  void _onOcrEnded(OcrJob job) {
    if (!mounted) return;
    _say(ocrEndText(AppLocalizations.of(context), job));
  }

  Future<void> _removeRecognisedText(AnnotationSession session) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await confirmOcrChange(
      context,
      title: l10n.ocrRemoveTitle,
      message: l10n.ocrRemoveMessage,
      action: l10n.ocrRemoveAction,
    );
    if (!confirmed || !mounted) return;
    try {
      await session.removeOcr();
      _say(l10n.ocrRemoved);
    } on Object {
      _say(l10n.ocrRemoveFailed);
    }
  }

  void _useAreaHighlighter(AnnotationTools tools) {
    final index = tools.chosenIndex(AnnotationTool.smartHighlighter);
    final preset = tools.preset(AnnotationTool.smartHighlighter);
    if (preset != null) {
      tools.updatePreset(
        AnnotationTool.smartHighlighter,
        index,
        preset.copyWith(area: true),
      );
    }
    tools.select(AnnotationTool.smartHighlighter);
  }

  Future<void> Function(AnnotationCommand)? _recorder(
    ReaderController controller,
  ) {
    final session = controller.annotationSession;
    if (session == null ||
        session.readOnly ||
        controller.allAnnotationsHidden.value) {
      return null;
    }
    return (command) => session.apply(command).catchError((Object error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context).annotationEditFailed),
        ),
      );
    });
  }

  /// Selects the annotation under [position] (#280), if any: a markup
  /// opens its menu, Doxa's ink gets the lasso's box and menu. A tap while
  /// a markup's menu or a note's editor is open only closes it. A tap on a
  /// sticky note, or on the bubble of a markup's note, opens that note
  /// (FR-NOTE-001, FR-NOTE-002).
  Future<bool> _selectAt(ReaderController c, Offset position) async {
    if (_tappedMarkup != null || _openNote != null || _lockedInk != null) {
      setState(() => _tappedMarkup = _openNote = _lockedInk = null);
      return true;
    }
    if (_boxes?.box != null) {
      _boxes!.finish();
      return true;
    }
    if (_recorder(c) == null) return false;
    if (noteAt(c, position) ?? markupNoteAt(c, position) case final note?) {
      _showNote(note);
      return true;
    }
    // The note tool places a note under a finger tap (FR-NOTE-001), the
    // stamp tool a stamp (FR-NOTE-006).
    if (widget.tools?.active?.kind == ToolKind.note) {
      return _notes?.placeAt(position) ?? false;
    }
    if (widget.tools?.active?.kind == ToolKind.stamp) {
      return _stamps?.placeAt(position) ?? false;
    }
    final hit = _annotationUnder(c, position);
    // The text box tool only takes text boxes, and starts one elsewhere
    // (FR-NOTE-003).
    if (widget.tools?.active?.kind == ToolKind.textBox &&
        hit is! TextBoxAnnotation) {
      return _boxInput?.placeAt(position) ?? false;
    }
    switch (hit) {
      case TextMarkup(:final id, pageIndex: final page):
        _selection?.clear();
        _lasso?.clear();
        setState(() => _tappedMarkup = (page: page, id: id));
        return true;
      // The lasso never holds a locked annotation: its menu only unlocks
      // it.
      case final Annotation a when a.isLocked && lockedMenuFor(a):
        _selection?.clear();
        _lasso?.clear();
        setState(() => _lockedInk = (page: a.pageIndex, id: a.id));
        return true;
      case InkAnnotation() || StampAnnotation() || ShapeAnnotation():
        _selection?.clear();
        _lasso?.select(hit!.pageIndex, [hit]);
        return true;
      case final TextBoxAnnotation box:
        _selection?.clear();
        _lasso?.clear();
        _boxes?.select(box);
        return true;
      default:
        // A tap on nothing only lets the selection go.
        if (_lasso?.selection.value == null) return false;
        _lasso?.clear();
        return true;
    }
  }

  /// The markup, or Doxa's ink, stamp or shape, a tap at [position] selects, if
  /// any.
  Annotation? _annotationUnder(ReaderController c, Offset position) {
    final layout = c.layout;
    if (layout == null) return null;
    final point = c.toDocument(position);
    final page = layout.pageAt(point);
    if (!layout.pageRect(page).contains(point)) return null;
    final user = c.userPoint(page, point);
    // One document unit further, to turn the reach on screen into PDF
    // units: pages are scaled alike in both directions.
    final beside = c.userPoint(page, point + const Offset(1, 0));
    if (user == null || beside == null) return null;
    final userPerDocument = math.sqrt(
      math.pow(beside.x - user.x, 2) + math.pow(beside.y - user.y, 2),
    );
    return annotationAt(
      c.annotations.drawn(page).toList(),
      user,
      _tapReach / c.zoom * userPerDocument,
    );
  }

  /// Whether a tap at [position] is for [_selectAt], so it must not turn
  /// the page in an edge zone (#303): an open menu or editor it closes, a
  /// note or an annotation it opens, or a note the note tool places.
  bool _claimsTap(ReaderController c, Offset position) {
    if (_recorder(c) == null) return false;
    if (_tappedMarkup != null || _openNote != null || _lockedInk != null) {
      return true;
    }
    if (_lasso?.selection.value != null || _boxes?.box != null) return true;
    if (noteAt(c, position) != null) return true;
    if (markupNoteAt(c, position) != null) return true;
    if (widget.tools?.active?.kind
        case ToolKind.note || ToolKind.stamp || ToolKind.textBox) {
      return true;
    }
    return _annotationUnder(c, position) != null;
  }

  /// How far from an annotation, in logical pixels on screen, a tap still
  /// selects it: a fingertip lands a few pixels off.
  static const _tapReach = 12.0;

  bool _searchOpen = false;

  /// Bumped to open the docked panel's Search tab (FR-TEXT-003).
  int _searchTabRequest = 0;

  PageColorMode _localColorMode = PageColorMode.normal;

  /// Full screen (FR-VIEW-012): the document opens with the bars hidden,
  /// and they are drawn over the page instead of resizing it.
  bool _fullscreen = false;

  /// Whether the tablet dock is open (UX §7).
  bool _panelOpen = false;

  /// Minimum width for docking beside the page.
  static const _panelBesideWidth = 600.0;

  /// Whether the app bar, tab row and scrubber show. A tap in the middle of
  /// the page toggles them, with the system bars, in every mode (UX §7).
  bool _barsShown = true;
  bool _keptScreenOn = false;
  _Failure? _failure;
  late Future<void> _opening;
  bool _promptPending = false;
  final FrameProbe? _probe = kReleaseMode ? null : FrameProbe();
  Timer? _saveTimer;
  late final AppLifecycleListener _lifecycle;
  ReaderBookmarks? _bookmarks;

  /// How long the page must stay the same before its state is saved.
  static const _saveDelay = Duration(seconds: 1);

  @override
  void initState() {
    super.initState();
    // Before any note opens: a pen that opens one leaves no keyboard (#315).
    PenKeyboard.install();
    _bindBookmarks();
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _saveReadingState();
        // The app may be closed next: what is drawn becomes an edit.
        _boxes?.finish();
        if (_controller?.liveCorners.value != null) {
          unawaited(
            _polyline!.finish().whenComplete(
              () => _controller?.annotationSession?.backgroundSave(),
            ),
          );
        } else {
          _controller?.annotationSession?.backgroundSave();
        }
      },
      onPause: () => _controller?.annotationSession?.backgroundSave(),
      // Another app may have changed the file meanwhile (FR-FILE-008).
      onResume: () => unawaited(_checkFile()),
    );
    final kept = widget.kept;
    _opening = kept != null && !kept._taken ? _takeBack(kept) : _open();
    widget.settings?.addListener(_onSettings);
    _applyKeepScreenOn();
  }

  @override
  void didUpdateWidget(covariant ReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.library != oldWidget.library ||
        widget.libraryId != oldWidget.libraryId) {
      _bindBookmarks();
    }
  }

  void _bindBookmarks() {
    _bookmarks = switch ((widget.library, widget.libraryId)) {
      (final library?, final id?) => ReaderBookmarks(library, id),
      _ => null,
    };
  }

  /// Settings can change while the document is open (custom colours from
  /// the view options, keep screen on).
  void _onSettings() {
    _controller?.annotationSession?.updateAutosave(_autosave);
    _controller
      ?..setFitMode(widget.settings!.value.fitMode)
      ..setZoomOutPastFit(widget.settings!.value.zoomOutPastFit);
    _applyKeepScreenOn();
    if (mounted) setState(() {});
  }

  /// Follows the keep-screen-on setting while the document is open.
  void _applyKeepScreenOn() {
    final on = widget.settings?.value.keepScreenOn ?? false;
    if (on == _keptScreenOn) return;
    _keptScreenOn = on;
    unawaited(widget.keepScreenOn(on));
  }

  void _setFullscreen(bool on) {
    setState(() => _fullscreen = on);
    _showBars(!on);
  }

  /// Shows or hides the reader's bars and the system bars together.
  void _showBars(bool shown) {
    setState(() => _barsShown = shown);
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        shown ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      ),
    );
  }

  /// A finger's long press selects text; where there is none it offers to
  /// paste what the lasso copied (#347).
  void _onLongPress(
    ReaderController c,
    Offset position, {
    required bool onText,
  }) {
    if (onText) {
      _lasso?.pasteAt.value = null;
    } else if (_recorder(c) != null) {
      _lasso?.offerPaste(position);
    }
  }

  /// A tap on the page away from links and edge zones (#95).
  void _onPageTap() {
    // A finger tap first clears the lasso's selection (or its paste
    // offer); only a tap with nothing selected shows or hides the bars.
    final lasso = _lasso;
    if (lasso != null &&
        (lasso.selection.value != null || lasso.pasteAt.value != null)) {
      lasso.clear();
      return;
    }
    _showBars(!_barsShown);
  }

  /// Shows [controller]'s document: its page listener, search, selection
  /// and tool input.
  void _show(ReaderController controller) {
    controller.page.addListener(_scheduleSave);
    controller.allAnnotationsHidden.addListener(_onAnnotationsHidden);
    _controller = controller;
    _search = SearchSession(controller);
    _selection = TextSelectionController(controller);
    if (widget.tools case final tools?) {
      controller.textBoxFonts = tools.fonts;
      final boxes = _boxes = TextBoxEditing(
        reader: controller,
        tools: tools,
        apply: () => _recorder(controller),
      );
      _input = ToolInput([
        EraserInput(
          reader: controller,
          tools: tools,
          apply: () => _recorder(controller),
        ),
        _markup = MarkupInput(
          reader: controller,
          tools: tools,
          apply: () => _recorder(controller),
          onNoText: (page) => _showNoTextHint(tools, page),
        ),
        _pen = PenInput(
          reader: controller,
          tools: tools,
          apply: () => _recorder(controller),
        ),
        ShapeInput(
          reader: controller,
          tools: tools,
          apply: () => _recorder(controller),
          onTap: (position) => _selectAt(controller, position),
        ),
        _polyline = PolylineInput(
          reader: controller,
          tools: tools,
          apply: () => _recorder(controller),
        ),
        _notes = NoteInput(
          reader: controller,
          tools: tools,
          apply: () => _recorder(controller),
          onPlaced: _showNote,
          onNote: _showNote,
        ),
        _stamps = StampInput(
          reader: controller,
          tools: tools,
          apply: () => _recorder(controller),
          builtInText: (key) =>
              stampBuiltInText(AppLocalizations.of(context), key),
        ),
        _boxInput = TextBoxInput(
          reader: controller,
          tools: tools,
          editing: boxes,
          onTap: (position) => _selectAt(controller, position),
        ),
        _lasso = LassoInput(
          reader: controller,
          tools: tools,
          apply: () => _recorder(controller),
          onTap: (position) => _selectAt(controller, position),
        ),
      ]);
      // Another tool leaves the lasso's selection behind.
      tools.addListener(_onToolChanged);
    }
  }

  /// Shows the document a previous reader of this tab kept, with its
  /// session and undo history, without asking to restore anything (#292).
  Future<void> _takeBack(KeptDocument kept) async {
    kept._taken = true;
    final controller = kept._controller;
    final session = controller.annotationSession!;
    _host = kept._host..state = this;
    _documentAutosave = kept._autosave;
    // Called from initState: nothing is built yet, so no setState.
    _engine = controller.engine;
    final settings = widget.settings?.value;
    if (settings != null) {
      controller
        ..setFitMode(settings.fitMode)
        ..setZoomOutPastFit(settings.zoomOutPastFit);
    }
    _show(controller);
    session.updateAutosave(_autosave);
    widget.onAnnotationSession?.call(session);
    unawaited(_scanForRecognisedText());
    // The file may have changed while the document was kept.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_checkFile()),
    );
  }

  /// Where the annotation session reports errors and outside changes.
  _SessionHost? _host;

  /// Whether the session has edits that closing the document would leave
  /// only in the journal (#292).
  static bool _worthKeeping(AnnotationSession session) =>
      (session.ocrJob?.isActive ?? false) ||
      session.hasUnsavedChanges ||
      session.canUndo ||
      session.canRedo;

  Future<void> _open([String? password]) async {
    OpenResult result;
    PdfEngine engine;
    try {
      engine = await widget.engine;
      if (!mounted) return;
      result = await engine.open(widget.source, password: password);
    } on Object catch (error) {
      debugPrint('Doxa: cannot open ${widget.title}: $error');
      if (mounted) setState(() => _failure = _Failure.open);
      return;
    }
    if (!mounted) {
      if (result is DocumentOpened) await engine.close(result.handle);
      return;
    }
    setState(() {
      _engine = engine;
      switch (result) {
        case DocumentOpened(:final handle, :final info):
          final settings = widget.settings?.value ?? const AppSettings();
          final controller = ReaderController(
            engine: engine,
            document: handle,
            info: info,
            decoder: widget.decoder,
            options: ReaderOptions(
              mode: settings.readerMode,
              coverPage: settings.coverPage,
              rightToLeft: widget.initialRightToLeft,
              tapZones: settings.tapZones,
              keepZoomOnTurn: settings.keepZoomOnTurn,
            ),
            fitMode: settings.fitMode,
            zoomOutPastFit: settings.zoomOutPastFit,
            initialPosition: widget.initialPosition,
          );
          widget.onOpened?.call(engine, handle, info);
          _show(controller);
        case PasswordRequired():
          _failure = _Failure.password;
        case WrongPassword():
          _failure = _Failure.wrongPassword;
        case OpenFailed(:final reason):
          _failure = switch (reason) {
            OpenFailure.file => _Failure.unreadable,
            OpenFailure.format => _Failure.format,
            _ => _Failure.open,
          };
      }
    });
    if (_controller case final controller?) {
      await _openAnnotationSession(controller);
    }
  }

  /// The size and last change of the document at [location].
  static Future<DocumentFileState?> _fileState(
    String location,
    DoxaPlatform? platform,
  ) async {
    final uri = Uri.parse(location);
    if (uri.scheme == 'content') {
      return platform?.pdfSaves.documentState(location);
    }
    final file = File(uri.toFilePath());
    if (!await file.exists()) return null;
    final stat = await file.stat();
    return (
      size: stat.size,
      lastModified: stat.modified.millisecondsSinceEpoch,
    );
  }

  /// The change last shown, so one change is told once.
  ExternalChange? _toldChange;

  Future<void> _checkFile() async {
    final session = _controller?.annotationSession;
    if (session == null || !widget.active) return;
    final change = await session.checkFile();
    if (change == null) {
      _toldChange = null;
    } else {
      _onExternalChange(change);
    }
  }

  bool _onSaveRefused(SaveRefusal refusal) {
    final session = _controller?.annotationSession;
    if (!mounted || session == null) return false;
    _showSaveRefused(session, refusal);
    return true;
  }

  /// What is open or selected was for the old pages.
  void _onPagesChanged() {
    if (!mounted) return;
    _lasso?.clear();
    _selection?.clear();
    _search?.pagesChanged();
    unawaited(_scanForRecognisedText());
    setState(() => _tappedMarkup = _openNote = _lockedInk = null);
  }

  void _showOutlineRefused() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).outlineNotSaved)),
    );
  }

  /// The selected text on one line, and its top, for a new entry of the
  /// contents (FR-BOOK-003).
  ({String text, OutlineTarget target})? _outlineSelection() {
    final selection = _selection;
    final range = selection?.selection.value;
    if (selection == null || range == null) return null;
    final text = selection.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;
    return (
      text: text,
      target: (
        page: range.page,
        x: null,
        y: selection.pageText?.charBox(range.first)?.top,
      ),
    );
  }

  void _showSaveFailed() {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.annotationSaveFailed)));
  }

  /// Says why the PDF itself is not saved, and offers a copy with the
  /// changes (FR-FILE-010). The message stays until it is dismissed: with
  /// autosave it comes only once.
  void _showSaveRefused(AnnotationSession session, SaveRefusal refusal) {
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(saveRefusalText(l10n, refusal)),
        showCloseIcon: true,
        action: session.saf == null
            ? null
            : SnackBarAction(
                label: l10n.originalSaveCopy,
                onPressed: () {
                  if (!mounted || _controller?.annotationSession != session) {
                    return;
                  }
                  unawaited(_onSaveAction(session, ReaderSaveAction.saveCopy));
                },
              ),
      ),
    );
  }

  /// Tells that another app changed or removed the file, and offers what
  /// keeps the user's changes (FR-FILE-008).
  void _onExternalChange(ExternalChange change) {
    if (!mounted || change == _toldChange) return;
    _toldChange = change;
    final session = _controller?.annotationSession;
    if (session == null) return;
    final l10n = AppLocalizations.of(context);
    final canCopy = session.saf != null;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            change == ExternalChange.removed
                ? l10n.fileRemovedOutside
                : l10n.fileChangedOutside,
          ),
          content: Text(
            change == ExternalChange.removed
                ? l10n.fileRemovedOutsideHint(widget.title)
                : l10n.fileChangedOutsideHint(widget.title),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.fileChangedLater),
            ),
            if (canCopy)
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  unawaited(session.saveCopy());
                },
                child: Text(l10n.originalSaveCopy),
              ),
            if (change == ExternalChange.changed)
              FilledButton(
                onPressed: () {
                  Navigator.pop(context);
                  _toldChange = null;
                  unawaited(session.overwrite());
                },
                child: Text(l10n.fileOverwrite),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openAnnotationSession(ReaderController controller) async {
    final library = widget.library;
    final id = widget.libraryId;
    final location = widget.journalLocation;
    final source = widget.source;
    if (library == null ||
        id == null ||
        location == null ||
        source is! FileSource) {
      return;
    }
    try {
      final journal = await library.journalFor(id);
      _documentAutosave = (await library.documentById(id))?.autosave;
      final identity =
          widget.openedIdentity ?? await documentIdentity(source.path);
      if (!mounted) return;
      final android = Uri.tryParse(location)?.scheme == 'content';
      final platform = DoxaPlatform();
      final host = _host = _SessionHost()..state = this;
      final fonts = widget.tools?.fonts;
      var replayMovedPages = false;
      final session = AnnotationSession(
        library: library,
        documentId: id,
        displayName: widget.title,
        location: location,
        baseIdentity: identity,
        path: source.path,
        engine: controller.engine,
        document: controller.document,
        pageCount: controller.info.pageCount,
        annotations: controller.annotations,
        reloadPage: controller.reloadPage,
        onOcrChanged: (pages) {
          final state = host.state;
          state?._markup?.textChanged(pages);
          state?._selection?.textChanged(pages);
          state?._search?.textChanged(pages);
          unawaited(state?._scanForRecognisedText());
        },
        // Autosave waits while a stroke is drawn or the eraser erases.
        strokeInProgress: () =>
            controller.liveStroke.value != null ||
            controller.liveShape.value != null ||
            controller.eraserCursor.value != null,
        finishInput: () async => host.state?._finishInput(),
        prepareTextBoxes: fonts == null
            ? null
            : (boxes) => fonts.addTo(controller.engine, boxes),
        autosave: _autosave,
        backups: OriginalBackupsScope.maybeOf(context),
        fileState: () => _fileState(location, android ? platform : null),
        onExternalChange: (change) => host.state?._onExternalChange(change),
        backupOriginals: () => widget.settings?.value.backupOriginals ?? false,
        saf: android ? platform.pdfSaves : null,
        cacheDirectory: android
            ? platform.downloadConditions.cacheDirectory
            : null,
        // Through the host: the session can outlive this reader (#292).
        onError: (_) => host.state?._showSaveFailed(),
        onSaveRefused: (refusal) =>
            host.state?._onSaveRefused(refusal) ?? false,
        onOutlineRefused: () => host.state?._showOutlineRefused(),
        onPagesChanged: (info, shift, removedOriginalPages) {
          replayMovedPages = true;
          controller.changePages(
            info,
            shift,
            removedOriginalPages: removedOriginalPages,
          );
          host.state?._onPagesChanged();
        },
      );
      if (journal != null) {
        final l10n = AppLocalizations.of(context);
        final restore = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: Text(l10n.annotationUnsaved),
            content: Text(
              journal.baseIdentity == identity
                  ? l10n.annotationRestorePrompt
                  : l10n.annotationChangedPrompt,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.annotationDiscard),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(l10n.annotationRestore),
              ),
            ],
          ),
        );
        if (!mounted || restore == null) return;
        if (restore) {
          // Publish the session before engine work so closing waits for replay.
          _attachSession(controller, session);
          final skipped = await session.restore(journal);
          if (!mounted) return;
          // The saved position already counted the restored pages.
          final pages = controller.info.pageCount;
          if (widget.initialPosition case final saved?
              when replayMovedPages && saved.page < pages) {
            controller.goToPage(saved.page);
          }
          if (skipped != 0) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(l10n.annotationSkipped(skipped))),
            );
          }
          return;
        } else {
          final shift = await library.discardChanges(id);
          if (!mounted) return;
          if ((widget.initialPosition, shift) case (final saved?, final to?)) {
            controller.goToPage(nearestPage(saved.page, to));
          }
        }
      }
      if (!mounted) return;
      _attachSession(controller, session);
    } on Object {
      if (!mounted) return;
      if (controller.annotationSession case final session?) {
        controller.liveStroke.removeListener(session.onStrokeChanged);
        controller.eraserCursor.removeListener(session.onStrokeChanged);
        controller.liveShape.removeListener(session.onStrokeChanged);
        setState(() => controller.annotationSession = null);
        widget.onAnnotationSession?.call(null);
        await session.dispose();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context).annotationEditFailed),
        ),
      );
    }
  }

  void _attachSession(ReaderController controller, AnnotationSession session) {
    unawaited(session.watchFile());
    // Rebuilds so the tool row's undo and redo follow the session.
    setState(() => controller.annotationSession = session);
    controller.liveStroke.addListener(session.onStrokeChanged);
    controller.eraserCursor.addListener(session.onStrokeChanged);
    controller.liveShape.addListener(session.onStrokeChanged);
    widget.onAnnotationSession?.call(session);
    unawaited(_scanForRecognisedText());
  }

  Future<void> _askForPassword() async {
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context)!;
    _promptPending = true;
    final password = await showDialog<String>(
      context: context,
      builder: (_) =>
          _PasswordDialog(wrong: _failure == _Failure.wrongPassword),
    );
    if (!mounted) return;
    _promptPending = false;
    if (password == null) {
      if (widget.onGiveUp case final giveUp?) {
        giveUp();
      } else if (route.isFirst) {
        setState(() => _failure = _Failure.cancelled);
      } else {
        navigator.removeRoute(route);
      }
      return;
    }
    setState(() => _failure = null);
    _opening = _open(password);
  }

  static void _logUnfinished(Object error) =>
      debugPrint('Doxa: cannot keep an unfinished polyline: $error');

  /// Closes the document, after recording [unfinished], if any.
  Future<void> _closeSource(
    ReaderController? controller, [
    AnnotationCommand? unfinished,
  ]) async {
    try {
      await _opening;
      if (unfinished != null) {
        await controller?.annotationSession
            ?.apply(unfinished)
            .catchError(_logUnfinished);
      }
      await controller?.annotationSession?.dispose();
      if (controller != null) await _engine?.close(controller.document);
    } finally {
      await widget.releaseSource?.call();
    }
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDelay, _saveReadingState);
  }

  void _saveReadingState() {
    _saveTimer?.cancel();
    final controller = _controller;
    final listener = widget.onReadingState;
    final position = controller?.position;
    if (controller == null || listener == null || position == null) return;
    final page =
        controller.annotationSession?.libraryPage(position.page) ??
        position.page;
    listener(
      (page: page, x: position.x, y: position.y, zoom: position.zoom),
      controller.options.rightToLeft,
      controller.info.pageCount,
    );
  }

  @override
  void dispose() {
    _ocrScan?.cancel();
    _saveReadingState();
    _lifecycle.dispose();
    widget.tools?.removeListener(_onToolChanged);
    _pen?.dispose();
    // Recorded once this frame is over: widgets listen to the session.
    final unfinished = _polyline?.take() ?? _boxes?.take();
    _boxes?.dispose();
    _polyline?.dispose();
    _lasso?.dispose();
    _search?.dispose();
    _selection?.dispose();
    final controller = _controller;
    final session = controller?.annotationSession;
    final keep = widget.onKeep;
    if (controller != null &&
        session != null &&
        keep != null &&
        (unfinished != null || _worthKeeping(session))) {
      // The tab keeps the document, its session and undo history (#292).
      _host?.state = null;
      controller.page.removeListener(_scheduleSave);
      controller.allAnnotationsHidden.removeListener(_onAnnotationsHidden);
      controller.cache.clear();
      if (unfinished != null) {
        scheduleMicrotask(
          () => unawaited(session.apply(unfinished).catchError(_logUnfinished)),
        );
      }
      keep(
        KeptDocument._(controller, _host!, _documentAutosave, () {
          controller.liveStroke.removeListener(session.onStrokeChanged);
          controller.eraserCursor.removeListener(session.onStrokeChanged);
          controller.liveShape.removeListener(session.onStrokeChanged);
          controller.dispose();
          return _closeSource(controller);
        }),
      );
    } else {
      session?.ocrJob?.cancel();
      widget.onAnnotationSession?.call(null);
      controller?.dispose();
      unawaited(
        _closeSource(controller, unfinished).catchError((Object error) {
          debugPrint('Doxa: cannot close ${widget.title}: $error');
        }),
      );
    }
    _probe?.dispose();
    widget.settings?.removeListener(_onSettings);
    if (_keptScreenOn) unawaited(widget.keepScreenOn(false));
    if (!_barsShown) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  /// This document's own autosave choice, null to follow the app's
  /// setting (#279).
  bool? _documentAutosave;

  bool get _autosave =>
      _documentAutosave ?? widget.settings?.value.annotationAutosave ?? true;

  /// The ⋮ menu's and the Save button's actions (#279).
  Future<void> _onSaveAction(
    AnnotationSession session,
    ReaderSaveAction action,
  ) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));
    switch (action) {
      case ReaderSaveAction.recogniseText:
        await _chooseOcrScope(session);
      case ReaderSaveAction.removeRecognisedText:
        await _removeRecognisedText(session);
      case ReaderSaveAction.save:
        // A failed save says why itself (onError, a changed file).
        await _finishInput();
        if (await session.save()) {
          say(l10n.annotationSaved);
        } else if (session.refusal case final refusal? when mounted) {
          session.refusalTold = true;
          _showSaveRefused(session, refusal);
        }
      case ReaderSaveAction.saveCopy:
        try {
          if (await session.saveCopy() != null) say(l10n.annotationCopySaved);
        } on Object catch (error) {
          debugPrint('Doxa: cannot save a copy: $error');
          say(l10n.annotationSaveFailed);
        }
      case ReaderSaveAction.autosave:
        final on = !session.autosave;
        _documentAutosave = on;
        session.updateAutosave(on);
        if ((widget.library, widget.libraryId) case (
          final library?,
          final id?,
        )) {
          await library.setAutosave(id, on);
        }
      case ReaderSaveAction.exportAnnotations:
        _exportAnnotations(session);
      case ReaderSaveAction.print:
        await _print(session);
    }
  }

  Widget _lifted(Widget page) => switch (_boxes) {
    final boxes? => KeyboardLift(editing: boxes, child: page),
    null => page,
  };

  bool _printing = false;

  /// Prepares a copy and opens the system's print dialog (FR-SAVE-007).
  Future<void> _print(AnnotationSession session) async {
    final cache = session.cacheDirectory;
    if (cache == null || _printing) return;
    final annotations = await askPrintAnnotations(context);
    if (annotations == null || !mounted || _printing) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    _printing = true;
    final preparing = messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.printPreparing),
        duration: const Duration(minutes: 10),
      ),
    );
    var shown = true;
    unawaited(preparing.closed.then((_) => shown = false));
    void hide() {
      if (shown) preparing.close();
    }

    try {
      await printDocument(
        session,
        printing: DoxaPlatform().pdfPrinting,
        cache: await cache(),
        annotations: annotations,
        stillOpen: () => mounted,
      );
      hide();
    } on Object catch (error) {
      debugPrint('Doxa: cannot print: $error');
      hide();
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.printFailed)));
      }
    } finally {
      _printing = false;
    }
  }

  /// Opens the export sheet for the document's annotations, or for
  /// [only], the review panel's selection (FR-ANNO-005).
  void _exportAnnotations(AnnotationSession session, {List<Annotation>? only}) {
    final controller = _controller;
    final saves = session.saf;
    final cache = session.cacheDirectory;
    if (controller == null || saves == null || cache == null) return;
    unawaited(
      showAnnotationExportSheet(
        context,
        controller: controller,
        saves: saves,
        displayName: session.displayName,
        cacheDirectory: cache,
        only: only,
        colourLabels: widget.tools?.colourLabels.value ?? const {},
      ),
    );
  }

  /// The review panel's export of its selection, where exporting works.
  ValueChanged<List<Annotation>>? _selectionExport() {
    final session = _controller?.annotationSession;
    if (session == null ||
        session.saf == null ||
        session.cacheDirectory == null) {
      return null;
    }
    return (selection) => _exportAnnotations(session, only: selection);
  }

  /// Records what is drawn over several presses or being typed.
  Future<void> _finishInput() async {
    _boxes?.finish();
    await _polyline?.finish();
  }

  /// Follows a tapped link or outline entry (FR-VIEW-010).
  Future<void> _follow(LinkTarget target) async {
    final controller = _controller;
    if (controller == null) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    switch (target) {
      case GoToTarget(:final destination):
        await controller.goToDestination(destination);
      case UriTarget(:final uri):
        final choice = await showDialog<_LinkChoice>(
          context: context,
          builder: (context) => _ConfirmLink(uri: uri),
        );
        switch (choice) {
          case _LinkChoice.open:
            bool opened;
            try {
              opened = await widget.openUri(uri);
            } on Object catch (error) {
              debugPrint('Doxa: cannot open $uri: $error');
              opened = false;
            }
            if (!opened) {
              messenger.showSnackBar(
                SnackBar(content: Text(l10n.linkOpenFailed)),
              );
            }
          case _LinkChoice.copy:
            await Clipboard.setData(ClipboardData(text: uri));
            messenger.showSnackBar(SnackBar(content: Text(l10n.linkCopied)));
          case null:
            break;
        }
      case UnsupportedTarget():
        messenger.showSnackBar(SnackBar(content: Text(l10n.linkUnsupported)));
    }
  }

  Future<void> _goToPage(ReaderController controller) async {
    final page = await showDialog<int>(
      context: context,
      builder: (context) => _GoToPageDialog(controller: controller),
    );
    if (page != null) controller.goToPage(page, record: true);
  }

  Future<void> _togglePanel(ReaderController controller) async {
    if (MediaQuery.sizeOf(context).width >= _panelBesideWidth) {
      controller.keepScaleOnNextResize();
      setState(() => _panelOpen = !_panelOpen);
      return;
    }

    final bookmarks = _bookmarks;
    // A link target or an annotation to show; the route closes on either.
    final picked = await Navigator.of(context).push<Object>(
      MaterialPageRoute<Object>(
        builder: (context) => Scaffold(
          body: SafeArea(
            child: ReaderSidePanel(
              controller: controller,
              bookmarks: bookmarks,
              onFollow: (target) => Navigator.of(context).pop(target),
              onShowAnnotation: (a) => Navigator.of(context).pop(a),
              applyAnnotations: _panelRecorder(controller),
              session: controller.annotationSession,
              outlineSelection: _outlineSelection,
              exportAnnotations: _selectionExport(),
              colourLabels: widget.tools?.colourLabels,
              search: _searchOpen ? _search : null,
              onSearchResult: () => Navigator.of(context).pop(),
            ),
          ),
        ),
      ),
    );
    if (!mounted || _controller != controller) return;
    switch (picked) {
      case final LinkTarget target:
        await _follow(target);
      case final Annotation a:
        await _showAnnotation(controller, a);
    }
  }

  /// The search results (FR-TEXT-003): the docked panel's Search tab on
  /// wide screens, a bottom sheet on phones that a tap on a hit closes.
  Future<void> _showSearchResults(ReaderController controller) async {
    final search = _search;
    if (search == null) return;
    if (MediaQuery.sizeOf(context).width >= _panelBesideWidth) {
      if (!_panelOpen) controller.keepScaleOnNextResize();
      setState(() {
        _panelOpen = true;
        _searchTabRequest++;
      });
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: SearchSessionResults(
          session: search,
          pageLabel: controller.pageLabel,
          onSelected: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  Future<void> _openThumbnails(ReaderController controller) async {
    final session = controller.annotationSession;
    await _finishInput();
    if (!mounted) return;
    final page = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (context) => ThumbnailGrid(
          controller: controller,
          pagesChanged: controller.pagesChanged,
          onInsertNotePage: session == null
              ? null
              : (index, style) =>
                    _insertNotePage(context, controller, session, index, style),
        ),
      ),
    );
    if (page != null && mounted && identical(controller, _controller)) {
      controller.goToPage(page, record: true);
    }
  }

  /// Inserts a page in [style] at [index], as large as the page before it,
  /// as that is the one it continues (FR-NOTE-005).
  Future<void> _insertNotePage(
    BuildContext context,
    ReaderController controller,
    AnnotationSession session,
    int index,
    NotePageStyle style,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final size = controller.info.pageSize(index == 0 ? 0 : index - 1);
    try {
      await session.insertNotePages(index, [
        NotePage(width: size.width, height: size.height, style: style),
      ]);
    } on Object catch (error) {
      debugPrint('Doxa: cannot insert a page: $error');
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.insertNotePageFailed)),
      );
    }
  }

  /// The page with the side panel: beside it on wide screens, over it on
  /// phones, where picking an entry closes it.
  /// The preview colour of the text a markup tool is dragged over.
  Color? _draftColor() {
    final tools = widget.tools;
    final tool = tools?.active;
    if (tools == null || tool == null || markupKindOf(tool) == null) {
      return null;
    }
    final preset = tools.preset(tool)!;
    return preset.color.withValues(alpha: 0.35 * preset.opacity);
  }

  Widget _withTools(
    ReaderController controller, {
    required bool visible,
    required Widget child,
  }) {
    final tools = widget.tools;
    if (tools == null || controller.info.pageCount == 0) return child;
    // The row stays when the bars hide (maintainer decision 2026-11-28),
    // over the page so the page keeps its size; its own button folds it.
    return AnnotationDock(
      tools: tools,
      history: switch (controller.annotationSession) {
        final session? => _PageHistory(
          session,
          controller,
          _lasso,
          _polyline,
          _boxes,
        ),
        null => null,
      },
      overlay: _fullscreen || !visible,
      child: child,
    );
  }

  Widget _withPanel(
    ReaderController controller, {
    required bool showPanel,
    required Widget child,
  }) {
    final size = MediaQuery.sizeOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      textDirection: TextDirection.ltr,
      children: [
        if (showPanel) ...[
          SizedBox(
            width: size.width * (size.width > size.height ? 0.25 : 0.4),
            child: SafeArea(
              bottom: false,
              left: false,
              right: false,
              // The reader does not shrink for the keyboard (#337): the
              // panel's outline search keeps its rows clear of it. Only the
              // panel depends on the keyboard, not the whole reader.
              child: Builder(
                builder: (context) => Padding(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(context).bottom,
                  ),
                  child: ReaderSidePanel(
                    key: ObjectKey(controller),
                    controller: controller,
                    bookmarks: _bookmarks,
                    onClose: () {
                      controller.keepScaleOnNextResize();
                      setState(() => _panelOpen = false);
                    },
                    onFollow: (target) => unawaited(_follow(target)),
                    onShowAnnotation: (a) =>
                        unawaited(_showAnnotation(controller, a)),
                    applyAnnotations: _panelRecorder(controller),
                    session: controller.annotationSession,
                    outlineSelection: _outlineSelection,
                    exportAnnotations: _selectionExport(),
                    colourLabels: widget.tools?.colourLabels,
                    search: _searchOpen ? _search : null,
                    searchTabRequest: _searchTabRequest,
                  ),
                ),
              ),
            ),
          ),
          VerticalDivider(
            width: 1,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ],
        Expanded(key: const ValueKey('reader-area'), child: child),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bookmarks = _bookmarks;
    if (bookmarks == null) return _buildReader(context, null);
    return StreamBuilder<List<BookmarkRow>>(
      key: ObjectKey(bookmarks),
      stream: bookmarks.changes,
      builder: (context, snapshot) {
        final rows = snapshot.data;
        return _buildReader(
          context,
          rows == null ? null : {for (final row in rows) row.pageIndex: row},
        );
      },
    );
  }

  Widget _buildReader(BuildContext context, Map<int, BookmarkRow>? bookmarks) {
    final l10n = AppLocalizations.of(context);
    if (ModalRoute.isCurrentOf(context) == true &&
        (_failure == _Failure.password || _failure == _Failure.wrongPassword) &&
        !_promptPending) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_promptPending &&
            ModalRoute.of(context)?.isCurrent == true) {
          unawaited(_askForPassword());
        }
      });
    }
    final controller = _controller;
    final settings = widget.settings?.value;
    final colorMode = settings?.colorMode ?? _localColorMode;
    final showBars = _barsShown || _searchOpen;
    final canPop = Navigator.of(context).canPop();
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < _panelBesideWidth;
    final hasPanel = controller != null && controller.info.pageCount > 0;
    final dockPanel = hasPanel && _panelOpen && !compact;
    final leadingWidth = (canPop ? 48.0 : 0.0) + (hasPanel ? 96.0 : 0.0) + 8;
    final session = hasPanel ? controller.annotationSession : null;
    final saveActions = session == null
        ? null
        : ReaderSaveActions(
            changes: Listenable.merge([
              session.historyChanges,
              session.saveChanges,
            ]),
            autosave: () => session.autosave,
            hasUnsavedChanges: () => session.hasUnsavedChanges,
            canSaveCopy: session.saf != null,
            canExport: session.saf != null && session.cacheDirectory != null,
            canPrint: session.cacheDirectory != null,
            canRecognise: _recogniser != null,
            recognising: () => session.ocrJob?.isActive ?? false,
            hasRecognisedText: () => _hasRecognisedText,
            onAction: (action) => unawaited(_onSaveAction(session, action)),
          );
    final actions = <Widget>[
      if (controller != null && controller.info.pageCount > 0) ...[
        if (_bookmarks case final bookmarkActions?)
          ReaderBookmarkButton(
            controller: controller,
            actions: bookmarkActions,
            bookmarks: bookmarks,
          ),
        IconButton(
          icon: const Icon(TablerIcons.search),
          tooltip: l10n.searchTooltip,
          onPressed: () => setState(() => _searchOpen = true),
        ),
        const DictionaryButton(),
        ReaderDocumentActions(
          library: widget.library,
          libraryId: widget.libraryId,
          compact: compact,
          onViewOptions: () => showViewOptions(
            context,
            controller,
            colorMode: colorMode,
            onColorMode: settings == null
                ? (mode) => setState(() => _localColorMode = mode)
                : null,
            settings: widget.settings,
            fullscreen: _fullscreen,
            onFullscreen: _setFullscreen,
          ),
          onSettings: switch (widget.settings) {
            final settings? => () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SettingsPage(
                  settings: settings,
                  openUri: widget.openUri,
                  tools: widget.tools,
                ),
              ),
            ),
            null => null,
          },
        ),
      ],
    ];
    final scrollActions = compact && hasPanel && _bookmarks != null;
    final body = Scaffold(
      // The keyboard covers the page instead of shrinking it: a shrinking
      // view lays the pages out again and redraws their tiles on every frame
      // of the keyboard's animation (#337). What takes text over the page
      // keeps clear of the keyboard itself.
      resizeToAvoidBottomInset: false,
      // In full screen the page keeps its size while the bars come and go:
      // the bars are drawn over it instead of resizing it.
      extendBodyBehindAppBar: _fullscreen,
      extendBody: _fullscreen,
      appBar: !showBars
          ? null
          : _searchOpen && _search != null
          ? _SearchBar(
              session: _search!,
              onShowResults: () => unawaited(_showSearchResults(controller!)),
              onClose: () => setState(() {
                _search!.close();
                _searchOpen = false;
              }),
            )
          : AppBar(
              automaticallyImplyLeading: false,
              leadingWidth: leadingWidth,
              leading: Row(
                children: [
                  const SizedBox(width: 4),
                  if (canPop) const BackButton(),
                  if (hasPanel)
                    IconButton(
                      icon: const Icon(TablerIcons.layoutSidebar),
                      style: iconToggleStyle(context),
                      tooltip: l10n.sidePanel,
                      isSelected: dockPanel,
                      onPressed: () => _togglePanel(controller),
                    ),
                  if (hasPanel)
                    IconButton(
                      icon: const Icon(TablerIcons.layoutGrid),
                      tooltip: l10n.thumbnails,
                      onPressed: () => _openThumbnails(controller),
                    ),
                ],
              ),
              titleSpacing: 8,
              title: Text(widget.title, overflow: TextOverflow.ellipsis),
              bottom: widget.tabRow,
              actions: scrollActions
                  ? [
                      ConstrainedBox(
                        // Keep the document actions from covering the
                        // leading navigation buttons on narrow phones.
                        constraints: BoxConstraints(
                          maxWidth:
                              (size.width -
                                      MediaQuery.paddingOf(context).horizontal -
                                      leadingWidth -
                                      8)
                                  .clamp(0, double.infinity),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ?widget.tabsButton,
                            Flexible(
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(children: actions),
                              ),
                            ),
                            ?saveActions,
                          ],
                        ),
                      ),
                    ]
                  : [?widget.tabsButton, ...actions, ?saveActions],
            ),
      body: switch ((controller, _failure)) {
        (final ReaderController c, _) => _withPanel(
          c,
          // The panel stays when the bars hide (UX §7).
          showPanel: dockPanel,
          child: _withTools(
            c,
            visible: showBars,
            child: _lifted(
              Stack(
                children: [
                  Positioned.fill(
                    // The preview colour follows the tool and its preset: a
                    // tool picked after the page last built must show its
                    // preview too (#226).
                    child: ListenableBuilder(
                      listenable: widget.tools ?? Listenable.merge(const []),
                      builder: (context, _) => ReaderView(
                        controller: c,
                        probe: _probe,
                        onLink: _follow,
                        onTap: _onPageTap,
                        selection: _selection,
                        input: _input,
                        draftColor: _draftColor(),
                        onAnnotationTap: widget.tools == null
                            ? null
                            : (position) => _selectAt(c, position),
                        claimsTap: widget.tools == null
                            ? null
                            : (position) => _claimsTap(c, position),
                        onLongPress: (position, {required onText}) =>
                            _onLongPress(c, position, onText: onText),
                        colorFilter: pageColorFilter(
                          colorMode,
                          background:
                              settings?.customBackground ??
                              defaultCustomBackground,
                          text: settings?.customText ?? defaultCustomText,
                        ),
                        sheetColor: sheetColor(
                          colorMode,
                          background:
                              settings?.customBackground ??
                              defaultCustomBackground,
                        ),
                      ),
                    ),
                  ),
                  if (c.info.pageCount > 0)
                    readerPageIndicator(
                      controller: c,
                      onGoToPage: () => _goToPage(c),
                      bookmarkedPages: bookmarks?.keys.toSet() ?? const {},
                    ),
                  if (showBars && c.info.pageCount > 0)
                    ...readerChrome(
                      controller: c,
                      onGoToPage: () => _goToPage(c),
                    ),
                  if (c.annotationSession?.ocrJob case final job?
                      when showBars && job.isActive)
                    // Over the page, so that it does not move under the pen;
                    // above the history buttons.
                    Positioned.fill(
                      child: SafeArea(
                        top: false,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(
                              8,
                              8,
                              8,
                              ReaderScrubber.thickness + 64,
                            ),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 420),
                              child: OcrProgressStrip(job: job),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_selection case final selection?)
                    Positioned.fill(
                      child: _SelectionBar(
                        selection: selection,
                        reader: c,
                        tools: widget.tools,
                        record: _recorder(c),
                      ),
                    ),
                  if ((_lasso, widget.tools, _recorder(c)) case (
                    final lasso?,
                    final tools?,
                    final record?,
                  )) ...[
                    Positioned.fill(
                      child: LassoMenu(
                        reader: c,
                        lasso: lasso,
                        tools: tools,
                        apply: record,
                      ),
                    ),
                    Positioned.fill(
                      child: PasteMenu(
                        reader: c,
                        lasso: lasso,
                        tools: tools,
                        apply: record,
                      ),
                    ),
                  ],
                  if ((_tappedMarkup, _recorder(c)) case (
                    final tapped?,
                    final record?,
                  )) ...[
                    Positioned.fill(
                      child: MarkupHandles(
                        reader: c,
                        page: tapped.page,
                        id: tapped.id,
                        apply: record,
                      ),
                    ),
                    Positioned.fill(
                      child: MarkupMenu(
                        reader: c,
                        page: tapped.page,
                        id: tapped.id,
                        apply: record,
                        colourLabels: widget.tools?.colourLabels,
                        onClose: () => setState(() => _tappedMarkup = null),
                        onNote: () {
                          final markup = c.annotations.page(
                            tapped.page,
                          )[tapped.id];
                          if (markup != null) _showNote(markup);
                        },
                      ),
                    ),
                  ],
                  if ((_lockedInk, _recorder(c)) case (
                    final locked?,
                    final record?,
                  ))
                    Positioned.fill(
                      child: LockedAnnotationMenu(
                        reader: c,
                        page: locked.page,
                        id: locked.id,
                        apply: record,
                        onClose: () => setState(() => _lockedInk = null),
                      ),
                    ),
                  if ((_openNote, _recorder(c)) case (
                    final open?,
                    final record?,
                  ))
                    Positioned.fill(
                      child: NoteEditor(
                        key: ValueKey(open),
                        reader: c,
                        page: open.page,
                        id: open.id,
                        apply: record,
                        colourLabels: widget.tools?.colourLabels,
                        penHandwriting:
                            widget.settings?.value.notePenHandwriting ?? false,
                        onClose: () => setState(() => _openNote = null),
                      ),
                    ),
                  if (_boxes case final boxes?)
                    Positioned.fill(
                      child: TextBoxOverlay(
                        editing: boxes,
                        penHandwriting:
                            widget.settings?.value.notePenHandwriting ?? false,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        (_, _Failure.password || _Failure.wrongPassword) =>
          const SizedBox.shrink(),
        (_, _Failure.cancelled) => _Message(l10n.readerPasswordNeeded),
        (_, _Failure.unreadable) => _Message(l10n.fileUnreadable),
        (_, _Failure.format) => _Message(l10n.fileNotPdf),
        (_, _Failure.open) => _Message(l10n.readerOpenFailed),
        _ => Center(
          child: Semantics(
            label: l10n.readerOpening,
            child: const CircularProgressIndicator(),
          ),
        ),
      },
    );
    if (controller == null) return body;
    // Back closes search first, then leaves the document. Jumps (FR-VIEW-011)
    // are undone only with the history buttons: walking back through them
    // first sent readers to page 1 when they wanted to leave (maintainer
    // decision after the tablet check of #50).
    // Back also leaves the active tool before the document (§7 "Phones").
    final tools = widget.tools;
    Widget guarded(bool toolActive) => PopScope(
      canPop: !widget.active || (!_searchOpen && !toolActive),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !widget.active) return;
        if (_searchOpen) {
          setState(() {
            _search?.close();
            _searchOpen = false;
          });
        } else if (_boxes?.box != null) {
          _boxes!.finish();
        } else if (toolActive) {
          tools?.select(null);
        }
      },
      child: body,
    );
    if (tools == null) return guarded(false);
    return ListenableBuilder(
      listenable: Listenable.merge([tools, _boxes]),
      builder: (context, _) =>
          guarded(tools.active != null || _boxes?.box != null),
    );
  }
}

/// "Go to page" (FR-VIEW-009): accepts a page label or a page number.
class _GoToPageDialog extends StatefulWidget {
  const _GoToPageDialog({required this.controller});
  final ReaderController controller;

  @override
  State<_GoToPageDialog> createState() => _GoToPageDialogState();
}

class _GoToPageDialogState extends State<_GoToPageDialog> {
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final page = widget.controller.parsePageInput(_text.text);
    if (page == null) {
      setState(() {
        _error = AppLocalizations.of(context).goToPageInvalid(_text.text);
      });
    } else {
      Navigator.of(context).pop(page);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.goToPageTitle),
      content: TextField(
        controller: _text,
        autofocus: true,
        decoration: InputDecoration(
          hintText: l10n.goToPageHint(widget.controller.info.pageCount),
          errorText: _error,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.goToPageAction)),
      ],
    );
  }
}

enum _LinkChoice { open, copy }

/// Confirms before an external link leaves the app (FR-VIEW-010).
class _ConfirmLink extends StatelessWidget {
  const _ConfirmLink({required this.uri});
  final String uri;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.linkOpenTitle),
      content: SelectableText(uri),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_LinkChoice.copy),
          child: Text(l10n.linkCopy),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_LinkChoice.open),
          child: Text(l10n.linkOpen),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

/// The search bar (FR-TEXT-001, FR-TEXT-002): query, options, result count
/// and next/previous.
class _SearchBar extends StatefulWidget implements PreferredSizeWidget {
  const _SearchBar({
    required this.session,
    required this.onClose,
    required this.onShowResults,
  });
  final SearchSession session;
  final VoidCallback onClose;

  /// Opens the results list (FR-TEXT-003).
  final VoidCallback onShowResults;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  State<_SearchBar> createState() => _SearchBarState();
}

class _SearchBarState extends State<_SearchBar> {
  final _text = TextEditingController();
  bool _matchCase = false;
  bool _wholeWord = false;
  bool _ignoreDiacritics = true;

  SearchQuery get _query => SearchQuery(
    _text.text,
    matchCase: _matchCase,
    wholeWord: _wholeWord,
    ignoreDiacritics: _ignoreDiacritics,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String _statusText(AppLocalizations l10n, SearchStatus status) {
    if (status.count == 0) {
      return status.searching ? l10n.searchSearching : l10n.searchNoResults;
    }
    // Before a hit on or after the start page arrives, only count.
    final count = status.current < 0
        ? l10n.searchResults(status.count)
        : l10n.searchCount(status.current + 1, status.count);
    return status.searching ? '$count…' : count;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final session = widget.session;
    return AppBar(
      automaticallyImplyLeading: false,
      leading: IconButton(
        icon: const Icon(TablerIcons.x),
        tooltip: l10n.searchClose,
        onPressed: widget.onClose,
      ),
      title: TextField(
        controller: _text,
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: l10n.searchHint,
          border: InputBorder.none,
        ),
        onChanged: (_) => session.update(_query),
        onSubmitted: (_) {
          // Enter steps through the hits of this query, or starts it now.
          if (session.isStale(_query)) {
            session.start(_query);
          } else {
            session.next();
          }
        },
      ),
      actions: [
        ValueListenableBuilder(
          valueListenable: session.status,
          builder: (context, status, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (status.active)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(_statusText(l10n, status)),
                ),
              IconButton(
                icon: const Icon(TablerIcons.chevronUp),
                tooltip: l10n.searchPrevious,
                onPressed: status.count == 0 ? null : session.previous,
              ),
              IconButton(
                icon: const Icon(TablerIcons.chevronDown),
                tooltip: l10n.searchNext,
                onPressed: status.count == 0 ? null : session.next,
              ),
              IconButton(
                key: const ValueKey('search-show-results'),
                icon: const Icon(TablerIcons.listSearch),
                tooltip: l10n.searchShowResults,
                onPressed: status.active ? widget.onShowResults : null,
              ),
            ],
          ),
        ),
        PopupMenuButton<int>(
          icon: const Icon(TablerIcons.adjustmentsHorizontal),
          tooltip: l10n.searchOptions,
          onSelected: (option) {
            setState(() {
              switch (option) {
                case 0:
                  _matchCase = !_matchCase;
                case 1:
                  _wholeWord = !_wholeWord;
                case 2:
                  _ignoreDiacritics = !_ignoreDiacritics;
              }
            });
            session.start(_query);
          },
          itemBuilder: (context) => [
            CheckedPopupMenuItem(
              value: 0,
              checked: _matchCase,
              child: Text(l10n.searchMatchCase),
            ),
            CheckedPopupMenuItem(
              value: 1,
              checked: _wholeWord,
              child: Text(l10n.searchWholeWord),
            ),
            CheckedPopupMenuItem(
              value: 2,
              checked: _ignoreDiacritics,
              child: Text(l10n.searchIgnoreDiacritics),
            ),
          ],
        ),
      ],
    );
  }
}

/// Actions for selected text (FR-TEXT-004), floating next to the
/// selection as on Android: above it, or below it when there is no room
/// above. It follows the selection while the view pans and zooms. With a
/// document that takes annotations, it also marks the selection with each
/// markup type and the preset its tool has chosen (#180).
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.selection,
    required this.reader,
    this.tools,
    this.record,
  });
  final TextSelectionController selection;
  final ReaderController reader;
  final AnnotationTools? tools;
  final Future<void> Function(AnnotationCommand)? record;

  Future<void> _copy(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: selection.text));
    selection.clear();
    messenger.showSnackBar(SnackBar(content: Text(l10n.selectionCopied)));
  }

  /// Looks the selection up in the dictionaries (FR-TEXT-008).
  void _lookUp(BuildContext context, DictionaryScope scope) {
    final query = selection.text;
    selection.clear();
    unawaited(
      showDictionaryLookup(
        context,
        query: query,
        library: scope.library,
        lookup: scope.lookup,
        openUri: scope.openUri,
        importer: scope.importer,
      ),
    );
  }

  void _mark(MarkupKind kind) {
    final selected = selection.selection.value;
    final text = selection.pageText;
    final tools = this.tools, record = this.record;
    if (selected == null || text == null || tools == null || record == null) {
      return;
    }
    final markup = markupOver(
      text,
      selected.first,
      selected.last,
      kind: kind,
      preset: tools.preset(markupToolOf(kind))!,
      author: tools.author,
    );
    selection.clear();
    if (markup == null) return;
    unawaited(
      record(
        addMarkup(markup, text, reader.annotations.page(text.pageIndex).values),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final compact = MediaQuery.sizeOf(context).width < compactToolbarWidth;
    final canMark = tools != null && record != null;
    return ValueListenableBuilder(
      valueListenable: selection.selection,
      builder: (context, selected, _) {
        if (selected == null) return const SizedBox.shrink();
        // Keep the toolbar out of the magnifier's way during a drag (#293).
        // FollowView, not a ListenableBuilder: the reader notifies while it
        // is laid out when its size changes (#304).
        return FollowView(
          view: Listenable.merge([reader.repaint, selection.dragPoint]),
          builder: (context) {
            if (selection.dragPoint.value != null) {
              return const SizedBox.shrink();
            }
            final bounds = selection.bounds();
            if (bounds == null) return const SizedBox.shrink();
            final scope = DictionaryScope.maybeOf(context);
            return CustomSingleChildLayout(
              // Below the text, leave room for the selection handles.
              delegate: FloatingBarLayout(
                bounds,
                MediaQuery.paddingOf(context),
                below: 24,
              ),
              child: Material(
                key: const ValueKey('selection-bar'),
                elevation: 4,
                borderRadius: BorderRadius.circular(24),
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (canMark) ...[
                      for (final kind in MarkupKind.values)
                        IconButton(
                          icon: ToolGlyph(
                            tool: markupToolOf(kind),
                            colour: tools!
                                .preset(markupToolOf(kind))!
                                .color
                                .withValues(alpha: 1),
                            background: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHigh,
                          ),
                          tooltip: markupLabel(l10n, kind),
                          onPressed: () => _mark(kind),
                        ),
                      const SizedBox(
                        height: 28,
                        child: VerticalDivider(width: 9),
                      ),
                    ],
                    // With markup on a phone, actions keep only their icons.
                    if (compact && canMark) ...[
                      IconButton(
                        icon: const Icon(TablerIcons.copy),
                        tooltip: l10n.selectionCopy,
                        onPressed: () => _copy(context),
                      ),
                      if (scope != null)
                        IconButton(
                          icon: const DictionaryIcon(),
                          tooltip: l10n.dictionaryAction,
                          onPressed: () => _lookUp(context, scope),
                        ),
                    ] else ...[
                      TextButton.icon(
                        icon: const Icon(TablerIcons.copy),
                        label: Text(l10n.selectionCopy),
                        onPressed: () => _copy(context),
                      ),
                      if (scope != null)
                        TextButton.icon(
                          icon: const DictionaryIcon(),
                          label: Text(l10n.dictionaryAction),
                          onPressed: () => _lookUp(context, scope),
                        ),
                    ],
                    IconButton(
                      icon: const Icon(TablerIcons.x),
                      tooltip: l10n.selectionClose,
                      onPressed: selection.clear,
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.wrong});

  final bool wrong;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_password.text);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.readerPasswordNeeded),
      content: TextField(
        controller: _password,
        autofocus: true,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: l10n.pdfPassword,
          errorText: widget.wrong ? l10n.pdfWrongPassword : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.unlockPdf)),
      ],
    );
  }
}

/// [history] as the reader's buttons use it. The lasso's selection goes
/// before an undo or redo: it holds copies of what it selected, which the
/// step may change, as when a redo locks the ink it holds (FR-ANNO-008,
/// #316). While a polyline is drawn, undo takes back its last corner.
final class _PageHistory implements ToolHistory {
  _PageHistory(
    this.history,
    this.reader,
    this.lasso,
    this.polyline,
    this.boxes,
  );

  final ToolHistory history;
  final ReaderController reader;
  final LassoInput? lasso;
  final PolylineInput? polyline;
  final TextBoxEditing? boxes;

  bool get _drawing =>
      reader.liveCorners.value != null || (boxes?.typing ?? false);

  @override
  bool get canUndo => _drawing || history.canUndo;

  @override
  bool get canRedo => !_drawing && history.canRedo;

  @override
  late final Listenable historyChanges = Listenable.merge([
    history.historyChanges,
    reader.liveCorners,
    ?boxes,
  ]);

  @override
  Future<void> undo() async {
    lasso?.clear();
    // What is typed becomes the step that this takes back.
    boxes?.finish();
    if (polyline?.undoCorner() ?? false) return;
    await history.undo();
  }

  @override
  Future<void> redo() {
    lasso?.clear();
    boxes?.finish();
    return history.redo();
  }
}
