// SPDX-License-Identifier: GPL-3.0-or-later

/// Ink pipeline of Doxa PDF: stroke model, optional arc-length smoothing,
/// pressure-to-width mapping, variable-width outlines, hit testing, grouping,
/// erasing and text snapping. Pure Dart. See docs/plan/03-architecture.md §6.
library;

export 'src/arc_smooth.dart';
export 'src/hit_testing.dart';
export 'src/incremental_stroke.dart';
export 'src/ink_sample.dart';
export 'src/lasso.dart';
export 'src/outline.dart';
export 'src/pen_nib.dart';
export 'src/pressure_curve.dart';
export 'src/resampling.dart';
export 'src/shape_recognition.dart';
export 'src/stroke_grouping.dart';
export 'src/stroke_shapes.dart';
export 'src/text_snapping.dart';

/// Name of this package, used by smoke tests until real APIs land.
const String packageName = 'doxa_ink';
