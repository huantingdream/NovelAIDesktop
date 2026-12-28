import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app/app_controller.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/export_file.dart';
import '../../core/services/novelai_speech_service.dart';
import '../../core/services/novelai_text_service.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/studio_controls.dart';

class StorySpeechDialog extends StatefulWidget {
  const StorySpeechDialog({
    super.key,
    required this.controller,
    required this.source,
    this.service,
  });
  final AppController controller;
  final String source;
  final NovelAiSpeechService? service;
  @override
  State<StorySpeechDialog> createState() => _StorySpeechDialogState();
}

class _StorySpeechDialogState extends State<StorySpeechDialog> {
  AppController get c => widget.controller;
  bool get zh => c.strings.zh;
  bool get _supportsPlayback =>
      DesktopPlatform.isMacOS || DesktopPlatform.isWindows;
  late final _service =
      widget.service ?? NovelAiSpeechService(textBaseUrl: c.textBaseUrl);
  late final _parts = NovelAiSpeechService.parts(widget.source);
  late final _text = TextEditingController(text: _parts.first);
  late final _seed = TextEditingController(text: c.storyConfig.speechSeed);
  late String _version = c.storyConfig.speechVersion;
  int _part = 0;
  int _attempt = 0;
  Uint8List? _audio;
  bool _busy = false;
  bool _playing = false;
  String? _notice;
  bool _noticeIsError = false;

  static const _seedPresets = [
    'Kayra',
    'Aini',
    'Orea',
    'Clio',
    'Crake',
    'Rhea',
  ];

  @override
  void dispose() {
    _attempt++;
    if (_playing) unawaited(_service.stop());
    if (widget.service == null) _service.close();
    _text.dispose();
    _seed.dispose();
    super.dispose();
  }

  void _changed() {
    setState(() {
      _audio = null;
      _notice = null;
      _noticeIsError = false;
    });
  }

  void _go(int index) {
    _parts[_part] = _text.text;
    _part = index;
    _text.text = _parts[index];
    _changed();
  }

  Future<void> _generate() async {
    if (_busy || _playing) return;
    final refreshUsage = c.captureTextUsageRefresh();
    final before = _service.generationRequests;
    setState(() {
      _busy = true;
      _notice = null;
      _noticeIsError = false;
    });
    try {
      final bytes = await _service.synthesize(
        token: c.novelAiToken,
        text: _text.text,
        seed: _seed.text,
        version: _version,
        zh: zh,
      );
      if (!mounted) return;
      _audio = bytes;
      c.updateStoryConfig(
        c.storyConfig.copyWith(
          speechSeed: _seed.text.trim(),
          speechVersion: _version,
        ),
      );
      if (!_supportsPlayback) {
        _notice = zh
            ? '语音已生成，请点击「分享 / 保存 MP3」收听。'
            : 'Audio ready. Use Share / Save MP3 to listen.';
        _noticeIsError = false;
      }
    } on NovelAiTextException catch (e) {
      if (mounted) {
        _notice = e.message;
        _noticeIsError = true;
      }
    } catch (_) {
      if (mounted) {
        _notice = zh
            ? '未能获取语音，请检查网络与文本接口。'
            : 'Could not get audio. Check your connection and text endpoint.';
        _noticeIsError = true;
      }
    } finally {
      if (_service.generationRequests > before) refreshUsage();
      if (mounted) setState(() => _busy = false);
    }
    if (mounted && _supportsPlayback && _audio != null) await _play();
  }

  Future<void> _play() async {
    if (_playing || _audio == null) return;
    final attempt = ++_attempt;
    setState(() {
      _playing = true;
      _notice = null;
      _noticeIsError = false;
    });
    try {
      if (!await _service.play(_audio!)) throw const FormatException();
      while (mounted && attempt == _attempt) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (!mounted || attempt != _attempt || !await _service.isPlaying()) {
          break;
        }
      }
    } catch (_) {
      if (mounted && attempt == _attempt) {
        _notice = zh
            ? '系统无法播放，可保存 MP3 后收听。'
            : 'Playback failed. Save the MP3 to listen externally.';
        _noticeIsError = true;
      }
    } finally {
      if (mounted && attempt == _attempt) setState(() => _playing = false);
    }
  }

  Future<void> _stop() async {
    _attempt++;
    await _service.stop();
    if (mounted) setState(() => _playing = false);
  }

  Future<void> _save() async {
    final bytes = _audio;
    if (bytes == null) return;
    try {
      final name = 'NovelAI-${DateTime.now().millisecondsSinceEpoch}.mp3';
      if (DesktopPlatform.isMobile) {
        final root = DesktopPlatform.isIOS
            ? await getApplicationDocumentsDirectory()
            : await getApplicationSupportDirectory();
        final dir = Directory(p.join(root.path, 'Books'));
        await dir.create(recursive: true);
        final file = await ExportFile.create(p.join(dir.path, name), bytes);
        var shared = false;
        try {
          shared =
              await const MethodChannel('novelai_desktop/window')
                  .invokeMethod<bool>('shareBook', p.basename(file.path)) ??
              false;
        } catch (_) {}
        if (mounted) {
          setState(() {
            _noticeIsError = false;
            _notice = shared
                ? (zh ? '已打开系统分享面板' : 'Opened share sheet')
                : (zh ? '已保存至 ${file.path}' : 'Saved to ${file.path}');
          });
        }
        return;
      }
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'MP3',
            extensions: ['mp3'],
            mimeTypes: ['audio/mpeg'],
            uniformTypeIdentifiers: ['public.mp3'],
          ),
        ],
      );
      if (location == null) return;
      await ExportFile.selected(location.path, bytes);
      if (mounted) {
        setState(() {
          _noticeIsError = false;
          _notice = zh ? '已保存至 ${location.path}' : 'Saved to ${location.path}';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _noticeIsError = true;
          _notice = zh
              ? '无法保存 MP3，请检查写入权限。'
              : 'Could not save MP3. Check write access.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !_playing && !_busy;
    final palette = StudioPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final overLimit = _text.text.length > NovelAiSpeechService.maxCharacters;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(16),
      title: Text(zh ? 'NovelAI 语音朗读' : 'NovelAI Text to Speech'),
      content: SizedBox(
        width: 500,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Text(
              zh ? '仅发送当前朗读片段至 NovelAI 生成语音，此处的临时修改不会影响故事正文。' : 'Only this excerpt is sent to NovelAI. Edits here leave your story unchanged.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (!_supportsPlayback)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: palette.elevatedBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: palette.hairline),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 15,
                      color: palette.mutedText,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        zh ? '移动端暂不支持内置播放，生成后可通过系统分享保存或收听 MP3。' : 'In-app playback is desktop-only. Share or save the MP3 after generating.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            if (_parts.length > 1)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    onPressed: enabled && _part > 0
                        ? () => _go(_part - 1)
                        : null,
                    tooltip: zh ? '上一段' : 'Previous part',
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    '${_part + 1} / ${_parts.length}',
                    style: StudioFonts.monoStyle(
                      size: 12,
                      weight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                  IconButton(
                    onPressed: enabled && _part + 1 < _parts.length
                        ? () => _go(_part + 1)
                        : null,
                    tooltip: zh ? '下一段' : 'Next part',
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            TextField(
              controller: _text,
              enabled: enabled,
              minLines: 3,
              maxLines: 7,
              onChanged: (_) => _changed(),
              decoration: InputDecoration(
                labelText: zh ? '朗读片段' : 'Excerpt',
                counterText:
                    '${_text.text.length} / ${NovelAiSpeechService.maxCharacters}',
                errorText: overLimit
                    ? (zh ? '超出单次最大字数限制' : 'Exceeds character limit')
                    : null,
              ),
            ),
            AbsorbPointer(
              absorbing: !enabled,
              child: StudioSegment<String>(
                items: const [
                  (value: 'v1', label: 'TTS v1', icon: null),
                  (value: 'v2', label: 'TTS v2', icon: null),
                ],
                selected: _version,
                onChanged: (v) {
                  _version = v;
                  _changed();
                },
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                TextField(
                  controller: _seed,
                  enabled: enabled,
                  onChanged: (_) => _changed(),
                  decoration: InputDecoration(
                    labelText: zh ? '音色种子' : 'Voice Seed',
                    hintText: 'Kayra',
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in _seedPresets)
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: enabled
                            ? () {
                                _seed.text = preset;
                                _changed();
                              }
                            : null,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _seed.text.trim() == preset
                                ? palette.accentSoft
                                : palette.inputBg,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: _seed.text.trim() == preset
                                  ? scheme.primary
                                  : palette.hairline,
                            ),
                          ),
                          child: Text(
                            preset,
                            style: StudioFonts.monoStyle(
                              size: 11,
                              color: _seed.text.trim() == preset
                                  ? scheme.primary
                                  : palette.mutedText,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_notice != null)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: _noticeIsError
                      ? scheme.error.withValues(alpha: 0.12)
                      : scheme.secondary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _noticeIsError
                        ? scheme.error.withValues(alpha: 0.45)
                        : scheme.secondary.withValues(alpha: 0.45),
                  ),
                ),
                child: SelectableText(
                  _notice!,
                  style: TextStyle(
                    fontSize: 12,
                    color: _noticeIsError ? scheme.error : scheme.onSurface,
                  ),
                ),
              ),
            if (_audio != null)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_supportsPlayback)
                    FilledButton.icon(
                      onPressed: _playing ? _stop : _play,
                      icon: Icon(
                        _playing
                            ? Icons.stop_rounded
                            : Icons.play_arrow_rounded,
                        size: 18,
                      ),
                      label: Text(
                        _playing
                            ? (zh ? '停止' : 'Stop')
                            : (zh ? '重播' : 'Replay'),
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: _save,
                    icon: Icon(
                      DesktopPlatform.isMobile
                          ? Icons.ios_share_rounded
                          : Icons.download_outlined,
                      size: 17,
                    ),
                    label: Text(
                      DesktopPlatform.isMobile
                          ? (zh ? '分享 / 保存 MP3' : 'Share / Save MP3')
                          : (zh ? '保存 MP3' : 'Save MP3'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(zh ? '关闭' : 'Close'),
        ),
        if (_audio == null)
          FilledButton(
            onPressed:
                enabled &&
                    _text.text.trim().isNotEmpty &&
                    !overLimit &&
                    _seed.text.trim().isNotEmpty
                ? _generate
                : null,
            child: Text(zh ? '生成语音' : 'Generate Speech'),
          ),
      ],
    );
  }
}
