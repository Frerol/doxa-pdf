// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

import 'annotation.dart';
import 'annotation_command.dart';
import 'geometry.dart';

/// How far apart two quads on one line may be and still touch, in points.
const markupTouchTolerance = 1.0;

/// Adds [added], merged with the markups of [page] it overlaps or touches
/// (FR-MARK-007).
///
/// Only Doxa's own markups of the same kind, colour, opacity, author, line style and thickness
/// merge, never area highlights, never locked markups (FR-ANNO-008: a
/// merge deletes them, which a lock refuses; #316), and never other apps'
/// annotations.
/// Merging is transitive: a new highlight that bridges two old ones takes
/// both. The result undoes in one step: a [CommandGroup] that deletes the
/// merged markups and adds one markup under [added]'s id, with one quad
/// per line and the notes (`contents`) of all of them, joined by blank
/// lines.
///
/// [textFor] gives the text under the merged quads (the app reads it from
/// the page text); without it the texts are joined in reading order,
/// which repeats words where the markups overlapped.
AnnotationCommand addMergedMarkup(
  TextMarkup added,
  Iterable<Annotation> page, {
  String? Function(List<PdfQuad> quads)? textFor,
}) {
  if (!_mergeable(added)) return AddAnnotations([added]);
  final candidates = [
    for (final a in page)
      if (a is TextMarkup &&
          a.id != added.id &&
          a.pageIndex == added.pageIndex &&
          _mergeable(a) &&
          !a.isLocked &&
          _sameStyle(a, added))
        a,
  ];
  final merged = <TextMarkup>[];
  var quads = List.of(added.quads);
  var grew = true;
  while (grew) {
    grew = false;
    for (final candidate in candidates) {
      if (merged.contains(candidate)) continue;
      if (candidate.quads.any((q) => quads.any((p) => _sameLineTouch(p, q)))) {
        merged.add(candidate);
        quads = [...quads, ...candidate.quads];
        grew = true;
      }
    }
  }
  if (merged.isEmpty) return AddAnnotations([added]);

  final lines = _mergeLines(quads);
  final up = _up(added.quads.first);
  final along = _along(added.quads.first);
  final all = [added, ...merged]
    ..sort((a, b) => _readingOrder(a.quads.first, b.quads.first, up, along));
  final notes = [
    for (final m in all)
      if (m.contents case final note? when note.isNotEmpty) note,
  ];
  final texts = [
    for (final m in all)
      if (m.text case final text? when text.isNotEmpty) text,
  ];
  final text = textFor?.call(lines) ?? (texts.isEmpty ? null : texts.join(' '));
  final result = TextMarkup(
    id: added.id,
    pageIndex: added.pageIndex,
    kind: added.kind,
    lineStyle: added.lineStyle,
    lineWeight: added.lineWeight,
    quads: lines,
    text: text,
    color: added.color,
    opacity: added.opacity,
    author: added.author,
    contents: notes.isEmpty ? null : notes.join('\n\n'),
    modified: added.modified,
    flags: added.flags,
    byDoxa: true,
  );
  return CommandGroup([
    DeleteAnnotations(merged),
    AddAnnotations([result]),
  ]);
}

bool _mergeable(TextMarkup m) => m.byDoxa && !m.area;

bool _sameStyle(TextMarkup a, TextMarkup b) =>
    a.kind == b.kind &&
    a.lineStyle == b.lineStyle &&
    a.lineWeight == b.lineWeight &&
    a.color == b.color &&
    a.opacity == b.opacity &&
    a.author == b.author;

typedef _Frame = ({PdfPoint along, PdfPoint up});

PdfPoint _unit(double x, double y) {
  final length = math.sqrt(x * x + y * y);
  return length == 0 ? const PdfPoint(1, 0) : PdfPoint(x / length, y / length);
}

/// Along the line, from the quad's upper-left to its upper-right.
PdfPoint _along(PdfQuad q) => _unit(q.p2.x - q.p1.x, q.p2.y - q.p1.y);

/// Across the line, from the bottom edge to the top one.
PdfPoint _up(PdfQuad q) => _unit(q.p1.x - q.p3.x, q.p1.y - q.p3.y);

double _dot(PdfPoint p, PdfPoint d) => p.x * d.x + p.y * d.y;

/// The quad's extent along [frame]'s axes.
({double from, double to, double bottom, double top}) _extent(
  PdfQuad q,
  _Frame frame,
) {
  final xs = [q.p1, q.p2, q.p3, q.p4].map((p) => _dot(p, frame.along));
  final ys = [q.p1, q.p2, q.p3, q.p4].map((p) => _dot(p, frame.up));
  return (
    from: xs.reduce(math.min),
    to: xs.reduce(math.max),
    bottom: ys.reduce(math.min),
    top: ys.reduce(math.max),
  );
}

/// Whether [a] and [b] run the same way, share most of their height, and
/// overlap or touch along the line.
bool _sameLineTouch(PdfQuad a, PdfQuad b) {
  final frame = (along: _along(a), up: _up(a));
  final other = _along(b);
  // Text in another direction is another line.
  if ((frame.along.x * other.y - frame.along.y * other.x).abs() > 0.05 ||
      _dot(frame.along, other) < 0) {
    return false;
  }
  final ea = _extent(a, frame), eb = _extent(b, frame);
  final shared = math.min(ea.top, eb.top) - math.max(ea.bottom, eb.bottom);
  final height = math.min(ea.top - ea.bottom, eb.top - eb.bottom);
  if (height <= 0 || shared < height / 2) return false;
  final gap = math.max(ea.from, eb.from) - math.min(ea.to, eb.to);
  return gap <= markupTouchTolerance;
}

/// One quad per group of quads that touch on a line, in reading order.
List<PdfQuad> _mergeLines(List<PdfQuad> quads) {
  final groups = <List<PdfQuad>>[];
  for (final quad in quads) {
    final joined = [
      for (final group in groups)
        if (group.any((q) => _sameLineTouch(q, quad))) group,
    ];
    final group = [quad, for (final g in joined) ...g];
    groups
      ..removeWhere(joined.contains)
      ..add(group);
  }
  final first = quads.first;
  final up = _up(first), along = _along(first);
  final merged = [for (final group in groups) _union(group)]
    ..sort((a, b) => _readingOrder(a, b, up, along));
  return merged;
}

/// The quad around [group], in the frame of its first quad.
PdfQuad _union(List<PdfQuad> group) {
  if (group.length == 1) return group.single;
  final frame = (along: _along(group.first), up: _up(group.first));
  var from = double.infinity, to = -double.infinity;
  var bottom = double.infinity, top = -double.infinity;
  for (final quad in group) {
    final e = _extent(quad, frame);
    from = math.min(from, e.from);
    to = math.max(to, e.to);
    bottom = math.min(bottom, e.bottom);
    top = math.max(top, e.top);
  }
  PdfPoint at(double x, double y) => PdfPoint(
    frame.along.x * x + frame.up.x * y,
    frame.along.y * x + frame.up.y * y,
  );
  return PdfQuad(at(from, top), at(to, top), at(from, bottom), at(to, bottom));
}

/// Top line first, then along the line.
int _readingOrder(PdfQuad a, PdfQuad b, PdfPoint up, PdfPoint along) {
  PdfPoint centre(PdfQuad q) => PdfPoint(
    (q.p1.x + q.p2.x + q.p3.x + q.p4.x) / 4,
    (q.p1.y + q.p2.y + q.p3.y + q.p4.y) / 4,
  );
  final ca = centre(a), cb = centre(b);
  final ha = a.p1.x == a.p3.x && a.p1.y == a.p3.y
      ? 0
      : math.sqrt(math.pow(a.p1.x - a.p3.x, 2) + math.pow(a.p1.y - a.p3.y, 2));
  final dy = _dot(cb, up) - _dot(ca, up);
  // Within half a line height, the same line: order along it.
  if (dy.abs() > ha / 2) return dy > 0 ? 1 : -1;
  return _dot(ca, along).compareTo(_dot(cb, along));
}
