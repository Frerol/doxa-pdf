// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:doxa_core/doxa_core.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';

class NotePageStrip extends StatelessWidget {
  const NotePageStrip({
    super.key,
    required this.afterPage,
    required this.enabled,
    required this.onInsert,
  });

  final String? afterPage;
  final bool enabled;
  final ValueChanged<NotePageStyle> onInsert;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final page = afterPage;
    final hint = page == null ? null : strings.notePageHint(page);
    final names = {
      NotePageStyle.blank: strings.notePageBlank,
      NotePageStyle.ruled: strings.notePageRuled,
      NotePageStyle.grid: strings.notePageGrid,
      NotePageStyle.dotted: strings.notePageDotted,
    };
    return Column(
      children: [
        ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            dragDevices: {
              ...ScrollConfiguration.of(context).dragDevices,
              PointerDeviceKind.mouse,
            },
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                for (final MapEntry(:key, :value) in names.entries)
                  Draggable<NotePageStyle>(
                    data: key,
                    // A sideways gesture can still scroll the strip.
                    affinity: Axis.vertical,
                    maxSimultaneousDrags: enabled ? 1 : 0,
                    dragAnchorStrategy: pointerDragAnchorStrategy,
                    feedback: Transform.translate(
                      offset: const Offset(8, 8),
                      child: _Sheet(style: key),
                    ),
                    child: Semantics(
                      label:
                          '${strings.insertNotePage}. $value.${hint == null ? '' : ' $hint'}',
                      excludeSemantics: true,
                      button: true,
                      enabled: enabled,
                      onTap: enabled ? () => onInsert(key) : null,
                      child: Tooltip(
                        message: value,
                        child: TextButton(
                          onPressed: enabled ? () => onInsert(key) : null,
                          child: Column(
                            children: [
                              _Sheet(style: key),
                              const SizedBox(height: 4),
                              Text(value),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Text(
              hint,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.style});

  final NotePageStyle style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border.all(color: scheme.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: CustomPaint(
          size: const Size(36, 48),
          painter: _NotePatternPainter(style, scheme.outline),
        ),
      ),
    );
  }
}

class _NotePatternPainter extends CustomPainter {
  _NotePatternPainter(this.style, this.color);

  static final _patterns = {
    for (final style in NotePageStyle.values)
      style: notePagePattern(NotePage(width: 360, height: 480, style: style)),
  };

  final NotePageStyle style;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pattern = _patterns[style]!;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2;
    canvas
      ..save()
      ..translate(0, size.height)
      ..scale(size.width / 360, -size.height / 480);
    for (final (start, end) in pattern.lines) {
      canvas.drawLine(Offset(start.x, start.y), Offset(end.x, end.y), paint);
    }
    for (final dot in pattern.dots) {
      canvas.drawCircle(Offset(dot.x, dot.y), notePageDotDiameter, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NotePatternPainter old) =>
      old.style != style || old.color != color;
}
