import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:archive/archive.dart' show Archive, ArchiveFile, ZipEncoder;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/core/services/pose_model.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/canvas_3d_dialog.dart';

Uint8List _word(int n) =>
    (ByteData(4)..setUint32(0, n, Endian.little)).buffer.asUint8List();

// One red triangle and one root bone. Only include the streams used to pose it.
Uint8List _mmd({required bool pmx}) {
  final data = BytesBuilder();
  void pad(int n) => data.add(Uint8List(n));
  void xyz(double x, double y, double z) =>
      data.add(Float32List.fromList([x, y, z]).buffer.asUint8List());
  if (pmx) {
    data.add(ascii.encode('PMX '));
    data.add(_word(0x40000000));
    data.add([8, 1, 0, 1, 1, 1, 1, 1, 1]);
    pad(16);
  } else {
    data.add(ascii.encode('Pmd'));
    data.add(_word(0x3f800000));
    pad(276);
  }
  data.add(_word(3));
  for (int i = 0; i < 3; i++) {
    xyz(i == 1 ? 1 : 0, i == 2 ? 1 : 0, 0);
    pad(20);
    data.add(pmx ? [0, 0, 0, 0, 0, 0] : [0, 0, 0, 0, 100, 0]);
  }
  data.add(_word(3));
  data.add(pmx ? [0, 1, 2] : [0, 0, 1, 0, 2, 0]);
  if (pmx) pad(4);
  data.add(_word(1));
  if (pmx) pad(8);
  xyz(1, 0, 0);
  pad(32);
  pad(pmx ? 30 : 2);
  data.add(_word(3));
  if (pmx) {
    data.add(_word(1));
    data.add(_word(4));
    data.add(ascii.encode('root'));
    pad(4 + 12);
    data.addByte(255);
    pad(4 + 2 + 12);
  } else {
    pad(20);
    data.add([1, 0]);
    data.add(ascii.encode('root'));
    pad(16);
    data.add([255, 255]);
    pad(5 + 12);
  }
  return data.takeBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final ext in ['pmx', 'pmd']) {
    test('MMD $ext imports diffuse material, indices and bone weights', () {
      final bytes = _mmd(pmx: ext == 'pmx');
      final m = PoseModel.load((name: 'mesh.$ext', bytes: bytes));
      expect(m.bones.single.name, 'root');
      expect(m.faces.single.color, 0xff0000);
      m.pose[0] = PoseTransform()..move.y = 5;
      expect(m.deformed(m.joints()).first.y, 5);
      expect(
        () => PoseModel.load((
          name: 'mesh.$ext',
          bytes: bytes.sublist(0, bytes.length - 1),
        )),
        throwsFormatException,
      );
    });
  }
  test('glTF imports static transforms and disallows external resources', () {
    final data = Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]);
    Uint8List build(String uri) => utf8.encode(
      jsonEncode({
        'asset': {'version': '2.0'},
        'buffers': [
          {'uri': uri, 'byteLength': 36},
        ],
        'bufferViews': [
          {'buffer': 0, 'byteOffset': 0, 'byteLength': 36},
        ],
        'accessors': [
          {'bufferView': 0, 'componentType': 5126, 'count': 3, 'type': 'VEC3'},
        ],
        'meshes': [
          {
            'primitives': [
              {
                'attributes': {'POSITION': 0},
              },
            ],
          },
        ],
        'nodes': [
          {
            'mesh': 0,
            'translation': [1, 0, 0],
          },
        ],
      }),
    );
    final m = PoseModel.load((
      name: 'test.gltf',
      bytes: build(
        'data:application/octet-stream;base64,${base64Encode(data.buffer.asUint8List())}',
      ),
    ));
    expect(m.faces.length, 1);
    expect(m.vertices[0].x, 1);
    final raw = data.buffer.asUint8List();
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('dir/model.gltf', build('vertices.bin')))
      ..addFile(ArchiveFile.bytes('dir/vertices.bin', raw));
    final zip = Uint8List.fromList(ZipEncoder().encode(archive));
    expect(PoseModel.load((name: 'mesh.zip', bytes: zip)).faces, m.faces);
    final header = jsonDecode(utf8.decode(build('vertices.bin')));
    header['buffers'][0].remove('uri');
    final text = jsonEncode(header);
    final json = ascii.encode(text.padRight(((text.length + 3) ~/ 4) * 4));
    final glb = BytesBuilder()
      ..add(_word(0x46546c67))
      ..add(_word(2))
      ..add(_word(28 + json.length + raw.length))
      ..add(_word(json.length))
      ..add(_word(0x4e4f534a))
      ..add(json)
      ..add(_word(raw.length))
      ..add(_word(0x004e4942))
      ..add(raw);
    for (final ext in ['glb', 'vrm']) {
      final model = PoseModel.load((name: 'mesh.$ext', bytes: glb.toBytes()));
      expect(model.vertices, m.vertices);
    }
    expect(
      () => PoseModel.load((
        name: 'test.gltf',
        bytes: build('https://example.com/file.bin'),
      )),
      throwsFormatException,
    );
  });
  test(
    '3D pose follows parent joint and exports transparent shaded pixels',
    () async {
      final m = PoseModel.mannequin(true);
      final initial = m.joints();
      final wrist = m.bones[5].anchor;
      m.pose[3] = PoseTransform()..rotation.z = .9;
      final changed = m.joints();
      expect(
        (changed[5].transformed3(wrist) - initial[5].transformed3(wrist))
            .length,
        greaterThan(.2),
      );
      expect(changed[0], initial[0]);
      final png = await ModelProjection(m).export(320, 400);
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      final data = await image.toByteData();
      expect(image.width, 320);
      expect(data!.getUint8(3), 0);
      expect(data.getUint8(4 * (320 * 200 + 160) + 3), 255);
      image.dispose();
      codec.dispose();
    },
  );
  testWidgets('Pose dialog works at minimum desktop and mobile widths', (
    tester,
  ) async {
    for (final size in [const Size(960, 640), const Size(360, 640)]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: const Scaffold(),
        ),
      );
      showCanvas3DDialog(
        tester.element(find.byType(Scaffold)),
        zh: size.width > 400,
        width: 832,
        height: 1216,
      );
      await tester.pumpAndSettle();
      if (size.width < 680) {
        await tester.tap(find.text(size.width > 400 ? '参数设置' : 'Controls'));
        await tester.pumpAndSettle();
      }
      final toggle = find.text(size.width > 400 ? '调整骨骼姿势' : 'Pose joints');
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byType(DropdownButtonFormField<int>), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
