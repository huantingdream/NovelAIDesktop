part of 'novelai_api.dart';

extension ImageToolsApi on NovelAiImageService {
  /// Takes the studio's pixel-only PNG. Keep the input at its original
  /// resolution and the returned PNGs byte-for-byte, including their metadata.
  Future<List<GeneratedImageResult>> processImage({
    required String token,
    required Uint8List bytes,
    required ImageTool tool,
    required ImageToolOptions options,
    required bool zh,
  }) async {
    String t(String cn, String en) => zh ? cn : en;
    final auth = token.trim();
    if (auth.isEmpty) {
      throw NovelAiApiException(
        t('请先登录 NovelAI。', 'Sign in to NovelAI first.'),
      );
    }
    final size = StudioImageCodec.pngSize(bytes);
    if (size == null) {
      throw NovelAiApiException(
        t('无法读取 PNG 原图。', 'Cannot read the source PNG.'),
      );
    }
    final upscale = tool == ImageTool.upscale;
    if (!upscale && tool != ImageTool.director) {
      throw NovelAiApiException(
        t('请选择放大或导演工具。', 'Select Upscale or Director Tools.'),
      );
    }
    final guided = !upscale && options.director.usesPrompt;
    if (guided && (options.defry < 0 || options.defry > 5)) {
      throw NovelAiApiException(
        t('调整级别须介于 0 到 5。', 'Defry must be between 0 and 5.'),
      );
    }
    final prompt = guided ? options.prompt.trim() : '';
    // The image host's standalone upscaler has no scale, width or height
    // fields. The model and declared blur follow the current web client.
    final body = {
      'image': base64Encode(bytes),
      if (upscale) ...{
        'model': NaiModel.v5Curated.id,
        'declared_blur_sigma': 0,
      } else ...{
        'req_type': options.requestType,
        'width': size.$1,
        'height': size.$2,
        if (guided) ...{
          'defry': options.defry,
          'prompt': options.director == DirectorTool.emotion
              ? '${options.emotion.name};;$prompt'
              : prompt,
        },
      },
    };
    final base = imageBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final endpoint = upscale ? 'upscale' : 'augment-image';
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse('$base/ai/$endpoint'),
            headers: {
              'Authorization': 'Bearer $auth',
              'Content-Type': 'application/json',
              'Accept': 'application/zip',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 120));
    } on TimeoutException {
      throw NovelAiApiException(
        t(
          '图片处理超时。重试前请先检查余额，避免重复扣费。',
          'Request timed out. Check your balance before retrying.',
        ),
      );
    } on Exception {
      throw NovelAiApiException(
        t(
          '无法连接图片服务，请检查网络和接口地址。',
          'Cannot reach the image service. Check the network and API address.',
        ),
      );
    }
    final code = response.statusCode;
    if (code < 200 || code >= 300) {
      // Do not expose a server or proxy response that may echo the request.
      final reason = switch (code) {
        400 ||
        422 => t('请检查图片尺寸和工具参数。', 'Check the image size and tool settings.'),
        401 || 403 => t('请检查账号登录状态和权限。', 'Check your sign-in and permissions.'),
        402 => t(
          '请检查 Anlas 余额和订阅状态。',
          'Check your Anlas balance and subscription.',
        ),
        413 => t(
          '图片过大，请降低分辨率。',
          'The image is too large. Reduce its resolution.',
        ),
        429 => t('请求过于频繁，请稍后重试。', 'Too many requests. Try again later.'),
        _ => t('图片处理失败，请稍后重试。', 'Image processing failed. Try again later.'),
      };
      throw NovelAiApiException('$reason (HTTP $code)', statusCode: code);
    }
    final removeBg =
        !upscale && options.director == DirectorTool.removeBackground;
    final id = upscale ? 'upscale' : 'director-${options.requestType}';
    final now = DateTime.now();
    try {
      final outputs = _toolImages(response.bodyBytes).toList();
      final results = <GeneratedImageResult>[];
      for (final (index, output) in outputs.indexed) {
        final png = output.bytes;
        // Upscaled PNG metadata may still describe the source resolution.
        final dimensions = StudioImageCodec.pngSize(png);
        if (dimensions == null) continue;
        final meta = PngMetadataParser.tryParse(png);
        final variant = removeBg
            ? _cutoutVariant(output.name, index, outputs.length)
            : '';
        results.add(
          GeneratedImageResult(
            bytes: png,
            seed: output.seed ?? meta?.seed ?? 0,
            createdAt: now,
            modelId: '$id$variant',
            width: dimensions.$1,
            height: dimensions.$2,
            prompt: prompt.isNotEmpty ? prompt : meta?.prompt ?? '',
            negativePrompt: meta?.negative ?? '',
          ),
        );
      }
      if (results.isEmpty) throw const FormatException();
      if (removeBg) {
        int priority(GeneratedImageResult image) => switch (image.modelId) {
          'director-bg-removal-blend' => 0,
          'director-bg-removal-generated' => 1,
          'director-bg-removal-masked' => 2,
          _ => 3,
        };
        results.sort((a, b) => priority(a).compareTo(priority(b)));
      }
      return results;
    } catch (_) {
      throw NovelAiApiException(
        t(
          '图片服务未返回可读取的 PNG。请先检查余额再重试。',
          'No readable PNG returned. Check your balance before retrying.',
        ),
        statusCode: code,
      );
    }
  }
}

typedef _ToolImage = ({Uint8List bytes, String name, int? seed});

Iterable<_ToolImage> _toolImages(Uint8List bytes) sync* {
  if (PngMetadataParser.isPng(bytes)) {
    yield (bytes: bytes, name: '', seed: null);
    return;
  }
  if (bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    final archive = ZipDecoder().decodeBytes(bytes);
    for (final file in archive) {
      if (!file.isFile || file.size < 33) continue;
      final png = file.content;
      if (StudioImageCodec.pngSize(png) != null) {
        yield (bytes: png, name: file.name, seed: null);
      }
    }
    return;
  }
  // The optional upscale JSON representation contains base64 image objects.
  final body = jsonDecode(utf8.decode(bytes));
  final images = body is Map ? body['images'] : body;
  if (images is! List) return;
  for (final item in images) {
    final image = item is Map ? item['image'] : item;
    if (image is! String) continue;
    final seed = item is Map ? item['seed'] : null;
    final png = base64Decode(image);
    if (StudioImageCodec.pngSize(png) != null) {
      yield (bytes: png, name: '', seed: seed is int ? seed : null);
    }
  }
}

String _cutoutVariant(String name, int index, int count) {
  final lower = name.toLowerCase();
  if (lower.contains('blend')) return '-blend';
  if (lower.contains('generated')) return '-generated';
  if (lower.contains('mask')) return '-masked';
  // The API's three numbered outputs are masked, generated and blended.
  if (count != 3) return '';
  final ordinal = RegExp(r'(?:^|/)image_([012])\.png$').firstMatch(lower);
  if (ordinal != null) index = int.parse(ordinal.group(1)!);
  return const ['-masked', '-generated', '-blend'][index];
}
