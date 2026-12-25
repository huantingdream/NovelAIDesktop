import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';
import '../models/ai_models.dart';
import '../models/story_models.dart';

class NovelAiTextException implements Exception {
  const NovelAiTextException(
    this.message, {
    this.statusCode,
    this.needsSubscription = false,
  });

  final String message;
  final int? statusCode;
  final bool needsSubscription;

  @override
  String toString() => message;
}

class AssembledStoryContext {
  const AssembledStoryContext({
    required this.promptText,
    required this.triggeredLorebook,
    required this.estimatedTokens,
    required this.trimmedPrefix,
  });

  final String promptText;
  final List<LorebookEntry> triggeredLorebook;
  final int estimatedTokens;
  final bool trimmedPrefix;
}

/// Builds a NovelAI-style story context combining Memory, keyword-triggered
/// Lorebook entries, Author's Note (injected near the tail for strong steering),
/// the story body, and optional beginner plot guidance.
abstract final class StoryContextBuilder {
  static List<LorebookEntry> findTriggeredEntries(
    StoryDocument doc, {
    String extraScanText = '',
  }) {
    final fullTail = doc.content.length > 2000
        ? doc.content.substring(doc.content.length - 2000)
        : doc.content;
    final scanText = '$fullTail\n$extraScanText';
    return doc.lorebook.where((e) => e.matchesText(scanText)).toList();
  }

  static int estimateTokens(String text) {
    if (text.isEmpty) return 0;
    // Rough CJK + Latin token estimate (~1.5 chars/token for CJK, ~4 for Latin).
    var cjk = 0;
    for (final code in text.runes) {
      if (code >= 0x2E80 && code <= 0x9FFF ||
          code >= 0x3040 && code <= 0x30FF ||
          code >= 0xAC00 && code <= 0xD7AF) {
        cjk++;
      }
    }
    final other = text.length - cjk;
    return (cjk / 1.3 + other / 3.8).ceil();
  }

  static AssembledStoryContext assemble(
    StoryDocument doc, {
    String guidance = '',
    int maxChars = 14000,
  }) {
    final triggered = findTriggeredEntries(doc, extraScanText: guidance);

    final prefixParts = <String>[];
    if (doc.memory.trim().isNotEmpty) {
      prefixParts.add(doc.memory.trim());
    }
    for (final entry in triggered) {
      prefixParts.add(entry.content.trim());
    }
    final header = prefixParts.isEmpty ? '' : '${prefixParts.join('\n')}\n';

    final note = doc.authorsNote.trim();
    final cleanGuidance = guidance.trim();
    final guidanceSuffix = cleanGuidance.isEmpty
        ? ''
        : (doc.adventureMode
              ? '\n> $cleanGuidance\n'
              : '\n{ $cleanGuidance }\n');

    final overhead =
        header.length +
        (note.isEmpty ? 0 : note.length + 2) +
        guidanceSuffix.length;
    final bodyBudget = (maxChars - overhead).clamp(400, maxChars);

    var body = doc.content;
    var trimmed = false;
    if (body.length > bodyBudget) {
      body = body.substring(body.length - bodyBudget);
      final nl = body.indexOf('\n');
      if (nl > 0 && nl < body.length ~/ 3) {
        body = body.substring(nl + 1);
      }
      trimmed = true;
    }

    // Inject Author's Note near the tail (3 lines from bottom), matching
    // NovelAI's signature steering placement without interrupting the active line.
    String bodyWithNote = body;
    if (note.isNotEmpty) {
      final lines = body.split('\n');
      if (lines.length <= 3) {
        bodyWithNote = '$note\n$body';
      } else {
        final insertAt = lines.length - 3;
        lines.insert(insertAt, note);
        bodyWithNote = lines.join('\n');
      }
    }

    final promptText = '$header$bodyWithNote$guidanceSuffix';
    return AssembledStoryContext(
      promptText: promptText,
      triggeredLorebook: triggered,
      estimatedTokens: estimateTokens(promptText),
      trimmedPrefix: trimmed,
    );
  }
}

class NovelAiTextService {
  NovelAiTextService({
    http.Client? client,
    this.textBaseUrl = defaultTextBaseUrl,
  }) : _client = client ?? http.Client();

  static const String defaultTextBaseUrl = 'https://text.novelai.net';

  final http.Client _client;
  final String textBaseUrl;

  Map<String, dynamic> buildNativePayload({
    required String input,
    required StoryGenerationConfig config,
  }) {
    final params = <String, dynamic>{
      'use_string': true,
      'temperature': double.parse(config.temperature.toStringAsFixed(2)),
      'max_length': config.maxLength.clamp(16, 512),
      'min_length': 1,
      'top_k': config.topK.clamp(0, 200),
      'top_p': double.parse(config.topP.toStringAsFixed(2)),
      'tail_free_sampling': double.parse(
        config.tailFreeSampling.toStringAsFixed(2),
      ),
      'repetition_penalty': double.parse(
        config.repetitionPenalty.toStringAsFixed(2),
      ),
      'repetition_penalty_range': 2048,
      'repetition_penalty_slope': 0.09,
      'generate_until_sentence': config.generateUntilSentence,
      'return_full_text': false,
    };
    return {'input': input, 'model': config.model.id, 'parameters': params};
  }

  Map<String, dynamic> buildOpenAiPayload({
    required String prompt,
    required StoryGenerationConfig config,
    bool stream = true,
  }) {
    return {
      'model': config.model.id,
      'prompt': prompt,
      'max_tokens': config.maxLength.clamp(16, 512),
      'temperature': double.parse(config.temperature.toStringAsFixed(2)),
      'top_p': double.parse(config.topP.toStringAsFixed(2)),
      'stream': stream,
    };
  }

  /// Streams continuation text chunks from NovelAI's text generation API
  /// (`/ai/generate-stream` for Erato/Kayra/Clio, `/oa/v1/completions` for GLM-4.6).
  Stream<String> generateStream({
    required String token,
    required String input,
    required StoryGenerationConfig config,
  }) async* {
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      throw const NovelAiTextException(
        '请先在「用量」页登录 NovelAI，或在右侧切换为「自定义 AI 接口」写文。',
      );
    }
    if (input.trim().isEmpty) {
      throw const NovelAiTextException('请先输入一段故事开头，或点击左侧模板一键开篇。');
    }

    final base = textBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final isOpenAiRoute = config.model.usesOpenAiEndpoint;
    final uri = Uri.parse(
      isOpenAiRoute ? '$base/oa/v1/completions' : '$base/ai/generate-stream',
    );
    final payload = isOpenAiRoute
        ? buildOpenAiPayload(prompt: input, config: config, stream: true)
        : buildNativePayload(input: input, config: config);

    final req = http.Request('POST', uri)
      ..headers.addAll({
        'Authorization': 'Bearer $cleanToken',
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream, application/json',
        'User-Agent': 'NovelAI-Desktop/${AppConstants.appVersion}',
      })
      ..body = jsonEncode(payload);

    final response = await _client
        .send(req)
        .timeout(const Duration(seconds: 45));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      _throwForStatus(response.statusCode, body, config.model);
    }

    final contentType = (response.headers['content-type'] ?? '').toLowerCase();
    if (contentType.contains('application/json') &&
        !contentType.contains('text/event-stream')) {
      final raw = await response.stream.bytesToString();
      final text = extractJsonText(raw);
      if (text.isNotEmpty) yield text;
      return;
    }

    final lines = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final data = trimmed.substring(5).trim();
      if (data.isEmpty || data == '[DONE]') continue;
      final chunk = extractSseChunk(data);
      if (chunk.isNotEmpty) {
        yield chunk;
      }
    }
  }

  /// Continues a story using any user-configured AI provider (OpenAI / DeepSeek /
  /// Gemini / Claude) so users without a NovelAI text tier can still enjoy the
  /// full Memory + Lorebook + Author's Note Storyteller workspace seamlessly.
  Future<String> generateWithCustomAi({
    required AiProfile profile,
    required StoryDocument doc,
    required AssembledStoryContext context,
    required StoryGenerationConfig config,
    String guidance = '',
  }) async {
    final key = profile.apiKey.trim();
    final model = profile.model.trim();
    if (model.isEmpty) {
      throw const NovelAiTextException('当前自定义 AI 接口未配置模型名，请在「设置 → AI 接口」中完善。');
    }

    final systemPrompt =
        'You are a creative fiction co-writer inside a NovelAI-style storyteller. '
        'Continue the story directly from where the user left off in the SAME language, tense, and prose style. '
        'Output ONLY the continuation prose (around ${config.maxLength} tokens). '
        'Do NOT repeat the previous text, do NOT add explanations, markdown headings, or meta commentary.'
        '${doc.adventureMode ? ' Because this is a second-person text adventure, respond as the narrator describing the outcome of the player action and leave room for the next move.' : ''}';

    final userPrompt = StringBuffer()
      ..writeln('以下是当前故事的完整上下文（含记忆设定、触发的设定集词条与作者注），请紧接着最后一句自然续写：')
      ..writeln()
      ..write(context.promptText);
    if (guidance.trim().isNotEmpty) {
      userPrompt
        ..writeln()
        ..writeln('（本次剧情引导：${guidance.trim()}）');
    }

    final base = profile.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    switch (profile.protocol) {
      case AiProtocol.openai:
        final uri = Uri.parse(
          base.endsWith('/chat/completions') ? base : '$base/chat/completions',
        );
        final headers = <String, String>{
          'Content-Type': 'application/json',
          if (key.isNotEmpty) 'Authorization': 'Bearer $key',
        };
        final resp = await _client
            .post(
              uri,
              headers: headers,
              body: jsonEncode({
                'model': model,
                'temperature': config.temperature.clamp(0.0, 2.0),
                'max_tokens': (config.maxLength * 2).clamp(120, 1200),
                'messages': [
                  {'role': 'system', 'content': systemPrompt},
                  {'role': 'user', 'content': userPrompt.toString()},
                ],
              }),
            )
            .timeout(const Duration(seconds: 60));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw NovelAiTextException(
            '自定义 AI 续写失败 (HTTP ${resp.statusCode}): ${_extractError(resp.body)}',
            statusCode: resp.statusCode,
          );
        }
        final decoded =
            jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        final choices = (decoded['choices'] as List<dynamic>?) ?? const [];
        if (choices.isEmpty) {
          throw const NovelAiTextException('自定义 AI 未返回续写内容');
        }
        final msg = (choices.first as Map)['message'] as Map?;
        return (msg?['content'] ?? '').toString();

      case AiProtocol.gemini:
        final root = base.isEmpty
            ? 'https://generativelanguage.googleapis.com/v1beta'
            : base;
        final uri = Uri.parse('$root/models/$model:generateContent?key=$key');
        final resp = await _client
            .post(
              uri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'system_instruction': {
                  'parts': [
                    {'text': systemPrompt},
                  ],
                },
                'contents': [
                  {
                    'role': 'user',
                    'parts': [
                      {'text': userPrompt.toString()},
                    ],
                  },
                ],
                'generationConfig': {
                  'temperature': config.temperature.clamp(0.0, 2.0),
                  'maxOutputTokens': (config.maxLength * 2).clamp(120, 1200),
                },
              }),
            )
            .timeout(const Duration(seconds: 60));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw NovelAiTextException(
            'Gemini 续写失败 (HTTP ${resp.statusCode}): ${_extractError(resp.body)}',
            statusCode: resp.statusCode,
          );
        }
        final decoded =
            jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        final candidates =
            (decoded['candidates'] as List<dynamic>?) ?? const [];
        final parts =
            ((candidates.firstOrNull as Map?)?['content'] as Map?)?['parts']
                as List<dynamic>? ??
            const [];
        return parts
            .whereType<Map>()
            .map((p) => (p['text'] ?? '').toString())
            .join();

      case AiProtocol.claude:
        final root = base.isEmpty ? 'https://api.anthropic.com/v1' : base;
        final uri = Uri.parse(
          root.endsWith('/messages') ? root : '$root/messages',
        );
        final resp = await _client
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'x-api-key': key,
                'anthropic-version': '2023-06-01',
              },
              body: jsonEncode({
                'model': model,
                'max_tokens': (config.maxLength * 2).clamp(120, 1200),
                'temperature': config.temperature.clamp(0.0, 1.0),
                'system': systemPrompt,
                'messages': [
                  {'role': 'user', 'content': userPrompt.toString()},
                ],
              }),
            )
            .timeout(const Duration(seconds: 60));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw NovelAiTextException(
            'Claude 续写失败 (HTTP ${resp.statusCode}): ${_extractError(resp.body)}',
            statusCode: resp.statusCode,
          );
        }
        final decoded =
            jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        final content = (decoded['content'] as List<dynamic>?) ?? const [];
        return content
            .whereType<Map>()
            .map((b) => (b['text'] ?? '').toString())
            .join();
    }
  }

  static String extractSseChunk(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return '';
      if (decoded['output'] is String) {
        return decoded['output'] as String;
      }
      if (decoded['token'] is String) {
        return decoded['token'] as String;
      }
      final choices = decoded['choices'];
      if (choices is List && choices.isNotEmpty && choices.first is Map) {
        final first = choices.first as Map;
        if (first['text'] is String) return first['text'] as String;
        final delta = first['delta'];
        if (delta is Map && delta['content'] is String) {
          return delta['content'] as String;
        }
      }
      return '';
    } catch (_) {
      return '';
    }
  }

  static String extractJsonText(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return '';
      if (decoded['output'] is String) return decoded['output'] as String;
      final choices = decoded['choices'];
      if (choices is List && choices.isNotEmpty && choices.first is Map) {
        final first = choices.first as Map;
        if (first['text'] is String) return first['text'] as String;
        final msg = first['message'];
        if (msg is Map && msg['content'] is String) {
          return msg['content'] as String;
        }
      }
      return '';
    } catch (_) {
      return '';
    }
  }

  static Never _throwForStatus(int code, String body, NaiTextModel model) {
    final detail = _extractError(body);
    if (code == 401 || code == 403) {
      throw NovelAiTextException(
        '认证失败 ($code)：请检查 NovelAI 登录状态或 Token 权限。',
        statusCode: code,
      );
    }
    if (code == 402) {
      throw NovelAiTextException(
        '当前 NovelAI 订阅不支持「${model.id}」（需要 ${model.tierHint} 订阅；注意 Anlas 仅用于生图）。可切换为 Kayra/Clio，或在右侧切换为「自定义 AI 接口」继续写文。',
        statusCode: 402,
        needsSubscription: true,
      );
    }
    if (code == 429) {
      throw const NovelAiTextException(
        '请求过于频繁 (429)，请稍等几秒再试。',
        statusCode: 429,
      );
    }
    throw NovelAiTextException(
      'NovelAI 生文失败 (HTTP $code)：$detail',
      statusCode: code,
    );
  }

  static String _extractError(String body) {
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map) {
        final msg = parsed['message'] ?? parsed['error'] ?? parsed['detail'];
        if (msg != null) return msg.toString();
      }
    } catch (_) {}
    final trimmed = body.trim();
    return trimmed.length > 200 ? '${trimmed.substring(0, 200)}...' : trimmed;
  }
}
