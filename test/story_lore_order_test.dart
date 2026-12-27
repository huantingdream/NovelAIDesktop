import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_studio_page.dart';

const _desktops = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

const _story = StoryDocument(
  id: 'book',
  title: 'Twins',
  content: 'Iris opened the door.',
  lorebook: [
    LorebookEntry(
      id: 'one',
      name: 'Iris',
      keys: ['Iris'],
      content: 'First twin',
    ),
    LorebookEntry(
      id: 'two',
      name: 'Iris',
      keys: ['Iris'],
      content: 'Second twin',
      alwaysActive: true,
    ),
    LorebookEntry(id: 'zed', name: 'Zed', keys: ['Zed'], content: 'Driver'),
    LorebookEntry(
      id: 'amy',
      name: 'amy',
      keys: ['amy'],
      content: 'Pilot',
      alwaysActive: true,
    ),
  ],
  illustrations: [
    StoryIllustration(id: 'art', cloudFileId: 'mock', loreEntryId: 'two'),
  ],
);

class _Storage extends StorageService {
  final Map<String, String> saved = {};
  @override
  Future<void> save(AppPersistedState state) async {
    for (final story in state.stories) {
      saved[story.id] = jsonEncode(story.toJson());
    }
  }

  StoryDocument read(String id) =>
      StoryDocument.fromJson(jsonDecode(saved[id]!));
}

class _Controller extends AppController {
  _Controller(this.disk) : super(storage: disk);
  final _Storage disk;
  @override
  Future<Uint8List?> loadCloudImageBytesById(String id) async {
    expect(id, 'mock');
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    );
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Future<_Controller> _open(WidgetTester tester, AppLanguage language) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 1080);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final app = _Controller(_Storage());
  addTearDown(app.dispose);
  app.setLanguage(language);
  app.updateActiveStory(_story, immediatePersist: true);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: ListenableBuilder(
        listenable: app,
        builder: (_, _) => Scaffold(body: StoryStudioPage(controller: app)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await _tap(tester, find.text(app.strings.t('设定集 (4)', 'Lore (4)')));
  return app;
}

Finder _handle(String id) => find.byKey(ValueKey('lore-drag-$id'));

Future<void> _checkOrder(
  WidgetTester tester,
  _Controller c,
  List<String> ids,
) async {
  // Allow the normal delayed save to run and verify a fresh JSON round trip.
  await tester.pump(const Duration(seconds: 1));
  for (final doc in [c.activeStory, c.disk.read(_story.id)]) {
    expect(doc.lorebook.map((e) => e.id), ids);
    expect(
      doc.lorebook.singleWhere((e) => e.id == 'two').content,
      'Second twin',
    );
    expect(doc.portraitsFor('two').single.id, 'art');
    expect(doc.portraitsFor('one'), isEmpty);
    expect(doc.content, _story.content);
    expect(doc.bookImages, isEmpty);
  }
  expect(
    find.descendant(
      of: find.byKey(const ValueKey('two')),
      matching: find.byKey(const ValueKey('portrait-art')),
    ),
    findsOneWidget,
  );
  for (final (index, id) in ids.indexed) {
    expect(
      tester.widget<ReorderableDragStartListener>(_handle(id)).index,
      index,
    );
  }
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });

  for (final language in AppLanguage.values) {
    testWidgets(
      'Stable name and always-active sorting keep duplicate names and portrait IDs (${language.name})',
      (tester) async {
        final app = await _open(tester, language);
        final t = app.strings.t;
        final before = app.activeStory.book.metadataUpdatedAtMs;
        Future<void> sort(String label) async {
          await _tap(tester, find.byKey(const ValueKey('lore-sort')));
          await _tap(tester, find.widgetWithText(PopupMenuItem<String>, label));
        }

        await sort(t('名称升序', 'Name ascending'));
        await _checkOrder(tester, app, ['amy', 'one', 'two', 'zed']);
        expect(
          app.disk.read(_story.id).book.metadataUpdatedAtMs,
          greaterThan(before),
        );
        await sort(t('名称降序', 'Name descending'));
        await _checkOrder(tester, app, ['zed', 'one', 'two', 'amy']);
        await sort(t('常驻词条优先', 'Always active first'));
        await _checkOrder(tester, app, ['two', 'amy', 'zed', 'one']);
        final stamp = app.activeStory.updatedAtMs;
        await sort(t('常驻词条优先', 'Always active first'));
        expect(app.activeStory.updatedAtMs, stamp);
      },
      variant: _desktops,
    );

    testWidgets(
      'Dragging a namesake then moving it via the context menu uses the current row ID (${language.name})',
      (tester) async {
        final app = await _open(tester, language);
        final t = app.strings.t;
        final start = tester.getCenter(_handle('two'));
        final target = tester.getCenter(_handle('one'));
        final drag = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(0, -30));
        await tester.pump(const Duration(milliseconds: 100));
        await drag.moveTo(target);
        await tester.pump(const Duration(milliseconds: 300));
        await drag.up();
        await tester.pumpAndSettle();
        await _checkOrder(tester, app, ['two', 'one', 'zed', 'amy']);
        Future<void> menu() async {
          await tester.tap(
            find.text('Second twin').hitTestable(),
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
        }

        final up = find.widgetWithText(
          PopupMenuItem<String>,
          t('上移', 'Move up'),
        );
        final down = find.widgetWithText(
          PopupMenuItem<String>,
          t('下移', 'Move down'),
        );
        await menu();
        expect(up, findsNothing);
        await _tap(tester, down);
        await _checkOrder(tester, app, ['one', 'two', 'zed', 'amy']);
        await menu();
        await _tap(tester, up);
        await _checkOrder(tester, app, ['two', 'one', 'zed', 'amy']);
      },
      variant: _desktops,
    );
  }

  test('Stale and out-of-range moves never reorder a different story sharing the same entry IDs', () {
    final app = _Controller(_Storage());
    addTearDown(app.dispose);
    app.updateActiveStory(_story, immediatePersist: true);
    app.updateActiveStory(_story.copyWith(id: 'other'), immediatePersist: true);
    final before = app.activeStory;
    app.moveLorebookEntry('book', 'one', 2);
    app.sortLorebook('book');
    app.moveLorebookEntry('other', 'removed', 1);
    app.moveLorebookEntry('other', 'two', -1);
    app.moveLorebookEntry('other', 'two', 4);
    app.moveLorebookEntry('other', 'two', 1);
    expect(app.activeStory, same(before));
    for (final id in ['book', 'other']) {
      final story = app.stories.singleWhere((s) => s.id == id);
      expect(story.lorebook.map((e) => e.id), ['one', 'two', 'zed', 'amy']);
    }
  });
}
