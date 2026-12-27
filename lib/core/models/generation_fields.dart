import 'generation_models.dart';

/// Shared field names in NovelAI PNG comments and desktop / Chrome presets.
/// An unrecognized or missing value must not overwrite the active setting.
class GenerationFields {
  const GenerationFields(this._values);

  final Map<String, dynamic> _values;

  String? text(String key) {
    final value = _values[key];
    return value is String ? value : null;
  }

  double? number(String key) {
    final value = _values[key];
    final n = value is num
        ? value.toDouble()
        : double.tryParse(text(key) ?? '');
    return n != null && n.isFinite ? n : null;
  }

  int? integer(String key) {
    final value = _values[key];
    if (value is int) return value;
    final n = number(key);
    return n != null && n.truncateToDouble() == n ? n.toInt() : null;
  }

  bool? flag(String key) =>
      switch (_values[key]?.toString().trim().toLowerCase()) {
        'true' || '1' => true,
        'false' || '0' => false,
        _ => null,
      };

  V5Effort? get v5Effort =>
      V5Effort.values.asNameMap()[(text('v5Effort') ??
              text('v5_effort') ??
              text('effort'))
          ?.trim()
          .toLowerCase()];

  String? get _qualityId =>
      (text('qualityPresetId') ?? text('quality_preset_id'))
          ?.trim()
          .toLowerCase();

  V5Quality? get v5Quality =>
      V5Quality.values.asNameMap()[(text('v5Quality') ?? text('v5_quality'))
              ?.trim()
              .toLowerCase() ??
          _qualityId];

  bool? get qualityToggle =>
      flag('qualityToggle') ??
      flag('quality_toggle') ??
      switch (_qualityId) {
        'none' => false,
        'standard' || 'light' => true,
        _ => null,
      };

  int? get ucPreset {
    final id = text('ucPresetId') ?? text('uc_preset_id') ?? text('ucPreset');
    return switch (id?.trim().toLowerCase()) {
      'heavy' => 0,
      'light' => 1,
      'human' => 2,
      'none' => 3,
      'furry' => 4,
      _ => integer('ucPreset') ?? integer('uc_preset'),
    };
  }

  bool? get transparentBackground =>
      flag('transparentBackground') ?? flag('tag_hint_transparent_background');

  Img2ImgSettings? get img2img {
    final nested = _values['img2img'];
    final explicit = nested is Map<String, dynamic>;
    final fields = explicit ? GenerationFields(nested) : this;
    double? fraction(String key) {
      final n = fields.number(key);
      return n != null && n >= 0 && n <= 1 ? n : null;
    }

    final strength = fraction('strength');
    final noise = fraction('noise');
    // Older text-to-image payloads also include extra_noise_seed. Only an
    // explicit img2img section or denoising settings identify this mode.
    if (!explicit && strength == null && noise == null) return null;
    final seed =
        fields.integer('extraNoiseSeed') ?? fields.integer('extra_noise_seed');
    final color = fields.flag('colorCorrect') ?? fields.flag('color_correct');
    final validSeed = seed != null && seed >= 0 ? seed : null;
    if (strength == null &&
        noise == null &&
        color == null &&
        validSeed == null) {
      return null;
    }
    return Img2ImgSettings(
      strength: strength,
      noise: noise,
      colorCorrect: color,
      extraNoiseSeed: validSeed,
    );
  }

  NaiNoiseSchedule? get noiseSchedule {
    final raw = (text('noiseSchedule') ?? text('noise_schedule'))
        ?.trim()
        .toLowerCase();
    return NaiNoiseSchedule.values.where((n) => n.id == raw).firstOrNull;
  }

  double? get cfgRescale => number('cfgRescale') ?? number('cfg_rescale');

  int? get nSamples {
    final count = integer('nSamples') ?? integer('n_samples');
    return count != null && count >= 1 && count <= 4 ? count : null;
  }

  bool? get smea => flag('smea') ?? flag('sm');
  bool? get smeaDyn => flag('smeaDyn') ?? flag('sm_dyn') ?? flag('smea_dyn');
  bool? get useCoords => flag('useCoords') ?? flag('use_coords');

  bool? get varietyPlus {
    final toggle = flag('varietyPlus') ?? flag('variety_plus');
    if (toggle != null) return toggle;
    // The API writes an explicit null sigma when Variety+ is off.
    if (!_values.containsKey('skip_cfg_above_sigma')) return null;
    if (_values['skip_cfg_above_sigma'] == null) return false;
    final sigma = number('skip_cfg_above_sigma');
    return sigma == null ? null : sigma > 0;
  }
}
