import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../sim/preset.dart';
import '../sim/start_conditions.dart';
import 'ore_words.dart';
import 'preset_preview.dart';

/// The size of a card's picture, the shape of the previews' land.
const _cardWidth = presetPreviewWidth;
const _cardHeight = presetPreviewHeight;

/// The gap between cards, and the padding around the form.
const _gap = 12.0;
const _padding = 16.0;

/// The widest the form grows: four cards to a row.
const _maxWidth = 4 * _cardWidth + 3 * _gap + 2 * _padding;

/// The form that picks the land before the creation: a card with the picture
/// of each preset, none picked at first. Once a card is picked its settings
/// show under the cards: water, forest and mountains, as they are at first;
/// the ores the preset has, all of them on; and fire, on. An ore the preset
/// lays only with more mountains stays off, and cannot be pressed, until
/// the mountains are set to more.
class StartForm extends StatefulWidget {
  const StartForm({
    super.key,
    required this.onCreate,
    this.unreadableMovedTo,
    this.previews,
  });

  /// The preview cache; null uses the application-lifetime shared cache.
  final PresetPreviews? previews;

  /// Called with the chosen conditions when «Create» is pressed.
  final ValueChanged<StartConditions> onCreate;

  /// Where the previous, unreadable world was put away, or `null`.
  final String? unreadableMovedTo;

  @override
  State<StartForm> createState() => _StartFormState();
}

class _StartFormState extends State<StartForm> {
  PresetPreviews get _previews => widget.previews ?? presetPreviews;
  PresetImages? _images;
  bool _previewFailed = false;
  Preset? _preset;
  Amount _water = Amount.usual;
  Amount _forest = Amount.usual;
  Amount _mountains = Amount.usual;
  Set<Ore> _ores = {};
  bool _fire = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _useImages();
  }

  @override
  void didUpdateWidget(StartForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.previews ?? presetPreviews) != _previews) {
      _releaseImages();
      _useImages();
    }
  }

  void _useImages() {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    if (_images?.pixelRatio == ratio) return;
    _releaseImages();
    final images = _images = _previews.acquireImages(ratio);
    images.addListener(_imagesChanged);
    _previewFailed = false;
    unawaited(_preparePreviews());
  }

  void _imagesChanged() => setState(() {
    if (_images!.isReady) _previewFailed = false;
  });

  Future<void> _preparePreviews() async {
    final images = _images!;
    if (images.isReady) return;
    var failed = false;
    try {
      await images.prepare();
      // A failed preview must not prevent choosing and creating a world.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      failed = true;
    }
    if (mounted && identical(images, _images)) {
      setState(() => _previewFailed = failed);
    }
  }

  void _releaseImages() {
    final images = _images;
    if (images == null) return;
    images.removeListener(_imagesChanged);
    images.release();
    _images = null;
  }

  @override
  void dispose() {
    _releaseImages();
    super.dispose();
  }

  /// Picks [p]; another preset than the one picked starts from its own
  /// settings, ores and fire.
  void _choose(Preset p) {
    if (p == _preset) return;
    setState(() {
      _preset = p;
      _water = Amount.usual;
      _forest = Amount.usual;
      _mountains = Amount.usual;
      _ores = {...StartConditions.of(p).ores};
      _fire = true;
    });
  }

  void _create(Preset p) => widget.onCreate(
    StartConditions(
      preset: p,
      water: _water,
      forest: _forest,
      mountains: _mountains,
      ores: {..._ores},
      fire: _fire,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final unreadable = widget.unreadableMovedTo;
    final preset = _preset;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxWidth),
        child: ListView(
          padding: const EdgeInsets.all(_padding),
          children: [
            if (unreadable != null) ...[
              Text(
                words.worldUnreadable(unreadable),
                style: TextStyle(color: theme.colorScheme.error),
              ),
              const SizedBox(height: 12),
            ],
            if (_previewFailed)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () {
                    setState(() => _previewFailed = false);
                    unawaited(_preparePreviews());
                  },
                  child: Text(words.worldPreviewRetry),
                ),
              ),
            Wrap(
              spacing: _gap,
              runSpacing: _gap,
              children: [
                for (final p in Preset.values)
                  _PresetCard(
                    key: Key('preset-${p.name}'),
                    name: _presetName(words, p),
                    image: _images?.imageOf(p),
                    loading: !_previewFailed,
                    chosen: p == preset,
                    onTap: () => _choose(p),
                  ),
              ],
            ),
            if (preset != null) ..._settings(words, theme, preset),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: preset == null ? null : () => _create(preset),
                child: Text(words.worldCreate),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The settings of [preset], shown once it is picked.
  List<Widget> _settings(AppLocalizations words, ThemeData theme, Preset p) {
    final spec = presetSpecs[p]!;
    final alwaysFire = spec.alwaysFire;
    final presetOres = StartConditions.of(p).ores;
    // Whether the preset lays any of [o] at the mountains chosen.
    bool lays(Ore o) =>
        _mountains == Amount.more ||
        spec.deposits.any((d) => d.ore == o && !d.withMountainsOnly);
    return [
      const SizedBox(height: 20),
      _AmountSetting(
        key: const Key('amount-water'),
        title: words.worldWaterTitle,
        value: _water,
        onChanged: (a) => setState(() => _water = a),
      ),
      _AmountSetting(
        key: const Key('amount-forest'),
        title: words.worldForestTitle,
        value: _forest,
        onChanged: (a) => setState(() => _forest = a),
      ),
      _AmountSetting(
        key: const Key('amount-mountains'),
        title: words.worldMountainsTitle,
        value: _mountains,
        onChanged: (a) => setState(() => _mountains = a),
      ),
      Text(words.worldOresTitle, style: theme.textTheme.titleSmall),
      const SizedBox(height: 6),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final o in Ore.values)
            if (presetOres.contains(o))
              FilterChip(
                label: Text(oreName(words, o)),
                selected: _ores.contains(o) && lays(o),
                onSelected: lays(o)
                    ? (on) => setState(() {
                        if (on) {
                          _ores.add(o);
                        } else {
                          _ores.remove(o);
                        }
                      })
                    : null,
              ),
        ],
      ),
      const SizedBox(height: 8),
      // The volcano gives fire whatever is chosen, so its switch stays on.
      SwitchListTile(
        key: const Key('world-fire'),
        contentPadding: EdgeInsets.zero,
        title: Text(words.worldFire),
        subtitle: alwaysFire ? Text(words.worldFireAlwaysOn) : null,
        value: _fire || alwaysFire,
        onChanged: alwaysFire ? null : (on) => setState(() => _fire = on),
      ),
    ];
  }
}

/// A preset's card: the picture of its land and its name, outlined in the
/// theme's colour when [chosen].
class _PresetCard extends StatelessWidget {
  const _PresetCard({
    super.key,
    required this.name,
    required this.image,
    required this.loading,
    required this.chosen,
    required this.onTap,
  });

  final String name;
  final ui.Image? image;
  final bool loading;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final radius = BorderRadius.circular(presetPreviewRadius);
    return SizedBox(
      width: _cardWidth,
      child: Semantics(
        button: true,
        selected: chosen,
        label: name,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          // The label above reads for the card; the name needs no second
          // reading.
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: chosen
                        ? Border.all(color: colors.primary, width: 3)
                        : Border.all(color: colors.outlineVariant),
                  ),
                  child: ClipRRect(
                    // The image already has the former per-draw rounded clip.
                    clipBehavior: image == null ? Clip.antiAlias : Clip.none,
                    borderRadius: radius,
                    child: image != null
                        ? RawImage(
                            image: image,
                            width: _cardWidth,
                            height: _cardHeight,
                            fit: BoxFit.fill,
                          )
                        : SizedBox(
                            width: _cardWidth,
                            height: _cardHeight,
                            child: loading
                                ? const Center(
                                    child: SizedBox.square(
                                      dimension: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 4, 2, 2),
                  child: Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: chosen
                        ? theme.textTheme.bodyMedium?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                          )
                        : theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One of the three settings: its title over three steps, less, as it is
/// and more.
class _AmountSetting extends StatelessWidget {
  const _AmountSetting({
    required super.key,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final Amount value;
  final ValueChanged<Amount> onChanged;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          SegmentedButton<Amount>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: Amount.less,
                label: Text(words.worldAmountLess),
              ),
              ButtonSegment(
                value: Amount.usual,
                label: Text(words.worldAmountUsual),
              ),
              ButtonSegment(
                value: Amount.more,
                label: Text(words.worldAmountMore),
              ),
            ],
            selected: {value},
            onSelectionChanged: (s) => onChanged(s.single),
          ),
        ],
      ),
    );
  }
}

/// The name of [p] in the language of [w].
String _presetName(AppLocalizations w, Preset p) => switch (p) {
  Preset.taiga => w.worldPresetTaiga,
  Preset.jungle => w.worldPresetJungle,
  Preset.highlands => w.worldPresetHighlands,
  Preset.midlands => w.worldPresetMidlands,
  Preset.steppe => w.worldPresetSteppe,
  Preset.desert => w.worldPresetDesert,
  Preset.lakeland => w.worldPresetLakeland,
  Preset.tundra => w.worldPresetTundra,
  Preset.broadleaf => w.worldPresetBroadleaf,
  Preset.savanna => w.worldPresetSavanna,
  Preset.marsh => w.worldPresetMarsh,
  Preset.archipelago => w.worldPresetArchipelago,
  Preset.drySubtropics => w.worldPresetDrySubtropics,
  Preset.delta => w.worldPresetDelta,
  Preset.volcanicIsland => w.worldPresetVolcanicIsland,
};

/// The name of [o] in the language of [w].
