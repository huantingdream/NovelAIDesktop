part of 'app_controller.dart';

/// Only an explicit continuation may call a tokenizer or an external model.
/// Keep request-time projections separate from the editable book.
extension _StoryRequestPreparation on AppController {
  Future<AssembledStoryContext?> _prepareStoryRequest({
    required NovelAiTextService service,
    required StoryDocument source,
    required StoryGenerationConfig config,
    required AiProfile? profile,
    required StoryScriptRunner? runner,
    required String guidance,
    required bool resume,
    required bool Function() stale,
  }) async {
    final stop = _stopPreparing = Completer<void>();
    bool cancelled() => stop.isCompleted || stale();
    if (cancelled()) return null;
    final custom = config.backend == StoryEngineBackend.customAi;
    final budget = storyContextBudget(config);
    var limit = budget.subscriptionLimit;
    AssembledStoryContext build(StoryDocument doc) =>
        StoryContextBuilder.forGeneration(
          doc,
          config,
          guidance: guidance,
          resumeXialong: resume,
          subscriptionLimit: limit,
        );

    // At high occupancy punctuation, names and mixed scripts can push a
    // locally estimated prompt over the account or user-selected window.
    // Measure at the same endpoint that will receive the continuation.
    Future<int?> tighterInput(AssembledStoryContext prompt) async {
      if (custom ||
          !isLoggedIn ||
          !config.model.usesOpenAiEndpoint ||
          prompt.promptText.isEmpty ||
          cancelled() ||
          (limit == budget.subscriptionLimit &&
              !budget.needsTokenCheck(prompt.estimatedTokens))) {
        return null;
      }
      try {
        final ids = await Future.any<List<int>?>([
          service
              .encodeText(
                token: _novelAiToken,
                model: config.model,
                text: prompt.promptText,
              )
              .timeout(const Duration(seconds: 8)),
          stop.future.then((_) => null),
        ]);
        if (ids == null || ids.length <= budget.inputLimit) return null;
        // Rebuild with a small margin for a changed token distribution.
        return (prompt.estimatedTokens * budget.inputLimit * 0.96 / ids.length)
            .floor();
      } catch (_) {
        // A custom proxy may support generation but omit the tokenizer.
        return null;
      }
    }

    var projected = source;
    // Never count a pre-script prompt remotely. Run each script hook once.
    final local = runner == null ? build(source) : null;
    if (local != null) {
      final smaller = await tighterInput(local);
      if (cancelled()) return null;
      if (smaller != null) limit = smaller + budget.reservedOutput;
    }
    if (profile != null &&
        runner?.transformsContext != true &&
        config.compressContext &&
        _storyConfig.compressContext &&
        profile == activeAiProfile &&
        profile.baseUrl.trim().isNotEmpty &&
        (custom || isLoggedIn) &&
        (local == null ||
            local.trimmedPrefix ||
            limit != budget.subscriptionLimit)) {
      final result = await Future.any<StoryDocument?>([
        _storyCompressor.compress(
          service: service,
          profile: profile,
          doc: source,
          config: config,
          subscriptionLimit: limit,
          guidance: guidance,
          resumeXialong: resume,
          cancelled: () =>
              cancelled() ||
              profile != activeAiProfile ||
              !_storyConfig.compressContext,
          onStart: () => _setCompressingStory(true),
          onFailure: () =>
              _recapFailed = (story: source.id, chapter: activeChapterId),
        ),
        stop.future.then((_) => null),
      ]);
      if (result == null || cancelled()) return null;
      projected = result;
      _setCompressingStory(false);
    }
    if (cancelled()) return null;
    if (local != null &&
        identical(source, projected) &&
        limit == budget.subscriptionLimit) {
      return local;
    }

    final prepared = runner == null
        ? build(projected)
        : await runner.prepare(
            projected,
            config,
            guidance: guidance,
            resumeXialong: resume,
            subscriptionLimit: limit,
          );
    final smaller = await tighterInput(prepared);
    if (cancelled()) return null;
    if (smaller == null) return prepared;
    if (runner != null) {
      return prepared.withScriptText(
        prepared.promptText,
        tighterLimit: smaller,
      );
    }
    limit = smaller + budget.reservedOutput;
    return build(projected);
  }
}
