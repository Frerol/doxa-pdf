// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../src/icons/tabler_icons.g.dart';

String favoriteLabel(AppLocalizations l10n, bool favorite) =>
    favorite ? l10n.removeFromFavorites : l10n.addToFavorites;

class FavoriteButton extends StatelessWidget {
  const FavoriteButton({
    super.key,
    required this.favorite,
    required this.onPressed,
    this.foregroundColor,
  });

  final bool favorite;
  final VoidCallback? onPressed;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const FavoriteStar(filled: false),
    selectedIcon: const FavoriteStar(filled: true),
    isSelected: favorite,
    color: foregroundColor,
    tooltip: favoriteLabel(AppLocalizations.of(context), favorite),
    onPressed: onPressed,
  );
}

class FavoriteStar extends StatelessWidget {
  const FavoriteStar({super.key, required this.filled});

  final bool filled;

  /// The outlined star, or Tabler's filled one, so the shape tells the
  /// state (ADR-0014).
  @override
  Widget build(BuildContext context) =>
      Icon(filled ? TablerIconsFilled.star : TablerIcons.star);
}
