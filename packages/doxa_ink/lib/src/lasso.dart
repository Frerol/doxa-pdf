// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';

/// Tests an implicitly closed polygon with the even-odd rule. Crossings
/// use half-open edges so a ray through a vertex counts it only once.
bool polygonContains(List<PdfPoint> polygon, PdfPoint point) {
  if (polygon.length < 3) return false;
  var inside = false;
  var previous = polygon.last;
  for (final current in polygon) {
    if ((current.y > point.y) != (previous.y > point.y)) {
      final (low, high) = current.y < previous.y
          ? (current, previous)
          : (previous, current);
      final crossing =
          low.x + (point.y - low.y) / (high.y - low.y) * (high.x - low.x);
      if (point.x < crossing) inside = !inside;
    }
    previous = current;
  }
  return inside;
}

/// Whether at least [share] of the sample [points] are in [lasso].
bool lassoSelects(
  List<PdfPoint> lasso,
  List<PdfPoint> points, {
  double share = 0.5,
}) {
  if (!share.isFinite || share < 0 || share > 1) {
    throw ArgumentError.value(share, 'share', 'Must be in [0, 1]');
  }
  if (points.isEmpty || lasso.length < 3) return false;
  if (share == 0) return true;
  var inside = 0;
  for (final point in points) {
    if (polygonContains(lasso, point) && ++inside / points.length >= share) {
      return true;
    }
  }
  return false;
}
