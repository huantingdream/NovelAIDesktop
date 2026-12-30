import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/story_models.dart';
import '../../core/models/studio_images.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/export_file.dart';
import '../../core/services/canvas_document.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/studio_image_codec.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';
import '../../shared/widgets/studio_image_picker.dart';
import 'canvas_3d_dialog.dart';

part 'canvas_controls.dart';
part 'canvas_options.dart';
part 'canvas_view.dart';

/// Returns true only after placing a flattened local PNG in Image2Image.
Future<bool> showCanvasEditor(
  BuildContext context,
  AppController controller, {
  Uint8List? bytes,
}) async {
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) =>
            CanvasEditorDialog(controller: controller, bytes: bytes),
      ) ??
      false;
}

class CanvasEditorDialog extends StatefulWidget {
  const CanvasEditorDialog({super.key, required this.controller, this.bytes});
  final AppController controller;
  final Uint8List? bytes;

  @override
  State<CanvasEditorDialog> createState() => _CanvasEditorState();
}

class _CanvasEditorState extends State<CanvasEditorDialog> {
  AppController get c => widget.controller;
  bool get zh => c.strings.zh;
  String t(String cn, String en) => zh ? cn : en;
  late CanvasDocument doc;
  bool ready = false, busy = false, showPanel = false;
  String? message;
  CanvasTool tool = CanvasTool.draw;
  BrushTip tip = BrushTip.round;
  double diameter = 28, intensity = 1, tolerance = 12;
  bool pressure = true;
  Color color = const Color(0xff2d3052);
  CanvasStroke? stroke;
  Path? selection;
  CanvasTransform? transform;
  Offset? cloneSource;
  Offset? cursor;
  double zoom = 1;
  Offset pan = Offset.zero;
  Size viewport = Size.zero;
  final pointers = <int, Offset>{};
  Offset? start;
  Offset? last;
  Offset origin = Offset.zero;
  Offset transformStart = Offset.zero;
  bool moving = false, pinch = false;
  double pinchDistance = 1, initialZoom = 1;
  double? layerOpacity;
  bool resizeHandle = false;
  bool pickOnce = false;
  double initialX = 1, initialY = 1;
  final focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final opened = await CanvasDocument.open(
        width: c.config.width,
        height: c.config.height,
        bytes: widget.bytes,
        name: widget.bytes == null
            ? t('背景', 'Background')
            : t('原图', 'Original'),
      );
      if (!mounted) {
        opened.dispose();
        return;
      }
      doc = opened;
      setState(() => ready = true);
    } catch (_) {
      refresh(
        () => message = t(
          '无法打开画布，请检查图片尺寸和格式。',
          'Cannot open the canvas. Check the image size and format.',
        ),
      );
    }
  }

  @override
  void dispose() {
    if (ready) doc.dispose();
    focus.dispose();
    super.dispose();
  }

  void refresh([VoidCallback? change]) {
    if (mounted) setState(change ?? () {});
  }

  Future<void> run(Future<void> Function() op) async {
    if (busy || !ready) return;
    refresh(() {
      busy = true;
      message = null;
    });
    try {
      await op();
    } catch (_) {
      message = t(
        '操作失败，请检查图片、画布尺寸或存储空间。',
        'Could not complete this action. Check the image, canvas size and free space.',
      );
    } finally {
      refresh(() => busy = false);
    }
  }

  Future<void> close() async {
    if (busy) return;
    if (ready && (doc.canUndo || transform?.changed == true)) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(t('放弃本次画布编辑？', 'Discard canvas edits?')),
          content: Text(
            t(
              '关闭后将丢失本次图层。可先导出合并后的 PNG。',
              'Closing loses these layers. You can export a merged PNG first.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('继续编辑', 'Keep editing')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('放弃编辑', 'Discard edits')),
            ),
          ],
        ),
      );
      if (discard != true) return;
    }
    if (mounted) Navigator.pop(context, false);
  }

  void clearSelection() {
    transform = null;
    selection = null;
    cloneSource = null;
    stroke = null;
    if (tool == CanvasTool.transform) tool = CanvasTool.select;
  }

  void mutate(VoidCallback action, {bool reset = false}) {
    if (!ready || busy || pointers.isNotEmpty) return;
    if (transform?.changed == true) {
      refresh(
        () => message = t('请先应用或取消变形。', 'Apply or cancel the transform first.'),
      );
      return;
    }
    refresh(() {
      message = null;
      if (reset) clearSelection();
      action();
    });
  }

  void choose(CanvasTool next) => mutate(() {
    showPanel = false;
    tool = next;
    transform = next == CanvasTool.transform
        ? CanvasTransform(selection ?? (Path()..addRect(doc.bounds)))
        : null;
  });
  void history(bool redo) {
    if (!ready || busy || pointers.isNotEmpty) return;
    final size = doc.bounds.size;
    refresh(() {
      final cancel = transform?.changed == true;
      clearSelection();
      if (!cancel) {
        if (redo) {
          doc.redo();
        } else {
          doc.undo();
        }
      }
      if (size != doc.bounds.size) resetView();
      message = null;
    });
  }

  Future<void> commitTransform() async {
    final tx = transform;
    if (tx == null) return;
    if (tx.changed) await doc.commit(tx.draw);
    clearSelection();
  }

  Future<void> useForGeneration() => run(() async {
    await commitTransform();
    final png = await doc.png();
    if (!mounted) return;
    if (png.length > StudioImageCodec.maxBytes) {
      message = t(
        '底图超过 32 MB，请缩小画布。',
        'The base image exceeds 32 MB. Reduce the canvas size.',
      );
      return;
    }
    final settings =
        c.config.img2img ??
        const Img2ImgSettings(strength: .7, noise: 0, colorCorrect: true);
    final base = StudioImage(
      bytes: png,
      name: t('画布.png', 'Canvas.png'),
      purpose: ImagePurpose.base,
      strength: settings.strength ?? .7,
      noise: settings.noise ?? 0,
      colorCorrect: settings.colorCorrect ?? true,
    );
    c.updateConfig(c.config.copyWith(img2img: settings));
    c.updateStudioImages(c.studioImages.add(base));
    c.setStudioMode(StudioWorkspaceMode.image);
    c.selectDestination(AppDestination.studio);
    c.openStudioInspector(StudioInspectorTab.parameters);
    Navigator.pop(context, true);
  });

  Future<void> export() => run(() async {
    await commitTransform();
    final name = 'canvas_${DateTime.now().millisecondsSinceEpoch}.png';
    final bytes = await doc.png();
    if (DesktopPlatform.isMobile) {
      final root = DesktopPlatform.isIOS
          ? await getApplicationDocumentsDirectory()
          : await getApplicationSupportDirectory();
      final dir = await Directory(p.join(root.path, 'Books'))
          .create(recursive: true);
      final file = await ExportFile.create(p.join(dir.path, name), bytes);
      var shared = false;
      try {
        shared =
            await const MethodChannel('novelai_desktop/window')
                .invokeMethod<bool>('shareBook', p.basename(file.path)) ??
            false;
      } catch (_) {}
      message = shared
          ? t('已打开系统分享面板', 'Opened share sheet')
          : t('已导出 ${file.path}', 'Saved ${file.path}');
      return;
    }
    final location = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: const [FileTransferService.pngTypeGroup],
    );
    if (location == null) return;
    await ExportFile.selected(location.path, bytes);
    message = t('已导出 ${location.path}', 'Saved ${location.path}');
  });

  void importLayer(bool from3d) {
    if (!doc.canAdd || busy) return;
    if (transform?.changed == true) {
      refresh(
        () => message = t('请先应用或取消变形。', 'Apply or cancel the transform first.'),
      );
      return;
    }
    run(() async {
      Uint8List? image;
      if (from3d) {
        image = await showCanvas3DDialog(
          context,
          zh: zh,
          width: doc.width,
          height: doc.height,
        );
      } else {
        final file = await FileTransferService.pickBinaryFile(
          acceptedTypeGroups: const [studioImageTypeGroup],
          maxBytes: StudioImageCodec.maxBytes,
        );
        if (file == null) return;
        image = await StudioImageCodec.importImage(file.bytes);
      }
      if (image == null || !mounted) return;
      await doc.importLayer(
        image,
        from3d ? t('3D 投影', '3D projection') : t('导入图片', 'Imported image'),
      );
      clearSelection();
      showPanel = false;
    });
  }

  Map<ShortcutActivator, VoidCallback> get bindings {
    final mac = DesktopPlatform.isMacOS;
    return {
      for (final entry in _toolKeys.entries)
        SingleActivator(entry.value): () => choose(entry.key),
      SingleActivator(LogicalKeyboardKey.keyZ, meta: mac, control: !mac): () =>
          history(false),
      SingleActivator(
        LogicalKeyboardKey.keyZ,
        meta: mac,
        control: !mac,
        shift: true,
      ): () =>
          history(true),
      if (!mac)
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): () =>
            history(true),
      const SingleActivator(LogicalKeyboardKey.bracketLeft): () =>
          mutate(() => diameter = math.max(1, diameter - 4)),
      const SingleActivator(LogicalKeyboardKey.bracketRight): () =>
          mutate(() => diameter = math.min(384, diameter + 4)),
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (transform != null || selection != null) {
          refresh(clearSelection);
        } else {
          close();
        }
      },
      const SingleActivator(LogicalKeyboardKey.enter): () {
        if (transform != null) run(commitTransform);
      },
    };
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) close();
    },
    child: CallbackShortcuts(
      bindings: bindings,
      child: Focus(
        focusNode: focus,
        autofocus: true,
        child: Dialog(
          backgroundColor: StudioPalette.of(context).panelBg,
          clipBehavior: Clip.antiAlias,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 12,
          ),
          child: SizedBox(
            width: 1260,
            height: 840,
            child: ready
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      AbsorbPointer(
                        absorbing: busy,
                        child: LayoutBuilder(
                          builder: (context, box) => workspace(box),
                        ),
                      ),
                      if (busy)
                        const Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: LinearProgressIndicator(minHeight: 2),
                        ),
                      if (message != null)
                        Positioned(
                          left: 8,
                          right: 8,
                          bottom: 44,
                          child: Material(
                            color: Theme.of(context).colorScheme.inverseSurface,
                            borderRadius: BorderRadius.circular(8),
                            child: Row(
                              children: [
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    message!,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onInverseSurface,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: t('关闭提示', 'Dismiss'),
                                  onPressed: () =>
                                      refresh(() => message = null),
                                  icon: Icon(
                                    Icons.close_rounded,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onInverseSurface,
                                    size: 16,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  )
                : Center(
                    child: message == null
                        ? const CircularProgressIndicator()
                        : TextButton(onPressed: close, child: Text(message!)),
                  ),
          ),
        ),
      ),
    ),
  );
}
