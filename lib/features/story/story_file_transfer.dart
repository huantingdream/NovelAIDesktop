import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app/app_controller.dart';
import '../../core/models/story_models.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/image_archive.dart';
import '../../core/services/novelai_story_files.dart';
import '../../core/services/platform_opener.dart';
import '../../core/services/story_book_files.dart';
import '../../shared/widgets/studio_controls.dart';

enum _Action { book, markdown, website, pick, story, scenario, lorebook }

// Most text transfers finish immediately. Use the existing snackbar style
// only when an illustrated book actually takes time to read or assemble.
Future<T> _bookWork<T>(
  BuildContext context,
  String label,
  Future<T> task,
) async {
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? progress;
  final timer = Timer(const Duration(milliseconds: 450), () {
    if (!context.mounted) return;
    progress = ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        duration: const Duration(minutes: 10),
        content: Row(
          children: [
            const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(label)),
          ],
        ),
      ),
    );
  });
  try {
    return await task;
  } finally {
    timer.cancel();
    if (context.mounted) progress?.close();
  }
}

const _books = XTypeGroup(
  label: 'TXT / Markdown / EPUB',
  extensions: ['txt', 'md', 'markdown', 'epub'],
  mimeTypes: [
    'text/plain',
    'text/markdown',
    'application/epub+zip',
    'application/octet-stream',
  ],
  uniformTypeIdentifiers: [
    'public.plain-text',
    'net.daringfireball.markdown',
    'org.idpf.epub-container',
    'public.data',
  ],
);

const _input = XTypeGroup(
  label: 'NovelAI',
  extensions: ['story', 'scenario', 'lorebook', 'json'],
  mimeTypes: ['application/json', 'text/plain', 'application/octet-stream'],
  uniformTypeIdentifiers: ['public.data'],
);

/// Story files are transferred manually. No API token, credential, or story
/// content is sent to a browser or server when opening this dialog.
Future<void> showStoryFileTransfer(
  BuildContext context,
  AppController controller, {
  Future<void> Function()? exportMarkdown,
  bool loreOnly = false,
  String? chapterId,
}) async {
  final t = controller.strings.t;
  final doc = controller.activeStory;
  final choice = await showDialog<_Action>(
    context: context,
    builder: (dialog) {
      Widget option(
        _Action action,
        IconData icon,
        String title, {
        bool enabled = true,
      }) => ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon, size: 18),
        title: Text(title),
        enabled: enabled,
        onTap: () => Navigator.pop(dialog, action),
      );
      return AlertDialog(
        title: Text(
          loreOnly ? t('设定集文件', 'Lorebook files') : t('故事文件', 'Story files'),
        ),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!loreOnly)
                option(
                  _Action.book,
                  Icons.download_outlined,
                  t(
                    '导出整本或单章 · TXT / Markdown / EPUB',
                    'Export book or chapter · TXT / Markdown / EPUB',
                  ),
                ),
              if (exportMarkdown != null)
                option(
                  _Action.markdown,
                  Icons.description_outlined,
                  t('导出 Markdown', 'Export Markdown'),
                ),
              option(
                _Action.pick,
                Icons.file_open_outlined,
                loreOnly
                    ? t('导入设定集文件', 'Import lorebook file')
                    : t(
                        '导入图书、官网故事、场景或设定集',
                        'Import a book, story, scenario or lorebook',
                      ),
              ),
              if (!loreOnly) ...[
                option(
                  _Action.story,
                  Icons.menu_book_outlined,
                  t('导出故事 .story', 'Export story .story'),
                ),
                option(
                  _Action.scenario,
                  Icons.text_snippet_outlined,
                  t('导出场景 .scenario', 'Export scenario .scenario'),
                ),
              ],
              option(
                _Action.lorebook,
                Icons.library_books_outlined,
                t('导出设定集 .lorebook', 'Export lorebook .lorebook'),
                enabled: doc.lorebook.isNotEmpty,
              ),
              const Divider(),
              Text(
                t(
                  '官网云端故事已加密。请在官网导出文件后导入此处，或将本地导出的文件导入官网。两端不会自动同步。',
                  'NovelAI cloud stories are encrypted. Export a file from either editor and import it in the other. There is no automatic sync.',
                ),
              ),
              const SizedBox(height: 8),
              Text(
                loreOnly
                    ? t(
                        '文件未加密，仅交换词条、关键词及启用状态，不包含高级匹配规则。',
                        'Files are unencrypted. Basic entries, keywords and activation flags transfer. Advanced matching rules do not.',
                      )
                    : t(
                        '故事和场景文件未加密，包含当前正文、记忆、作者注和基础设定集。历史分支、插图、脚本及生成参数不会转移。',
                        'Unencrypted story and scenario files include the current text, memory, author’s note and basic lorebook. History, illustrations, scripts and generation settings are omitted.',
                      ),
                style: Theme.of(dialog).textTheme.bodySmall,
              ),
              option(
                _Action.website,
                Icons.open_in_new_rounded,
                t('打开 NovelAI 官网故事库', 'Open NovelAI Stories in browser'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
        ],
      );
    },
  );
  if (!context.mounted || choice == null) return;
  if (choice == _Action.book) {
    await showBookExport(context, controller, chapterId: chapterId);
    return;
  }
  if (choice == _Action.markdown) {
    await exportMarkdown?.call();
    return;
  }
  if (choice == _Action.website) {
    try {
      if (await PlatformOpener.openUrl('https://novelai.net/stories')) return;
    } catch (_) {}
    if (context.mounted) {
      showStudioFeedback(
        context,
        t(
          '无法打开浏览器，请访问 novelai.net/stories',
          'Visit novelai.net/stories in your browser.',
        ),
      );
    }
    return;
  }
  if (choice == _Action.pick) {
    await importNovelAiStoryFile(context, controller, loreOnly: loreOnly);
    return;
  }
  if (controller.activeStory.id != doc.id) {
    showStudioFeedback(
      context,
      t('当前故事已更改，请重新导出。', 'The active story changed. Please export again.'),
    );
    return;
  }
  final kind = NovelAiFileKind.values.byName(choice.name);
  final current = controller.activeStory;
  try {
    final encoded = await compute(_encode, (current, kind));
    if (!context.mounted) return;
    final filename = ImageArchiveService.safeSegment(current.title);
    final saved = await FileTransferService.saveTextFile(
      suggestedName: '$filename.${kind.name}',
      acceptedTypeGroups: [
        XTypeGroup(
          label: 'NovelAI',
          extensions: [kind.name],
          mimeTypes: const ['application/json'],
          uniformTypeIdentifiers: const ['public.data'],
        ),
      ],
      content: encoded,
      fallbackRootDir: controller.effectiveSaveRootDir,
      mobileSubdir: 'Stories',
    );
    if (!context.mounted || saved == null) return;
    if (saved.savedToAppStorage) {
      await showSavedExportSheet(
        context,
        title: t('文件已导出', 'File exported'),
        savedPath: saved.path,
        content: encoded,
        shareSubject: current.title,
        zh: controller.strings.zh,
      );
    } else {
      showStudioFeedback(
        context,
        t(
          '文件已导出，可在 NovelAI 官网导入。',
          'File exported. Import it on the NovelAI website.',
        ),
      );
    }
  } catch (_) {
    if (context.mounted) {
      showStudioFeedback(
        context,
        t(
          '无法导出文件，请检查文件大小和保存位置。',
          'Export failed. Check the file size and save location.',
        ),
      );
    }
  }
}

String _encode((StoryDocument, NovelAiFileKind) input) =>
    NovelAiStoryFiles.encode(input.$1, input.$2);

({NovelAiFileKind kind, StoryDocument document}) _decode(
  (List<int>, String) input,
) => NovelAiStoryFiles.decode(utf8.decode(input.$1), fallbackTitle: input.$2);

Future<void> importNovelAiStoryFile(
  BuildContext context,
  AppController controller, {
  bool loreOnly = false,
  bool booksOnly = false,
}) async {
  final t = controller.strings.t;
  final selectedStory = controller.activeStory.id;
  var isBook = booksOnly;
  try {
    final file = await openFile(
      acceptedTypeGroups: [if (!loreOnly) _books, if (!booksOnly) _input],
    );
    if (file == null || !context.mounted) return;
    final name = FileTransferService.resolveDisplayName(file);
    isBook = !loreOnly && BookFileFormat.forName(name) != null;
    if (booksOnly && !isBook) throw const FormatException();
    final limit = isBook
        ? StoryBookFiles.limitFor(BookFileFormat.forName(name))
        : NovelAiStoryFiles.maxBytes;
    if (await file.length() > limit) {
      final mb = limit ~/ (1024 * 1024);
      if (context.mounted) {
        showStudioFeedback(
          context,
          t('请选择不超过 $mb MiB 的文件。', 'Choose a file up to $mb MiB.'),
        );
      }
      return;
    }
    final bytes = await file.readAsBytes();
    if (!context.mounted) return;
    final title = p.basenameWithoutExtension(name);
    if (isBook) {
      final parsed = await _bookWork(
        context,
        t('正在读取图书…', 'Reading book…'),
        compute(_readBook, (bytes, name)),
      );
      if (!context.mounted) return;
      await confirmBookImport(
        context,
        controller,
        parsed.book,
        BookFileFormat.forName(name)!,
        pictures: parsed.pictures,
        skipped: parsed.skipped,
      );
      return;
    }
    final parsed = await compute(_decode, (bytes, title));
    if (!context.mounted) return;
    final doc = parsed.document;
    final append = loreOnly || parsed.kind == NovelAiFileKind.lorebook;
    final count = doc.lorebook.length;
    if (append && count == 0) {
      showStudioFeedback(
        context,
        t('文件中没有设定集词条。', 'No lorebook entries found.'),
      );
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          append
              ? t('追加 $count 条设定？', 'Append $count lorebook entries?')
              : t('导入为新故事？', 'Import as a new story?'),
        ),
        scrollable: true,
        content: SizedBox(
          width: 410,
          child: Text(
            [
              if (append)
                t(
                  '保留当前故事已有的设定集，仅追加基础词条。高级激活规则和分类不会导入。',
                  'Keep the current lorebook and append basic entries. Advanced activation rules and categories are omitted.',
                )
              else
                t(
                  '导入当前正文、记忆、作者注和 $count 条基础设定。不会覆盖已有故事，也不会导入历史分支、脚本和生成参数。',
                  'Import the current text, memory, author’s note and $count basic lore entries. Existing stories are kept. History, scripts and generation settings are omitted.',
                ),
              if (controller.drive.syncConfig)
                t(
                  '启用 Google Drive 配置同步后，故事也会包含在同步快照中。',
                  'Google Drive configuration sync includes stories in its snapshots.',
                ),
            ].join('\n\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t('确认导入', 'Import')),
          ),
        ],
      ),
    );
    if (confirm != true || !context.mounted) return;
    if (controller.activeStory.id != selectedStory ||
        controller.isGeneratingStory) {
      showStudioFeedback(
        context,
        t(
          '故事已切换或正在生成，请稍后再导入。',
          'Story changed or generation is active. Try importing again later.',
        ),
      );
      return;
    }
    if (append) {
      final current = controller.activeStory;
      controller.updateActiveStory(
        current.copyWith(lorebook: [...current.lorebook, ...doc.lorebook]),
        immediatePersist: true,
      );
      showStudioFeedback(
        context,
        t('已追加 $count 条设定。', 'Appended $count entries.'),
      );
    } else {
      controller.restoreStory(doc);
      showStudioFeedback(context, t('已导入为新故事。', 'Imported as a new story.'));
    }
  } catch (_) {
    if (context.mounted) {
      showStudioFeedback(
        context,
        isBook
            ? t(
                '无法读取这本书。请选择 UTF-8 或 UTF-16 文本，或未加密的有效 EPUB。',
                'Could not read book. Choose UTF-8 or UTF-16 text, or a valid unencrypted EPUB.',
              )
            : t(
                '无法读取此文件。请使用官网导出的 .story、.scenario 或 .lorebook。若故事版本不兼容，可改用场景或纯文本。',
                'Could not read file. Use a .story, .scenario or .lorebook export. Try a scenario or plain text for unsupported story versions.',
              ),
      );
    }
  }
}

({ImportedBook book, List<BookPicture> pictures, int skipped}) _readBook(
  (Uint8List, String) input,
) {
  final pictures = <BookPicture>[];
  final warnings = <String>[];
  final book = StoryBookFiles.decode(
    input.$1,
    input.$2,
    pictures: pictures,
    warnings: warnings,
  );
  return (book: book, pictures: pictures, skipped: warnings.length);
}

typedef _BookOutput = ({
  String title,
  StoryBook book,
  BookFileFormat format,
  String? chapterId,
  List<BookPicture> pictures,
  bool zh,
});
Uint8List _writeBook(_BookOutput output) => StoryBookFiles.encode(
  output.title,
  output.book,
  output.format,
  chapterId: output.chapterId,
  pictures: output.pictures,
  zh: output.zh,
);

enum _ImportTarget { newBook, append }

Future<void> confirmBookImport(
  BuildContext context,
  AppController controller,
  ImportedBook incoming,
  BookFileFormat format, {
  List<BookPicture> pictures = const [],
  int skipped = 0,
}) async {
  final t = controller.strings.t;
  final cover = pictures
      .where((image) => image.cover || image.coverOnly)
      .firstOrNull;
  final artCount = pictures.where((image) => !image.coverOnly).length;
  final count = incoming.book.chapters.length;
  final volumeCount = incoming.book.volumes.length;
  var changed = false;
  while (context.mounted) {
    controller.flushStoryEdits?.call();
    final current = controller.activeStory;
    final total = current.book.chapters.length;
    final canAppend = total + count <= StoryBookFiles.maxChapters;
    final target = await showDialog<_ImportTarget>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('导入图书', 'Import book')),
        scrollable: true,
        content: SizedBox(
          width: 390,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(
                incoming.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(dialog).textTheme.titleMedium,
              ),
              Text(
                t(
                  '共 $volumeCount 卷、$count 章。',
                  '$volumeCount volumes · $count chapters',
                ),
              ),
              if (format == BookFileFormat.epub)
                Row(
                  children: [
                    if (cover != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.memory(
                          cover.bytes,
                          width: 48,
                          height: 64,
                          cacheWidth: 192,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.medium,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.image_outlined),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Text(
                        cover == null
                            ? t(
                                '无封面 · $artCount 张正文插图',
                                'No cover · $artCount inline images',
                              )
                            : t(
                                '含封面 · $artCount 张正文插图',
                                'Cover included · $artCount inline images',
                              ),
                      ),
                    ),
                  ],
                ),
              if (skipped > 0)
                Text(
                  t(
                    '有 $skipped 处图片缺失、超限或格式不支持，导入时将跳过。',
                    'Skipping $skipped missing, oversized or unsupported images.',
                  ),
                  style: TextStyle(color: Theme.of(dialog).colorScheme.error),
                ),
              if (changed)
                Text(
                  t(
                    '当前书已更新，请核对新的追加位置。',
                    'The current book changed. Review the new destination.',
                  ),
                  style: TextStyle(color: Theme.of(dialog).colorScheme.error),
                ),
              if (canAppend) ...[
                Text(
                  t(
                    '可追加到《${current.title}》末尾，保留已有的 $total 章。',
                    'Append to the end of “${current.title}” and keep all $total existing chapters.',
                  ),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ] else
                Text(
                  t(
                    '追加后将超过 8000 章，请导入为新书。',
                    'Appending would exceed 8,000 chapters. Import as a new book.',
                  ),
                ),
              if (format == BookFileFormat.epub)
                Text(
                  t(
                    '按阅读顺序保留正文和插图，忽略原书排版和脚本。',
                    'Keeps text and images in reading order. Layout and scripts are omitted.',
                  ),
                ),
              if (canAppend &&
                  cover != null &&
                  current.coverIllustration != null)
                Text(
                  t(
                    '追加时保留当前书封面，导入的封面作为插图。',
                    'Appending keeps the current cover and includes the incoming cover as an illustration.',
                  ),
                ),
              if (controller.drive.syncConfig)
                Text(
                  t(
                    'Google Drive 故事同步会包含正文、封面和插图原图。',
                    'Google Drive story sync includes the text, cover and original illustrations.',
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
          if (canAppend)
            OutlinedButton(
              onPressed: () => Navigator.pop(dialog, _ImportTarget.append),
              child: Text(t('追加到当前书', 'Append to current book')),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, _ImportTarget.newBook),
            child: Text(t('导入为新书', 'Import as new book')),
          ),
        ],
      ),
    );
    if (target == null || !context.mounted) return;
    controller.flushStoryEdits?.call();
    if (controller.isGeneratingStory) {
      showStudioFeedback(
        context,
        t('正在生成正文，请稍后再导入。', 'Generation is active. Try importing later.'),
      );
      return;
    }
    final append = target == _ImportTarget.append;
    if (append && !identical(current, controller.activeStory)) {
      changed = true;
      continue;
    }
    final ok = await _bookWork(
      context,
      t('正在保存图书和插图…', 'Saving book and images…'),
      controller.importBookWithPictures(
        incoming,
        pictures,
        appendTo: append ? current : null,
      ),
    );
    if (!context.mounted) return;
    if (!ok) {
      if (controller.isGeneratingStory) {
        showStudioFeedback(
          context,
          t('正在生成正文，请稍后再导入。', 'Generation is active. Try importing later.'),
        );
        return;
      }
      changed = true;
      continue;
    }
    if (append) {
      showStudioFeedback(
        context,
        t(
          '已追加 $count 章，可撤销。',
          'Appended $count chapters. You can undo this change.',
        ),
      );
    } else {
      showStudioFeedback(
        context,
        t('已导入 $count 章。', 'Imported $count chapters.'),
      );
    }
    return;
  }
}

Future<void> showBookExport(
  BuildContext context,
  AppController controller, {
  String? chapterId,
}) async {
  final t = controller.strings.t;
  final zh = controller.strings.zh;
  final doc = controller.activeStory;
  final chapters = doc.book.chapters;
  if (chapters.isEmpty) return;
  if (chapterId == '') chapterId = null;
  var index = chapters.indexWhere(
    (item) => item.id == (chapterId ?? controller.activeChapterId),
  );
  if (index < 0 && chapterId == null) index = 0;
  if (index < 0) {
    showStudioFeedback(context, t('未找到该章节。', 'Chapter not found.'));
    return;
  }
  var single = chapterId != null;
  var format = BookFileFormat.markdown;
  String chapterName(int i) => chapters[i].title.trim().isNotEmpty
      ? chapters[i].title
      : t('第 ${i + 1} 章', 'Chapter ${i + 1}');
  final export = await showDialog<bool>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (dialog, rebuild) => AlertDialog(
        scrollable: true,
        title: Text(t('导出图书', 'Export book')),
        content: SizedBox(
          width: 408,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Text(
                doc.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(dialog).textTheme.titleMedium,
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: Text(
                      t(
                        '整本（${chapters.length} 章）',
                        'Full book (${chapters.length})',
                      ),
                    ),
                    selected: !single,
                    onSelected: (_) => rebuild(() => single = false),
                  ),
                  ChoiceChip(
                    label: Text(t('单章', 'One chapter')),
                    selected: single,
                    onSelected: (_) => rebuild(() => single = true),
                  ),
                ],
              ),
              if (single)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    chapterName(index),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.unfold_more_rounded),
                  onTap: () async {
                    final choice = await showDialog<int>(
                      context: dialog,
                      builder: (picker) => AlertDialog(
                        title: Text(t('选择章节', 'Select chapter')),
                        content: SizedBox(
                          width: 400,
                          height: 350,
                          child: ListView.builder(
                            itemCount: chapters.length,
                            itemBuilder: (context, i) => ListTile(
                              selected: i == index,
                              title: Text(
                                chapterName(i),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => Navigator.pop(picker, i),
                            ),
                          ),
                        ),
                      ),
                    );
                    if (dialog.mounted && choice != null) {
                      rebuild(() => index = choice);
                    }
                  },
                ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final type in BookFileFormat.values)
                    ChoiceChip(
                      label: Text(type.label),
                      selected: type == format,
                      onSelected: (_) => rebuild(() => format = type),
                    ),
                ],
              ),
              Text(
                t(
                  format == BookFileFormat.epub
                      ? '导出正文、标题、封面及所选章节的插图原图。记忆、设定集、章节摘要和历史版本仅留在应用内。'
                      : '仅导出正文与标题。要保留封面和插图，请选择 EPUB。',
                  format == BookFileFormat.epub
                      ? 'Includes text, headings, the book cover and original illustrations from the selected chapters. Memory, lore, summaries and history stay in the app.'
                      : 'Text and headings only. Choose EPUB to include the cover and illustrations.',
                ),
                style: Theme.of(dialog).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t('导出', 'Export')),
          ),
        ],
      ),
    ),
  );
  if (export != true || !context.mounted) return;
  controller.flushStoryEdits?.call();
  final current = controller.activeStory;
  if (current.id != doc.id || current.updatedAtMs != doc.updatedAtMs) {
    showStudioFeedback(
      context,
      t('故事已更改，请重新导出。', 'Story changed. Please export again.'),
    );
    return;
  }
  try {
    final selected = single ? chapters[index].id : null;
    var pictures = const <BookPicture>[];
    if (format == BookFileFormat.epub) {
      final assets = await _bookWork(
        context,
        t('正在读取封面和插图原图…', 'Loading cover and original illustrations…'),
        controller.picturesForExport(doc, chapterId: selected),
      );
      if (!context.mounted) return;
      pictures = assets.pictures;
      if (assets.missing > 0) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: Text(t('部分图片不可用', 'Some images are unavailable')),
            content: Text(
              t(
                '有 ${assets.missing} 处图片无法读取。可取消后检查原图或重新同步 Drive，也可以跳过这些图片继续导出。',
                'Could not read ${assets.missing} images. Cancel to check the originals or sync Drive again, or export without them.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(t('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(t('跳过并导出', 'Skip and export')),
              ),
            ],
          ),
        );
        if (proceed != true || !context.mounted) return;
      }
    }
    final output = (
      pictures: pictures,
      title: doc.title,
      book: doc.book,
      format: format,
      chapterId: selected,
      zh: zh,
    );
    final bytes = await _bookWork(
      context,
      t('正在生成图书文件…', 'Preparing book file…'),
      compute(_writeBook, output),
    );
    if (!context.mounted) return;
    controller.flushStoryEdits?.call();
    if (controller.activeStory.id != doc.id ||
        controller.activeStory.updatedAtMs != doc.updatedAtMs) {
      showStudioFeedback(
        context,
        t('故事已更改，请重新导出。', 'Story changed. Please export again.'),
      );
      return;
    }
    final base = ImageArchiveService.safeSegment(
      single ? chapterName(index) : doc.title,
    );
    final name = '$base.${format.extension}';
    if (DesktopPlatform.isMobile) {
      final root = DesktopPlatform.isIOS
          ? await getApplicationDocumentsDirectory()
          : await getApplicationSupportDirectory();
      final dir = Directory(p.join(root.path, 'Books'));
      await dir.create(recursive: true);
      if (!p.equals(
        await dir.resolveSymbolicLinks(),
        p.join(await root.resolveSymbolicLinks(), 'Books'),
      )) {
        throw const FileSystemException();
      }
      final file = await _uniqueBookFile(dir, name);
      await file.writeAsBytes(bytes, flush: true);
      if (!context.mounted) return;
      var opened = false;
      try {
        opened =
            await const MethodChannel('novelai_desktop/window')
                .invokeMethod<bool>('shareBook', p.basename(file.path)) ??
            false;
      } catch (_) {}
      if (context.mounted && !opened) {
        showStudioFeedback(
          context,
          t('已保存至 ${file.path}', 'Saved to ${file.path}'),
        );
      }
    } else {
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: [
          XTypeGroup(
            label: format.label,
            extensions: [format.extension],
            mimeTypes: [format.mimeType],
            uniformTypeIdentifiers: [format.uti],
          ),
        ],
      );
      if (location == null) return;
      await File(location.path).writeAsBytes(bytes, flush: true);
      if (context.mounted) {
        showStudioFeedback(
          context,
          t('已导出至 ${location.path}', 'Exported to ${location.path}'),
        );
      }
    }
  } catch (_) {
    if (context.mounted) {
      showStudioFeedback(
        context,
        t(
          format == BookFileFormat.epub
              ? '导出失败。请检查保存位置，或改为单章导出。EPUB 上限为 96 MiB。'
              : '导出失败，请检查文件大小和保存位置。',
          format == BookFileFormat.epub
              ? 'Export failed. Check the destination or export one chapter. EPUB files are limited to 96 MiB.'
              : 'Export failed. Check file size and destination.',
        ),
      );
    }
  }
}

Future<File> _uniqueBookFile(Directory folder, String name) async {
  final base = p.basenameWithoutExtension(name);
  final ext = p.extension(name);
  for (var i = 0; i < 10000; i++) {
    final file = File(p.join(folder.path, i == 0 ? name : '${base}_$i$ext'));
    try {
      return await file.create(exclusive: true);
    } on FileSystemException {
      if (!await file.exists()) rethrow;
    }
  }
  throw const FileSystemException();
}
