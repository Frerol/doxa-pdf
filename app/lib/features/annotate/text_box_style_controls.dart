// SPDX-License-Identifier: GPL-3.0-or-later

part of 'preset_style_panel.dart';

/// Font, size and background controls shared by presets and selected boxes.
class TextBoxStyleControls extends StatefulWidget {
  const TextBoxStyleControls({
    super.key,
    required this.fonts,
    required this.font,
    required this.fontSize,
    required this.fill,
    required this.onFontChanged,
    required this.onFontSizeChanged,
    required this.onFillChanged,
    this.labels,
    this.commitSizeOnRelease = false,
  });

  /// Whether a slide of the size reports only where it ends, one step to
  /// undo.
  final bool commitSizeOnRelease;
  final TextBoxFonts fonts;
  final String font;
  final double fontSize;
  final int? fill;
  final ValueChanged<String> onFontChanged;
  final ValueChanged<double> onFontSizeChanged;
  final ValueChanged<int?> onFillChanged;
  final StudyColourLabels? labels;

  @override
  State<TextBoxStyleControls> createState() => _TextBoxStyleControlsState();
}

class _TextBoxStyleControlsState extends State<TextBoxStyleControls> {
  late Future<void> _loaded;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(TextBoxStyleControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.font != widget.font || oldWidget.fonts != widget.fonts) {
      _load();
    }
  }

  void _load() {
    _loaded = _bundledFont(widget.font) == null
        ? widget.fonts.loadFamily(widget.font)
        : Future.value();
  }

  Future<void> _pickFont() async {
    final family = await showDialog<String>(
      context: context,
      builder: (context) =>
          _FontPicker(fonts: widget.fonts, selected: widget.font),
    );
    if (mounted && family != null) widget.onFontChanged(family);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final font = widget.font;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Text(l10n.textBoxFont, style: Theme.of(context).textTheme.labelLarge),
        FutureBuilder<void>(
          future: _loaded,
          builder: (context, snapshot) => OutlinedButton(
            key: const ValueKey('text-box-font'),
            onPressed: _pickFont,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _FontName(fonts: widget.fonts, family: font),
                if (snapshot.connectionState == ConnectionState.done &&
                    _bundledFont(font) == null &&
                    !widget.fonts.isReady(font))
                  Text(l10n.textBoxFontMissing),
              ],
            ),
          ),
        ),
        StyleValueSlider.fontSize(
          value: widget.fontSize,
          commitOnRelease: widget.commitSizeOnRelease,
          onChanged: widget.onFontSizeChanged,
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final size in [8, 10, 12, 14, 18, 24, 36, 48, 72])
              ChoiceChip(
                label: Text('$size'),
                selected: widget.fontSize == size,
                onSelected: (_) => widget.onFontSizeChanged(size.toDouble()),
              ),
          ],
        ),
        StyleFillSection(
          title: l10n.textBoxBackground,
          fill: widget.fill,
          labels: widget.labels,
          onPick: widget.onFillChanged,
          keyPrefix: 'text-box-fill-',
        ),
      ],
    );
  }
}

TextFont? _bundledFont(String family) =>
    TextFont.values.where((font) => font.family == family).firstOrNull;

class _FontName extends StatelessWidget {
  const _FontName({required this.fonts, required this.family});

  final TextBoxFonts fonts;
  final String family;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bundled = _bundledFont(family);
    return Text(
      switch (bundled) {
        TextFont.sans => l10n.textBoxFontSans,
        TextFont.serif => l10n.textBoxFontSerif,
        TextFont.mono => l10n.textBoxFontMono,
        null => family,
      },
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamily: bundled != null || fonts.isReady(family)
            ? fonts.paintFamily(family)
            : null,
      ),
    );
  }
}

class _FontPicker extends StatefulWidget {
  const _FontPicker({required this.fonts, required this.selected});

  final TextBoxFonts fonts;
  final String selected;

  @override
  State<_FontPicker> createState() => _FontPickerState();
}

class _FontPickerState extends State<_FontPicker> {
  late final _families = widget.fonts.systemFamilies();

  Widget _row(String family) {
    final selected = family == widget.selected;
    return ListTile(
      key: ValueKey('text-box-font-$family'),
      selected: selected,
      trailing: selected ? const Icon(TablerIcons.check) : null,
      onTap: () => Navigator.pop(context, family),
      title: _bundledFont(family) != null
          ? _FontName(fonts: widget.fonts, family: family)
          : _SystemFontName(fonts: widget.fonts, family: family),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Dialog(
      child: SizedBox(
        width: 360,
        height: 420,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                l10n.textBoxFont,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Expanded(
              child: FutureBuilder<List<String>>(
                future: _families,
                builder: (context, snapshot) {
                  final families = snapshot.data ?? const [];
                  final bundledCount = TextFont.values.length;
                  final loading =
                      snapshot.connectionState == ConnectionState.waiting;
                  return ListView.builder(
                    scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                    itemCount:
                        bundledCount +
                        (loading
                            ? 1
                            : families.isEmpty
                            ? 0
                            : 1 + families.length),
                    itemBuilder: (context, index) {
                      if (index < bundledCount) {
                        return _row(TextFont.values[index].family);
                      }
                      if (index == bundledCount) {
                        return loading
                            ? const Center(child: CircularProgressIndicator())
                            : ListTile(title: Text(l10n.textBoxSystemFonts));
                      }
                      return _row(families[index - bundledCount - 1]);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SystemFontName extends StatefulWidget {
  const _SystemFontName({required this.fonts, required this.family});

  final TextBoxFonts fonts;
  final String family;

  @override
  State<_SystemFontName> createState() => _SystemFontNameState();
}

class _SystemFontNameState extends State<_SystemFontName> {
  late final _loaded = widget.fonts.loadFamily(widget.family);

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _loaded,
    builder: (context, _) =>
        _FontName(fonts: widget.fonts, family: widget.family),
  );
}

class _TextBoxPreview extends StatelessWidget {
  const _TextBoxPreview({
    required this.fonts,
    required this.family,
    required this.size,
    required this.colour,
    required this.fill,
    required this.opacity,
  });

  final TextBoxFonts fonts;
  final String family;
  final double size;
  final Color colour;
  final int? fill;
  final double opacity;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: fonts,
    builder: (context, _) {
      final paintFamily = _bundledFont(family) != null || fonts.isReady(family)
          ? fonts.paintFamily(family)
          : TextFont.sans.family;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: fill == null
                    ? null
                    : Color(fill!).withValues(alpha: opacity),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  'Aa · ${AppLocalizations.of(context).toolStyleSample}',
                  style: TextFont.sans
                      .style(
                        size: size,
                        colour: colour.withValues(alpha: opacity),
                      )
                      .copyWith(fontFamily: paintFamily),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
