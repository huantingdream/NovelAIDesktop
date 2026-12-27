import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'novelai_text_service.dart';

class NovelAiSpeechService {
  NovelAiSpeechService({
    http.Client? client,
    this.textBaseUrl = NovelAiTextService.defaultTextBaseUrl,
  }) : _client = client ?? http.Client();

  static const maxCharacters = 1000;
  static const channel = MethodChannel('novelai_desktop/speech');
  final String textBaseUrl;
  final http.Client _client;
  int _generationRequests = 0;

  int get generationRequests => _generationRequests;

  /// Each part is submitted separately by the user. Keep paragraph boundaries
  /// where possible and never split surrogate pairs.
  static List<String> parts(String source) {
    final parts = <String>[];
    var start = 0;
    while (start < source.length) {
      var end = (start + maxCharacters).clamp(0, source.length);
      if (end < source.length) {
        final boundary = source.codeUnitAt(end);
        if (boundary >= 0xdc00 && boundary <= 0xdfff) end--;
        final breakAt = source
            .substring(start, end)
            .lastIndexOf(RegExp(r'[\n。！？.!?]'));
        if (breakAt > maxCharacters ~/ 2) end = start + breakAt + 1;
      }
      parts.add(source.substring(start, end));
      start = end;
    }
    return parts.isEmpty ? [''] : parts;
  }

  Future<Uint8List> synthesize({
    required String token,
    required String text,
    required String seed,
    required String version,
    required bool zh,
  }) async {
    if (token.trim().isEmpty) {
      throw NovelAiTextException(
        zh ? '请先登录 NovelAI。' : 'Sign in to NovelAI first.',
      );
    }
    if (text.trim().isEmpty ||
        text.length > maxCharacters ||
        seed.trim().isEmpty ||
        !const ['v1', 'v2'].contains(version)) {
      throw NovelAiTextException(
        zh ? '请检查文本、语音版本和音色种子。' : 'Check the text, voice version and seed.',
      );
    }
    final base = textBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final pending = _client.post(
      Uri.parse('$base/ai/generate-voice'),
      headers: {
        'Authorization': 'Bearer ${token.trim()}',
        'Content-Type': 'application/json',
        'Accept': 'audio/mpeg',
      },
      body: utf8.encode(
        jsonEncode({
          'text': text,
          'voice': -1,
          'seed': seed.trim(),
          'version': version,
          'opus': false,
        }),
      ),
    );
    _generationRequests++;
    final response = await pending.timeout(const Duration(seconds: 60));
    final code = response.statusCode;
    if (code != 200) {
      final message = switch (code) {
        401 || 403 =>
          zh
              ? '请检查 NovelAI 登录状态与语音权限。'
              : 'Check your NovelAI login and voice access.',
        402 ||
        429 => zh ? '已达到语音用量或请求频率上限。' : 'Voice quota or rate limit reached.',
        _ => zh ? '语音生成失败。' : 'Speech generation failed.',
      };
      throw NovelAiTextException('$message (HTTP $code)', statusCode: code);
    }
    final bytes = response.bodyBytes;
    final type = response.headers['content-type']
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    final mp3 =
        bytes.length >= 4 &&
        ((bytes[0] == 73 && bytes[1] == 68 && bytes[2] == 51) ||
            (bytes[0] == 255 && bytes[1] & 0xe0 == 0xe0));
    if (!mp3 ||
        (type != null &&
            !const {
              'audio/mpeg',
              'audio/mp3',
              'application/octet-stream',
            }.contains(type))) {
      throw NovelAiTextException(
        zh ? '未收到有效的 MP3 音频。' : 'The response was not an MP3 file.',
      );
    }
    return bytes;
  }

  Future<bool> play(Uint8List audio) async =>
      await channel.invokeMethod<bool>('play', audio) == true;
  Future<bool> isPlaying() async =>
      await channel.invokeMethod<bool>('isPlaying') == true;
  Future<void> stop() async {
    try {
      await channel.invokeMethod<bool>('stop');
    } on PlatformException {
      // A native player can already be gone during shutdown.
    } on MissingPluginException {
      // Export remains available without native playback.
    }
  }

  void close() => _client.close();
}
