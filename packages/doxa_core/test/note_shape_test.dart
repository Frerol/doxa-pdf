// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  final note = TextNote(
    id: DoxaMarker.newId(),
    pageIndex: 2,
    at: const PdfPoint(100, 500),
    color: 0xFFF19B,
    contents: 'Revisar “isto”',
    byDoxa: true,
  );
  final shape = ShapeAnnotation(
    id: DoxaMarker.newId(),
    pageIndex: 0,
    kind: ShapeKind.ellipse,
    rect: const PdfRect(10, 20, 110, 70),
    width: 2,
    fill: 0xA5D6A7,
    lineStyle: InkLineStyle.dashed,
    color: 0x1971C2,
    byDoxa: true,
  );

  test('FR-NOTE-001 a note is an icon of fixed size, printed and upright', () {
    final r = note.rect.normalized();
    expect(r.right - r.left, TextNote.iconSize);
    expect(r.top - r.bottom, TextNote.iconSize);
    expect(note.at, const PdfPoint(100, 500));
    expect(note.flags & Annotation.noZoomFlag, isNot(0));
    expect(note.flags & Annotation.noRotateFlag, isNot(0));
    expect(note.flags & Annotation.printFlag, isNot(0));
    expect(note.subtype, 'Text');
  });

  test('FR-NOTE-001 FR-NOTE-004 notes and shapes survive JSON', () {
    for (final a in <Annotation>[
      note,
      shape,
      shape.copyWith(fill: () => null),
    ]) {
      expect(AnnotationJson.decode(AnnotationJson.encode(a)), a);
    }
  });

  test('other apps\' notes and shapes stay OtherAnnotation', () {
    for (final subtype in ['Text', 'Square', 'Circle']) {
      final foreign = OtherAnnotation(
        id: 'theirs',
        pageIndex: 0,
        rect: const PdfRect(0, 0, 10, 10),
        subtype: subtype,
      );
      expect(
        AnnotationJson.decode(AnnotationJson.encode(foreign)),
        isA<OtherAnnotation>(),
      );
    }
  });

  test('FR-ANNO-008 a note read with its own /Rect keeps it when only its '
      'flags change, so locking it is a lock-only edit (#316)', () {
    final read = TextNote.fromRect(
      id: 'n',
      pageIndex: 0,
      rect: const PdfRect(100, 500, 140, 530),
      byDoxa: true,
    );
    final locked = read.copyWith(flags: read.flags | Annotation.lockedFlag);
    expect(locked.rect, read.rect);
    expect(lockedEdits(UpdateAnnotation(before: locked, after: read)), isEmpty);
    expect(
      read.copyWith(at: const PdfPoint(10, 50)).rect,
      const PdfRect(10, 30, 30, 50),
    );
  });

  test('a moved or rotated note keeps its size and stays upright', () {
    final rotated = transformAnnotation(
      note,
      PdfAffine.rotation(math.pi / 2, const PdfPoint(0, 0)),
    ) as TextNote;
    final r = rotated.rect.normalized();
    expect(r.right - r.left, closeTo(TextNote.iconSize, 1e-9));
    expect(r.top - r.bottom, closeTo(TextNote.iconSize, 1e-9));
    expect(rotated.at.x, closeTo(-500, 1e-9));
    expect(rotated.at.y, closeTo(100, 1e-9));
    final moved = translateAnnotation(note, 5, -5) as TextNote;
    expect(moved.at, const PdfPoint(105, 495));
    expect(moved.contents, note.contents);
  });

  test(
    'a rotated shape becomes the box around it; scaling scales its width',
    () {
      final quarter = transformAnnotation(
        shape,
        PdfAffine.rotation(math.pi / 2, const PdfPoint(0, 0)),
      ) as ShapeAnnotation;
      final r = quarter.rect.normalized();
      expect(r.left, closeTo(-70, 1e-9));
      expect(r.right, closeTo(-20, 1e-9));
      expect(r.bottom, closeTo(10, 1e-9));
      expect(r.top, closeTo(110, 1e-9));
      expect(quarter.width, closeTo(shape.width, 1e-9));
      final doubled = transformAnnotation(
        shape,
        PdfAffine.scaling(2, 2, const PdfPoint(0, 0)),
      ) as ShapeAnnotation;
      expect(doubled.width, closeTo(4, 1e-9));
      expect(doubled.fill, shape.fill);
    },
  );
}
