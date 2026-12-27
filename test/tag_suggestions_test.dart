import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/tag_suggestions.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/shared/widgets/prompt_tag_field.dart';
import 'package:path/path.dart' as p;

TextEditingValue _value(String text, [int? cursor]) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: cursor ?? text.length),
);

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Editor extends AppController {
  _Editor() : super(storage: _Storage());

  @override
  bool get isLoggedIn => true;

  final queries = <String>[];
  final pending = <Completer<List<TagSuggestion>>>[];
  String draft = '';

  @override
  Future<List<TagSuggestion>> suggestTags(
    TagFragment fragment,
    NaiModel model,
  ) {
    queries.add(fragment.query);
    final result = Completer<List<TagSuggestion>>();
    pending.add(result);
    return result.future;
  }
}

Future<_Editor> _show(WidgetTester tester) async {
  final app = _Editor();
  final controller = TextEditingController(text: 'existing draft');
  addTearDown(app.dispose);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 240,
            child: ListenableBuilder(
              listenable: app,
              builder: (_, _) => PromptTagField(
                app: app,
                controller: controller,
                minLines: 2,
                maxLines: 4,
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(),
                onChanged: (text) => app.draft = text,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.showKeyboard(find.byType(TextField));
  return app;
}

void main() {
  test('Fragment replacement preserves weights, actions, random options and adjacent tags', () {
    for (final (raw, expected) in [
      ('private, 1.2::bl::, other', 'private, 1.2::blue hair::, other'),
      ('{{bl}}, other', '{{blue hair}}, other'),
      ('||bl|red||, sky', '||blue hair|red||, sky'),
      ('sky，source#bl', 'sky，source#blue hair'),
      ('sky, blon, night', 'sky, blue hair, night'),
    ]) {
      final value = _value(raw, raw.indexOf('bl') + 2);
      final part = TagFragment.atCursor(value)!;
      expect(part.query, 'bl');
      final next = part.replace(value, 'blue hair');
      expect(next.text, expected);
      expect(next.selection.extentOffset, expected.indexOf('blue hair') + 9);
    }
    for (final input in [
      'sky, ',
      't',
      'Text: hidden, dialogue',
      'https://private',
      '!macro:foo!',
      'one two three four five six',
    ]) {
      expect(TagFragment.atCursor(_value(input)), isNull);
    }
    expect(
      TagFragment.atCursor(
        _value('sky').copyWith(
          selection: const TextSelection(baseOffset: 0, extentOffset: 2),
        ),
      ),
      isNull,
    );
    expect(TagFragment.atCursor(_value('あ'))!.language, 'jp');
  });

  test('Lookup sends only the active fragment and scopes its cache to model and session', () async {
    final requests = <http.Request>[];
    final service = TagSuggestionService(
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({
            'tags': [
              {'tag': 'blue hair', 'count': 12, 'confidence': .71},
              {'tag': 'BLUE HAIR'},
              {'tag': 1},
              {'tag': ''},
            ],
          }),
          200,
        );
      }),
    );
    addTearDown(service.dispose);
    Future<List<TagSuggestion>> lookup(
      NaiModel model, {
      String token = 'fixture',
    }) => service.suggest(
      imageBaseUrl: 'https://example.invalid/proxy/',
      token: token,
      model: model,
      fragment: TagFragment.atCursor(_value('private, {blu'))!,
    );
    expect(await lookup(NaiModel.v5Curated, token: ''), isEmpty);
    final rows = await lookup(NaiModel.v5Curated);
    expect(rows.single.tag, 'blue hair');
    expect(rows.single.count, 12);
    expect(rows.single.confidence, .71);
    await lookup(NaiModel.v5Curated);
    final req = requests.single;
    expect(req.method, 'GET');
    expect(req.url.host, 'example.invalid');
    expect(req.url.path, '/proxy/ai/generate-image/suggest-tags');
    expect(req.url.queryParameters, {
      'prompt': 'blu',
      'lang': 'en',
      'model': NaiModel.v5Curated.id,
    });
    expect(req.followRedirects, isFalse);
    expect(req.headers['Authorization'], 'Bearer fixture');
    await lookup(NaiModel.v4Full);
    service.clear();
    await lookup(NaiModel.v5Curated);
    expect(requests, hasLength(3));
  });

  test(
    'Errors and cleared in-flight requests never surface remote response data',
    () async {
      final pending = Completer<http.Response>();
      var calls = 0;
      final service = TagSuggestionService(
        client: MockClient((request) async {
          calls++;
          if (calls == 1) return pending.future;
          if (calls == 2) return http.Response('private', 401);
          throw http.ClientException('private', request.url);
        }),
      );
      addTearDown(service.dispose);
      Future<List<TagSuggestion>> lookup() => service.suggest(
        imageBaseUrl: 'https://example.invalid',
        token: 'fixture',
        model: NaiModel.v4Full,
        fragment: TagFragment.atCursor(_value('blu'))!,
      );
      final first = lookup();
      final coalesced = lookup();
      service.clear();
      pending.complete(http.Response('{"tags":[{"tag":"blue"}]}', 200));
      expect(await first, isEmpty);
      expect(await coalesced, isEmpty);
      expect(calls, 1);
      expect(await lookup(), isEmpty);
      expect(await lookup(), isEmpty);
      expect(calls, 3);
    },
  );

  test('The local preference defaults on and survives a restart', () async {
    final dir = await Directory.systemTemp.createTemp('tag-preferences-');
    addTearDown(() => dir.delete(recursive: true));
    final storage = StorageService(
      customFilePath: p.join(dir.path, 'state.json'),
    );
    expect((await storage.load()).tagSuggestionsEnabled, isTrue);
    await storage.save(const AppPersistedState(tagSuggestionsEnabled: false));
    expect((await storage.load()).tagSuggestionsEnabled, isFalse);
  });

  const platforms = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.android,
    TargetPlatform.iOS,
  });
  const wait = Duration(milliseconds: 320);
  const suggestions = [
    TagSuggestion('blue', .8, 10),
    TagSuggestion('black', .7, 8),
  ];
  testWidgets(
    'Debounces user edits, drops stale results and accepts a tag by keyboard',
    (tester) async {
      final app = await _show(tester);
      final field = find.byType(TextField);
      await tester.pump(wait);
      expect(app.queries, isEmpty);
      await tester.enterText(field, 'first, r');
      await tester.enterText(field, 'first, re');
      await tester.pump(const Duration(milliseconds: 140));
      await tester.enterText(field, 'first, red');
      await tester.pump(wait);
      await tester.enterText(field, 'first, bl');
      await tester.pump(wait);
      expect(app.queries, ['red', 'bl']);
      app.pending.last.complete(suggestions);
      await tester.pump();
      app.pending.first.complete([const TagSuggestion('red', .8, 10)]);
      await tester.pump();
      expect(find.text('red'), findsNothing);
      expect(find.text('blue'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump(wait);
      expect(app.draft, 'first, black');
      expect(app.queries, hasLength(2));
      expect(find.text('blue'), findsNothing);
    },
    variant: platforms,
  );

  testWidgets(
    'Composition commits before lookup, tapping keeps the caret, disabling cancels pending results',
    (tester) async {
      final app = await _show(tester);
      final field = find.byType(TextField);
      final edit = _value('sky, bl');
      tester.testTextInput.updateEditingValue(
        edit.copyWith(composing: const TextRange(start: 5, end: 7)),
      );
      await tester.pump(wait);
      expect(app.queries, isEmpty);
      tester.testTextInput.updateEditingValue(edit);
      await tester.pump(wait);
      expect(app.queries, ['bl']);
      app.pending.single.complete(suggestions);
      await tester.pumpAndSettle();
      await tester.tap(find.text('blue'));
      await tester.pump();
      expect(app.draft, 'sky, blue');
      expect(
        tester.widget<TextField>(field).controller!.selection.extentOffset,
        9,
      );
      await tester.enterText(field, 'sky, black');
      await tester.pump(wait);
      app.setTagSuggestionsEnabled(false);
      app.pending.last.complete(suggestions);
      await tester.pump();
      expect(find.text('blue'), findsNothing);
      await tester.enterText(field, 'sky, red');
      await tester.pump(wait);
      expect(app.queries, ['bl', 'black']);
    },
    variant: platforms,
  );
}
