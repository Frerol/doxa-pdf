// SPDX-License-Identifier: GPL-3.0-or-later

part of 'annotation_session.dart';

/// A worker accepts one packed 8-bit grayscale page at a time.
abstract interface class OcrRecogniser {
  Future<List<OcrWord>> recognise(Uint8List pixels, int width, int height);

  /// Requests early termination. The outstanding recognition must settle
  /// before the worker can be used again.
  void stop();
}

enum OcrJobState { running, paused, writing, finished, cancelled, failed }

/// One explicitly started OCR run. Its document session owns its lifetime.
final class OcrJob extends ChangeNotifier with WidgetsBindingObserver {
  OcrJob._(
    this._session,
    this._recogniser, {
    required int? page,
    required int? currentPage,
    required bool replaceInvisible,
  }) : _wholeDocument = page == null,
       _replaceInvisible = replaceInvisible && page != null {
    _pages = List.generate(_session.pageCount, (_) => Object());
    _preferred = _pages[page ?? currentPage ?? 0];
    if (page != null) _singlePage = _preferred;
  }

  static const batchSize = 20;
  final AnnotationSession _session;
  final OcrRecogniser _recogniser;
  final bool _wholeDocument;
  final bool _replaceInvisible;
  late List<Object> _pages;
  late Object _preferred;
  Object? _singlePage;
  String? _singlePageCopy;
  int? _singlePageRemovedIndex;
  final _done = <Object>{};
  final _skipped = <Object>{};
  final _failed = <Object>{};
  final _batch = <Object, OcrPage>{};

  OcrJobState get state => _state;
  OcrJobState _state = OcrJobState.running;
  Object? get failure => _failure;
  Object? _failure;
  int get pagesDone => _done.length;
  int get pagesSkipped => _skipped.length;
  int get pagesFailed => _failed.length;

  /// Pages that got text; [pagesDone] also counts those with no words, and
  /// those still waiting for their batch.
  int get pagesWritten => _written;
  int _written = 0;
  int get pagesToDo => _targets.length - pagesDone - pagesSkipped - pagesFailed;
  List<Object> get _targets => _wholeDocument
      ? _pages
      : [if (_pages.contains(_singlePage)) _singlePage!];

  Future<void> get completed => _completion.future;
  final _completion = Completer<void>();
  bool get isActive => switch (state) {
    OcrJobState.running || OcrJobState.paused || OcrJobState.writing => true,
    OcrJobState.finished ||
    OcrJobState.cancelled ||
    OcrJobState.failed => false,
  };
  bool _cancelled = false;
  bool _paused = false;
  bool _recognising = false;
  CancelToken? _render;
  Completer<void>? _resume;

  void _publish(OcrJobState state) {
    _state = state;
    notifyListeners();
  }

  void pause() {
    if (!isActive || _paused || _cancelled) return;
    _paused = true;
    _resume = Completer<void>();
    _interrupt();
    _session._wakeOcrWriter();
    if (state != OcrJobState.writing) _publish(OcrJobState.paused);
  }

  void resume() {
    if (!isActive || !_paused) return;
    _paused = false;
    _resume?.complete();
    _resume = null;
    if (state == OcrJobState.paused) _publish(OcrJobState.running);
  }

  void cancel() {
    if (!isActive || _cancelled) return;
    _cancelled = true;
    _interrupt();
    _resume?.complete();
    _resume = null;
    _session._wakeOcrWriter();
  }

  void _interrupt() {
    final render = _render;
    if (render == null || render.isCancelled) return;
    render.cancel();
    if (_recognising) _recogniser.stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        pause();
      case AppLifecycleState.resumed:
        resume();
      default:
        break;
    }
  }

  void _shiftPages(AnnotationCommand command, int count) {
    if (!isActive || _cancelled) return;
    final next = List<Object?>.filled(count, null);
    for (var index = 0; index < _pages.length; index++) {
      if (shiftPage(command, index) case final moved?) {
        next[moved] = _pages[index];
      }
    }
    final previousIndex = _pages.indexOf(_singlePage ?? Object());
    _pages = [for (final page in next) page ?? Object()];
    if (!_wholeDocument) {
      // A restored page needs a fresh identity so an outstanding render or
      // recognition for the former page cannot be mistaken for a new one.
      int? index = previousIndex < 0 ? null : previousIndex;
      for (final step in commandSteps(command)) {
        if (step case RestoreOriginalPages(:final copyId)
            when copyId == _singlePageCopy) {
          index = _singlePageRemovedIndex;
          _singlePageCopy = null;
          _singlePageRemovedIndex = null;
          continue;
        }
        if (step case RemoveOriginalPages(:final copyId)
            when index != null && step.shiftPage(index) == null) {
          _singlePageCopy = copyId;
          _singlePageRemovedIndex = index;
        }
        if (index != null) index = shiftPage(step, index);
      }
      if (index != null) _singlePage = _pages[index];
    }
    _readTurnedAgain(command);
    final remaining = _pages.toSet();
    _batch.removeWhere((page, _) => !remaining.contains(page));
    _done.retainAll(remaining);
    _skipped.retainAll(remaining);
    _failed.retainAll(remaining);
    notifyListeners();
  }

  /// Words not written yet were measured on the page as it was, so a turned
  /// page gets a new identity, which also drops a reading under way.
  void _readTurnedAgain(AnnotationCommand command) {
    var turned = <int>{};
    for (final step in commandSteps(command)) {
      turned = {
        for (final page in turned) ?shiftPage(step, page),
        if (step is RotatePages) ...step.pageIndexes,
      };
    }
    for (final index in turned) {
      final page = _pages[index];
      final settled = _done.contains(page) || _skipped.contains(page);
      if (settled && !_batch.containsKey(page)) continue;
      final fresh = _pages[index] = Object();
      if (page == _singlePage) _singlePage = fresh;
      if (page == _preferred) _preferred = fresh;
    }
  }

  bool _pending(Object page) =>
      !_done.contains(page) &&
      !_skipped.contains(page) &&
      !_failed.contains(page);

  Future<void> _run() async {
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    try {
      if (binding.lifecycleState case final state?) {
        didChangeAppLifecycleState(state);
      }
      while (!_cancelled) {
        if (_paused) {
          _publish(OcrJobState.paused);
          await _resume?.future;
          continue;
        }
        await _waitForPages();
        if (_cancelled || _paused || _session._pageChange != null) continue;
        final pending = _targets.where(_pending);
        if (_batch.length >= batchSize ||
            (pending.isEmpty && _batch.isNotEmpty)) {
          _publish(OcrJobState.writing);
          if (await _session._writeOcr(this)) _batch.clear();
          if (!_cancelled && !_paused) _publish(OcrJobState.running);
        } else if (pending.isEmpty) {
          break;
        } else {
          await _readPage(
            pending.contains(_preferred) ? _preferred : pending.first,
          );
        }
      }
      _publish(_cancelled ? OcrJobState.cancelled : OcrJobState.finished);
    } on Object catch (error) {
      if (!_cancelled) _failure = error;
      _publish(_cancelled ? OcrJobState.cancelled : OcrJobState.failed);
    } finally {
      _batch.clear();
      binding.removeObserver(this);
      _completion.complete();
    }
  }

  Future<void> _waitForPages() async {
    while (!_cancelled && !_paused) {
      final changing = _session._pageChange;
      if (changing == null) return;
      await changing;
    }
  }

  Future<void> _readPage(Object page) async {
    final session = _session;
    final revision = session._pageRevision;
    final OcrPageStatus status;
    try {
      status = await session.engine.classifyOcrPage(
        session.document,
        _pages.indexOf(page),
      );
    } on PdfEngineException catch (error) {
      if (error.kind == EngineErrorKind.invalidPage &&
          (session._pageChange != null || revision != session._pageRevision)) {
        return;
      }
      rethrow;
    }
    if (_cancelled || _paused || !_pages.contains(page)) return;
    if (status.text != OcrTextKind.none &&
        (_wholeDocument ||
            !_replaceInvisible ||
            status.text != OcrTextKind.removableInvisible)) {
      _skipped.add(page);
      notifyListeners();
      return;
    }

    await _waitForPages();
    if (_cancelled ||
        _paused ||
        session._pageChange != null ||
        !_pages.contains(page)) {
      return;
    }
    final index = _pages.indexOf(page);
    final token = _render = CancelToken();
    try {
      final raster = await session.engine.renderForOcr(
        session.document,
        index,
        cancel: token,
      );
      if (_cancelled || token.isCancelled || !_pages.contains(page)) return;
      if (raster is RenderSkipped) {
        if (raster.reason == SkipReason.stale) return;
        throw StateError('OCR render stopped: ${raster.reason.name}');
      }
      final image = raster as OcrRaster;
      _recognising = true;
      try {
        final words = await _recogniser.recognise(
          image.pixels,
          image.width,
          image.height,
        );
        if (_cancelled || token.isCancelled || !_pages.contains(page)) return;
        _batch[page] = (
          pageIndex: index,
          width: image.width,
          height: image.height,
          words: words,
        );
        _done.add(page);
      } on Object {
        if (_cancelled || token.isCancelled || !_pages.contains(page)) return;
        _failed.add(page);
      } finally {
        _recognising = false;
      }
      notifyListeners();
    } finally {
      _render = null;
    }
  }
}
