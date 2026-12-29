import 'generation_fields.dart';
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

enum CategorySelectionMode {
  append,
  toggle,
  single;

  String label(bool zh) => switch (this) {
    CategorySelectionMode.append => zh ? '自由追加' : 'Append (allow duplicates)',
    CategorySelectionMode.toggle => zh ? '多选（再点取消）' : 'Multi (tap to toggle)',
    CategorySelectionMode.single => zh ? '单选（自动替换）' : 'Single (auto-replace)',
  };

  String shortLabel(bool zh) => switch (this) {
    CategorySelectionMode.append => zh ? '追加' : 'Append',
    CategorySelectionMode.toggle => zh ? '多选' : 'Multi',
    CategorySelectionMode.single => zh ? '单选' : 'Single',
  };

  String description(bool zh) => switch (this) {
    CategorySelectionMode.append =>
      zh
          ? '每次点击都会新增一份，允许重复添加'
          : 'Every tap adds a new copy, allowing duplicates',
    CategorySelectionMode.toggle => zh ? '可多选叠加，已选词块会高亮，再点一次直接取消' : 'Multi-select without duplicates; tap an active item again to remove it',
    CategorySelectionMode.single => zh ? '同分类只留 1 个，点新词块自动替换旧的，再点已选取消' : 'Keep 1 item per category; picking another replaces it, tap again to remove',
  };

  static CategorySelectionMode? tryParse(Object? raw) => switch (raw) {
    'append' => CategorySelectionMode.append,
    'toggle' => CategorySelectionMode.toggle,
    'single' => CategorySelectionMode.single,
    _ => null,
  };
}

class SnippetCategory {
  const SnippetCategory({
    required this.name,
    required this.target,
    this.subgroups = const [],
    this._singleCharacter,
    this._selectionMode,
    this._dedicatedCharacterSlot,
  });

  final String name;
  final SnippetTarget target;
  final List<String> subgroups;
  final bool? _singleCharacter;
  final CategorySelectionMode? _selectionMode;
  final bool? _dedicatedCharacterSlot;

  static const roleName = '角色';
  static const fixedCharacterName = '角色词';

  static const _dedicatedSlotKeywords = [
    '单独角色框',
    '独立角色框',
    '独立角色槽',
    '独立槽位',
    'separate slot',
    'dedicated slot',
  ];

  static const _defaultPositiveSingleNames = {
    '画风',
    'style',
    'art style',
    '质量词',
    '质量',
    'quality',
    '场景',
    '背景',
    'scene',
    'background',
    '露骨度',
    '尺度',
    '时刻进程（base）',
    '时刻进程(base)',
    '时刻进程',
    '多人（base）',
    '多人(base)',
    '多人',
  };

  static const _defaultPositiveToggleNames = {
    '光影',
    '氛围',
    '镜头构图',
    '镜头',
    '构图',
    '细节',
    'lighting',
    'atmosphere',
    'composition',
    'camera',
    'details',
  };

  static const _defaultNegativeToggleNames = {
    '反向词',
    '负面词',
    '负向词',
    'negative',
    'negatives',
    'undesired',
  };

  static const _defaultCharacterSingleNames = {
    '体型',
    '身材',
    'body',
    'body type',
    '姿势',
    '动作',
    'pose',
    'poses',
  };

  static const _defaultCharacterToggleNames = {
    '服装',
    '服饰',
    'outfit',
    'outfits',
    'clothing',
    '发型',
    'hair',
    'hairstyle',
    '表情',
    'expression',
    'expressions',
    '状态',
    'state',
    'status',
    '属性',
    'traits',
    'attributes',
    '道具玩法',
    '道具',
    'props',
    '题材玩法',
    '题材',
    '玩法',
    'theme',
  };

  /// Existing libraries can use 角色 in place of the starter category 角色词.
  /// Only one category is fixed, independently of the single-selection flag.
  static String? fixedNameFor(Iterable<SnippetCategory> categories) {
    String? fallback;
    for (final category in categories) {
      if (category.target != SnippetTarget.character) continue;
      final name = category.name.trim();
      if (name == roleName) return name;
      if (name == fixedCharacterName) fallback = name;
    }
    return fallback;
  }

  /// A fresh device can contribute an untouched 角色词 beside an existing 角色.
  bool isUnusedStarter(Iterable<Snippet> snippets) =>
      name.trim() == fixedCharacterName &&
      target == SnippetTarget.character &&
      singleCharacter &&
      subgroups.isEmpty &&
      !snippets.any((s) => s.category.trim() == fixedCharacterName);

  bool get _defaultDedicatedCharacterSlot {
    if (target != SnippetTarget.character) return false;
    final clean = name.trim().toLowerCase();
    return _dedicatedSlotKeywords.any(clean.contains);
  }

  // Legacy libraries have no flag. Limit automatic selection to known
  // character categories so standalone outfits and poses still stack.
  bool get _defaultSingleCharacter =>
      target == SnippetTarget.character &&
      (const {
            roleName,
            fixedCharacterName,
            'characters',
          }.contains(name.trim().toLowerCase()) ||
          _defaultDedicatedCharacterSlot);

  bool get singleCharacter => _singleCharacter ?? _defaultSingleCharacter;

  bool get dedicatedCharacterSlot =>
      singleCharacter &&
      (_dedicatedCharacterSlot ?? _defaultDedicatedCharacterSlot);

  CategorySelectionMode get _defaultSelectionMode {
    if (singleCharacter) return CategorySelectionMode.single;
    final clean = name.trim().toLowerCase();
    return switch (target) {
      SnippetTarget.positive =>
        _defaultPositiveSingleNames.contains(clean)
            ? CategorySelectionMode.single
            : _defaultPositiveToggleNames.contains(clean)
            ? CategorySelectionMode.toggle
            : CategorySelectionMode.append,
      SnippetTarget.negative =>
        _defaultNegativeToggleNames.contains(clean)
            ? CategorySelectionMode.toggle
            : CategorySelectionMode.append,
      SnippetTarget.character =>
        _defaultCharacterSingleNames.contains(clean)
            ? CategorySelectionMode.single
            : _defaultCharacterToggleNames.contains(clean)
            ? CategorySelectionMode.toggle
            : CategorySelectionMode.append,
      SnippetTarget.characterNegative => CategorySelectionMode.toggle,
    };
  }

  CategorySelectionMode get selectionMode => singleCharacter
      ? CategorySelectionMode.single
      : (_selectionMode ?? _defaultSelectionMode);

  SnippetCategory copyWith({
    String? name,
    SnippetTarget? target,
    List<String>? subgroups,
    bool? singleCharacter,
    CategorySelectionMode? selectionMode,
    bool? dedicatedCharacterSlot,
  }) {
    final nextSingle = singleCharacter ?? this.singleCharacter;
    final nextDedicated = nextSingle
        ? (dedicatedCharacterSlot ?? this.dedicatedCharacterSlot)
        : false;
    final CategorySelectionMode? nextMode;
    if (selectionMode != null) {
      nextMode = selectionMode;
    } else if (singleCharacter != null && _selectionMode == null) {
      nextMode = null;
    } else {
      nextMode = this.selectionMode;
    }
    return SnippetCategory(
      name: name ?? this.name,
      target: target ?? this.target,
      subgroups: subgroups ?? this.subgroups,
      singleCharacter: nextSingle,
      selectionMode: nextMode,
      dedicatedCharacterSlot: nextDedicated,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'target': target.name,
    if (subgroups.isNotEmpty) 'subgroups': subgroups,
    if (singleCharacter != _defaultSingleCharacter)
      'singleCharacter': singleCharacter,
    if (!singleCharacter && selectionMode != _defaultSelectionMode)
      'selectionMode': selectionMode.name,
    if (dedicatedCharacterSlot != _defaultDedicatedCharacterSlot)
      'dedicatedCharacterSlot': dedicatedCharacterSlot,
  };

  factory SnippetCategory.fromJson(Map<String, dynamic> json) {
    return SnippetCategory(
      name: (json['name'] ?? '').toString().trim(),
      target: SnippetTarget.fromString(
        (json['target'] ?? 'positive').toString(),
      ),
      singleCharacter: json['singleCharacter'] is bool
          ? json['singleCharacter'] as bool
          : null,
      selectionMode: CategorySelectionMode.tryParse(json['selectionMode']),
      dedicatedCharacterSlot: json['dedicatedCharacterSlot'] is bool
          ? json['dedicatedCharacterSlot'] as bool
          : null,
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
      category: (json['category'] ?? '').toString().trim(),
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
    this.characterMasterId,
    this.characterNegative,
  });

  final String id;
  final String title;
  final String content;
  final String note;
  final double weight;
  final bool muted;
  final int colorIndex;
  final String? sourceSnippetId;

  /// Character bundle membership stays local to the draft. A negative branch
  /// lives in a plain text field, so only the master tracks its inserted span.
  final String? characterMasterId;
  final ({int start, String text})? characterNegative;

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
      characterMasterId: clearSource ? null : characterMasterId,
      characterNegative: clearSource ? null : characterNegative,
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

/// Empty values in older Chrome / desktop presets reset only prompt and seed.
/// A partial PNG may omit either, while a studio snapshot restores all fields.
enum PresetField { prompt, negative, roles, seed, img2img }

class Preset {
  const Preset({
    required this.id,
    required this.name,
    this.group,
    this._subgroup,
    this.pinned = false,
    this.style = '',
    this.prompt = '',
    this.quality = '',
    this.originalPrompt,
    this.negative = '',
    this.model = '',
    this.v5Effort,
    this.v5Quality,
    this.transparentBackground,
    this.img2img,
    this.width,
    this.height,
    this.steps,
    this.guidance,
    this.sampler = '',
    this.noiseSchedule,
    this.cfgRescale,
    this.nSamples,
    this.batchMode,
    this.seed,
    this.qualityToggle,
    this.ucPreset,
    this.smea,
    this.smeaDyn,
    this.varietyPlus,
    this.useCoords = false,
    this.roles = const [],
    this.clearWhenEmpty,
    this.customDirTemplate,
    this.customFileTemplate,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String name;
  final String? group;
  final String? _subgroup;

  /// Categories and subcategories are separate labels, never path segments.
  String? get subgroup => _label(group) == null ? null : _label(_subgroup);

  static String? _label(String? text) {
    final name = text?.trim();
    return name == null || name.isEmpty ? null : name;
  }

  final bool pinned;
  final String style;
  final String prompt;
  final String quality;

  /// Retain the exact text if regrouping style, subject and quality changed it.
  final String? originalPrompt;
  final String negative;
  final String model;
  final V5Effort? v5Effort;
  final V5Quality? v5Quality;
  final bool? transparentBackground;
  final Img2ImgSettings? img2img;
  final int? width;
  final int? height;
  final int? steps;
  final double? guidance;
  final String sampler;
  final NaiNoiseSchedule? noiseSchedule;
  final double? cfgRescale;
  final int? nSamples;
  final BatchGenerationMode? batchMode;
  final int? seed;
  final bool? qualityToggle;
  final int? ucPreset;
  final bool? smea;
  final bool? smeaDyn;
  final bool? varietyPlus;
  final bool useCoords;
  final List<CharacterPrompt> roles;
  final Set<PresetField>? clearWhenEmpty;
  final String? customDirTemplate;
  final String? customFileTemplate;
  final int? createdAt;
  final int? updatedAt;

  String get combinedPositive {
    return originalPrompt ??
        [
          style,
          prompt,
          quality,
        ].map((e) => e.trim()).where((e) => e.isNotEmpty).join(',\n');
  }

  bool clears(PresetField field) =>
      clearWhenEmpty?.contains(field) ??
      (field == PresetField.prompt || field == PresetField.seed);

  Preset copyWith({
    String? id,
    String? name,
    String? group,
    bool clearGroup = false,
    String? subgroup,
    bool clearSubgroup = false,
    bool? pinned,
    String? style,
    String? prompt,
    String? quality,
    String? negative,
    String? model,
    V5Effort? v5Effort,
    V5Quality? v5Quality,
    bool? transparentBackground,
    Img2ImgSettings? img2img,
    bool clearImg2Img = false,
    int? width,
    int? height,
    int? steps,
    double? guidance,
    String? sampler,
    NaiNoiseSchedule? noiseSchedule,
    double? cfgRescale,
    int? nSamples,
    BatchGenerationMode? batchMode,
    int? seed,
    bool clearSeed = false,
    bool? qualityToggle,
    int? ucPreset,
    bool? smea,
    bool? smeaDyn,
    bool? varietyPlus,
    bool? useCoords,
    List<CharacterPrompt>? roles,
    String? customDirTemplate,
    bool clearCustomDirTemplate = false,
    String? customFileTemplate,
    bool clearCustomFileTemplate = false,
    int? createdAt,
    int? updatedAt,
  }) {
    final nextGroup = clearGroup ? null : _label(group ?? this.group);
    final nextSubgroup = clearSubgroup || nextGroup == null
        ? null
        : subgroup ?? (nextGroup == _label(this.group) ? this.subgroup : null);
    final editedPrompt =
        (style != null && style != this.style) ||
        (prompt != null && prompt != this.prompt) ||
        (quality != null && quality != this.quality);
    return Preset(
      id: id ?? this.id,
      name: name ?? this.name,
      group: nextGroup,
      subgroup: nextSubgroup,
      pinned: pinned ?? this.pinned,
      style: style ?? this.style,
      prompt: prompt ?? this.prompt,
      quality: quality ?? this.quality,
      originalPrompt: editedPrompt ? null : originalPrompt,
      negative: negative ?? this.negative,
      model: model ?? this.model,
      v5Effort: v5Effort ?? this.v5Effort,
      v5Quality: v5Quality ?? this.v5Quality,
      transparentBackground:
          transparentBackground ?? this.transparentBackground,
      img2img: clearImg2Img ? null : (img2img ?? this.img2img),
      width: width ?? this.width,
      height: height ?? this.height,
      steps: steps ?? this.steps,
      guidance: guidance ?? this.guidance,
      sampler: sampler ?? this.sampler,
      noiseSchedule: noiseSchedule ?? this.noiseSchedule,
      cfgRescale: cfgRescale ?? this.cfgRescale,
      nSamples: nSamples ?? this.nSamples,
      batchMode: batchMode ?? this.batchMode,
      seed: clearSeed ? null : (seed ?? this.seed),
      qualityToggle: qualityToggle ?? this.qualityToggle,
      ucPreset: ucPreset ?? this.ucPreset,
      smea: smea ?? this.smea,
      smeaDyn: smeaDyn ?? this.smeaDyn,
      varietyPlus: varietyPlus ?? this.varietyPlus,
      useCoords: useCoords ?? this.useCoords,
      roles: roles ?? this.roles,
      clearWhenEmpty: clearWhenEmpty == null
          ? null
          : {
              ...clearWhenEmpty!,
              if (editedPrompt) PresetField.prompt,
              if (negative != null) PresetField.negative,
              if (roles != null) PresetField.roles,
              if (clearSeed || seed != null) PresetField.seed,
              if (clearImg2Img || img2img != null) PresetField.img2img,
            },
      customDirTemplate: clearCustomDirTemplate
          ? null
          : (customDirTemplate ?? this.customDirTemplate),
      customFileTemplate: clearCustomFileTemplate
          ? null
          : (customFileTemplate ?? this.customFileTemplate),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Also included in sync identity. Leave legacy payloads unchanged.
  Map<String, dynamic> get extraValues => {
    if (originalPrompt != null) 'originalPrompt': originalPrompt,
    if (v5Effort != null) 'v5Effort': v5Effort!.name,
    if (v5Quality != null) 'v5Quality': v5Quality!.name,
    if (transparentBackground != null)
      'transparentBackground': transparentBackground,
    if (img2img != null) 'img2img': img2img!.toJson(),
    if (noiseSchedule != null) 'noiseSchedule': noiseSchedule!.id,
    if (cfgRescale != null) 'cfgRescale': cfgRescale,
    if (nSamples != null) 'nSamples': nSamples,
    if (batchMode != null) 'batchMode': batchMode!.name,
    if (smea != null) 'smea': smea,
    if (smeaDyn != null) 'smeaDyn': smeaDyn,
    if (varietyPlus != null) 'varietyPlus': varietyPlus,
    if (clearWhenEmpty != null)
      'clearWhenEmpty': [
        for (final field in PresetField.values)
          if (clearWhenEmpty!.contains(field)) field.name,
      ],
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'group': ?_label(group),
    'subgroup': ?subgroup,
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
      ...extraValues,
    },
    if (customDirTemplate != null || customFileTemplate != null)
      'archive': {
        'dir': ?_label(customDirTemplate),
        'file': ?_label(customFileTemplate),
      },
    if (createdAt != null) 'createdAt': createdAt,
    if (updatedAt != null) 'updatedAt': updatedAt,
  };

  factory Preset.fromJson(Map<String, dynamic> json) {
    final values = (json['values'] as Map<String, dynamic>?) ?? json;
    final params = GenerationFields(values);

    final rawRoles = (values['roles'] as List<dynamic>?) ?? const [];
    final archive = json['archive'] as Map<String, dynamic>?;
    final emptyFields = values['clearWhenEmpty'];

    return Preset(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString().trim(),
      group: _label(json['group']?.toString()),
      subgroup: json['subgroup']?.toString(),
      pinned: json['pinned'] == true,
      style: (values['style'] ?? '').toString(),
      prompt: (values['prompt'] ?? '').toString(),
      quality: (values['quality'] ?? '').toString(),
      originalPrompt: values['originalPrompt'] as String?,
      negative: (values['negative'] ?? '').toString(),
      model: (values['model'] ?? '').toString(),
      v5Effort: params.v5Effort,
      v5Quality: params.v5Quality,
      transparentBackground: params.transparentBackground,
      img2img: params.img2img,
      width: params.integer('width'),
      height: params.integer('height'),
      steps: params.integer('steps'),
      guidance: params.number('guidance') ?? params.number('scale'),
      sampler: (values['sampler'] ?? '').toString(),
      noiseSchedule: params.noiseSchedule,
      cfgRescale: params.cfgRescale,
      nSamples: params.nSamples,
      batchMode: BatchGenerationMode.values.asNameMap()[values['batchMode']],
      seed: params.integer('seed'),
      qualityToggle: params.qualityToggle,
      ucPreset: params.ucPreset,
      smea: params.smea,
      smeaDyn: params.smeaDyn,
      varietyPlus: params.varietyPlus,
      useCoords: params.flag('custom') ?? params.useCoords ?? false,
      clearWhenEmpty: emptyFields is List
          ? PresetField.values
                .where((f) => emptyFields.contains(f.name))
                .toSet()
          : null,
      roles: rawRoles
          .whereType<Map<String, dynamic>>()
          .map(CharacterPrompt.fromJson)
          .toList(),
      customDirTemplate: _label(archive?['dir']?.toString()),
      customFileTemplate: _label(archive?['file']?.toString()),
      createdAt: (json['createdAt'] as num?)?.toInt(),
      updatedAt: (json['updatedAt'] as num?)?.toInt(),
    );
  }
}
