import '../models/prompt_models.dart';

class PromptLintResult {
  const PromptLintResult({
    required this.tags,
    required this.chars,
    required this.warnings,
  });

  final int tags;
  final int chars;
  final List<String> warnings;
}

class SplitPromptParts {
  const SplitPromptParts({
    required this.style,
    required this.prompt,
    required this.quality,
  });

  final String style;
  final String prompt;
  final String quality;
}

abstract final class PromptTools {
  static final RegExp _weightRe = RegExp(r'^(-?\d+(?:\.\d+)?)::([\s\S]+)::$');
  static final RegExp _parenWeightRe = RegExp(
    r'^\(([\s\S]+):[+-]?(?:\d+(?:\.\d*)?|\.\d+)\)$',
  );

  static const Set<String> _styleTags = {
    'watercolor',
    'watercolor painting',
    'watercolor (medium)',
    'watercolour',
    'gouache',
    'oil painting',
    'oil painting (medium)',
    'acrylic painting',
    'pastel (medium)',
    'colored pencil (medium)',
    'pencil drawing',
    'ink painting',
    'ink wash painting',
    'traditional media',
    'digital painting',
    'digital art',
    'anime style',
    'anime art',
    'anime coloring',
    'anime screencap',
    'manga style',
    'pixel art',
    'pixel art style',
    'illustration',
    'flat color',
    'flat colors',
    'cel shading',
    'cell shading',
    'soft shading',
    'painterly',
    'painterly style',
    'sketch',
    'lineart',
    'line art',
    'monochrome',
    'greyscale',
    'grayscale',
    'comic style',
    'retro artstyle',
    'photorealistic',
    'realistic',
    'semi-realistic',
    '3d render',
    'ukiyo-e',
    'sumi-e',
    'impasto',
    'art nouveau',
    'art deco',
    '水彩',
    '水彩画',
    '油画',
    '水墨画',
    '日系插画',
    '动漫风',
    '像素画',
    '厚涂',
    '平涂',
    '赛璐璐',
    '素描',
  };

  static const Set<String> _qualityTags = {
    'masterpiece',
    'best quality',
    'amazing quality',
    'great quality',
    'very high quality',
    'highest quality',
    'high quality',
    'ultra quality',
    'ultra high quality',
    'excellent quality',
    'absurdres',
    'incredibly absurdres',
    'highres',
    'high resolution',
    'very aesthetic',
    'aesthetic',
    'extremely aesthetic',
    'beautiful color',
    'beautiful colors',
    'highly detailed',
    'ultra detailed',
    'ultra-detailed',
    'extremely detailed',
    'very detailed',
    'intricate details',
    'high detail',
    'super detailed',
    '4k',
    '8k',
    'uhd',
    'no watermark',
    'no text',
    '杰作',
    '最佳质量',
    '最高质量',
    '高质量',
    '高分辨率',
    '高清',
    '极致细节',
  };

  static String normalizePromptLines(String text) {
    final cleaned = text
        .replaceAll('\u00A0', ' ')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final lines = cleaned
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    return lines.join('\n');
  }

  static double roundWeight(double w) => (w * 20).round() / 20.0;

  static double clampWeight(double w) => roundWeight(w).clamp(0.1, 3.0);

  static String formatWeight(double w) {
    final rounded = roundWeight(w);
    if (rounded == rounded.roundToDouble()) {
      return rounded.toStringAsFixed(1);
    }
    return rounded.toString();
  }

  static String applyWeight(String text, double weight) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return '';
    final w = clampWeight(weight);
    final match = _weightRe.firstMatch(trimmed);
    final inner = match != null ? match.group(2)!.trim() : trimmed;
    if ((w - 1.0).abs() < 0.001) return inner;
    return '${formatWeight(w)}::$inner::';
  }

  static String stepSelectionWeight(String text, double delta) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return text;
    final match = _weightRe.firstMatch(trimmed);
    final current = match != null
        ? (double.tryParse(match.group(1)!) ?? 1.0)
        : 1.0;
    final base = current > 0 ? current : 1.0;
    final next = clampWeight(base + delta);
    final lead = RegExp(r'^\s*').stringMatch(text) ?? '';
    final trail = RegExp(r'\s*$').stringMatch(text) ?? '';
    return '$lead${applyWeight(trimmed, next)}$trail';
  }

  static String wrapChoice(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return '||option1|option2||';
    if (RegExp(r'^\|\|[\s\S]+\|\|$').hasMatch(trimmed)) return text;
    final lead = RegExp(r'^\s*').stringMatch(text) ?? '';
    final trail = RegExp(r'\s*$').stringMatch(text) ?? '';
    final body = trimmed.contains('|')
        ? trimmed
        : trimmed
              .split(RegExp(r'[,，、]+'))
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .join('|');
    return '$lead||${body.isEmpty ? trimmed : body}||$trail';
  }

  static List<String> splitTopLevelTags(String text) {
    final clean = normalizePromptLines(text);
    if (clean.isEmpty) return const [];
    final out = <String>[];
    final buf = StringBuffer();
    var brace = 0;
    var bracket = 0;
    var paren = 0;
    var inWeight = false;
    var inChoice = false;

    for (var i = 0; i < clean.length; i++) {
      final ch = clean[i];
      final next = i + 1 < clean.length ? clean[i + 1] : '';
      if (ch == '|' && next == '|') {
        inChoice = !inChoice;
        buf.write('||');
        i++;
        continue;
      }
      if (ch == ':' && next == ':') {
        inWeight = !inWeight;
        buf.write('::');
        i++;
        continue;
      }
      if (ch == '{') {
        brace++;
      } else if (ch == '}' && brace > 0) {
        brace--;
      } else if (ch == '[') {
        bracket++;
      } else if (ch == ']' && bracket > 0) {
        bracket--;
      } else if (ch == '(') {
        paren++;
      } else if (ch == ')' && paren > 0) {
        paren--;
      }

      if ((ch == ',' || ch == '，' || ch == '\n') &&
          brace == 0 &&
          bracket == 0 &&
          paren == 0 &&
          !inWeight &&
          !inChoice) {
        final item = buf.toString().trim();
        if (item.isNotEmpty) out.add(item);
        buf.clear();
        continue;
      }
      buf.write(ch);
    }
    final tail = buf.toString().trim();
    if (tail.isNotEmpty) out.add(tail);
    return out;
  }

  static String cleanAndDedupePrompt(String text) {
    final clean = normalizePromptLines(text);
    if (clean.isEmpty) return '';
    final seen = <String>{};
    final outLines = <String>[];
    for (final line in clean.split('\n')) {
      final tags = splitTopLevelTags(line);
      final kept = <String>[];
      for (final raw in tags) {
        final norm = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
        final key = norm.toLowerCase();
        if (norm.isEmpty || seen.contains(key)) continue;
        seen.add(key);
        kept.add(norm);
      }
      if (kept.isNotEmpty) {
        outLines.add(kept.join(', '));
      }
    }
    return outLines.join(',\n');
  }

  static PromptLintResult lintPrompt(String text) {
    final clean = normalizePromptLines(text);
    if (clean.isEmpty) {
      return const PromptLintResult(tags: 0, chars: 0, warnings: []);
    }
    final warnings = <String>[];
    var brace = 0;
    var bracket = 0;
    var paren = 0;
    var weightMarks = 0;
    var choiceMarks = 0;

    for (var i = 0; i < clean.length; i++) {
      final ch = clean[i];
      final next = i + 1 < clean.length ? clean[i + 1] : '';
      if (ch == ':' && next == ':') {
        weightMarks++;
        i++;
        continue;
      }
      if (ch == '|' && next == '|') {
        choiceMarks++;
        i++;
        continue;
      }
      if (ch == '{') {
        brace++;
      } else if (ch == '}') {
        brace--;
      } else if (ch == '[') {
        bracket++;
      } else if (ch == ']') {
        bracket--;
      } else if (ch == '(') {
        paren++;
      } else if (ch == ')') {
        paren--;
      }
    }

    if (brace != 0) warnings.add(brace > 0 ? '缺少闭合 }' : '多出 }');
    if (bracket != 0) warnings.add(bracket > 0 ? '缺少闭合 ]' : '多出 ]');
    if (paren != 0) warnings.add(paren > 0 ? '缺少闭合 )' : '多出 )');
    if (weightMarks % 2 != 0) warnings.add('权重 :: 未成对闭合');
    if (choiceMarks % 2 != 0) warnings.add('随机 || 未成对闭合');

    return PromptLintResult(
      tags: splitTopLevelTags(clean).length,
      chars: clean.length,
      warnings: warnings,
    );
  }

  static String _classifyTag(String raw, [int depth = 0]) {
    if (depth > 8 || raw.contains('|') || raw.contains(r'\,')) {
      return 'prompt';
    }
    final w = _weightRe.firstMatch(raw);
    final p = _parenWeightRe.firstMatch(raw);
    String? inside = w?.group(2) ?? p?.group(1);
    if (inside == null && raw.length >= 2) {
      final first = raw[0];
      final last = raw[raw.length - 1];
      if ((first == '{' && last == '}') ||
          (first == '[' && last == ']') ||
          (first == '(' && last == ')')) {
        inside = raw.substring(1, raw.length - 1);
      }
    }
    if (inside != null) {
      final subTags = splitTopLevelTags(inside);
      if (subTags.isEmpty) return 'prompt';
      final kinds = subTags.map((t) => _classifyTag(t, depth + 1)).toSet();
      return kinds.length == 1 ? kinds.first : 'prompt';
    }

    final norm = raw.toLowerCase().replaceAll(RegExp(r'[_\s]+'), ' ').trim();
    if (_qualityTags.contains(norm)) return 'quality';
    if (_styleTags.contains(norm) ||
        RegExp(r'^(?:artist|style|art style|画师|画风|风格)\s*:\s*[^:,|{}\[\]]')
            .hasMatch(norm) ||
        RegExp(r'^.+\s+\((?:style|medium)\)$').hasMatch(norm)) {
      return 'style';
    }
    return 'prompt';
  }

  /// Auto-splits a positive prompt into Style, Subject, and Quality sections.
  static SplitPromptParts splitPromptParts(String original) {
    final tags = splitTopLevelTags(original);
    if (tags.isEmpty) {
      return SplitPromptParts(style: '', prompt: original.trim(), quality: '');
    }
    final style = <String>[];
    final prompt = <String>[];
    final quality = <String>[];
    for (final tag in tags) {
      final bucket = _classifyTag(tag);
      if (bucket == 'style') {
        style.add(tag);
      } else if (bucket == 'quality') {
        quality.add(tag);
      } else {
        prompt.add(tag);
      }
    }
    return SplitPromptParts(
      style: style.join(', '),
      prompt: prompt.join(', '),
      quality: quality.join(', '),
    );
  }

  /// Compiles active (non-muted) prompt blocks into the final NovelAI string,
  /// applying each block's weight while strictly excluding titles & notes.
  static String compileBlocks(List<PromptBlock> blocks) {
    final segments = <String>[];
    for (final b in blocks) {
      if (b.muted) continue;
      if (b.content.trim().isEmpty) continue;
      // A neutral block must preserve imported syntax, including an explicit
      // 1.25::...:: weight and paragraph breaks in a natural-language prompt.
      segments.add(
        b.weight == 1
            ? b.content.trim()
            : applyWeight(normalizePromptLines(b.content), b.weight),
      );
    }
    return segments.join(',\n');
  }

  /// Appends [addition] to [existing] using clean `,\n` joining.
  static String appendPrompt(String existing, String addition) {
    final a = normalizePromptLines(existing);
    final b = normalizePromptLines(addition);
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    final cleanA = a.replaceAll(RegExp(r'[,，]+\s*$'), '');
    return '$cleanA,\n$b';
  }

  static String _cleanSegment(String segment) =>
      normalizePromptLines(segment).replaceAll(RegExp(r'[,，]+\s*$'), '').trim();

  static bool _isLeftSegmentBoundary(String prompt, int start) {
    var i = start - 1;
    while (i >= 0 && (prompt[i] == ' ' || prompt[i] == '\t')) {
      i--;
    }
    if (i < 0) return true;
    final ch = prompt[i];
    return ch == ',' || ch == '，' || ch == '\n' || ch == '\r';
  }

  static bool _isRightSegmentBoundary(String prompt, int end) {
    var i = end;
    while (i < prompt.length && (prompt[i] == ' ' || prompt[i] == '\t')) {
      i++;
    }
    if (i >= prompt.length) return true;
    final ch = prompt[i];
    return ch == ',' || ch == '，' || ch == '\n' || ch == '\r';
  }

  /// Finds the first exact occurrence of [segment] in [prompt] bounded by
  /// prompt edges, commas, or newlines so partial tag matches are ignored.
  static ({int start, int end})? findPromptSegment(
    String prompt,
    String segment,
  ) {
    final needle = _cleanSegment(segment);
    if (prompt.isEmpty || needle.isEmpty) return null;
    var from = 0;
    while (from <= prompt.length - needle.length) {
      final idx = prompt.indexOf(needle, from);
      if (idx < 0) return null;
      final end = idx + needle.length;
      if (_isLeftSegmentBoundary(prompt, idx) &&
          _isRightSegmentBoundary(prompt, end)) {
        return (start: idx, end: end);
      }
      from = idx + 1;
    }
    return null;
  }

  static bool containsPromptSegment(String prompt, String segment) =>
      findPromptSegment(prompt, segment) != null;

  /// Removes the first boundary-safe occurrence of [segment] from [prompt],
  /// cleaning up its adjacent separator without leaving dangling commas.
  static String removePromptSegment(String prompt, String segment) {
    final match = findPromptSegment(prompt, segment);
    if (match == null) return prompt;

    var removeStart = match.start;
    var removeEnd = match.end;

    var right = removeEnd;
    while (right < prompt.length &&
        (prompt[right] == ' ' || prompt[right] == '\t')) {
      right++;
    }
    if (right < prompt.length &&
        (prompt[right] == ',' || prompt[right] == '，')) {
      right++;
      while (right < prompt.length &&
          (prompt[right] == ' ' ||
              prompt[right] == '\t' ||
              prompt[right] == '\r' ||
              prompt[right] == '\n')) {
        right++;
      }
      removeEnd = right;
    } else if (right < prompt.length &&
        (prompt[right] == '\r' || prompt[right] == '\n')) {
      while (right < prompt.length &&
          (prompt[right] == '\r' || prompt[right] == '\n')) {
        right++;
      }
      removeEnd = right;
    } else {
      // Removing the trailing segment: strip the preceding separator too.
      var left = removeStart;
      while (left > 0 &&
          (prompt[left - 1] == ' ' || prompt[left - 1] == '\t')) {
        left--;
      }
      if (left > 0 && (prompt[left - 1] == '\n' || prompt[left - 1] == '\r')) {
        while (left > 0 &&
            (prompt[left - 1] == '\n' || prompt[left - 1] == '\r')) {
          left--;
        }
        while (left > 0 &&
            (prompt[left - 1] == ' ' || prompt[left - 1] == '\t')) {
          left--;
        }
      }
      if (left > 0 && (prompt[left - 1] == ',' || prompt[left - 1] == '，')) {
        left--;
        while (left > 0 &&
            (prompt[left - 1] == ' ' || prompt[left - 1] == '\t')) {
          left--;
        }
      }
      removeStart = left;
    }

    final result = prompt.replaceRange(removeStart, removeEnd, '');
    return normalizePromptLines(result)
        .replaceAll(RegExp(r'^[,，\s]+'), '')
        .replaceAll(RegExp(r'[,，\s]+$'), '');
  }

  /// Replaces [oldSegment] in-place with [newSegment] if found on segment
  /// boundaries; otherwise appends [newSegment].
  static String replacePromptSegment(
    String prompt,
    String oldSegment,
    String newSegment,
  ) {
    final cleanNew = _cleanSegment(newSegment);
    if (cleanNew.isEmpty) return removePromptSegment(prompt, oldSegment);
    final match = findPromptSegment(prompt, oldSegment);
    if (match == null) return appendPrompt(prompt, cleanNew);
    return prompt.replaceRange(match.start, match.end, cleanNew);
  }
}
