part of 'novelai_text_service.dart';

/// One decoder for completions, chat deltas and the legacy token endpoint.
/// An empty placeholder (e.g. text: "") must not shadow a populated delta.
String _completionText(Object? frame) {
  if (frame is! Map) return '';
  String content(Object? value) {
    if (value is String) return value;
    if (value is! List) return '';
    return value.map((block) {
      if (block is String) return block;
      if (block is Map &&
          const {'text', 'output_text'}.contains(block['type']) &&
          block['text'] is String) {
        return block['text'] as String;
      }
      return '';
    }).join();
  }

  final choices = frame['choices'];
  final first = choices is List ? choices.firstOrNull : null;
  final delta = first is Map ? first['delta'] : null;
  final message = first is Map ? first['message'] : null;
  for (final field in [
    frame['output'],
    frame['token'],
    if (first is Map) first['text'],
    if (delta is Map) delta['content'],
    if (delta is Map) delta['text'],
    if (message is Map) message['content'],
  ]) {
    final text = content(field);
    if (text.isNotEmpty) return text;
  }
  return '';
}

/// Detect framing from the response itself. Some proxies rewrite Content-Type.
/// Keep only status flags for diagnostics, never response bodies or story text.
class _NativeTextResponse {
  _NativeTextResponse(this.model, this.zh);
  final String model;
  final bool zh;
  bool _prose = false, _thinking = false, _recognized = false;
  String? _finish;

  Never _error(String cn, String en) =>
      throw NovelAiTextException(zh ? '$model：$cn' : '$model: $en');

  String _frame(String raw) {
    final Object? data;
    try {
      data = jsonDecode(raw);
    } on FormatException {
      _error(
        '返回的数据不完整，请检查网络或代理后重试。',
        'Incomplete response. Check the connection or proxy and retry.',
      );
    }
    if (data is! Map) return '';
    if (data['error'] != null || data['type'] == 'error') {
      _error(
        '续写接口在传输中报错，请稍后重试。',
        'The service reported a streaming error. Retry later.',
      );
    }
    final choices = data['choices'];
    final first = choices is List ? choices.firstOrNull : null;
    if (first is Map) {
      if (first['finish_reason'] is String) _finish = first['finish_reason'];
      for (final part in [first, first['delta'], first['message']]) {
        if (part is! Map) continue;
        for (final field in ['reasoning_content', 'reasoning', 'thinking']) {
          final value = part[field];
          if (value is String && value.trim().isNotEmpty) _thinking = true;
        }
      }
    }
    _recognized |=
        first is Map || data.containsKey('token') || data.containsKey('output');
    final text = _completionText(data);
    if (text.trim().isNotEmpty) _prose = true;
    return text;
  }

  Stream<String> read(Stream<List<int>> body) async* {
    var sse = false;
    final json = StringBuffer();
    await for (final line
        in body
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .timeout(
              NovelAiTextService._streamIdleTimeout,
              onTimeout: (sink) => sink.addError(
                NovelAiTextException(
                  zh
                      ? '$model：续写流长时间无响应，已自动停止。'
                      : '$model: Stream stalled with no response and was stopped.',
                ),
              ),
            )) {
      final value = line.trim();
      if (value.isEmpty || value.startsWith(':')) continue;
      if (value.startsWith('event:')) {
        if (value.substring(6).trim() == 'error') {
          _error(
            '续写接口在传输中报错，请稍后重试。',
            'The service reported a streaming error. Retry later.',
          );
        }
        continue;
      }
      if (value.startsWith('id:') || value.startsWith('retry:')) continue;
      if (!value.startsWith('data:')) {
        if (!sse) json.writeln(line);
        continue;
      }
      sse = true;
      final raw = value.substring(5).trim();
      if (raw == '[DONE]') break;
      if (raw.isEmpty) continue;
      final chunk = _frame(raw);
      if (chunk.isNotEmpty) yield chunk;
    }
    if (!sse && json.isNotEmpty) {
      final text = _frame(json.toString());
      if (text.isNotEmpty) yield text;
    }
    if (_prose) return;
    if (_finish == 'length' || _thinking) {
      _error(
        '没有返回可用正文，请调大「每次续写篇幅」或补充剧情引导。',
        'No prose returned. Increase continuation length or add plot guidance.',
      );
    }
    if (_finish == 'stop') {
      throw NovelAiTextException(
        zh ? '$model 在输出正文前已停止。' : '$model stopped before generating prose.',
        stoppedBeforeText: true,
      );
    }
    if (!_recognized && (sse || json.isNotEmpty)) {
      _error(
        '未识别到正文数据，请检查文本接口和代理设置。',
        'Unrecognized response. Check the text endpoint and proxy settings.',
      );
    }
    _error('续写只收到空响应，请稍后重试。', 'Empty response. Please try again.');
  }
}
