// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:test/test.dart';

void main() {
  final unlocked = TextMarkup(
    id: DoxaMarker.newId(),
    pageIndex: 0,
    kind: MarkupKind.highlight,
    quads: [PdfQuad.fromRect(const PdfRect(0, 0, 50, 10))],
    color: 0xFFF19B,
    byDoxa: true,
  );
  final locked = unlocked.copyWith(
    flags: unlocked.flags | Annotation.lockedFlag,
  );

  test('FR-ANNO-008 the locked bit is the PDF /F bit 8', () {
    expect(Annotation.lockedFlag, 1 << 7);
    expect(unlocked.isLocked, isFalse);
    expect(locked.isLocked, isTrue);
    // It round-trips with the other flags.
    expect(
      (AnnotationJson.decode(
        AnnotationJson.encode(locked),
      ) as TextMarkup).isLocked,
      isTrue,
    );
  });

  test('FR-ANNO-008 a locked annotation is not restyled, moved, erased or '
      'deleted', () {
    expect(
      lockedEdits(
        UpdateAnnotation(before: locked, after: locked.copyWith(color: 0)),
      ),
      [locked],
    );
    expect(lockedEdits(DeleteAnnotations([locked])), [locked]);
    expect(lockedEdits(MoveAnnotations([locked], dx: 5, dy: 0)), [locked]);
    // Inside a group too.
    expect(
      lockedEdits(
        CommandGroup([
          DeleteAnnotations([locked]),
        ]),
      ),
      [locked],
    );
  });

  test('FR-ANNO-008 locking, unlocking and unlocked edits pass', () {
    // Locking: the annotation was not locked before.
    expect(
      lockedEdits(UpdateAnnotation(before: unlocked, after: locked)),
      isEmpty,
    );
    // Unlocking changes only the flags, with a new date.
    final unlocking = UpdateAnnotation(
      before: locked,
      after: locked.copyWith(
        flags: locked.flags & ~Annotation.lockedFlag,
        modified: DateTime.utc(2026, 11, 30),
      ),
    );
    expect(lockedEdits(unlocking), isEmpty);
    expect(lockedEdits(DeleteAnnotations([unlocked])), isEmpty);
    expect(lockedEdits(AddAnnotations([locked])), isEmpty);
  });
}
