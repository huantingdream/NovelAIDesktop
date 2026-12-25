import 'dart:typed_data';

enum NaiModel {
  v5Full(
    id: 'nai-diffusion-5-full',
    label: 'NAI Diffusion V5 Full',
    shortLabel: 'V5 Full',
    isV4Family: true,
    paramsVersion: 4,
  ),
  v45Full(
    id: 'nai-diffusion-4-5-full',
    label: 'NAI Diffusion V4.5 Full',
    shortLabel: 'V4.5 Full',
    isV4Family: true,
    paramsVersion: 3,
  ),
  v45Curated(
    id: 'nai-diffusion-4-5-curated',
    label: 'NAI Diffusion V4.5 Curated',
    shortLabel: 'V4.5 Curated',
    isV4Family: true,
    paramsVersion: 3,
  ),
  v4Full(
    id: 'nai-diffusion-4-full',
    label: 'NAI Diffusion V4 Full',
    shortLabel: 'V4 Full',
    isV4Family: true,
    paramsVersion: 3,
  ),
  v4Curated(
    id: 'nai-diffusion-4-curated-preview',
    label: 'NAI Diffusion V4 Curated',
    shortLabel: 'V4 Curated',
    isV4Family: true,
    paramsVersion: 3,
  ),
  v3Anime(
    id: 'nai-diffusion-3',
    label: 'NAI Diffusion Anime V3',
    shortLabel: 'Anime V3',
    isV4Family: false,
    paramsVersion: 1,
  ),
  v3Furry(
    id: 'nai-diffusion-furry-3',
    label: 'NAI Diffusion Furry V3',
    shortLabel: 'Furry V3',
    isV4Family: false,
    paramsVersion: 1,
  );

  const NaiModel({
    required this.id,
    required this.label,
    required this.shortLabel,
    required this.isV4Family,
    required this.paramsVersion,
  });

  final String id;
  final String label;
  final String shortLabel;
  final bool isV4Family;
  final int paramsVersion;

  static NaiModel fromIdOrLabel(String raw) {
    final lower = raw.trim().toLowerCase();
    for (final m in values) {
      if (m.id.toLowerCase() == lower ||
          m.label.toLowerCase() == lower ||
          m.shortLabel.toLowerCase() == lower) {
        return m;
      }
    }
    if (lower.contains('4.5') && lower.contains('curated')) return v45Curated;
    if (lower.contains('4.5') || lower.contains('4-5')) return v45Full;
    if (RegExp(r'(?:\bv?5\b|diffusion-5)').hasMatch(lower)) return v5Full;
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

class GenerationConfig {
  const GenerationConfig({
    this.prompt = '',
    this.negativePrompt = 'lowres, bad anatomy, bad hands, text, error, missing fingers, extra digit, fewer digits, cropped, worst quality, low quality, jpeg artifacts, signature, watermark, username, blurry',
    this.model = NaiModel.v45Full,
    this.width = 832,
    this.height = 1216,
    this.steps = 28,
    this.scale = 5.0,
    this.cfgRescale = 0.0,
    this.sampler = NaiSampler.eulerAncestral,
    this.noiseSchedule = NaiNoiseSchedule.karras,
    this.nSamples = 1,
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
  final int width;
  final int height;
  final int steps;
  final double scale;
  final double cfgRescale;
  final NaiSampler sampler;
  final NaiNoiseSchedule noiseSchedule;
  final int nSamples;

  /// null means random seed
  final int? seed;
  final bool qualityToggle;
  final int ucPreset;
  final bool smea;
  final bool smeaDyn;
  final bool varietyPlus;
  final bool useCoords;
  final List<CharacterPrompt> characters;

  bool get isOpusFreeEligible =>
      width * height <= 1024 * 1024 && steps <= 28 && nSamples == 1;

  GenerationConfig copyWith({
    String? prompt,
    String? negativePrompt,
    NaiModel? model,
    int? width,
    int? height,
    int? steps,
    double? scale,
    double? cfgRescale,
    NaiSampler? sampler,
    NaiNoiseSchedule? noiseSchedule,
    int? nSamples,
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
      width: width ?? this.width,
      height: height ?? this.height,
      steps: steps ?? this.steps,
      scale: scale ?? this.scale,
      cfgRescale: cfgRescale ?? this.cfgRescale,
      sampler: sampler ?? this.sampler,
      noiseSchedule: noiseSchedule ?? this.noiseSchedule,
      nSamples: nSamples ?? this.nSamples,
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

  GeneratedImageResult copyWith({String? savedPath}) {
    return GeneratedImageResult(
      bytes: bytes,
      seed: seed,
      createdAt: createdAt,
      modelId: modelId,
      width: width,
      height: height,
      prompt: prompt,
      negativePrompt: negativePrompt,
      savedPath: savedPath ?? this.savedPath,
    );
  }
}
