import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

const _config = StoryGenerationConfig(model: NaiTextModel.xialong);
const _story = '月亮落进了海里。\n她在码头等了一整夜。';
const _next = '晨雾散去，一条小船靠岸了。';
const _stop =
    'data: {"id":"cmpl-fixture","object":"text_completion","model":"xialong-v1",'
    '"choices":[{"index":0,"text":"","logprobs":null,"finish_reason":"stop"}]}\r\n\r\n'
    'data: [DONE]\r\n\r\n';

String _chunks(List<String> chunks) => [
  for (final text in chunks)
    'data: ${jsonEncode({
      'choices': [
        {'text': text},
      ],
    })}\n\n',
  _stop,
].join();

class _StoryMemory extends StorageService {
  final saved = <String>[];

  @override
  Future<AppPersistedState> load() => throw StateError('No disk access');

  @override
  Future<void> save(AppPersistedState state) async {
    saved.add(jsonEncode(state.stories.map((s) => s.toJson()).toList()));
  }
}

// Keep the controller signed out. Only the mock transport receives a dummy
// token, while the production request encoder and stream decoder both run.
class _MockText extends NovelAiTextService {
  _MockText(http.Client client, {super.zh})
    : super(client: client, textBaseUrl: 'https://fixture.invalid');

  @override
  Stream<String> generateStream({
    required String token,
    required String input,
    required StoryGenerationConfig config,
  }) => super.generateStream(token: 'mock', input: input, config: config);
}

class _Session {
  _Session(
    List<String> responses, {
    String text = _story,
    String contentType = 'text/event-stream',
    bool zh = true,
  }) {
    final client = MockClient.streaming((request, body) async {
      final index = paths.length;
      paths.add(request.url.path);
      payloads.add(
        jsonDecode(await body.bytesToString()) as Map<String, dynamic>,
      );
      if (index >= responses.length) throw StateError('Unexpected retry');
      await beforeResponse?.call();
      // Fragment both framing and individual multi-byte characters.
      final bytes = utf8.encode(responses[index]);
      return http.StreamedResponse(
        Stream<List<int>>.fromIterable(bytes.map((byte) => [byte])),
        200,
        headers: {'content-type': contentType},
      );
    });
    addTearDown(client.close);
    service = _MockText(client, zh: zh);
    app = AppController(storage: storage, textService: service);
    addTearDown(app.dispose);
    app.importStoryText(title: '港口', content: text);
    app.updateStoryConfig(_config);
  }
  final storage = _StoryMemory();
  final paths = <String>[];
  final payloads = <Map<String, dynamic>>[];
  late final _MockText service;
  late final AppController app;
  Future<void> Function()? beforeResponse;

  String prompt(int index) => payloads[index]['prompt'] as String;
  Stream<String> stream([NaiTextModel model = NaiTextModel.xialong]) =>
      service.generateStream(
        token: '',
        input: _story,
        config: _config.copyWith(model: model),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Empty Xialong stop automatically resumes once and appends only new prose',
    () async {
      final session = _Session([
        _stop,
        _chunks(['晨雾散去，', '一条小船靠岸了。']),
      ]);
      final app = session.app;
      var sawRecovery = false;
      app.addListener(() {
        if (app.isGeneratingStory && app.storyGenerationNote != null) {
          sawRecovery = true;
        }
      });
      await app.continueStory();
      await Future<void>.delayed(Duration.zero);
      expect(sawRecovery, isTrue);
      expect(app.storyGenerationNote, isNull);
      expect(session.payloads.first['model'], 'xialong-v1');
      expect(session.payloads.first['stream'], isTrue);
      final first = session.prompt(0);
      expect(first, endsWith(_story));
      expect('<|user|>'.allMatches(first), hasLength(1));
      expect(app.isGeneratingStory, isFalse);
      expect(session.paths, ['/oa/v1/completions', '/oa/v1/completions']);
      final second = session.prompt(1);
      expect(second, startsWith('$first\n<|user|>\n'));
      expect('<|user|>'.allMatches(second), hasLength(2));
      expect(second.substring(first.length), contains('最后一个故事场景'));
      expect(second, endsWith('/nothink\n<|assistant|>\n<think></think>\n'));
      expect(app.storyError, isNull);
      expect(app.canResumeXialong, isFalse);
      expect(app.activeStory.content, '$_story$_next');
      expect(app.storyEvents.single.charsAdded, _next.length);
      expect(session.storage.saved.last, contains(_next));
      for (final save in session.storage.saved) {
        expect(save, isNot(contains('最后一个故事场景')));
        expect(save, isNot(contains('<|user|>')));
        expect(save, isNot(contains('/nothink')));
      }
      app.undoLastStoryContinuation();
      expect(app.activeStory.content, _story);
      expect(app.canUndoStory, isFalse);
    },
  );

  test(
    'Resume reuses guidance unless the user supplies a replacement',
    () async {
      for (final replacement in ['', 'Focus on the captain']) {
        const original = 'The ship disappeared into fog.';
        const guidance = 'Show the lantern';
        final session = _Session([
          _stop,
          _stop,
          _chunks([' A bell rang.']),
        ], text: original);
        await session.app.continueStory(guidance: guidance);
        expect(session.prompt(0), contains(guidance));
        expect(session.app.activeStory.content, original);
        expect(session.prompt(1), contains(guidance));
        expect(session.app.storyError, contains('自动接续'));
        await session.app.continueStory(guidance: replacement);
        final second = session.prompt(2);
        expect(second, contains('Continue this serial from the last scene.'));
        expect(second, contains(replacement.isEmpty ? guidance : replacement));
        if (replacement.isNotEmpty) expect(second, isNot(contains(guidance)));
        expect(session.app.activeStory.content, '$original A bell rang.');
        expect(session.paths, hasLength(3));
      }
    },
  );

  test(
    'Repeated stops do not accumulate turns or replace an earlier undo',
    () async {
      final session = _Session([_stop, _stop, _stop, _stop]);
      final app = session.app;
      const revised = '另一份结尾。';
      app.applyRewrittenStoryContent(revised);
      for (var turn = 0; turn < 3; turn++) {
        await app.continueStory();
        expect(session.paths, hasLength(turn + 2));
        expect('<|user|>'.allMatches(session.prompt(turn + 1)), hasLength(2));
        expect(app.activeStory.content, revised);
        expect(app.canResumeXialong, isTrue);
        expect(
          '<|user|>'.allMatches(session.prompt(turn)),
          hasLength(turn == 0 ? 1 : 2),
        );
      }
      app.undoLastStoryContinuation();
      expect(app.activeStory.content, _story);
      expect(app.storyEvents, isEmpty);
      expect(app.canResumeXialong, isFalse);
    },
  );

  test(
    'A cancelled request cannot arm Resume or commit its late prose',
    () async {
      for (final response in [
        _stop,
        _chunks([_next]),
      ]) {
        final session = _Session([response]);
        session.beforeResponse = () async => session.app.stopStoryGeneration();
        await session.app.continueStory();
        expect(session.paths, hasLength(1));
        expect(session.app.activeStory.content, _story);
        expect(session.app.storyEvents, isEmpty);
        expect(session.app.canResumeXialong, isFalse);
        expect(session.app.canUndoStory, isFalse);
      }
    },
  );

  test('Whitespace-only terminal frames preserve the existing story', () async {
    final session = _Session([
      _chunks([' ', '\n', '\t']),
      'data: {"error":{"message":"private"}}\n\n',
      _chunks([_next]),
    ]);
    await session.app.continueStory();
    expect(session.paths, hasLength(2));
    expect(session.app.storyError, isNotNull);
    expect(session.app.canUndoStory, isFalse);
    expect(session.app.canResumeXialong, isFalse);
    expect(session.app.activeStory.content, _story);
    await session.app.continueStory();
    expect('<|user|>'.allMatches(session.prompt(2)), hasLength(1));
    expect(session.app.activeStory.content, '$_story$_next');
  });

  test(
    'Changing text, chapter, document or model invalidates a stopped turn',
    () async {
      for (final change in ['text', 'chapter', 'story', 'model']) {
        final session = _Session([
          _stop,
          _stop,
          _chunks([_next]),
        ]);
        final app = session.app;
        await app.continueStory();
        expect(app.canResumeXialong, isTrue);
        switch (change) {
          case 'text':
            app.updateActiveStory(
              app.editStoryText(app.activeStory, '', '改写的片段。'),
            );
          case 'chapter':
            app.selectChapter(app.activeStory.book.chapters.single.id);
          case 'story':
            app.importStoryText(title: '另一份副本', content: _story);
          case 'model':
            app.updateStoryConfig(_config.copyWith(model: NaiTextModel.glm46));
        }
        expect(app.canResumeXialong, isFalse, reason: change);
        final before = app.activeStoryText;
        await app.continueStory();
        expect(session.paths, hasLength(3));
        expect('<|user|>'.allMatches(session.prompt(2)), hasLength(1));
        expect(app.activeStoryText, '$before$_next');
      }
    },
  );

  test('An edit, a profile change, or Stop before recovery suppresses the second request', () async {
    for (final action in ['edit', 'model', 'stop', 'account']) {
      final session = _Session([_stop]);
      final app = session.app;
      session.beforeResponse = () async {
        switch (action) {
          case 'edit':
            app.applyRewrittenStoryContent('夜幕降临。');
          case 'model':
            app.updateStoryConfig(_config.copyWith(model: NaiTextModel.glm46));
          case 'stop':
            app.stopStoryGeneration();
          case 'account':
            await app.logout();
        }
      };
      await app.continueStory();
      expect(session.paths, hasLength(1));
      expect(app.storyError, isNull);
      expect(app.canResumeXialong, isFalse);
      expect(app.storyEvents, isEmpty);
    }
  });

  test(
    'Whitespace from a discarded stop is never prepended to recovered prose',
    () async {
      final session = _Session([
        _chunks(['  ', '\n', '\t']),
        _chunks([_next]),
      ]);
      await session.app.continueStory();
      expect(session.app.activeStory.content, '$_story$_next');
      expect(session.paths, hasLength(2));
    },
  );

  test(
    'A shortened chapter budget and direction survive automatic recovery',
    () async {
      final session = _Session([
        _stop,
        _chunks([_next]),
      ], text: '港口的灯亮了。' * 135);
      final app = session.app;
      app.selectChapter(app.activeStory.book.chapters.single.id);
      app.updateStoryConfig(
        _config.copyWith(chapterTarget: 1000, maxLength: 400),
      );
      await app.continueStory(guidance: '让船靠岸');
      expect(session.paths, hasLength(2));
      expect(session.payloads[0]['max_tokens'], inInclusiveRange(16, 65));
      expect(
        session.payloads[1]['max_tokens'],
        session.payloads[0]['max_tokens'],
      );
      expect(session.prompt(1), contains('让船靠岸'));
      expect(session.prompt(1), contains('1000'));
      expect(app.storyConfig.maxLength, 400);
      expect(app.storyEvents, hasLength(1));
    },
  );

  test(
    'A late response and a second click in flight cannot replace an edit',
    () async {
      final session = _Session([
        _chunks([_next]),
      ]);
      final entered = Completer<void>(), release = Completer<void>();
      session.beforeResponse = () {
        entered.complete();
        return release.future;
      };
      final app = session.app;
      final pending = app.continueStory();
      await entered.future;
      await app.continueStory();
      app.updateActiveStory(app.editStoryText(app.activeStory, '', '手动改写的正文。'));
      release.complete();
      await pending;
      expect(session.paths, hasLength(1));
      expect(app.activeStory.content, '手动改写的正文。');
      expect(app.canResumeXialong, isFalse);
      expect(app.storyEvents, isEmpty);
    },
  );

  test(
    'Filtered echoes and split thinking tags do not enter the book',
    () async {
      for (final chunks in [
        ['她在码头等了', '一整夜。'],
        ['<thi', 'nk>private', '</thi', 'nk>'],
      ]) {
        final session = _Session([
          _chunks(chunks),
          _chunks([_next]),
        ]);
        await session.app.continueStory();
        expect(session.paths, hasLength(1));
        expect(session.app.storyError, isNotNull);
        expect(session.app.activeStory.content, _story);
        expect(session.app.storyEvents, isEmpty);
        expect(session.app.canResumeXialong, isTrue);
        await session.app.continueStory();
        expect(session.app.activeStory.content, '$_story$_next');
        expect(session.paths, hasLength(2));
        expect(session.storage.saved.join(), isNot(contains('private')));
      }
      final mixed = _Session([
        _chunks(['<think>private</think>', '她在码头等了', '一整夜。', _next]),
      ]);
      await mixed.app.continueStory();
      expect(mixed.app.activeStory.content, '$_story$_next');
      expect(mixed.app.canResumeXialong, isFalse);
    },
  );

  test(
    'SSE and JSON framing survive proxy headers and split Unicode bytes',
    () async {
      const sse =
          ': keep-alive\r\nid: 4\r\nevent: message\r\nretry: 900\r\n'
          'data: {"choices":[{"text":"","delta":{"content":"看见"}}]}\r\n\r\n'
          'data: {"choices":[{"delta":{"text":"🌙"}}]}\n\n'
          'data: {"choices":[],"usage":{"total_tokens":4}}\n\n'
          '$_stop'
          'data: {"choices":[{"text":"ignored"}]}\n\n';
      final frames = _Session([sse], contentType: 'application/json');
      expect(await frames.stream().toList(), ['看见', '🌙']);
      const json = '''
    {
      "choices": [{"text":"","message":{"content":[
        {"type":"reasoning","text":"private"},
        {"type":"text","text":"海"},
        {"type":"output_text","text":"浪。"}
      ]},"finish_reason":"stop"}]
    }''';
      final normal = _Session([json]);
      expect(await normal.stream().join(), '海浪。');
      final native = _Session([
        'data: {"token":"风"}\n\ndata: {"output":"声。"}\n\n',
      ]);
      expect(await native.stream(NaiTextModel.kayra).join(), '风声。');
      expect(native.paths.single, '/ai/generate-stream');
    },
  );

  test('Reasoning, length limits, empty streams and invalid frames are not early stops', () async {
    for (final response in [
      'data: {"choices":[{"delta":{"reasoning_content":"private"}}]}\n\n$_stop',
      '{"choices":[{"text":"","finish_reason":"length"}]}',
      'event: error\ndata: private\n\n',
      'data: {"error":{"message":"private"}}\n\n',
      'data: {"choices":[\n\n',
      '{"unknown":"private"}',
      'data: [DONE]\n\n',
      '',
    ]) {
      final session = _Session([response]);
      await session.app.continueStory();
      expect(session.paths, hasLength(1));
      expect(
        session.app.storyError,
        allOf(isNotNull, isNot(contains('private'))),
      );
      expect(session.app.canResumeXialong, isFalse);
      expect(session.app.activeStory.content, _story);
      expect(session.app.canUndoStory, isFalse);
      expect(session.app.storyEvents, isEmpty);
    }
  });

  test(
    'Only a stop without prose carries the typed early-stop signal',
    () async {
      final stop = _Session([_stop], zh: false);
      await expectLater(
        stop.stream().join(),
        throwsA(
          isA<NovelAiTextException>()
              .having((e) => e.stoppedBeforeText, 'stoppedBeforeText', isTrue)
              .having((e) => e.message, 'message', contains('stopped')),
        ),
      );
      final other = _Session([_stop]);
      other.app.updateStoryConfig(_config.copyWith(model: NaiTextModel.glm46));
      await other.app.continueStory();
      expect(other.app.canResumeXialong, isFalse);
      expect(other.app.activeStory.content, _story);
    },
  );
}
