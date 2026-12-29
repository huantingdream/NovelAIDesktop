import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../models/ai_models.dart';
import '../models/story_models.dart';
import 'novelai_text_service.dart';

typedef _Key = ({String scope, String chapter, int start});
typedef _Summary = ({int end, String digest, String text});
typedef _Window = ({StoryChapter chapter, int start, int end});

/// Request-local recaps of omitted prose. Pass only a storyForModel projection.
/// Neither the manuscript nor any of the user's chapter notes are rewritten.
class StoryContextCompressor {
  // summarizeChapter splits inputs above 12,000 UTF-16 units into several
  // calls. Leave a spare unit for moving a boundary off a surrogate pair.
  static const _block = 11999;
  static const _maxWindows = 3;
  static const _cacheLimit = 96;
  final _cache = <_Key, _Summary>{};
  Future<void> _pending = Future.value();
  int _epoch = 0;

  /// Invalidate queued work as well as results still in transit.
  void clear() {
    cancelPending();
    _cache.clear();
  }

  /// A new continuation must not queue behind a cancelled HTTP request.
  void cancelPending() {
    _epoch++;
    _pending = Future.value();
  }

  Future<StoryDocument> compress({
    required NovelAiTextService service,
    required AiProfile profile,
    required StoryDocument doc,
    required StoryGenerationConfig config,
    int? subscriptionLimit,
    String guidance = '',
    bool resumeXialong = false,
    bool Function()? cancelled,
    void Function()? onStart,
    void Function()? onFailure,
  }) async {
    final epoch = _epoch;
    bool stopped() => epoch != _epoch || (cancelled?.call() ?? false);
    if (stopped() ||
        profile.baseUrl.trim().isEmpty ||
        profile.model.trim().isEmpty ||
        doc.id.isEmpty) {
      return doc;
    }

    // Serialize per controller. A duplicate request sees the first one's
    // completed cache instead of opening a second set of provider calls.
    final previous = _pending;
    final gate = Completer<void>();
    _pending = gate.future;
    try {
      await previous;
      if (stopped()) return doc;
      final original = StoryContextBuilder.forGeneration(
        doc,
        config,
        guidance: guidance,
        subscriptionLimit: subscriptionLimit,
        resumeXialong: resumeXialong,
      );
      if (!original.trimmedPrefix || original.promptText.isEmpty) return doc;
      // Keep an anchor for the opening and spend the rest on the newest
      // omissions. Do not bill another three calls on an unchanged retry.
      final windows = <_Window>[];
      var skipped = false;
      for (final window in _windows(doc, original)) {
        if (windows.length < _maxWindows) {
          windows.add(window);
        } else {
          windows.last = window;
          skipped = true;
        }
      }
      if (windows.isEmpty) return doc;
      // No API keys, raw URLs, or manuscript passages in the cache keys.
      final scope = _hash(
        jsonEncode([
          doc.id,
          doc.createdAtMs,
          config.backend.name,
          config.model.id,
          profile.id,
          profile.protocol.name,
          profile.baseUrl.trim(),
          profile.model.trim(),
        ]),
      );
      final recaps = <String, List<String>>{};
      var started = false;
      for (final window in windows.reversed) {
        final chapter = window.chapter;
        final source = chapter.text;
        var start = window.start;
        while (start < window.end) {
          if (stopped()) return doc;
          final key = (scope: scope, chapter: chapter.id, start: start);
          final saved = _cache[key];
          // Minor changes in the space taken by guidance or chapter targets
          // can move the cutoff backwards. Reuse only a still-identical span.
          if (saved != null &&
              saved.end <= source.length &&
              saved.end <= window.end + 128 &&
              saved.digest == _hash(source.substring(start, saved.end))) {
            _cache.remove(key);
            _cache[key] = saved;
            (recaps[chapter.id] ??= []).add(saved.text);
            start = saved.end;
            continue;
          }
          // As the author types, keep an already summarized prefix intact.
          // Accumulate new omissions before paying for another recap.
          if (start != window.start && window.end - start < 1024) break;
          final excerpt = source.substring(start, window.end);
          if (excerpt.trim().isEmpty) break;
          if (!started) {
            started = true;
            onStart?.call();
          }
          if (stopped()) return doc;
          final String text;
          try {
            text = (await service.summarizeChapter(
              profile: profile,
              text: excerpt,
            )).trim();
            if (text.isEmpty || text.length > 2400 || text == excerpt.trim()) {
              throw const FormatException('Invalid story recap');
            }
          } catch (_) {
            if (!stopped()) onFailure?.call();
            return doc;
          }
          if (stopped()) return doc;
          _cache[key] = (end: window.end, digest: _hash(excerpt), text: text);
          if (_cache.length > _cacheLimit) _cache.remove(_cache.keys.first);
          (recaps[chapter.id] ??= []).add(text);
          break;
        }
        if (skipped && window == windows.last) {
          recaps[chapter.id]?.add('…');
        }
      }
      if (recaps.isEmpty || stopped()) return doc;
      return _project(doc, original, recaps, service.zh);
    } finally {
      gate.complete();
    }
  }

  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  static int _boundary(String text, int index) {
    if (index <= 0 || index >= text.length) return index;
    final unit = text.codeUnitAt(index);
    return unit >= 0xdc00 && unit <= 0xdfff ? index - 1 : index;
  }

  // Work backwards from the point where the ordinary builder retained prose.
  // In whole-book mode the previous chapters are already in doc.content.
  static Iterable<_Window> _windows(
    StoryDocument doc,
    AssembledStoryContext context,
  ) sync* {
    Iterable<_Window> chapterWindows(StoryChapter chapter, int end) sync* {
      if (chapter.summary.trim().isNotEmpty || chapter.id.isEmpty) return;
      final text = chapter.text;
      while (end > 0) {
        final start = (end - 1) ~/ _block * _block;
        if (end - start >= 128) {
          yield (
            chapter: chapter,
            start: _boundary(text, start),
            end: _boundary(text, end),
          );
        }
        end = start;
      }
    }

    var offset = doc.book.length;
    for (final chapter in doc.book.chapters.reversed) {
      offset -= chapter.text.length;
      final end = math.min(
        chapter.text.length,
        context.omittedProseChars - offset,
      );
      if (end > 0) yield* chapterWindows(chapter, end);
    }
    final history = doc.continuity;
    if (history == null || !history.selected) return;
    for (final chapter in history.previous.reversed) {
      final text = chapter.text.trimRight();
      final end = chapter.id == context.previousEndingChapterId
          ? text.length - context.previousEndingChars
          : text.length;
      if (end < 128 || chapter.summary.trim().isNotEmpty) continue;
      // A previous chapter may already fit in full as a short excerpt.
      if (end <= context.promptText.length &&
          context.promptText.contains(text.substring(0, end).trim())) {
        continue;
      }
      yield* chapterWindows(chapter, end);
    }
  }

  static StoryDocument _project(
    StoryDocument doc,
    AssembledStoryContext original,
    Map<String, List<String>> recaps,
    bool zh,
  ) {
    final history = doc.continuity;
    final earlier = history?.previous ?? const <StoryChapter>[];
    final rows = <StoryChapter>[];
    for (final chapter in earlier) {
      final recap = recaps.remove(chapter.id)?.join('\n');
      if (recap == null || chapter.summary.trim().isNotEmpty) {
        rows.add(chapter);
        continue;
      }
      // Keep existing keyword matches if the provider paraphrased a name
      // from the excerpt. No lore entries are sent to the summarizer.
      final keys = <String>{};
      late final prose = chapter.text.toLowerCase();
      for (final entry in original.triggeredLorebook) {
        if (entry.matchesText(recap)) continue;
        final key = entry.keys
            .map((e) => e.trim())
            .where((key) => key.isNotEmpty && prose.contains(key.toLowerCase()))
            .firstOrNull;
        if (key != null) keys.add(key);
      }
      rows.add(
        chapter.copyWith(
          summary: keys.isEmpty ? recap : '${keys.join(' · ')}\n$recap',
        ),
      );
    }
    // Empty prose is intentional. A recap for the clipped beginning of the
    // current chapter must never replace the actual preceding chapter's ending.
    final chapterById = {for (final ch in doc.book.chapters) ch.id: ch};
    for (final recap in recaps.entries) {
      final summaryText = recap.value.join('\n');
      final sourceProse = (chapterById[recap.key]?.text ?? doc.content)
          .toLowerCase();
      final keys = <String>{};
      for (final entry in original.triggeredLorebook) {
        if (entry.matchesText(summaryText)) continue;
        final key = entry.keys
            .map((e) => e.trim())
            .where(
              (key) =>
                  key.isNotEmpty && sourceProse.contains(key.toLowerCase()),
            )
            .firstOrNull;
        if (key != null) keys.add(key);
      }
      rows.add(
        StoryChapter(
          id: recap.key,
          // The pacing cue compares the current and previous volumes.
          volumeId: earlier.lastOrNull?.volumeId ?? '',
          title: '',
          text: '',
          summary: keys.isEmpty
              ? summaryText
              : '${keys.join(' · ')}\n$summaryText',
        ),
      );
    }
    return doc.copyWith(
      continuity: (
        previous: List<StoryChapter>.unmodifiable(rows),
        title: history?.title ?? '',
        outline: history?.outline ?? doc.book.outline,
        zh: history?.zh ?? zh,
        selected: history?.selected ?? false,
      ),
      updatedAtMs: doc.updatedAtMs,
    );
  }
}
