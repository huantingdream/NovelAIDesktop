import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/ai_models.dart';
import '../models/generation_models.dart';

class AiPromptException implements Exception {
  const AiPromptException(this.message);
  final String message;

  @override
  String toString() => message;
}

class AiPromptService {
  AiPromptService({http.Client? client})
    : _ownsClient = client == null,
      _client = client ?? http.Client();
  final bool _ownsClient;
  final http.Client _client;

  void close() {
    if (_ownsClient) _client.close();
  }

  static const Map<AiStyle, String> _styleHints = {
    AiStyle.auto:
        "Match the artistic style naturally implied by the user's description.",
    AiStyle.anime: 'Target a refined modern Japanese anime illustration style (crisp linework, expressive eyes, clean shading, detailed hair and fabrics).',
    AiStyle.cel: 'Target a clean anime cel-shaded style (bright clarity, sharp shadows, vibrant palette, key-visual feel).',
    AiStyle.painterly: 'Target a rich painterly / semi-impasto illustration style (visible brushwork, atmospheric depth, layered lighting, textured rendering).',
    AiStyle.cinematic: 'Target a cinematic anime film aesthetic (dramatic rim lighting, depth of field, atmospheric haze, expressive camera framing).',
    AiStyle.watercolor: 'Target a soft luminous watercolor anime style (delicate washes, airy pastel highlights, gentle edges, storybook atmosphere).',
  };

  static const Map<AiSyntax, String> _syntaxHints = {
    AiSyntax.naiV4: 'Use NovelAI Diffusion V4 / V4.5 / V5 hybrid style: comma-separated English Danbooru tags as the backbone, complemented by concise natural-English descriptive phrases for complex actions, spatial layout, or lighting. Use numeric weighting syntax like `1.2::key detail::` sparingly.',
    AiSyntax.naiV5: "Optimize specifically for NovelAI V5's enhanced natural language understanding: weave vivid, cohesive natural English visual descriptions together with essential canonical Danbooru anchor tags and light `1.2::detail::` numeric weights where helpful.",
    AiSyntax.danbooru: 'Use clean, standard comma-separated English Danbooru tags only (compatible with V4 / V4.5 / V5). Keep tags concise, canonical, and ordered from subject/composition to details, background, and lighting.',
  };

  static String normalizeBaseUrl(String raw, AiProtocol protocol) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return switch (protocol) {
        AiProtocol.gemini => 'https://generativelanguage.googleapis.com/v1beta',
        AiProtocol.claude => 'https://api.anthropic.com/v1',
        AiProtocol.openai => 'https://api.openai.com/v1',
      };
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const AiPromptException(
        '接口地址格式无效，请填写完整 URL（如 https://api.openai.com/v1）',
      );
    }
    return trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  static bool _isLocalHost(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'localhost' || host == '127.0.0.1' || host == '::1';
  }

  static bool prefersMaxCompletionTokens(String baseUrl, String model) {
    final host = Uri.tryParse(baseUrl)?.host.toLowerCase() ?? '';
    final m = model.toLowerCase();
    if (host.contains('x.ai') ||
        host.contains('grok.com') ||
        m.contains('grok')) {
      return true;
    }
    return RegExp(r'^(?:gpt-5|o1|o3|o4)').hasMatch(m);
  }

  static bool isReasoningModel(String model) {
    final m = model.toLowerCase();
    if (m.contains('non-reasoning')) return false;
    return RegExp(r'^(?:gpt-5|o1|o3|o4)|reasoning|deepseek-r1|grok-3-mini')
        .hasMatch(m);
  }

  static String resolveChatUrl(AiProfile profile, {bool stream = false}) {
    final base = normalizeBaseUrl(profile.baseUrl, profile.protocol);
    final uri = Uri.parse(base);
    final path = uri.path.replaceAll(RegExp(r'/+$'), '');

    switch (profile.protocol) {
      case AiProtocol.openai:
        if (RegExp(
          r'/chat/completions$',
          caseSensitive: false,
        ).hasMatch(path)) {
          return base;
        }
        return path.isEmpty
            ? '$base/v1/chat/completions'
            : '$base/chat/completions';
      case AiProtocol.gemini:
        final action = stream
            ? 'streamGenerateContent?alt=sse'
            : 'generateContent';
        if (RegExp(
          r':(?:stream)?generateContent$',
          caseSensitive: false,
        ).hasMatch(path)) {
          return base;
        }
        final cleanModel = profile.model.trim().replaceFirst(
          RegExp(r'^models/', caseSensitive: false),
          '',
        );
        final enc = Uri.encodeComponent(cleanModel);
        if (path.isEmpty) return '$base/v1beta/models/$enc:$action';
        if (RegExp(r'/models$', caseSensitive: false).hasMatch(path)) {
          return '$base/$enc:$action';
        }
        return '$base/models/$enc:$action';
      case AiProtocol.claude:
        if (RegExp(r'/messages$', caseSensitive: false).hasMatch(path)) {
          return base;
        }
        return path.isEmpty ? '$base/v1/messages' : '$base/messages';
    }
  }

  static String _resolveModelsUrl(AiProfile profile) {
    final base = normalizeBaseUrl(profile.baseUrl, profile.protocol);
    switch (profile.protocol) {
      case AiProtocol.openai:
        final stripped = base.replaceAll(
          RegExp(r'/chat/completions$', caseSensitive: false),
          '',
        );
        final path = Uri.parse(stripped).path.replaceAll(RegExp(r'/+$'), '');
        if (path.isEmpty) return '$stripped/v1/models';
        if (RegExp(r'/models$', caseSensitive: false).hasMatch(path)) {
          return stripped;
        }
        return '$stripped/models';
      case AiProtocol.gemini:
        final stripped = base.replaceAll(
          RegExp(
            r'/models(?:/[^/]+)?(?::generateContent)?$',
            caseSensitive: false,
          ),
          '',
        );
        final path = Uri.parse(stripped).path.replaceAll(RegExp(r'/+$'), '');
        return path.isEmpty ? '$stripped/v1beta/models' : '$stripped/models';
      case AiProtocol.claude:
        final stripped = base.replaceAll(
          RegExp(r'/messages$', caseSensitive: false),
          '',
        );
        final path = Uri.parse(stripped).path.replaceAll(RegExp(r'/+$'), '');
        if (path.isEmpty) return '$stripped/v1/models';
        if (RegExp(r'/models$', caseSensitive: false).hasMatch(path)) {
          return stripped;
        }
        return '$stripped/models';
    }
  }

  Future<List<String>> fetchModels(AiProfile profile) async {
    final url = _resolveModelsUrl(profile);
    final headers = <String, String>{'Accept': 'application/json'};
    var requestUrl = url;

    if (profile.protocol == AiProtocol.openai) {
      if (profile.apiKey.trim().isNotEmpty) {
        headers['Authorization'] = 'Bearer ${profile.apiKey.trim()}';
      }
    } else if (profile.protocol == AiProtocol.claude) {
      headers['x-api-key'] = profile.apiKey.trim();
      headers['anthropic-version'] = '2023-06-01';
    } else if (profile.protocol == AiProtocol.gemini) {
      headers['x-goog-api-key'] = profile.apiKey.trim();
    }

    final response = await _client
        .get(Uri.parse(requestUrl), headers: headers)
        .timeout(const Duration(seconds: 20));
    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AiPromptException(_mapError(response.statusCode, body));
    }

    final decoded = jsonDecode(body);
    final ids = <String>[];
    if (decoded is Map<String, dynamic>) {
      final list =
          (decoded['data'] as List<dynamic>?) ??
          (decoded['models'] as List<dynamic>?) ??
          const [];
      for (final item in list) {
        if (item is Map) {
          final id = (item['id'] ?? item['name'] ?? '').toString().trim();
          if (id.isEmpty) continue;
          final clean = id.replaceFirst(RegExp(r'^models/'), '');
          if (RegExp(
            r'grok-imagine|grok-.*-image|grok-voice|embedding|whisper|tts|dall-e',
            caseSensitive: false,
          ).hasMatch(clean)) {
            continue;
          }
          ids.add(clean);
        }
      }
    }
    ids.sort();
    return ids;
  }

  Future<String> testConnection(AiProfile profile) async {
    final sw = Stopwatch()..start();
    final raw = await _sendChat(
      profile: profile,
      systemPrompt: 'Reply with OK only.',
      userPrompt: 'Ping',
      maxTokens: 32,
    );
    sw.stop();
    return '连接成功 (${sw.elapsedMilliseconds}ms): ${raw.trim().split('\n').first}';
  }

  Future<AiConvertResult> convertPrompt({
    required AiProfile profile,
    required String input,
    required AiConvertMode mode,
    required AiStyle style,
    required AiSyntax syntax,
    required bool includeNegative,
    required bool splitCharacters,
    int? maxCharacters,
    GenerationConfig? currentDraft,
  }) async {
    if (profile.apiKey.trim().isEmpty && !_isLocalHost(profile.baseUrl)) {
      throw const AiPromptException('请先在「设置 → AI 接口」填写 API Key');
    }

    final systemPrompt = _buildSystemPrompt(
      mode: mode,
      style: style,
      syntax: syntax,
      includeNegative: includeNegative,
      splitCharacters: splitCharacters,
      maxCharacters:
          maxCharacters ??
          (currentDraft?.model ?? NaiModel.v45Full).maxCharacters,
      customPrompt: profile.customSystemPrompt,
    );
    final userPrompt = _buildUserPrompt(
      input: input,
      mode: mode,
      draft: currentDraft,
    );

    final sw = Stopwatch()..start();
    final rawText = await _sendChat(
      profile: profile,
      systemPrompt: systemPrompt,
      userPrompt: userPrompt,
      maxTokens: isReasoningModel(profile.model) ? 4096 : 1600,
    );
    sw.stop();

    return parseResponse(
      rawText,
      model: profile.model,
      elapsedMs: sw.elapsedMilliseconds,
      sourceInput: input.trim(),
      includeNegative: includeNegative,
      splitCharacters: splitCharacters,
    );
  }

  Future<String> _sendChat({
    required AiProfile profile,
    required String systemPrompt,
    required String userPrompt,
    required int maxTokens,
  }) async {
    final url = resolveChatUrl(profile);

    if (profile.protocol == AiProtocol.openai) {
      final headers = <String, String>{
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (profile.apiKey.trim().isNotEmpty)
          'Authorization': 'Bearer ${profile.apiKey.trim()}',
      };

      var useMaxCompletion = prefersMaxCompletionTokens(
        profile.baseUrl,
        profile.model,
      );
      var includeTemp = !isReasoningModel(profile.model);

      for (var attempt = 0; attempt < 3; attempt++) {
        final body = <String, dynamic>{
          'model': profile.model.trim(),
          'messages': [
            {'role': 'system', 'content': systemPrompt},
            {'role': 'user', 'content': userPrompt},
          ],
          if (useMaxCompletion)
            'max_completion_tokens': maxTokens
          else
            'max_tokens': maxTokens,
          if (includeTemp) 'temperature': 0.5,
        };

        final response = await _client
            .post(Uri.parse(url), headers: headers, body: jsonEncode(body))
            .timeout(const Duration(seconds: 90));
        final respBody = utf8.decode(response.bodyBytes, allowMalformed: true);

        if (response.statusCode == 400 && attempt < 2) {
          final lower = respBody.toLowerCase();
          var adjusted = false;
          if (lower.contains('max_tokens') && !useMaxCompletion) {
            useMaxCompletion = true;
            adjusted = true;
          } else if (lower.contains('max_completion_tokens') &&
              useMaxCompletion) {
            useMaxCompletion = false;
            adjusted = true;
          }
          if (lower.contains('temperature') && includeTemp) {
            includeTemp = false;
            adjusted = true;
          }
          if (adjusted) continue;
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw AiPromptException(_mapError(response.statusCode, respBody));
        }

        final decoded = jsonDecode(respBody) as Map<String, dynamic>;
        final choices = decoded['choices'] as List<dynamic>? ?? const [];
        if (choices.isEmpty) {
          throw const AiPromptException('AI 接口返回空 choices');
        }
        final msg = (choices.first as Map)['message'] as Map?;
        final content = msg?['content'];
        if (content is String && content.trim().isNotEmpty) return content;
        throw const AiPromptException('AI 返回正文为空（推理模型可尝试更换非推理模型）');
      }
      throw const AiPromptException('AI 请求重试失败');
    }

    if (profile.protocol == AiProtocol.gemini) {
      final body = {
        'systemInstruction': {
          'parts': [
            {'text': systemPrompt},
          ],
        },
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': userPrompt},
            ],
          },
        ],
        'generationConfig': {'temperature': 0.5, 'maxOutputTokens': maxTokens},
      };
      final response = await _client
          .post(
            Uri.parse(url),
            headers: {
              'Content-Type': 'application/json',
              if (profile.apiKey.trim().isNotEmpty)
                'x-goog-api-key': profile.apiKey.trim(),
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 90));
      final respBody = utf8.decode(response.bodyBytes, allowMalformed: true);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AiPromptException(_mapError(response.statusCode, respBody));
      }
      final decoded = jsonDecode(respBody) as Map<String, dynamic>;
      final candidates = decoded['candidates'] as List<dynamic>? ?? const [];
      if (candidates.isEmpty) {
        throw const AiPromptException('Gemini 未返回有效内容');
      }
      final parts =
          ((candidates.first as Map)['content'] as Map?)?['parts'] as List? ??
          const [];
      final text = parts
          .whereType<Map>()
          .where((p) => p['thought'] != true)
          .map((p) => (p['text'] ?? '').toString())
          .join('\n')
          .trim();
      if (text.isEmpty) throw const AiPromptException('Gemini 返回正文为空');
      return text;
    }

    // Claude native
    final body = {
      'model': profile.model.trim(),
      'max_tokens': maxTokens,
      'system': systemPrompt,
      'messages': [
        {'role': 'user', 'content': userPrompt},
      ],
    };
    final response = await _client
        .post(
          Uri.parse(url),
          headers: {
            'Content-Type': 'application/json',
            'x-api-key': profile.apiKey.trim(),
            'anthropic-version': '2023-06-01',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 90));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AiPromptException(_mapError(response.statusCode, response.body));
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final content = decoded['content'] as List<dynamic>? ?? const [];
    final text = content
        .whereType<Map>()
        .where((p) => p['type'] == 'text')
        .map((p) => (p['text'] ?? '').toString())
        .join('\n')
        .trim();
    if (text.isEmpty) throw const AiPromptException('Claude 返回正文为空');
    return text;
  }

  static String _buildSystemPrompt({
    required AiConvertMode mode,
    required AiStyle style,
    required AiSyntax syntax,
    required bool includeNegative,
    required bool splitCharacters,
    required int maxCharacters,
    String customPrompt = '',
  }) {
    final lines = <String>[
      'You are an expert NovelAI Diffusion V4 / V4.5 / V5 prompt engineer.',
      'Convert the user request (often in Chinese or mixed Chinese/English) into high-craft English prompts optimized for NovelAI V4 / V4.5 / V5.',
      '',
      'Core Rules:',
      '1. All generated prompt fields (`positive`, `negative`, and each role prompt/negative) MUST be in English only.',
      '2. Prompt Syntax: ${_syntaxHints[syntax]}',
      '3. Visual Style: ${_styleHints[style]}',
      '4. Focus on concrete visual cues: subject count, framing/camera angle, pose & expression, hair/eyes/clothing, background, lighting, mood, color palette.',
      splitCharacters
          ? '5. Multi-Character Splitting (ENABLED): Put overall count, composition, background, lighting, and style in `positive`. Put each distinct character into `roles`, up to $maxCharacters roles.'
          : '5. Multi-Character Splitting (DISABLED): Keep everything inside `positive` and return `roles` as `[]`.',
      includeNegative
          ? '6. Negative Prompt (ENABLED): Provide a concise, targeted English `negative` prompt.'
          : '6. Negative Prompt (DISABLED): Return an empty string `""` for `negative`.',
      mode == AiConvertMode.refine
          ? '7. Refine Mode: Preserve existing draft strengths while applying the user modification instruction cleanly.'
          : '7. Generate Mode: Translate and visually expand the description into ready-to-generate NovelAI prompts.',
      '',
      'Return ONLY a single valid JSON object with this exact schema:',
      '{',
      '  "positive": "English main prompt string",',
      '  "negative": "English undesired content string or empty string",',
      '  "roles": [ { "name": "Short Chinese character label", "prompt": "English character prompt", "negative": "" } ],',
      '  "summary": "Brief 1-sentence Chinese summary"',
      '}',
    ];
    if (customPrompt.trim().isNotEmpty) {
      lines.addAll(['', 'User Custom Instructions:', customPrompt.trim()]);
    }
    return lines.join('\n');
  }

  static String _buildUserPrompt({
    required String input,
    required AiConvertMode mode,
    GenerationConfig? draft,
  }) {
    if (mode == AiConvertMode.refine && draft != null) {
      final draftJson = {
        'positive': draft.prompt.trim(),
        'negative': draft.isV5Medium ? '' : draft.negativePrompt.trim(),
        'roles': draft.characters
            .where(
              (r) =>
                  r.prompt.trim().isNotEmpty ||
                  (!draft.isV5Medium && r.negative.trim().isNotEmpty),
            )
            .map(
              (r) => {
                'name': r.name,
                'prompt': r.prompt.trim(),
                'negative': draft.isV5Medium ? '' : r.negative.trim(),
              },
            )
            .toList(),
      };
      return 'Current NovelAI draft (JSON):\n${const JsonEncoder.withIndent('  ').convert(draftJson)}\n\nModification instruction:\n${input.trim().isEmpty ? 'Optimize and enrich this prompt for NovelAI V4.5/V5.' : input.trim()}';
    }
    return 'User description:\n${input.trim()}';
  }

  static String stripThinking(String text) => text
      .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '')
      .trim();

  static Map<String, dynamic>? _extractJsonObject(String raw) {
    final cleaned = stripThinking(raw);
    if (cleaned.isEmpty) return null;

    try {
      final parsed = jsonDecode(cleaned);
      if (parsed is Map<String, dynamic>) return parsed;
    } catch (_) {}

    final fence = RegExp(
      r'```(?:json)?\s*([\s\S]*?)```',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (fence != null) {
      try {
        final parsed = jsonDecode(fence.group(1)!.trim());
        if (parsed is Map<String, dynamic>) return parsed;
      } catch (_) {}
    }

    final start = cleaned.indexOf('{');
    if (start >= 0) {
      var depth = 0;
      var inStr = false;
      var escaped = false;
      for (var i = start; i < cleaned.length; i++) {
        final ch = cleaned[i];
        if (inStr) {
          if (escaped) {
            escaped = false;
          } else if (ch == r'\') {
            escaped = true;
          } else if (ch == '"') {
            inStr = false;
          }
        } else {
          if (ch == '"') {
            inStr = true;
          } else if (ch == '{') {
            depth++;
          } else if (ch == '}') {
            depth--;
            if (depth == 0) {
              try {
                final parsed = jsonDecode(cleaned.substring(start, i + 1));
                if (parsed is Map<String, dynamic>) return parsed;
              } catch (_) {}
              break;
            }
          }
        }
      }
    }
    return null;
  }

  static AiConvertResult parseResponse(
    String raw, {
    required String model,
    required int elapsedMs,
    required String sourceInput,
    bool includeNegative = true,
    bool splitCharacters = true,
  }) {
    final obj = _extractJsonObject(raw);
    if (obj != null) {
      final pos = (obj['positive'] ?? obj['prompt'] ?? obj['base_prompt'] ?? '')
          .toString()
          .trim();
      final neg = includeNegative
          ? (obj['negative'] ?? obj['uc'] ?? obj['negative_prompt'] ?? '')
                .toString()
                .trim()
          : '';
      final rawRoles =
          (obj['roles'] as List<dynamic>?) ??
          (obj['characters'] as List<dynamic>?) ??
          const [];
      final roles = <AiRoleResult>[];
      if (splitCharacters) {
        // Check the model limit when applying the result. The user can
        // switch models while conversion is running or reuse it later.
        for (var i = 0; i < rawRoles.length; i++) {
          final item = rawRoles[i];
          if (item is! Map) continue;
          final p = (item['prompt'] ?? item['positive'] ?? '')
              .toString()
              .trim();
          final n = includeNegative
              ? (item['negative'] ?? item['uc'] ?? '').toString().trim()
              : '';
          if (p.isEmpty && n.isEmpty) continue;
          final name = (item['name'] ?? '').toString().trim();
          roles.add(
            AiRoleResult(
              name: name.isEmpty ? '角色 ${i + 1}' : name,
              prompt: p,
              negative: n,
            ),
          );
        }
      }
      final summary = (obj['summary'] ?? obj['note'] ?? '').toString().trim();
      if (pos.isNotEmpty || roles.isNotEmpty) {
        return AiConvertResult(
          positive: pos,
          negative: neg,
          roles: roles,
          summary: summary,
          model: model,
          elapsedMs: elapsedMs,
          sourceInput: sourceInput,
          createdAt: DateTime.now(),
        );
      }
    }

    final fallback = stripThinking(raw)
        .replaceAll(RegExp(r'^```[\w-]*\n?'), '')
        .replaceAll(RegExp(r'\n?```$'), '')
        .trim();
    if (fallback.isEmpty) {
      throw const AiPromptException('AI 返回内容为空，请重试或更换模型');
    }
    return AiConvertResult(
      positive: fallback,
      negative: '',
      roles: const [],
      summary: '模型未返回结构化 JSON，已自动提取为正向提示词',
      model: model,
      elapsedMs: elapsedMs,
      sourceInput: sourceInput,
      createdAt: DateTime.now(),
    );
  }

  static String _mapError(int status, String body) {
    var detail = '';
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map) {
        final err = parsed['error'];
        if (err is Map && err['message'] != null) {
          detail = err['message'].toString();
        } else if (parsed['message'] != null) {
          detail = parsed['message'].toString();
        }
      }
    } catch (_) {
      detail = body.trim();
    }
    if (detail.length > 160) detail = '${detail.substring(0, 160)}...';
    final suffix = detail.isEmpty ? '' : '：$detail';
    return switch (status) {
      401 => '认证失败 (401)，请检查 API Key$suffix',
      403 => '无权访问 (403)，请检查 Key 权限$suffix',
      404 => '接口或模型不存在 (404)$suffix',
      429 => '请求频率受限或余额不足 (429)$suffix',
      >= 500 => 'AI 服务端异常 ($status)$suffix',
      _ => 'AI 请求失败 (HTTP $status)$suffix',
    };
  }
}
