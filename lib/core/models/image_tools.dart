enum ImageTool { inpaint, outpaint, enhance, upscale, director }

enum DirectorTool {
  removeBackground('bg-removal', '去背景', 'Remove BG'),
  lineArt('lineart', '线稿', 'Line Art'),
  sketch('sketch', '草图', 'Sketch'),
  colorize('colorize', '上色', 'Colorize'),
  emotion('emotion', '表情', 'Emotion'),
  declutter('declutter', '去杂物', 'Declutter');

  const DirectorTool(this.id, this.zh, this.en);
  final String id;
  final String zh;
  final String en;
  bool get usesPrompt => this == colorize || this == emotion;
}

enum DirectorEmotion {
  neutral('平静'),
  happy('开心'),
  sad('悲伤'),
  angry('生气'),
  scared('害怕'),
  surprised('惊讶'),
  tired('疲惫'),
  excited('兴奋'),
  nervous('紧张'),
  thinking('沉思'),
  confused('困惑'),
  shy('害羞'),
  disgusted('厌恶'),
  smug('得意'),
  bored('无聊'),
  laughing('大笑'),
  irritated('烦躁'),
  aroused('动情'),
  embarrassed('尴尬'),
  worried('担忧'),
  love('爱慕'),
  determined('坚定'),
  hurt('受伤'),
  playful('俏皮');

  const DirectorEmotion(this.zh);
  final String zh;
  String get en => name[0].toUpperCase() + name.substring(1);
}

class ImageToolOptions {
  const ImageToolOptions({
    this.director = DirectorTool.removeBackground,
    this.emotion = DirectorEmotion.happy,
    this.defry = 0,
    this.prompt = '',
    this.keepBubbles = false,
  });

  final DirectorTool director;
  final DirectorEmotion emotion;
  final int defry;
  final String prompt;
  final bool keepBubbles;

  String get requestType => director == DirectorTool.declutter && keepBubbles
      ? 'declutter-keep-bubbles'
      : director.id;

  ImageToolOptions copyWith({
    DirectorTool? director,
    DirectorEmotion? emotion,
    int? defry,
    String? prompt,
    bool? keepBubbles,
  }) => ImageToolOptions(
    director: director ?? this.director,
    emotion: emotion ?? this.emotion,
    defry: defry ?? this.defry,
    prompt: prompt ?? this.prompt,
    keepBubbles: keepBubbles ?? this.keepBubbles,
  );

  /// Approximate Director Tools pricing based on the observed 28-step rate.
  /// https://caru-ini.github.io/novelai-sdk/docs/director-tools/
  /// No verified quote is available for the standalone upscaler.
  int? estimatedAnlas({
    required ImageTool tool,
    required int width,
    required int height,
    required bool isOpus,
  }) {
    if (tool != ImageTool.director || width <= 0 || height <= 0) return null;
    const megapixel = 1024 * 1024;
    final area = (width * height).clamp(megapixel, 3 * megapixel);
    const rate = 2.951823174884865e-6 + 28 * 5.753298233447344e-7;
    final base = (area * rate).ceil();
    if (director == DirectorTool.removeBackground) return 3 * base + 5;
    return isOpus && area == megapixel ? 0 : base;
  }
}
