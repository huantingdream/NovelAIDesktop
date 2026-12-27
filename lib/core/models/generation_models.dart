import 'dart:typed_data';

/// Opus free generation tier policy per image model.
enum OpusFreePolicy {
  /// V4.5 / V4 / V3: truly unlimited free under standard size (<=1024x1024, <=28 steps, 1 sample, no SMEA).
  unlimited,

  /// V5: draws from Opus's auto-recharging free quota pool under standard params; falls back to Anlas once depleted.
  rechargingQuota,
}

enum NaiModel {
  v5Full(
    id: 'nai-diffusion-5-full',
    label: 'NAI Diffusion V5 Full',
    shortLabel: 'V5 Full',
    isV4Family: true,
    paramsVersion: 4,
    opusFreePolicy: OpusFreePolicy.rechargingQuota,
  ),
  v5Curated(
    id: 'nai-diffusion-5-curated',
    label: 'NAI Diffusion V5 Curated',
    shortLabel: 'V5 Curated',
    isV4Family: true,
    paramsVersion: 4,
    opusFreePolicy: OpusFreePolicy.rechargingQuota,
  ),
  v45Full(
    id: 'nai-diffusion-4-5-full',
    label: 'NAI Diffusion V4.5 Full',
    shortLabel: 'V4.5 Full',
    isV4Family: true,
    paramsVersion: 3,
    opusFreePolicy: OpusFreePolicy.unlimited,
  ),
  v45Curated(
    id: 'nai-diffusion-4-5-curated',
    label: 'NAI Diffusion V4.5 Curated',
    shortLabel: 'V4.5 Curated',
    isV4Family: true,
    paramsVersion: 3,
    opusFreePolicy: OpusFreePolicy.unlimited,
  ),
  v4Full(
    id: 'nai-diffusion-4-full',
    label: 'NAI Diffusion V4 Full',
    shortLabel: 'V4 Full',
    isV4Family: true,
    paramsVersion: 3,
    opusFreePolicy: OpusFreePolicy.unlimited,
  ),
  v4Curated(
    id: 'nai-diffusion-4-curated-preview',
    label: 'NAI Diffusion V4 Curated',
    shortLabel: 'V4 Curated',
    isV4Family: true,
    paramsVersion: 3,
    opusFreePolicy: OpusFreePolicy.unlimited,
  ),
  v3Anime(
    id: 'nai-diffusion-3',
    label: 'NAI Diffusion Anime V3',
    shortLabel: 'Anime V3',
    isV4Family: false,
    paramsVersion: 1,
    opusFreePolicy: OpusFreePolicy.unlimited,
  ),
  v3Furry(
    id: 'nai-diffusion-furry-3',
    label: 'NAI Diffusion Furry V3',
    shortLabel: 'Furry V3',
    isV4Family: false,
    paramsVersion: 1,
    opusFreePolicy: OpusFreePolicy.unlimited,
  );

  const NaiModel({
    required this.id,
    required this.label,
    required this.shortLabel,
    required this.isV4Family,
    required this.paramsVersion,
    required this.opusFreePolicy,
  });

  final String id;
  final String label;
  final String shortLabel;
  final bool isV4Family;
  final int paramsVersion;
  final OpusFreePolicy opusFreePolicy;

  bool get isV5 => this == v5Full || this == v5Curated;
  int get maxCharacters => isV5 ? 22 : (isV4Family ? 6 : 0);

  static NaiModel fromIdOrLabel(String raw) {
    final lower = raw.trim().toLowerCase();
    for (final m in values) {
      if (m.id.toLowerCase() == lower ||
          m.label.toLowerCase() == lower ||
          m.shortLabel.toLowerCase() == lower) {
        return m;
      }
    }
    if (lower.contains('4.5') || lower.contains('4-5')) {
      return lower.contains('curated') ? v45Curated : v45Full;
    }
    if (RegExp(r'(?:\bv?5\b|diffusion-5)').hasMatch(lower)) {
      return lower.contains('curated') ? v5Curated : v5Full;
    }
    if (lower.contains('4') && lower.contains('curated')) return v4Curated;
    if (lower.contains('4')) return v4Full;
    if (lower.contains('furry')) return v3Furry;
    if (lower.contains('3')) return v3Anime;
    return v45Full;
  }
}

enum NaiSampler {
  eulerAncestral('k_euler_ancestral', 'Euler Ancestral'),
  euler('k_euler', 'Euler'),
  dpmpp2sAncestral('k_dpmpp_2s_ancestral', 'DPM++ 2S Ancestral'),
  dpmpp2m('k_dpmpp_2m', 'DPM++ 2M'),
  dpmpp2mSde('k_dpmpp_2m_sde', 'DPM++ 2M SDE'),
  dpmppSde('k_dpmpp_sde', 'DPM++ SDE'),
  ddim('ddim_v3', 'DDIM');

  const NaiSampler(this.id, this.label);
  final String id;
  final String label;

  static NaiSampler fromIdOrLabel(String raw) {
    final lower = raw.trim().toLowerCase();
    for (final s in values) {
      if (s.id.toLowerCase() == lower || s.label.toLowerCase() == lower) {
        return s;
      }
    }
    return eulerAncestral;
  }
}

enum NaiNoiseSchedule {
  karras('karras', 'Karras'),
  native('native', 'Native'),
  exponential('exponential', 'Exponential'),
  polyexponential('polyexponential', 'Polyexponential');

  const NaiNoiseSchedule(this.id, this.label);
  final String id;
  final String label;

  static NaiNoiseSchedule fromId(String raw) {
    final lower = raw.trim().toLowerCase();
    for (final s in values) {
      if (s.id == lower || s.label.toLowerCase() == lower) return s;
    }
    return karras;
  }
}

class ResolutionPreset {
  const ResolutionPreset({
    required this.labelZh,
    required this.labelEn,
    required this.width,
    required this.height,
  });

  final String labelZh;
  final String labelEn;
  final int width;
  final int height;
}

const List<ResolutionPreset> kResolutionPresets = [
  ResolutionPreset(
    labelZh: '标准竖图',
    labelEn: 'Portrait',
    width: 832,
    height: 1216,
  ),
  ResolutionPreset(
    labelZh: '标准横图',
    labelEn: 'Landscape',
    width: 1216,
    height: 832,
  ),
  ResolutionPreset(
    labelZh: '标准方图',
    labelEn: 'Square',
    width: 1024,
    height: 1024,
  ),
  ResolutionPreset(
    labelZh: '大竖图',
    labelEn: 'Large Portrait',
    width: 1024,
    height: 1536,
  ),
  ResolutionPreset(
    labelZh: '大横图',
    labelEn: 'Large Landscape',
    width: 1536,
    height: 1024,
  ),
  ResolutionPreset(
    labelZh: '壁纸宽屏',
    labelEn: 'Wallpaper',
    width: 1472,
    height: 896,
  ),
];

class CharacterPrompt {
  const CharacterPrompt({
    this.name = '',
    this.prompt = '',
    this.negative = '',
    this.x = 50,
    this.y = 50,
  });

  final String name;
  final String prompt;
  final String negative;

  /// 0..100 percentage coordinate
  final double x;

  /// 0..100 percentage coordinate
  final double y;

  CharacterPrompt copyWith({
    String? name,
    String? prompt,
    String? negative,
    double? x,
    double? y,
  }) {
    return CharacterPrompt(
      name: name ?? this.name,
      prompt: prompt ?? this.prompt,
      negative: negative ?? this.negative,
      x: (x ?? this.x).clamp(0, 100),
      y: (y ?? this.y).clamp(0, 100),
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'prompt': prompt,
    'negative': negative,
    'x': x,
    'y': y,
  };

  factory CharacterPrompt.fromJson(Map<String, dynamic> json) {
    return CharacterPrompt(
      name: (json['name'] ?? '').toString(),
      prompt: (json['prompt'] ?? '').toString(),
      negative: (json['negative'] ?? '').toString(),
      x: ((json['x'] as num?)?.toDouble() ?? 50).clamp(0, 100),
      y: ((json['y'] as num?)?.toDouble() ?? 50).clamp(0, 100),
    );
  }
}

/// Strategy when generating multiple images (`nSamples > 1`).
enum BatchGenerationMode {
  /// Uses sequential single-image requests when the current subscription &
  /// model qualify for Opus unlimited free generation (0 Anlas); automatically
  /// falls back to native batch whenever credits/quota would be consumed.
  clientFreeFirst,

  /// Always sends a single native batch request (`n_samples: N`), faster but
  /// always consumes Anlas when `N > 1`.
  native,
}

/// Inference effort level for NovelAI Diffusion V5 (`High` = full model,
/// `Medium` = distilled 14-step faster model saving ~42% quota/Anlas).
enum V5Effort { high, medium }

enum V5Quality { light, standard }

/// Only the reusable settings. The base image is attached separately in Studio.
class Img2ImgSettings {
  const Img2ImgSettings({
    this.strength,
    this.noise,
    this.colorCorrect,
    this.extraNoiseSeed,
  });

  final double? strength;
  final double? noise;
  final bool? colorCorrect;
  final int? extraNoiseSeed;

  Map<String, dynamic> toJson() => {
    if (strength != null) 'strength': strength,
    if (noise != null) 'noise': noise,
    if (colorCorrect != null) 'colorCorrect': colorCorrect,
    if (extraNoiseSeed != null) 'extraNoiseSeed': extraNoiseSeed,
  };
}

class GenerationConfig {
  const GenerationConfig({
    this.prompt = '',
    this.negativePrompt = '',
    this.model = NaiModel.v45Full,
    this.v5Effort = V5Effort.high,
    this.v5Quality = V5Quality.standard,
    this.transparentBackground = false,
    this.img2img,
    this.width = 832,
    this.height = 1216,
    this.steps = 28,
    this.scale = 5.0,
    this.cfgRescale = 0.0,
    this.sampler = NaiSampler.eulerAncestral,
    this.noiseSchedule = NaiNoiseSchedule.karras,
    this.nSamples = 1,
    this.batchMode = BatchGenerationMode.clientFreeFirst,
    this.seed,
    this.qualityToggle = true,
    this.ucPreset = 0,
    this.smea = false,
    this.smeaDyn = false,
    this.varietyPlus = false,
    this.useCoords = false,
    this.characters = const [],
  });

  final String prompt;
  final String negativePrompt;
  final NaiModel model;
  final V5Effort v5Effort;
  final V5Quality v5Quality;
  final bool transparentBackground;
  final Img2ImgSettings? img2img;
  final int width;
  final int height;
  final int steps;
  final double scale;
  final double cfgRescale;
  final NaiSampler sampler;
  final NaiNoiseSchedule noiseSchedule;
  final int nSamples;
  final BatchGenerationMode batchMode;

  /// null means random seed
  final int? seed;
  final bool qualityToggle;
  final int ucPreset;
  final bool smea;
  final bool smeaDyn;
  final bool varietyPlus;
  final bool useCoords;
  final List<CharacterPrompt> characters;

  bool get isV5Medium =>
      model == NaiModel.v5Full && v5Effort == V5Effort.medium;

  // Preserve the numeric values used by existing presets. Furry is a V5
  // choice here, so keep it in the draft when switching to an older model.
  static const _v5UcPresets = ['heavy', 'light', 'human', 'none', 'furry'];
  int get effectiveUcPreset =>
      isV5Medium || ucPreset < 0 || ucPreset > (model.isV5 ? 4 : 3)
      ? 0
      : ucPreset;
  String get v5UcPresetId => _v5UcPresets[effectiveUcPreset];

  String get qualitySuffix {
    if (!model.isV5 || !qualityToggle) return '';
    return switch (v5Quality) {
      V5Quality.light => 'very aesthetic, amazing quality, no text',
      V5Quality.standard => 'very aesthetic, masterpiece, no text',
    };
  }

  /// Exact model ID sent to `/ai/generate-image`.
  String get resolvedApiModelId =>
      isV5Medium ? 'nai-diffusion-5-full-medium' : model.id;

  /// Effective step count (V5 Medium is fixed at 14 steps by NovelAI).
  int get effectiveSteps => isV5Medium ? 14 : steps;

  /// Effective sampler (V5 Medium is fixed to Euler Ancestral by NovelAI).
  NaiSampler get effectiveSampler =>
      isV5Medium ? NaiSampler.eulerAncestral : sampler;

  bool get _smeaBlockingFree => !model.isV4Family && (smea || smeaDyn);

  /// Whether a single image with current size/steps/SMEA qualifies for Opus
  /// standard generation (either unlimited on V4.5/V4/V3 or quota on V5).
  bool get isSingleImageOpusStandardEligible =>
      width * height <= 1024 * 1024 &&
      effectiveSteps <= 28 &&
      !_smeaBlockingFree;

  /// Whether a single image qualifies specifically for Opus UNLIMITED free
  /// (0 Anlas & 0 quota — i.e. V4.5 / V4 / V3 standard generation).
  bool get isSingleImageOpusUnlimitedEligible =>
      model.opusFreePolicy == OpusFreePolicy.unlimited &&
      isSingleImageOpusStandardEligible;

  bool get isOpusFreeEligible =>
      width * height <= 1024 * 1024 && effectiveSteps <= 28 && nSamples == 1;

  /// True when a multi-image batch should execute as sequential client-side
  /// single-image calls to keep every image Opus unlimited free (0 Anlas).
  /// Whenever any credits or free quota would be spent (V5, non-Opus, >1024²,
  /// >28 steps, SMEA, or user explicitly picked native), returns false so the
  /// app automatically uses native batch generation.
  bool usesClientQueueBatch({required bool isOpus}) =>
      nSamples > 1 &&
      batchMode == BatchGenerationMode.clientFreeFirst &&
      isOpus &&
      isSingleImageOpusUnlimitedEligible;

  GenerationConfig copyWith({
    String? prompt,
    String? negativePrompt,
    NaiModel? model,
    V5Effort? v5Effort,
    V5Quality? v5Quality,
    bool? transparentBackground,
    Img2ImgSettings? img2img,
    bool clearImg2Img = false,
    int? width,
    int? height,
    int? steps,
    double? scale,
    double? cfgRescale,
    NaiSampler? sampler,
    NaiNoiseSchedule? noiseSchedule,
    int? nSamples,
    BatchGenerationMode? batchMode,
    int? seed,
    bool clearSeed = false,
    bool? qualityToggle,
    int? ucPreset,
    bool? smea,
    bool? smeaDyn,
    bool? varietyPlus,
    bool? useCoords,
    List<CharacterPrompt>? characters,
  }) {
    return GenerationConfig(
      prompt: prompt ?? this.prompt,
      negativePrompt: negativePrompt ?? this.negativePrompt,
      model: model ?? this.model,
      v5Effort: v5Effort ?? this.v5Effort,
      v5Quality: v5Quality ?? this.v5Quality,
      transparentBackground:
          transparentBackground ?? this.transparentBackground,
      img2img: clearImg2Img ? null : (img2img ?? this.img2img),
      width: width ?? this.width,
      height: height ?? this.height,
      steps: steps ?? this.steps,
      scale: scale ?? this.scale,
      cfgRescale: cfgRescale ?? this.cfgRescale,
      sampler: sampler ?? this.sampler,
      noiseSchedule: noiseSchedule ?? this.noiseSchedule,
      nSamples: nSamples ?? this.nSamples,
      batchMode: batchMode ?? this.batchMode,
      seed: clearSeed ? null : (seed ?? this.seed),
      qualityToggle: qualityToggle ?? this.qualityToggle,
      ucPreset: ucPreset ?? this.ucPreset,
      smea: smea ?? this.smea,
      smeaDyn: smeaDyn ?? this.smeaDyn,
      varietyPlus: varietyPlus ?? this.varietyPlus,
      useCoords: useCoords ?? this.useCoords,
      characters: characters ?? this.characters,
    );
  }
}

class GeneratedImageResult {
  const GeneratedImageResult({
    required this.bytes,
    required this.seed,
    required this.createdAt,
    required this.modelId,
    required this.width,
    required this.height,
    required this.prompt,
    required this.negativePrompt,
    this.savedPath,
  });

  final Uint8List bytes;
  final int seed;
  final DateTime createdAt;
  final String modelId;
  final int width;
  final int height;
  final String prompt;
  final String negativePrompt;
  final String? savedPath;

  GeneratedImageResult copyWith({
    String? savedPath,
    bool clearSavedPath = false,
  }) {
    return GeneratedImageResult(
      bytes: bytes,
      seed: seed,
      createdAt: createdAt,
      modelId: modelId,
      width: width,
      height: height,
      prompt: prompt,
      negativePrompt: negativePrompt,
      savedPath: clearSavedPath ? null : savedPath ?? this.savedPath,
    );
  }
}
