part of 'app_controller.dart';

extension StudioCharacterSnippets on AppController {
  bool isCharacterMaster(Snippet item) {
    if (item.target != SnippetTarget.character) return false;
    // A drop onto a specific card can redirect a regular snippet to that card.
    // Only a real character master can replace the card's current character.
    final source = snippetTree.byId[item.id] ?? item;
    if (source.target != SnippetTarget.character ||
        (source.parentId ?? '').isNotEmpty) {
      return false;
    }
    final category = categories
        .where((c) => c.name == source.category)
        .firstOrNull;
    return (category ??
            SnippetCategory(name: source.category, target: source.target))
        .singleCharacter;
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
    required Map<String, double> weights,
  }) {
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
