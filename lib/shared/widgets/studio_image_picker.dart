import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/story_models.dart';
import '../../core/models/studio_images.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/image_clipboard.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/studio_image_codec.dart';
import '../../core/services/vibe_files.dart';
import '../../core/theme/app_theme.dart';
import 'studio_controls.dart';

const studioImageTypeGroup = XTypeGroup(
  label: 'PNG / JPEG / WebP',
  extensions: ['png', 'jpg', 'jpeg', 'webp'],
  mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
  uniformTypeIdentifiers: ['public.png', 'public.jpeg', 'org.webmproject.webp'],
);
const _vibes = XTypeGroup(
  label: 'NovelAI Vibe',
  extensions: ['naiv4vibe', 'naiv4vibebundle'],
  mimeTypes: ['application/json', 'application/octet-stream'],
  uniformTypeIdentifiers: ['public.data'],
);

extension ImagePurposeUi on ImagePurpose {
  String title(bool zh) => switch (this) {
    ImagePurpose.base => zh ? '图生图底图' : 'Base image',
    ImagePurpose.precise => zh ? '精准参考' : 'Precise Reference',
    ImagePurpose.vibe => zh ? '风格迁移' : 'Vibe Transfer',
  };

  IconData get icon => switch (this) {
    ImagePurpose.base => Icons.add_photo_alternate_outlined,
    ImagePurpose.precise => Icons.person_search_outlined,
    ImagePurpose.vibe => Icons.palette_outlined,
  };

  bool supported(NaiModel model) => switch (this) {
    ImagePurpose.base => true,
    ImagePurpose.precise => StudioImages.allowsPrecise(model),
    ImagePurpose.vibe => !model.isV5,
  };
}

Future<void> addStudioImage(
  BuildContext context,
  AppController controller,
  ImagePurpose purpose, {
  Future<Uint8List?> Function()? readBytes,
}) async {
  final s = controller.strings;
  final model = controller.config.model;
  final endpoint = controller.imageBaseUrl;
  try {
    final additions = <StudioImage>[];
    Future<void> add(Uint8List? source, String name) async {
      if (source == null || !context.mounted) throw const FormatException();
      final bytes = await StudioImageCodec.importImage(source);
      additions.add(
        StudioImage(
          bytes: bytes,
          name: name,
          purpose: purpose,
          strength: switch (purpose) {
            ImagePurpose.base => .7,
            ImagePurpose.precise => 1.0,
            ImagePurpose.vibe => .6,
          },
          information: model == NaiModel.v45Full ? .7 : 1,
        ),
      );
    }

    if (readBytes != null) {
      await add(await readBytes(), s.t('所选图片', 'Selected image'));
    } else {
      await FileTransferService.withPickedFiles(
        acceptedTypeGroups: const [studioImageTypeGroup],
        maxFiles: purpose == ImagePurpose.base ? 1 : 16,
        maxBytes: StudioImageCodec.maxBytes,
        read: (files) async {
          for (final file in files) {
            if (!context.mounted) return;
            await add(
              await file.readAsBytes(),
              FileTransferService.resolveDisplayName(file),
            );
          }
        },
      );
    }
    if (additions.isEmpty ||
        !context.mounted ||
        controller.imageBaseUrl != endpoint) {
      return;
    }
    var images = controller.studioImages;
    for (final item in additions) {
      images = images.add(item);
    }
    if (purpose == ImagePurpose.base && controller.config.img2img == null) {
      final added = additions.single;
      controller.updateConfig(
        controller.config.copyWith(
          img2img: Img2ImgSettings(
            strength: added.strength,
            noise: added.noise,
            colorCorrect: added.colorCorrect,
          ),
        ),
      );
    }
    if (purpose == ImagePurpose.vibe && model.isV4Family && !model.isV5) {
      for (final item in additions) {
        await controller.vibeCache.read(item, model, endpoint);
      }
      if (!context.mounted || controller.imageBaseUrl != endpoint) return;
    }
    controller.updateStudioImages(images);
    final feedbackMessage = s.t(
      '已添加${purpose.title(true)}，可在生图参数中调整',
      'Added ${purpose.title(false)}. Adjust in Parameters.',
    );
    if (readBytes != null) {
      controller.setStudioMode(StudioWorkspaceMode.image);
      controller.selectDestination(AppDestination.studio);
      controller.openStudioInspector(StudioInspectorTab.parameters);
      final route = ModalRoute.of(context);
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (route is PopupRoute && route.isCurrent) {
        Navigator.of(context).pop();
        messenger
          ?..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text(feedbackMessage),
              duration: const Duration(milliseconds: 2200),
              persist: false,
            ),
          );
        return;
      }
    }
    showStudioFeedback(context, feedbackMessage);
  } catch (_) {
    if (context.mounted) {
      final limit = purpose == ImagePurpose.base ? 1 : 16;
      showStudioFeedback(
        context,
        DesktopPlatform.isAndroid
            ? s.t(
                '请选择 PNG、JPEG 或 WebP。一次最多 $limit 张，单张不超过 32 MiB，合计不超过 96 MiB。',
                'Choose up to $limit PNG, JPEG or WebP file(s), 32 MiB each and 96 MiB total.',
              )
            : s.t(
                '无法载入图片。请选择 PNG、JPEG 或 WebP，单张不超过 32 MB，一次最多 $limit 张。',
                'Choose up to $limit PNG, JPEG or WebP file(s), each up to 32 MB.',
              ),
      );
    }
  }
}

Future<void> chooseStudioImageUse(
  BuildContext context,
  AppController controller,
  Future<Uint8List?> Function() readBytes,
) async {
  final s = controller.strings;
  final purpose = await showDialog<ImagePurpose>(
    context: context,
    builder: (ctx) {
      final palette = StudioPalette.of(ctx);
      final primary = Theme.of(ctx).colorScheme.primary;
      return Dialog(
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: palette.panelBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: palette.hairline),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.t('用于生图', 'Use for Generation'),
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                for (final use in ImagePurpose.values) ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => Navigator.pop(ctx, use),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: palette.elevatedBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: palette.hairline),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: palette.accentSoft,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(use.icon, size: 18, color: primary),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  use.title(s.zh),
                                  style: Theme.of(ctx).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  switch (use) {
                                    ImagePurpose.base =>
                                      controller.studioImages.base != null
                                          ? s.t(
                                              '替换当前底图',
                                              'Replace current base image',
                                            )
                                          : s.t(
                                              '保留构图，调整画面细节',
                                              'Keep composition and vary details',
                                            ),
                                    ImagePurpose.precise => s.t(
                                      'V4.5 / V5 · 每张参考图另计 5 Anlas',
                                      'V4.5 / V5 · 5 Anlas per reference',
                                    ),
                                    ImagePurpose.vibe => s.t(
                                      'V3–V4.5 · 首次编码 2 Anlas',
                                      'V3–V4.5 · 2 Anlas per new encoding',
                                    ),
                                  },
                                  style: Theme.of(ctx).textTheme.labelSmall
                                      ?.copyWith(color: palette.mutedText),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: palette.mutedText,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(s.t('取消', 'Cancel')),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
  if (purpose != null && context.mounted) {
    await addStudioImage(context, controller, purpose, readBytes: readBytes);
  }
}

/// Reads one or more images from the OS clipboard and lets the user import
/// NovelAI PNG parameters (when present on a single PNG) or attach them as
/// base / reference / vibe images.
Future<void> pasteStudioImagesFromClipboard(
  BuildContext context,
  AppController controller,
) async {
  final s = controller.strings;
  final pasted = await ImageClipboard.readImages();
  if (!context.mounted) return;
  if (pasted.isEmpty) {
    showStudioFeedback(
      context,
      s.t('剪贴板中没有可用图片', 'No image found in clipboard'),
    );
    return;
  }

  final meta = pasted.length == 1
      ? PngMetadataParser.tryParse(pasted.first)
      : null;
  final hasMeta =
      meta != null &&
      (meta.prompt.trim().isNotEmpty ||
          meta.negative.trim().isNotEmpty ||
          meta.seed != null ||
          meta.steps != null);
  final model = controller.config.model;
  final purposes = [
    for (final use in ImagePurpose.values)
      if (use.supported(model) &&
          (pasted.length == 1 || use != ImagePurpose.base))
        use,
  ];
  if (purposes.isEmpty && !hasMeta) {
    showStudioFeedback(
      context,
      s.t(
        '当前模型仅支持单张底图，请复制单张图片后重试',
        'Current model supports a single base image only',
      ),
    );
    return;
  }

  final choice = await showDialog<String>(
    context: context,
    builder: (ctx) {
      final palette = StudioPalette.of(ctx);
      final primary = Theme.of(ctx).colorScheme.primary;
      return Dialog(
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: palette.panelBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: palette.hairline),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        pasted.length == 1
                            ? s.t('从剪贴板导入图片', 'Import Clipboard Image')
                            : s.t(
                                '从剪贴板导入 ${pasted.length} 张图片',
                                'Import ${pasted.length} Clipboard Images',
                              ),
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (hasMeta) ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => Navigator.pop(ctx, 'metadata'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: palette.accentSoft,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: primary.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              Icons.tune_rounded,
                              size: 18,
                              color: primary,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.t(
                                    '导入 NovelAI 生图参数',
                                    'Import NovelAI Parameters',
                                  ),
                                  style: Theme.of(ctx).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  s.t(
                                    '检测到 PNG 内嵌元数据，自动填充提示词与设置',
                                    'Detected embedded PNG metadata; load prompts & settings',
                                  ),
                                  style: Theme.of(ctx).textTheme.labelSmall
                                      ?.copyWith(color: palette.mutedText),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: primary,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                for (final use in purposes) ...[
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => Navigator.pop(ctx, use.name),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: palette.elevatedBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: palette.hairline),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: palette.accentSoft,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(use.icon, size: 18, color: primary),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              use.title(s.zh),
                              style: Theme.of(ctx).textTheme.titleSmall,
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: palette.mutedText,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(s.t('取消', 'Cancel')),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'metadata' && hasMeta) {
    controller.importMetadataToStudio(meta);
    showStudioFeedback(
      context,
      s.t('已从剪贴板 PNG 导入生图参数', 'Imported parameters from clipboard PNG'),
    );
    return;
  }
  final purpose = ImagePurpose.values
      .where((u) => u.name == choice)
      .firstOrNull;
  if (purpose == null) return;
  final endpoint = controller.imageBaseUrl;
  try {
    final additions = <StudioImage>[];
    for (var i = 0; i < pasted.length; i++) {
      final bytes = await StudioImageCodec.importImage(pasted[i]);
      additions.add(
        StudioImage(
          bytes: bytes,
          name: pasted.length == 1
              ? s.t('剪贴板图片', 'Clipboard image')
              : s.t('剪贴板图片 ${i + 1}', 'Clipboard image ${i + 1}'),
          purpose: purpose,
          strength: switch (purpose) {
            ImagePurpose.base => .7,
            ImagePurpose.precise => 1.0,
            ImagePurpose.vibe => .6,
          },
          information: model == NaiModel.v45Full ? .7 : 1,
        ),
      );
      if (purpose == ImagePurpose.base) break;
    }
    if (additions.isEmpty ||
        !context.mounted ||
        controller.imageBaseUrl != endpoint) {
      return;
    }
    var images = controller.studioImages;
    for (final item in additions) {
      images = images.add(item);
    }
    if (purpose == ImagePurpose.base && controller.config.img2img == null) {
      final added = additions.single;
      controller.updateConfig(
        controller.config.copyWith(
          img2img: Img2ImgSettings(
            strength: added.strength,
            noise: added.noise,
            colorCorrect: added.colorCorrect,
          ),
        ),
      );
    }
    if (purpose == ImagePurpose.vibe && model.isV4Family && !model.isV5) {
      for (final item in additions) {
        await controller.vibeCache.read(item, model, endpoint);
      }
      if (!context.mounted || controller.imageBaseUrl != endpoint) return;
    }
    controller.updateStudioImages(images);
    showStudioFeedback(
      context,
      s.t(
        '已从剪贴板添加 ${additions.length} 张${purpose.title(true)}',
        'Added ${additions.length} ${purpose.title(false)} from clipboard',
      ),
    );
  } catch (_) {
    if (context.mounted) {
      showStudioFeedback(
        context,
        s.t('剪贴板图片格式不受支持或超出大小限制', 'Clipboard image is invalid or too large'),
      );
    }
  }
}

Future<void> importVibes(
  BuildContext context,
  AppController c, {
  Uint8List? bytes,
}) async {
  final s = c.strings;
  try {
    final data =
        bytes ??
        (await FileTransferService.pickBinaryFile(
          acceptedTypeGroups: const [_vibes, FileTransferService.pngTypeGroup],
          maxBytes: 64 * 1024 * 1024,
        ))?.bytes;
    if (data == null || !context.mounted) return;
    final model = c.config.model;
    final vibes = VibeFiles.read(data, model);
    if (vibes.isEmpty) throw const FormatException();
    var current = c.studioImages;
    if (current.items.any((e) => e.purpose == ImagePurpose.vibe)) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.t('导入风格编码', 'Import vibes')),
          content: Text(
            s.t(
              '已读取 ${vibes.length} 个风格编码。',
              'Loaded ${vibes.length} encoded vibes.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.t('取消', 'Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('替换', 'Replace')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('追加', 'Append')),
            ),
          ],
        ),
      );
      if (!context.mounted || replace == null) return;
      if (replace) {
        current = current.withItems(
          current.items.where((e) => e.purpose != ImagePurpose.vibe),
        );
      }
    }
    c.updateStudioImages(current.withItems([...current.items, ...vibes]));
    showStudioFeedback(
      context,
      s.t(
        '已导入 ${vibes.length} 个风格编码',
        'Imported ${vibes.length} encoded vibes',
      ),
    );
  } catch (_) {
    if (context.mounted) {
      showStudioFeedback(
        context,
        s.t(
          '未找到与当前模型匹配的风格编码，请检查文件或切换模型。',
          'No compatible vibes. Check the file and selected model.',
        ),
      );
    }
  }
}

Future<void> exportVibes(BuildContext context, AppController c) async {
  final s = c.strings;
  final model = c.config.model;
  final endpoint = c.imageBaseUrl;
  final encoded = <StudioImage>[];
  try {
    for (final item in c.studioImages.vibes) {
      final bytes = await c.vibeCache.read(item, model, endpoint);
      if (bytes == null) {
        if (context.mounted) {
          showStudioFeedback(
            context,
            s.t(
              '还有未编码的风格图，生成后可导出。',
              'Generate with these vibes before exporting.',
            ),
          );
        }
        return;
      }
      encoded.add(
        StudioImage(
          bytes: bytes,
          encodedFor: model,
          name: item.name,
          purpose: ImagePurpose.vibe,
          strength: item.strength,
          information: item.information,
        ),
      );
    }
    if (!context.mounted || encoded.isEmpty) return;
    final extension = encoded.length == 1 ? 'naiv4vibe' : 'naiv4vibeBundle';
    final content = VibeFiles.write(encoded, model);
    final saved = await FileTransferService.saveTextFile(
      suggestedName: 'vibes.$extension',
      acceptedTypeGroups: [
        XTypeGroup(
          label: 'NovelAI Vibe',
          extensions: [extension],
          mimeTypes: const ['application/json'],
          uniformTypeIdentifiers: const ['public.data'],
        ),
      ],
      content: content,
      fallbackRootDir: c.effectiveSaveRootDir,
    );
    if (context.mounted && saved != null) {
      if (saved.savedToAppStorage) {
        await showSavedExportSheet(
          context,
          title: s.t('风格编码已导出', 'Vibes exported'),
          savedPath: saved.path,
          content: content,
          shareSubject: 'vibes.$extension',
          zh: s.zh,
        );
        return;
      }
      showStudioFeedback(
        context,
        s.t('已导出到 ${saved.path}', 'Saved to ${saved.path}'),
      );
    }
  } catch (_) {
    if (context.mounted) {
      showStudioFeedback(
        context,
        s.t('无法导出风格编码', 'Could not save the encoded vibes'),
      );
    }
  }
}
