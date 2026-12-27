import 'dart:typed_data';

import 'generation_models.dart';

enum ImagePurpose { base, precise, vibe }

enum ReferenceType {
  character('角色', 'Character'),
  style('画风', 'Style'),
  combined('角色与画风', 'Character & style'),
  outfit('服装', 'Outfit');

  const ReferenceType(this.zh, this.en);
  final String zh;
  final String en;

  bool get hasCharacter => this == character || this == combined;

  String caption({required bool v5, required bool sameOutfit}) =>
      switch (this) {
        character => v5 && sameOutfit ? 'character_mainoutfit' : 'character',
        style => 'style',
        combined =>
          v5 && !sameOutfit ? 'character&style_anyoutfit' : 'character&style',
        outfit => 'costume',
      };
}

/// Working images only live in the studio. They never enter presets, AI
/// conversion requests, portable backups or Drive library snapshots.
class StudioImage {
  const StudioImage({
    required this.bytes,
    required this.name,
    required this.purpose,
    required this.strength,
    this.noise = 0,
    this.colorCorrect = true,
    this.type = ReferenceType.character,
    this.sameOutfit = false,
    this.fidelity = 1,
    this.information = 1,
    this.enabled = true,
    this.encodedFor,
  });

  final Uint8List bytes;
  final String name;
  final ImagePurpose purpose;
  final double strength;
  final double noise;
  final bool colorCorrect;
  final ReferenceType type;
  final bool sameOutfit;
  final double fidelity;
  final double information;
  final bool enabled;

  /// Encoded vibes are model-specific binary vectors, never source pixels.
  final NaiModel? encodedFor;

  StudioImage copyWith({
    double? strength,
    double? noise,
    bool? colorCorrect,
    ReferenceType? type,
    bool? sameOutfit,
    double? fidelity,
    double? information,
    bool? enabled,
  }) => StudioImage(
    bytes: bytes,
    name: name,
    purpose: purpose,
    strength: strength ?? this.strength,
    noise: noise ?? this.noise,
    colorCorrect: colorCorrect ?? this.colorCorrect,
    type: type ?? this.type,
    sameOutfit: sameOutfit ?? this.sameOutfit,
    fidelity: fidelity ?? this.fidelity,
    information: information ?? this.information,
    enabled: enabled ?? this.enabled,
    encodedFor: encodedFor,
  );
}

class StudioImages {
  const StudioImages({this.items = const [], this.normalize = true});

  final List<StudioImage> items;
  final bool normalize;

  Iterable<StudioImage> get active => items.where((e) => e.enabled);
  StudioImage? get base =>
      active.where((e) => e.purpose == ImagePurpose.base).firstOrNull;
  List<StudioImage> get precise =>
      active.where((e) => e.purpose == ImagePurpose.precise).toList();
  List<StudioImage> get vibes =>
      active.where((e) => e.purpose == ImagePurpose.vibe).toList();

  StudioImages withItems(Iterable<StudioImage> next) =>
      StudioImages(items: List.unmodifiable(next), normalize: normalize);

  StudioImages add(StudioImage image) => withItems([
    for (final entry in items)
      if (image.purpose != ImagePurpose.base ||
          entry.purpose != ImagePurpose.base)
        entry,
    image,
  ]);

  StudioImages replace(StudioImage current, StudioImage? next) => withItems([
    for (final item in items)
      if (item != current) item else ?next,
  ]);

  static bool allowsPrecise(NaiModel model) =>
      model.isV5 || model == NaiModel.v45Full || model == NaiModel.v45Curated;

  String? problem(GenerationConfig config, bool zh) {
    final model = config.model;
    if (precise.isNotEmpty) {
      if (precise.length > 16) {
        return zh
            ? '一次最多启用 16 张精准参考图。'
            : 'Enable at most 16 precise references.';
      }
      if (vibes.isNotEmpty) {
        return zh
            ? '精准参考和风格迁移不能同时使用，请关闭其中一组。'
            : 'Disable either Precise Reference or Vibe Transfer.';
      }
      if (!allowsPrecise(model)) {
        return zh
            ? '精准参考需要 V4.5 或 V5。'
            : 'Precise Reference requires V4.5 or V5.';
      }
      if (config.isV5Medium) {
        return zh
            ? '精准参考需要 V5 High，请切换档位或关闭参考图。'
            : 'Use High effort or disable Precise Reference.';
      }
      if (!model.isV5 && precise.any((e) => e.type == ReferenceType.outfit)) {
        return zh ? '服装参考仅支持 V5。' : 'Outfit reference requires V5.';
      }
    }
    if (vibes.isNotEmpty) {
      if (model.isV5) {
        return zh
            ? '风格迁移需要 V3、V4 或 V4.5。'
            : 'Vibe Transfer requires V3, V4 or V4.5.';
      }
      if (vibes.length > 16) {
        return zh ? '一次最多启用 16 张风格图。' : 'Enable at most 16 vibes.';
      }
      if (vibes.any((e) => e.encodedFor != null && e.encodedFor != model)) {
        return zh
            ? '已编码的风格与当前模型不匹配，请切换模型或移除。'
            : 'This encoded vibe belongs to a different model.';
      }
    }
    for (final item in active) {
      final preciseImage = item.purpose == ImagePurpose.precise;
      final max = preciseImage && model.isV5 ? 5 : 1;
      if (item.bytes.isEmpty ||
          !item.strength.isFinite ||
          item.strength < (preciseImage ? -max : 0) ||
          item.strength > max ||
          [
            item.noise,
            item.fidelity,
            item.information,
          ].any((v) => !v.isFinite || v < 0 || v > 1)) {
        return zh
            ? '请检查「${item.name}」及其强度范围。'
            : 'Check the image and strength of “${item.name}”.';
      }
    }
    return null;
  }

  int extraPerImage(NaiModel model) =>
      precise.length * 5 +
      (model.isV4Family ? (vibes.length - 4).clamp(0, 12) * 2 : 0);

  List<double> vibeWeights(NaiModel model) {
    final strengths = vibes.map((e) => e.strength).toList();
    final sum = strengths.fold<double>(0, (a, b) => a + b);
    if (!normalize || !model.isV4Family || sum <= 1) return strengths;
    return strengths.map((v) => v / sum).toList();
  }
}
