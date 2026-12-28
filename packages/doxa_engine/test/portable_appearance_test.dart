// SPDX-License-Identifier: GPL-3.0-or-later

/// Doxa's appearances hold everything another reader needs to draw them.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:doxa_core/doxa_core.dart';
import 'package:doxa_engine/doxa_engine.dart';
import 'package:doxa_engine/src/engine/pdf_objects.dart';
import 'package:test/test.dart';

const _family = 'Manrope';

typedef _Appearance = ({
  PdfDictionary annotation,
  String content,
  Object? state,
});

/// Doxa's annotations with an appearance on the first page of [bytes]: the
/// content stream and the graphics state `/GS` of its resources.
List<_Appearance> _appearances(Uint8List bytes) {
  final pdf = PdfObjects(bytes);
  PdfDictionary dictionary(PdfValue? value) =>
      pdf.resolve(value!).require<PdfDictionary>();
  final catalog = dictionary(pdf.trailer['Root']);
  final kids = pdf.resolve(dictionary(catalog['Pages'])['Kids']!);
  final page = dictionary(kids.require<List<PdfValue>>().first);
  final annotations = pdf.resolve(page['Annots']!).require<List<PdfValue>>();
  final found = <_Appearance>[];
  for (final value in annotations) {
    final annotation = dictionary(value);
    if (!annotation.containsKey(DoxaMarker.versionKey)) continue;
    if (annotation['AP'] == null) continue;
    final (dictionary: form, :data) = pdf.readStream(
      dictionary(annotation['AP'])['N']!.require<PdfReference>(),
    );
    final content = form['Filter'] == null ? data : zlib.decode(data);
    PdfDictionary? inside(PdfDictionary? parent, String key) =>
        parent?[key] == null ? null : dictionary(parent![key]);
    found.add((
      annotation: annotation,
      content: latin1.decode(content),
      state: inside(
        inside(inside(form, 'Resources'), 'ExtGState'),
        'GS',
      )?.map((key, value) => MapEntry(key, value.value)),
    ));
  }
  return found;
}

void main() {
  late PdfiumEngine engine;
  late String path;

  setUp(() async {
    engine = await PdfiumEngine.spawn();
    addTearDown(engine.dispose);
    await engine.addFont(
      _family,
      File('../../app/assets/fonts/Manrope-Regular.ttf').readAsBytesSync(),
    );
    final dir = Directory.systemTemp.createTempSync('doxa-appearance-');
    addTearDown(() => dir.deleteSync(recursive: true));
    path = '${dir.path}/saved.pdf';
  });

  Future<DocumentHandle> open(String name, {String? password}) async =>
      (await engine.open(
        MemorySource(File('../../test_corpus/$name').readAsBytesSync()),
        password: password,
      ) as DocumentOpened).handle;

  TextMarkup area(double opacity) => TextMarkup(
    id: DoxaMarker.newId(),
    pageIndex: 0,
    kind: MarkupKind.highlight,
    quads: [PdfQuad.fromRect(const PdfRect(100, 100, 300, 160))],
    area: true,
    color: 0xFFF19B,
    opacity: opacity,
    byDoxa: true,
  );

  for (final opacity in [1.0, 0.5]) {
    test('every graphics state an appearance names is in the file, at '
        'opacity $opacity', () async {
      final doc = await open('two-column-article.pdf');
      await engine.addAnnotations(doc, [
        area(opacity),
        TextNote(
          id: DoxaMarker.newId(),
          pageIndex: 0,
          at: const PdfPoint(300, 600),
          opacity: opacity,
          byDoxa: true,
        ),
        for (final kind in ShapeKind.values)
          ShapeAnnotation(
            id: DoxaMarker.newId(),
            pageIndex: 0,
            kind: kind,
            rect: const PdfRect(100, 200, 200, 260),
            width: 2,
            opacity: opacity,
            byDoxa: true,
          ),
        TextBoxAnnotation(
          id: DoxaMarker.newId(),
          pageIndex: 0,
          rect: const PdfRect(100, 300, 200, 340),
          text: 'Text',
          fontFamily: _family,
          fontSize: 12,
          opacity: opacity,
        ),
      ]);
      expect(await engine.save(doc, path), isA<Saved>());
      final appearances = _appearances(File(path).readAsBytesSync());
      expect(appearances, hasLength(5));
      for (final a in appearances) {
        final names = a.content.contains('/GS gs');
        expect(
          a.state != null,
          names,
          reason: '${a.annotation['Subtype']?.value}',
        );
        // The translucent ones apply their opacity.
        if (opacity < 1) expect(names, isTrue);
      }
    });
  }

  test('FR-MARK-009 an area highlight multiplies with the text under it, and '
      'still does after its page changes and is saved again', () async {
    final doc = await open('two-column-article.pdf');
    final highlight = area(1);
    await engine.addAnnotations(doc, [highlight]);
    Object? state() =>
        _appearances(File(path).readAsBytesSync())
            .singleWhere((a) => a.annotation.containsKey(DoxaMarker.areaKey))
            .state;
    final multiply = isA<Map<String, Object?>>().having(
      (s) => s['BM'],
      'blend mode',
      'Multiply',
    );

    expect(await engine.save(doc, path), isA<Saved>());
    expect(state(), multiply);

    await engine.addAnnotations(doc, [
      TextNote(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        at: const PdfPoint(300, 600),
        byDoxa: true,
      ),
    ]);
    expect(await engine.save(doc, path), isA<Saved>());
    expect(state(), multiply);

    await engine.updateAnnotation(doc, highlight.copyWith(opacity: 0.5));
    // The page moves before the save.
    await engine.insertPages(doc, 1, [
      NotePage(width: 200, height: 200, style: NotePageStyle.blank),
    ]);
    expect(await engine.save(doc, path), isA<Saved>());
    expect(state(), multiply);
    expect((state()! as Map)['ca'], closeTo(0.5, 1 / 255));
  });

  test('FR-MARK-009 an area highlight in an encrypted file never covers the '
      'text: it has no appearance of its own', () async {
    final doc = await open('encrypted.pdf', password: 'study');
    final highlight = area(1);
    await engine.addAnnotations(doc, [highlight]);
    expect(await engine.save(doc, path), isA<Saved>());
    final saved = (await engine.open(
      FileSource(path),
      password: 'study',
    ) as DocumentOpened).handle;
    final read = (await engine.annotations(
      saved,
      0,
    )).whereType<TextMarkup>().singleWhere((a) => a.id == highlight.id);
    expect(read.area, isTrue);
    expect(read.quads, highlight.quads);
    // Encryption hides strings and streams, not names.
    final file = latin1.decode(File(path).readAsBytesSync());
    final object = RegExp(
      r'<<(?:(?!endobj)[\s\S])*/DoxaArea(?:(?!endobj)[\s\S])*endobj',
    ).firstMatch(file)![0]!;
    expect(object, isNot(contains('/AP')));
  });

  for (final kind in [
    MarkupKind.underline,
    MarkupKind.strikeOut,
    MarkupKind.squiggly,
  ]) {
    test('FR-MARK-001 a ${kind.name} on turned text carries its line, which '
        'runs along the text; one on upright text has none (#400)', () async {
      final doc = await open('two-column-article.pdf');
      TextMarkup markup(PdfQuad quad) => TextMarkup(
        id: DoxaMarker.newId(),
        pageIndex: 0,
        kind: kind,
        quads: [quad],
        color: 0xD6336C,
        byDoxa: true,
      );
      // Text that runs up the page: its top edge is on the left.
      final turned = markup(
        const PdfQuad(
          PdfPoint(100, 100),
          PdfPoint(100, 300),
          PdfPoint(120, 100),
          PdfPoint(120, 300),
        ),
      );
      final upright = markup(
        PdfQuad.fromRect(const PdfRect(200, 100, 400, 120)),
      );
      await engine.addAnnotations(doc, [turned, upright]);
      // A change rebuilds it, appearance included.
      await engine.updateAnnotation(doc, turned.copyWith(color: 0x2BAE66));
      expect(await engine.save(doc, path), isA<Saved>());

      final content = _appearances(File(path).readAsBytesSync()).single.content;
      final points = [
        for (final m in RegExp(
          r'([-\d.]+) ([-\d.]+) [ml]\b',
        ).allMatches(content))
          PdfPoint(double.parse(m[1]!), double.parse(m[2]!)),
      ];
      final xs = points.map((p) => p.x), ys = points.map((p) => p.y);
      expect(ys.reduce(math.min), closeTo(100, 0.1));
      expect(ys.reduce(math.max), closeTo(300, 0.1));
      // Under the text is to its right; a strikeout is in the middle.
      final middle = kind == MarkupKind.strikeOut ? 110 : 117;
      expect(xs.every((x) => (x - middle).abs() <= 3.1), isTrue);
    });
  }

  test('FR-NOTE-006 a turned stamp keeps its turn and is drawn inside its '
      'rectangle', () async {
    final doc = await open('two-column-article.pdf');
    final stamps = [
      for (var turn = 0; turn < 4; turn++)
        StampAnnotation(
          id: DoxaMarker.newId(),
          pageIndex: 0,
          rect: turn.isEven
              ? const PdfRect(100, 100, 180, 120)
              : const PdfRect(100, 100, 120, 180),
          text: 'Important',
          rotation: turn,
          byDoxa: true,
        ),
    ];
    await engine.addAnnotations(doc, stamps);
    expect(await engine.save(doc, path), isA<Saved>());
    final saved =
        (await engine.open(FileSource(path)) as DocumentOpened).handle;
    final read = (await engine.annotations(
      saved,
      0,
    )).whereType<StampAnnotation>().toList();
    expect(read.map((s) => s.rotation), [0, 1, 2, 3]);
    final matrices = [
      for (final a in _appearances(File(path).readAsBytesSync()))
        // The direction the text runs in: the text or object matrix.
        RegExp(r'([-\d.]+) ([-\d.]+) [-\d.]+ [-\d.]+ [-\d.]+ [-\d.]+ Tm')
            .firstMatch(a.content)!
            .groups([1, 2])
            .map((v) => double.parse(v!).sign)
            .toList(),
    ];
    expect(matrices, [
      [1, 0],
      [0, 1],
      [-1, 0],
      [0, -1],
    ]);
  });
}
