import 'generation_fields.dart';
import 'generation_models.dart';

/// Startup preferences shared between devices. Only the fields listed below
/// may be copied from a draft or written to local storage and sync snapshots.
class GenerationDefaults {
  const GenerationDefaults() : config = _initial, updatedAt = 0;
  const GenerationDefaults._(this.config, this.updatedAt);

  static const _initial = GenerationConfig();
  final GenerationConfig config;
  final int updatedAt;

  static bool isValidSize(int width, int height) =>
      width >= 64 &&
      height >= 64 &&
      width <= 2048 &&
      height <= 2048 &&
      width % 64 == 0 &&
      height % 64 == 0 &&
      width * height <= 3 * 1024 * 1024;

  static Map<String, dynamic> _parameters(GenerationConfig c) => {
    'model': c.model.id,
    'v5Effort': c.v5Effort.name,
    'v5Quality': c.v5Quality.name,
    'transparentBackground': c.transparentBackground,
    'width': c.width,
    'height': c.height,
    'steps': c.steps,
    'scale': c.scale,
    'cfgRescale': c.cfgRescale,
    'sampler': c.sampler.id,
    'noiseSchedule': c.noiseSchedule.id,
    'nSamples': c.nSamples,
    'batchMode': c.batchMode.name,
    'qualityToggle': c.qualityToggle,
    'ucPreset': c.ucPreset,
    'smea': c.smea,
    'smeaDyn': c.smeaDyn,
    'varietyPlus': c.varietyPlus,
  };

  factory GenerationDefaults.fromConfig(
    GenerationConfig config, {
    int updatedAt = 0,
  }) => GenerationDefaults.fromJson({
    ..._parameters(config),
    'updatedAt': updatedAt,
  });

  factory GenerationDefaults.fromJson(Map<String, dynamic> json) {
    final fields = GenerationFields(json);
    final width = fields.integer('width') ?? 0;
    final height = fields.integer('height') ?? 0;
    final validSize = isValidSize(width, height);
    final steps = fields.integer('steps');
    final scale = fields.number('scale');
    final rescale = fields.cfgRescale;
    final uc = fields.ucPreset;
    final stamp = fields.integer('updatedAt') ?? 0;
    final model = fields.text('model');
    final sampler = fields.text('sampler');
    return GenerationDefaults._(
      _initial.copyWith(
        model: NaiModel.values.where((m) => m.id == model).firstOrNull,
        v5Effort: fields.v5Effort,
        v5Quality: fields.v5Quality,
        transparentBackground: fields.transparentBackground,
        width: validSize ? width : null,
        height: validSize ? height : null,
        steps: steps != null && steps >= 10 && steps <= 50 ? steps : null,
        scale: scale != null && scale >= 1 && scale <= 10 ? scale : null,
        cfgRescale: rescale != null && rescale >= 0 && rescale <= 1
            ? rescale
            : null,
        sampler: NaiSampler.values.where((s) => s.id == sampler).firstOrNull,
        noiseSchedule: fields.noiseSchedule,
        nSamples: fields.nSamples,
        batchMode: BatchGenerationMode.values
            .asNameMap()[fields.text('batchMode')],
        qualityToggle: fields.qualityToggle,
        ucPreset: uc != null && uc >= 0 && uc <= 4 ? uc : null,
        smea: fields.smea,
        smeaDyn: fields.smeaDyn,
        varietyPlus: fields.varietyPlus,
      ),
      stamp > 0 && stamp <= 8640000000000000 ? stamp : 0,
    );
  }

  GenerationDefaults withUpdatedAt(int updatedAt) =>
      GenerationDefaults._(config, updatedAt);

  Map<String, dynamic> toJson() => {
    ..._parameters(config),
    'updatedAt': updatedAt,
  };

  /// Retain the draft's prompts, character cards, seed and image settings.
  GenerationConfig applyTo(GenerationConfig draft) => draft.copyWith(
    model: config.model,
    v5Effort: config.v5Effort,
    v5Quality: config.v5Quality,
    transparentBackground: config.transparentBackground,
    width: config.width,
    height: config.height,
    steps: config.steps,
    scale: config.scale,
    cfgRescale: config.cfgRescale,
    sampler: config.sampler,
    noiseSchedule: config.noiseSchedule,
    nSamples: config.nSamples,
    batchMode: config.batchMode,
    qualityToggle: config.qualityToggle,
    ucPreset: config.ucPreset,
    smea: config.smea,
    smeaDyn: config.smeaDyn,
    varietyPlus: config.varietyPlus,
  );
}
