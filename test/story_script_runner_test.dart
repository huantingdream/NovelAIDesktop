import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/story_script.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/story_script_runner.dart';

class _MemoryStorage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _TextService extends NovelAiTextService {
  String prompt = '';
  @override
  Stream<String> generateStream({
    required String token,
    required String input,
    required StoryGenerationConfig config,
  }) async* {
    prompt = input;
    yield 'one';
    yield 'two';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const doc = StoryDocument(id: 'a', title: 'story', content: 'chapter');
  const code = """
 if(typeof fetch !== 'undefined' || typeof fs !== 'undefined' || typeof console !== 'undefined') throw Error();
 const intro: string = (await api.v1.document.text()).toUpperCase();
 api.v1.hooks.register('onContextBuilt', ({messages}) => ({messages: [...messages, {role:'user', content:intro}]}));
 api.v1.hooks.register('onResponse', ({text}: {text:string[]}) => ({text:text.map(t=>t.toUpperCase())}));
 """;
  const script = StoryScript(
    id: 'local',
    name: 'Changes',
    storyId: 'a',
    enabled: true,
    source: code,
  );
  test('Hooks modify one adventure request, keep original lore and release buffered chunks', () async {
    final service = _TextService();
    final app = AppController(storage: _MemoryStorage(), textService: service);
    addTearDown(app.dispose);
    app.updateActiveStory(
      doc.copyWith(
        adventureMode: true,
        memory: 'original memory',
        lorebook: const [
          LorebookEntry(
            id: 'a',
            name: 'chapter',
            keys: ['chapter'],
            content: 'original lore',
          ),
        ],
      ),
    );
    const extended = StoryScript(
      id: 'hooks',
      name: 'More',
      source: """
      let ready = false;
      let continuity;
      api.v1.hooks.register('onScriptsLoaded', () => { ready = true; });
      api.v1.hooks.register('onTextAdventureInput', p => {
        if (!ready || p.inputText !== 'wait') throw Error();
        return {inputText:'look around'};
      });
      api.v1.hooks.register('onGenerationRequested', p => {
        if (!p.model || p.scriptInitiated) throw Error();
        continuity = p.continuityId;
      });
      api.v1.hooks.register('onDocumentConvertedToText', ({sections}) => ({
        sections: sections.map(x=>({...x, text:x.text+' altered'}))
      }));
      api.v1.hooks.register('onBeforeContextBuild', p => ({
        memory:{content:'temporary memory'},
        lorebookEntries:[['a',{active:true,content:'temporary lore'}]],
        temporaryLorebookEntries:[{name:'extra',content:'extra lore'}]
      }));
      api.v1.hooks.register('onResponse', () => {throw Error();});
      api.v1.hooks.register('onResponse', ({text,final}) =>
        final ? {text:[text.join(' ').toUpperCase()]} : {seenData:false});
      api.v1.hooks.register('onGenerationEnd', p => {
        if (!continuity || p.continuityId!==continuity) throw Error();
      });
    """,
    );
    app.saveStoryScript(extended);
    app.saveStoryScript(extended.copyWith(enabled: true));
    await app.continueStory(guidance: 'wait');
    expect(app.storyError, isNull);
    for (final part in [
      'chapter altered',
      'look around',
      'temporary memory',
      'temporary lore',
      'extra lore',
    ]) {
      expect(service.prompt, contains(part));
    }
    expect(app.activeStory.memory, 'original memory');
    expect(app.activeStory.lorebook.single.content, 'original lore');
    expect(app.activeStory.content, startsWith('chapter\n\n> look around'));
    expect(app.activeStory.content, endsWith('ONE TWO'));
  });
  test('Global hooks run before local ones and can stop propagation', () async {
    final r = StoryScriptRunner(false);
    addTearDown(r.dispose);
    const first = StoryScript(
      id: 'global',
      name: 'Global',
      enabled: true,
      source: "api.v1.hooks.register('onResponse',()=>({stopFurtherScripts:true}));",
    );
    await r.start([script, first], doc);
    expect(await r.filter(Stream.value('lowercase')).join(), 'lowercase');
  });
  test('No script code in backup. NaiScript import never auto-enables', () {
    final other = StoryScript.fromFile(
      script.exportFile(),
      fallbackName: 'x',
      id: 'other',
    );
    expect(other.name, 'Changes');
    expect(other.enabled, false);
    expect(other.source, code.trim());
    expect(script.copyWith(source: 'x').enabled, isFalse);
    expect(script.appliesTo('b'), false);
    final raw = StorageService().buildPortableBackupJson(
      const AppPersistedState(storyScripts: [script]),
    );
    expect(raw, isNot(contains('api.v1')));
  });
  test('TypeScript hooks in isolated workers modify context and response without a network bridge', () async {
    final r = StoryScriptRunner(false);
    addTearDown(r.dispose);
    await r.start([script], doc);
    final value = await r.context(
      const AssembledStoryContext(
        promptText: 'prompt',
        triggeredLorebook: [],
        estimatedTokens: 1,
        trimmedPrefix: false,
      ),
    );
    expect(value.promptText, 'prompt\nCHAPTER');
    expect(await r.filter(Stream.fromIterable(['ab', 'cd'])).join(), 'ABCD');
    await r.finish(false);
  });
  test(
    'Cancellation and script exceptions do not expose source text',
    () async {
      for (final source in [
        "api.v1.hooks.register('onGenerationRequested',()=>({stopGeneration:true}));",
        "throw Error('local test marker');",
        'while(true) {}',
      ]) {
        final r = StoryScriptRunner(false);
        addTearDown(r.dispose);
        await expectLater(
          r.start([
            StoryScript(id: 'id', name: 'name', source: source, enabled: true),
          ], doc),
          throwsA(
            isA<NovelAiTextException>().having(
              (e) => e.message,
              'sanitized',
              isNot(contains('local test marker')),
            ),
          ),
        );
      }
    },
  );
}
