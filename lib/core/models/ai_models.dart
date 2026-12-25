enum AiProtocol {
  openai('OpenAI 兼容', 'OpenAI Compatible'),
  gemini('Google Gemini 原生', 'Google Gemini Native'),
  claude('Anthropic Claude 原生', 'Anthropic Claude Native');

  const AiProtocol(this.zhLabel, this.enLabel);
  final String zhLabel;
  final String enLabel;

  static AiProtocol fromString(String raw) {
    return switch (raw) {
      'gemini' => AiProtocol.gemini,
      'claude' => AiProtocol.claude,
      _ => AiProtocol.openai,
    };
  }
}

enum AiStyle {
  auto('自动跟随描述', 'Auto'),
  anime('精细日系二次元', 'Anime'),
  cel('清透赛璐璐动画', 'Cel Shaded'),
  painterly('厚涂插画质感', 'Painterly'),
  cinematic('电影感强光影', 'Cinematic'),
  watercolor('柔和轻水彩', 'Watercolor');

  const AiStyle(this.zhLabel, this.enLabel);
  final String zhLabel;
  final String enLabel;
}

enum AiSyntax {
  naiV4('V4 / V4.5 / V5 混合（推荐）', 'V4 / V4.5 / V5 Hybrid'),
  naiV5('V5 自然语言增强', 'V5 Natural Language'),
  danbooru('纯 Danbooru 标签', 'Pure Danbooru Tags');

  const AiSyntax(this.zhLabel, this.enLabel);
  final String zhLabel;
  final String enLabel;
}

enum AiConvertMode {
  generate('自然语言生成', 'From Description'),
  refine('改写当前草稿', 'Refine Draft');

  const AiConvertMode(this.zhLabel, this.enLabel);
  final String zhLabel;
  final String enLabel;
}

class AiProviderTemplate {
  const AiProviderTemplate({
    required this.id,
    required this.label,
    required this.protocol,
    required this.baseUrl,
    required this.model,
    this.isLocal = false,
  });

  final String id;
  final String label;
  final AiProtocol protocol;
  final String baseUrl;
  final String model;
  final bool isLocal;
}

const List<AiProviderTemplate> kAiProviderTemplates = [
  AiProviderTemplate(
    id: 'deepseek',
    label: 'DeepSeek',
    protocol: AiProtocol.openai,
    baseUrl: 'https://api.deepseek.com/v1',
    model: 'deepseek-chat',
  ),
  AiProviderTemplate(
    id: 'openai',
    label: 'OpenAI',
    protocol: AiProtocol.openai,
    baseUrl: 'https://api.openai.com/v1',
    model: 'gpt-4o-mini',
  ),
  AiProviderTemplate(
    id: 'gemini',
    label: 'Gemini',
    protocol: AiProtocol.gemini,
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    model: 'gemini-2.5-flash',
  ),
  AiProviderTemplate(
    id: 'claude',
    label: 'Claude',
    protocol: AiProtocol.claude,
    baseUrl: 'https://api.anthropic.com/v1',
    model: 'claude-sonnet-4-20250514',
  ),
  AiProviderTemplate(
    id: 'grok',
    label: 'Grok (xAI)',
    protocol: AiProtocol.openai,
    baseUrl: 'https://api.x.ai/v1',
    model: 'grok-4.20-non-reasoning',
  ),
  AiProviderTemplate(
    id: 'openrouter',
    label: 'OpenRouter',
    protocol: AiProtocol.openai,
    baseUrl: 'https://openrouter.ai/api/v1',
    model: 'openai/gpt-4o-mini',
  ),
  AiProviderTemplate(
    id: 'siliconflow',
    label: '硅基流动',
    protocol: AiProtocol.openai,
    baseUrl: 'https://api.siliconflow.cn/v1',
    model: 'Qwen/Qwen2.5-72B-Instruct',
  ),
  AiProviderTemplate(
    id: 'ollama',
    label: '本地 Ollama',
    protocol: AiProtocol.openai,
    baseUrl: 'http://localhost:11434/v1',
    model: 'qwen2.5:7b',
    isLocal: true,
  ),
];

class AiProfile {
  const AiProfile({
    required this.id,
    required this.name,
    required this.protocol,
    required this.baseUrl,
    required this.model,
    this.apiKey = '',
    this.customSystemPrompt = '',
  });

  final String id;
  final String name;
  final AiProtocol protocol;
  final String baseUrl;
  final String model;
  final String apiKey;
  final String customSystemPrompt;

  AiProfile copyWith({
    String? id,
    String? name,
    AiProtocol? protocol,
    String? baseUrl,
    String? model,
    String? apiKey,
    String? customSystemPrompt,
  }) {
    return AiProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      protocol: protocol ?? this.protocol,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
      apiKey: apiKey ?? this.apiKey,
      customSystemPrompt: customSystemPrompt ?? this.customSystemPrompt,
    );
  }

  Map<String, dynamic> toJson({bool includeKey = false}) => {
    'id': id,
    'name': name,
    'protocol': protocol.name,
    'baseUrl': baseUrl,
    'model': model,
    if (customSystemPrompt.isNotEmpty) 'customSystemPrompt': customSystemPrompt,
    if (includeKey && apiKey.isNotEmpty) 'apiKey': apiKey,
  };

  factory AiProfile.fromJson(Map<String, dynamic> json) {
    return AiProfile(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString().trim(),
      protocol: AiProtocol.fromString(
        (json['protocol'] ?? 'openai').toString(),
      ),
      baseUrl: (json['baseUrl'] ?? 'https://api.openai.com/v1').toString(),
      model: (json['model'] ?? 'gpt-4o-mini').toString(),
      apiKey: (json['apiKey'] ?? '').toString(),
      customSystemPrompt: (json['customSystemPrompt'] ?? '').toString(),
    );
  }
}

class AiRoleResult {
  const AiRoleResult({
    required this.name,
    required this.prompt,
    this.negative = '',
  });

  final String name;
  final String prompt;
  final String negative;
}

class AiConvertResult {
  const AiConvertResult({
    required this.positive,
    required this.negative,
    required this.roles,
    required this.summary,
    required this.model,
    required this.elapsedMs,
    required this.sourceInput,
    required this.createdAt,
  });

  final String positive;
  final String negative;
  final List<AiRoleResult> roles;
  final String summary;
  final String model;
  final int elapsedMs;
  final String sourceInput;
  final DateTime createdAt;
}
