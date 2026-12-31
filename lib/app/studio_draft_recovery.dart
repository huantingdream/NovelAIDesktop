part of 'app_controller.dart';

/// Changes to the image draft produce new immutable config / block objects.
/// Keep ordinary UI and network notifications off the disk write path.
class _DraftRecovery {
  _DraftRecovery(this.c);
  final AppController c;
  StudioDraft? pending;
  bool enabled = true;
  bool failed = false;
  bool _finished = false;
  bool _dirty = false;
  File? _file;
  Timer? _timer;
  Future<void> _writes = Future.value();
  Object? _observed;
  GenerationConfig _baseline = const GenerationConfig();
  static const _maxBytes = 8 * 1024 * 1024;

  Object get _signature => (
    c._config,
    c._promptBlocks,
    c._useBlocksMode,
    c.activeCharacterIndex,
    c._activePreset,
    c._studioImages,
  );

  Future<void> initialize(bool preference) async {
    enabled = preference;
    _baseline = c._generationDefaults.config;
    try {
      final file = await c._storage.studioDraftFile();
      _file = file;
      final tmp = File('${file.path}.tmp');
      if (await tmp.exists()) await tmp.delete();
      if (await file.exists()) {
        if (enabled && await file.length() <= _maxBytes) {
          pending = StudioDraft.decode(await file.readAsString());
        }
        if (pending == null) await file.delete();
      }
    } catch (_) {
      failed = true;
    }
    if (c._disposed) return;
    _observed = _signature;
    c.addListener(_track);
  }

  void _track() {
    final next = _signature;
    if (_observed == next) return;
    _observed = next;
    if (!enabled || _finished || pending != null || _file == null) return;
    _dirty = true;
    // A bounded interval also saves during continuous typing or dragging.
    _timer ??= Timer(const Duration(milliseconds: 450), flush);
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _dirty = false;
  }

  void dispose() {
    _cancel();
    c.removeListener(_track);
  }

  Future<void> setEnabled(bool value) async {
    if (enabled == value && !failed) return;
    enabled = value;
    pending = null;
    _cancel();
    c._notifyIfAlive();
    if (value) {
      _dirty = true;
      await flush();
    } else {
      await _write(null);
    }
  }

  Future<void> resolve(bool restore) async {
    final draft = pending;
    if (draft == null || _finished) return;
    pending = null;
    if (restore) {
      c._config = draft.config;
      c._useBlocksMode = draft.useBlocks;
      c._promptBlocks = List.of(draft.blocks);
      c._characterPromptBlocks = draft.characterBlocks
          .map((l) => List<PromptBlock>.of(l))
          .toList();
      c._activeCharacterIndex = draft.activeCharacter;
      // A name is not unique. Legacy drafts only restore the display name.
      c._activePreset =
          c._presets.where((p) => p.id == draft.presetId).firstOrNull ??
          Preset(id: '', name: draft.presetName);
      c._undoSnapshot = null;
      c._studioMode = StudioWorkspaceMode.image;
      c._destination = AppDestination.studio;
      c._ensureCharacterBlocksAligned();
    }
    _observed = _signature;
    c._notifyIfAlive();
    // Preserve the existing checkpoint until the first edit or a clean exit.
    if (!restore) await _write(null);
  }

  Future<void> finish() {
    if (_finished) return _writes;
    _finished = true;
    _cancel();
    // Closing at the prompt is not permission to throw away the prior draft.
    if (pending != null) return _writes;
    return _write(null);
  }

  Future<void> flush() {
    if (!_dirty || pending != null || _finished || !enabled) return _writes;
    _cancel();
    final base = c._studioImages.base;
    final draft = StudioDraft(
      savedAt: DateTime.now(),
      config: base == null
          ? c._config
          : c._config.copyWith(
              img2img: Img2ImgSettings(
                strength: base.strength,
                noise: base.noise,
                colorCorrect: base.colorCorrect,
                extraNoiseSeed: c._config.img2img?.extraNoiseSeed,
              ),
            ),
      blocks: c.promptBlocks,
      characterBlocks: List.generate(
        c._config.characters.length,
        c.characterPromptBlocks,
      ),
      useBlocks: c._useBlocksMode,
      activeCharacter: c.activeCharacterIndex,
      presetName: c.activePresetName,
      presetId: c._activePreset?.id,
      hadImages: c._studioImages.items.isNotEmpty,
    );
    return _write(draft);
  }

  Future<void> _write(StudioDraft? draft) {
    // Queue deletes after any in-flight replacement. A late debounce cannot
    // recreate a checkpoint after opt-out, discard, or normal app exit.
    return _writes = _writes.then((_) async {
      try {
        final file = _file ??= await c._storage.studioDraftFile();
        final tmp = File('${file.path}.tmp');
        if (draft == null || !draft.hasChanges(_baseline)) {
          if (await file.exists()) await file.delete();
          if (await tmp.exists()) await tmp.delete();
        } else {
          final bytes = utf8.encode(draft.encode());
          if (bytes.length > _maxBytes) throw const FormatException();
          await file.parent.create(recursive: true);
          try {
            await tmp.writeAsBytes(bytes, flush: true);
            await renameFileWithRetry(tmp, file.path);
          } finally {
            if (await tmp.exists()) await tmp.delete();
          }
        }
        if (failed) {
          failed = false;
          c._notifyIfAlive();
        }
      } catch (_) {
        if (!failed) {
          failed = true;
          c._notifyIfAlive();
        }
      }
    });
  }
}
