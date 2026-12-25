import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/ai_prompt_service.dart';
import 'package:novel_ai_desktop/core/services/image_archive.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';
import 'package:novel_ai_desktop/core/services/png_metadata.dart';
import 'package:novel_ai_desktop/core/services/prompt_tools.dart';
import 'package:novel_ai_desktop/core/services/snippet_tree.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

Uint8List _buildSyntheticNovelAiPng(Map<String, String> textChunks) {
  final out = BytesBuilder();
  // PNG signature
  out.add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

  void addChunk(String type, List<int> data) {
    final lenBytes = ByteData(4)..setUint32(0, data.length, Endian.big);
    out.add(lenBytes.buffer.asUint8List());
    out.add(latin1.encode(type));
    out.add(data);
    out.add([0, 0, 0, 0]); // dummy CRC (parser reads chunks by length)
  }

  for (final entry in textChunks.entries) {
    final payload = <int>[
      ...latin1.encode(entry.key),
      0,
      ...utf8.encode(entry.value),
    ];
    addChunk('tEXt', payload);
  }
  addChunk('IEND', const []);
  return out.toBytes();
}

void main() {
  group('NovelAiAuthService', () {
    test('derives deterministic 64-char URL-safe access key', () async {
      final auth = NovelAiAuthService();
      final key1 = await auth.deriveAccessKey(
        email: 'demo@example.com',
        password: 'super-secret-password',
      );
      final key2 = await auth.deriveAccessKey(
        email: 'demo@example.com',
        password: 'super-secret-password',
      );
      expect(key1.length, 64);
      expect(key1, equals(key2));
      expect(RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(key1), isTrue);
    });
  });

  group('NovelAiImageService', () {
    test('builds V4.5 payload with v4_prompt and multi-character coords', () {
      final api = NovelAiImageService();
      const config = GenerationConfig(
        prompt: '2girls, rooftop sunset',
        negativePrompt: 'lowres, blurry',
        model: NaiModel.v45Full,
        width: 832,
        height: 1216,
        steps: 28,
        scale: 5.5,
        useCoords: true,
        characters: [
          CharacterPrompt(
            name: '角色 #1',
            prompt: 'girl, silver hair',
            negative: 'hat',
            x: 30,
            y: 50,
          ),
        ],
      );

      final payload = api.buildPayload(config, resolvedSeed: 424242);
      expect(payload['model'], 'nai-diffusion-4-5-full');
      final params = payload['parameters'] as Map<String, dynamic>;
      expect(params['params_version'], 3);
      expect(params['seed'], 424242);
      expect(params['use_coords'], isTrue);

      final v4 = params['v4_prompt'] as Map<String, dynamic>;
      final caption = v4['caption'] as Map<String, dynamic>;
      expect(caption['base_caption'], '2girls, rooftop sunset');
      final chars = caption['char_captions'] as List<dynamic>;
      expect(chars.length, 1);
      final firstChar = chars.first as Map<String, dynamic>;
      expect(firstChar['char_caption'], 'girl, silver hair');
      final centers = firstChar['centers'] as List<dynamic>;
      expect((centers.first as Map)['x'], 0.3);
      expect((centers.first as Map)['y'], 0.5);
    });

    test('unpacks ZIP archive returned by NovelAI API', () {
      final png = _buildSyntheticNovelAiPng({'Description': 'hello'});
      final archive = Archive()
        ..addFile(ArchiveFile('image_0.png', png.length, png));
      final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));

      final unpacked = NovelAiImageService.unpackImageResponse(zipBytes);
      expect(unpacked.length, 1);
      expect(PngMetadataParser.isPng(unpacked.first), isTrue);
    });
  });

  group('PngMetadataParser', () {
    test('parses V4.5 multi-character PNG tEXt metadata accurately', () {
      final comment = jsonEncode({
        'width': 832,
        'height': 1216,
        'steps': 28,
        'scale': 5.0,
        'seed': 987654321,
        'sampler': 'k_euler_ancestral',
        'v4_prompt': {
          'use_coords': true,
          'caption': {
            'base_caption': '1girl, seaside balcony',
            'char_captions': [
              {
                'char_caption': 'silver hair, blue eyes',
                'centers': [
                  {'x': 0.3, 'y': 0.5},
                ],
              },
            ],
          },
        },
        'v4_negative_prompt': {
          'caption': {
            'base_caption': 'lowres, bad hands',
            'char_captions': [
              {'char_caption': 'glasses'},
            ],
          },
        },
      });
      final png = _buildSyntheticNovelAiPng({
        'Source': 'NovelAI Diffusion V4.5 Full',
        'Software': 'NovelAI',
        'Comment': comment,
      });

      final meta = PngMetadataParser.parse(png);
      expect(meta.prompt, '1girl, seaside balcony');
      expect(meta.negative, 'lowres, bad hands');
      expect(meta.modelLabel, NaiModel.v45Full.label);
      expect(meta.seed, 987654321);
      expect(meta.useCoords, isTrue);
      expect(meta.characters.length, 1);
      expect(meta.characters.first.prompt, 'silver hair, blue eyes');
      expect(meta.characters.first.negative, 'glasses');
      expect(meta.characters.first.x, 30);
      expect(meta.characters.first.y, 50);
    });
  });

  group('PromptTools & SnippetTreeHelper', () {
    test(
      'weights, splits style/subject/quality, and compiles blocks cleanly',
      () {
        expect(
          PromptTools.stepSelectionWeight('silver hair', 0.1),
          '1.1::silver hair::',
        );
        expect(
          PromptTools.stepSelectionWeight('1.1::silver hair::', -0.1),
          'silver hair',
        );
        expect(PromptTools.wrapChoice('day, night'), '||day|night||');
        expect(PromptTools.lintPrompt('1.2::missing end').warnings, isNotEmpty);

        final split = PromptTools.splitPromptParts(
          'watercolor, 1girl, silver hair, masterpiece, best quality',
        );
        expect(split.style, 'watercolor');
        expect(split.prompt, '1girl, silver hair');
        expect(split.quality, 'masterpiece, best quality');

        final compiled = PromptTools.compileBlocks(const [
          PromptBlock(
            id: '1',
            title: '本地标题绝不发送',
            content: '1girl',
            weight: 1.2,
          ),
          PromptBlock(id: '2', title: '静音块', content: 'ignored', muted: true),
          PromptBlock(id: '3', title: '质量', content: 'masterpiece'),
        ]);
        expect(compiled, '1.2::1girl::,\nmasterpiece');
        expect(compiled.contains('本地标题'), isFalse);
      },
    );

    test(
      'parent-branch tree supports single-select swap and multi-select stack',
      () {
        const master = Snippet(
          id: 'm1',
          name: '角色A',
          category: '角色词',
          target: SnippetTarget.character,
          content: '1girl, silver hair',
          branchModes: {'服装': BranchMode.single, '配饰': BranchMode.multi},
        );
        const dress1 = Snippet(
          id: 'b1',
          name: '制服',
          category: '角色词',
          target: SnippetTarget.character,
          content: 'school uniform',
          parentId: 'm1',
          branchGroup: '服装',
          branchDefault: true,
        );
        const dress2 = Snippet(
          id: 'b2',
          name: '礼服',
          category: '角色词',
          target: SnippetTarget.character,
          content: 'evening dress',
          parentId: 'm1',
          branchGroup: '服装',
        );
        const acc = Snippet(
          id: 'b3',
          name: '发饰',
          category: '角色词',
          target: SnippetTarget.character,
          content: 'hairpin',
          parentId: 'm1',
          branchGroup: '配饰',
          branchDefault: true,
        );

        final tree = SnippetTreeHelper.buildTree(const [
          master,
          dress1,
          dress2,
          acc,
        ]);
        expect(tree.roots.length, 1);
        final groups = tree.groupsByParent['m1']!;
        final defaults = SnippetTreeHelper.defaultBranchSelection(
          master,
          groups,
        );
        expect(defaults, containsAll(['b1', 'b3']));

        // Single-select swaps dress1 -> dress2
        final swapped = SnippetTreeHelper.toggleBranchInSelection(
          currentIds: defaults,
          branch: dress2,
          siblingsInGroup: const [dress1, dress2],
          mode: BranchMode.single,
        );
        expect(swapped, contains('b2'));
        expect(swapped, isNot(contains('b1')));
        expect(swapped, contains('b3'));
      },
    );
  });

  group('AiPromptService, ImageArchiveService & StorageService', () {
    test('extracts JSON from fenced thinking response', () {
      const raw = '''
<think>Thinking about composition...</think>
```json
{
  "positive": "1girl, sunset rooftop, cinematic lighting",
  "negative": "lowres, watermark",
  "roles": [
    {"name": "少女", "prompt": "silver hair, smiling", "negative": ""}
  ],
  "summary": "黄昏天台银发少女"
}
```
''';
      final res = AiPromptService.parseResponse(
        raw,
        model: 'test-model',
        elapsedMs: 120,
        sourceInput: '黄昏天台',
      );
      expect(res.positive, '1girl, sunset rooftop, cinematic lighting');
      expect(res.negative, 'lowres, watermark');
      expect(res.roles.length, 1);
      expect(res.roles.first.name, '少女');
    });

    test(
      'formats safe archive paths and parses Chrome assistant backup JSON',
      () {
        final path = ImageArchiveService.buildRelativePath(
          dirTemplate: '{date}/{preset}',
          fileTemplate: '{time}_seed{seed}_{index}',
          when: DateTime(2026, 12, 25, 9, 5, 3),
          presetName: 'V4.5/画风:测试',
          batchId: 'abcdef123456',
          index: 0,
          seed: 777,
        );
        expect(path.contains('2026-12-25'), isTrue);
        expect(path.endsWith('090503_seed777_01.png'), isTrue);

        final storage = StorageService();
        final chromeBackup = jsonEncode({
          'kind': 'novelai-assistant',
          'version': 1,
          'presets': [
            {
              'id': 'p-1',
              'name': 'Chrome 预设',
              'values': {
                'style': 'anime style',
                'prompt': '1girl',
                'quality': 'masterpiece',
                'negative': 'lowres',
                'width': '832',
                'height': '1216',
                'steps': '28',
                'guidance': '5.0',
                'roles': [],
              },
            },
          ],
          'snippets': [
            {
              'id': 's-1',
              'name': 'Chrome 词块',
              'category': '画风',
              'target': 'positive',
              'content': 'cel shading',
            },
          ],
          'events': [
            {'id': 'e-1', 'time': 1766640000000, 'count': 2, 'cost': 34},
          ],
        });

        final parsed = storage.parseBackupJson(chromeBackup);
        expect(parsed.summary.sourceKind, 'novelai-assistant');
        expect(parsed.presets.length, 1);
        expect(parsed.presets.first.name, 'Chrome 预设');
        expect(parsed.snippets.length, 1);
        expect(parsed.events.length, 1);
      },
    );
  });
}
