import 'dart:convert';

import 'generation_defaults.dart';
import 'generation_fields.dart';
import 'generation_models.dart';
import 'prompt_models.dart';

/// Local-only, deliberately separate from presets, generation defaults and
/// app state. No file names, reference pixels, encoded vibes or credentials.
class StudioDraft {
  const StudioDraft({
    required this.savedAt,
    required this.config,
    required this.blocks,
    required this.characterBlocks,
    required this.activeCharacter,
    required this.useBlocks,
    required this.presetName,
    this.presetId,
    required this.hadImages,
  });

  final DateTime savedAt;
  final GenerationConfig config;
  final List<PromptBlock> blocks;
  final List<List<PromptBlock>> characterBlocks;
  final int activeCharacter;
  final bool useBlocks;
  final String presetName;
  final String? presetId;
  final bool hadImages;

  static Map<String, dynamic> _parameters(GenerationConfig c) => {
    ...(GenerationDefaults.fromConfig(c).toJson()..remove('updatedAt')),
    'width': c.width,
    'height': c.height,
    'useCoords': c.useCoords,
    'seed': c.seed,
    if (c.img2img != null) 'img2img': c.img2img!.toJson(),
  };

  bool hasChanges(GenerationConfig baseline) =>
      config.prompt.trim().isNotEmpty ||
      config.negativePrompt.trim().isNotEmpty ||
      blocks.isNotEmpty ||
      config.characters.isNotEmpty ||
      jsonEncode(_parameters(config)) != jsonEncode(_parameters(baseline));

  static Map<String, dynamic> _encodeBlock(PromptBlock block) => {
    'id': block.id,
    'title': block.title,
    'content': block.content,
    'note': block.note,
    'weight': block.weight,
    'muted': block.muted,
    'colorIndex': block.colorIndex,
    if (block.sourceSnippetId != null) 'sourceSnippetId': block.sourceSnippetId,
    'characterMasterId': ?block.characterMasterId,
    if (block.characterNegative case final span?)
      'characterNegative': {'start': span.start, 'text': span.text},
  };

  String encode() => jsonEncode({
    'version': 1,
    'savedAt': savedAt.millisecondsSinceEpoch,
    'config': {
      ..._parameters(config),
      'prompt': config.prompt,
      'negativePrompt': config.negativePrompt,
      'characters': [for (final role in config.characters) role.toJson()],
    },
    'useBlocks': useBlocks,
    'activeCharacter': activeCharacter,
    'presetName': presetName,
    'presetId': ?presetId,
    'hadImages': hadImages,
    'blocks': blocks.map(_encodeBlock).toList(),
    'characterBlocks': [
      for (final list in characterBlocks) list.map(_encodeBlock).toList(),
    ],
  });

  static List<PromptBlock> _blocks(Object? value) {
    final ids = <String>{};
    return (value as List).map((raw) {
      final b = raw as Map<String, dynamic>;
      final id = b['id'] as String;
      final weight = (b['weight'] as num).toDouble();
      if (id.isEmpty || !ids.add(id) || !weight.isFinite) {
        throw const FormatException('Invalid draft block');
      }
      return PromptBlock(
        id: id,
        title: b['title'] as String,
        content: b['content'] as String,
        note: b['note'] as String? ?? '',
        muted: b['muted'] == true,
        weight: weight,
        colorIndex: (b['colorIndex'] as int? ?? 0).clamp(0, 5),
        sourceSnippetId: b['sourceSnippetId'] as String?,
        characterMasterId: b['characterMasterId'] as String?,
        characterNegative: switch (b['characterNegative']) {
          {'start': final int start, 'text': final String text}
              when start >= 0 && text.isNotEmpty =>
            (start: start, text: text),
          _ => null,
        },
      );
    }).toList();
  }

  static StudioDraft? decode(String raw) {
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['version'] != 1) return null;
      final params = data['config'] as Map<String, dynamic>;
      final defaults = GenerationDefaults.fromJson(params).config;
      final fields = GenerationFields(params);
      final characters = [
        for (final role in params['characters'] as List)
          CharacterPrompt.fromJson(role as Map<String, dynamic>),
      ];
      final charBlocks = (data['characterBlocks'] as List)
          .map(_blocks)
          .toList();
      if (charBlocks.length != characters.length) return null;
      final w = fields.integer('width');
      final h = fields.integer('height');
      final validSize =
          w != null &&
          h != null &&
          w >= 64 &&
          h >= 64 &&
          w <= 4096 &&
          h <= 4096 &&
          w % 64 == 0 &&
          h % 64 == 0;
      return StudioDraft(
        savedAt: DateTime.fromMillisecondsSinceEpoch(data['savedAt'] as int),
        config: defaults.copyWith(
          prompt: params['prompt'] as String,
          negativePrompt: params['negativePrompt'] as String,
          width: validSize ? w : null,
          height: validSize ? h : null,
          characters: characters,
          seed: fields.integer('seed'),
          useCoords: fields.useCoords,
          img2img: fields.img2img,
        ),
        useBlocks: data['useBlocks'] as bool,
        activeCharacter: characters.isEmpty
            ? 0
            : (data['activeCharacter'] as int).clamp(0, characters.length - 1),
        presetName: data['presetName'] as String? ?? '',
        presetId: data['presetId'] as String?,
        hadImages: data['hadImages'] == true,
        blocks: _blocks(data['blocks']),
        characterBlocks: charBlocks,
      );
    } catch (_) {
      // A torn, stale or malformed checkpoint cannot prevent startup.
      return null;
    }
  }
}
