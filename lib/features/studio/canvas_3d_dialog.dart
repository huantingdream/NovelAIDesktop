import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/pose_model.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';

Future<Uint8List?> showCanvas3DDialog(
  BuildContext context, {
  required bool zh,
  required int width,
  required int height,
}) => showDialog<Uint8List>(
  context: context,
  builder: (_) => _ModelDialog(zh: zh, width: width, height: height),
);

/// Project weighted joint positions to the same aspect ratio for preview
/// and export. The overlay and selection markers are never baked in.
class ModelProjection {
  ModelProjection(this.model);
  final PoseModel model;
  final transform = PoseTransform();
  double perspective = .2;
  bool monochrome = false;

  List<Offset> render(Canvas canvas, Size size) {
    final joints = model.joints();
    final points = model.deformed(joints);
    final matrix = transform.matrix(model.center);
    final units = .87 * size.shortestSide;
    Vector3 project(Vector3 v) {
      final q = (matrix.transformed3(v) - model.center) / model.extent;
      final scale = units / (1 - perspective * q.z).clamp(.25, 4);
      return Vector3(
        size.width * .5 + q.x * scale,
        size.height * .5 - q.y * scale,
        q.z * units,
      );
    }

    final projected = points.map(project).toList();
    final order = <({int index, double depth})>[];
    for (final (i, f) in model.faces.indexed) {
      order.add((
        index: i,
        depth: projected[f.a].z + projected[f.b].z + projected[f.c].z,
      ));
    }
    order.sort((a, b) => a.depth.compareTo(b.depth));
    final xy = Float32List(order.length * 6);
    final colors = Int32List(order.length * 3);
    var cursor = 0;
    final sun = Vector3(-.43, -.65, .82)..normalize();
    for (final item in order) {
      final f = model.faces[item.index];
      final a = projected[f.a], b = projected[f.b], c = projected[f.c];
      final normal = (b - a).cross(c - a)..normalize();
      final dot = normal.dot(sun) * (normal.z < 0 ? -1 : 1);
      final brightness = .49 + .5 * dot.clamp(-.4, 1);
      final rgb = monochrome ? 0xe0e6ee : f.color;
      int channel(int shift) => (((rgb >> shift) & 255) * brightness).round();
      final color =
          0xff000000 | (channel(16) << 16) | (channel(8) << 8) | channel(0);
      for (final v in [a, b, c]) {
        xy[cursor * 2] = v.x;
        xy[cursor * 2 + 1] = v.y;
        colors[cursor++] = color;
      }
    }
    final mesh = ui.Vertices.raw(ui.VertexMode.triangles, xy, colors: colors);
    try {
      canvas.drawVertices(mesh, BlendMode.src, Paint()..color = Colors.white);
    } finally {
      mesh.dispose();
    }
    return List.generate(joints.length, (i) {
      final j = project(joints[i].transformed3(model.bones[i].anchor));
      return Offset(j.x, j.y);
    });
  }

  Future<Uint8List> export(int w, int h) async {
    if (w <= 0 || h <= 0 || w * h > 16777216) throw const FormatException();
    final recorder = ui.PictureRecorder();
    render(Canvas(recorder), Size(w.toDouble(), h.toDouble()));
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(w, h);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return Uint8List.sublistView(data!);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }
}

class _ModelDialog extends StatefulWidget {
  const _ModelDialog({
    required this.zh,
    required this.width,
    required this.height,
  });
  final bool zh;
  final int width, height;
  @override
  State<_ModelDialog> createState() => _ModelDialogState();
}

class _ModelDialogState extends State<_ModelDialog> {
  String t(String cn, String en) => widget.zh ? cn : en;
  TextStyle? _labelStyle(TextStyle? base) => base?.copyWith(
    fontFamily: !widget.zh
        ? StudioFonts.ui
        : DesktopPlatform.isMacOS || DesktopPlatform.isIOS
        ? 'PingFang SC'
        : DesktopPlatform.isWindows
        ? 'Microsoft YaHei UI'
        : 'Noto Sans CJK SC',
    fontFamilyFallback: StudioFonts.cjkFallback,
  );
  late ModelProjection view = ModelProjection(PoseModel.mannequin(widget.zh));
  int? bone;
  bool moving = false;
  String? error;
  bool busy = false;
  List<Offset> markers = [];
  PoseTransform get active => bone == null
      ? view.transform
      : view.model.pose.putIfAbsent(bone!, PoseTransform.new);

  Future<void> _import() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final file = await FileTransferService.pickBinaryFile(
        maxBytes: PoseModel.maxBytes,
        acceptedTypeGroups: const [
          XTypeGroup(
            label: '3D',
            extensions: ['glb', 'gltf', 'vrm', 'pmx', 'pmd', 'zip'],
            uniformTypeIdentifiers: ['public.data', 'public.zip-archive'],
            mimeTypes: [
              'model/gltf-binary',
              'model/gltf+json',
              'application/octet-stream',
              'application/zip',
            ],
          ),
        ],
      );
      if (file == null) return;
      final model = await compute(PoseModel.load, (
        name: file.name,
        bytes: file.bytes,
      ));
      if (!mounted) return;
      setState(() {
        view = ModelProjection(model);
        bone = null;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => error = t(
            '模型无效、资源缺失或超出 64 MiB / 20 万三角面上限。',
            'Invalid model, missing resources or over 64 MiB / 200k triangles.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _apply() async {
    setState(() => busy = true);
    try {
      final image = await view.export(widget.width, widget.height);
      if (mounted) Navigator.pop(context, image);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = t('无法生成投影，请缩小画布。', 'Reduce canvas size to render.');
        });
      }
    }
  }

  bool _mobileControls = false;

  Widget _preview() => ColoredBox(
    color: StudioPalette.of(context).canvasBg,
    child: Center(
      child: AspectRatio(
        aspectRatio: widget.width / widget.height,
        child: LayoutBuilder(
          builder: (_, box) {
            final width = box.biggest.shortestSide;
            return ClipRect(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (event) {
                  if (bone == null) return;
                  double best = MediaQuery.sizeOf(context).width < 680
                      ? 32
                      : 22;
                  for (final (i, pos) in markers.indexed) {
                    final d = (event.localPosition - pos).distance;
                    if (d < best) {
                      best = d;
                      setState(() => bone = i);
                    }
                  }
                },
                onPanUpdate: (event) => setState(() {
                  if (moving) {
                    final m = active.move;
                    m.x =
                        (m.x +
                                event.delta.dx *
                                    view.model.extent /
                                    (width * .87))
                            .clamp(-view.model.extent, view.model.extent);
                    m.y =
                        (m.y -
                                event.delta.dy *
                                    view.model.extent /
                                    (width * .87))
                            .clamp(-view.model.extent, view.model.extent);
                  } else {
                    final r = active.rotation;
                    r.y = (r.y + event.delta.dx * .012).clamp(
                      -math.pi,
                      math.pi,
                    );
                    r.x = (r.x + event.delta.dy * .012).clamp(
                      -math.pi,
                      math.pi,
                    );
                  }
                }),
                child: CustomPaint(
                  painter: _MeshPainter(
                    view,
                    bone,
                    (positions) => markers = positions,
                    StudioPalette.of(context).elevatedBg,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );

  Widget _controls() {
    final m = view.model;
    final tr = active;
    Widget slider(
      String name,
      double value,
      double lower,
      double upper,
      ValueChanged<double> update, {
      bool degrees = false,
    }) => StudioParamSlider(
      label: name,
      valueText: degrees
          ? '${(value * 180 / math.pi).round()}°'
          : value.toStringAsFixed(2),
      value: value,
      min: lower,
      max: upper,
      divisions: degrees ? 360 : 200,
      onChanged: (v) => setState(() => update(v)),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Text(
            m.name,
            style: Theme.of(context).textTheme.titleSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          OutlinedButton.icon(
            onPressed: _import,
            icon: const Icon(Icons.file_open_outlined, size: 15),
            label: Text(t('导入模型', 'Import model')),
          ),
          Text(
            t(
              '支持 GLB、glTF、VRM、PMD、PMX 和 ZIP。使用几何与材质底色，确认后生成透明投影图层。',
              'GLB, glTF, VRM, PMD, PMX and ZIP. Geometry and base colours are rendered to a transparent layer.',
            ),
            style: _labelStyle(Theme.of(context).textTheme.bodySmall),
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          StudioSegment<bool>(
            compact: true,
            selected: moving,
            onChanged: (v) => setState(() => moving = v),
            items: [
              (
                value: false,
                label: t('拖动旋转', 'Rotate'),
                icon: Icons.rotate_right,
              ),
              (value: true, label: t('拖动移动', 'Move'), icon: Icons.open_with),
            ],
          ),
          if (m.bones.isNotEmpty) ...[
            StudioSwitchRow(
              label: t('调整骨骼姿势', 'Pose joints'),
              value: bone != null,
              onChanged: (v) => setState(() => bone = v ? 0 : null),
            ),
            if (bone != null)
              DropdownButtonFormField<int>(
                key: ValueKey(bone),
                style: _labelStyle(Theme.of(context).textTheme.bodyMedium),
                initialValue: bone,
                isExpanded: true,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: t('当前骨骼', 'Joint'),
                  labelStyle: _labelStyle(
                    Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                items: [
                  for (final (i, b) in m.bones.indexed)
                    DropdownMenuItem(
                      value: i,
                      child: Text(
                        '${i + 1} · ${b.name}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (n) => setState(() => bone = n),
              ),
          ],
          if (moving)
            for (int i = 0; i < 3; i++)
              slider(
                '${t("移动", "Move")} ${"XYZ"[i]}',
                (tr.move[i] / m.extent).clamp(-1.0, 1.0),
                -1,
                1,
                (v) => tr.move[i] = v * m.extent,
              )
          else
            for (int i = 0; i < 3; i++)
              slider(
                '${t("旋转", "Rotate")} ${"XYZ"[i]}',
                tr.rotation[i],
                -math.pi,
                math.pi,
                (v) => tr.rotation[i] = v,
                degrees: true,
              ),
          slider(t('缩放', 'Scale'), tr.scale, .1, 3, (v) => tr.scale = v),
          slider(
            t('透视', 'Perspective'),
            view.perspective,
            0,
            .9,
            (v) => view.perspective = v,
          ),
          StudioSwitchRow(
            label: t('灰模', 'Clay rendering'),
            value: view.monochrome,
            onChanged: (v) => setState(() => view.monochrome = v),
          ),
          Wrap(
            children: [
              if (bone != null)
                TextButton(
                  onPressed: () => setState(() => m.pose.remove(bone)),
                  child: Text(t('复位骨骼', 'Reset joint')),
                ),
              TextButton(
                onPressed: () => setState(() {
                  m.pose.clear();
                  view = ModelProjection(m);
                  bone = null;
                }),
                child: Text(t('全部复位', 'Reset all')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final maxH = math.min(710.0, MediaQuery.sizeOf(context).height * 0.9);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      backgroundColor: palette.panelBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.hairline),
      ),
      child: SizedBox(
        width: 980,
        height: maxH,
        child: AbsorbPointer(
          absorbing: busy,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        t('3D 模型', '3D Model'),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    if (busy)
                      const SizedBox.square(
                        dimension: 17,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ],
                ),
              ),
              Container(height: 1, color: palette.hairline),
              Expanded(
                child: LayoutBuilder(
                  builder: (_, box) {
                    if (box.maxWidth < 680) {
                      return Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                            child: StudioSegment<bool>(
                              items: [
                                (
                                  value: false,
                                  label: t('预览与摆姿', 'Preview'),
                                  icon: Icons.view_in_ar_outlined,
                                ),
                                (
                                  value: true,
                                  label: t('参数设置', 'Controls'),
                                  icon: Icons.tune_rounded,
                                ),
                              ],
                              selected: _mobileControls,
                              onChanged: (v) =>
                                  setState(() => _mobileControls = v),
                            ),
                          ),
                          Expanded(
                            child: _mobileControls ? _controls() : _preview(),
                          ),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _preview()),
                        Container(width: 1, color: palette.hairline),
                        SizedBox(width: 275, child: _controls()),
                      ],
                    );
                  },
                ),
              ),
              Container(height: 1, color: palette.hairline),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(t('取消', 'Cancel')),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: _apply,
                      icon: const Icon(Icons.layers_outlined, size: 16),
                      label: Text(t('添加到图层', 'Add to Layers')),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MeshPainter extends CustomPainter {
  _MeshPainter(this.view, this.bone, this.markers, this.bg);
  final ModelProjection view;
  final int? bone;
  final ValueChanged<List<Offset>> markers;
  final Color bg;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final gridPaint = Paint()
      ..color = bg.computeLuminance() < 0.5
          ? const Color(0x14ffffff)
          : const Color(0x12000000)
      ..strokeWidth = 1;
    final step = 32.0;
    for (var x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final positions = view.render(canvas, size);
    markers(positions);
    if (bone == null) return;
    final pen = Paint()..strokeWidth = 1.5;
    for (final (i, pt) in positions.indexed) {
      final parent = view.model.bones[i].parent;
      if (parent >= 0) {
        canvas.drawLine(
          pt,
          positions[parent],
          pen..color = const Color(0xaa6285ff),
        );
      }
      canvas.drawCircle(pt, 3.5, pen..color = const Color(0xff84adff));
    }
    canvas.drawCircle(
      positions[bone!],
      6,
      pen..color = const Color(0xffffab52),
    );
  }

  @override
  bool shouldRepaint(_MeshPainter oldDelegate) => true;
}
