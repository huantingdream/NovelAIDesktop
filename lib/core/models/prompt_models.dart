import 'generation_models.dart';

enum SnippetTarget {
  positive,
  negative,
  character,
  characterNegative;

  String label(bool zh) {
    return switch (this) {
      SnippetTarget.positive => zh ? '基础正向' : 'Base Positive',
      SnippetTarget.negative => zh ? '基础反向' : 'Base Negative',
      SnippetTarget.character => zh ? '人物正向' : 'Character Positive',
      SnippetTarget.characterNegative => zh ? '人物反向' : 'Character Negative',
    };
  }

  static SnippetTarget fromString(String raw) {
    return switch (raw) {
      'negative' => SnippetTarget.negative,
      'character' => SnippetTarget.character,
      'characterNegative' => SnippetTarget.characterNegative,
      _ => SnippetTarget.positive,
    };
  }
}

enum BranchMode {
  single,
  multi;

  static BranchMode fromString(String? raw) =>
      raw == 'multi' ? BranchMode.multi : BranchMode.single;
}

class SnippetCategory {
  const SnippetCategory({
    required this.name,
    required this.target,
    this.subgroups = const [],
  });

  final String name;
  final SnippetTarget target;
  final List<String> subgroups;

  SnippetCategory copyWith({
    String? name,
    SnippetTarget? target,
    List<String>? subgroups,
  }) {
    return SnippetCategory(
      name: name ?? this.name,
      target: target ?? this.target,
      subgroups: subgroups ?? this.subgroups,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'target': target.name,
    if (subgroups.isNotEmpty) 'subgroups': subgroups,
  };

  factory SnippetCategory.fromJson(Map<String, dynamic> json) {
    return SnippetCategory(
      name: (json['name'] ?? '').toString().trim(),
      target: SnippetTarget.fromString(
        (json['target'] ?? 'positive').toString(),
      ),
      subgroups: (json['subgroups'] as List<dynamic>? ?? const [])
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList(),
    );
  }
}

class Snippet {
  const Snippet({
    required this.id,
    required this.name,
    required this.category,
    required this.target,
    required this.content,
    this.subgroup,
    this.pinned = false,
    this.parentId,
    this.branchGroup,
    this.branchDefault = false,
    this.branchModes = const {},
    this.sortOrder,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String name;
  final String category;
  final String? subgroup;
  final SnippetTarget target;
  final String content;
  final bool pinned;
  final String? parentId;
  final String? branchGroup;
  final bool branchDefault;
  final Map<String, BranchMode> branchModes;
  final int? sortOrder;
  final int? createdAt;
  final int? updatedAt;

  /// Custom display comparator: respects user-defined [sortOrder] first,
  /// then falls back to pinned + most-recently-updated order.
  static int compareCustomOrder(Snippet a, Snippet b) {
    final ao = a.sortOrder;
    final bo = b.sortOrder;
    if (ao != null && bo != null && ao != bo) {
      return ao.compareTo(bo);
    }
    if (ao != null && bo == null) return -1;
    if (ao == null && bo != null) return 1;
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    return (b.updatedAt ?? 0).compareTo(a.updatedAt ?? 0);
  }

  Snippet copyWith({
    String? id,
    String? name,
    String? category,
    String? subgroup,
    bool clearSubgroup = false,
    SnippetTarget? target,
    String? content,
    bool? pinned,
    String? parentId,
    bool clearParent = false,
    String? branchGroup,
    bool clearBranchGroup = false,
    bool? branchDefault,
    Map<String, BranchMode>? branchModes,
    int? sortOrder,
    bool clearSortOrder = false,
    int? createdAt,
    int? updatedAt,
  }) {
    return Snippet(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      subgroup: clearSubgroup ? null : (subgroup ?? this.subgroup),
      target: target ?? this.target,
      content: content ?? this.content,
      pinned: pinned ?? this.pinned,
      parentId: clearParent ? null : (parentId ?? this.parentId),
      branchGroup: clearBranchGroup ? null : (branchGroup ?? this.branchGroup),
      branchDefault: branchDefault ?? this.branchDefault,
      branchModes: branchModes ?? this.branchModes,
      sortOrder: clearSortOrder ? null : (sortOrder ?? this.sortOrder),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'category': category,
    if (subgroup != null && subgroup!.isNotEmpty) 'subgroup': subgroup,
    'target': target.name,
    'content': content,
    if (pinned) 'pinned': true,
    if (parentId != null && parentId!.isNotEmpty) 'parentId': parentId,
    if (branchGroup != null && branchGroup!.isNotEmpty)
      'branchGroup': branchGroup,
    if (branchDefault) 'branchDefault': true,
    if (branchModes.isNotEmpty)
      'branchModes': branchModes.map((k, v) => MapEntry(k, v.name)),
    if (sortOrder != null) 'sortOrder': sortOrder,
    if (createdAt != null) 'createdAt': createdAt,
    if (updatedAt != null) 'updatedAt': updatedAt,
  };

  factory Snippet.fromJson(Map<String, dynamic> json) {
    final rawModes = json['branchModes'];
    final modes = <String, BranchMode>{};
    if (rawModes is Map) {
      for (final entry in rawModes.entries) {
        modes[entry.key.toString()] = BranchMode.fromString(
          entry.value?.toString(),
        );
      }
    }
    return Snippet(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString().trim(),
      category: (json['category'] ?? '画风').toString().trim(),
      subgroup: json['subgroup']?.toString().trim(),
      target: SnippetTarget.fromString(
        (json['target'] ?? 'positive').toString(),
      ),
      content: (json['content'] ?? '').toString(),
      pinned: json['pinned'] == true,
      parentId: json['parentId']?.toString().trim(),
      branchGroup: json['branchGroup']?.toString().trim(),
      branchDefault: json['branchDefault'] == true,
      branchModes: modes,
      sortOrder: (json['sortOrder'] as num?)?.toInt(),
      createdAt: (json['createdAt'] as num?)?.toInt(),
      updatedAt: (json['updatedAt'] as num?)?.toInt(),
    );
  }
}

/// Payload carried when dragging a snippet (or master + selected branches)
/// directly from the Studio Library Panel onto Positive, Negative, or Character zones.
class DraggedSnippetBundle {
  const DraggedSnippetBundle({required this.title, required this.items});

  final String title;
  final List<Snippet> items;
}

class PromptBlock {
  const PromptBlock({
    required this.id,
    required this.title,
    required this.content,
    this.note = '',
    this.weight = 1.0,
    this.muted = false,
    this.colorIndex = 0,
    this.sourceSnippetId,
  });

  final String id;
  final String title;
  final String content;
  final String note;
  final double weight;
  final bool muted;
  final int colorIndex;
  final String? sourceSnippetId;

  PromptBlock copyWith({
    String? id,
    String? title,
    String? content,
    String? note,
    double? weight,
    bool? muted,
    int? colorIndex,
    String? sourceSnippetId,
    bool clearSource = false,
  }) {
    return PromptBlock(
      id: id ?? this.id,
      title: title ?? this.title,
      content: content ?? this.content,
      note: note ?? this.note,
      weight: weight ?? this.weight,
      muted: muted ?? this.muted,
      colorIndex: colorIndex ?? this.colorIndex,
      sourceSnippetId: clearSource
          ? null
          : (sourceSnippetId ?? this.sourceSnippetId),
    );
  }
}

class ArchiveConfig {
  const ArchiveConfig({
    this.autoSave = true,
    this.saveRootDir = '',
    this.dirTemplate = '{date}/{preset}',
    this.fileTemplate = '{time}_seed{seed}_{index}',
  });

  final bool autoSave;
  final String saveRootDir;
  final String dirTemplate;
  final String fileTemplate;

  ArchiveConfig copyWith({
    bool? autoSave,
    String? saveRootDir,
    String? dirTemplate,
    String? fileTemplate,
  }) {
    return ArchiveConfig(
      autoSave: autoSave ?? this.autoSave,
      saveRootDir: saveRootDir ?? this.saveRootDir,
      dirTemplate: dirTemplate ?? this.dirTemplate,
      fileTemplate: fileTemplate ?? this.fileTemplate,
    );
  }

  Map<String, dynamic> toJson() => {
    'autoSave': autoSave,
    'saveRootDir': saveRootDir,
    'dir': dirTemplate,
    'file': fileTemplate,
  };

  factory ArchiveConfig.fromJson(Map<String, dynamic> json) {
    return ArchiveConfig(
      autoSave: json['autoSave'] != false,
      saveRootDir: (json['saveRootDir'] ?? '').toString(),
      dirTemplate: (json['dir'] ?? '{date}/{preset}').toString(),
      fileTemplate: (json['file'] ?? '{time}_seed{seed}_{index}').toString(),
    );
  }
}

class Preset {
  const Preset({
    required this.id,
    required this.name,
    this.group,
    this.pinned = false,
    this.style = '',
    this.prompt = '',
    this.quality = '',
    this.negative = '',
    this.model = '',
    this.width,
    this.height,
    this.steps,
    this.guidance,
    this.sampler = '',
    this.seed,
    this.qualityToggle,
    this.ucPreset,
    this.useCoords = false,
    this.roles = const [],
    this.customDirTemplate,
    this.customFileTemplate,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String name;
  final String? group;
  final bool pinned;
  final String style;
  final String prompt;
  final String quality;
  final String negative;
  final String model;
  final int? width;
  final int? height;
  final int? steps;
  final double? guidance;
  final String sampler;
  final int? seed;
  final bool? qualityToggle;
  final int? ucPreset;
  final bool useCoords;
  final List<CharacterPrompt> roles;
  final String? customDirTemplate;
  final String? customFileTemplate;
  final int? createdAt;
  final int? updatedAt;

  String get combinedPositive {
    return [
      style,
      prompt,
      quality,
    ].map((e) => e.trim()).where((e) => e.isNotEmpty).join(',\n');
  }

  Preset copyWith({
    String? id,
    String? name,
    String? group,
    bool clearGroup = false,
    bool? pinned,
    String? style,
    String? prompt,
    String? quality,
    String? negative,
    String? model,
    int? width,
    int? height,
    int? steps,
    double? guidance,
    String? sampler,
    int? seed,
    bool clearSeed = false,
    bool? qualityToggle,
    int? ucPreset,
    bool? useCoords,
    List<CharacterPrompt>? roles,
    String? customDirTemplate,
    String? customFileTemplate,
    int? createdAt,
    int? updatedAt,
  }) {
    return Preset(
      id: id ?? this.id,
      name: name ?? this.name,
      group: clearGroup ? null : (group ?? this.group),
      pinned: pinned ?? this.pinned,
      style: style ?? this.style,
      prompt: prompt ?? this.prompt,
      quality: quality ?? this.quality,
      negative: negative ?? this.negative,
      model: model ?? this.model,
      width: width ?? this.width,
      height: height ?? this.height,
      steps: steps ?? this.steps,
      guidance: guidance ?? this.guidance,
      sampler: sampler ?? this.sampler,
      seed: clearSeed ? null : (seed ?? this.seed),
      qualityToggle: qualityToggle ?? this.qualityToggle,
      ucPreset: ucPreset ?? this.ucPreset,
      useCoords: useCoords ?? this.useCoords,
      roles: roles ?? this.roles,
      customDirTemplate: customDirTemplate ?? this.customDirTemplate,
      customFileTemplate: customFileTemplate ?? this.customFileTemplate,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (group != null && group!.isNotEmpty) 'group': group,
    if (pinned) 'pinned': true,
    'values': {
      'style': style,
      'prompt': prompt,
      'quality': quality,
      'negative': negative,
      'model': model,
      'width': width?.toString() ?? '',
      'height': height?.toString() ?? '',
      'steps': steps?.toString() ?? '',
      'guidance': guidance?.toString() ?? '',
      'sampler': sampler,
      'seed': seed?.toString() ?? '',
      'qualityToggle': qualityToggle,
      'ucPreset': ucPreset,
      'custom': useCoords,
      'roles': roles.map((r) => r.toJson()).toList(),
    },
    if (customDirTemplate != null || customFileTemplate != null)
      'archive': {
        'dir': customDirTemplate ?? '{date}/{preset}',
        'file': customFileTemplate ?? '{time}_seed{seed}_{index}',
      },
    if (createdAt != null) 'createdAt': createdAt,
    if (updatedAt != null) 'updatedAt': updatedAt,
  };

  factory Preset.fromJson(Map<String, dynamic> json) {
    final values = (json['values'] as Map<String, dynamic>?) ?? json;
    int? parseInt(dynamic v) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String && v.trim().isNotEmpty) return int.tryParse(v.trim());
      return null;
    }

    double? parseDouble(dynamic v) {
      if (v is num) return v.toDouble();
      if (v is String && v.trim().isNotEmpty) return double.tryParse(v.trim());
      return null;
    }

    final rawRoles = (values['roles'] as List<dynamic>?) ?? const [];
    final archive = json['archive'] as Map<String, dynamic>?;

    return Preset(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString().trim(),
      group: json['group']?.toString().trim(),
      pinned: json['pinned'] == true,
      style: (values['style'] ?? '').toString(),
      prompt: (values['prompt'] ?? '').toString(),
      quality: (values['quality'] ?? '').toString(),
      negative: (values['negative'] ?? '').toString(),
      model: (values['model'] ?? '').toString(),
      width: parseInt(values['width']),
      height: parseInt(values['height']),
      steps: parseInt(values['steps']),
      guidance: parseDouble(values['guidance']),
      sampler: (values['sampler'] ?? '').toString(),
      seed: parseInt(values['seed']),
      qualityToggle: values['qualityToggle'] as bool?,
      ucPreset: parseInt(values['ucPreset']),
      useCoords: values['custom'] == true,
      roles: rawRoles
          .whereType<Map<String, dynamic>>()
          .map(CharacterPrompt.fromJson)
          .toList(),
      customDirTemplate: archive?['dir']?.toString(),
      customFileTemplate: archive?['file']?.toString(),
      createdAt: (json['createdAt'] as num?)?.toInt(),
      updatedAt: (json['updatedAt'] as num?)?.toInt(),
    );
  }
}
