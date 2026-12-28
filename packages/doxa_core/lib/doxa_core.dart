// SPDX-License-Identifier: GPL-3.0-or-later

/// Pure Dart domain layer of Doxa PDF: annotation models, geometry,
/// commands and undo/redo.
///
/// This package must not depend on Flutter, so it can be tested with plain
/// `dart test`. See docs/plan/03-architecture.md §2.
library;

export 'src/annotation.dart';
export 'src/annotation_command.dart';
export 'src/annotation_export.dart';
export 'src/annotation_history.dart';
export 'src/annotation_id.dart';
export 'src/annotation_json.dart' show AnnotationJson;
export 'src/annotation_review.dart';
export 'src/font_metrics.dart';
export 'src/geometry.dart';
export 'src/markup_lines.dart';
export 'src/markup_merge.dart';
export 'src/markup_selection.dart';
export 'src/note_page.dart';
export 'src/outline_item.dart';
export 'src/page_transform.dart';
export 'src/pdf_affine.dart';
export 'src/pdf_date.dart';
export 'src/polygon_shapes.dart';
export 'src/stamp_geometry.dart';
export 'src/study_palette.dart';
export 'src/text_layout.dart';

/// Name of this package, used by smoke tests until real APIs land.
const String packageName = 'doxa_core';
