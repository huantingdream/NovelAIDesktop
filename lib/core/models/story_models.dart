import 'account_models.dart';
import 'story_book.dart';
export 'story_book.dart';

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
  xialong(
    id: 'xialong-v1',
    zhLabel: 'Xialong（夏龍）',
    enLabel: 'Xialong',
    zhDesc: '基于 GLM-4.6 的故事模型，支持文风模仿与指令式冒险（需 Opus）',
    enDesc:
        'A storytelling fine-tune of GLM-4.6 for prose and adventures (Opus)',
    tierHint: 'Opus',
    usesOpenAiEndpoint: true,
    maxContextChars: 24000,
  ),
  glm46(
    id: 'glm-4-6',
    zhLabel: 'GLM-4.6（多语言）',
    enLabel: 'GLM-4.6 (Multilingual)',
    zhDesc: '支持中英文叙事与长上下文，适用于 Tablet / Scroll / Opus 及有剩余次数的试用账号',
    enDesc: 'Multilingual writing for Tablet / Scroll / Opus and eligible free trials',
    tierHint: 'Tablet+',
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

  /// Compatibility budget for custom providers using character limits.
  final int maxContextChars;
  int get maxContextTokens => usesOpenAiEndpoint ? 28672 : 8192;

  String label(bool zh) => zh ? zhLabel : enLabel;
  String desc(bool zh) => zh ? zhDesc : enDesc;

  static NaiTextModel fromId(String? id) {
    // Clio was retired. Keep legacy documents and migrate only the engine.
    if (id == 'clio-v1' || id == 'clio') return NaiTextModel.kayra;
    if (id == 'glm-4-5') return NaiTextModel.glm46;
    return NaiTextModel.values.firstWhere(
      (m) => m.id == id,
      orElse: () => NaiTextModel.kayra,
    );
  }
}

/// One built-in generation request. NovelAI's web rollover window is not
/// available as extra space in a fresh completion prompt.
class StoryContextBudget {
  const StoryContextBudget._({
    required this.modelLimit,
    required this.subscriptionLimit,
    required this.userLimit,
    required this.effectiveLimit,
    required this.reservedOutput,
    required this.inputLimit,
  });

  final int modelLimit;
  final int? subscriptionLimit;
  final int userLimit;
  final int effectiveLimit;
  final int reservedOutput;
  final int inputLimit;

  bool needsTokenCheck(int estimate) =>
      inputLimit > 0 && estimate * 10 >= inputLimit * 7;

  factory StoryContextBudget.forConfig(
    StoryGenerationConfig config, {
    int? subscriptionLimit,
  }) {
    final model = config.model;
    final user = config.modelOptions.limitFor(model);
    final plan = subscriptionLimit != null && subscriptionLimit > 0
        ? subscriptionLimit
        : null;
    final effective = plan != null && plan < user ? plan : user;
    final output = config.maxLength.clamp(16, 512);
    return StoryContextBudget._(
      modelLimit: model.maxContextTokens,
      subscriptionLimit: plan,
      userLimit: user,
      effectiveLimit: effective,
      reservedOutput: output,
      inputLimit: (effective - output).clamp(0, effective),
    );
  }

  /// Preview and generation use this same reserve. A plan change does not
  /// overwrite a user's requested output length or per-model preferences.
  factory StoryContextBudget.forSubscription(
    StoryGenerationConfig config,
    AccountSubscription? subscription,
  ) {
    if (config.backend != StoryEngineBackend.novelAi) {
      return StoryContextBudget.forConfig(config);
    }
    final cap = outputLimit(config.model, subscription);
    return StoryContextBudget.forConfig(
      cap != null && config.maxLength > cap
          ? config.copyWith(maxLength: cap)
          : config,
      subscriptionLimit: planLimit(config.model, subscription),
    );
  }

  /// Only the native endpoint publishes tier-specific max_length limits.
  static int? outputLimit(
    NaiTextModel model,
    AccountSubscription? subscription,
  ) {
    if (subscription == null || !subscription.active) return null;
    return switch ((model, subscription.tier)) {
      (
        NaiTextModel.kayra,
        SubscriptionTier.tablet || SubscriptionTier.scroll,
      ) =>
        150,
      (NaiTextModel.kayra || NaiTextModel.erato, SubscriptionTier.opus) => 250,
      _ => null,
    };
  }

  /// Published model windows for paid subscriptions. A trial can grant text
  /// actions without disclosing the corresponding model context allowance.
  static ({int base, int rollover})? modelWindow(
    NaiTextModel model,
    AccountSubscription? subscription,
  ) {
    if (subscription == null || !subscription.active) return null;
    return switch ((model, subscription.tier)) {
      (NaiTextModel.xialong || NaiTextModel.glm46, SubscriptionTier.opus) => (
        base: 28672,
        rollover: 8192,
      ),
      (NaiTextModel.glm46, SubscriptionTier.scroll) => (
        base: 12288,
        rollover: 4096,
      ),
      (NaiTextModel.glm46, SubscriptionTier.tablet) => (
        base: 8192,
        rollover: 4096,
      ),
      (NaiTextModel.kayra, SubscriptionTier.tablet) => (
        base: 4096,
        rollover: 0,
      ),
      (NaiTextModel.kayra, SubscriptionTier.scroll || SubscriptionTier.opus) ||
      (NaiTextModel.erato, SubscriptionTier.opus) => (base: 8192, rollover: 0),
      _ => null,
    };
  }

  /// The account's general contextTokens value belongs to the native text
  /// API. It may still be 8,192 when Opus has a 28,672-token model window.
  static int? planLimit(NaiTextModel model, AccountSubscription? subscription) {
    final base = modelWindow(model, subscription)?.base;
    if (model.usesOpenAiEndpoint && base != null) return base;
    final general = subscription?.perks?.contextTokens;
    if (general == null || general <= 0) return base;
    return base == null || general < base ? general : base;
  }
}

/// Token IDs depend on the model's tokenizer. A null bias is a hard ban.
class StoryTokenRule {
  const StoryTokenRule({
    required this.ids,
    this.bias,
    this.enabled = true,
    this.ensureCompletion = false,
    this.generateOnce = false,
    this.label = '',
  });

  final List<int> ids;
  final double? bias;
  final bool enabled;
  final bool ensureCompletion;
  final bool generateOnce;
  final String label;
  bool get banned => bias == null;

  static List<int>? parseIds(String value) {
    var raw = value.trim();
    if (raw.startsWith('[') && raw.endsWith(']')) {
      raw = raw.substring(1, raw.length - 1).trim();
    }
    if (raw.isEmpty || raw.length > 4096) return null;
    final ids = <int>[];
    for (final part in raw.split(RegExp(r'[,\s]+'))) {
      final id = int.tryParse(part, radix: 10);
      if (id == null || id < 0 || id > 0x7fffffff) return null;
      ids.add(id);
    }
    return ids;
  }

  bool validFor(NaiTextModel model) =>
      ids.isNotEmpty &&
      ids.every((id) => id >= 0 && id <= 0x7fffffff) &&
      (bias == null || (bias!.isFinite && bias!.abs() <= 100)) &&
      (!model.usesOpenAiEndpoint || (ids.length == 1 && !banned));

  Map<String, dynamic> toJson() => {
    'ids': ids,
    'bias': bias,
    'enabled': enabled,
    'ensureCompletion': ensureCompletion,
    'generateOnce': generateOnce,
    'label': label,
  };

  static StoryTokenRule? read(Object? json, NaiTextModel model) {
    if (json is! Map || json['ids'] is! List || !json.containsKey('bias')) {
      return null;
    }
    final ids = json['ids'] as List;
    final bias = json['bias'];
    if (ids.any((v) => v is! int) || (bias != null && bias is! num)) {
      return null;
    }
    final rule = StoryTokenRule(
      ids: List<int>.unmodifiable(ids),
      bias: (bias as num?)?.toDouble(),
      enabled: json['enabled'] != false,
      ensureCompletion: json['ensureCompletion'] == true,
      generateOnce: json['generateOnce'] == true,
      label: json['label'] is String ? json['label'] as String : '',
    );
    return rule.validFor(model) ? rule : null;
  }
}

class StoryModelOptions {
  const StoryModelOptions({
    this.contextTokens = 0,
    this.noteDepth = 3,
    this.scanChars = 2000,
    this.systemPrompt = '',
    this.rules = const [],
  });

  final int contextTokens;
  final int noteDepth;
  final int scanChars;
  final String systemPrompt;
  final List<StoryTokenRule> rules;

  int limitFor(NaiTextModel model) => contextTokens <= 0
      ? model.maxContextTokens
      : contextTokens.clamp(1024, model.maxContextTokens);

  Map<String, dynamic> toJson() => {
    'contextTokens': contextTokens,
    'noteDepth': noteDepth,
    'scanChars': scanChars,
    'systemPrompt': systemPrompt,
    'rules': rules.map((rule) => rule.toJson()).toList(),
  };

  factory StoryModelOptions.read(Object? json, NaiTextModel model) {
    if (json is! Map) return const StoryModelOptions();
    int number(String key, int fallback) =>
        json[key] is int ? json[key] as int : fallback;
    final rules = json['rules'];
    return StoryModelOptions(
      contextTokens: number(
        'contextTokens',
        0,
      ).clamp(0, model.maxContextTokens),
      noteDepth: number('noteDepth', 3).clamp(0, 24),
      scanChars: number('scanChars', 2000).clamp(500, 16000),
      systemPrompt: model.usesOpenAiEndpoint && json['systemPrompt'] is String
          ? json['systemPrompt'] as String
          : '',
      rules: rules is List
          ? rules
                .take(3072)
                .map((r) => StoryTokenRule.read(r, model))
                .nonNulls
                .toList()
          : const [],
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
    this.optionsByModel = const {},
    this.speechSeed = 'Kayra',
    this.speechVersion = 'v2',
    this.stylePreset = StoryStylePreset.balanced,
    this.maxLength = 160,
    this.temperature = 1.0,
    this.topP = 0.92,
    this.topK = 0,
    this.repetitionPenalty = 2.2,
    this.tailFreeSampling = 0.95,
    this.generateUntilSentence = true,
    this.splitGeneratedHeadings = true,
    this.compressContext = true,
    this.chapterTarget = 0,
    this.fontPreset = StoryFontPreset.systemSans,
    this.editorFontSize = 16.0,
    this.editorLineHeight = 1.85,
    this.viewMode = StoryViewMode.edit,
  });

  final StoryEngineBackend backend;
  final NaiTextModel model;
  final Map<NaiTextModel, StoryModelOptions> optionsByModel;
  StoryModelOptions get modelOptions =>
      optionsByModel[model] ?? const StoryModelOptions();
  final String speechSeed;
  final String speechVersion;
  final StoryStylePreset stylePreset;
  final int maxLength;
  final double temperature;
  final double topP;
  final int topK;
  final double repetitionPenalty;
  final double tailFreeSampling;
  final bool generateUntilSentence;
  final bool splitGeneratedHeadings;
  final bool compressContext;

  /// Soft goal in non-whitespace characters. Zero disables the reminder.
  final int chapterTarget;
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
    Map<NaiTextModel, StoryModelOptions>? optionsByModel,
    String? speechSeed,
    String? speechVersion,
    StoryStylePreset? stylePreset,
    int? maxLength,
    double? temperature,
    double? topP,
    int? topK,
    double? repetitionPenalty,
    double? tailFreeSampling,
    bool? generateUntilSentence,
    bool? splitGeneratedHeadings,
    bool? compressContext,
    int? chapterTarget,
    StoryFontPreset? fontPreset,
    double? editorFontSize,
    double? editorLineHeight,
    StoryViewMode? viewMode,
  }) {
    return StoryGenerationConfig(
      backend: backend ?? this.backend,
      model: model ?? this.model,
      optionsByModel: optionsByModel ?? this.optionsByModel,
      speechSeed: speechSeed ?? this.speechSeed,
      speechVersion: speechVersion ?? this.speechVersion,
      stylePreset: stylePreset ?? this.stylePreset,
      maxLength: maxLength ?? this.maxLength,
      temperature: temperature ?? this.temperature,
      topP: topP ?? this.topP,
      topK: topK ?? this.topK,
      repetitionPenalty: repetitionPenalty ?? this.repetitionPenalty,
      tailFreeSampling: tailFreeSampling ?? this.tailFreeSampling,
      generateUntilSentence:
          generateUntilSentence ?? this.generateUntilSentence,
      splitGeneratedHeadings:
          splitGeneratedHeadings ?? this.splitGeneratedHeadings,
      compressContext: compressContext ?? this.compressContext,
      chapterTarget: chapterTarget ?? this.chapterTarget,
      fontPreset: fontPreset ?? this.fontPreset,
      editorFontSize: editorFontSize ?? this.editorFontSize,
      editorLineHeight: editorLineHeight ?? this.editorLineHeight,
      viewMode: viewMode ?? this.viewMode,
    );
  }

  Map<String, dynamic> toJson() => {
    'backend': backend.name,
    'model': model.id,
    if (optionsByModel.isNotEmpty)
      'optionsByModel': {
        for (final entry in optionsByModel.entries)
          entry.key.id: entry.value.toJson(),
      },
    'speechSeed': speechSeed,
    'speechVersion': speechVersion,
    'stylePreset': stylePreset.name,
    'maxLength': maxLength,
    'temperature': temperature,
    'topP': topP,
    'topK': topK,
    'repetitionPenalty': repetitionPenalty,
    'tailFreeSampling': tailFreeSampling,
    'generateUntilSentence': generateUntilSentence,
    'splitGeneratedHeadings': splitGeneratedHeadings,
    'compressContext': compressContext,
    'chapterTarget': chapterTarget,
    'fontPreset': fontPreset.name,
    'editorFontSize': editorFontSize,
    'editorLineHeight': editorLineHeight,
    'viewMode': viewMode.name,
  };

  factory StoryGenerationConfig.fromJson(Map<String, dynamic> json) {
    final options = json['optionsByModel'];
    return StoryGenerationConfig(
      backend: StoryEngineBackend.fromString(json['backend']?.toString()),
      model: NaiTextModel.fromId(json['model']?.toString()),
      optionsByModel: {
        if (options is Map)
          for (final model in NaiTextModel.values)
            if (options[model.id] is Map)
              model: StoryModelOptions.read(options[model.id], model),
      },
      speechSeed: json['speechSeed'] is String
          ? json['speechSeed'] as String
          : 'Kayra',
      speechVersion: json['speechVersion'] == 'v1' ? 'v1' : 'v2',
      stylePreset: StoryStylePreset.fromString(json['stylePreset']?.toString()),
      maxLength: (json['maxLength'] as num?)?.toInt() ?? 160,
      temperature: (json['temperature'] as num?)?.toDouble() ?? 1.0,
      topP: (json['topP'] as num?)?.toDouble() ?? 0.92,
      topK: (json['topK'] as num?)?.toInt() ?? 0,
      repetitionPenalty: (json['repetitionPenalty'] as num?)?.toDouble() ?? 2.2,
      tailFreeSampling: (json['tailFreeSampling'] as num?)?.toDouble() ?? 0.95,
      generateUntilSentence: json['generateUntilSentence'] != false,
      splitGeneratedHeadings: json['splitGeneratedHeadings'] != false,
      compressContext: json['compressContext'] != false,
      chapterTarget:
          (json['chapterTarget'] as num?)?.toInt().clamp(0, 100000) ?? 0,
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
    this.assetHash = '',
    this.loreEntryId = '',
    this.chapterId = '',
    this.offset = -1,
    this.coverOnly = false,
    int widthPercent = 100,
    String alignment = 'center',
    this.updatedAtMs = 0,
    this.caption = '',
    this.excerpt = '',
    this.createdAtMs = 0,
  }) : widthPercent = widthPercent < 10
           ? 10
           : (widthPercent > 100 ? 100 : widthPercent),
       alignment = alignment == 'left' || alignment == 'right'
           ? alignment
           : 'center';

  final String id;
  final String imagePath;
  final String cloudFileId;
  final String assetHash;

  /// An attachment to a lore entry is independent of any chapter or cover.
  final String loreEntryId;
  bool get isPortrait => loreEntryId.isNotEmpty;
  final String chapterId;

  /// UTF-16 index in the chapter, or -1 to follow the chapter end.
  final int offset;
  final bool coverOnly;

  /// Relative to the prose column. The original pixels are never resampled.
  final int widthPercent;
  final String alignment;
  final int updatedAtMs;
  final String caption;
  final String excerpt;
  final int createdAtMs;

  bool get isLocal => imagePath.trim().isNotEmpty;
  bool get isCloud => cloudFileId.trim().isNotEmpty;

  StoryIllustration copyWith({
    String? id,
    String? imagePath,
    String? cloudFileId,
    String? assetHash,
    String? loreEntryId,
    String? chapterId,
    int? offset,
    bool? coverOnly,
    int? widthPercent,
    String? alignment,
    int? updatedAtMs,
    String? caption,
    String? excerpt,
    int? createdAtMs,
  }) {
    return StoryIllustration(
      id: id ?? this.id,
      imagePath: imagePath ?? this.imagePath,
      cloudFileId: cloudFileId ?? this.cloudFileId,
      assetHash: assetHash ?? this.assetHash,
      loreEntryId: loreEntryId ?? this.loreEntryId,
      chapterId: chapterId ?? this.chapterId,
      offset: offset ?? this.offset,
      coverOnly: coverOnly ?? this.coverOnly,
      widthPercent: widthPercent ?? this.widthPercent,
      alignment: alignment ?? this.alignment,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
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
    if (assetHash.isNotEmpty) 'assetHash': assetHash,
    if (isPortrait) 'loreEntryId': loreEntryId,
    if (chapterId.isNotEmpty) 'chapterId': chapterId,
    if (offset >= 0) 'offset': offset,
    if (coverOnly) 'coverOnly': true,
    if (widthPercent != 100) 'widthPercent': widthPercent,
    if (alignment != 'center') 'alignment': alignment,
    'updatedAtMs': updatedAtMs == 0 ? createdAtMs : updatedAtMs,
  };

  factory StoryIllustration.fromJson(Map<String, dynamic> json) {
    return StoryIllustration(
      id: (json['id'] ?? '').toString(),
      imagePath: (json['imagePath'] ?? '').toString(),
      cloudFileId: (json['cloudFileId'] ?? '').toString(),
      assetHash: (json['assetHash'] ?? '').toString(),
      loreEntryId: (json['loreEntryId'] ?? '').toString(),
      chapterId: (json['chapterId'] ?? '').toString(),
      offset: (json['offset'] as num?)?.toInt() ?? -1,
      coverOnly: json['coverOnly'] == true,
      widthPercent: json['widthPercent'] is num
          ? (json['widthPercent'] as num).toInt()
          : 100,
      alignment: (json['alignment'] ?? 'center').toString(),
      updatedAtMs:
          (json['updatedAtMs'] as num?)?.toInt() ??
          (json['createdAtMs'] as num?)?.toInt() ??
          0,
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
    this.book,
    this.createdAtMs = 0,
  });

  final String id;
  final String label;
  final String content;
  final StoryBook? book;
  final int createdAtMs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'content': content,
    if (book != null) 'book': book!.toJson(),
    'createdAtMs': createdAtMs,
  };

  factory StorySnapshot.fromJson(Map<String, dynamic> json) {
    return StorySnapshot(
      id: (json['id'] ?? '').toString(),
      label: (json['label'] ?? '').toString(),
      content: (json['content'] ?? '').toString(),
      book: json['book'] == null
          ? null
          : StoryBook.read(
              json['book'],
              (json['content'] ?? '').toString(),
              (json['createdAtMs'] as num?)?.toInt() ?? 0,
            ),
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
    this.loreEntryId = '',
    this.loreName = '',
    this.chapterId,
    this.offset,
  });

  final String storyId;
  final String storyTitle;
  final String excerpt;
  final bool setAsCover;
  final String loreEntryId;
  final String loreName;
  bool get isPortrait => loreEntryId.isNotEmpty;
  final String? chapterId;
  final int? offset;
}

/// Ephemeral input for a generation request. Never persisted or synchronized.
typedef StoryContinuity = ({
  List<StoryChapter> previous,
  String title,
  String outline,
  bool zh,
  bool selected,
});

class StoryDocument {
  const StoryDocument({
    required this.id,
    required this.title,
    this._content = '',
    this._book,
    this.continuity,
    this.memory = '',
    this.authorsNote = '',
    this.lorebook = const [],
    this.adventureMode = false,
    this.category = '',
    this.pinned = false,
    this.coverImagePath = '',
    this.coverIllustrationId = '',
    this.coverUpdatedAtMs = 0,
    this.priorDeletionMs = 0,
    this.deletedIllustrations = const {},
    this.illustrations = const [],
    this.snapshots = const [],
    this.createdAtMs = 0,
    this.updatedAtMs = 0,
  });

  final String id;
  final String title;
  final String _content;
  final StoryBook? _book;
  final StoryContinuity? continuity;
  bool get hasExplicitBook => _book != null;
  String get content => _book?.content ?? _content;
  static final _migrated = Expando<StoryBook>();
  StoryBook get book =>
      _book ??
      (_migrated[this] ??= StoryBook.fromText(
        _content,
        updatedAtMs: updatedAtMs,
      ));
  final String memory;
  final String authorsNote;
  final List<LorebookEntry> lorebook;
  final bool adventureMode;
  final String category;
  final bool pinned;
  final String coverImagePath;
  final String coverIllustrationId;
  final int coverUpdatedAtMs;

  /// Last whole-book deletion before this live version. Older offline
  /// devices may still hold chapters we have never seen on this device.
  final int priorDeletionMs;
  final Map<String, int> deletedIllustrations;
  bool isCover(StoryIllustration image) =>
      !image.isPortrait &&
      (coverIllustrationId.isNotEmpty
          ? image.id == coverIllustrationId
          : coverImagePath.isNotEmpty && image.imagePath == coverImagePath);
  Iterable<StoryIllustration> portraitsFor(String entryId) =>
      illustrations.where((i) => i.isPortrait && i.loreEntryId == entryId);
  Iterable<StoryIllustration> get bookImages =>
      illustrations.where((i) => !i.isPortrait);
  StoryIllustration? get coverIllustration =>
      illustrations.where(isCover).firstOrNull;
  final List<StoryIllustration> illustrations;
  final List<StorySnapshot> snapshots;
  final int createdAtMs;
  final int updatedAtMs;

  StoryDocument copyWith({
    String? id,
    String? title,
    String? content,
    StoryBook? book,
    StoryContinuity? continuity,
    String? memory,
    String? authorsNote,
    List<LorebookEntry>? lorebook,
    bool? adventureMode,
    String? category,
    bool? pinned,
    String? coverImagePath,
    String? coverIllustrationId,
    int? coverUpdatedAtMs,
    int? priorDeletionMs,
    Map<String, int>? deletedIllustrations,
    List<StoryIllustration>? illustrations,
    List<StorySnapshot>? snapshots,
    int? createdAtMs,
    int? updatedAtMs,
  }) {
    final meta =
        title != null && title != this.title ||
        memory != null && memory != this.memory ||
        authorsNote != null && authorsNote != this.authorsNote ||
        lorebook != null && lorebook != this.lorebook ||
        adventureMode != null && adventureMode != this.adventureMode ||
        category != null && category != this.category ||
        pinned != null && pinned != this.pinned ||
        snapshots != null && snapshots != this.snapshots ||
        book != null && book.outline != this.book.outline;
    final stamp = updatedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    var structure =
        book ??
        (content == null ? this.book : this.book.editFull(content, stamp));
    if (meta) structure = structure.copyWith(metadataUpdatedAtMs: stamp);
    return StoryDocument(
      id: id ?? this.id,
      title: title ?? this.title,
      book: structure,
      continuity: continuity ?? this.continuity,
      memory: memory ?? this.memory,
      authorsNote: authorsNote ?? this.authorsNote,
      lorebook: lorebook ?? this.lorebook,
      adventureMode: adventureMode ?? this.adventureMode,
      category: category ?? this.category,
      pinned: pinned ?? this.pinned,
      coverImagePath: coverImagePath ?? this.coverImagePath,
      coverIllustrationId: coverIllustrationId ?? this.coverIllustrationId,
      coverUpdatedAtMs:
          coverUpdatedAtMs ??
          (coverIllustrationId != null &&
                  coverIllustrationId != this.coverIllustrationId
              ? stamp
              : this.coverUpdatedAtMs),
      priorDeletionMs:
          priorDeletionMs ??
          (id == null || id == this.id ? this.priorDeletionMs : 0),
      deletedIllustrations: deletedIllustrations ?? this.deletedIllustrations,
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
    'book': book.toJson(),
    'memory': memory,
    'authorsNote': authorsNote,
    'lorebook': lorebook.map((e) => e.toJson()).toList(),
    'adventureMode': adventureMode,
    if (category.isNotEmpty) 'category': category,
    if (pinned) 'pinned': true,
    if (coverImagePath.isNotEmpty) 'coverImagePath': coverImagePath,
    if (coverIllustrationId.isNotEmpty)
      'coverIllustrationId': coverIllustrationId,
    if (coverUpdatedAtMs > 0) 'coverUpdatedAtMs': coverUpdatedAtMs,
    if (priorDeletionMs > 0) 'priorDeletionMs': priorDeletionMs,
    if (deletedIllustrations.isNotEmpty)
      'deletedIllustrations': deletedIllustrations,
    if (illustrations.isNotEmpty)
      'illustrations': illustrations.map((e) => e.toJson()).toList(),
    if (snapshots.isNotEmpty)
      'snapshots': snapshots.map((e) => e.toJson()).toList(),
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
  };

  Map<String, dynamic> toPortableJson() {
    final data = toJson()..remove('coverImagePath');
    final cover = coverIllustration;
    if (cover != null) data['coverIllustrationId'] = cover.id;
    for (final image in data['illustrations'] as List? ?? const []) {
      (image as Map).remove('imagePath');
    }
    return data;
  }

  factory StoryDocument.fromJson(
    Map<String, dynamic> json, {
    bool portable = false,
  }) {
    final path = (json['coverImagePath'] ?? '').toString();
    final images = (json['illustrations'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(StoryIllustration.fromJson)
        .where((e) => e.id.isNotEmpty)
        .toList();
    final coverId =
        (json['coverIllustrationId'] ??
                (portable && path.isNotEmpty
                    ? images.where((i) => i.imagePath == path).firstOrNull?.id
                    : null) ??
                '')
            .toString();
    final raw = (json['content'] ?? '').toString();
    final book = StoryBook.tryRead(json['book'], raw);
    final updated = (json['updatedAtMs'] as num?)?.toInt() ?? 0;
    final prior = (json['priorDeletionMs'] as num?)?.toInt() ?? 0;
    return StoryDocument(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '未命名故事').toString(),
      content: book == null ? raw : '',
      book: book,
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
      coverImagePath: portable ? '' : path,
      coverIllustrationId: coverId,
      coverUpdatedAtMs: (json['coverUpdatedAtMs'] as num?)?.toInt() ?? 0,
      priorDeletionMs: prior > 0 && prior < updated ? prior : 0,
      deletedIllustrations: {
        for (final e
            in (json['deletedIllustrations'] as Map? ?? const {}).entries)
          if (e.value is num) e.key.toString(): (e.value as num).toInt(),
      },
      illustrations: portable
          ? [for (final image in images) image.copyWith(imagePath: '')]
          : images,
      snapshots: (json['snapshots'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(StorySnapshot.fromJson)
          .where((e) => e.id.isNotEmpty)
          .toList(),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: updated,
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
