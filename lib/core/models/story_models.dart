enum StudioWorkspaceMode { image, story }

enum StoryViewMode {
  edit(zhLabel: '写作', enLabel: 'Write'),
  split(zhLabel: '双栏', enLabel: 'Split'),
  preview(zhLabel: '阅读', enLabel: 'Read');

  const StoryViewMode({required this.zhLabel, required this.enLabel});

  final String zhLabel;
  final String enLabel;

  String label(bool zh) => zh ? zhLabel : enLabel;

  static StoryViewMode fromString(String? raw) {
    return StoryViewMode.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => StoryViewMode.edit,
    );
  }
}

enum StoryFontPreset {
  systemSans(zhLabel: '清雅黑体（中文优先）', enLabel: 'CJK Sans'),
  bookSerif(zhLabel: '书卷宋体（阅读感）', enLabel: 'Book Serif'),
  modernInter(zhLabel: '现代混排（Inter）', enLabel: 'Modern Inter');

  const StoryFontPreset({required this.zhLabel, required this.enLabel});

  final String zhLabel;
  final String enLabel;

  String label(bool zh) => zh ? zhLabel : enLabel;

  static StoryFontPreset fromString(String? raw) {
    return StoryFontPreset.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => StoryFontPreset.systemSans,
    );
  }
}

/// Accurate word/character metrics for Chinese + English stories, stripping
/// common Markdown syntax markers so counts reflect actual prose.
class StoryTextMetrics {
  const StoryTextMetrics({
    required this.effectiveChars,
    required this.cjkChars,
    required this.latinWords,
    required this.paragraphs,
  });

  final int effectiveChars;
  final int cjkChars;
  final int latinWords;
  final int paragraphs;

  static final RegExp _mdMarkers = RegExp(
    r'(^|\n)\s{0,3}(#{1,6}\s+|>\s?|[-*+]\s+|\d+\.\s+|```[^\n]*|---+|___+|\*\*\*+)',
  );
  static final RegExp _inlineMd = RegExp(r'(\*\*|__|~~|`)');
  static final RegExp _latinWord = RegExp(
    r"[A-Za-z0-9]+(?:['’-][A-Za-z0-9]+)*",
  );

  static StoryTextMetrics analyze(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const StoryTextMetrics(
        effectiveChars: 0,
        cjkChars: 0,
        latinWords: 0,
        paragraphs: 0,
      );
    }
    final cleaned = trimmed
        .replaceAll(_mdMarkers, '\n')
        .replaceAll(_inlineMd, '');
    var cjk = 0;
    var nonSpace = 0;
    for (final code in cleaned.runes) {
      if (code <= 0x20 || code == 0x3000) continue;
      nonSpace++;
      if ((code >= 0x2E80 && code <= 0x9FFF) ||
          (code >= 0x3040 && code <= 0x30FF) ||
          (code >= 0xAC00 && code <= 0xD7AF) ||
          (code >= 0xFF00 && code <= 0xFFEF)) {
        cjk++;
      }
    }
    final latinWords = _latinWord.allMatches(cleaned).length;
    final paragraphs = trimmed
        .split(RegExp(r'\n\s*\n'))
        .where((p) => p.trim().isNotEmpty)
        .length;
    return StoryTextMetrics(
      effectiveChars: nonSpace,
      cjkChars: cjk,
      latinWords: latinWords,
      paragraphs: paragraphs,
    );
  }
}

enum NaiTextModel {
  glm46(
    id: 'glm-4-6',
    zhLabel: 'GLM-4.6（中文强 · 旗舰）',
    enLabel: 'GLM-4.6 (Flagship)',
    zhDesc: 'NovelAI 最新大型语言模型，中英文叙事与长上下文表现最佳（需 Opus 订阅）',
    enDesc: 'Latest large model on NovelAI; best multilingual & long context (Opus)',
    tierHint: 'Opus',
    usesOpenAiEndpoint: true,
    maxContextChars: 24000,
  ),
  erato(
    id: 'llama-3-erato-v1',
    zhLabel: 'Erato（Llama 3 70B 文学精调）',
    enLabel: 'Erato (Llama 3 70B)',
    zhDesc: 'NovelAI 深度文学精调 70B 模型，文采与角色感极佳（需 Opus 订阅）',
    enDesc: '70B literary fine-tune with rich prose and character voice (Opus)',
    tierHint: 'Opus',
    usesOpenAiEndpoint: false,
    maxContextChars: 16000,
  ),
  kayra(
    id: 'kayra-v1',
    zhLabel: 'Kayra（经典 13B 故事模型）',
    enLabel: 'Kayra (13B Storyteller)',
    zhDesc: 'NovelAI 招牌自研 13B 故事引擎，Tablet / Scroll / Opus 订阅均可使用',
    enDesc: 'NovelAI classic 13B storytelling model (Tablet / Scroll / Opus)',
    tierHint: 'Tablet+',
    usesOpenAiEndpoint: false,
    maxContextChars: 14000,
  ),
  clio(
    id: 'clio-v1',
    zhLabel: 'Clio（轻量快速 3B）',
    enLabel: 'Clio (Fast 3B)',
    zhDesc: '响应飞快的轻量级经典故事模型，适合快速灵感发散',
    enDesc: 'Fast lightweight storytelling model for quick brainstorming',
    tierHint: 'Tablet+',
    usesOpenAiEndpoint: false,
    maxContextChars: 12000,
  );

  const NaiTextModel({
    required this.id,
    required this.zhLabel,
    required this.enLabel,
    required this.zhDesc,
    required this.enDesc,
    required this.tierHint,
    required this.usesOpenAiEndpoint,
    required this.maxContextChars,
  });

  final String id;
  final String zhLabel;
  final String enLabel;
  final String zhDesc;
  final String enDesc;
  final String tierHint;
  final bool usesOpenAiEndpoint;
  final int maxContextChars;

  String label(bool zh) => zh ? zhLabel : enLabel;
  String desc(bool zh) => zh ? zhDesc : enDesc;

  static NaiTextModel fromId(String? id) {
    return NaiTextModel.values.firstWhere(
      (m) => m.id == id,
      orElse: () => NaiTextModel.kayra,
    );
  }
}

enum StoryEngineBackend {
  novelAi,
  customAi;

  static StoryEngineBackend fromString(String? raw) {
    return StoryEngineBackend.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => StoryEngineBackend.novelAi,
    );
  }
}

enum StoryStylePreset {
  balanced(
    zhLabel: '均衡自然（推荐）',
    enLabel: 'Balanced',
    zhDesc: '文风流畅稳健，适合大多数轻小说与剧情续写',
    enDesc: 'Smooth, natural storytelling for most genres',
    temperature: 1.0,
    topP: 0.92,
    topK: 0,
    repetitionPenalty: 2.2,
    tailFreeSampling: 0.95,
  ),
  creative(
    zhLabel: '脑洞创意',
    enLabel: 'Creative',
    zhDesc: '更丰富的词汇与意想不到的展开，适合奇幻与灵感发散',
    enDesc: 'Higher variety and imaginative twists',
    temperature: 1.25,
    topP: 0.95,
    topK: 0,
    repetitionPenalty: 2.6,
    tailFreeSampling: 0.92,
  ),
  focused(
    zhLabel: '严谨贴合',
    enLabel: 'Focused',
    zhDesc: '逻辑更稳、严格贴合设定，适合悬疑推理与跑团',
    enDesc: 'Tighter adherence to lore and logical flow',
    temperature: 0.78,
    topP: 0.85,
    topK: 40,
    repetitionPenalty: 1.9,
    tailFreeSampling: 0.97,
  );

  const StoryStylePreset({
    required this.zhLabel,
    required this.enLabel,
    required this.zhDesc,
    required this.enDesc,
    required this.temperature,
    required this.topP,
    required this.topK,
    required this.repetitionPenalty,
    required this.tailFreeSampling,
  });

  final String zhLabel;
  final String enLabel;
  final String zhDesc;
  final String enDesc;
  final double temperature;
  final double topP;
  final int topK;
  final double repetitionPenalty;
  final double tailFreeSampling;

  String label(bool zh) => zh ? zhLabel : enLabel;
  String desc(bool zh) => zh ? zhDesc : enDesc;

  static StoryStylePreset fromString(String? raw) {
    return StoryStylePreset.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => StoryStylePreset.balanced,
    );
  }
}

class StoryGenerationConfig {
  const StoryGenerationConfig({
    this.backend = StoryEngineBackend.novelAi,
    this.model = NaiTextModel.kayra,
    this.stylePreset = StoryStylePreset.balanced,
    this.maxLength = 160,
    this.temperature = 1.0,
    this.topP = 0.92,
    this.topK = 0,
    this.repetitionPenalty = 2.2,
    this.tailFreeSampling = 0.95,
    this.generateUntilSentence = true,
    this.fontPreset = StoryFontPreset.systemSans,
    this.editorFontSize = 16.0,
    this.editorLineHeight = 1.85,
    this.viewMode = StoryViewMode.edit,
  });

  final StoryEngineBackend backend;
  final NaiTextModel model;
  final StoryStylePreset stylePreset;
  final int maxLength;
  final double temperature;
  final double topP;
  final int topK;
  final double repetitionPenalty;
  final double tailFreeSampling;
  final bool generateUntilSentence;
  final StoryFontPreset fontPreset;
  final double editorFontSize;
  final double editorLineHeight;
  final StoryViewMode viewMode;

  StoryGenerationConfig applyPreset(StoryStylePreset preset) {
    return copyWith(
      stylePreset: preset,
      temperature: preset.temperature,
      topP: preset.topP,
      topK: preset.topK,
      repetitionPenalty: preset.repetitionPenalty,
      tailFreeSampling: preset.tailFreeSampling,
    );
  }

  StoryGenerationConfig copyWith({
    StoryEngineBackend? backend,
    NaiTextModel? model,
    StoryStylePreset? stylePreset,
    int? maxLength,
    double? temperature,
    double? topP,
    int? topK,
    double? repetitionPenalty,
    double? tailFreeSampling,
    bool? generateUntilSentence,
    StoryFontPreset? fontPreset,
    double? editorFontSize,
    double? editorLineHeight,
    StoryViewMode? viewMode,
  }) {
    return StoryGenerationConfig(
      backend: backend ?? this.backend,
      model: model ?? this.model,
      stylePreset: stylePreset ?? this.stylePreset,
      maxLength: maxLength ?? this.maxLength,
      temperature: temperature ?? this.temperature,
      topP: topP ?? this.topP,
      topK: topK ?? this.topK,
      repetitionPenalty: repetitionPenalty ?? this.repetitionPenalty,
      tailFreeSampling: tailFreeSampling ?? this.tailFreeSampling,
      generateUntilSentence:
          generateUntilSentence ?? this.generateUntilSentence,
      fontPreset: fontPreset ?? this.fontPreset,
      editorFontSize: editorFontSize ?? this.editorFontSize,
      editorLineHeight: editorLineHeight ?? this.editorLineHeight,
      viewMode: viewMode ?? this.viewMode,
    );
  }

  Map<String, dynamic> toJson() => {
    'backend': backend.name,
    'model': model.id,
    'stylePreset': stylePreset.name,
    'maxLength': maxLength,
    'temperature': temperature,
    'topP': topP,
    'topK': topK,
    'repetitionPenalty': repetitionPenalty,
    'tailFreeSampling': tailFreeSampling,
    'generateUntilSentence': generateUntilSentence,
    'fontPreset': fontPreset.name,
    'editorFontSize': editorFontSize,
    'editorLineHeight': editorLineHeight,
    'viewMode': viewMode.name,
  };

  factory StoryGenerationConfig.fromJson(Map<String, dynamic> json) {
    return StoryGenerationConfig(
      backend: StoryEngineBackend.fromString(json['backend']?.toString()),
      model: NaiTextModel.fromId(json['model']?.toString()),
      stylePreset: StoryStylePreset.fromString(json['stylePreset']?.toString()),
      maxLength: (json['maxLength'] as num?)?.toInt() ?? 160,
      temperature: (json['temperature'] as num?)?.toDouble() ?? 1.0,
      topP: (json['topP'] as num?)?.toDouble() ?? 0.92,
      topK: (json['topK'] as num?)?.toInt() ?? 0,
      repetitionPenalty: (json['repetitionPenalty'] as num?)?.toDouble() ?? 2.2,
      tailFreeSampling: (json['tailFreeSampling'] as num?)?.toDouble() ?? 0.95,
      generateUntilSentence: json['generateUntilSentence'] != false,
      fontPreset: StoryFontPreset.fromString(json['fontPreset']?.toString()),
      editorFontSize: ((json['editorFontSize'] as num?)?.toDouble() ?? 16.0)
          .clamp(13.0, 24.0),
      editorLineHeight: ((json['editorLineHeight'] as num?)?.toDouble() ?? 1.85)
          .clamp(1.4, 2.3),
      viewMode: StoryViewMode.fromString(json['viewMode']?.toString()),
    );
  }
}

class LorebookEntry {
  const LorebookEntry({
    required this.id,
    required this.name,
    required this.keys,
    required this.content,
    this.enabled = true,
    this.alwaysActive = false,
  });

  final String id;
  final String name;
  final List<String> keys;
  final String content;
  final bool enabled;
  final bool alwaysActive;

  bool matchesText(String text) {
    if (!enabled || content.trim().isEmpty) return false;
    if (alwaysActive) return true;
    final lower = text.toLowerCase();
    for (final k in keys) {
      final clean = k.trim().toLowerCase();
      if (clean.isNotEmpty && lower.contains(clean)) {
        return true;
      }
    }
    return false;
  }

  LorebookEntry copyWith({
    String? id,
    String? name,
    List<String>? keys,
    String? content,
    bool? enabled,
    bool? alwaysActive,
  }) {
    return LorebookEntry(
      id: id ?? this.id,
      name: name ?? this.name,
      keys: keys ?? this.keys,
      content: content ?? this.content,
      enabled: enabled ?? this.enabled,
      alwaysActive: alwaysActive ?? this.alwaysActive,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'keys': keys,
    'content': content,
    'enabled': enabled,
    'alwaysActive': alwaysActive,
  };

  factory LorebookEntry.fromJson(Map<String, dynamic> json) {
    return LorebookEntry(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      keys: (json['keys'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList(),
      content: (json['content'] ?? '').toString(),
      enabled: json['enabled'] != false,
      alwaysActive: json['alwaysActive'] == true,
    );
  }
}

class StoryIllustration {
  const StoryIllustration({
    required this.id,
    this.imagePath = '',
    this.cloudFileId = '',
    this.caption = '',
    this.excerpt = '',
    this.createdAtMs = 0,
  });

  final String id;
  final String imagePath;
  final String cloudFileId;
  final String caption;
  final String excerpt;
  final int createdAtMs;

  bool get isLocal => imagePath.trim().isNotEmpty;
  bool get isCloud => cloudFileId.trim().isNotEmpty;

  StoryIllustration copyWith({
    String? id,
    String? imagePath,
    String? cloudFileId,
    String? caption,
    String? excerpt,
    int? createdAtMs,
  }) {
    return StoryIllustration(
      id: id ?? this.id,
      imagePath: imagePath ?? this.imagePath,
      cloudFileId: cloudFileId ?? this.cloudFileId,
      caption: caption ?? this.caption,
      excerpt: excerpt ?? this.excerpt,
      createdAtMs: createdAtMs ?? this.createdAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    if (imagePath.isNotEmpty) 'imagePath': imagePath,
    if (cloudFileId.isNotEmpty) 'cloudFileId': cloudFileId,
    if (caption.isNotEmpty) 'caption': caption,
    if (excerpt.isNotEmpty) 'excerpt': excerpt,
    'createdAtMs': createdAtMs,
  };

  factory StoryIllustration.fromJson(Map<String, dynamic> json) {
    return StoryIllustration(
      id: (json['id'] ?? '').toString(),
      imagePath: (json['imagePath'] ?? '').toString(),
      cloudFileId: (json['cloudFileId'] ?? '').toString(),
      caption: (json['caption'] ?? '').toString(),
      excerpt: (json['excerpt'] ?? '').toString(),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class StorySnapshot {
  const StorySnapshot({
    required this.id,
    required this.label,
    required this.content,
    this.createdAtMs = 0,
  });

  final String id;
  final String label;
  final String content;
  final int createdAtMs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'content': content,
    'createdAtMs': createdAtMs,
  };

  factory StorySnapshot.fromJson(Map<String, dynamic> json) {
    return StorySnapshot(
      id: (json['id'] ?? '').toString(),
      label: (json['label'] ?? '').toString(),
      content: (json['content'] ?? '').toString(),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class StoryChapterHeading {
  const StoryChapterHeading({
    required this.title,
    required this.level,
    required this.charOffset,
    required this.lineIndex,
  });

  final String title;
  final int level;
  final int charOffset;
  final int lineIndex;

  static final RegExp _headingLineRe = RegExp(
    r'^\s{0,3}(#{1,3})\s+(.+?)\s*#*\s*$',
  );

  static List<StoryChapterHeading> extract(String content) {
    if (content.isEmpty) return const [];
    final normalized = content.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final result = <StoryChapterHeading>[];
    var offset = 0;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final match = _headingLineRe.firstMatch(line);
      if (match != null) {
        result.add(
          StoryChapterHeading(
            title: match.group(2)!.trim(),
            level: match.group(1)!.length,
            charOffset: offset,
            lineIndex: i,
          ),
        );
      }
      offset += line.length + 1;
    }
    return result;
  }
}

class StoryUsageEvent {
  const StoryUsageEvent({
    required this.id,
    required this.timestampMs,
    required this.storyId,
    required this.charsAdded,
    this.modelId = '',
  });

  final String id;
  final int timestampMs;
  final String storyId;
  final int charsAdded;
  final String modelId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'time': timestampMs,
    'storyId': storyId,
    'chars': charsAdded,
    if (modelId.isNotEmpty) 'model': modelId,
  };

  factory StoryUsageEvent.fromJson(Map<String, dynamic> json) {
    return StoryUsageEvent(
      id: (json['id'] ?? '').toString(),
      timestampMs: (json['time'] as num?)?.toInt() ?? 0,
      storyId: (json['storyId'] ?? '').toString(),
      charsAdded: (json['chars'] as num?)?.toInt() ?? 0,
      modelId: (json['model'] ?? '').toString(),
    );
  }
}

class ActiveStoryIllustrationTask {
  const ActiveStoryIllustrationTask({
    required this.storyId,
    required this.storyTitle,
    required this.excerpt,
    this.setAsCover = false,
  });

  final String storyId;
  final String storyTitle;
  final String excerpt;
  final bool setAsCover;
}

class StoryDocument {
  const StoryDocument({
    required this.id,
    required this.title,
    this.content = '',
    this.memory = '',
    this.authorsNote = '',
    this.lorebook = const [],
    this.adventureMode = false,
    this.category = '',
    this.pinned = false,
    this.coverImagePath = '',
    this.illustrations = const [],
    this.snapshots = const [],
    this.createdAtMs = 0,
    this.updatedAtMs = 0,
  });

  final String id;
  final String title;
  final String content;
  final String memory;
  final String authorsNote;
  final List<LorebookEntry> lorebook;
  final bool adventureMode;
  final String category;
  final bool pinned;
  final String coverImagePath;
  final List<StoryIllustration> illustrations;
  final List<StorySnapshot> snapshots;
  final int createdAtMs;
  final int updatedAtMs;

  StoryDocument copyWith({
    String? id,
    String? title,
    String? content,
    String? memory,
    String? authorsNote,
    List<LorebookEntry>? lorebook,
    bool? adventureMode,
    String? category,
    bool? pinned,
    String? coverImagePath,
    List<StoryIllustration>? illustrations,
    List<StorySnapshot>? snapshots,
    int? createdAtMs,
    int? updatedAtMs,
  }) {
    return StoryDocument(
      id: id ?? this.id,
      title: title ?? this.title,
      content: content ?? this.content,
      memory: memory ?? this.memory,
      authorsNote: authorsNote ?? this.authorsNote,
      lorebook: lorebook ?? this.lorebook,
      adventureMode: adventureMode ?? this.adventureMode,
      category: category ?? this.category,
      pinned: pinned ?? this.pinned,
      coverImagePath: coverImagePath ?? this.coverImagePath,
      illustrations: illustrations ?? this.illustrations,
      snapshots: snapshots ?? this.snapshots,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'content': content,
    'memory': memory,
    'authorsNote': authorsNote,
    'lorebook': lorebook.map((e) => e.toJson()).toList(),
    'adventureMode': adventureMode,
    if (category.isNotEmpty) 'category': category,
    if (pinned) 'pinned': true,
    if (coverImagePath.isNotEmpty) 'coverImagePath': coverImagePath,
    if (illustrations.isNotEmpty)
      'illustrations': illustrations.map((e) => e.toJson()).toList(),
    if (snapshots.isNotEmpty)
      'snapshots': snapshots.map((e) => e.toJson()).toList(),
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
  };

  factory StoryDocument.fromJson(Map<String, dynamic> json) {
    return StoryDocument(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '未命名故事').toString(),
      content: (json['content'] ?? '').toString(),
      memory: (json['memory'] ?? '').toString(),
      authorsNote: (json['authorsNote'] ?? '').toString(),
      lorebook: (json['lorebook'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(LorebookEntry.fromJson)
          .where((e) => e.id.isNotEmpty)
          .toList(),
      adventureMode: json['adventureMode'] == true,
      category: (json['category'] ?? '').toString().trim(),
      pinned: json['pinned'] == true,
      coverImagePath: (json['coverImagePath'] ?? '').toString(),
      illustrations: (json['illustrations'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(StoryIllustration.fromJson)
          .where((e) => e.id.isNotEmpty)
          .toList(),
      snapshots: (json['snapshots'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(StorySnapshot.fromJson)
          .where((e) => e.id.isNotEmpty)
          .toList(),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

const List<({String zh, String en, String guidance})> kStoryQuickSteeringChips =
    [
      (zh: '推进剧情', en: 'Advance Plot', guidance: '自然推进主线剧情，引入新的动作或线索'),
      (zh: '增加对话', en: 'Add Dialogue', guidance: '通过生动自然的人物对话展开互动，展现各自性格'),
      (zh: '画面细节', en: 'Vivid Scene', guidance: '细腻刻画光影、环境氛围、神态与动作细节'),
      (zh: '剧情转折', en: 'Plot Twist', guidance: '引入一个出人意料但合乎情理的突发转折或悬念'),
      (zh: '内心独白', en: 'Inner Thought', guidance: '深入描写人物当下的心理活动与情绪波动'),
    ];

const List<({String zh, String en, String instruction})>
kStoryRewritePresets = [
  (
    zh: '扩写细节',
    en: 'Expand Details',
    instruction: '保留原意与人称，大幅丰富环境光影、微表情、动作与感官描写',
  ),
  (zh: '润色文笔', en: 'Polish Prose', instruction: '优化用词和节奏，让文风更流畅优美、更具画面感与小说质感'),
  (zh: '精简紧凑', en: 'Tighten Pace', instruction: '精炼冗余词句，让叙事节奏更干脆利落、张力更强'),
  (zh: '丰富对话', en: 'Enrich Dialogue', instruction: '把平铺直叙改写为更有代入感的人物对话与神态互动'),
];

class StoryStarterTemplate {
  const StoryStarterTemplate({
    required this.id,
    required this.zhName,
    required this.enName,
    required this.zhTag,
    required this.enTag,
    required this.title,
    required this.memory,
    required this.authorsNote,
    required this.opening,
    required this.lorebook,
    this.adventureMode = false,
  });

  final String id;
  final String zhName;
  final String enName;
  final String zhTag;
  final String enTag;
  final String title;
  final String memory;
  final String authorsNote;
  final String opening;
  final List<LorebookEntry> lorebook;
  final bool adventureMode;
}

const List<StoryStarterTemplate> kStoryStarterTemplates = [
  StoryStarterTemplate(
    id: 'fantasy-tavern',
    zhName: '奇幻轻小说 · 星月酒馆',
    enName: 'Fantasy · Starlight Tavern',
    zhTag: '轻小说 / 冒险',
    enTag: 'Fantasy',
    title: '雨夜的星月酒馆',
    memory: '[ 题材: 日系奇幻轻小说; 叙事视角: 第三人称; 背景: 漂浮在云海之上的边境浮空城「阿斯特拉」，每逢星落雨夜都会有神秘委托人造访。 ]',
    authorsNote: '[ 文风: 画面感强、节奏轻快、对话自然生动，注重光影与细节描写。 ]',
    opening: '窗外的星落雨已经下了整整三个小时，细碎的蓝光顺着玻璃窗滑落。酒馆壁炉里的松木噼啪作响，柜台后的铜铃忽然清脆地晃动起来。\n\n推门而入的是一位披着湿透斗篷的银发少女。她摘下兜帽，碧蓝色的眼眸迅速扫过安静的大厅，最终停在了靠窗那张空桌旁——那里放着一枚刻有残月纹章的旧怀表。',
    lorebook: [
      LorebookEntry(
        id: 'starter-lore-iris',
        name: '艾莉丝（银发少女）',
        keys: ['艾莉丝', '银发少女', '少女'],
        content: '艾莉丝是来自星象塔的年轻见习占星师，留着银白色长发，说话礼貌但带着一丝急切，随身携带着一本会发光的星图笔记。',
      ),
      LorebookEntry(
        id: 'starter-lore-watch',
        name: '残月怀表',
        keys: ['怀表', '残月纹章'],
        content: '刻有残月纹章的银质怀表，据说是打开浮空城底层遗迹的钥匙，靠近魔力源时会发出微弱的滴答声。',
      ),
    ],
  ),
  StoryStarterTemplate(
    id: 'campus-daily',
    zhName: '都市日常 · 夕阳天台',
    enName: 'Slice of Life · Sunset Rooftop',
    zhTag: '日常 / 恋爱',
    enTag: 'Slice of Life',
    title: '放学后的天台约定',
    memory:
        '[ 题材: 现代校园日常与微甜恋爱; 视角: 第一人称; 人物: 主角与青梅竹马林夏，两人在高中社团活动结束后常在旧教学楼天台聊天。 ]',
    authorsNote: '[ 文风: 细腻温暖、自然生活化对话，带有淡淡的夕阳电影感与心理活动描写。 ]',
    opening: '放学后的广播早已停了，走廊里只剩下风吹过窗帘的沙沙声。我推开天台生锈的铁门，橘红色的晚霞正铺满整片天空。\n\n林夏已经坐在栏杆旁的木箱上，手里晃着两罐刚从自动贩卖机买的冰镇橘子汽水。听见脚步声，她回过头弯起眼睛笑道：「今天迟到了七分钟哦，大画家。」',
    lorebook: [
      LorebookEntry(
        id: 'starter-lore-linxia',
        name: '林夏',
        keys: ['林夏'],
        content: '林夏是主角的高中同班同学兼青梅竹马，性格开朗爱开玩笑，总喜欢在天台喝橘子汽水，其实一直偷偷珍藏着主角画的每一张速写。',
      ),
    ],
  ),
  StoryStarterTemplate(
    id: 'cyber-mystery',
    zhName: '赛博悬疑 · 霓虹档案',
    enName: 'Cyberpunk · Neon Dossier',
    zhTag: '科幻 / 悬疑',
    enTag: 'Sci-Fi Mystery',
    title: '霓虹雨下的第九号芯片',
    memory: '[ 题材: 赛博朋克悬疑侦探; 背景: 2089年的新港城，记忆可以被封装进神经芯片交易; 主角是一名独立私家侦探，擅长破解加密记忆碎片。 ]',
    authorsNote: '[ 文风: 冷峻克制、悬疑感强、短句利落，突出霓虹光影与悬念推进。 ]',
    opening: '全息广告牌的粉紫色光影透过百叶窗，在桌面切出一道道斜线。我的终端屏幕在凌晨两点突然亮起，一封没有发件人的匿名邮件自动解开了三层防火墙。\n\n附件只有一段十二秒的监控录像，以及一行冰冷的红字：「天亮之前，把九号芯片带到旧港区四号码头，别相信穿白大褂的人。」',
    lorebook: [
      LorebookEntry(
        id: 'starter-lore-chip',
        name: '九号芯片',
        keys: ['九号芯片', '芯片'],
        content: '一枚军工级黑色神经存储芯片，据说封存着新港城最大生物科技公司「赫利俄斯」高层的原始实验记录。',
      ),
    ],
  ),
  StoryStarterTemplate(
    id: 'text-adventure',
    zhName: '互动文字冒险 · 迷雾古堡',
    enName: 'Text Adventure · Misty Keep',
    zhTag: '互动 RPG',
    enTag: 'Text RPG',
    title: '迷雾古堡探险记',
    memory: '[ 模式: 第二人称互动文字冒险 (RPG); 规则: 玩家通过「> 行动」输入自己的选择，AI 扮演主持人 (DM) 描述环境变化、结果与新的抉择，每次结尾留出自然悬念让玩家继续行动。 ]',
    authorsNote: '[ 文风: 沉浸式第二人称（「你……」），富有探索感与互动性，描写清晰紧凑。 ]',
    opening: '浓雾在石桥尽头缓缓散开，一座攀满常春藤的古老石堡出现在你眼前。沉重的橡木大门虚掩着，门缝里透出摇曳的烛光，隐约还能听见大厅深处传来低沉的管风琴声。\n\n你的背包里装着一盏煤油灯、一把防身短剑和一张残缺的古堡地图。空气中弥漫着潮湿泥土与陈旧羊皮纸的气息。',
    lorebook: [
      LorebookEntry(
        id: 'starter-lore-map',
        name: '残缺的古堡地图',
        keys: ['地图', '古堡'],
        content: '泛黄的羊皮纸地图，上面用红墨水圈出了古堡二层的「星象书房」和地下酒窖的暗门。',
      ),
    ],
    adventureMode: true,
  ),
];

const List<({String zh, String en, String snippet})> kAuthorNoteStyleChips = [
  (zh: '轻小说日常', en: 'Light Novel', snippet: '[ 文风: 日系轻小说风格，对话自然活泼，细节生动。 ]'),
  (zh: '电影画面感', en: 'Cinematic', snippet: '[ 文风: 电影镜头感，注重光影、动作与环境氛围描写。 ]'),
  (zh: '悬疑紧张', en: 'Suspenseful', snippet: '[ 文风: 氛围紧凑悬疑，留白克制，层层推进伏笔。 ]'),
  (zh: '温柔细腻', en: 'Emotional', snippet: '[ 文风: 细腻温柔，注重人物微表情与内心情感流动。 ]'),
  (zh: '快节奏对话', en: 'Dialogue-rich', snippet: '[ 文风: 以人物对话推动剧情，节奏明快，减少冗长旁白。 ]'),
];
