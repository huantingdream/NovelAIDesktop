part of 'pose_model.dart';

/// Static glTF 2.0 triangle surfaces and their bind-pose skeleton. Paths
/// resolve against the selected archive only. No file or network lookups.
class _GltfReader {
  _GltfReader(this.model, this.files, this.name);
  final PoseModel model;
  final Map<String, Uint8List> files;
  final String name;
  late final Map root;
  final buffers = <ByteData>[];

  List<double> Function(int) accessor(
    int index,
    int wanted, {
    required int limit,
  }) {
    final a = root['accessors'][index];
    final view = root['bufferViews'][a['bufferView']];
    final bytes = buffers[view['buffer']];
    final type = a['componentType'];
    const sizes = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4};
    const arity = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16};
    final size = sizes[type]!;
    final stride = (view['byteStride'] ?? (size * wanted)) as int;
    final offset = ((view['byteOffset'] ?? 0) + (a['byteOffset'] ?? 0)) as int;
    final count = a['count'] as int;
    if (arity[a['type']] != wanted ||
        count != limit ||
        stride < size * wanted ||
        offset < 0 ||
        offset + (count - 1) * stride + wanted * size > bytes.lengthInBytes) {
      throw const FormatException();
    }
    return (i) {
      if (i < 0 || i >= count) throw const FormatException();
      return List.generate(wanted, (j) {
        final pos = offset + i * stride + j * size;
        const le = Endian.little;
        final value = switch (type) {
          5120 => bytes.getInt8(pos).toDouble(),
          5121 => bytes.getUint8(pos).toDouble(),
          5122 => bytes.getInt16(pos, le).toDouble(),
          5123 => bytes.getUint16(pos, le).toDouble(),
          5125 => bytes.getUint32(pos, le).toDouble(),
          _ => bytes.getFloat32(pos, le),
        };
        if (!value.isFinite) throw const FormatException();
        if (a['normalized'] == true) {
          return switch (type) {
            5120 => (value / 127.0).clamp(-1.0, 1.0),
            5121 => value / 255.0,
            5122 => (value / 32767.0).clamp(-1.0, 1.0),
            _ => value / 65535.0,
          };
        }
        return value;
      });
    };
  }

  void read() {
    final data = files[name]!;
    final header = ByteData.sublistView(data);
    Uint8List? bin;
    var manifest = data;
    const le = Endian.little;
    if (header.getUint32(0, le) == 0x46546c67) {
      if (header.getUint32(4, le) != 2 ||
          header.getUint32(8, le) != data.length) {
        throw const FormatException();
      }
      for (int i = 12; i < data.length;) {
        final end = i + 8 + header.getUint32(i, le);
        final type = header.getUint32(i + 4, le);
        final chunk = Uint8List.sublistView(data, i + 8, end);
        if (type == 0x4e4f534a) manifest = chunk;
        if (type == 0x004e4942) bin = chunk;
        i = end;
      }
    }
    if (manifest.length > 16 * 1024 * 1024) throw const FormatException();
    root = jsonDecode(utf8.decode(manifest)) as Map;
    if (root['asset']?['version'] != '2.0') throw const FormatException();
    for (final b in root['buffers']) {
      final uri = b['uri'] as String?;
      final src = uri == null
          ? bin
          : uri.startsWith('data:')
          ? UriData.parse(uri).contentAsBytes()
          : files[p.posix.normalize(
              p.posix.join(p.posix.dirname(name), Uri.decodeComponent(uri)),
            )];
      if (src == null || src.length < (b['byteLength'] as int)) {
        throw const FormatException();
      }
      buffers.add(ByteData.sublistView(src));
    }

    final nodes = root['nodes'] as List;
    if (nodes.length > 4096) throw const FormatException();
    final parents = List.filled(nodes.length, -1);
    for (final (n, node) in nodes.indexed) {
      for (final child in node['children'] ?? const []) {
        parents[child] = n;
      }
    }
    final worlds = List<Matrix4?>.filled(nodes.length, null);
    Matrix4 world(int n, [int depth = 0]) {
      if (depth > 180) throw const FormatException();
      if (worlds[n] != null) return worlds[n]!;
      final node = nodes[n];
      List<double> list(String key, List<double> fallback) => node[key] == null
          ? fallback
          : List<double>.from(
              (node[key] as List).map((e) => (e as num).toDouble()),
            );
      final t = list('translation', [0, 0, 0]);
      final q = list('rotation', [0, 0, 0, 1]);
      final s = list('scale', [1, 1, 1]);
      final local = node['matrix'] != null
          ? Matrix4.fromList(list('matrix', []))
          : Matrix4.compose(
              Vector3.array(t),
              Quaternion(q[0], q[1], q[2], q[3]),
              Vector3.array(s),
            );
      return worlds[n] = parents[n] < 0
          ? local
          : world(parents[n], depth + 1).multiplied(local);
    }

    final joints = <int, int>{};
    for (final skin in root['skins'] ?? const []) {
      for (final int n in skin['joints']) {
        joints.putIfAbsent(n, () => joints.length);
      }
    }
    for (final n in joints.keys) {
      var parent = parents[n];
      final anchor = world(n).getTranslation();
      while (parent >= 0 && !joints.containsKey(parent)) {
        parent = parents[parent];
      }
      model.bones.add(
        PoseBone(
          nodes[n]['name']?.toString() ?? 'Joint $n',
          anchor,
          joints[parent] ?? -1,
        ),
      );
    }
    for (final (n, node) in nodes.indexed) {
      if (node['mesh'] == null) continue;
      final mesh = root['meshes'][node['mesh']];
      final skin = node['skin'] == null ? null : root['skins'][node['skin']];
      final m = world(n);
      for (final primitive in mesh['primitives']) {
        if ((primitive['mode'] ?? 4) != 4) continue;
        final attr = primitive['attributes'];
        final first = model.vertices.length;
        final count = root['accessors'][attr['POSITION']]['count'] as int;
        if (count <= 0 || first + count > PoseModel.maxVertices) {
          throw const FormatException();
        }
        final pos = accessor(attr['POSITION'], 3, limit: count);
        final rigged =
            skin != null &&
            attr['JOINTS_0'] != null &&
            attr['WEIGHTS_0'] != null;
        final joint = rigged
            ? accessor(attr['JOINTS_0'], 4, limit: count)
            : null;
        final weights = rigged
            ? accessor(attr['WEIGHTS_0'], 4, limit: count)
            : null;
        for (int i = 0; i < count; i++) {
          final rawPos = Vector3.array(pos(i));
          // Per glTF 2.0 §3.7.3.2, a skinned mesh ignores its node transform.
          final v = rigged ? rawPos : m.transformed3(rawPos);
          final js = joint?.call(i);
          final ws = weights?.call(i);
          model._vertex(v, [
            if (js != null && ws != null)
              for (int k = 0; k < 4; k++)
                if (ws[k] > 0)
                  (
                    joint: joints[skin['joints'][js[k].toInt()]]!,
                    weight: ws[k],
                  ),
          ]);
        }
        final material = primitive['material'] == null
            ? null
            : root['materials'][primitive['material']];
        final base = material?['pbrMetallicRoughness']?['baseColorFactor'];
        final color = base == null
            ? 0xd7dce4
            : _color(
                (base[0] as num).toDouble(),
                (base[1] as num).toDouble(),
                (base[2] as num).toDouble(),
              );
        final indices = primitive['indices'];
        final size = indices == null
            ? count
            : root['accessors'][indices]['count'] as int;
        if (size < 3 || size % 3 != 0 || size > PoseModel.maxFaces * 3) {
          throw const FormatException();
        }
        final tri = indices == null ? null : accessor(indices, 1, limit: size);
        int index(int k) {
          final value = tri == null ? k : tri(k).first.toInt();
          if (value >= count || value < 0) throw const FormatException();
          return value + first;
        }

        for (int i = 0; i < size; i += 3) {
          model._face(index(i), index(i + 1), index(i + 2), color);
        }
      }
    }
  }
}
