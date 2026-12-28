// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';

import '../api/pdf_engine.dart';
import '../api/types.dart';
import '../engine/ocr_text.dart' show ocrRasterSize;
import '../engine/page_edit.dart';
import '../engine/page_labels.dart';
import '../engine/protocol.dart';
import '../text/text_search.dart';

/// One page of a [FakeDocument].
final class FakePage {
  const FakePage({
    this.width = 612,
    this.height = 792,
    this.rotation = 0,
    this.cropOrigin = const PdfPoint(0, 0),
    this.text = '',
    this.invisibleText = false,
    this.textInForm = false,
    this.charBoxes,
    this.label,
    this.links = const [],
    this.annotations = const [],
  });

  /// Displayed size in points.
  final double width;
  final double height;
  final int rotation;

  /// The bottom-left corner of the crop box in PDF user space.
  final PdfPoint cropOrigin;

  /// Page text. Char `i` gets a 10 × 12 pt box on one line, in order,
  /// unless [charBoxes] gives the boxes.
  final String text;
  final bool invisibleText;
  final bool textInForm;

  /// One box per char of [text] in PDF user space, null for a char without
  /// one (the spaces and line breaks PDFium adds), for pages laid out in
  /// several lines or columns.
  final List<PdfRect?>? charBoxes;
  final String? label;
  final List<PageLink> links;

  /// Returned by `annotations`, as they are.
  final List<Annotation> annotations;

  FakePage _turned(int to) {
    final sideways = (to - rotation) % 180 != 0;
    return FakePage(
      width: sideways ? height : width,
      height: sideways ? width : height,
      rotation: to,
      cropOrigin: cropOrigin,
      text: text,
      invisibleText: invisibleText,
      textInForm: textInForm,
      charBoxes: charBoxes,
      label: label,
      links: links,
      annotations: annotations,
    );
  }
}

/// A document served by [FakePdfEngine].
final class FakeDocument {
  const FakeDocument({
    required this.pages,
    this.password,
    this.outline = const [],
    this.metadata = const DocumentMetadata(),
    this.signatureCount = 0,
  });

  final List<FakePage> pages;

  /// When set, `open` needs this password (FR-FILE-003).
  final String? password;
  final List<OutlineNode> outline;
  final DocumentMetadata metadata;

  /// Digital signatures, which a save would break.
  final int signatureCount;
}

/// In-memory [PdfEngine] for widget and controller tests, with no native
/// code. Open sources must be [FileSource]s whose path is a key of
/// [documents].
///
/// Renders are solid fills whose grey level depends on the page index. They
/// complete in order after [renderDelay]; [renderLog] records every request
/// that was rendered, so tests can check what the UI asked for.
final class FakePdfEngine implements PdfEngine {
  FakePdfEngine(this.documents, {this.renderDelay = Duration.zero});

  final Map<String, FakeDocument> documents;
  final Duration renderDelay;

  final renderLog = <RenderRequest>[];

  /// Every save, as (document id, path), in order; for tests.
  final saveLog = <(int, String)>[];

  /// Every outline edit, as (document id, entries), in order.
  final setOutlineLog = <(int, List<OutlineEntry>?)>[];

  /// What the next saves return; [Saved] by default.
  SaveResult saveResult = const Saved(0);

  /// Overrides [saveResult] with a save that can write to the test filesystem.
  Future<SaveResult> Function(DocumentHandle document, String path)? saveFile;

  /// Optionally writes a marker for the in-memory copy, or fails the write.
  Future<void> Function(String path)? writePageCopy;
  final _pageCopies =
      <String, (FakeDocument, Map<int, List<Annotation>>, Map<int, String>)>{};
  final _open = <int, FakeDocument>{};
  final _ocr = <int, Map<int, OcrPage>>{};
  final _replaced = <int, Set<int>>{};
  final _ocrCopies = <String, (Map<int, OcrPage>, Set<int>, List<int>, int)>{};
  final _ocrEpochs = <int, int>{};

  /// Holds an OCR render before it returns, with cancellation observable.
  Future<void> Function(int page, CancelToken? cancel)? beforeOcrRender;

  /// Holds or fails an OCR batch before the fake commits it.
  Future<void> Function(List<OcrPage> pages)? beforeOcrWrite;

  final ocrRenderLog = <(int, int)>[];
  final ocrWriteLog = <(int, List<OcrPage>, bool)>[];

  /// Annotations per open document and page, once changed.
  final _edited = <int, Map<int, List<Annotation>>>{};
  final _noteBases = <int, Map<int, String>>{};
  final _generations = <int, int>{};
  var _nextId = 1;
  var _disposed = false;

  /// Documents currently open; for tests.
  int get openDocumentCount => _open.length;

  @override
  Future<OpenResult> open(DocumentSource source, {String? password}) async {
    _checkAlive();
    final key = switch (source) {
      FileSource(:final path) => path,
      MemorySource() => null,
    };
    final document = documents[key];
    if (document == null) return const OpenFailed(OpenFailure.file);
    if (document.password != null && document.password != password) {
      return password == null
          ? const PasswordRequired()
          : const WrongPassword();
    }
    final handle = DocumentHandle(_nextId++);
    _open[handle.id] = document;
    return DocumentOpened(handle, _info(document));
  }

  DocumentInfo _info(FakeDocument document) {
    final sizes = Float64List(document.pages.length * 2);
    for (final (i, page) in document.pages.indexed) {
      sizes[i * 2] = page.width;
      sizes[i * 2 + 1] = page.height;
    }
    return DocumentInfo(
      pageSizes: sizes,
      pageLabels: [for (final page in document.pages) page.label],
      metadata: document.metadata,
    );
  }

  @override
  Future<void> close(DocumentHandle document) async {
    _open.remove(document.id);
    _ocr.remove(document.id);
    _replaced.remove(document.id);
    _ocrEpochs.remove(document.id);
    _pendingOutlines.remove(document.id);
    _edited.remove(document.id);
    _noteBases.remove(document.id);
    _generations.remove(document.id);
  }

  @override
  Future<OcrRenderResult> renderForOcr(
    DocumentHandle document,
    int pageIndex, {
    CancelToken? cancel,
  }) async {
    final before = _document(document);
    final page = _page(document, pageIndex);
    if (beforeOcrRender case final hold?) {
      await hold(pageIndex, cancel);
    } else if (renderDelay != Duration.zero) {
      await Future<void>.delayed(renderDelay);
    }
    if (cancel?.isCancelled ?? false) {
      return const RenderSkipped(SkipReason.cancelled);
    }
    if (!_open.containsKey(document.id)) {
      return const RenderSkipped(SkipReason.closed);
    }
    if (!identical(before, _open[document.id])) {
      return const RenderSkipped(SkipReason.stale);
    }
    ocrRenderLog.add((document.id, pageIndex));
    final (w, h) = ocrRasterSize(page.width, page.height);
    return OcrRaster(w, h, Uint8List(w * h)..fillRange(0, w * h, 255));
  }

  OcrPageStatus _ocrStatus(DocumentHandle document, int pageIndex) {
    final page = _page(document, pageIndex);
    final marked = _ocr[document.id]?.containsKey(pageIndex) ?? false;
    final original =
        !(_replaced[document.id]?.contains(pageIndex) ?? false) &&
        page.text.isNotEmpty;
    return (
      text: original && (!page.invisibleText || page.textInForm)
          ? OcrTextKind.other
          : original || marked
          ? OcrTextKind.removableInvisible
          : OcrTextKind.none,
      hasMarkedText: marked,
    );
  }

  @override
  Future<OcrPageStatus> classifyOcrPage(
    DocumentHandle document,
    int pageIndex,
  ) async => _ocrStatus(document, pageIndex);

  @override
  Future<bool?> hasOcr(DocumentHandle document, {CancelToken? cancel}) async {
    _document(document);
    return (cancel?.isCancelled ?? false)
        ? null
        : _ocr[document.id]?.isNotEmpty ?? false;
  }

  @override
  Future<int> writeOcr(
    DocumentHandle document,
    List<OcrPage> pages,
    Uint8List fontBytes, {
    bool replaceInvisible = false,
  }) async {
    _document(document);
    await beforeOcrWrite?.call(pages);
    final indexes = <int>{};
    for (final batch in pages) {
      final page = _page(document, batch.pageIndex);
      if (!indexes.add(batch.pageIndex) ||
          (batch.width, batch.height) !=
              ocrRasterSize(page.width, page.height) ||
          batch.words.any(
            (word) =>
                word.text.trim().isNotEmpty &&
                (word.left < 0 ||
                    word.top < 0 ||
                    word.width <= 0 ||
                    word.height <= 0 ||
                    word.width > batch.width - word.left ||
                    word.height > batch.height - word.top),
          )) {
        throw const PdfEngineException(
          EngineErrorKind.invalidPage,
          'Invalid OCR page or word box',
        );
      }
      final status = _ocrStatus(document, batch.pageIndex);
      if (status.text == OcrTextKind.other ||
          (!replaceInvisible && status.text != OcrTextKind.none)) {
        throw const PdfEngineException(
          EngineErrorKind.unsupportedEdit,
          'Page already contains text',
        );
      }
    }
    ocrWriteLog.add((document.id, List.of(pages), replaceInvisible));
    var changed = 0;
    for (final batch in pages) {
      final words = batch.words
          .where((word) => word.text.trim().isNotEmpty)
          .toList();
      if (words.isEmpty) continue;
      if (replaceInvisible) {
        (_replaced[document.id] ??= {}).add(batch.pageIndex);
      }
      (_ocr[document.id] ??= {})[batch.pageIndex] = (
        pageIndex: batch.pageIndex,
        width: batch.width,
        height: batch.height,
        words: words,
      );
      changed++;
    }
    return changed;
  }

  @override
  Future<int> removeOcr(DocumentHandle document) async {
    _document(document);
    _ocrEpochs.update(document.id, (epoch) => epoch + 1, ifAbsent: () => 1);
    return _ocr.remove(document.id)?.length ?? 0;
  }

  @override
  Future<PageDetails> pageDetails(DocumentHandle document, int index) async {
    final page = _page(document, index);
    final rotated = page.rotation == 90 || page.rotation == 270;
    return PageDetails(
      pageIndex: index,
      cropBox: PdfRect(
        page.cropOrigin.x,
        page.cropOrigin.y,
        page.cropOrigin.x + (rotated ? page.height : page.width),
        page.cropOrigin.y + (rotated ? page.width : page.height),
      ),
      rotation: page.rotation,
    );
  }

  @override
  Future<List<OutlineNode>> outline(DocumentHandle document) async {
    final source = _document(document).outline;
    final pending = _pendingOutlines[document.id];
    return pending == null ? source : resolveOutline(source, pending);
  }

  @override
  Future<List<PageLink>> pageLinks(DocumentHandle document, int index) async =>
      _page(document, index).links;

  /// Annotations change in memory, per open document, as the PDFium engine
  /// changes them in its editing instance; nothing is checked beyond ids.
  @override
  Future<List<Annotation>> annotations(
    DocumentHandle document,
    int index,
  ) async => List.unmodifiable(_annotationsOf(document, index));

  List<Annotation> _annotationsOf(DocumentHandle document, int index) {
    final page = _page(document, index);
    return (_edited[document.id] ??= {})[index] ??= [...page.annotations];
  }

  final _fonts = <String, FontMetrics>{};

  @override
  Future<void> addFont(String family, Uint8List bytes) async {
    try {
      _fonts[family] = FontMetrics.parse(Uint8List.fromList(bytes));
    } on FormatException catch (error) {
      throw PdfEngineException(EngineErrorKind.unsupportedEdit, error.message);
    }
  }

  void _checkTextBox(Annotation annotation, [Annotation? before]) {
    if (annotation is TextBoxAnnotation &&
        !(before is TextBoxAnnotation && annotation.sameAppearance(before)) &&
        !annotation.fontOrder.any(_fonts.containsKey)) {
      throw const PdfEngineException(
        EngineErrorKind.unsupportedEdit,
        'No registered font for text box',
      );
    }
  }

  @override
  Future<void> addAnnotations(
    DocumentHandle document,
    List<Annotation> annotations,
  ) async {
    for (final annotation in annotations) {
      _checkTextBox(annotation);
      final list = _annotationsOf(document, annotation.pageIndex);
      if (list.any((a) => a.id == annotation.id)) {
        throw PdfEngineException(
          EngineErrorKind.unsupportedEdit,
          'Already on page ${annotation.pageIndex}: ${annotation.id}',
        );
      }
      list.add(annotation);
    }
  }

  @override
  Future<DocumentInfo> insertPages(
    DocumentHandle document,
    int index,
    List<NotePage> pages,
  ) async => _changePages(document, InsertPagesEdit(index, pages));

  @override
  Future<DocumentInfo> deletePages(
    DocumentHandle document,
    int index,
    int count,
  ) async => _changePages(document, DeletePagesEdit(index, count));

  @override
  Future<DocumentInfo> removeOriginalPages(
    DocumentHandle document,
    Iterable<int> indexes,
    String copyPath,
  ) async {
    final before = _document(document);
    final annotations = {
      for (final entry
          in (_edited[document.id] ?? const <int, List<Annotation>>{}).entries)
        entry.key: [...entry.value],
    };
    final bases = {...?_noteBases[document.id]};
    final pending = _pendingOutlines[document.id];
    final copy = FakeDocument(
      pages: before.pages,
      outline: pending == null
          ? before.outline
          : resolveOutline(before.outline, pending),
      password: before.password,
      metadata: before.metadata,
      signatureCount: before.signatureCount,
    );
    final edit = RemoveOriginalPagesEdit(indexes, copyPath);
    PageSplice(edit, before.pages.length);
    await writePageCopy?.call(copyPath);
    final ocrCopy = (
      {...?_ocr[document.id]},
      {...?_replaced[document.id]},
      edit.indexes,
      _ocrEpochs[document.id] ?? 0,
    );
    final info = _changePages(document, edit);
    _ocrCopies[copyPath] = ocrCopy;
    _pageCopies[copyPath] = (copy, annotations, bases);
    _pendingOutlines.remove(document.id);
    return info;
  }

  @override
  Future<DocumentInfo> restoreOriginalPages(
    DocumentHandle document,
    String copyPath,
  ) async {
    final current = _document(document);
    final copy = _pageCopies[copyPath];
    if (copy == null || current.password != copy.$1.password) {
      throw const PdfEngineException(
        EngineErrorKind.documentError,
        'Invalid undo copy',
      );
    }
    final (restored, annotations, bases) = copy;
    if (_ocrCopies[copyPath] case (
      final words,
      final replaced,
      final removed,
      final epoch,
    )) {
      final layer = _ocr[document.id] ?? {};
      final cleared = (_ocrEpochs[document.id] ?? 0) > epoch;
      final suppressed = _replaced[document.id] ?? {};
      final mapped = <int, OcrPage>{};
      final mappedReplaced = <int>{};
      var source = 0;
      for (var i = 0; i < restored.pages.length; i++) {
        if (current.pages.length != restored.pages.length &&
            removed.contains(i)) {
          if (words[i] case final batch? when !cleared) mapped[i] = batch;
          if (replaced.contains(i)) mappedReplaced.add(i);
        } else {
          if (layer[source] case final batch?) mapped[i] = batch;
          if (suppressed.contains(source)) mappedReplaced.add(i);
          source++;
        }
      }
      _ocr[document.id] = mapped;
      _replaced[document.id] = mappedReplaced;
    }
    _open[document.id] = restored;
    _edited[document.id] = {
      for (final entry in annotations.entries) entry.key: [...entry.value],
    };
    _noteBases[document.id] = {...bases};
    _pendingOutlines.remove(document.id);
    return _info(restored);
  }

  @override
  Future<DocumentInfo> rotatePages(
    DocumentHandle document,
    Map<int, int> rotations,
  ) async {
    final before = _document(document);
    validatePageRotations(rotations, before.pages.length);
    final after = FakeDocument(
      pages: [
        for (final (i, page) in before.pages.indexed)
          page._turned(rotations[i] ?? page.rotation),
      ],
      password: before.password,
      outline: before.outline,
      metadata: before.metadata,
      signatureCount: before.signatureCount,
    );
    _open[document.id] = after;
    return _info(after);
  }

  DocumentInfo _changePages(DocumentHandle handle, PageEdit edit) {
    final before = _document(handle);
    final splice = PageSplice(edit, before.pages.length);
    if (splice.added == 0 && splice.removed == 0) return _info(before);
    final labels = before.pages.map((page) => page.label);
    final labelled = labels.any((label) => label != null);
    if (labelled && before.password != null) {
      throw const PdfEngineException(
        EngineErrorKind.unsupportedEdit,
        'Encrypted page labels',
      );
    }
    final bases = _noteBases[handle.id] ?? const <int, String>{};
    final shiftedBases = <int, String>{};
    for (final entry in bases.entries) {
      final index = splice.move(entry.key);
      if (index != null) shiftedBases[index] = entry.value;
    }

    LinkTarget? moveTarget(LinkTarget? target) {
      if (target is! GoToTarget) return target;
      final moved = splice.destination(target.destination);
      return moved == null ? null : GoToTarget(moved);
    }

    OutlineNode moveNode(OutlineNode node) => OutlineNode(
      title: node.title,
      target: moveTarget(node.target),
      children: node.children.map(moveNode).toList(),
    );

    final annotations = <int, List<Annotation>>{};
    final pages = <FakePage>[];
    for (final (i, page) in before.pages.indexed) {
      final shifted = splice.move(i);
      if (shifted == null) continue;
      pages.add(
        FakePage(
          width: page.width,
          height: page.height,
          rotation: page.rotation,
          cropOrigin: page.cropOrigin,
          text: page.text,
          invisibleText: page.invisibleText,
          textInForm: page.textInForm,
          charBoxes: page.charBoxes,
          label: page.label,
          links: [
            for (final link in page.links)
              if (moveTarget(link.target) case final target?)
                PageLink(link.rect, target),
          ],
        ),
      );
      final current = _edited[handle.id]?[i] ?? page.annotations;
      if (current.isNotEmpty) {
        annotations[shifted] = [
          for (final annotation in current)
            i == shifted ? annotation : _moveAnnotation(annotation, shifted),
        ];
      }
    }
    if (edit case InsertPagesEdit(:final index, pages: final notes)) {
      final base = index == 0
          ? ''
          : bases[index - 1] ?? before.pages[index - 1].label ?? '';
      final names = labelled ? noteLabels(labels, base, notes.length) : null;
      pages.insertAll(index, [
        for (final (i, note) in notes.indexed)
          FakePage(width: note.width, height: note.height, label: names?[i]),
      ]);
      if (labelled) {
        for (var i = 0; i < notes.length; i++) {
          shiftedBases[index + i] = base;
        }
      }
    }
    final after = FakeDocument(
      pages: pages,
      password: before.password,
      metadata: before.metadata,
      outline: edit is RemoveOriginalPagesEdit
          ? resolveOutline(
              before.outline.map(moveNode).toList(),
              removeOutlinePages(
                before.outline,
                _pendingOutlines[handle.id],
                before.pages.length,
                splice,
              ),
            )
          : before.outline.map(moveNode).toList(),
      signatureCount: before.signatureCount,
    );
    _ocr[handle.id] = {
      for (final entry in (_ocr[handle.id] ?? <int, OcrPage>{}).entries)
        ?splice.move(entry.key): entry.value,
    };
    _replaced[handle.id] = {
      for (final index in _replaced[handle.id] ?? <int>{}) ?splice.move(index),
    };
    final info = _info(after);
    _open[handle.id] = after;
    _edited[handle.id] = annotations;
    _noteBases[handle.id] = shiftedBases;
    if (_pendingOutlines[handle.id] case final pending?
        when edit is! RemoveOriginalPagesEdit) {
      _pendingOutlines[handle.id] = pending.map(splice.outlineEntry).toList();
    }
    return info;
  }

  Annotation _moveAnnotation(Annotation annotation, int page) {
    final id = annotation.id.replaceFirst(
      RegExp('^page${annotation.pageIndex}-annot'),
      'page$page-annot',
    );
    // The journal decoder maps foreign subtypes to OtherAnnotation. Keep
    // the concrete objects supplied by tests when moving them.
    return switch (annotation) {
      TextMarkup() || InkAnnotation() => AnnotationJson.decode(
        AnnotationJson.encode(annotation)
          ..['page'] = page
          ..['id'] = id,
      ),
      TextNote() => TextNote.fromRect(
        id: id,
        pageIndex: page,
        rect: annotation.rect,
        color: annotation.color,
        opacity: annotation.opacity,
        author: annotation.author,
        contents: annotation.contents,
        modified: annotation.modified,
        flags: annotation.flags,
        byDoxa: annotation.byDoxa,
      ),
      ShapeAnnotation a => ShapeAnnotation(
        id: id,
        pageIndex: page,
        rect: annotation.rect,
        kind: a.kind,
        width: a.width,
        fill: a.fill,
        lineStyle: a.lineStyle,
        color: annotation.color,
        opacity: annotation.opacity,
        author: annotation.author,
        contents: annotation.contents,
        modified: annotation.modified,
        flags: annotation.flags,
        byDoxa: annotation.byDoxa,
      ),
      StampAnnotation a => StampAnnotation(
        id: id,
        pageIndex: page,
        rect: annotation.rect,
        symbol: a.symbol,
        text: a.text,
        rotation: a.rotation,
        color: annotation.color,
        opacity: annotation.opacity,
        author: annotation.author,
        contents: annotation.contents,
        modified: annotation.modified,
        flags: annotation.flags,
        byDoxa: annotation.byDoxa,
      ),
      TextBoxAnnotation a => TextBoxAnnotation(
        id: id,
        pageIndex: page,
        rect: annotation.rect,
        text: a.text,
        fontFamily: a.fontFamily,
        fontSize: a.fontSize,
        backgroundColor: a.backgroundColor,
        boxWidth: a.boxWidth,
        rotation: a.rotation,
        fallbackFonts: a.fallbackFonts,
        color: annotation.color,
        opacity: annotation.opacity,
        author: annotation.author,
        modified: annotation.modified,
        flags: annotation.flags,
        byDoxa: annotation.byDoxa,
      ),
      OtherAnnotation a => OtherAnnotation(
        id: id,
        pageIndex: page,
        rect: annotation.rect,
        subtype: a.subtype,
        color: annotation.color,
        opacity: annotation.opacity,
        author: annotation.author,
        contents: annotation.contents,
        modified: annotation.modified,
        flags: annotation.flags,
        byDoxa: annotation.byDoxa,
      ),
    };
  }

  final _pendingOutlines = <int, List<OutlineEntry>>{};

  @override
  Future<void> setOutline(
    DocumentHandle document,
    List<OutlineEntry>? entries,
  ) async {
    _document(document);
    setOutlineLog.add((document.id, entries));
    if (entries == null) {
      _pendingOutlines.remove(document.id);
    } else {
      _pendingOutlines[document.id] = entries;
    }
  }

  final printCalls =
      <({DocumentHandle document, String path, bool annotations})>[];

  @override
  Future<SaveResult> writePrintCopy(
    DocumentHandle document,
    String path, {
    required bool annotations,
  }) async {
    printCalls.add((document: document, path: path, annotations: annotations));
    return saveResult;
  }

  @override
  Future<SaveResult> save(DocumentHandle document, String path) async {
    _document(document);
    saveLog.add((document.id, path));
    if (saveFile case final write?) return write(document, path);
    return saveResult;
  }

  @override
  Future<int> signatureCount(DocumentHandle document) async =>
      _document(document).signatureCount;

  @override
  Future<Annotation> updateAnnotation(
    DocumentHandle document,
    Annotation annotation,
  ) async {
    final list = _annotationsOf(document, annotation.pageIndex);
    final index = list.indexWhere((a) => a.id == annotation.id);
    if (index < 0) {
      throw PdfEngineException(
        EngineErrorKind.unknownAnnotation,
        'Not on page ${annotation.pageIndex}: ${annotation.id}',
      );
    }
    _checkTextBox(annotation, list[index]);
    return list[index] = annotation;
  }

  @override
  Future<void> reorderAnnotations(
    DocumentHandle document,
    int pageIndex,
    List<String> ids,
  ) async {
    final list = _annotationsOf(document, pageIndex);
    final owned = {
      for (final a in list)
        if (a.byDoxa) a.id: a,
    };
    if (ids.length != owned.length ||
        ids.toSet().length != ids.length ||
        !ids.every(owned.containsKey)) {
      throw const PdfEngineException(
        EngineErrorKind.unsupportedEdit,
        'Expected every Doxa annotation id on the page exactly once',
      );
    }
    list
      ..removeWhere((a) => a.byDoxa)
      ..addAll(ids.map((id) => owned[id]!));
  }

  @override
  Future<void> deleteAnnotations(
    DocumentHandle document,
    int pageIndex,
    List<String> ids,
  ) async {
    final list = _annotationsOf(document, pageIndex);
    for (final id in ids) {
      if (!list.any((a) => a.id == id)) {
        throw PdfEngineException(
          EngineErrorKind.unknownAnnotation,
          'Not on page $pageIndex: $id',
        );
      }
    }
    list.removeWhere((a) => ids.contains(a.id));
  }

  @override
  Future<PageText> pageText(DocumentHandle document, int index) async {
    final page = _page(document, index);
    final batch = _ocr[document.id]?[index];
    if (batch == null) {
      return _text(
        index,
        (_replaced[document.id]?.contains(index) ?? false)
            ? const FakePage()
            : page,
      );
    }
    final transform = (await pageDetails(document, index)).transform();
    final (w, h) = transform.viewSize;
    final text = StringBuffer();
    final boxes = <PdfRect?>[];
    for (final word in batch.words) {
      if (boxes.isNotEmpty) {
        text.write(' ');
        boxes.add(null);
      }
      text.write(word.text);
      final a = transform.toUser(
        word.left * w / batch.width,
        word.top * h / batch.height,
      );
      final b = transform.toUser(
        (word.left + word.width) * w / batch.width,
        (word.top + word.height) * h / batch.height,
      );
      boxes.addAll(
        List.filled(word.text.length, PdfRect(a.x, a.y, b.x, b.y).normalized()),
      );
    }
    return _text(index, FakePage(text: text.toString(), charBoxes: boxes));
  }

  @override
  Future<RenderResult> render(
    RenderRequest request, {
    CancelToken? cancel,
  }) async {
    final before = _document(request.document);
    _page(request.document, request.pageIndex);
    await Future<void>.delayed(renderDelay);
    if (!_open.containsKey(request.document.id)) {
      return const RenderSkipped(SkipReason.closed);
    }
    if (cancel?.isCancelled ?? false) {
      return const RenderSkipped(SkipReason.cancelled);
    }
    if (!identical(before, _open[request.document.id]) ||
        (!request.priority.keptWhenStale &&
            request.generation < (_generations[request.document.id] ?? 0))) {
      return const RenderSkipped(SkipReason.stale);
    }
    renderLog.add(request);
    final grey = 255 - (request.pageIndex * 37) % 128;
    final pixels = Uint8List(request.width * request.height * 4);
    for (var i = 0; i < pixels.length; i += 4) {
      pixels
        ..[i] = grey
        ..[i + 1] = grey
        ..[i + 2] = grey
        ..[i + 3] = 255;
    }
    return RenderedBitmap(request.width, request.height, pixels);
  }

  @override
  void setGeneration(DocumentHandle document, int generation) {
    final current = _generations[document.id] ?? 0;
    if (generation > current) _generations[document.id] = generation;
  }

  @override
  Stream<SearchHit> search(DocumentHandle document, SearchQuery query) async* {
    final before = _document(document);
    final matcher = TextMatcher(query);
    if (matcher.isEmpty) return;
    for (var i = 0; i < before.pages.length; i++) {
      await Future<void>.delayed(Duration.zero);
      if (!_open.containsKey(document.id)) return;
      if (!identical(before, _open[document.id])) {
        throw const PdfEngineException(
          EngineErrorKind.invalidPage,
          'Document pages changed',
        );
      }
      yield* Stream.fromIterable(matcher.findAll(await pageText(document, i)));
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _open.clear();
    _pageCopies.clear();
    _ocr.clear();
    _replaced.clear();
    _ocrCopies.clear();
    _ocrEpochs.clear();
    _pendingOutlines.clear();
  }

  static PageText _text(int index, FakePage page) {
    final units = page.text.length;
    final boxes = Float64List(units * 4);
    if (page.charBoxes case final given?) {
      if (given.length != units) {
        throw ArgumentError('One box per char of the page text');
      }
      for (final (i, box) in given.indexed) {
        if (box == null) continue;
        boxes
          ..[i * 4] = box.left
          ..[i * 4 + 1] = box.bottom
          ..[i * 4 + 2] = box.right
          ..[i * 4 + 3] = box.top;
      }
      return PageText(
        pageIndex: index,
        text: page.text,
        charIndexOfUnit: Int32List.fromList(List.generate(units, (i) => i)),
        charBoxes: boxes,
      );
    }
    for (var i = 0; i < units; i++) {
      boxes
        ..[i * 4] = 72 + i * 10
        ..[i * 4 + 1] = 700
        ..[i * 4 + 2] = 82 + i * 10
        ..[i * 4 + 3] = 712;
    }
    return PageText(
      pageIndex: index,
      text: page.text,
      charIndexOfUnit: Int32List.fromList(List.generate(units, (i) => i)),
      charBoxes: boxes,
    );
  }

  FakeDocument _document(DocumentHandle handle) {
    _checkAlive();
    final document = _open[handle.id];
    if (document == null) {
      throw PdfEngineException(
        EngineErrorKind.unknownDocument,
        'Not open: ${handle.id}',
      );
    }
    return document;
  }

  FakePage _page(DocumentHandle handle, int index) {
    final pages = _document(handle).pages;
    if (index < 0 || index >= pages.length) {
      throw PdfEngineException(
        EngineErrorKind.invalidPage,
        'Page $index is outside 0..${pages.length - 1}',
      );
    }
    return pages[index];
  }

  void _checkAlive() {
    if (_disposed) {
      throw const PdfEngineException(EngineErrorKind.stopped, 'Disposed');
    }
  }
}
