// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:ffi/ffi.dart';
import 'package:pdfium_ffi/pdfium_ffi.dart';

import '../api/types.dart';
import 'annotation_reader.dart';
import 'annotation_writer.dart';
import 'backend.dart';
import 'document_saver.dart';
import 'ocr_page_copy.dart';
import 'ocr_text.dart';
import 'outline_writer.dart';
import 'page_edit.dart';
import 'page_labels.dart';
import 'pdf_objects.dart';
import 'print_copy.dart';
import 'protocol.dart';

typedef _DocPtr = Pointer<fpdf_document_t__>;
typedef _Instance = ({_DocPtr doc, _Buffer? buffer});
typedef _PagePtr = Pointer<fpdf_page_t__>;

/// [EngineBackend] on PDFium. Must only be used from the isolate that
/// created it, because PDFium is not thread-safe.
///
/// Each document has two PDFium instances (ADR-0005): a read-only *render
/// instance*, used for rendering (with `FPDF_ANNOT`), text and navigation,
/// and an *editing instance*, loaded on demand, which is never rendered with
/// `FPDF_ANNOT` and is the only one ever saved (ADR-0008).
final class PdfiumBackend implements EngineBackend {
  PdfiumBackend(this._pdf) : _annotations = AnnotationReader(_pdf) {
    _writer = AnnotationWriter(_pdf, _annotations)
      ..onAreaAppearance = (doc) {
        for (final document in _docs.values) {
          if (document.edit?.doc == doc) document.areaWritten = true;
        }
      };
    saver = DocumentSaver(_pdf, _annotations);
    final config = calloc<FPDF_LIBRARY_CONFIG_>()..ref.version = 2;
    _pdf.FPDF_InitLibraryWithConfig(config);
    calloc.free(config);
  }

  /// Pages kept loaded per document.
  static const pageCacheSize = 8;

  /// Text layers kept per document.
  static const textCacheSize = 16;

  /// Guards against hostile outlines and link lists.
  static const maxOutlineNodes = 20000;
  static const maxOutlineDepth = 64;
  static const maxLinksPerPage = 10000;

  final PdfiumBindings _pdf;
  final AnnotationReader _annotations;
  late final AnnotationWriter _writer;
  late final _ocr = OcrText(_pdf);

  /// Saves editing instances; tests set its `fault`.
  late final DocumentSaver saver;
  final _docs = <int, _Document>{};
  var _disposed = false;

  @override
  OpenResult open(int documentId, DocumentSource source, String? password) {
    final loaded = _load(source, password);
    if (loaded case (:final doc, :final buffer)) {
      final document = _Document(doc, buffer, source, password);
      _docs[documentId] = document;
      try {
        return DocumentOpened(DocumentHandle(documentId), _info(doc));
      } catch (_) {
        close(documentId);
        rethrow;
      }
    }
    return _openFailure(password);
  }

  /// Loads one PDFium instance, or returns null (see `FPDF_GetLastError`).
  ({_DocPtr doc, _Buffer? buffer})? _load(
    DocumentSource source,
    String? password,
  ) {
    final pass = password?.toNativeUtf8().cast<Char>() ?? nullptr.cast<Char>();
    try {
      switch (source) {
        case FileSource(:final path):
          final nativePath = path.toNativeUtf8().cast<Char>();
          final doc = _pdf.FPDF_LoadDocument(nativePath, pass);
          calloc.free(nativePath);
          return doc == nullptr ? null : (doc: doc, buffer: null);
        case MemorySource(:final bytes):
          final buffer = _Buffer.copy(bytes);
          final doc = _pdf.FPDF_LoadMemDocument64(
            buffer.pointer.cast(),
            buffer.length,
            pass,
          );
          if (doc == nullptr) {
            buffer.free();
            return null;
          }
          return (doc: doc, buffer: buffer);
      }
    } finally {
      if (pass != nullptr) calloc.free(pass);
    }
  }

  OpenResult _openFailure(String? password) =>
      switch (_pdf.FPDF_GetLastError()) {
        FPDF_ERR_PASSWORD =>
          password == null ? const PasswordRequired() : const WrongPassword(),
        FPDF_ERR_FILE => const OpenFailed(OpenFailure.file),
        FPDF_ERR_FORMAT => const OpenFailed(OpenFailure.format),
        FPDF_ERR_SECURITY => const OpenFailed(OpenFailure.security),
        final code => OpenFailed(OpenFailure.unknown, 'PDFium error $code'),
      };

  DocumentInfo _info(
    _DocPtr doc, {
    List<String?>? pageLabels,
    Float64List? pageSizes,
  }) {
    final count = _pdf.FPDF_GetPageCount(doc);
    final sizes = pageSizes ?? Float64List(count * 2);
    final labels = List<String?>.filled(count, null);
    final size = calloc<FS_SIZEF_>();
    try {
      for (var i = 0; i < count; i++) {
        if (_pdf.FPDF_GetPageSizeByIndexF(doc, i, size) != 0) {
          sizes[i * 2] = size.ref.width;
          sizes[i * 2 + 1] = size.ref.height;
        } else {
          // A damaged page tree entry: show a placeholder of Letter size.
          sizes[i * 2] = 612;
          sizes[i * 2 + 1] = 792;
        }
        labels[i] = pageLabels == null ? _pageLabel(doc, i) : pageLabels[i];
      }
    } finally {
      calloc.free(size);
    }
    String? meta(String tag) {
      final nativeTag = tag.toNativeUtf8().cast<Char>();
      try {
        final value = _utf16(
          (b, l) => _pdf.FPDF_GetMetaText(doc, nativeTag, b, l),
        );
        return value == null || value.isEmpty ? null : value;
      } finally {
        calloc.free(nativeTag);
      }
    }

    return DocumentInfo(
      pageSizes: sizes,
      pageLabels: labels,
      metadata: DocumentMetadata(
        title: meta('Title'),
        author: meta('Author'),
        subject: meta('Subject'),
        keywords: meta('Keywords'),
        creator: meta('Creator'),
        producer: meta('Producer'),
        creationDate: meta('CreationDate'),
        modificationDate: meta('ModDate'),
      ),
    );
  }

  String? _pageLabel(_DocPtr doc, int index) {
    final label = _utf16((b, l) => _pdf.FPDF_GetPageLabel(doc, index, b, l));
    return label == null || label.isEmpty ? null : label;
  }

  @override
  bool isOpen(int documentId) => _docs.containsKey(documentId);

  @override
  int pageCount(int documentId) =>
      _pdf.FPDF_GetPageCount(_document(documentId).render);

  @override
  void close(int documentId) {
    final document = _docs.remove(documentId);
    if (document == null) return;
    for (final page in document.pages.values) {
      _pdf.FPDF_ClosePage(page);
    }
    document.pages.clear();
    _pdf.FPDF_CloseDocument(document.render);
    final edit = document.edit;
    if (edit != null) _pdf.FPDF_CloseDocument(edit.doc);
    // PDFium reads memory documents lazily: free the copies last.
    document.buffer?.free();
    edit?.buffer?.free();
  }

  /// The editing instance of [documentId], loaded on first use. Annotation
  /// editing and saving (M2, ADR-0008) go through it, never through the
  /// render instance.
  Pointer<fpdf_document_t__> editInstance(int documentId) {
    final document = _document(documentId);
    final existing = document.edit;
    if (existing != null) return existing.doc;
    final loaded = _load(document.source, document.password);
    if (loaded == null) {
      throw PdfEngineException(
        EngineErrorKind.documentError,
        'Cannot open the editing instance (PDFium error '
        '${_pdf.FPDF_GetLastError()})',
      );
    }
    document.edit = loaded;
    return loaded.doc;
  }

  /// The render instance of [documentId]; for tests.
  Pointer<fpdf_document_t__> renderInstance(int documentId) =>
      _document(documentId).render;

  @override
  PageDetails pageDetails(int documentId, int pageIndex) {
    final page = _page(documentId, pageIndex);
    final box = calloc<FS_RECTF_>();
    try {
      if (_pdf.FPDF_GetPageBoundingBox(page, box) == 0) {
        throw PdfEngineException(
          EngineErrorKind.documentError,
          'No page box on page $pageIndex',
        );
      }
      final rotation = _pdf.FPDFPage_GetRotation(page);
      return PageDetails(
        pageIndex: pageIndex,
        cropBox: PdfRect(
          box.ref.left,
          box.ref.bottom,
          box.ref.right,
          box.ref.top,
        ).normalized(),
        rotation: rotation >= 0 && rotation <= 3 ? rotation * 90 : 0,
      );
    } finally {
      calloc.free(box);
    }
  }

  @override
  List<OutlineNode> outline(int documentId) {
    final document = _document(documentId);
    final source = _readOutline(document.edit?.doc ?? document.render);
    final pending = document.pendingOutline;
    return pending == null ? source : resolveOutline(source, pending);
  }

  List<OutlineNode> _readOutline(_DocPtr doc) {
    final budget = _Budget(maxOutlineNodes);
    return _outlineChildren(doc, nullptr, 0, <int>{}, budget);
  }

  List<OutlineNode> _outlineChildren(
    _DocPtr doc,
    Pointer<fpdf_bookmark_t__> parent,
    int depth,
    Set<int> seen,
    _Budget budget,
  ) {
    final nodes = <OutlineNode>[];
    var child = _pdf.FPDFBookmark_GetFirstChild(doc, parent);
    while (child != nullptr && budget.take()) {
      // A hostile outline can loop back on itself.
      if (!seen.add(child.address)) break;
      final bookmark = child;
      final title =
          _utf16((b, l) => _pdf.FPDFBookmark_GetTitle(bookmark, b, l)) ?? '';
      nodes.add(
        OutlineNode(
          title: title,
          target: _bookmarkTarget(doc, bookmark),
          children: depth + 1 < maxOutlineDepth
              ? _outlineChildren(doc, bookmark, depth + 1, seen, budget)
              : const [],
        ),
      );
      child = _pdf.FPDFBookmark_GetNextSibling(doc, bookmark);
    }
    return nodes;
  }

  LinkTarget? _bookmarkTarget(_DocPtr doc, Pointer<fpdf_bookmark_t__> mark) {
    final action = _pdf.FPDFBookmark_GetAction(mark);
    if (action != nullptr) return _actionTarget(doc, action);
    final dest = _pdf.FPDFBookmark_GetDest(doc, mark);
    return dest == nullptr ? null : _goTo(doc, dest);
  }

  LinkTarget? _actionTarget(_DocPtr doc, Pointer<fpdf_action_t__> action) {
    final type = _pdf.FPDFAction_GetType(action);
    switch (type) {
      case PDFACTION_GOTO:
        final dest = _pdf.FPDFAction_GetDest(doc, action);
        return dest == nullptr ? null : _goTo(doc, dest);
      case PDFACTION_URI:
        final length = _pdf.FPDFAction_GetURIPath(doc, action, nullptr, 0);
        if (length <= 1) return null;
        final buffer = calloc<Uint8>(length);
        try {
          _pdf.FPDFAction_GetURIPath(doc, action, buffer.cast(), length);
          final bytes = buffer.asTypedList(length - 1);
          return UriTarget(utf8.decode(bytes, allowMalformed: true));
        } finally {
          calloc.free(buffer);
        }
      default:
        return UnsupportedTarget(type);
    }
  }

  GoToTarget? _goTo(_DocPtr doc, Pointer<fpdf_dest_t__> dest) {
    final pageIndex = _pdf.FPDFDest_GetDestPageIndex(doc, dest);
    if (pageIndex < 0 || pageIndex >= _pdf.FPDF_GetPageCount(doc)) return null;
    final flags = calloc<Int>(3);
    final values = calloc<Float>(3);
    try {
      final ok = _pdf.FPDFDest_GetLocationInPage(
        dest,
        flags,
        flags + 1,
        flags + 2,
        values,
        values + 1,
        values + 2,
      );
      double? value(int i) =>
          ok != 0 && flags[i] != 0 && values[i].isFinite ? values[i] : null;
      final zoom = value(2);
      return GoToTarget(
        PdfDestination(
          pageIndex,
          x: value(0),
          y: value(1),
          zoom: zoom != null && zoom > 0 ? zoom : null,
        ),
      );
    } finally {
      calloc
        ..free(flags)
        ..free(values);
    }
  }

  @override
  List<PageLink> pageLinks(int documentId, int pageIndex) {
    final doc = _document(documentId).render;
    final page = _page(documentId, pageIndex);
    final start = calloc<Int>();
    final link = calloc<Pointer<fpdf_link_t__>>();
    final rect = calloc<FS_RECTF_>();
    final links = <PageLink>[];
    try {
      while (links.length < maxLinksPerPage &&
          _pdf.FPDFLink_Enumerate(page, start, link) != 0) {
        final annot = link.value;
        if (_pdf.FPDFLink_GetAnnotRect(annot, rect) == 0) continue;
        // Check the action first: FPDFLink_GetDest also resolves the /D of
        // a GoToR action, which points into another file.
        final action = _pdf.FPDFLink_GetAction(annot);
        LinkTarget? target;
        if (action != nullptr) {
          target = _actionTarget(doc, action);
        } else {
          final dest = _pdf.FPDFLink_GetDest(doc, annot);
          if (dest != nullptr) target = _goTo(doc, dest);
        }
        if (target == null) continue;
        links.add(
          PageLink(
            PdfRect(
              rect.ref.left,
              rect.ref.bottom,
              rect.ref.right,
              rect.ref.top,
            ).normalized(),
            target,
          ),
        );
      }
    } finally {
      calloc
        ..free(start)
        ..free(link)
        ..free(rect);
    }
    return links;
  }

  @override
  List<Annotation> annotations(int documentId, int pageIndex) {
    // Checks the page index against the render instance, which has the
    // same pages.
    _page(documentId, pageIndex);
    return _annotations.read(editInstance(documentId), pageIndex);
  }

  @override
  Annotation? edit(int documentId, AnnotationEdit edit) {
    final doc = editInstance(documentId);
    _document(documentId).changedPages.addAll(switch (edit) {
      AddAnnotationsEdit(:final annotations) => [
        for (final a in annotations) a.pageIndex,
      ],
      UpdateAnnotationEdit(:final annotation) => [annotation.pageIndex],
      DeleteAnnotationsEdit(:final pageIndex) => [pageIndex],
      ReorderAnnotationsEdit(:final pageIndex) => [pageIndex],
    });
    if (edit is! AddAnnotationsEdit) {
      _document(documentId).removedSinceLoad = true;
    }
    switch (edit) {
      case AddAnnotationsEdit(:final annotations):
        // Only Doxa's own are added, and Flutter draws those.
        _writer.add(doc, annotations);
        return null;
      case UpdateAnnotationEdit(:final annotation):
        final before = _foreign(doc, annotation.pageIndex, [annotation.id]);
        final after = _writer.update(doc, annotation);
        if (before.isNotEmpty) {
          _mirror(documentId, annotation.pageIndex, (render) {
            _writer.mirrorUpdate(render, before.single, after);
          });
        }
        return after;
      case ReorderAnnotationsEdit(:final pageIndex, :final ids):
        _writer.reorder(doc, pageIndex, ids);
        return null;
      case DeleteAnnotationsEdit(:final pageIndex, :final ids):
        final deleted = _foreign(doc, pageIndex, ids);
        _writer.delete(doc, pageIndex, ids);
        if (deleted.isNotEmpty) {
          _mirror(documentId, pageIndex, (render) {
            _writer.mirrorDelete(render, pageIndex, deleted);
          });
        }
        return null;
    }
  }

  /// The annotations of other apps among [ids] on [pageIndex] of [doc].
  List<Annotation> _foreign(_DocPtr doc, int pageIndex, List<String> ids) => [
    for (final a in _annotations.read(doc, pageIndex))
      if (!a.byDoxa && ids.contains(a.id)) a,
  ];

  /// Changes another app's annotations in the render instance as they
  /// changed in the editing instance, since tiles draw them (ADR-0005).
  /// The page is closed first, so its next render loads it again and
  /// PDFium rebuilds appearances it removed. An annotation the render
  /// instance does not hold any more stays as it was until the next save
  /// reopens the instance.
  void _mirror(int documentId, int pageIndex, void Function(_DocPtr) change) {
    final document = _document(documentId);
    final cached = document.pages.remove(pageIndex);
    if (cached != null) _pdf.FPDF_ClosePage(cached);
    try {
      change(document.render);
    } on PdfEngineException {
      // The edit itself succeeded; tiles show the old state until the
      // next save reopens the render instance.
    }
  }

  /// Hides Doxa's own annotations of a render-instance page, in memory
  /// only (ADR-0005 §3): Flutter draws them, and the render instance is
  /// never saved.
  void _hideDoxa(_PagePtr page) {
    final count = _pdf.FPDFPage_GetAnnotCount(page);
    for (var i = 0; i < count; i++) {
      final annot = _pdf.FPDFPage_GetAnnot(page, i);
      if (annot == nullptr) continue;
      try {
        if (!_annotations.isDoxa(annot)) continue;
        final flags = _pdf.FPDFAnnot_GetFlags(annot);
        if (flags & FPDF_ANNOT_FLAG_HIDDEN == 0) {
          _pdf.FPDFAnnot_SetFlags(annot, flags | FPDF_ANNOT_FLAG_HIDDEN);
        }
      } finally {
        _pdf.FPDFPage_CloseAnnot(annot);
      }
    }
  }

  @override
  DocumentInfo changePages(int documentId, PageEdit edit) {
    final document = _document(documentId);
    if (edit case RestoreOriginalPagesEdit(:final copyPath)) {
      return _restorePages(document, copyPath);
    }
    if (edit is RotatePagesEdit) {
      return _rotatePages(documentId, document, edit.rotations);
    }
    final count = pageCount(documentId);
    final splice = PageSplice(edit, count);
    if (splice.added == 0 && splice.removed == 0) {
      return _info(
        document.render,
        pageLabels: document.labels?.map((p) => p.text).toList(),
      );
    }
    final snapshot = _snapshot(document);
    if (snapshot == null) _pageCopyFailed();
    final List<PageLabel>? before;
    List<PageLabel>? labels;
    try {
      before =
          document.labels ??
          readPageLabels(snapshot, [
            for (var i = 0; i < count; i++) _pageLabel(document.render, i),
          ]);
      labels = before == null ? null : [...before];
      if (labels != null) {
        if (splice.added > 0) {
          final previous = splice.index == 0 ? null : labels[splice.index - 1];
          final base = previous?.base ?? previous?.text ?? '';
          final names = noteLabels(
            labels.map((p) => p.text),
            base,
            splice.added,
          );
          labels.insertAll(
            splice.index,
            names.map((name) => noteLabel(name, base)),
          );
        } else {
          labels = [
            for (final (i, label) in labels.indexed)
              if (splice.move(i) != null) label,
          ];
        }
      }
    } on PdfStructureException catch (error) {
      throw PdfEngineException(EngineErrorKind.unsupportedEdit, error.message);
    }

    var pending = document.pendingOutline?.map(splice.outlineEntry).toList();
    final changedPages = [
      for (final page in document.changedPages) ?splice.move(page),
    ];
    final rotations = {
      for (final entry in document.rotations.entries)
        ?splice.move(entry.key): entry.value,
    };
    final ocrPages = [
      for (final page in document.ocrChangedPages) ?splice.move(page),
    ];
    final fontPage = document.ocrFontPage;
    final texts = <int, PageText>{};
    for (final entry in document.texts.entries) {
      final page = splice.move(entry.key);
      if (page == null) continue;
      final text = entry.value;
      texts[page] = page == entry.key
          ? text
          : PageText(
              pageIndex: page,
              text: text.text,
              charIndexOfUnit: text.charIndexOfUnit,
              charBoxes: text.charBoxes,
              charAngles: text.charAngles,
            );
    }
    // Stage both instances from the editing snapshot. The live render
    // instance may contain hidden flags and generated foreign appearances.
    final stagedEdit = _load(MemorySource(snapshot), document.password);
    if (stagedEdit == null) _pageCopyFailed();
    _Instance? stagedRender;
    var committed = false;
    try {
      if (edit case RemoveOriginalPagesEdit(:final copyPath)) {
        final source = stagedEdit.doc;
        if (_pdf.FPDF_GetSecurityHandlerRevision(source) < 0) {
          final original = _readOutline(source);
          if (original.isNotEmpty || document.pendingOutline != null) {
            pending = removeOutlinePages(
              original,
              document.pendingOutline,
              count,
              splice,
            );
          }
        }
        _writePageCopy(
          document,
          source,
          snapshot,
          before,
          copyPath,
          edit.indexes,
        );
      }
      stagedRender = _load(MemorySource(snapshot), document.password);
      if (stagedRender == null) _pageCopyFailed();
      final expected = count + splice.added - splice.removed;
      for (final candidate in [stagedEdit, stagedRender]) {
        applyPageEdit(_pdf, candidate.doc, edit);
        if (_pdf.FPDF_GetPageCount(candidate.doc) != expected) {
          _pageCopyFailed();
        }
      }
      final info = _info(
        stagedRender.doc,
        pageLabels: labels?.map((p) => p.text).toList(),
      );
      _replaceInstances(document, stagedEdit, stagedRender);
      document
        ..labels = labels
        ..pagesChanged = true
        ..removedSinceLoad = true
        ..pendingOutline = pending
        ..rotations = rotations
        ..ocrFontPage = fontPage == null ? null : splice.move(fontPage)
        ..ocrChangedPages.clear()
        ..ocrChangedPages.addAll(ocrPages)
        ..texts.clear()
        ..texts.addAll(texts)
        ..changedPages.clear()
        ..changedPages.addAll(changedPages);
      if (edit case RemoveOriginalPagesEdit(:final copyPath)) {
        document.ocrCopyStates[copyPath] = (
          revision: document.ocrRevision,
          removalEpoch: document.ocrRemovalEpoch,
        );
      }
      committed = true;
      return info;
    } finally {
      if (!committed) {
        _closeInstance(stagedEdit);
        if (stagedRender != null) _closeInstance(stagedRender);
      }
    }
  }

  DocumentInfo _rotatePages(
    int documentId,
    _Document document,
    Map<int, int> rotations,
  ) {
    final count = pageCount(documentId);
    validatePageRotations(rotations, count);
    final sizes = Float64List(count * 2);
    final info = _info(
      document.render,
      pageSizes: sizes,
      pageLabels: document.labels?.map((p) => p.text).toList(),
    );
    if (rotations.isEmpty) return info;

    final edit = editInstance(documentId);
    final pages = <({int index, _PagePtr render, _PagePtr edit})>[];
    _PagePtr load(_DocPtr doc, int index) {
      final page = _pdf.FPDF_LoadPage(doc, index);
      if (page == nullptr) {
        throw PdfEngineException(
          EngineErrorKind.documentError,
          'Cannot load page $index for rotation',
        );
      }
      return page;
    }

    try {
      for (final index in rotations.keys) {
        final render = load(document.render, index);
        try {
          pages.add((index: index, render: render, edit: load(edit, index)));
        } catch (_) {
          _pdf.FPDF_ClosePage(render);
          rethrow;
        }
      }
      // The native setter has no failure result for a loaded page and a
      // valid quarter turn. Finish all fallible page loads before setting
      // /Rotate on either document. This runs in one engine isolate job.
      for (final page in pages) {
        final rotation = rotations[page.index]!;
        _pdf.FPDFPage_SetRotation(page.edit, rotation ~/ 90);
        _pdf.FPDFPage_SetRotation(page.render, rotation ~/ 90);
        sizes[page.index * 2] = _pdf.FPDF_GetPageWidthF(page.render);
        sizes[page.index * 2 + 1] = _pdf.FPDF_GetPageHeightF(page.render);
        // A loaded page has its own size and display matrix. Reload it
        // on demand, hiding Doxa annotations through the normal path.
        final cached = document.pages.remove(page.index);
        if (cached != null) _pdf.FPDF_ClosePage(cached);
        document.texts.remove(page.index);
      }
      document.rotations.addAll(rotations);
      return info;
    } finally {
      for (final page in pages) {
        _pdf.FPDF_ClosePage(page.render);
        _pdf.FPDF_ClosePage(page.edit);
      }
    }
  }

  void _writePageCopy(
    _Document document,
    _DocPtr edit,
    Uint8List snapshot,
    List<PageLabel>? labels,
    String path,
    List<int> removedIndexes,
  ) {
    final target = File(path);
    for (final open in _docs.values) {
      final source = open.source;
      if (source is FileSource &&
          target.existsSync() &&
          FileSystemEntity.identicalSync(source.path, path)) {
        throw const PdfEngineException(
          EngineErrorKind.documentError,
          'Undo copy destination is an open document',
        );
      }
    }
    final pending = document.pendingOutline;
    final pendingLabels = document.pagesChanged ? labels : null;
    final areas = document.areaPages;
    _Instance? candidate;
    try {
      if (pending != null || pendingLabels != null || areas.isNotEmpty) {
        candidate = _loadWithNavigation(
          snapshot,
          pending,
          pendingLabels,
          areas,
        );
        if (candidate == null) {
          throw const PdfEngineException(
            EngineErrorKind.documentError,
            'Could not write navigation or appearances to the undo copy',
          );
        }
      }
      final saving = candidate?.doc ?? edit;
      final expected = _outlineDestinations(_readOutline(saving)).toList();
      final count = _pdf.FPDF_GetPageCount(edit);
      final result = saver.save(
        saving,
        path: path,
        password: document.password,
        changedPages: document.changedPages,
        expectedPageCount: count,
        expectedRotations: document.rotations,
        finishWrite: (file) => writeOcrCopyMapping(file, removedIndexes),
        verifyOutline: (copy) {
          final actual = _outlineDestinations(_readOutline(copy)).toList();
          return actual.length == expected.length &&
              actual.indexed.every((item) => expected[item.$1] == item.$2);
        },
        verifyLabels: (copy) {
          for (var i = 0; i < count; i++) {
            if (_pageLabel(copy, i) != labels?[i].text) return false;
          }
          return true;
        },
      );
      if (result case SaveFailed(:final reason, :final detail)) {
        throw PdfEngineException(
          reason == SaveFailure.noSpace
              ? EngineErrorKind.noSpace
              : EngineErrorKind.documentError,
          detail,
        );
      }
    } finally {
      if (candidate != null) _closeInstance(candidate);
    }
  }

  DocumentInfo _restorePages(_Document document, String path) {
    final Uint8List bytes;
    try {
      // Both instances own their bytes. The undo file can be dropped or
      // replaced by a later redo while the restored document stays open.
      bytes = File(path).readAsBytesSync();
    } on FileSystemException catch (error) {
      throw PdfEngineException(EngineErrorKind.documentError, error.message);
    }
    final source = MemorySource(bytes);
    final edit = _load(source, document.password);
    if (edit == null) _pageCopyFailed();
    _Instance? render;
    var committed = false;
    try {
      final copyState = document.ocrCopyStates[path];
      final removed = readOcrCopyMapping(bytes);
      final changed =
          removed == null || copyState?.revision == document.ocrRevision
          ? <int>{}
          : _restoreOcr(document, edit.doc, removed, copyState?.removalEpoch);
      final updated = changed.isEmpty ? bytes : saver.snapshot(edit.doc);
      if (updated == null) ocrFailure('Cannot save restored OCR text');
      render = _load(MemorySource(updated), document.password);
      if (render == null || _pdf.FPDF_GetPageCount(render.doc) == 0) {
        _pageCopyFailed();
      }
      final info = _info(render.doc);
      _replaceInstances(document, edit, render);
      // Navigation and appearances are already folded into the copy.
      // Future splices read its label ranges on demand.
      document
        ..labels = null
        ..rotations.clear()
        ..pagesChanged = true
        ..removedSinceLoad = changed.isNotEmpty
        ..ocrFontPage = null
        ..ocrChangedPages.clear()
        ..ocrChangedPages.addAll(changed)
        ..pendingOutline = null
        ..areaWritten = false
        ..texts.clear()
        ..changedPages.clear();
      committed = true;
      return info;
    } finally {
      if (!committed) {
        _closeInstance(edit);
        if (render != null) _closeInstance(render);
      }
    }
  }

  Set<int> _restoreOcr(
    _Document document,
    _DocPtr target,
    Set<int> removed,
    int? copyRemovalEpoch,
  ) {
    final destinationCount = _pdf.FPDF_GetPageCount(target);
    final currentCount = _pdf.FPDF_GetPageCount(document.render);
    final matching = destinationCount == currentCount + removed.length;
    if (removed.any((index) => index >= destinationCount) ||
        (!matching && destinationCount != currentCount)) {
      ocrFailure('Cannot map restored OCR pages');
    }
    final clearRemoved =
        copyRemovalEpoch != null && copyRemovalEpoch < document.ocrRemovalEpoch;
    final changed = <int>{};
    var font = nullptr.cast<fpdf_font_t__>();
    OcrPdfPage? fontPage;
    var sourceIndex = 0;
    try {
      for (var index = 0; index < destinationCount; index++) {
        final absent = matching && removed.contains(index);
        if (absent && !clearRemoved) continue;
        final source = absent
            ? null
            : _ocr.onPage(
                document.render,
                sourceIndex++,
                (page) => (
                  words: _ocr.read(page, forRestore: true),
                  hasForeignInvisible: _ocr
                      .invisibleObjects(page)
                      .any((word) => !_ocr.marked(word)),
                ),
              );
        final words = source?.words ?? const <StoredOcrWord>[];
        _ocr.onPage(target, index, (page) {
          final before = _ocr.read(page, forRestore: true);
          final invisible = _ocr.invisibleObjects(page);
          final replacedForeign =
              source != null &&
              !source.hasForeignInvisible &&
              invisible.any((word) => !_ocr.marked(word)) &&
              _ocr.classify(page).text == OcrTextKind.removableInvisible;
          if (!replacedForeign && _sameOcrWords(before, words)) return;
          if (words.isNotEmpty && font == nullptr) {
            final sourceFont = _ocr.findFont(
              document.render,
              hint: document.ocrFontPage,
            );
            if (sourceFont == null) {
              ocrFailure('Cannot find the source OCR font');
            }
            final Uint8List data;
            try {
              data = _ocr.fontData(sourceFont.font);
            } finally {
              _pdf.FPDF_ClosePage(sourceFont.page);
            }
            final existing = _ocr.findFont(target, bytes: data);
            fontPage = existing?.page;
            font = existing?.font ?? _ocr.loadFont(target, data);
          }
          if (replacedForeign) {
            _ocr.remove(page, objectsToRemove: invisible);
          } else {
            _ocr.remove(page);
          }
          _ocr.restore(target, page, font, words);
          _ocr.generate(page);
          changed.add(index);
        });
      }
      return changed;
    } finally {
      if (fontPage case final page?) {
        _pdf.FPDF_ClosePage(page);
      } else if (font != nullptr) {
        _pdf.FPDFFont_Close(font);
      }
    }
  }

  bool _sameOcrWords(List<StoredOcrWord> a, List<StoredOcrWord> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].text != b[i].text || a[i].size != b[i].size) return false;
      for (var j = 0; j < 6; j++) {
        if (a[i].matrix[j] != b[i].matrix[j]) return false;
      }
    }
    return true;
  }

  void _replaceInstances(_Document document, _Instance edit, _Instance render) {
    _replaceRender(document, render);
    if (document.edit case final previous?) _closeInstance(previous);
    document.edit = edit;
  }

  Never _pageCopyFailed() => throw const PdfEngineException(
    EngineErrorKind.documentError,
    'Could not stage the page edit',
  );

  void _closeInstance(_Instance instance) {
    _pdf.FPDF_CloseDocument(instance.doc);
    instance.buffer?.free();
  }

  @override
  void setOutline(int documentId, List<OutlineEntry>? entries) {
    final document = _document(documentId);
    if (entries != null &&
        _pdf.FPDF_GetSecurityHandlerRevision(document.render) >= 0) {
      throw const PdfEngineException(
        EngineErrorKind.unsupportedEdit,
        'Cannot edit the outline of an encrypted document',
      );
    }
    document.pendingOutline = entries;
  }

  Uint8List? _snapshot(_Document document) {
    final existing = document.edit;
    if (existing != null) return saver.snapshot(existing.doc);
    final edit = _load(document.source, document.password);
    if (edit == null) return null;
    try {
      return saver.snapshot(edit.doc);
    } finally {
      _closeInstance(edit);
    }
  }

  @override
  PrintCopy startPrintCopy(int documentId, String path, bool annotations) {
    // A print destination may never replace an open source.
    for (final document in _docs.values) {
      final source = document.source;
      if (source is FileSource &&
          File(path).existsSync() &&
          FileSystemEntity.identicalSync(source.path, path)) {
        return FailedPrintCopy('Print destination is an open document');
      }
    }
    final document = _document(documentId);
    final snapshot = _snapshot(document);
    final pending = document.pendingOutline;
    final labels = document.pagesChanged ? document.labels : null;
    final areas = document.areaPages;
    final copy = pending != null || labels != null || areas.isNotEmpty
        ? _loadWithNavigation(snapshot, pending, labels, areas)
        : snapshot == null
        ? null
        : _load(MemorySource(snapshot), document.password);
    if (copy == null) {
      return FailedPrintCopy('Could not load the print snapshot');
    }
    return PdfiumPrintCopy(
      _pdf,
      saver,
      copy.doc,
      path,
      annotations,
      () => copy.buffer?.free(),
    );
  }

  @override
  SaveResult save(int documentId, String path) {
    final document = _document(documentId);
    editInstance(documentId);
    final edit = document.edit!;
    final pending = document.pendingOutline;
    final areas = document.areaPages;
    final snapshot =
        pending != null || areas.isNotEmpty || document.removedSinceLoad
        ? saver.snapshot(edit.doc)
        : null;
    final labels = document.pagesChanged ? document.labels : null;
    var outline = OutlineSave.none;
    ({_DocPtr doc, _Buffer? buffer})? candidate;
    try {
      if (pending != null || labels != null || areas.isNotEmpty) {
        candidate = _loadWithNavigation(snapshot, pending, labels, areas);
        if (pending != null) {
          if (candidate == null) {
            outline = OutlineSave.refused;
            if (labels != null || areas.isNotEmpty) {
              candidate = _loadWithNavigation(snapshot, null, labels, areas);
            }
          } else {
            outline = OutlineSave.written;
          }
        }
      }
      if (candidate == null && labels != null) {
        return const SaveFailed(
          SaveFailure.writeFailed,
          'Could not write page labels',
        );
      }
      // A reload also drops removed annotation objects (ADR-0015).
      if (candidate == null && snapshot != null && document.removedSinceLoad) {
        candidate = _load(MemorySource(snapshot), document.password);
      }

      if (document.pagesChanged &&
          document.removedSinceLoad &&
          candidate == null) {
        return const SaveFailed(
          SaveFailure.writeFailed,
          'Could not reload edited pages',
        );
      }
      final saving = candidate?.doc ?? edit.doc;
      final expected = outline == OutlineSave.written
          ? _outlineTitles(_readOutline(saving)).toList()
          : null;
      final result = saver.save(
        saving,
        path: path,
        password: document.password,
        changedPages: document.changedPages,
        expectedPageCount: pageCount(documentId),
        expectedRotations: document.rotations,
        verifyOcr: document.ocrChangedPages.isEmpty
            ? null
            : (copy) {
                for (final index in document.ocrChangedPages) {
                  if (!_sameOcrWords(
                    _ocr.onPage(document.render, index, _ocr.read),
                    _ocr.onPage(copy, index, _ocr.read),
                  )) {
                    return false;
                  }
                }
                return true;
              },
        verifyLabels: document.pagesChanged
            ? (copy) {
                for (var i = 0; i < pageCount(documentId); i++) {
                  if (_pageLabel(copy, i) !=
                      (labels == null
                          ? _pageLabel(saving, i)
                          : labels[i].text)) {
                    return false;
                  }
                }
                return true;
              }
            : null,
        verifyOutline: expected == null
            ? null
            : (copy) {
                final actual = _outlineTitles(_readOutline(copy)).toList();
                return actual.length == expected.length &&
                    actual.indexed.every(
                      (item) => expected[item.$1] == item.$2,
                    );
              },
      );
      if (result is! Saved) return result;

      // Until the replacement succeeds, source paths still refer to edit.
      if (candidate != null) {
        document.edit = candidate;
        candidate = null;
        _pdf.FPDF_CloseDocument(edit.doc);
        edit.buffer?.free();
        document.removedSinceLoad = false;
      }
      document.pendingOutline = null;
      document.pagesChanged = false;
      document.areaWritten = false;
      document.changedPages.clear();
      document.ocrChangedPages.clear();
      document.rotations.clear();
      final source = document.source;
      if (source is FileSource &&
          File(source.path).absolute.path == File(path).absolute.path) {
        _reopenRender(document);
      }
      return Saved(result.bytes, outline: outline);
    } finally {
      if (candidate != null) {
        _pdf.FPDF_CloseDocument(candidate.doc);
        candidate.buffer?.free();
      }
    }
  }

  _Instance? _loadWithNavigation(
    Uint8List? snapshot,
    List<OutlineEntry>? outline,
    List<PageLabel>? labels,
    Set<int> areaPages,
  ) {
    if (snapshot == null) return null;
    final Uint8List updated;
    try {
      updated = writeNavigation(
        snapshot,
        outline: outline,
        pageLabels: labels == null ? null : writePageLabels(labels),
        areaPages: areaPages,
      );
    } on PdfStructureException {
      return null;
    } on ArgumentError {
      return null;
    }
    return _load(MemorySource(updated), null);
  }

  Iterable<(int, String, Object?)> _outlineDestinations(
    List<OutlineNode> nodes, [
    int depth = 0,
  ]) sync* {
    for (final node in nodes) {
      final target = switch (node.target) {
        GoToTarget(:final destination) => destination,
        UriTarget(:final uri) => uri,
        UnsupportedTarget(:final actionType) => actionType,
        null => null,
      };
      yield (depth, node.title, target);
      yield* _outlineDestinations(node.children, depth + 1);
    }
  }

  Iterable<(int, String)> _outlineTitles(
    List<OutlineNode> nodes, [
    int depth = 0,
  ]) sync* {
    for (final node in nodes) {
      yield (depth, node.title);
      yield* _outlineTitles(node.children, depth + 1);
    }
  }

  /// Reopens the render instance on the saved file, so it does not read
  /// the old one lazily (ADR-0005). Page text stays valid: a save changes
  /// annotations, not page content.
  void _reopenRender(_Document document) {
    final loaded = _load(document.source, document.password);
    if (loaded != null) _replaceRender(document, loaded);
  }

  void _replaceRender(_Document document, _Instance loaded) {
    for (final page in document.pages.values) {
      _pdf.FPDF_ClosePage(page);
    }
    document.pages.clear();
    _pdf.FPDF_CloseDocument(document.render);
    document.buffer?.free();
    document
      ..render = loaded.doc
      ..buffer = loaded.buffer;
  }

  @override
  int signatureCount(int documentId) =>
      _pdf.FPDF_GetSignatureCount(_document(documentId).render)
          .clamp(0, 1 << 30);

  @override
  PageText pageText(int documentId, int pageIndex) {
    final document = _document(documentId);
    final cached = document.texts.remove(pageIndex);
    if (cached != null) return document.texts[pageIndex] = cached;

    final page = _page(documentId, pageIndex);
    final textPage = _pdf.FPDFText_LoadPage(page);
    if (textPage == nullptr) {
      throw PdfEngineException(
        EngineErrorKind.documentError,
        'No text layer on page $pageIndex',
      );
    }
    final box = calloc<Double>(4);
    try {
      final count = _pdf.FPDFText_CountChars(textPage);
      final n = count < 0 ? 0 : count;
      final boxes = Float64List(n * 4);
      final angles = Float64List(n);
      final text = StringBuffer();
      final unitToChar = <int>[];
      final codes = [
        for (var i = 0; i < n; i++) _pdf.FPDFText_GetUnicode(textPage, i),
      ];
      for (var i = 0; i < n; i++) {
        final code = codes[i];
        if (_isHighSurrogate(code) &&
            i + 1 < n &&
            _isLowSurrogate(codes[i + 1])) {
          // Where wchar_t is 16-bit (Windows), PDFium gives each half of a
          // surrogate pair its own char: keep both units, one per char.
          text
            ..writeCharCode(code)
            ..writeCharCode(codes[i + 1]);
          unitToChar
            ..add(i)
            ..add(i + 1);
        } else if (_isLowSurrogate(code) &&
            i > 0 &&
            _isHighSurrogate(codes[i - 1])) {
          // Written with its high half above.
        } else if (code <= 0 || code > 0x10FFFF || _isSurrogate(code)) {
          text.writeCharCode(0xFFFD);
          unitToChar.add(i);
        } else {
          text.writeCharCode(code);
          unitToChar.add(i);
          if (code > 0xFFFF) unitToChar.add(i);
        }
        // Generated chars (spaces and line breaks PDFium adds) have no box.
        if (_pdf.FPDFText_IsGenerated(textPage, i) == 1) continue;
        if (_pdf.FPDFText_GetCharBox(
              textPage,
              i,
              box,
              box + 1,
              box + 2,
              box + 3,
            ) !=
            0) {
          // PDFium reports clockwise radians. The core uses PDF user space.
          final angle = _pdf.FPDFText_GetCharAngle(textPage, i);
          if (angle >= 0) angles[i] = -angle;
          // GetCharBox returns left, right, bottom, top.
          boxes
            ..[i * 4] = box[0]
            ..[i * 4 + 1] = box[2]
            ..[i * 4 + 2] = box[1]
            ..[i * 4 + 3] = box[3];
        }
      }
      final result = PageText(
        pageIndex: pageIndex,
        text: text.toString(),
        charIndexOfUnit: Int32List.fromList(unitToChar),
        charBoxes: boxes,
        charAngles: angles,
      );
      document.texts[pageIndex] = result;
      if (document.texts.length > textCacheSize) {
        document.texts.remove(document.texts.keys.first);
      }
      return result;
    } finally {
      calloc.free(box);
      _pdf.FPDFText_ClosePage(textPage);
    }
  }

  @override
  OcrPageStatus classifyOcrPage(int documentId, int pageIndex) {
    final document = _document(documentId);
    // A scan of the whole document must not push the pages on screen out of
    // the cache.
    final cached = document.pages[pageIndex];
    final status = cached != null
        ? _ocr.classify(cached)
        : _ocr.onPage(document.render, pageIndex, _ocr.classify);
    if (status.hasMarkedText) document.ocrFontPage ??= pageIndex;
    return status;
  }

  @override
  Iterator<RenderedPixels?> renderForOcr(int documentId, int pageIndex) =>
      _ocrTiles(documentId, pageIndex).iterator;

  Iterable<RenderedPixels?> _ocrTiles(int documentId, int pageIndex) sync* {
    final (width, height) = _ocrSize(documentId, pageIndex);
    final pixels = Uint8List(width * height);
    const edge = 1024;
    for (var y = 0; y < height; y += edge) {
      for (var x = 0; x < width; x += edge) {
        // No native resources survive a yield. A reader render or a save
        // between tiles can evict the cached page or reopen the instance.
        _ocrTile(
          _page(documentId, pageIndex),
          pixels,
          width,
          height,
          x,
          y,
          edge,
        );
        if (x + edge < width || y + edge < height) yield null;
      }
    }
    yield RenderedPixels(
      width,
      height,
      TransferableTypedData.fromList([pixels]),
    );
  }

  (int, int) _ocrSize(int documentId, int pageIndex) {
    final page = _page(documentId, pageIndex);
    return ocrRasterSize(
      _pdf.FPDF_GetPageWidthF(page),
      _pdf.FPDF_GetPageHeightF(page),
    );
  }

  void _ocrTile(
    _PagePtr page,
    Uint8List pixels,
    int width,
    int height,
    int x,
    int y,
    int edge,
  ) {
    final w = (width - x).clamp(1, edge);
    final h = (height - y).clamp(1, edge);
    final stride = (w + 3) & ~3;
    final data = malloc<Uint8>(stride * h);
    try {
      final bitmap = _pdf.FPDFBitmap_CreateEx(
        w,
        h,
        FPDFBitmap_Gray,
        data.cast(),
        stride,
      );
      if (bitmap == nullptr) ocrFailure('Cannot allocate OCR tile');
      try {
        _pdf.FPDFBitmap_FillRect(bitmap, 0, 0, w, h, 0xFFFFFFFF);
        _pdf.FPDF_RenderPageBitmap(
          bitmap,
          page,
          -x,
          -y,
          width,
          height,
          0,
          FPDF_GRAYSCALE,
        );
        final raw = data.asTypedList(stride * h);
        for (var row = 0; row < h; row++) {
          final start = (y + row) * width + x;
          pixels.setRange(start, start + w, raw, row * stride);
        }
      } finally {
        _pdf.FPDFBitmap_Destroy(bitmap);
      }
    } finally {
      malloc.free(data);
    }
  }

  @override
  OcrEdit writeOcr(
    int documentId,
    List<OcrPage> pages,
    Uint8List fontBytes,
    bool replaceInvisible,
  ) {
    final indexes = <int>{};
    for (final batch in pages) {
      final index = batch.pageIndex;
      if (index < 0 || index >= pageCount(documentId) || !indexes.add(index)) {
        throw const PdfEngineException(
          EngineErrorKind.invalidPage,
          'Invalid or repeated OCR page',
        );
      }
      if ((batch.width, batch.height) != _ocrSize(documentId, index) ||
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
          'Invalid OCR raster or word box',
        );
      }
      final status = classifyOcrPage(documentId, index);
      if (status.text == OcrTextKind.other ||
          (status.text == OcrTextKind.removableInvisible &&
              !replaceInvisible)) {
        throw const PdfEngineException(
          EngineErrorKind.unsupportedEdit,
          'Page already contains text',
        );
      }
    }
    final hasWords = pages.any(
      (page) => page.words.any((word) => word.text.trim().isNotEmpty),
    );
    return _OcrEdit(
      this,
      _document(documentId),
      hasWords
          ? (edit) => edit.write(pages, fontBytes, replaceInvisible)
          : null,
    );
  }

  @override
  OcrEdit removeOcr(int documentId) => _OcrEdit(
    this,
    _document(documentId),
    (edit) => edit.remove(),
    removes: true,
  );

  @override
  RenderedPixels render(RenderRequest request) {
    final page = _page(request.document.id, request.pageIndex);
    final w = request.width, h = request.height;
    final pixels = malloc<Uint8>(w * h * 4);
    final matrix = calloc<FS_MATRIX_>();
    final clip = calloc<FS_RECTF_>();
    try {
      final bitmap = _pdf.FPDFBitmap_CreateEx(
        w,
        h,
        FPDFBitmap_BGRA,
        pixels.cast(),
        w * 4,
      );
      if (bitmap == nullptr) {
        throw const PdfEngineException(
          EngineErrorKind.documentError,
          'Cannot allocate the render bitmap',
        );
      }
      _pdf.FPDFBitmap_FillRect(bitmap, 0, 0, w, h, 0xFFFFFFFF);
      matrix.ref
        ..a = request.scale
        ..d = request.scale
        ..e = -request.x.toDouble()
        ..f = -request.y.toDouble();
      clip.ref
        ..right = w.toDouble()
        ..bottom = h.toDouble();
      // The render instance shows foreign annotations (ADR-0005), unless the
      // request hides them all (FR-ANNO-004). FPDF_REVERSE_BYTE_ORDER turns
      // PDFium's BGRA into RGBA.
      _pdf.FPDF_RenderPageBitmapWithMatrix(
        bitmap,
        page,
        matrix,
        clip,
        request.annotations
            ? FPDF_ANNOT | FPDF_REVERSE_BYTE_ORDER
            : FPDF_REVERSE_BYTE_ORDER,
      );
      _pdf.FPDFBitmap_Destroy(bitmap);
      return RenderedPixels(
        w,
        h,
        TransferableTypedData.fromList([pixels.asTypedList(w * h * 4)]),
      );
    } finally {
      malloc.free(pixels);
      calloc
        ..free(matrix)
        ..free(clip);
    }
  }

  @override
  void addFont(String family, Uint8List bytes) =>
      _writer.addFont(family, bytes);

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final id in _docs.keys.toList()) {
      close(id);
    }
    _writer.closeFonts();
    _pdf.FPDF_DestroyLibrary();
  }

  _Document _document(int documentId) {
    final document = _docs[documentId];
    if (document == null) {
      throw PdfEngineException(
        EngineErrorKind.unknownDocument,
        'Not open: $documentId',
      );
    }
    return document;
  }

  _PagePtr _page(int documentId, int pageIndex) {
    final document = _document(documentId);
    final cached = document.pages.remove(pageIndex);
    if (cached != null) return document.pages[pageIndex] = cached;
    final count = _pdf.FPDF_GetPageCount(document.render);
    if (pageIndex < 0 || pageIndex >= count) {
      throw PdfEngineException(
        EngineErrorKind.invalidPage,
        'Page $pageIndex is outside 0..${count - 1}',
      );
    }
    final page = _pdf.FPDF_LoadPage(document.render, pageIndex);
    if (page == nullptr) {
      throw PdfEngineException(
        EngineErrorKind.documentError,
        'Cannot load page $pageIndex',
      );
    }
    _hideDoxa(page);
    document.pages[pageIndex] = page;
    if (document.pages.length > pageCacheSize) {
      _pdf.FPDF_ClosePage(document.pages.remove(document.pages.keys.first)!);
    }
    return page;
  }

  /// Reads a UTF-16LE string through PDFium's two-call pattern. Returns null
  /// when PDFium has no value.
  String? _utf16(int Function(Pointer<Void> buffer, int length) read) {
    final bytes = read(nullptr, 0);
    if (bytes <= 2) return bytes == 2 ? '' : null;
    final buffer = calloc<Uint8>(bytes);
    try {
      final written = read(buffer.cast(), bytes);
      final units = (written < bytes ? written : bytes) ~/ 2 - 1;
      if (units <= 0) return '';
      return String.fromCharCodes(buffer.cast<Uint16>().asTypedList(units));
    } finally {
      calloc.free(buffer);
    }
  }
}

bool _isHighSurrogate(int code) => code >= 0xD800 && code <= 0xDBFF;
bool _isLowSurrogate(int code) => code >= 0xDC00 && code <= 0xDFFF;
bool _isSurrogate(int code) => code >= 0xD800 && code <= 0xDFFF;

/// A copy of the document whose recognised text changes in turns. What is
/// native lives in fields, because dropping a generator between two turns
/// does not run its `finally` blocks.
final class _OcrEdit implements OcrEdit {
  _OcrEdit(
    this._backend,
    this._document,
    Iterable<void> Function(_OcrEdit)? mutate, {
    this.removes = false,
  }) {
    _turns = mutate == null ? null : _run(mutate).iterator;
  }

  /// Pages looked at per turn for the font of earlier words.
  static const _fontPagesPerTurn = 25;

  final PdfiumBackend _backend;
  final _Document _document;

  /// Whether this takes out all of Doxa's recognised text.
  final bool removes;
  late final Iterator<void>? _turns;
  final _changed = <int>{};
  bool _removed = false;

  _Instance? _staged;
  _PagePtr? _fontPage;
  Pointer<fpdf_font_t__>? _newFont;

  OcrText get _ocr => _backend._ocr;
  _DocPtr get _doc => _staged!.doc;

  @override
  int? step() => _turns?.moveNext() ?? false ? null : _changed.length;

  Iterable<void> _run(Iterable<void> Function(_OcrEdit) mutate) sync* {
    final snapshot = _backend._snapshot(_document);
    if (snapshot == null) ocrFailure('Cannot snapshot document for OCR');
    _staged = _backend._load(MemorySource(snapshot), _document.password);
    if (_staged == null) ocrFailure('Cannot stage OCR batch');
    yield null;
    yield* mutate(this);
    _closeFont();
    if (_changed.isNotEmpty) _publish();
    if (removes) {
      _document
        ..ocrRemovalEpoch += 1
        ..ocrFontPage = null;
    }
    if (removes || _changed.isNotEmpty) _document.ocrRevision++;
  }

  Iterable<void> write(
    List<OcrPage> pages,
    Uint8List fontBytes,
    bool replaceInvisible,
  ) sync* {
    final FontMetrics metrics;
    try {
      metrics = FontMetrics.parse(fontBytes);
    } on FormatException {
      ocrFailure('Invalid OCR font');
    }
    final hint = _document.ocrFontPage;
    final count = _backend._pdf.FPDF_GetPageCount(_doc);
    ({_PagePtr page, Pointer<fpdf_font_t__> font})? existing;
    if (hint != null) existing = _ocr.fontOn(_doc, hint, bytes: fontBytes);
    for (var i = 0; existing == null && i < count; i++) {
      existing = _ocr.fontOn(_doc, i, bytes: fontBytes);
      if (existing == null && i % _fontPagesPerTurn == _fontPagesPerTurn - 1) {
        yield null;
      }
    }
    _fontPage = existing?.page;
    final font = existing?.font ?? (_newFont = _ocr.loadFont(_doc, fontBytes));
    for (final batch in pages) {
      _ocr.onPage(_doc, batch.pageIndex, (page) {
        final previous = replaceInvisible
            ? _ocr.invisibleObjects(page)
            : const <OcrObject>[];
        if (!_ocr.write(_doc, page, font, metrics, batch)) return;
        _removed |= _ocr.remove(page, objectsToRemove: previous);
        _ocr.generate(page);
        _changed.add(batch.pageIndex);
      });
      yield null;
    }
  }

  Iterable<void> remove() sync* {
    final count = _backend._pdf.FPDF_GetPageCount(_doc);
    for (var i = 0; i < count; i++) {
      _ocr.onPage(_doc, i, (page) {
        if (!_ocr.remove(page)) return;
        _ocr.generate(page);
        _changed.add(i);
        _removed = true;
      });
      yield null;
    }
  }

  void _publish() {
    final bytes = _backend.saver.snapshot(_doc);
    if (bytes == null) ocrFailure('Cannot publish OCR text');
    final render = _backend._load(MemorySource(bytes), _document.password);
    if (render == null) ocrFailure('Cannot reopen OCR text');
    _backend._replaceInstances(_document, _staged!, render);
    _staged = null;
    _changed.forEach(_document.texts.remove);
    _document
      ..ocrChangedPages.addAll(_changed)
      ..removedSinceLoad |= _removed;
    if (_wroteFont) _document.ocrFontPage = _changed.first;
  }

  bool _wroteFont = false;

  void _closeFont() {
    if (_newFont case final font?) {
      _backend._pdf.FPDFFont_Close(font);
      _wroteFont = true;
    }
    if (_fontPage case final page?) _backend._pdf.FPDF_ClosePage(page);
    _newFont = _fontPage = null;
  }

  @override
  void close() {
    _closeFont();
    if (_staged case final staged?) _backend._closeInstance(staged);
    _staged = null;
  }
}

final class _Document {
  _Document(this.render, this.buffer, this.source, this.password);

  _DocPtr render;
  _Buffer? buffer;
  final DocumentSource source;
  final String? password;
  ({_DocPtr doc, _Buffer? buffer})? edit;

  List<OutlineEntry>? pendingOutline;
  List<PageLabel>? labels;
  bool pagesChanged = false;
  Map<int, int> rotations = {};

  /// Pages whose annotations changed since the last save.
  final changedPages = <int>{};

  /// Whether an area highlight was written since the last save, so the next
  /// one gives it its blend mode (ADR-0024).
  bool areaWritten = false;
  Set<int> get areaPages => areaWritten ? changedPages : const {};

  /// Whether an annotation was removed or rebuilt in the editing instance
  /// since it was loaded: PDFium still writes the removed objects of an
  /// instance, so the next save starts from a fresh one (ADR-0015).
  bool removedSinceLoad = false;
  final ocrChangedPages = <int>{};
  int? ocrFontPage;
  int ocrRevision = 0;
  int ocrRemovalEpoch = 0;
  final ocrCopyStates = <String, ({int revision, int removalEpoch})>{};

  final pages = <int, _PagePtr>{}; // insertion order = LRU order
  final texts = <int, PageText>{};
}

/// Native copy of a memory document, alive as long as its instance.
final class _Buffer {
  _Buffer._(this.pointer, this.length);

  factory _Buffer.copy(Uint8List bytes) {
    final pointer = malloc<Uint8>(bytes.isEmpty ? 1 : bytes.length);
    pointer.asTypedList(bytes.length).setAll(0, bytes);
    return _Buffer._(pointer, bytes.length);
  }

  final Pointer<Uint8> pointer;
  final int length;

  void free() => malloc.free(pointer);
}

final class _Budget {
  _Budget(this._left);
  int _left;

  bool take() => _left-- > 0;
}
