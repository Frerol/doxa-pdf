// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/gestures.dart';

import '../reader/reader_view.dart';

/// Sends the pointers on the page to the first of [inputs] that takes
/// them: each tool kind has its own input (markup, pens…). A press on what
/// a [GrabbingInput] has on the page goes to it first, whatever the tool.
final class ToolInput implements GrabbingInput, PanningInput {
  ToolInput(this.inputs);

  final List<PageInput> inputs;
  PageInput? _current;

  @override
  bool accepts(PointerDeviceKind kind) => inputs.any((i) => i.accepts(kind));

  Iterable<GrabbingInput> get _grabbing => inputs.whereType<GrabbingInput>();

  @override
  bool grabs(Offset position, PointerDeviceKind kind) =>
      _grabbing.any((i) => i.grabs(position, kind));

  @override
  bool get panning => switch (_current) {
    final PanningInput input => input.panning,
    _ => false,
  };

  @override
  void letGo() {
    for (final input in _grabbing) {
      input.letGo();
    }
  }

  @override
  void start(PageSample sample, PointerDeviceKind kind) {
    _current?.cancel();
    final input = _current =
        _grabbing.where((i) => i.grabs(sample.position, kind)).firstOrNull ??
        inputs.where((i) => i.accepts(kind)).firstOrNull;
    for (final other in _grabbing) {
      if (!identical(other, input)) other.letGo();
    }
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
