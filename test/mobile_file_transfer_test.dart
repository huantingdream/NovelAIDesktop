import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/core/services/file_transfer_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/shared/widgets/studio_controls.dart';
import 'package:path/path.dart' as p;

class _Picker extends FileSelectorPlatform {
  _Picker(this.files);
  final List<XFile> files;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => files.firstOrNull;

  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => files;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('novelai_desktop/window');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final previous = FileSelectorPlatform.instance;
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    FileSelectorPlatform.instance = previous;
  });

  test(
    'selection count and cumulative size are enforced before decoding',
    () async {
      final files = [
        for (var i = 0; i < 3; i++)
          XFile.fromData(Uint8List(4), path: '$i.png'),
      ];
      FileSelectorPlatform.instance = _Picker(files);
      var decoded = false;
      Future<void> pick(int count) => FileTransferService.withPickedFiles(
        acceptedTypeGroups: const [FileTransferService.pngTypeGroup],
        maxFiles: count,
        maxBytes: 5,
        maxTotalBytes: 10,
        read: (_) async {
          decoded = true;
        },
      );
      await expectLater(pick(2), throwsFormatException);
      await expectLater(pick(3), throwsA(isA<FileSizeExceeded>()));
      expect(decoded, isFalse);
    },
  );

  test(
    'only EPUB receives the higher book limit, regardless of case',
    () async {
      Future<PickedBinaryFile?> pick(String name) {
        FileSelectorPlatform.instance = _Picker([
          XFile.fromData(Uint8List(9), path: name),
        ]);
        return FileTransferService.pickBinaryFile(
          acceptedTypeGroups: const [FileTransferService.storyTextTypeGroup],
          maxBytes: 8,
          extensionLimits: const {'epub': 9},
        );
      }

      expect((await pick('书.EPUB'))!.bytes.length, 9);
      await expectLater(pick('书.epub.txt'), throwsA(isA<FileSizeExceeded>()));
    },
  );

  test(
    'Android channel stages paths only and always removes temporary files',
    () async {
      final cache = await Directory.systemTemp.createTemp('nai-picker-test-');
      addTearDown(() => cache.delete(recursive: true));
      var mode = 'success';
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pickDocuments');
        final args = call.arguments as Map;
        expect(args['maxFiles'], 2);
        expect(args['maxBytes'], 4);
        expect(args['maxTotalBytes'], 7);
        expect(args['mimeTypes'], ['image/png']);
        expect(args['extensionLimits'], {'epub': 6});
        if (mode == 'cancel') return <String>[];
        final file = File(p.join(args['directory'] as String, '0', '图.png'));
        await file.parent.create();
        await file.writeAsBytes([1, 2, 3]);
        if (mode == 'oversize') {
          throw PlatformException(code: 'too_large', details: 4);
        }
        return [file.path];
      });
      Future<List<int>> pick() => FileTransferService.withAndroidDocuments(
        cache: cache,
        mimeTypes: const ['image/png'],
        maxFiles: 2,
        maxBytes: 4,
        maxTotalBytes: 7,
        extensionLimits: const {'epub': 6},
        read: (files) async {
          if (files.isEmpty) return <int>[];
          if (mode == 'decode') throw const FormatException();
          expect(files.single.name, '图.png');
          return files.single.readAsBytes();
        },
      );
      expect(await pick(), [1, 2, 3]);
      expect(cache.listSync(), isEmpty);
      mode = 'cancel';
      expect(await pick(), isEmpty);
      mode = 'oversize';
      await expectLater(pick(), throwsA(isA<FileSizeExceeded>()));
      mode = 'decode';
      await expectLater(pick(), throwsFormatException);
      expect(cache.listSync(), isEmpty);
    },
  );

  testWidgets(
    'mobile shares backup by file path without sending its body',
    (tester) async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      const path = '/NovelAI/Output/Backups/备份.json';
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSavedExportSheet(
                  context,
                  title: '备份',
                  savedPath: path,
                  content: '文' * (1024 * 1024),
                  shareSubject: '备份',
                  zh: true,
                ),
                child: const Text('导出'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('导出'));
      await tester.pumpAndSettle();
      if (defaultTargetPlatform == TargetPlatform.android) {
        expect(find.text('复制全文'), findsNothing);
      }
      await tester.tap(find.text('系统分享 / 发送'));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'shareExport');
      expect(calls.single.arguments, path);
      expect(find.text('系统分享 / 发送'), findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
