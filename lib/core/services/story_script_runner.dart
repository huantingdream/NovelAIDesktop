import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:gg_quickjs/gg_quickjs.dart';
import 'package:uuid/uuid.dart';

import '../models/story_script.dart';
import '../models/story_models.dart';
import 'novelai_text_service.dart';

class StoryScriptLogEntry {
  const StoryScriptLogEntry({
    required this.scriptName,
    required this.level,
    required this.message,
    required this.timestampMs,
  });

  final String scriptName;
  final String level; // 'log' | 'warn' | 'error'
  final String message;
  final int timestampMs;
}

/// Per-generation workers. No timers, network, modules, file system,
/// credentials or Dart callbacks are granted to script code.
class StoryScriptRunner {
  StoryScriptRunner(this.zh);
  final bool zh;
  final _workers = <JsIsolateRuntime>[];
  final _workerNames = <String>[];
  final _registered = <String>{};
  final _logs = <StoryScriptLogEntry>[];

  List<StoryScriptLogEntry> get logs => List.unmodifiable(_logs);

  static final List<StoryScriptLogEntry> _recentLogs = [];
  static List<StoryScriptLogEntry> get recentLogs =>
      List.unmodifiable(_recentLogs);
  static void clearRecentLogs() => _recentLogs.clear();
  static const _maxRecentLogs = 60;
  // Omitted passages cannot be checked against a script that rewrites the
  // assembled input. Do not send the unfiltered manuscript to a recap API.
  bool get transformsContext =>
      _registered.contains('onDocumentConvertedToText') ||
      _registered.contains('onBeforeContextBuild') ||
      _registered.contains('onContextBuilt');

  final _held = <List<String>>[];
  final _continuityId = const Uuid().v4();
  String _model = '';
  String? adventureInput;
  String adventureMode = 'action';
  static const _deadline = Duration(seconds: 2);
  static const _compileDeadline = Duration(seconds: 4);
  static const _runtimeOptions = JsRuntimeOptions(
    memoryLimit: 24 * 1024 * 1024,
    maxStackSize: 384 * 1024,
    timeout: Duration(milliseconds: 700),
  );
  static const _maxText = 1024 * 1024;
  static final _compiledCache = <String, String>{};
  static const _maxCompiledCache = 64;
  static const _init = r"""
    const callbacks = new Map();
    const _logs = [];
    const _pushLog = (level, args) => {
      if (_logs.length >= 64) _logs.shift();
      const text = args.map((v) => {
        if (typeof v === 'string') return v;
        try { return JSON.stringify(v); } catch (_) { return String(v); }
      }).join(' ').slice(0, 240);
      _logs.push({level, text});
    };
    const api = Object.freeze({v1: Object.freeze({
      hooks: {register: (name, fn) => {
        if (!['onScriptsLoaded','onTextAdventureInput','onGenerationRequested',
              'onDocumentConvertedToText','onBeforeContextBuild','onContextBuilt',
              'onResponse','onGenerationEnd'].includes(name)
            || typeof fn !== 'function') throw new Error('Unsupported hook');
        callbacks.set(name,fn);
        return () => { if(callbacks.get(name)===fn) callbacks.delete(name); };
      }},
      log: (...a) => _pushLog('log', a),
      error: (...a) => _pushLog('error', a),
      warn: (...a) => _pushLog('warn', a),
      document: {
        scan: async () => draft.content.split('\n').map((text,i)=>({sectionId:i+1,text})),
        text: async ()=>draft.content,
      },
      memory: {get: async ()=>draft.memory},
      authorsNote: {get: async ()=>draft.note},
      story: {getTitle: async ()=>draft.title},
    })});
    globalThis.drainLogs = () => JSON.stringify(_logs.splice(0, _logs.length));
    globalThis.dispatchHook=async(name, params)=>{
      const fn=callbacks.get(name);
      if(!fn) return '{}';
      const delta=name==='onScriptsLoaded' ? await fn() : await fn(params);
      if(!delta || typeof delta!=='object') return '{}';
      const out={};
      for(const key of ['text','messages','seenData','stopGeneration','stopFurtherScripts',
           'inputText','mode','sections','storyText','memory','authorsNote','systemPrompt',
           'lorebookEntries','temporaryLorebookEntries','lorebookEntryOrder','contextLimitReduction']){
        if(key in delta) out[key]=delta[key];
      }
      return JSON.stringify(out);
    };
  """;

  NovelAiTextException get _error => NovelAiTextException(
    zh ? '写作脚本出错、超时或用了不支持的接口。请检查脚本，或停用后重试。' : 'A script failed, timed out or called an unsupported API. Check or disable the script and retry.',
  );

  NovelAiTextException _scriptError(String name, String stage, Object error) {
    final lower = error.toString().toLowerCase();
    final kind = error is TimeoutException || lower.contains('timeout')
        ? (zh ? '执行超时' : 'timed out')
        : (lower.contains('syntax')
              ? (zh ? '语法错误' : 'syntax error')
              : (lower.contains('unsupported')
                    ? (zh ? '使用了不支持的接口' : 'used an unsupported API')
                    : (zh ? '运行出错' : 'failed')));
    return NovelAiTextException(
      zh
          ? '写作脚本「$name」$stage$kind。请检查脚本，或停用后重试。'
          : 'Script "$name" $kind during $stage. Check or disable it and retry.',
    );
  }

  Future<void> start(
    List<StoryScript> scripts,
    StoryDocument doc, {
    String? model,
    String? action,
  }) async {
    if (scripts.isEmpty) return;
    _model = model ?? '';
    JsIsolateRuntime? compiler;
    var currentName = '';
    var currentStage = zh ? '编译' : 'compilation';
    try {
      if (doc.content.length + doc.memory.length + doc.authorsNote.length >
          _maxText) {
        throw _error;
      }
      final applicable = [
        ...scripts.where((s) => s.storyId == null),
        ...scripts.where((s) => s.storyId != null),
      ].where((s) => s.appliesTo(doc.id)).toList();
      if (applicable.length > StoryScript.maxActive) throw _error;

      for (final script in applicable) {
        currentName = script.name.trim().isEmpty
            ? script.id
            : script.name.trim();
        final cacheKey = '${script.id}\u0000${script.source}';
        var program = _compiledCache[cacheKey];
        if (program == null) {
          currentStage = zh ? '编译' : 'compilation';
          if (compiler == null) {
            // Sucrase's recursive parser needs more stack than an individual
            // hook and a more generous cold-start timeout on mobile devices.
            compiler = await JsRuntime.spawn(
              options: _runtimeOptions.copyWith(
                maxStackSize: 512 * 1024,
                timeout: _compileDeadline,
              ),
            );
            final library = await rootBundle.loadString(
              'assets/scripts/typescript.js',
            );
            await compiler.evaluate(library).timeout(_compileDeadline);
          }
          final compiled = await compiler
              .call('transpile', [script.source])
              .timeout(_compileDeadline);
          if (compiled is! String || compiled.length > _maxText) {
            throw const FormatException('Invalid compiled output');
          }
          program = compiled;
          if (_compiledCache.length >= _maxCompiledCache) {
            _compiledCache.remove(_compiledCache.keys.first);
          }
          _compiledCache[cacheKey] = program;
        }
        currentStage = zh ? '初始化' : 'initialization';
        final js = await JsRuntime.spawn(options: _runtimeOptions);
        _workers.add(js);
        _workerNames.add(currentName);
        _held.add([]);
        await js.setGlobal('draft', {
          'content': doc.content,
          'title': doc.title,
          'memory': doc.memory,
          'note': doc.authorsNote,
        });
        await js.evaluate(_init).timeout(_deadline);
        await js
            .evaluate('(async()=>{"use strict";\n$program\n})()')
            .timeout(_deadline);
        await _drainWorkerLogs(js, currentName);
      }
    } catch (e) {
      await dispose();
      if (e is NovelAiTextException) rethrow;
      if (currentName.isNotEmpty) {
        throw _scriptError(currentName, currentStage, e);
      }
      throw _error;
    } finally {
      await compiler?.dispose();
    }
    try {
      await _dispatch('onScriptsLoaded', {});
      if (action != null) {
        final result = await _dispatch('onTextAdventureInput', {
          'inputText': action.trim(),
          'rawInputText': action,
          'mode': 'action',
        });
        if (result['inputText'] is! String ||
            !const ['action', 'dialogue', 'story'].contains(result['mode'])) {
          throw _error;
        }
        adventureInput = result['inputText'];
        adventureMode = result['mode'];
      }
      await _dispatch('onGenerationRequested', {'scriptInitiated': false});
      for (final js in _workers) {
        final json = await js
            .evaluate('JSON.stringify(Array.from(callbacks.keys()))')
            .timeout(_deadline);
        _registered.addAll((jsonDecode(json as String) as List).cast<String>());
      }
    } catch (e) {
      await dispose();
      if (e is NovelAiTextException) rethrow;
      throw _error;
    }
  }

  Future<void> _drainWorkerLogs(
    JsIsolateRuntime runtime,
    String scriptName,
  ) async {
    try {
      final raw = await runtime.call('drainLogs', const []).timeout(_deadline);
      if (raw is! String || raw.isEmpty || raw == '[]') return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (final item in decoded) {
        if (item is! Map) continue;
        final level = item['level']?.toString() ?? 'log';
        final text = item['text']?.toString() ?? '';
        if (text.isEmpty) continue;
        final entry = StoryScriptLogEntry(
          scriptName: scriptName,
          level: level,
          message: text,
          timestampMs: nowMs,
        );
        _logs.add(entry);
        _recentLogs.add(entry);
        if (_recentLogs.length > _maxRecentLogs) {
          _recentLogs.removeRange(0, _recentLogs.length - _maxRecentLogs);
        }
      }
    } catch (_) {
      // Never allow diagnostics draining to break story generation.
    }
  }

  Future<Map<String, dynamic>> _call(
    JsIsolateRuntime runtime,
    String name,
    Map<String, dynamic> data,
  ) async {
    final idx = _workers.indexOf(runtime);
    final scriptName = idx >= 0 && idx < _workerNames.length
        ? _workerNames[idx]
        : '';
    late Map<String, dynamic> result;
    try {
      final json = await runtime
          .call('dispatchHook', [
            name,
            {...data, 'model': _model, 'continuityId': _continuityId},
          ])
          .timeout(_deadline);
      await _drainWorkerLogs(runtime, scriptName);
      if (json is! String || json.length > _maxText) throw _error;
      result = jsonDecode(json) as Map<String, dynamic>;
    } catch (_) {
      await _drainWorkerLogs(runtime, scriptName);
      throw _error;
    }
    if (result['stopGeneration'] == true) {
      throw NovelAiTextException(
        zh ? '写作脚本已停止本次续写。' : 'A script stopped this generation.',
      );
    }
    return result;
  }

  Future<Map<String, dynamic>> _dispatch(
    String name,
    Map<String, dynamic> args,
  ) async {
    for (final js in _workers) {
      final delta = await _call(js, name, args);
      args.addAll(delta);
      if (delta['stopFurtherScripts'] == true) break;
    }
    return args;
  }

  // Build a per-request copy so script changes cannot overwrite the story,
  // its memory, or the saved model options.
  Future<AssembledStoryContext> prepare(
    StoryDocument doc,
    StoryGenerationConfig config, {
    required String guidance,
    int? subscriptionLimit,
    bool resumeXialong = false,
  }) async {
    if (!_registered.contains('onDocumentConvertedToText') &&
        !_registered.contains('onBeforeContextBuild')) {
      return context(
        StoryContextBuilder.forGeneration(
          doc,
          config,
          guidance: guidance,
          resumeXialong: resumeXialong,
          subscriptionLimit: subscriptionLimit,
        ),
      );
    }
    final lines = doc.content.split('\n');
    if (lines.length > 50000) throw _error;
    final converted = await _dispatch('onDocumentConvertedToText', {
      'reason': 'context',
      'sections': [
        for (final (i, line) in lines.indexed)
          {'sectionId': i + 1, 'text': line},
      ],
    });
    final sections = converted['sections'];
    if (sections is! List ||
        sections.any((s) => s is! Map || s['text'] is! String)) {
      throw _error;
    }
    var story = doc.copyWith(
      content: sections.map((s) => s['text']).join('\n'),
    );
    final options = config.modelOptions;
    final active = StoryContextBuilder.forGeneration(
      story,
      config,
      guidance: guidance,
      beforeScripts: doc,
      resumeXialong: resumeXialong,
      subscriptionLimit: subscriptionLimit,
    ).triggeredLorebook.map((e) => e.id).toSet();
    final entries = {
      for (final e in story.lorebook)
        e.id: e.copyWith(enabled: active.contains(e.id), alwaysActive: true),
    };
    if (entries.values.fold<int>(0, (n, e) => n + e.content.length) >
        _maxText) {
      throw _error;
    }
    final order = entries.keys.toList();
    var system = options.systemPrompt;
    var reduction = 0;
    Map<String, dynamic> field(String text) => {
      'active': true,
      'content': text,
    };
    for (final js in _workers) {
      final changes = await _call(js, 'onBeforeContextBuild', {
        'dryRun': false,
        'memory': field(story.memory),
        'authorsNote': field(story.authorsNote),
        'storyText': field(story.content),
        'systemPrompt': field(system),
        'prefill': {'active': false, 'content': ''},
        'lorebookEntries': [
          for (final e in entries.values)
            [
              e.id,
              {'active': e.enabled, 'content': e.content},
            ],
        ],
        'lorebookEntryOrder': order,
      });
      String apply(String key, String original) {
        final delta = changes[key];
        if (delta == null) return original;
        if (delta is! Map) throw _error;
        if (delta['active'] == false) return '';
        final value = delta['content'] ?? original;
        if (value is! String) throw _error;
        return value;
      }

      story = story.copyWith(
        memory: apply('memory', story.memory),
        authorsNote: apply('authorsNote', story.authorsNote),
        content: apply('storyText', story.content),
      );
      system = apply('systemPrompt', system);
      final limit = changes['contextLimitReduction'];
      if (limit is int && limit > 0) {
        reduction += limit.clamp(0, config.model.maxContextTokens);
      }
      for (final key in [
        'lorebookEntries',
        'temporaryLorebookEntries',
        'lorebookEntryOrder',
      ]) {
        if (changes[key] != null && changes[key] is! List) throw _error;
      }
      for (final pair in changes['lorebookEntries'] ?? const []) {
        if (pair is! List || pair.length != 2 || pair.last is! Map) {
          throw _error;
        }
        final old = entries[pair.first];
        if (old == null) continue;
        final entry = pair.last as Map;
        if ((entry['content'] != null && entry['content'] is! String) ||
            (entry['active'] != null && entry['active'] is! bool)) {
          throw _error;
        }
        entries[old.id] = old.copyWith(
          content: entry['content'],
          enabled: entry['active'],
        );
      }
      for (final entry in changes['temporaryLorebookEntries'] ?? const []) {
        if (entry is! Map || entry['content'] is! String) throw _error;
        final id = entry['id'] ?? 'temp-${entries.length}';
        if (id is! String || entries.containsKey(id)) throw _error;
        entries[id] = LorebookEntry(
          id: id,
          name: entry['name']?.toString() ?? id,
          keys: const [],
          content: entry['content'],
          enabled: entry['active'] != false,
          alwaysActive: true,
        );
        order.add(id);
      }
      if (changes['lorebookEntryOrder'] case final List requested) {
        final sorted = {
          ...requested.whereType<String>().where(entries.containsKey),
          ...order,
        };
        order
          ..clear()
          ..addAll(sorted);
      }
      if (changes['stopFurtherScripts'] == true) break;
    }
    final tempConfig = config.copyWith(
      optionsByModel: {
        ...config.optionsByModel,
        config.model: StoryModelOptions(
          contextTokens: options.contextTokens,
          noteDepth: options.noteDepth,
          scanChars: options.scanChars,
          systemPrompt: system,
          rules: options.rules,
        ),
      },
    );
    final budget = StoryContextBudget.forConfig(
      tempConfig,
      subscriptionLimit: subscriptionLimit,
    ).effectiveLimit;
    return context(
      StoryContextBuilder.forGeneration(
        story.copyWith(lorebook: [for (final id in order) entries[id]!]),
        tempConfig,
        guidance: guidance,
        beforeScripts: doc,
        subscriptionLimit: (budget - reduction).clamp(1, budget),
        resumeXialong: resumeXialong,
      ),
    );
  }

  Future<AssembledStoryContext> context(AssembledStoryContext source) async {
    if (!_registered.contains('onContextBuilt') ||
        (source.trimmedPrefix && source.promptText.isEmpty)) {
      return source;
    }
    final out = await _dispatch('onContextBuilt', {
      'dryRun': false,
      'messages': [
        {'role': 'user', 'content': source.promptText},
      ],
    });
    final messages = out['messages'];
    if (messages is! List ||
        messages.isEmpty ||
        messages.any((m) => m is! Map || m['content'] is! String)) {
      throw _error;
    }
    final text = messages.map((m) => m['content']).join('\n');
    if (text.length > _maxText || text.trim().isEmpty) throw _error;
    return source.withScriptText(text);
  }

  Future<String> _response(String text, bool finalChunk) async {
    var batch = [if (text.isNotEmpty) text];
    for (int i = 0; i < _workers.length; i++) {
      if (_held[i].isNotEmpty) batch = [..._held[i], ...batch];
      final out = await _call(_workers[i], 'onResponse', {
        'text': batch,
        'final': finalChunk,
        'tokenIds': List.filled(batch.length, const <int>[]),
        'logprobs': List.filled(batch.length, const <dynamic>[]),
      });
      final value = out['text'] ?? batch;
      if (value is! List || value.any((t) => t is! String)) throw _error;
      final changed = value.cast<String>();
      final seen = out['seenData'] == false ? 0 : out['seenData'];
      if (!finalChunk && seen is int && seen >= 0 && seen < batch.length) {
        _held[i] = batch.skip(seen).toList();
        if (_held[i].length > 8192 || _held[i].join().length > _maxText) {
          throw _error;
        }
        batch = changed.take(seen).toList();
      } else {
        _held[i] = [];
        batch = changed;
      }
      if (out['stopFurtherScripts'] == true) break;
    }
    return batch.join();
  }

  Stream<String> filter(Stream<String> stream) async* {
    if (!_registered.contains('onResponse')) {
      yield* stream;
      return;
    }
    var length = 0;
    await for (final part in stream) {
      final result = await _response(part, false);
      length += result.length;
      if (length > _maxText) throw _error;
      if (result.isNotEmpty) yield result;
    }
    final tail = await _response('', true);
    if (tail.isNotEmpty) yield tail;
  }

  Future<void> finish(bool cancelled) async {
    await _dispatch('onGenerationEnd', {'cancelled': cancelled});
  }

  Future<void> dispose() async {
    for (final js in _workers) {
      await js.dispose();
    }
    _workers.clear();
    _workerNames.clear();
    _registered.clear();
    _held.clear();
  }
}
