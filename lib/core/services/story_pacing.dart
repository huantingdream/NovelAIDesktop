part of 'novelai_text_service.dart';

/// Computed only from the selected chapter as it appears in the editor.
/// Script additions, earlier chapters and context clipping do not count.
class _ChapterPacing {
  const _ChapterPacing(this.target, this.written, this.charsPerToken);

  final int target;
  final int written;
  final double charsPerToken;

  // Reuse the scan for the meter, prompt and request on the same projection.
  static final _metrics = Expando<StoryTextMetrics>();

  static _ChapterPacing? of(StoryDocument doc, int globalTarget) {
    final source = doc.continuity;
    if (source == null || !source.selected || doc.adventureMode) return null;
    final target = doc.book.chapters.first.targetChars ?? globalTarget;
    if (target <= 0) return null;
    final metrics = _metrics[doc] ??= StoryTextMetrics.analyze(doc.content);
    // The editor excludes whitespace, so Latin text has fewer counted
    // characters per token than in the context-size estimate.
    final cjk =
        metrics.cjkChars * 2 > metrics.effectiveChars ||
        (metrics.latinWords == 0 && source.zh);
    return _ChapterPacing(target, metrics.effectiveChars, cjk ? 1.3 : 3.2);
  }

  int get remaining => target - written;
  bool get nearEnd => written * 10 >= target * 9 && remaining <= 160;

  // Leave a short final paragraph while advancing the scene. The ceiling
  // depends on the text alone, so applying it to an adjusted config is safe.
  int get _available {
    if (nearEnd) return remaining;
    final reserve = math.min(80, math.min(target ~/ 10, remaining ~/ 3));
    return remaining - reserve;
  }

  int get _tokenCeiling =>
      math.max(16, (_available / charsPerToken).ceil() + 3);

  StoryGenerationConfig apply(StoryGenerationConfig config) {
    if (remaining <= 0 || _tokenCeiling >= config.maxLength) return config;
    return config.copyWith(maxLength: _tokenCeiling);
  }

  int plannedChars(int maxLength) =>
      math.min(_available, (maxLength * charsPerToken).round());

  bool canFinish(int maxLength) =>
      nearEnd && remaining <= (maxLength * charsPerToken).ceil();

  /// Custom providers normally get extra headroom for variable tokenization
  /// or reasoning. Bound the prose portion as the target approaches.
  int customLimit(int usual, {required bool reasoning}) {
    if (remaining <= 0) return usual;
    return math.min(usual, _tokenCeiling + (reasoning ? 512 : 0));
  }
}
