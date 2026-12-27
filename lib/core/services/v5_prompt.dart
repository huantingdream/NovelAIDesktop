import '../models/generation_models.dart';

/// The V5 client submits the expanded prompt as well as the preset names.
/// Preserve user-written tags and avoid duplicating tags on PNG round trips.
abstract final class V5Prompt {
  static String positive(GenerationConfig config) {
    final prompt = config.prompt.trim();
    final offset =
        RegExp(r'(?:^|\s)Text:').firstMatch(prompt)?.start ?? prompt.length;
    final body = prompt
        .substring(0, offset)
        .trimRight()
        .replaceFirst(RegExp(r',+$'), '');
    final text = prompt.substring(offset).trimLeft();
    final present = body
        .split(',')
        .map((t) => t.trim().toLowerCase().replaceFirst(RegExp(r'\.$'), ''))
        .toSet();
    final extra = [
      if (config.transparentBackground) 'transparent background',
      if (config.qualitySuffix.isNotEmpty) ...config.qualitySuffix.split(', '),
    ].where((tag) => !present.contains(tag)).toList();
    if (extra.isEmpty) return prompt;
    final result = [body, ...extra].where((s) => s.isNotEmpty).join(', ');
    return text.isEmpty ? result : '$result $text';
  }

  static const _heavy = [
    'lowres',
    'artistic error',
    'film grain',
    'scan artifacts',
    'worst quality',
    'bad quality',
    'jpeg artifacts',
    'very displeasing',
    'chromatic aberration',
    'dithering',
    'halftone',
    'screentone',
    'multiple views',
    'logo',
    'too many watermarks',
    'negative space',
    'blank page',
  ];

  static String negative(GenerationConfig config) {
    final custom = config.isV5Medium ? '' : config.negativePrompt.trim();
    final present = custom.split(',').map((s) => s.trim()).toSet();
    final tags = switch (config.v5UcPresetId) {
      'heavy' => _heavy,
      'light' => const [
        'lowres',
        'bad hands',
        'bad anatomy',
        'artistic error',
        'sepia',
        'white haze',
        'worst quality',
        'very displeasing',
        'jpeg artifacts',
        '0::ai-generated::',
      ],
      'human' => const [
        ..._heavy,
        '@_@',
        'mismatched pupils',
        'glowing eyes',
        'bad anatomy',
      ],
      'furry' => const [
        '{worst quality}',
        'distracting watermark',
        'unfinished',
        'bad quality',
        '{widescreen}',
        'upscale',
        '{sequence}',
        '{{grandfathered content}}',
        'blurred foreground',
        'chromatic aberration',
        'sketch',
        'everyone',
        '[sketch background]',
        'simple',
        '[flat colors]',
        'ych (character)',
        'outline',
        'multiple scenes',
        '[[horror (theme)]]',
        'comic',
      ],
      _ => const <String>[],
    };
    return [
      ...tags.where((e) => !present.contains(e)),
      if (custom.isNotEmpty) custom,
    ].join(', ');
  }
}
