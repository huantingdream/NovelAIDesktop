import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/story_book_actions.dart';

const _book = StoryBook(
  outline: 'Synopsis',
  volumes: [
    StoryVolume(id: 'v1', title: '第一卷'),
    StoryVolume(id: 'v2', title: 'Volume II'),
  ],
  chapters: [
    StoryChapter(id: 'intro', title: '', text: 'Prologue\n\n'),
    StoryChapter(
      id: 'a',
      title: '甲',
      text: '# 第一卷\r\n## 甲\r\n雨\r\n',
      volumeId: 'v1',
    ),
    StoryChapter(
      id: 'b',
      title: '乙',
      text: '## 乙\n风\n',
      volumeId: 'v1',
      summary: 'Wind',
      memory: 'storm',
      authorsNote: '',
    ),
    StoryChapter(
      id: 'c',
      title: 'Cloud',
      text: 'Volume II\n## Cloud\nSnow\n',
      volumeId: 'v2',
      summary: 'Clouds',
      memory: 'fog',
      authorsNote: 'quiet',
    ),
    StoryChapter(id: 'd', title: 'End', text: '## End\nDone', volumeId: 'v2'),
  ],
  deletedChapters: {'gone': 100},
  deletedVolumes: {'removed': 101},
  orderUpdatedAtMs: 77,
);

void main() {
  test(
    'manual volume and chapter can share a title without sharing headings',
    () {
      const book = StoryBook(
        volumes: [StoryVolume(id: 'v', title: 'Autumn')],
        chapters: [
          StoryChapter(
            id: 'a',
            volumeId: 'v',
            title: 'Autumn',
            text: '## Autumn\nRed leaves.\n',
          ),
          StoryChapter(
            id: 'b',
            volumeId: 'v',
            title: 'Winter',
            text: '## Winter\nSnow.\n',
          ),
        ],
      );
      final moved = StoryBookActions(book).moveChapter('b', 'v', index: 0);
      expect(moved.chapters.last.text, book.chapters.first.text);
      final renamed = StoryBookActions(book).renameVolume('v', 'Seasons');
      expect(renamed.content, book.content);
    },
  );

  test(
    'new chapters separate headings, retain exact splits and round trip',
    () {
      final start = StoryBook.fromText('hello 🌤world')
          .split('chapter-1', 3, 1);
      final added = StoryBookActions(start, now: 40).addChapter('x', ' Next ');
      expect(added.content, 'hello 🌤world\n\n## Next\n\n');
      expect(added.chapters.first.text, 'hel');
      expect(added.chapter('x')!.title, 'Next');
      expect(added.orderUpdatedAtMs, 40);
      final renamed = StoryBookActions(
        added,
        now: 41,
      ).renameChapter('x', 'Final');
      expect(renamed.content, 'hello 🌤world\n\n## Final\n\n');
      expect(renamed.chapter('x')!.updatedAtMs, 41);
      final restored = StoryBook.read(renamed.toJson(), renamed.content, 0);
      expect(restored.content, renamed.content);
      expect(restored.toJson(), renamed.toJson());
    },
  );

  test('volume changes update the exact opening line only', () {
    final renamed = StoryBookActions(
      _book,
      now: 50,
    ).renameVolume('v1', '第一卷 · 春');
    expect(renamed.chapter('a')!.text, '# 第一卷 · 春\r\n## 甲\r\n雨\r\n');
    expect(renamed.volumes.first.updatedAtMs, 102);
    expect(renamed.chapter('a')!.updatedAtMs, 102);
    final prose = _book.replaceChapter(
      _book.chapter('a')!.copyWith(text: '## 甲\r\n第一卷\r\n不是标题\r\n# 第一卷\n'),
    );
    expect(
      StoryBookActions(prose).renameVolume('v1', '秋').content,
      prose.content,
    );
    final plain = StoryBookActions(_book).renameVolume('v2', 'Volume III');
    expect(plain.chapter('c')!.text, 'Volume III\n## Cloud\nSnow\n');
    expect(plain.outline, _book.outline);
  });

  test('cross-volume move relocates both imported headings exactly once', () {
    final moved = StoryBookActions(
      _book,
      now: 8,
    ).moveChapter('c', 'v1', index: 0);
    expect(moved.chapters.map((c) => c.id), ['intro', 'c', 'a', 'b', 'd']);
    expect(moved.chapter('c')!.text, '# 第一卷\r\n## Cloud\nSnow\n');
    expect(moved.chapter('c')!.volumeId, 'v1');
    expect(moved.chapter('c')!.summary, 'Clouds');
    expect(moved.chapter('a')!.text, '## 甲\r\n雨\r\n');
    expect(moved.chapter('d')!.text, 'Volume II\n## End\nDone');
    expect(moved.orderUpdatedAtMs, 102);
    final back = StoryBookActions(moved).moveChapter('c', 'v2', index: 0);
    expect(back.content, _book.content);
    expect(_book.chapter('c')!.volumeId, 'v2');
  });

  test(
    'volume order, loose chapters and tombstones survive moves and removal',
    () {
      final moved = StoryBookActions(_book, now: 0).moveVolume('v2', 0);
      expect(moved.volumes.map((v) => v.id), ['v2', 'v1']);
      expect(moved.chapters.map((c) => c.id), ['intro', 'c', 'd', 'a', 'b']);
      expect(moved.content, contains('Done\n\n# 第一卷'));
      final removed = StoryBookActions(moved, now: 0).removeVolume('v2');
      expect(removed.content, moved.content);
      expect(removed.deletedVolumes, {'removed': 101, 'v2': 103});
      expect(removed.deletedChapters, _book.deletedChapters);
      expect(removed.chapter('c')!.volumeId, isEmpty);
      expect(removed.chapter('c')!.memory, 'fog');
      final fresh = StoryBookActions(
        removed,
        now: 0,
      ).addVolume('new', 'Volume 3');
      expect(fresh.volumes.last.updatedAtMs, 104);
      final changed = StoryBookActions(fresh, now: 0).moveChapter('c', 'new');
      expect(changed.chapters.last.id, 'c');
      expect(changed.chapters.last.volumeId, 'new');
      expect(changed.orderUpdatedAtMs, 105);
    },
  );

  test('merge keeps complete content, overrides, summaries and order', () {
    final merged = StoryBookActions(_book, now: 102).merge('b', 'c');
    expect(merged.content, _book.content);
    expect(merged.chapter('b')!.summary, 'Wind\n\nClouds');
    expect(merged.chapter('b')!.memory, 'storm\n\nfog');
    expect(merged.chapter('b')!.authorsNote, 'quiet');
    expect(merged.chapter('c'), isNull);
    expect(merged.deletedChapters, {'gone': 100, 'c': 102});
    final divided = _book.split('b', 2, 103);
    final joined = StoryBookActions(divided).merge('b', divided.chapters[3].id);
    expect(joined.content, _book.content);
    expect(joined.chapter('b')!.memory, 'storm');
    expect(joined.chapter('b')!.authorsNote, '');
  });

  test(
    'remove first keeps volume heading, inactive actions cannot corrupt book',
    () {
      final removed = StoryBookActions(_book, now: 0).removeChapter('a');
      expect(removed.chapter('b')!.text, '# 第一卷\r\n## 乙\n风\n');
      expect(removed.deletedChapters['a'], 102);
      final actions = StoryBookActions(removed);
      expect(actions.moveChapter('missing', 'v2'), same(removed));
      expect(actions.moveChapter('b', 'bad'), same(removed));
      expect(actions.addChapter('b', 'duplicate'), same(removed));
      expect(actions.addChapter('a', 'deleted id'), same(removed));
      expect(actions.addVolume('v1', 'duplicate'), same(removed));
      expect(actions.merge('b', 'd'), same(removed));
      expect(actions.removeVolume(''), same(removed));
      final one = StoryBook.fromText('only');
      expect(
        StoryBookActions(one).removeChapter(one.chapters.single.id),
        same(one),
      );
    },
  );
}
