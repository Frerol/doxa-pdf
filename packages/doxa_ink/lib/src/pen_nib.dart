// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:math' as math;

/// The pen types of the pen style panel (`docs/plan/05-ux-design.md` §7):
/// nib shapes that change how the width follows the stylus pressure.
enum PenNib {
  /// A little thinner under a light touch, never hairline.
  ballpoint,

  /// From hairline to full width: the most pressure-sensitive.
  fountain,

  /// Almost constant, like a felt tip.
  marker,
}

/// The stored pressure (0 to 1, the share of the full width a sample gets,
/// see `strokeWidths`) of a digitizer [pressure] (0 to 1) under [nib].
/// Full pressure always gives the full width; NaN counts as half pressure.
double nibPressure(PenNib nib, double pressure) {
  final p = pressure.isNaN ? 0.5 : pressure.clamp(0.0, 1.0);
  return switch (nib) {
    PenNib.ballpoint => 0.55 + 0.45 * p,
    PenNib.fountain => math.pow(p, 1.6).toDouble(),
    PenNib.marker => 0.85 + 0.15 * p,
  };
}
