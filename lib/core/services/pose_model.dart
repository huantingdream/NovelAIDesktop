import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:vector_math/vector_math_64.dart'
    show Matrix4, Vector3, Quaternion;

part 'model_gltf.dart';
part 'model_mmd.dart';

class PoseBone {
  PoseBone(this.name, this.anchor, this.parent);
  final String name;
  final Vector3 anchor;
  final int parent;
}

typedef SkinWeight = ({int joint, double weight});
typedef MeshTriangle = ({int a, int b, int c, int color});

class PoseTransform {
  final rotation = Vector3.zero();
  final move = Vector3.zero();
  double scale = 1;
  Matrix4 matrix(Vector3 origin) => Matrix4.identity()
    ..translateByVector3(origin + move)
    ..rotateZ(rotation.z)
    ..rotateY(rotation.y)
    ..rotateX(rotation.x)
    ..scaleByDouble(scale, scale, scale, 1)
    ..translateByVector3(-origin);
}

class PoseModel {
  static const maxBytes = 64 * 1024 * 1024;
  static const maxVertices = 250000;
  static const maxFaces = 200000;
  final vertices = <Vector3>[];
  final skin = <List<SkinWeight>>[];
  final bones = <PoseBone>[];
  final faces = <MeshTriangle>[];
  final pose = <int, PoseTransform>{};
  late final Vector3 center;
  late final double extent;
  String name = '';
  int _vertex(Vector3 v, [List<SkinWeight> weights = const []]) {
    if (vertices.length >= maxVertices ||
        !v.x.isFinite ||
        !v.y.isFinite ||
        !v.z.isFinite) {
      throw const FormatException();
    }
    vertices.add(v);
    skin.add(weights);
    return vertices.length - 1;
  }

  void _face(int a, int b, int c, int color) {
    if (faces.length >= maxFaces ||
        [a, b, c].any((i) => i < 0 || i >= vertices.length)) {
      throw const FormatException();
    }
    faces.add((a: a, b: b, c: c, color: color));
  }

  PoseModel _finish() {
    if (vertices.isEmpty || faces.isEmpty || bones.length > 4096) {
      throw const FormatException();
    }
    final low = vertices.first.clone();
    final high = low.clone();
    for (final v in vertices) {
      Vector3.min(low, v, low);
      Vector3.max(high, v, high);
    }
    center = (low + high) * .5;
    extent = math.max(high.x - low.x, math.max(high.y - low.y, high.z - low.z));
    if (!extent.isFinite || extent < 1e-8) throw const FormatException();
    joints();
    return this;
  }

  List<Matrix4> joints() {
    final result = List<Matrix4?>.filled(bones.length, null);
    Matrix4 world(int i, int depth) {
      if (i < 0 || i >= bones.length || depth > 200) {
        throw const FormatException();
      }
      final cached = result[i];
      if (cached != null) return cached;
      final b = bones[i];
      final m = pose[i]?.matrix(b.anchor) ?? Matrix4.identity();
      return result[i] = b.parent < 0
          ? m
          : world(b.parent, depth + 1).multiplied(m);
    }

    return List.generate(bones.length, (i) => world(i, 0));
  }

  List<Vector3> deformed(List<Matrix4> jointMatrices) {
    if (pose.isEmpty || bones.isEmpty) return vertices;
    return List.generate(vertices.length, (index) {
      final v = vertices[index];
      final deformed = Vector3.zero();
      double total = 0;
      for (final w in skin[index]) {
        if (w.joint < 0 ||
            w.joint >= jointMatrices.length ||
            w.weight <= 0 ||
            !w.weight.isFinite) {
          continue;
        }
        deformed.addScaled(jointMatrices[w.joint].transformed3(v), w.weight);
        total += w.weight;
      }
      return total > 0 ? (deformed..scale(1 / total)) : v;
    });
  }

  static PoseModel load(({String name, Uint8List bytes}) input) {
    if (input.bytes.isEmpty || input.bytes.length > maxBytes) {
      throw const FormatException();
    }
    final model = PoseModel();
    var name = input.name;
    final files = <String, Uint8List>{};
    if (name.toLowerCase().endsWith('.zip')) {
      final stream = InputMemoryStream(input.bytes);
      var count = 0;
      var total = 0;
      for (final entry in ZipDirectory().headers(stream, verify: true)) {
        count++;
        if (count > 512) throw const FormatException();
        final rawName = entry.filename;
        if (rawName.endsWith('/') ||
            (entry.externalFileAttributes >> 16) & 0xf000 == 0xa000 ||
            entry.generalPurposeBitFlag & 1 != 0 ||
            !const {0, 8}.contains(entry.compressionMethod)) {
          continue;
        }
        final key = p.posix.normalize(rawName.replaceAll(r'\', '/'));
        if (key.startsWith('../') || p.posix.isAbsolute(key)) {
          throw const FormatException();
        }
        if (entry.uncompressedSize < 0 ||
            entry.uncompressedSize > maxBytes - total ||
            entry.compressedSize < 0 ||
            entry.compressedSize > input.bytes.length) {
          throw const FormatException();
        }
        total += entry.uncompressedSize;
        if (!RegExp(
          r'\.(gltf|glb|vrm|pmx|pmd|bin)$',
          caseSensitive: false,
        ).hasMatch(key)) {
          continue;
        }
        final file = entry.file!;
        if (file.flags & 1 != 0 ||
            file.uncompressedSize != entry.uncompressedSize ||
            !const {
              CompressionType.none,
              CompressionType.deflate,
            }.contains(file.compressionMethod)) {
          throw const FormatException();
        }
        file.verify = true;
        file.throwOnError = true;
        files[key] = file.getStream().toUint8List();
      }
      name = files.keys.firstWhere(
        (n) => !n.toLowerCase().endsWith('.bin'),
        orElse: () => throw const FormatException(),
      );
    } else {
      files[name] = input.bytes;
    }
    model.name = p.posix.basename(name);
    final ext = p.posix.extension(name).toLowerCase();
    if (ext == '.pmd' || ext == '.pmx') {
      _MmdReader(files[name]!, model).read(ext == '.pmx');
    } else {
      _GltfReader(model, files, name).read();
    }
    return model._finish();
  }

  /// A small articulated mannequin built from ellipsoids. Each limb is
  /// bound to its own pivot and inherits the transform of its parent.
  static PoseModel mannequin(bool zh) {
    final m = PoseModel()..name = zh ? '人偶' : 'Mannequin';
    int joint(String cn, String en, int parent, double x, double y, double z) {
      m.bones.add(PoseBone(zh ? cn : en, Vector3(x, y, z), parent));
      return m.bones.length - 1;
    }

    void solid(
      int id,
      Vector3 c,
      Vector3 r, {
      int color = 0xe1c2a2,
      double angle = 0,
    }) {
      const slices = 20;
      const bands = 14;
      final start = m.vertices.length;
      for (int ring = 0; ring <= bands; ring++) {
        final a = math.pi * ring / bands;
        for (int i = 0; i < slices; i++) {
          final b = 2 * math.pi * i / slices;
          final x = math.sin(a) * math.cos(b) * r.x;
          final y = math.cos(a) * r.y;
          m._vertex(
            c +
                Vector3(
                  x * math.cos(angle) - y * math.sin(angle),
                  x * math.sin(angle) + y * math.cos(angle),
                  math.sin(a) * math.sin(b) * r.z,
                ),
            [(joint: id, weight: 1.0)],
          );
        }
        if (ring > 0) {
          for (int i = 0; i < slices; i++) {
            final j = start + (ring - 1) * slices + i;
            final k = start + (ring - 1) * slices + (i + 1) % slices;
            m._face(j, k, j + slices, color);
            m._face(k, k + slices, j + slices, color);
          }
        }
      }
    }

    const pin = 0xa98468;
    final hips = joint('骨盆', 'Pelvis', -1, 0, 0, 0);
    final chest = joint('躯干', 'Chest', hips, 0, .1, 0);
    final head = joint('头', 'Head', chest, 0, .59, 0);
    solid(hips, Vector3(0, .01, 0), Vector3(.187, .155, .123));
    solid(chest, Vector3(0, .195, 0), Vector3(.132, .16, .1), color: pin);
    solid(chest, Vector3(0, .37, 0), Vector3(.215, .207, .128));
    solid(head, Vector3(0, .585, 0), Vector3(.067, .10, .065), color: pin);
    solid(head, Vector3(0, .742, 0), Vector3(.109, .138, .124));
    solid(head, Vector3(0, .704, .116), Vector3(.018, .036, .025));
    for (final s in [-1.0, 1.0]) {
      final side = s < 0 ? '右' : '左';
      final en = s < 0 ? 'Right' : 'Left';
      final arm = joint('$side肩', '$en shoulder', chest, s * .23, .476, 0);
      final elbow = joint('$side肘', '$en elbow', arm, s * .36, .175, 0);
      final wrist = joint('$side手', '$en hand', elbow, s * .47, -.075, .02);
      solid(arm, Vector3(s * .23, .476, 0), Vector3.all(.077), color: pin);
      solid(
        arm,
        Vector3(s * .295, .323, 0),
        Vector3(.063, .161, .063),
        angle: s * .406,
      );
      solid(elbow, Vector3(s * .36, .175, 0), Vector3.all(.053), color: pin);
      solid(
        elbow,
        Vector3(s * .415, .05, .01),
        Vector3(.051, .139, .05),
        angle: s * .41,
      );
      solid(wrist, Vector3(s * .47, -.075, .02), Vector3.all(.038), color: pin);
      solid(
        wrist,
        Vector3(s * .496, -.156, .03),
        Vector3(.041, .092, .036),
        angle: s * .31,
      );
      final thigh = joint('$side髋', '$en hip', hips, s * .105, -.06, 0);
      final knee = joint('$side膝', '$en knee', thigh, s * .13, -.47, 0);
      final foot = joint('$side脚', '$en foot', knee, s * .145, -.87, 0);
      solid(thigh, Vector3(s * .105, -.06, 0), Vector3.all(.09), color: pin);
      solid(
        thigh,
        Vector3(s * .118, -.263, 0),
        Vector3(.085, .221, .09),
        angle: s * .06,
      );
      solid(knee, Vector3(s * .13, -.47, 0), Vector3.all(.062), color: pin);
      solid(
        knee,
        Vector3(s * .138, -.677, -.01),
        Vector3(.063, .201, .065),
        angle: s * .04,
      );
      solid(foot, Vector3(s * .145, -.87, 0), Vector3.all(.051), color: pin);
      solid(foot, Vector3(s * .145, -.925, .055), Vector3(.066, .048, .133));
    }
    return m._finish();
  }
}

int _color(double r, double g, double b) {
  int byte(double v) => (v.clamp(0, 1) * 255).round();
  return byte(r) << 16 | byte(g) << 8 | byte(b);
}
