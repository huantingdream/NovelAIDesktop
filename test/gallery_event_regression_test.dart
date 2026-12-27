import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/gallery_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/gallery/gallery_page.dart';

const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Controller extends AppController {
  _Controller() : super(storage: _Storage());

  final pending = <String, Completer<void>>{};
  final trashRequests = <String, bool>{};
  final failures = <String>{};
  bool completeImmediately = false;
  final batch = Completer<int>();
  List<String>? batchTargets;
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );

  @override
  GoogleDriveConfig get drive => const GoogleDriveConfig(
    rootFolderId: 'gallery-test',
    accessToken: 'mock',
    grantedScope: 'https://www.googleapis.com/auth/drive',
  );

  @override
  final List<DriveCloudImage> cloudImages = [
    for (final (id, day) in [('a', 3), ('b', 2), ('c', 1)])
      DriveCloudImage(
        id: id,
        name: '$id.png',
        folderPath: 'test',
        size: 68,
        modifiedAt: DateTime.utc(2026, 1, day),
      ),
  ];

  @override
  final List<GalleryItem> galleryItems = [];

  @override
  Uint8List? cachedCloudImageBytes(String fileId) => png;

  @override
  Future<Uint8List?> loadCloudImageBytes(DriveCloudImage img) async => png;

  @override
  Future<void> deleteCloudImage(
    DriveCloudImage img, {
    bool permanent = false,
  }) async {
    trashRequests[img.id] = permanent;
    if (failures.contains(img.id)) throw StateError('Drive unavailable');
    if (!completeImmediately) {
      final request = pending[img.id] = Completer<void>();
      await request.future;
    }
    cloudImages.removeWhere((image) => image.id == img.id);
    notifyListeners();
  }

  @override
  Future<int> deleteGalleryImagesBatch(Iterable<String> paths) {
    batchTargets = paths.toList();
    return batch.future;
  }
}

Future<void> _showGallery(
  WidgetTester tester,
  _Controller controller, {
  Size size = const Size(1000, 850),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: ListenableBuilder(
        listenable: controller,
        builder: (context, _) =>
            Scaffold(body: GalleryPage(controller: controller)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _rightClick(WidgetTester tester, Finder target) async {
  await tester.tap(
    target.hitTestable(),
    buttons: kSecondaryMouseButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
}

Finder _cloudTile(String id) => find.byKey(ValueKey('cloud-tile-$id'));

GalleryItem _local(String path) => GalleryItem(
  path: path,
  fileName: path,
  folderName: 'test',
  modifiedAt: DateTime.utc(2026),
  fileSize: 68,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });

  testWidgets(
    'mouse can edit and delete an unselected album after leaving its row',
    (tester) async {
      final c = _Controller();
      c.upsertGalleryCollection(const GalleryCollection(id: 'a', name: 'A'));
      c.upsertGalleryCollection(const GalleryCollection(id: 'b', name: 'B'));
      await _showGallery(tester, c);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);

      Future<void> click(Finder target) async {
        final position = tester.getCenter(target.hitTestable());
        await mouse.moveTo(position);
        await tester.pumpAndSettle();
        await mouse.down(position);
        await mouse.up();
        await tester.pumpAndSettle();
      }

      Future<void> choose(String album, String action) async {
        await mouse.moveTo(tester.getCenter(find.text(album)));
        await tester.pumpAndSettle();
        await click(find.byIcon(Icons.more_horiz_rounded));
        await mouse.moveTo(const Offset(700, 440));
        await tester.pumpAndSettle();
        await click(find.text(action));
      }

      expect(find.byIcon(Icons.more_horiz_rounded).hitTestable(), findsNothing);
      await _rightClick(tester, find.text('A'));
      await click(find.text('编辑分类'));
      expect(find.text('编辑画廊分类'), findsOneWidget);
      await click(find.text('取消'));
      await choose('A', '编辑分类');
      expect(find.text('编辑画廊分类'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '  ');
      await tester.pump();
      final save = find.widgetWithText(FilledButton, '保存');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.enterText(find.byType(TextFormField), 'Renamed');
      await tester.pump();
      await click(save);
      expect(
        c.galleryCollections.firstWhere((a) => a.id == 'a').name,
        'Renamed',
      );

      await choose('Renamed', '删除分类');
      expect(find.text('删除画廊分类「Renamed」？'), findsOneWidget);
      await click(find.text('取消'));
      expect(c.galleryCollections, hasLength(2));
      await choose('Renamed', '删除分类');
      await click(find.widgetWithText(FilledButton, '删除分类'));
      expect(c.galleryCollections.single.id, 'b');

      await choose('B', '编辑分类');
      c.deleteGalleryCollection('b');
      await tester.pump();
      await click(save);
      expect(c.galleryCollections, isEmpty);
      expect(find.text('该分类已删除，未保存修改'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _desktop,
  );

  testWidgets(
    'overlapping Drive deletions keep the viewed image and close the last slide',
    (tester) async {
      final c = _Controller();
      await _showGallery(tester, c);
      await _tap(tester, find.text('Drive (3)'));
      await _tap(tester, find.byKey(const ValueKey('cloud-tile-a')));

      Future<void> delete(String id) async {
        if (id == 'b') {
          await _rightClick(tester, find.byType(PageView));
          await _tap(tester, find.text('删除图片'));
        } else if (id == 'c') {
          await _tap(tester, find.byTooltip('图片操作'));
          await _tap(tester, find.text('删除图片'));
        } else {
          await _tap(tester, find.text('删除'));
        }
        expect(find.text('将删除云端文件：$id.png'), findsOneWidget);
        await _tap(tester, find.text('移入回收站'));
        expect(c.pending, contains(id));
      }

      await delete('a');
      await _tap(tester, find.byIcon(Icons.chevron_right_rounded));
      await delete('b');
      c.pending['a']!.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('1 / 2 ·'), findsOneWidget);
      expect(find.text('b.png').hitTestable(), findsOneWidget);
      c.pending['b']!.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('1 / 1 ·'), findsOneWidget);
      await delete('c');
      c.pending['c']!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(PageView), findsNothing);
      expect(find.text('Drive (0)'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: _desktop,
  );

  testWidgets(
    'a gallery image can be saved directly or to a new preset category in the lightbox',
    (tester) async {
      final c = _Controller();
      c.cloudImages[0] = c.cloudImages.first.copyWith(
        meta: const ParsedPngMeta(prompt: 'sky', negative: 'fog', seed: 420),
      );
      await _showGallery(tester, c);
      await _tap(tester, find.text('Drive (3)'));
      await _tap(tester, find.byKey(const ValueKey('cloud-tile-a')));
      await _tap(tester, find.text('参数/导参'));
      await _tap(tester, find.byTooltip('保存到预设分类'));
      await _tap(tester, find.text('新建分类'));
      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '  Sky  ');
      await tester.pump();
      await _tap(tester, find.text('确定'));
      final saved = c.presets.single;
      expect(saved.name, 'a');
      expect(saved.group, 'Sky');
      expect(saved.seed, 420);
      expect(saved.prompt, 'sky');
      expect(saved.negative, 'fog');
      await _tap(tester, find.byTooltip('保存到预设分类'));
      await _tap(tester, find.text('新建分类'));
      await tester.enterText(field, 'Sky');
      await tester.pump();
      expect(find.text('分类名称已存在'), findsOneWidget);
      await _tap(tester, find.text('取消'));
      expect(c.presets, hasLength(1));
      await _tap(tester, find.text('存为预设'));
      expect(c.filterPresets(category: '').single.name, 'a');
      expect(c.presets, hasLength(2));
      await _tap(tester, find.byTooltip('保存到预设分类'));
      await _tap(tester, find.text('新建子分类'));
      await _tap(tester, find.byTooltip('选择预设分类'));
      await _tap(tester, find.text('Sky'));
      await tester.enterText(field.last, 'Sun / Moon');
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(FilledButton, '保存'));
      final added = c
          .filterPresets(category: 'Sky', subgroup: 'Sun / Moon')
          .single;
      expect(added.prompt, saved.prompt);
      expect(added.seed, saved.seed);
      expect(added.negative, saved.negative);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: _desktop,
  );

  for (final size in const [Size(320, 568), Size(390, 844)]) {
    testWidgets(
      'mobile gallery saves metadata to new and existing categories at $size',
      (tester) async {
        final c = _Controller();
        c.cloudImages[0] = c.cloudImages.first.copyWith(
          meta: const ParsedPngMeta(prompt: 'sky', negative: 'fog', seed: 420),
        );
        c.createPresetFromStudio(name: 'Example', group: 'Existing');
        await _showGallery(tester, c, size: size);
        await _tap(tester, find.text('Drive (3)'));
        final tile = find.byKey(const ValueKey('cloud-tile-a'));
        await tester.longPress(tile.hitTestable());
        await tester.pumpAndSettle();
        expect(find.text('复制图片'), findsOneWidget);
        expect(find.text('已选 1 张'), findsNothing);
        await _tap(tester, find.text('多选'));
        expect(find.text('已选 1 张'), findsOneWidget);
        await _tap(tester, find.text('退出多选'));
        await _tap(tester, tile);
        await _tap(tester, find.text('参数/导参'));
        final menu = find.byTooltip('保存到预设分类');
        await tester.ensureVisible(menu);
        await tester.pumpAndSettle();
        expect(tester.getSize(menu).shortestSide, greaterThanOrEqualTo(44));
        await _tap(tester, menu);
        await _tap(tester, find.text('新建分类'));
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        final field = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(field, ' Sky ');
        await tester.pump();
        await _tap(tester, find.text('确定'));
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        final saved = c.filterPresets(category: 'Sky').single;
        expect(saved.name, 'a');
        expect(saved.seed, 420);
        await _tap(tester, menu);
        await _tap(tester, find.text('Existing'));
        expect(
          c.filterPresets(category: 'Existing', query: 'sky').single.name,
          'a',
        );
        expect(c.presets, hasLength(3));
        c.createPresetFromStudio(
          name: 'Sample',
          group: 'Existing',
          subgroup: 'Blue',
        );
        await tester.pumpAndSettle();
        await _tap(tester, menu);
        await _tap(tester, find.text('Blue'));
        final nested = c
            .filterPresets(category: 'Existing', subgroup: 'Blue', query: 'sky')
            .single;
        expect(nested.name, 'a');
        expect(nested.seed, 420);
        expect(nested.subgroup, 'Blue');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets(
    'attaching an image reports a story deleted while the dialog was open',
    (tester) async {
      final c = _Controller();
      final story = c.createBlankStory(title: 'Removed');
      await _showGallery(tester, c);
      await _tap(tester, find.text('Drive (3)'));
      await _tap(tester, find.byKey(const ValueKey('cloud-tile-a')));
      await _tap(tester, find.text('配给故事'));
      expect(find.text('关联图片到故事'), findsOneWidget);
      c.deleteStory(story.id);
      await tester.pump();
      await _tap(tester, find.text('确认关联'));
      expect(find.text('目标故事已删除，未关联图片'), findsOneWidget);
      expect(find.textContaining('已关联到故事'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: _desktop,
  );

  testWidgets(
    'local and Drive thumbnails expose the same menu with visible actions and favorite filtering',
    (tester) async {
      final c = _Controller();
      c.galleryItems.add(_local('one.png'));
      await _showGallery(tester, c);
      await _rightClick(
        tester,
        find.byKey(const ValueKey('local-tile-one.png')),
      );
      expect(find.text('复制图片'), findsOneWidget);
      expect(find.text('加入分类'), findsOneWidget);
      expect(find.text('下载到本地'), findsNothing);
      await _tap(tester, find.text('多选'));
      expect(find.text('已选 1 张'), findsOneWidget);
      await _tap(tester, find.text('退出多选'));
      await _tap(tester, find.byTooltip('图片操作'));
      await _tap(tester, find.text('删除图片'));
      expect(find.textContaining('永久删除：one.png'), findsOneWidget);
      await _tap(tester, find.text('取消'));

      await _tap(tester, find.text('Drive (3)'));
      await _rightClick(tester, _cloudTile('b'));
      expect(find.text('下载到本地'), findsOneWidget);
      await _tap(tester, find.text('加入收藏'));
      expect(c.isCloudFavorite(c.cloudImages[1]), isTrue);
      await _tap(tester, find.text('我的收藏'));
      expect(_cloudTile('b'), findsOneWidget);
      expect(_cloudTile('a'), findsNothing);
      await _tap(tester, find.byTooltip('图片操作'));
      await _tap(tester, find.text('取消收藏'));
      expect(_cloudTile('b'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: _desktop,
  );

  testWidgets(
    'fast desktop sweep covers skipped thumbnails once and reverses on the next drag',
    (tester) async {
      final c = _Controller();
      await _showGallery(tester, c);
      await _tap(tester, find.text('Drive (3)'));
      await _tap(tester, find.text('多选整理'));
      final start = tester.getCenter(_cloudTile('a'));
      final end = tester.getCenter(_cloudTile('c'));
      for (final expected in [3, 0]) {
        final gesture = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveTo(end);
        await tester.pump();
        expect(find.text('已选 $expected 张'), findsOneWidget);
        await gesture.moveTo(start);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.text('已选 $expected 张'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: _desktop,
  );

  testWidgets(
    'mobile preview long press selects the displayed cloud image and supports swiping across the grid',
    (tester) async {
      final c = _Controller();
      await _showGallery(tester, c, size: const Size(390, 844));
      await _tap(tester, find.text('Drive (3)'));
      await _tap(tester, _cloudTile('b'));
      await tester.longPress(find.byType(PageView));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('多选'));
      expect(find.byType(PageView), findsNothing);
      expect(find.text('已选 1 张'), findsOneWidget);
      final gesture = await tester.startGesture(
        tester.getCenter(_cloudTile('b')),
      );
      await tester.pump(const Duration(milliseconds: 650));
      await gesture.moveTo(tester.getCenter(_cloudTile('a')));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('已选 0 张'), findsOneWidget);
      await tester.dragFrom(
        tester.getCenter(_cloudTile('a')),
        tester.getCenter(_cloudTile('b')) - tester.getCenter(_cloudTile('a')),
      );
      await tester.pumpAndSettle();
      expect(find.text('已选 2 张'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'Drive batch confirmation only trashes selected files and keeps failures selected for retry',
    (tester) async {
      final c = _Controller()..completeImmediately = true;
      c.failures.add('b');
      await _showGallery(tester, c, size: const Size(320, 568));
      await _tap(tester, find.text('Drive (3)'));
      await _tap(tester, find.text('多选整理'));
      await _tap(tester, _cloudTile('a'));
      await _tap(tester, _cloudTile('b'));
      await _tap(tester, find.text('收藏'));
      expect(c.cloudImages.where(c.isCloudFavorite).map((img) => img.id), [
        'a',
        'b',
      ]);
      await _tap(tester, find.text('删除'));
      expect(find.text('批量删除 2 张云端图片？'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNothing);
      await _tap(tester, find.text('取消'));
      expect(c.trashRequests, isEmpty);
      await _tap(tester, find.text('删除'));
      await _tap(tester, find.text('移入回收站'));
      expect(c.trashRequests, {'a': false, 'b': false});
      expect(find.text('已选 1 张'), findsOneWidget);
      expect(find.textContaining('1 张失败'), findsOneWidget);
      // The feedback must leave the retry button usable immediately.
      expect(find.text('删除').hitTestable(), findsOneWidget);
      c.trashRequests.clear();
      c.failures.clear();
      await _tap(tester, find.text('删除'));
      await _tap(tester, find.text('移入回收站'));
      expect(c.trashRequests, {'b': false});
      expect(c.cloudImages.single.id, 'c');
      expect(find.text('多选整理'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'a pending Drive trash request cannot clear a new local selection',
    (tester) async {
      final c = _Controller();
      c.galleryItems.add(_local('a'));
      await _showGallery(tester, c);
      await _tap(tester, find.text('Drive (3)'));
      await _tap(tester, find.text('多选整理'));
      await _tap(tester, _cloudTile('a'));
      await _tap(tester, find.text('删除'));
      await _tap(tester, find.text('移入回收站'));
      expect(c.trashRequests, {'a': false});
      await _tap(tester, find.text('本地 (1)'));
      await _tap(tester, find.text('多选整理'));
      await _tap(tester, find.text('全选当前'));
      c.pending['a']!.complete();
      await tester.pumpAndSettle();
      expect(find.text('已选 1 张'), findsOneWidget);
      expect(c.batchTargets, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: _desktop,
  );

  testWidgets('a pending local delete cannot clear a new Drive selection', (
    tester,
  ) async {
    final c = _Controller();
    c.galleryItems.add(_local('one.png'));
    await _showGallery(tester, c);
    await _tap(tester, find.text('多选整理'));
    await _tap(tester, find.text('全选当前'));
    await _tap(tester, find.text('删除'));
    await _tap(tester, find.text('确认删除'));
    expect(c.batchTargets, ['one.png']);
    await _tap(tester, find.text('Drive (3)'));
    await _tap(tester, find.text('多选整理'));
    await _tap(tester, find.byKey(const ValueKey('cloud-tile-c')));
    expect(find.text('已选 1 张'), findsOneWidget);
    c.batch.complete(1);
    await tester.pumpAndSettle();
    expect(find.text('已选 1 张'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: _desktop);
}
