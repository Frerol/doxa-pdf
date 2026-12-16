// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

/// The keyboard after a pen touch (#315).
///
/// On Android 14+ the keyboard app is told which tool last touched the
/// window, and after a pen it may switch to its handwriting mode and show no
/// keyboard at all (Gboard does). An app cannot change that tool, so a note
/// opened or tapped with the pen gets no keyboard until a finger touches it.
/// The spike on the reference tablet (Android 16, Gboard) found no way
/// around it: clearing the editor's handwriting flag, turning off the
/// view's auto handwriting and injecting a finger tap all failed.
final class PenKeyboard {
  PenKeyboard._();

  /// The kind of the last pointer that went up anywhere in the app, as the
  /// keyboard app sees it. Null until [install].
  static final ValueNotifier<PointerDeviceKind?> lastUp = ValueNotifier(null);

  static bool _installed = false;

  /// Starts following [lastUp]; later calls do nothing.
  static void install() {
    if (_installed) return;
    _installed = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_route);
  }

  static void _route(PointerEvent event) {
    if (event is PointerUpEvent) lastUp.value = event.kind;
  }

  /// Whether the last touch was a pen, after which the keyboard may not
  /// show.
  static bool get afterPen => switch (lastUp.value) {
    PointerDeviceKind.stylus || PointerDeviceKind.invertedStylus => true,
    _ => false,
  };

  /// Shows the keyboard again after a finger touch. The keyboard app keeps
  /// the pen's mode while it counts as shown, and drops a plain request to
  /// show it, so it is hidden first.
  static Future<void> reshow() async {
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    // Lets the hide reach the system before the show.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
  }
}
