import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_book_panel.dart';

const _initial = StoryBook(
  volumes: [
    StoryVolume(id: 'v1', title: 'Dawn'),
    StoryVolume(id: 'v2', title: 'Dusk'),
  ],
  chapters: [
    StoryChapter(id: 'a', title: 'Alpha', text: '雨\n', volumeId: 'v1'),
    StoryChapter(id: 'b', title: 'Beta', text: '海水\n', volumeId: 'v1'),
    StoryChapter(id: 'c', title: 'Omega', text: '风', volumeId: 'v2'),
  ],
);

const _platforms = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.android,
  TargetPlatform.iOS,
});

class _Editor {
  _Editor(this.tester);

  final WidgetTester tester;
  StoryBook book = _initial;
  String selected = 'a';
  String? settings;
  bool split = false;
  bool busy = false;
  bool get zh => DesktopPlatform.isMobile;
  String t(String zh, String en) => this.zh ? zh : en;
  late StateSetter update;

  Future<void> open() async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = zh
        ? const Size(320, 600)
        : const Size(1140, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(
          zh ? AppThemePreset.porcelain : AppThemePreset.obsidian,
        ),
        home: Scaffold(
          body: SizedBox(
            width: zh ? 320 : 256,
            height: zh ? 480 : 640,
            child: StatefulBuilder(
              builder: (_, setState) {
                update = setState;
                return StoryBookPanel(
                  story: StoryDocument(id: 'story', title: 'Book', book: book),
                  zh: zh,
                  chapterId: selected,
                  busy: busy,
                  onSelect: (id) => setState(() => selected = id),
                  onChange: (next, id) => setState(() {
                    selected = id;
                    book = next;
                  }),
                  onSettings: (id) => settings = id,
                  onSplit: () => split = true,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder key(String id) => find.byKey(ValueKey(id));

  Future<void> tap(Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> menu(String id, String title) async {
    await tap(key('book-menu-$id'));
    await tap(find.text(title));
  }

  Future<void> name(String label) async {
    await tester.enterText(key('book-name'), label);
    await tap(key('book-save'));
  }

  Future<void> drag(String id, String to, {double dy = 0}) async {
    final start = tester.getCenter(key('book-drag-$id'));
    final finish = tester.getCenter(find.text(to)) + Offset(0, dy);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(28, 0));
    await tester.pump();
    await gesture.moveTo(finish);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets(
    'directory shows totals, collapses, edits and confirms destructive actions',
    (tester) async {
      final ui = _Editor(tester);
      final t = ui.t;
      await ui.open();
      expect(
        find.text(t('全书 · 3 章 · 4 字', 'Book · 3 ch. · 4 chars')),
        findsOneWidget,
      );
      expect(find.text(t('2 章 · 3 字', '2 ch. · 3 chars')), findsOneWidget);
      expect(find.text(t('2 字', '2 chars')), findsOneWidget);
      await ui.tap(find.text('Dawn'));
      expect(find.text('Alpha'), findsNothing);
      await ui.tap(find.text('Dawn'));
      await ui.tap(find.text('Beta'));
      expect(ui.selected, 'b');
      await ui.tap(ui.key('book-split'));
      expect(ui.split, isTrue);
      await ui.menu('chapter-b', t('章节设置', 'Chapter settings'));
      expect(ui.settings, 'b');
      await ui.menu('chapter-b', t('重命名章节', 'Rename chapter'));
      await ui.name('Blue');
      expect(ui.book.chapter('b')!.title, 'Blue');
      await ui.menu('chapter-b', t('移至其他卷…', 'Move to volume…'));
      await ui.tap(ui.key('book-move-v2'));
      expect(ui.book.chapter('b')!.volumeId, 'v2');
      await ui.menu('chapter-b', t('与上一章合并', 'Merge with previous'));
      expect(ui.book.chapters.length, 3);
      final old = ui.book.content;
      await ui.tap(ui.key('book-confirm'));
      expect(ui.book.content, old);
      expect(ui.selected, 'c');
      expect(ui.book.deletedChapters.containsKey('b'), isTrue);
      await ui.menu('chapter-c', t('删除章节', 'Delete chapter'));
      await ui.tap(find.text(t('取消', 'Cancel')));
      expect(ui.book.content, old);
      await ui.menu('chapter-c', t('删除章节', 'Delete chapter'));
      await ui.tap(ui.key('book-confirm'));
      expect(ui.selected, 'a');
      expect(ui.book.chapters.single.id, 'a');
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'ungrouped chapter, volume creation, rename and removal preserve the manuscript',
    (tester) async {
      final ui = _Editor(tester)
        ..book = StoryBook.fromText('Legacy')
        ..selected = '';
      final t = ui.t;
      await ui.open();
      await ui.tap(ui.key('book-new-chapter'));
      await ui.name('Solo');
      expect(ui.book.content, 'Legacy\n\n## Solo\n\n');
      expect(ui.book.chapters.last.id, ui.selected);
      await ui.tap(ui.key('book-new-volume'));
      await ui.name('New');
      final id = ui.book.volumes.single.id;
      await ui.menu('volume-$id', t('重命名卷', 'Rename volume'));
      await ui.name('South');
      expect(ui.book.volumes.single.title, 'South');
      await ui.menu('volume-$id', t('在此新建章节', 'Add chapter here'));
      await ui.name('Inside');
      expect(ui.book.chapters.last.volumeId, id);
      final original = ui.book.content;
      await ui.menu('volume-$id', t('删除卷', 'Delete volume'));
      await ui.tap(ui.key('book-confirm'));
      expect(ui.book.content, original);
      expect(ui.book.volumes, isEmpty);
      expect(ui.book.chapters.last.volumeId, isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'drag handles reorder chapters, change volume and reorder whole volumes',
    (tester) async {
      final ui = _Editor(tester);
      await ui.open();
      await ui.drag('chapter-a', 'Beta', dy: 18);
      expect(ui.book.chapters.map((c) => c.id), ['b', 'a', 'c']);
      await ui.drag('chapter-a', 'Dusk');
      expect(ui.book.chapter('a')!.volumeId, 'v2');
      expect(ui.book.chapters.map((c) => c.id), ['b', 'c', 'a']);
      await ui.drag('volume-v2', 'Dawn');
      expect(ui.book.volumes.map((v) => v.id), ['v2', 'v1']);
      expect(ui.book.chapters.map((c) => c.id), ['c', 'a', 'b']);
      expect(tester.takeException(), isNull);
    },
    variant: _platforms,
  );

  testWidgets(
    'stale confirmation cannot delete newly edited text, busy panel is locked',
    (tester) async {
      final ui = _Editor(tester);
      await ui.open();
      await ui.menu('chapter-a', ui.t('删除章节', 'Delete chapter'));
      ui.update(() => ui.book = ui.book.editChapter('a', 'Fresh', 10));
      await tester.pump();
      await ui.tap(ui.key('book-confirm'));
      expect(ui.book.chapter('a')!.text, 'Fresh');
      ui.update(() => ui.busy = true);
      await tester.pumpAndSettle();
      await ui.tap(ui.key('book-split'));
      await ui.tap(find.text('Beta'));
      await ui.tap(ui.key('book-new-chapter'));
      expect(ui.split, isFalse);
      expect(ui.selected, 'a');
      expect(ui.key('book-name'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
