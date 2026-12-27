part of 'story_studio_page.dart';

typedef _ArtLayout = ({
  int width,
  String alignment,
  String caption,
  StoryArtAnchor? anchor,
});

class _StoryArtLayoutDialog extends StatefulWidget {
  const _StoryArtLayoutDialog({
    required this.book,
    required this.image,
    required this.anchor,
    required this.controller,
  });

  final StoryBook book;
  final StoryIllustration image;
  final StoryArtAnchor anchor;
  final AppController controller;

  @override
  State<_StoryArtLayoutDialog> createState() => _StoryArtLayoutDialogState();
}

class _StoryArtLayoutDialogState extends State<_StoryArtLayoutDialog> {
  late int _width = widget.image.widthPercent;
  late String _alignment = widget.image.alignment;
  late final _caption = TextEditingController(text: widget.image.caption);
  StoryArtAnchor? _target;
  String _position = 'original';
  bool get zh => widget.controller.strings.zh;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  String _name(StoryChapter chapter) {
    if (chapter.title.trim().isNotEmpty) return chapter.title;
    final index = widget.book.chapters.indexOf(chapter) + 1;
    return zh ? '第 $index 章' : 'Chapter $index';
  }

  StoryChapter get _chapter =>
      widget.book.chapter(_target?.chapterId ?? widget.image.chapterId) ??
      widget.book.chapter(widget.anchor.chapterId) ??
      widget.book.chapters.last;

  Future<void> _pickChapter() async {
    final chapters = widget.book.chapters;
    final choice = await showDialog<StoryChapter>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '选择章节' : 'Select chapter'),
        content: SizedBox(
          width: 400,
          height: 350,
          child: ListView.builder(
            itemCount: chapters.length,
            itemBuilder: (context, i) {
              final chapter = chapters[i];
              return ListTile(
                selected: chapter.id == _chapter.id,
                title: Text(
                  _name(chapter),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(ctx, chapter),
              );
            },
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    _choose('end', (chapterId: choice.id, offset: -1));
  }

  void _choose(String key, StoryArtAnchor? target) {
    setState(() {
      _position = key;
      _target = target;
    });
  }

  Future<void> _pickParagraph() async {
    final chapter = _chapter;
    final lines = RegExp(r'[^\r\n]+')
        .allMatches(chapter.text)
        .where((m) => m[0]!.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return;
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '插入到以下段落之后' : 'Insert after paragraph'),
        content: SizedBox(
          width: 440,
          height: 360,
          child: ListView.builder(
            itemCount: lines.length,
            itemBuilder: (context, i) {
              final line = lines[i];
              return ListTile(
                leading: Text('${i + 1}'),
                title: Text(
                  line[0]!.trim(),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                selected: line.end == (_target?.offset ?? widget.image.offset),
                onTap: () => Navigator.pop(ctx, line.end),
              );
            },
          ),
        ),
      ),
    );
    if (mounted && result != null) {
      _choose('paragraph', (chapterId: chapter.id, offset: result));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final theme = Theme.of(context);
    final chapter = _chapter;
    final coverOnly = _target == null && widget.image.coverOnly;
    final align = switch (_alignment) {
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => Alignment.center,
    };
    final offset = _target?.offset ?? widget.image.offset;
    final position = offset < 0
        ? (zh ? '章末' : 'End')
        : (zh ? '第 $offset 个字符后' : 'After character $offset');
    Widget choice(String key, String label, StoryArtAnchor? target) =>
        ChoiceChip(
          label: Text(label),
          selected: _position == key,
          onSelected: (_) => _choose(key, target),
        );
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      title: Text(zh ? '插图位置与大小' : 'Image position and size'),
      content: SizedBox(
        width: 430,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 138,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: palette.canvasBg,
                border: Border.all(color: palette.hairline),
                borderRadius: BorderRadius.circular(10),
              ),
              child: FractionallySizedBox(
                widthFactor: _width / 100,
                alignment: align,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.04),
                    border: Border(
                      bottom: BorderSide(
                        color: theme.colorScheme.primary,
                        width: 2,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: StoryArtImage(
                      image: widget.image,
                      zh: zh,
                      cacheWidth: 640,
                      loadCloud: widget.controller.loadCloudImageBytesById,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(zh ? '宽度' : 'Width'),
                Expanded(
                  child: Slider(
                    key: const ValueKey('story-art-width'),
                    min: 10,
                    max: 100,
                    divisions: 90,
                    value: _width.toDouble(),
                    onChanged: (v) => setState(() => _width = v.round()),
                  ),
                ),
                Text(
                  '$_width%',
                  style: StudioFonts.monoStyle(
                    size: 13,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                for (final preset in const [25, 50, 75, 100])
                  ChoiceChip(
                    label: Text('$preset%'),
                    selected: _width == preset,
                    onSelected: (_) => setState(() => _width = preset),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Center(
              child: StudioSegment<String>(
                compact: true,
                selected: _alignment,
                onChanged: (value) => setState(() => _alignment = value),
                items: [
                  (
                    value: 'left',
                    icon: Icons.format_align_left_rounded,
                    label: zh ? '居左' : 'Left',
                  ),
                  (
                    value: 'center',
                    icon: Icons.format_align_center_rounded,
                    label: zh ? '居中' : 'Center',
                  ),
                  (
                    value: 'right',
                    icon: Icons.format_align_right_rounded,
                    label: zh ? '居右' : 'Right',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _caption,
              maxLines: 1,
              decoration: InputDecoration(
                isDense: true,
                labelText: zh ? '图注' : 'Caption',
                hintText: zh ? '可选' : 'Optional',
              ),
            ),
            const SizedBox(height: 6),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(
                Icons.menu_book_outlined,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              title: Text(
                coverOnly ? (zh ? '仅作封面' : 'Cover only') : _name(chapter),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                coverOnly
                    ? (zh
                          ? '选择章节也可放入正文'
                          : 'Choose a chapter to also insert in the text')
                    : offset == 0
                    ? (zh ? '章首' : 'Beginning')
                    : position,
              ),
              trailing: const Icon(Icons.unfold_more_rounded, size: 18),
              onTap: _pickChapter,
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                choice('original', zh ? '原位' : 'Original', null),
                choice('caret', zh ? '光标处' : 'Caret', widget.anchor),
                choice('start', zh ? '章首' : 'Start', (
                  chapterId: chapter.id,
                  offset: 0,
                )),
                choice('end', zh ? '章末' : 'End', (
                  chapterId: chapter.id,
                  offset: -1,
                )),
                if (chapter.text.trim().isNotEmpty)
                  ChoiceChip(
                    label: Text(zh ? '选段落' : 'Paragraph'),
                    selected: _position == 'paragraph',
                    onSelected: (_) => _pickParagraph(),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            width: _width,
            alignment: _alignment,
            anchor: _target,
            caption: _caption.text.trim(),
          )),
          child: Text(zh ? '应用' : 'Apply'),
        ),
      ],
    );
  }
}
