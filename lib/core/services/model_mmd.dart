part of 'pose_model.dart';

/// Read mesh, skin weights, diffuse colours and joint hierarchy only.
/// Physics, animation and embedded actions are never executed.
class _MmdReader {
  _MmdReader(Uint8List raw, this.m) : b = ByteData.sublistView(raw);
  final ByteData b;
  final PoseModel m;
  int pos = 0;
  int take(int n) {
    if (n < 0 || n > b.lengthInBytes - pos) throw const FormatException();
    pos += n;
    return pos - n;
  }

  int u8() => b.getUint8(take(1));
  int u16() => b.getUint16(take(2), Endian.little);
  int u32() => b.getUint32(take(4), Endian.little);
  int ref(int width) {
    final index = switch (width) {
      1 => u8(),
      2 => u16(),
      4 => u32(),
      _ => throw const FormatException(),
    };
    return index == (1 << (8 * width)) - 1 ? -1 : index;
  }

  double f() {
    final v = b.getFloat32(take(4), Endian.little);
    if (!v.isFinite) throw const FormatException();
    return v;
  }

  Vector3 vector() => Vector3(f(), f(), -f());
  bool unicode = false;
  String str() {
    final length = u32();
    if (length > 1048576 || (unicode && length.isOdd)) {
      throw const FormatException();
    }
    final start = take(length);
    return unicode
        ? String.fromCharCodes([
            for (int k = 0; k < length; k += 2)
              b.getUint16(start + k, Endian.little),
          ])
        : utf8.decode(
            Uint8List.sublistView(b, start, start + length),
            allowMalformed: true,
          );
  }

  void read(bool pmx) {
    int extras = 0, vertex = 2, texture = 0, bone = 2;
    if (pmx) {
      if (u32() != 0x20584d50) throw const FormatException();
      f();
      if (u8() != 8) throw const FormatException();
      unicode = u8() == 0;
      extras = u8();
      vertex = u8();
      texture = u8();
      take(1);
      bone = u8();
      take(2);
      for (int i = 0; i < 4; i++) {
        str();
      }
    } else {
      if (String.fromCharCodes([u8(), u8(), u8()]) != 'Pmd') {
        throw const FormatException();
      }
      take(4 + 20 + 256);
    }
    final n = u32();
    if (n > PoseModel.maxVertices) throw const FormatException();
    for (int i = 0; i < n; i++) {
      final v = vector();
      take(20 + 16 * extras);
      final type = pmx ? u8() : 1;
      final skin = <SkinWeight>[];
      if (type == 0) {
        skin.add((joint: ref(bone), weight: 1.0));
      } else if (type == 1 || type == 3) {
        final j = ref(bone), k = ref(bone);
        final w = pmx ? f() : u8() / 100;
        skin.addAll([(joint: j, weight: w), (joint: k, weight: 1 - w)]);
        if (type == 3) take(36);
      } else if (type == 2 || type == 4) {
        final ids = List.generate(4, (_) => ref(bone));
        for (final id in ids) {
          skin.add((joint: id, weight: f()));
        }
      } else {
        throw const FormatException();
      }
      take(pmx ? 4 : 1);
      m._vertex(v, skin);
    }
    final size = u32();
    if (size > PoseModel.maxFaces * 3 || size % 3 != 0) {
      throw const FormatException();
    }
    final indices = List.generate(
      size,
      (_) => switch (vertex) {
        1 => u8(),
        2 => u16(),
        4 => u32(),
        _ => throw const FormatException(),
      },
    );
    if (pmx) {
      final textures = u32();
      if (textures > 8192) throw const FormatException();
      for (int k = 0; k < textures; k++) {
        str();
      }
    }
    var cursor = 0;
    final materials = u32();
    if (materials > 16384) throw const FormatException();
    for (int i = 0; i < materials; i++) {
      if (pmx) {
        str();
        str();
      }
      final color = _color(f(), f(), f());
      take(4 + 4 + 12 + 12);
      if (pmx) {
        take(1 + 16 + 4 + 2 * texture + 1);
        take(u8() == 0 ? texture : 1);
        str();
      } else {
        take(2);
      }
      final end = cursor + u32();
      if (end > size || end % 3 != 0) throw const FormatException();
      for (; cursor < end; cursor += 3) {
        m._face(
          indices[cursor],
          indices[cursor + 2],
          indices[cursor + 1],
          color,
        );
      }
      if (!pmx) take(20);
    }
    if (cursor != size) throw const FormatException();
    final bones = pmx ? u32() : u16();
    if (bones > 4096) throw const FormatException();
    for (int i = 0; i < bones; i++) {
      if (!pmx) {
        final bytes = Uint8List.sublistView(b, take(20), pos);
        final label = ascii.decode(
          bytes.takeWhile((c) => c != 0).toList(),
          allowInvalid: true,
        );
        final parent = ref(2);
        take(5);
        m.bones.add(
          PoseBone(
            label.contains('�') || label.isEmpty ? 'Joint $i' : label,
            vector(),
            parent,
          ),
        );
        continue;
      }
      final label = str(), alt = str();
      final v = vector();
      final parent = ref(bone);
      m.bones.add(PoseBone(label.isEmpty ? alt : label, v, parent));
      take(4);
      final flags = u16();
      take(flags & 1 != 0 ? bone : 12);
      if (flags & 0x300 != 0) take(bone + 4);
      if (flags & 0x400 != 0) take(12);
      if (flags & 0x800 != 0) take(24);
      if (flags & 0x2000 != 0) take(4);
      if (flags & 0x20 != 0) {
        take(bone + 8);
        final links = u32();
        if (links > 4096) throw const FormatException();
        for (int k = 0; k < links; k++) {
          take(bone);
          if (u8() != 0) take(24);
        }
      }
    }
  }
}
