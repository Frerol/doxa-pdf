// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/gestures.dart';

import '../reader/reader_view.dart';

/// Sends the pointers on the page to the first of [inputs] that takes
/// them: each tool kind has its own input (markup, pens…).
final class ToolInput implements PageInput {
  ToolInput(this.inputs);

  final List<PageInput> inputs;
  PageInput? _current;

  @override
  bool accepts(PointerDeviceKind kind) => inputs.any((i) => i.accepts(kind));

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    _current?.cancel();
    final input = _current = inputs.where((i) => i.accepts(kind)).firstOrNull;
    input?.start(sample, kind);
  }

  @override
  void update(PageSample sample) => _current?.update(sample);

  @override
  void end() {
    _current?.end();
    _current = null;
  }

  @override
  void cancel() {
    _current?.cancel();
    _current = null;
  }
}
