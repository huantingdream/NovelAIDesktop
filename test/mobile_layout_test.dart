import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

class _MemStorage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

void main() {
  testWidgets(
    'Mobile 390x844 phone viewport renders all 5 tabs, Studio sub-tabs & Storyteller with zero overflow',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = AppController(storage: _MemStorage());
      addTearDown(controller.dispose);
      controller.upsertSnippet(
        const Snippet(
          id: 'm1',
          name: '清透光影',
          category: '画风',
          target: SnippetTarget.positive,
          content: 'soft light, anime aesthetic',
        ),
      );

      await tester.pumpWidget(NovelAiDesktopApp(controller: controller));
      await tester.pumpAndSettle();

      // Studio mobile 3 sub-tabs: Canvas -> Library -> Params
      expect(find.text('创作台'), findsOneWidget);
      expect(find.text('词库 · 预设'), findsOneWidget);
      expect(find.text('参数设置'), findsOneWidget);

      await tester.tap(find.text('词库 · 预设'));
      await tester.pumpAndSettle();
      expect(find.text('清透光影'), findsOneWidget);

      await tester.tap(find.text('参数设置'));
      await tester.pumpAndSettle();
      expect(find.text('生图参数'), findsOneWidget);

      // Switch to Storyteller on phone
      await tester.tap(find.text('写文'));
      await tester.pumpAndSettle();
      expect(controller.studioMode, StudioWorkspaceMode.story);
      expect(find.text('续写故事'), findsOneWidget);

      // Switch Storyteller to Markdown Read mode on phone
      await tester.tap(find.text('阅读'));
      await tester.pumpAndSettle();
      expect(controller.storyConfig.viewMode, StoryViewMode.preview);

      // Navigate across bottom nav destinations: Library -> Gallery -> Account -> Settings
      await tester.tap(find.text('词库').last);
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.library);

      await tester.tap(find.text('画廊').last);
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.gallery);

      await tester.tap(find.text('用量').last);
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.account);

      await tester.tap(find.text('设置').last);
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.settings);
    },
  );
}
