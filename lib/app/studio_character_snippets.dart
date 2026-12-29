part of 'app_controller.dart';

extension StudioCharacterSnippets on AppController {
  SnippetCategory categoryForSnippet(Snippet source) {
    return categories.where((c) => c.name == source.category).firstOrNull ??
        SnippetCategory(name: source.category, target: source.target);
  }

  Snippet _rootSnippetFor(Snippet item) {
    final source = snippetTree.byId[item.id] ?? item;
    final parentId = source.parentId ?? '';
    if (parentId.isEmpty) return source;
    return snippetTree.byId[parentId] ?? source;
  }

  CategorySelectionMode effectiveSelectionModeFor(Snippet item) {
    final source = snippetTree.byId[item.id] ?? item;
    // A snippet explicitly dragged to a different target appends cleanly
    // without triggering category replacement on its original category.
    if (source.target != item.target) return CategorySelectionMode.append;
    return categoryForSnippet(_rootSnippetFor(item)).selectionMode;
  }

  bool isCharacterMaster(Snippet item) {
    if (item.target != SnippetTarget.character) return false;
    // A drop onto a specific card can redirect a regular snippet to that card.
    // Only a real character master can replace the card's current character.
    final source = snippetTree.byId[item.id] ?? item;
    if (source.target != SnippetTarget.character ||
        (source.parentId ?? '').isNotEmpty) {
      return false;
    }
    return categoryForSnippet(source).singleCharacter;
  }

  bool isDedicatedCharacterSlot(Snippet item) {
    if (!isCharacterMaster(item)) return false;
    final source = snippetTree.byId[item.id] ?? item;
    return categoryForSnippet(source).dedicatedCharacterSlot;
  }

  bool _isCharacterSlotEmpty(int index) {
    if (index < 0 || index >= _config.characters.length) return true;
    final role = _config.characters[index];
    return characterPromptBlocks(index).isEmpty &&
        role.prompt.trim().isEmpty &&
        role.negative.trim().isEmpty;
  }

  int resolveCharacterSlotForSnippets({
    required List<Snippet> items,
    int? targetCharacterIndex,
    bool createNewCharacter = false,
    bool allowDedicatedSlot = false,
  }) {
    if (createNewCharacter) return _config.characters.length;
    final desiredIdx = targetCharacterIndex ?? activeCharacterIndex;
    if (allowDedicatedSlot) {
      final master = items.where(isCharacterMaster).firstOrNull;
      if (master != null && isDedicatedCharacterSlot(master)) {
        final targetCategory = (snippetTree.byId[master.id] ?? master).category;
        for (var i = 0; i < _config.characters.length; i++) {
          final existingId = characterMasterId(i);
          if (existingId == null) continue;
          final existing = snippetTree.byId[existingId];
          if (existing != null && existing.category == targetCategory) {
            return i;
          }
        }
        if (_config.characters.isEmpty) return 0;
        if (desiredIdx >= 0 &&
            desiredIdx < _config.characters.length &&
            _isCharacterSlotEmpty(desiredIdx)) {
          return desiredIdx;
        }
        for (var i = 0; i < _config.characters.length; i++) {
          if (_isCharacterSlotEmpty(i)) return i;
        }
        return _config.characters.length;
      }
    }
    return desiredIdx;
  }

  String? _blockRootId(PromptBlock block) {
    final id = block.sourceSnippetId;
    if (id == null) return null;
    return snippetTree.parentById[id]?.id ?? id;
  }

  Set<String> get activePositiveSnippetIds =>
      _promptBlocks.map(_blockRootId).nonNulls.toSet();

  Set<String> activeCharacterSnippetIds(int index) {
    if (index < 0 || index >= _config.characters.length) return const {};
    return characterPromptBlocks(index)
        .where((b) => b.characterMasterId == null)
        .map(_blockRootId)
        .nonNulls
        .toSet();
  }

  Map<String, int> get characterMasterSlotsById {
    final map = <String, int>{};
    for (var i = 0; i < _config.characters.length; i++) {
      final id = characterMasterId(i);
      if (id != null) map.putIfAbsent(id, () => i);
    }
    return map;
  }

  bool isSnippetActiveInStudio(Snippet root, {int? characterIndex}) {
    if (isCharacterMaster(root)) {
      if (isDedicatedCharacterSlot(root)) {
        return characterMasterSlotsById.containsKey(root.id);
      }
      return characterMasterId(characterIndex ?? activeCharacterIndex) ==
          root.id;
    }
    final mode = categoryForSnippet(root).selectionMode;
    if (mode == CategorySelectionMode.append) return false;
    final charIdx = characterIndex ?? activeCharacterIndex;
    return switch (root.target) {
      SnippetTarget.positive => activePositiveSnippetIds.contains(root.id),
      SnippetTarget.character => activeCharacterSnippetIds(
        charIdx,
      ).contains(root.id),
      SnippetTarget.negative => PromptTools.containsPromptSegment(
        _config.negativePrompt,
        root.content,
      ),
      SnippetTarget.characterNegative =>
        charIdx >= 0 &&
            charIdx < _config.characters.length &&
            PromptTools.containsPromptSegment(
              _config.characters[charIdx].negative,
              root.content,
            ),
    };
  }

  List<PromptBlock> _applyBlockSnippets({
    required List<PromptBlock> blocks,
    required List<Snippet> items,
    required SnippetTarget target,
    required Map<String, double> weights,
    required bool allowToggle,
    int colorOffset = 0,
  }) {
    final result = List<PromptBlock>.from(blocks);
    final grouped = <String, List<Snippet>>{};
    final order = <String>[];
    for (final s in items) {
      final source = snippetTree.byId[s.id] ?? s;
      final isRedirected = source.target != s.target;
      final key = isRedirected
          ? '__redirect_${s.id}_${order.length}'
          : ((source.parentId ?? '').isNotEmpty ? source.parentId! : s.id);
      if (!grouped.containsKey(key)) {
        grouped[key] = [];
        order.add(key);
      }
      grouped[key]!.add(s);
    }

    for (final key in order) {
      final bundle = grouped[key]!;
      final first = bundle.first;
      final isRedirected = key.startsWith('__redirect_');
      final root = isRedirected ? first : (snippetTree.byId[key] ?? first);
      final mode = isRedirected
          ? CategorySelectionMode.append
          : categoryForSnippet(root).selectionMode;

      List<PromptBlock> buildBlocks(int insertAt) => bundle
          .asMap()
          .entries
          .map(
            (e) => PromptBlock(
              id: AppController._uuid.v4(),
              title: e.value.name,
              content: e.value.content,
              weight: weights[e.value.id] ?? 1.0,
              colorIndex: (colorOffset + insertAt + e.key) % 6,
              sourceSnippetId: e.value.id,
            ),
          )
          .toList();

      bool isOwnedNonMaster(PromptBlock b) {
        if (target == SnippetTarget.character && b.characterMasterId != null) {
          return false;
        }
        return true;
      }

      if (mode == CategorySelectionMode.append) {
        result.addAll(buildBlocks(result.length));
        continue;
      }

      final selfIndices = <int>[];
      for (var i = 0; i < result.length; i++) {
        if (isOwnedNonMaster(result[i]) && _blockRootId(result[i]) == root.id) {
          selfIndices.add(i);
        }
      }

      if (mode == CategorySelectionMode.toggle) {
        if (selfIndices.isNotEmpty) {
          if (allowToggle) {
            for (final idx in selfIndices.reversed) {
              result.removeAt(idx);
            }
          } else {
            final insertAt = selfIndices.first;
            for (final idx in selfIndices.reversed) {
              result.removeAt(idx);
            }
            result.insertAll(insertAt, buildBlocks(insertAt));
          }
        } else {
          result.addAll(buildBlocks(result.length));
        }
        continue;
      }

      // CategorySelectionMode.single
      if (selfIndices.isNotEmpty && allowToggle) {
        for (final idx in selfIndices.reversed) {
          result.removeAt(idx);
        }
        continue;
      }

      final sameCatIndices = <int>[];
      for (var i = 0; i < result.length; i++) {
        final b = result[i];
        if (!isOwnedNonMaster(b)) continue;
        final rootId = _blockRootId(b);
        if (rootId == null) continue;
        final existing = snippetTree.byId[rootId];
        if (existing == null) continue;
        if (existing.target != target) continue;
        if (target == SnippetTarget.character && isCharacterMaster(existing)) {
          continue;
        }
        if (existing.category == root.category) {
          sameCatIndices.add(i);
        }
      }
      final insertAt = sameCatIndices.isEmpty
          ? result.length
          : sameCatIndices.first;
      for (final idx in sameCatIndices.reversed) {
        result.removeAt(idx);
      }
      result.insertAll(insertAt, buildBlocks(insertAt));
    }
    return result;
  }

  String _applyNegativeSnippets({
    required String existing,
    required List<Snippet> items,
    required SnippetTarget target,
    required Map<String, double> weights,
    required bool replace,
    required bool allowToggle,
  }) {
    if (replace) {
      final composed = SnippetTreeHelper.compose(
        selected: items,
        weights: weights,
      );
      return target == SnippetTarget.negative
          ? composed.negative
          : composed.characterNegative;
    }

    var current = existing;
    for (final s in items) {
      final text = PromptTools.applyWeight(
        PromptTools.normalizePromptLines(s.content),
        weights[s.id] ?? 1.0,
      );
      if (text.isEmpty) continue;
      final mode = effectiveSelectionModeFor(s);
      if (mode == CategorySelectionMode.append) {
        current = PromptTools.appendPrompt(current, text);
        continue;
      }
      if (mode == CategorySelectionMode.toggle) {
        if (PromptTools.containsPromptSegment(current, text)) {
          if (allowToggle) {
            current = PromptTools.removePromptSegment(current, text);
          }
        } else {
          current = PromptTools.appendPrompt(current, text);
        }
        continue;
      }
      // CategorySelectionMode.single
      if (PromptTools.containsPromptSegment(current, text) && allowToggle) {
        current = PromptTools.removePromptSegment(current, text);
        continue;
      }
      final sameCat = snippets.where(
        (cand) =>
            cand.target == target &&
            cand.category == s.category &&
            PromptTools.containsPromptSegment(current, cand.content),
      );
      var replaced = false;
      for (final cand in sameCat) {
        if (cand.id == s.id) {
          replaced = true;
          continue;
        }
        if (!replaced) {
          current = PromptTools.replacePromptSegment(
            current,
            cand.content,
            text,
          );
          replaced = true;
        } else {
          current = PromptTools.removePromptSegment(current, cand.content);
        }
      }
      if (!replaced && !PromptTools.containsPromptSegment(current, text)) {
        current = PromptTools.appendPrompt(current, text);
      }
    }
    return current;
  }

  String? _masterId(PromptBlock block) {
    final id = block.sourceSnippetId;
    if (id == null) return null;
    if (block.characterMasterId != null) {
      return block.characterMasterId == id ? id : null;
    }
    // Older draft checkpoints only have the source snippet ID.
    final source = snippetTree.byId[id];
    return source != null && isCharacterMaster(source) ? id : null;
  }

  String? characterMasterId(int index) {
    if (index < 0 || index >= _characterPromptBlocks.length) return null;
    return _characterPromptBlocks[index].reversed
        .map(_masterId)
        .nonNulls
        .firstOrNull;
  }

  // Keep a known, unchanged selection when text is typed on either side.
  // An edit inside the character description turns it into custom text.
  List<PromptBlock> _editedCharacterBlocks(
    int index,
    List<PromptBlock> blocks,
    String text,
  ) {
    PromptBlock custom(String value) => PromptBlock(
      id: AppController._uuid.v4(),
      title: strings.t('自定义', 'Custom'),
      content: value,
      colorIndex: index % 6,
    );
    if (text.isEmpty) return [];
    final linked = blocks.where((b) => b.characterMasterId != null).toList();
    final body = PromptTools.normalizePromptLines(
      PromptTools.compileBlocks(linked),
    );
    final start = body.isEmpty ? -1 : text.indexOf(body);
    if (start < 0 || start != text.lastIndexOf(body)) return [custom(text)];
    final before = text.substring(0, start).trimRight();
    final after = text.substring(start + body.length).trimLeft();
    if ((before.isNotEmpty && !before.endsWith(',')) ||
        (after.isNotEmpty && !after.startsWith(','))) {
      return [custom(text)];
    }
    final prefix = before.replaceFirst(RegExp(r',$'), '').trimRight();
    final suffix = after.replaceFirst(RegExp(r'^,'), '').trimLeft();
    return [
      if (prefix.isNotEmpty) custom(prefix),
      ...linked,
      if (suffix.isNotEmpty) custom(suffix),
    ];
  }

  CharacterPrompt _applyCharacterSnippets({
    required int index,
    required CharacterPrompt role,
    required List<PromptBlock> blocks,
    required List<Snippet> positive,
    required List<Snippet> negative,
    required Snippet? master,
    required bool deselect,
    required bool replace,
    required bool allowToggle,
    required Map<String, double> weights,
  }) {
    if (master == null && !replace) {
      final updatedNegative = negative.isEmpty
          ? role.negative
          : _applyNegativeSnippets(
              existing: role.negative,
              items: negative,
              target: SnippetTarget.characterNegative,
              weights: weights,
              replace: false,
              allowToggle: allowToggle,
            );
      if (positive.isEmpty) return role.copyWith(negative: updatedNegative);
      final updatedBlocks = _applyBlockSnippets(
        blocks: blocks,
        items: positive,
        target: SnippetTarget.character,
        weights: weights,
        allowToggle: allowToggle,
        colorOffset: index,
      );
      blocks
        ..clear()
        ..addAll(updatedBlocks);
      return role.copyWith(
        prompt: PromptTools.compileBlocks(blocks),
        negative: updatedNegative,
      );
    }

    var undesired = role.negative;
    var insertAt = blocks.length;
    if (master != null) {
      final oldIds = blocks.map(_masterId).nonNulls.toSet();
      for (var i = blocks.length - 1; i >= 0; i--) {
        final b = blocks[i];
        final source = b.sourceSnippetId;
        if (b.characterMasterId == null &&
            !oldIds.contains(source) &&
            !oldIds.contains(snippetTree.parentById[source]?.id)) {
          continue;
        }
        if (b.characterNegative case final span?) {
          undesired = _removeCharacterNegative(undesired, span);
        }
        blocks.removeAt(i);
        insertAt = i;
      }
      if (deselect) {
        return role.copyWith(
          prompt: PromptTools.compileBlocks(blocks),
          negative: undesired,
        );
      }
    }

    ({int start, String text})? addedNegative;
    if (negative.isNotEmpty) {
      bool linked(Snippet s) => master != null && s.parentId == master.id;
      String compose(Iterable<Snippet> items) => SnippetTreeHelper.compose(
        selected: items.toList(),
        weights: weights,
      ).characterNegative;
      final independent = compose(negative.where((s) => !linked(s)));
      final attached = compose(negative.where(linked));
      if (replace && (independent.isNotEmpty || attached.isNotEmpty)) {
        undesired = '';
      }
      if (independent.isNotEmpty) {
        undesired = PromptTools.appendPrompt(undesired, independent);
      }
      if (attached.isNotEmpty) {
        undesired = PromptTools.appendPrompt(undesired, attached);
        addedNegative = (
          start: undesired.length - attached.length,
          text: attached,
        );
      }
    }
    if (positive.isEmpty) return role.copyWith(negative: undesired);
    if (replace) {
      blocks.clear();
      insertAt = 0;
    }
    final additions = <PromptBlock>[];
    for (final s in positive) {
      final isMaster = master != null && s.id == master.id;
      additions.add(
        PromptBlock(
          id: AppController._uuid.v4(),
          title: s.name,
          content: s.content,
          weight: weights[s.id] ?? 1.0,
          colorIndex: (index + insertAt + additions.length) % 6,
          sourceSnippetId: s.id,
          characterMasterId: isMaster || s.parentId == master?.id
              ? master?.id
              : null,
          characterNegative: isMaster ? addedNegative : null,
        ),
      );
    }
    blocks.insertAll(insertAt, additions);
    return role.copyWith(
      prompt: PromptTools.compileBlocks(blocks),
      negative: undesired,
    );
  }
}

// Never search for matching words elsewhere in the user's negative prompt.
// Only remove the exact segment we inserted if it is still intact.
String _removeCharacterNegative(String value, ({int start, String text}) span) {
  final start = span.start;
  final end = start + span.text.length;
  if (end > value.length || !value.startsWith(span.text, start)) return value;
  if (end < value.length && !value.startsWith(',', end)) return value;
  if (start == 0) {
    return end == value.length ? '' : value.substring(end + 1).trimLeft();
  }
  if (!value.substring(0, start).endsWith(',\n')) return value;
  return value.replaceRange(start - 2, end, '');
}
