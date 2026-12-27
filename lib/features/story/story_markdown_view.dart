import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../core/models/story_models.dart';
import '../../core/theme/app_theme.dart';
import 'story_illustrations.dart';

part 'story_reader_drop.dart';

/// Zero-dependency, theme-aware Markdown renderer tailored for long-form
/// Chinese & bilingual stories (NovelAI Storyteller).
///
/// Supports:
/// - Headings (`#`..`####`)
/// - Paragraphs with inline `***bold italic***`, `**bold**`, `__bold__`,
///   `*italic*`, `_italic_`, `~~strike~~`, `` `code` ``
/// - Blockquotes (`> ...`) — styled as interactive action badges in RPG mode
/// - Ornamental scene dividers (`---`, `***`, `___`)
/// - Unordered (`- `, `* `) and ordered (`1. `) lists
/// - Fenced code blocks (```` ``` ````)
class StoryMarkdownView extends StatefulWidget {
  const StoryMarkdownView({
    super.key,
    required this.content,
    required this.fontPreset,
    required this.fontSize,
    required this.lineHeight,
    required this.adventureMode,
    required this.zh,
    this.scrollController,
    this.isStreaming = false,
    this.onSelectionChanged,
    this.emptyHint,
    this.illustrations = const [],
    this.illustrationBuilder,
    this.storyId = '',
    this.onDropIllustration,
  });

  final String content;
  final StoryFontPreset fontPreset;
  final double fontSize;
  final double lineHeight;
  final bool adventureMode;
  final bool zh;
  final ScrollController? scrollController;
  final bool isStreaming;
  final ValueChanged<String>? onSelectionChanged;
  final String? emptyHint;
  final List<StoryArtPosition> illustrations;
  final Widget Function(StoryArtPosition)? illustrationBuilder;
  final String storyId;
  final void Function(String illustrationId, int offset)? onDropIllustration;

  @override
  StoryMarkdownViewState createState() => StoryMarkdownViewState();

  Widget _build(
    BuildContext context,
    List<StoryMdBlock> blocks,
    StoryMarkdownViewState owner,
  ) {
    final palette = StudioPalette.of(context);
    final fg = Theme.of(context).colorScheme.onSurface;
    final primary = Theme.of(context).colorScheme.primary;
    final baseStyle = StudioFonts.storyStyle(
      preset: fontPreset,
      size: fontSize,
      height: lineHeight,
      color: fg,
    );
    final strut = StudioFonts.storyStrut(
      preset: fontPreset,
      size: fontSize,
      height: lineHeight,
    );

    if (blocks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            emptyHint ??
                (zh
                    ? '正文为空，切换到「写作」模式开始创作，或点左侧模板一键开篇。'
                    : 'Empty story. Switch to Write mode or pick a template on the left.'),
            textAlign: TextAlign.center,
            style: baseStyle.copyWith(color: palette.mutedText),
            strutStyle: strut,
          ),
        ),
      );
    }

    return SelectionArea(
      onSelectionChanged: onSelectionChanged == null
          ? null
          : (selected) {
              onSelectionChanged!(selected?.plainText ?? '');
            },
      // Do not wrap ListView.builder in an extra Scrollbar: MaterialScrollBehavior
      // already attaches one native desktop scrollbar, so wrapping would draw two.
      child: ListView.builder(
        controller: scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        itemCount: blocks.length + (isStreaming ? 1 : 0),
        itemBuilder: (ctx, index) {
          if (index >= blocks.length) {
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 24),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        zh ? '正在续写中…' : 'Continuing story…',
                        style: StudioFonts.storyStyle(
                          preset: fontPreset,
                          size: 12.5,
                          height: 1.4,
                          color: palette.mutedText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          final block = blocks[index];
          return _ReaderAnchor(
            owner: owner,
            block: block,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _buildBlock(
                    context,
                    block,
                    baseStyle: baseStyle,
                    strut: strut,
                    palette: palette,
                    primary: primary,
                    fg: fg,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBlock(
    BuildContext context,
    StoryMdBlock block, {
    required TextStyle baseStyle,
    required StrutStyle strut,
    required StudioPalette palette,
    required Color primary,
    required Color fg,
  }) {
    switch (block.kind) {
      case StoryMdBlockKind.illustration:
        return illustrationBuilder?.call(block.art!) ?? const SizedBox.shrink();
      case StoryMdBlockKind.heading:
        final scale = switch (block.level) {
          1 => 1.55,
          2 => 1.32,
          3 => 1.16,
          _ => 1.06,
        };
        final headingStyle = baseStyle.copyWith(
          fontSize: (fontSize * scale).clamp(16.0, 32.0),
          fontWeight: FontWeight.w700,
          height: 1.38,
          letterSpacing: 0.1,
        );
        return Padding(
          padding: EdgeInsets.only(
            top: block.level <= 2 ? 18 : 12,
            bottom: block.level <= 2 ? 10 : 6,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text.rich(
                TextSpan(
                  children: parseStoryInlineSpans(
                    block.text,
                    baseStyle: headingStyle,
                    palette: palette,
                    primary: primary,
                  ),
                ),
                strutStyle: StudioFonts.storyStrut(
                  preset: fontPreset,
                  size: headingStyle.fontSize ?? fontSize,
                  height: 1.38,
                ),
              ),
              if (block.level <= 2) ...[
                const SizedBox(height: 6),
                Container(
                  height: 1,
                  color: palette.hairline.withValues(alpha: 0.8),
                ),
              ],
            ],
          ),
        );

      case StoryMdBlockKind.divider:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Row(
            children: [
              Expanded(child: Container(height: 1, color: palette.hairline)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 13,
                  color: palette.mutedText.withValues(alpha: 0.7),
                ),
              ),
              Expanded(child: Container(height: 1, color: palette.hairline)),
            ],
          ),
        );

      case StoryMdBlockKind.blockquote:
        if (adventureMode) {
          return Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 10),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: primary.withValues(alpha: 0.38)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: primary,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: parseStoryInlineSpans(
                        block.text,
                        baseStyle: baseStyle.copyWith(
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                        palette: palette,
                        primary: primary,
                      ),
                    ),
                    strutStyle: strut,
                  ),
                ),
              ],
            ),
          );
        }
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
          decoration: BoxDecoration(
            color: palette.elevatedBg.withValues(alpha: 0.7),
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(8),
              bottomRight: Radius.circular(8),
            ),
            border: Border(left: BorderSide(color: primary, width: 3)),
          ),
          child: Text.rich(
            TextSpan(
              children: parseStoryInlineSpans(
                block.text,
                baseStyle: baseStyle.copyWith(
                  color: fg.withValues(alpha: 0.88),
                  fontStyle: FontStyle.italic,
                ),
                palette: palette,
                primary: primary,
              ),
            ),
            strutStyle: strut,
          ),
        );

      case StoryMdBlockKind.codeBlock:
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: palette.elevatedBg,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: palette.hairline),
          ),
          child: Text(
            block.text,
            style: StudioFonts.monoStyle(
              size: (fontSize - 2.5).clamp(11.5, 16.0),
              height: 1.55,
              color: fg,
            ),
          ),
        );

      case StoryMdBlockKind.listItem:
        return Padding(
          padding: const EdgeInsets.only(bottom: 7, left: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  block.marker.isEmpty ? '•' : block.marker,
                  style: baseStyle.copyWith(
                    color: primary,
                    fontWeight: FontWeight.w600,
                  ),
                  strutStyle: strut,
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: parseStoryInlineSpans(
                      block.text,
                      baseStyle: baseStyle,
                      palette: palette,
                      primary: primary,
                    ),
                  ),
                  strutStyle: strut,
                ),
              ),
            ],
          ),
        );

      case StoryMdBlockKind.paragraph:
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text.rich(
            TextSpan(
              children: parseStoryInlineSpans(
                block.text,
                baseStyle: baseStyle,
                palette: palette,
                primary: primary,
              ),
            ),
            strutStyle: strut,
          ),
        );
    }
  }
}

enum StoryMdBlockKind {
  illustration,
  heading,
  paragraph,
  blockquote,
  divider,
  listItem,
  codeBlock,
}

class StoryMdBlock {
  const StoryMdBlock({
    required this.kind,
    this.text = '',
    this.level = 0,
    this.marker = '',
    this.art,
    this.sourceStart = 0,
    this.sourceEnd = 0,
  });

  final StoryMdBlockKind kind;
  final String text;
  final int level;
  final String marker;
  final StoryArtPosition? art;
  // Original UTF-16 boundaries include Markdown syntax, excluding the
  // trailing line separator. They are independent of display formatting.
  final int sourceStart;
  final int sourceEnd;
}

final RegExp _headingRe = RegExp(r'^\s{0,3}(#{1,4})\s+(.+?)\s*#*\s*$');
final RegExp _dividerRe = RegExp(r'^\s{0,3}([-*_])(?:\s*\1){2,}\s*$');
final RegExp _unorderedRe = RegExp(r'^\s{0,3}[-*+]\s+(.+)$');
final RegExp _orderedRe = RegExp(r'^\s{0,3}(\d+\.)\s+(.+)$');

/// Parses raw story text into structured Markdown blocks.
List<StoryMdBlock> parseStoryMarkdownBlocks(
  String raw, {
  List<StoryArtPosition> illustrations = const [],
}) {
  final lines = raw.split('\n');
  final blocks = <StoryMdBlock>[];
  final paraLines = <String>[];
  final starts = <int>[0];
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    starts.add(starts.last + line.length + 1);
    if (line.endsWith('\r')) lines[index] = line.substring(0, line.length - 1);
  }
  var i = 0;
  var image = 0;
  int lineEnd(int line) => starts[line] + lines[line].length;
  void emitImage() {
    final placement = illustrations[image++];
    blocks.add(
      StoryMdBlock(
        kind: StoryMdBlockKind.illustration,
        art: placement,
        sourceStart: placement.offset,
        sourceEnd: placement.offset,
      ),
    );
  }

  void beforeLine() {
    while (image < illustrations.length &&
        illustrations[image].offset <= starts[i]) {
      emitImage();
    }
  }

  void flushParagraph() {
    if (paraLines.isNotEmpty) {
      if (image >= illustrations.length ||
          illustrations[image].offset >= starts[i]) {
        blocks.add(
          StoryMdBlock(
            kind: StoryMdBlockKind.paragraph,
            text: paraLines.join('\n'),
            sourceStart: starts[i - paraLines.length],
            sourceEnd: lineEnd(i - 1),
          ),
        );
      } else {
        // Only split prose. Headings, quotes, lists and fenced code stay
        // intact. Keep original CRLF coordinates until the last split.
        final first = starts[i - paraLines.length];
        final end = starts[i].clamp(first, raw.length);
        var cursor = first;
        final tokens = _inlineTokenRe
            .allMatches(raw.substring(first, end))
            .iterator;
        var more = tokens.moveNext();
        void prose(int cut) {
          final slice = raw.substring(cursor, cut);
          final text = slice.trim();
          if (text.isNotEmpty) {
            final start = cursor + slice.length - slice.trimLeft().length;
            blocks.add(
              StoryMdBlock(
                kind: StoryMdBlockKind.paragraph,
                text: text.replaceAll('\r\n', '\n'),
                sourceStart: start,
                sourceEnd: start + text.length,
              ),
            );
          }
          cursor = cut;
        }

        while (image < illustrations.length &&
            illustrations[image].offset < starts[i]) {
          var cut = safeStoryOffset(
            raw,
            illustrations[image].offset,
          ).clamp(cursor, end);
          while (more && first + tokens.current.end <= cut) {
            more = tokens.moveNext();
          }
          if (more && first + tokens.current.start < cut) {
            cut = first + tokens.current.end;
          }
          prose(cut);
          emitImage();
        }
        prose(end);
      }
      paraLines.clear();
    }
    beforeLine();
  }

  while (i < lines.length) {
    if (paraLines.isEmpty) beforeLine();
    final line = lines[i];
    final trimmed = line.trim();
    final start = starts[i];

    // Fenced code block
    if (trimmed.startsWith('```')) {
      flushParagraph();
      final codeLines = <String>[];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        codeLines.add(lines[i]);
        i++;
      }
      if (i < lines.length) i++; // skip closing fence
      blocks.add(
        StoryMdBlock(
          kind: StoryMdBlockKind.codeBlock,
          text: codeLines.join('\n'),
          sourceStart: start,
          sourceEnd: lineEnd(i - 1),
        ),
      );
      continue;
    }

    // Blank line ends current paragraph
    if (trimmed.isEmpty) {
      flushParagraph();
      i++;
      continue;
    }

    // Heading
    final hMatch = _headingRe.firstMatch(line);
    if (hMatch != null) {
      flushParagraph();
      blocks.add(
        StoryMdBlock(
          kind: StoryMdBlockKind.heading,
          level: hMatch.group(1)!.length,
          text: hMatch.group(2)!,
          sourceStart: start,
          sourceEnd: lineEnd(i),
        ),
      );
      i++;
      continue;
    }

    // Scene divider
    if (_dividerRe.hasMatch(line)) {
      flushParagraph();
      blocks.add(
        StoryMdBlock(
          kind: StoryMdBlockKind.divider,
          sourceStart: start,
          sourceEnd: lineEnd(i),
        ),
      );
      i++;
      continue;
    }

    // Blockquote (merge consecutive `>` lines)
    if (trimmed.startsWith('>')) {
      flushParagraph();
      final quoteLines = <String>[];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        final q = lines[i].trim().substring(1).trimLeft();
        quoteLines.add(q);
        i++;
      }
      blocks.add(
        StoryMdBlock(
          kind: StoryMdBlockKind.blockquote,
          text: quoteLines.join('\n'),
          sourceStart: start,
          sourceEnd: lineEnd(i - 1),
        ),
      );
      continue;
    }

    // Unordered list item
    final uMatch = _unorderedRe.firstMatch(line);
    if (uMatch != null) {
      flushParagraph();
      blocks.add(
        StoryMdBlock(
          kind: StoryMdBlockKind.listItem,
          marker: '•',
          text: uMatch.group(1)!,
          sourceStart: start,
          sourceEnd: lineEnd(i),
        ),
      );
      i++;
      continue;
    }

    // Ordered list item
    final oMatch = _orderedRe.firstMatch(line);
    if (oMatch != null) {
      flushParagraph();
      blocks.add(
        StoryMdBlock(
          kind: StoryMdBlockKind.listItem,
          marker: oMatch.group(1)!,
          text: oMatch.group(2)!,
          sourceStart: start,
          sourceEnd: lineEnd(i),
        ),
      );
      i++;
      continue;
    }

    paraLines.add(line);
    i++;
  }

  flushParagraph();
  // Split view can briefly display an edit ahead of the debounced model.
  while (image < illustrations.length) {
    emitImage();
  }
  return blocks;
}

final RegExp _inlineTokenRe = RegExp(
  r'`([^`\n]+)`'
  r'|\*\*\*([^\*\n]+?)\*\*\*'
  r'|\*\*([^\*\n]+?)\*\*'
  r'|__([^_\n]+?)__'
  r'|~~([^~\n]+?)~~'
  r'|\*([^\*\n]+?)\*'
  r'|(?<!\w)_([^_\n]+?)_(?!\w)',
);

/// Parses inline Markdown spans (`**bold**`, `*italic*`, `` `code` ``, `~~strike~~`).
List<InlineSpan> parseStoryInlineSpans(
  String text, {
  required TextStyle baseStyle,
  required StudioPalette palette,
  required Color primary,
}) {
  final spans = <InlineSpan>[];
  var cursor = 0;

  for (final m in _inlineTokenRe.allMatches(text)) {
    if (m.start > cursor) {
      spans.add(
        TextSpan(text: text.substring(cursor, m.start), style: baseStyle),
      );
    }

    if (m.group(1) != null) {
      // Inline code
      spans.add(
        TextSpan(
          text: ' ${m.group(1)!} ',
          style: StudioFonts.monoStyle(
            size: ((baseStyle.fontSize ?? 16) - 2).clamp(11.5, 18.0),
            color: primary,
            height: baseStyle.height ?? 1.6,
          ).copyWith(backgroundColor: palette.elevatedBg),
        ),
      );
    } else if (m.group(2) != null) {
      // Bold + italic
      spans.add(
        TextSpan(
          text: m.group(2)!,
          style: baseStyle.copyWith(
            fontWeight: FontWeight.w700,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    } else if (m.group(3) != null || m.group(4) != null) {
      // Bold
      spans.add(
        TextSpan(
          text: m.group(3) ?? m.group(4)!,
          style: baseStyle.copyWith(fontWeight: FontWeight.w700),
        ),
      );
    } else if (m.group(5) != null) {
      // Strikethrough
      spans.add(
        TextSpan(
          text: m.group(5)!,
          style: baseStyle.copyWith(
            decoration: TextDecoration.lineThrough,
            color: palette.mutedText,
          ),
        ),
      );
    } else if (m.group(6) != null || m.group(7) != null) {
      // Italic
      spans.add(
        TextSpan(
          text: m.group(6) ?? m.group(7)!,
          style: baseStyle.copyWith(
            fontStyle: FontStyle.italic,
            color: baseStyle.color?.withValues(alpha: 0.92),
          ),
        ),
      );
    }

    cursor = m.end;
  }

  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor), style: baseStyle));
  }

  return spans;
}
