// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';

import 'package:doxa_core/doxa_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';
import '../reader/reader_controller.dart';
import 'lasso_menu.dart' show FollowView;
import 'markup_menu.dart' show FloatingBarLayout;

/// [annotation] locked or unlocked (FR-ANNO-008): only its `/F` Locked bit
/// and its date change, which a locked annotation allows.
Annotation withLock(
  Annotation annotation, {
  required bool locked,
  required DateTime now,
}) {
  final flags = locked
      ? annotation.flags | Annotation.lockedFlag
      : annotation.flags & ~Annotation.lockedFlag;
  return switch (annotation) {
    final InkAnnotation a => a.copyWith(flags: flags, modified: now),
    final TextNote a => a.copyWith(flags: flags, modified: now),
    final TextMarkup a => a.copyWith(flags: flags, modified: now),
    final ShapeAnnotation a => a.copyWith(flags: flags, modified: now),
    final StampAnnotation a => a.copyWith(flags: flags, modified: now),
    final TextBoxAnnotation a => a.copyWith(flags: flags, modified: now),
    final OtherAnnotation a => a.copyWith(flags: flags, modified: now),
  };
}

/// One undo step that locks or unlocks [annotations]; null when none of
/// them changes.
AnnotationCommand? lockCommand(
  Iterable<Annotation> annotations, {
  required bool locked,
  required DateTime now,
}) {
  final changes = [
    for (final a in annotations)
      if (a.isLocked != locked)
        UpdateAnnotation(
          before: a,
          after: withLock(a, locked: locked, now: now),
        ),
  ];
  if (changes.isEmpty) return null;
  return changes.length == 1 ? changes.single : CommandGroup(changes);
}

/// The menu of a tapped locked ink annotation or stamp (FR-ANNO-008): the
/// lasso never selects it, so this is where it is unlocked. It follows the
/// annotation while the view moves and closes once it is unlocked or gone.
/// Whether a tap on [a], once locked, opens [LockedAnnotationMenu]: ink,
/// stamps and shapes, which the lasso would otherwise select.
bool lockedMenuFor(Annotation a) =>
    a is InkAnnotation ||
    a is StampAnnotation ||
    a is ShapeAnnotation ||
    a is TextBoxAnnotation;

class LockedAnnotationMenu extends StatelessWidget {
  const LockedAnnotationMenu({
    super.key,
    required this.reader,
    required this.page,
    required this.id,
    required this.apply,
    required this.onClose,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final ReaderController reader;
  final int page;
  final String id;
  final Future<void> Function(AnnotationCommand) apply;
  final VoidCallback onClose;
  final DateTime Function() clock;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FollowView(
      view: reader.repaint,
      builder: (context) {
        final ink = switch (reader.annotations.page(page)[id]) {
          final a? when a.isLocked && lockedMenuFor(a) => a,
          _ => null,
        };
        final rect = ink == null ? null : reader.documentRect(page, ink.rect);
        if (ink == null || rect == null) {
          // Unlocked or gone, as by an undo: the reader lets the menu go,
          // or its next tap would only close this hidden menu (#316).
          if (ink == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => onClose());
          }
          return const SizedBox.shrink();
        }
        final screen = Rect.fromPoints(
          (rect.topLeft - reader.offset) * reader.zoom,
          (rect.bottomRight - reader.offset) * reader.zoom,
        );
        return CustomSingleChildLayout(
          delegate: FloatingBarLayout(screen, MediaQuery.paddingOf(context)),
          child: Material(
            key: const ValueKey('locked-menu'),
            elevation: 4,
            borderRadius: BorderRadius.circular(24),
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(TablerIcons.lockOpen),
                    tooltip: l10n.annotationUnlock,
                    onPressed: () {
                      onClose();
                      final command = lockCommand(
                        [ink],
                        locked: false,
                        now: clock(),
                      );
                      if (command != null) unawaited(apply(command));
                    },
                  ),
                  IconButton(
                    icon: const Icon(TablerIcons.x),
                    tooltip: l10n.selectionClose,
                    onPressed: onClose,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
