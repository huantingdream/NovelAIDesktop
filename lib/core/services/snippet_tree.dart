import '../models/prompt_models.dart';
import 'prompt_tools.dart';

class BranchGroupBucket {
  const BranchGroupBucket({
    required this.name,
    required this.mode,
    required this.items,
  });

  final String name;
  final BranchMode mode;
  final List<Snippet> items;
}

class SnippetBranchTree {
  const SnippetBranchTree({
    required this.byId,
    required this.roots,
    required this.childrenByParent,
    required this.groupsByParent,
    required this.parentById,
    required this.childIds,
  });

  final Map<String, Snippet> byId;
  final List<Snippet> roots;
  final Map<String, List<Snippet>> childrenByParent;
  final Map<String, List<BranchGroupBucket>> groupsByParent;
  final Map<String, Snippet> parentById;
  final Set<String> childIds;
}

class ComposedSnippets {
  const ComposedSnippets({
    required this.positive,
    required this.negative,
    required this.character,
    required this.characterNegative,
  });

  final String positive;
  final String negative;
  final String character;
  final String characterNegative;

  bool get isEmpty =>
      positive.isEmpty &&
      negative.isEmpty &&
      character.isEmpty &&
      characterNegative.isEmpty;
}

abstract final class SnippetTreeHelper {
  static const String defaultBranchGroup = '默认分支';

  static const List<({String name, BranchMode mode, bool negative})>
  suggestedBranchGroups = [
    (name: '服装', mode: BranchMode.single, negative: false),
    (name: '发型', mode: BranchMode.single, negative: false),
    (name: '表情', mode: BranchMode.single, negative: false),
    (name: '配饰', mode: BranchMode.multi, negative: false),
    (name: '姿势', mode: BranchMode.single, negative: false),
    (name: '专属反向', mode: BranchMode.multi, negative: true),
  ];

  static const defaultCharacterCategory = SnippetCategory(
    name: SnippetCategory.fixedCharacterName,
    target: SnippetTarget.character,
  );

  static const List<SnippetCategory> defaultCategories = [
    defaultCharacterCategory,
    SnippetCategory(name: '画风', target: SnippetTarget.positive),
    SnippetCategory(name: '主体', target: SnippetTarget.positive),
    SnippetCategory(name: '质量词', target: SnippetTarget.positive),
    SnippetCategory(name: '负面词', target: SnippetTarget.negative),
    SnippetCategory(name: '角色负面', target: SnippetTarget.characterNegative),
  ];

  static String branchGroupLabel(Snippet s) {
    final g = s.branchGroup?.trim() ?? '';
    return g.isEmpty ? defaultBranchGroup : g;
  }

  static List<String> subgroupsForCategory(
    String categoryName,
    List<Snippet> snippets,
    List<SnippetCategory> categories,
  ) {
    final seen = <String>{};
    final ordered = <String>[];
    void add(String? raw) {
      final clean = (raw ?? '').trim();
      if (clean.isNotEmpty && seen.add(clean)) {
        ordered.add(clean);
      }
    }

    for (final c in categories) {
      if (c.name == categoryName) {
        for (final sub in c.subgroups) {
          add(sub);
        }
      }
    }
    for (final s in snippets) {
      if (s.category == categoryName && (s.parentId ?? '').isEmpty) {
        add(s.subgroup);
      }
    }
    return ordered;
  }

  static BranchMode defaultBranchMode(String groupName, [Snippet? parent]) {
    final clean = groupName.trim().isEmpty
        ? defaultBranchGroup
        : groupName.trim();
    final configured = parent?.branchModes[clean];
    if (configured != null) return configured;
    if (RegExp(
      r'配饰|饰品|装饰|反向|负面|修正|配件|道具|标签|加件',
      caseSensitive: false,
    ).hasMatch(clean)) {
      return BranchMode.multi;
    }
    return BranchMode.single;
  }

  static SnippetTarget negativeTargetForMaster(SnippetTarget masterTarget) {
    return (masterTarget == SnippetTarget.character ||
            masterTarget == SnippetTarget.characterNegative)
        ? SnippetTarget.characterNegative
        : SnippetTarget.negative;
  }

  static List<SnippetCategory> allCategories(
    List<Snippet> snippets,
    List<SnippetCategory> custom,
  ) {
    final map = <String, SnippetCategory>{};
    for (final c in custom) {
      final name = c.name.trim();
      if (name.isEmpty) continue;
      if (!map.containsKey(name)) {
        map[name] = c;
      } else {
        final prev = map[name]!;
        map[name] = prev.copyWith(
          subgroups: {...prev.subgroups, ...c.subgroups}.toList(),
        );
      }
    }
    // Both category panes count roots only. A linked branch can still carry
    // its parent's old category after a move. Orphans remain visible roots.
    final children = buildTree(snippets).childIds;
    for (final s in snippets) {
      if (children.contains(s.id)) continue;
      final name = s.category.trim();
      if (name.isEmpty) continue;
      final sub = s.subgroup?.trim() ?? '';
      final existing = map[name];
      if (existing == null) {
        map[name] = SnippetCategory(
          name: name,
          target: s.target,
          subgroups: sub.isEmpty ? const [] : [sub],
        );
      } else if (sub.isNotEmpty && !existing.subgroups.contains(sub)) {
        map[name] = existing.copyWith(subgroups: [...existing.subgroups, sub]);
      }
    }
    return map.values.toList();
  }

  static SnippetBranchTree buildTree(List<Snippet> snippets) {
    final byId = {for (final s in snippets) s.id: s};
    bool hasValidParent(Snippet s) =>
        s.parentId != null &&
        s.parentId!.isNotEmpty &&
        s.parentId != s.id &&
        byId.containsKey(s.parentId);

    final childIds = <String>{};
    final childrenByParent = <String, List<Snippet>>{};
    final parentById = <String, Snippet>{};

    for (final s in snippets) {
      if (!hasValidParent(s)) continue;
      final parent = byId[s.parentId!]!;
      // Enforce clean 2-level hierarchy
      if (hasValidParent(parent)) continue;
      childIds.add(s.id);
      parentById[s.id] = parent;
      childrenByParent.putIfAbsent(parent.id, () => []).add(s);
    }

    final roots = snippets.where((s) => !childIds.contains(s.id)).toList();
    final groupsByParent = <String, List<BranchGroupBucket>>{};

    for (final entry in childrenByParent.entries) {
      final parent = byId[entry.key];
      final grouped = <String, List<Snippet>>{};
      for (final c in entry.value) {
        final grp = branchGroupLabel(c);
        grouped.putIfAbsent(grp, () => []).add(c);
      }
      final buckets = grouped.entries
          .map(
            (e) => BranchGroupBucket(
              name: e.key,
              mode: defaultBranchMode(e.key, parent),
              items: e.value,
            ),
          )
          .toList();

      int rank(BranchGroupBucket b) {
        final isNeg =
            b.items.every(
              (x) =>
                  x.target == SnippetTarget.negative ||
                  x.target == SnippetTarget.characterNegative,
            ) ||
            RegExp(r'反向|负面').hasMatch(b.name);
        if (isNeg) return 1000;
        final idx = suggestedBranchGroups.indexWhere((g) => g.name == b.name);
        return idx >= 0 ? idx : 500;
      }

      buckets.sort((a, b) => rank(a).compareTo(rank(b)));
      groupsByParent[entry.key] = buckets;
    }

    return SnippetBranchTree(
      byId: byId,
      roots: roots,
      childrenByParent: childrenByParent,
      groupsByParent: groupsByParent,
      parentById: parentById,
      childIds: childIds,
    );
  }

  static List<String> defaultBranchSelection(
    Snippet master,
    List<BranchGroupBucket> groups,
  ) {
    final picked = <String>[];
    for (final g in groups) {
      final mode = defaultBranchMode(g.name, master);
      final defaults = g.items.where((x) => x.branchDefault).toList();
      if (defaults.isEmpty) continue;
      if (mode == BranchMode.single) {
        picked.add(defaults.first.id);
      } else {
        picked.addAll(defaults.map((e) => e.id));
      }
    }
    return picked;
  }

  static List<String> toggleBranchInSelection({
    required List<String> currentIds,
    required Snippet branch,
    required List<Snippet> siblingsInGroup,
    required BranchMode mode,
  }) {
    final next = List<String>.from(currentIds);
    final exists = next.contains(branch.id);
    if (exists) {
      next.remove(branch.id);
      return next;
    }
    if (mode == BranchMode.single) {
      final siblingIds = siblingsInGroup.map((e) => e.id).toSet();
      final replaceIndex = next.indexWhere(siblingIds.contains);
      next.removeWhere(siblingIds.contains);
      if (replaceIndex >= 0 && replaceIndex <= next.length) {
        next.insert(replaceIndex, branch.id);
      } else {
        next.add(branch.id);
      }
      return next;
    }
    next.add(branch.id);
    return next;
  }

  static ComposedSnippets compose({
    required List<Snippet> selected,
    Map<String, double> weights = const {},
  }) {
    final pos = <String>[];
    final neg = <String>[];
    final ch = <String>[];
    final chNeg = <String>[];

    for (final s in selected) {
      final w = weights[s.id] ?? 1.0;
      final text = PromptTools.applyWeight(
        PromptTools.normalizePromptLines(s.content),
        w,
      );
      if (text.isEmpty) continue;
      switch (s.target) {
        case SnippetTarget.positive:
          pos.add(text);
        case SnippetTarget.negative:
          neg.add(text);
        case SnippetTarget.character:
          ch.add(text);
        case SnippetTarget.characterNegative:
          chNeg.add(text);
      }
    }

    return ComposedSnippets(
      positive: pos.join(',\n'),
      negative: neg.join(',\n'),
      character: ch.join(',\n'),
      characterNegative: chNeg.join(',\n'),
    );
  }
}
