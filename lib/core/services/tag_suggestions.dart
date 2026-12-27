import 'dart:convert';

import 'package:flutter/services.dart' show TextEditingValue, TextSelection;
import 'package:http/http.dart' as http;

import '../models/generation_models.dart';

/// Only the active tag is eligible for a lookup. The full draft stays in
/// the editor, including any Text: caption and surrounding weighting syntax.
class TagFragment {
  const TagFragment._(this.query, this.start, this.end);

  final String query;
  final int start;
  final int end;

  static final _boundary = RegExp(r'::|[,，、\r\n|{}\[\]]');
  static final _text = RegExp(r'(?:^|[\s,，])text\s*:', caseSensitive: false);
  static final _tag = RegExp(r"^[\p{L}\p{N}_+'()& -]+$", unicode: true);
  static final _cjk = RegExp(r'[\u3040-\u30ff\u3400-\u9fff]');

  String get language => _cjk.hasMatch(query) ? 'jp' : 'en';

  static TagFragment? atCursor(TextEditingValue value) {
    final cursor = value.selection.extentOffset;
    final text = value.text;
    if (!value.selection.isCollapsed ||
        cursor <= 0 ||
        cursor > text.length ||
        !value.composing.isCollapsed) {
      return null;
    }
    final prefix = text.substring(0, cursor);
    if (_text.hasMatch(prefix)) return null;
    var start = _boundary.allMatches(prefix).lastOrNull?.end ?? 0;
    final end =
        _boundary.allMatches(text, cursor).firstOrNull?.start ?? text.length;
    final part = text.substring(start, end);
    start += part.length - part.trimLeft().length;
    if (start >= cursor) return null;
    final action = RegExp(r'^(source|target|mutual)#')
        .firstMatch(part.trimLeft());
    start += action?.end ?? 0;
    if (start >= cursor) return null;
    final raw = text.substring(start, end).trimRight();
    final query = text.substring(start, cursor).trimRight();
    if (raw.length > 56 ||
        !_tag.hasMatch(raw) ||
        raw.split(RegExp(r'\s+')).length > 5 ||
        (query.length < 2 && !_cjk.hasMatch(query))) {
      return null;
    }
    return TagFragment._(query, start, start + raw.length);
  }

  TextEditingValue replace(TextEditingValue value, String tag) =>
      TextEditingValue(
        text: value.text.replaceRange(start, end, tag),
        selection: TextSelection.collapsed(offset: start + tag.length),
      );
}

class TagSuggestion {
  const TagSuggestion(this.tag, this.confidence, this.count);
  final String tag;
  final double confidence;
  final int count;
}

/// Memory-only cache for one authenticated session. The controller clears it
/// on account, endpoint, or preference changes, including pending responses.
class TagSuggestionService {
  TagSuggestionService({this._client});

  http.Client? _client;
  final _cache = <Uri, List<TagSuggestion>>{};
  final _pending = <Uri, Future<List<TagSuggestion>>>{};
  int _revision = 0;
  int get revision => _revision;

  void clear() {
    _revision++;
    _pending.clear();
    _cache.clear();
  }

  void dispose() {
    clear();
    _client?.close();
  }

  Future<List<TagSuggestion>> suggest({
    required String imageBaseUrl,
    required String token,
    required NaiModel model,
    required TagFragment fragment,
  }) async {
    final base = Uri.tryParse(imageBaseUrl.trim());
    if (token.trim().isEmpty ||
        base == null ||
        base.host.isEmpty ||
        (base.scheme != 'https' && base.scheme != 'http') ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      return const [];
    }
    final uri = base.replace(
      path:
          '${base.path.replaceFirst(RegExp(r'/+$'), '')}/ai/generate-image/suggest-tags',
      queryParameters: {
        'model': model.id,
        'prompt': fragment.query,
        'lang': fragment.language,
      },
    );
    final cached = _cache.remove(uri);
    if (cached != null) return _cache[uri] = cached;
    return _pending.putIfAbsent(uri, () => _load(uri, token));
  }

  Future<List<TagSuggestion>> _load(Uri uri, String token) async {
    final revision = _revision;
    try {
      final tags = await _fetch(uri, token).timeout(const Duration(seconds: 5));
      if (_revision != revision) return const [];
      if (_cache.length >= 96) _cache.remove(_cache.keys.first);
      return _cache[uri] = tags;
    } catch (_) {
      // HTTP errors can include the query string. Keep failures out of
      // diagnostics and allow the editor to keep working offline.
      return const [];
    } finally {
      if (_revision == revision) _pending.remove(uri);
    }
  }

  Future<List<TagSuggestion>> _fetch(Uri uri, String token) async {
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer ${token.trim()}'
      ..headers['Accept'] = 'application/json';
    final response = await (_client ??= http.Client()).send(request);
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      throw const FormatException();
    }
    final data = jsonDecode(utf8.decode(await response.stream.toBytes()));
    final rows = data is Map ? data['tags'] : data;
    if (rows is! List) throw const FormatException();
    final seen = <String>{};
    final tags = <TagSuggestion>[];
    for (final row in rows.whereType<Map>()) {
      final raw = row['tag'];
      if (raw is! String) continue;
      final name = raw.trim();
      if (name.isEmpty ||
          name.length > 128 ||
          name.contains(RegExp(r'[\r\n,]')) ||
          !seen.add(name.toLowerCase())) {
        continue;
      }
      final confidence = row['confidence'];
      final count = row['count'];
      tags.add(
        TagSuggestion(
          name,
          confidence is num && confidence.isFinite
              ? confidence.clamp(0, 1).toDouble()
              : 0,
          count is int && count > 0 ? count : 0,
        ),
      );
      if (tags.length == 12) break;
    }
    return List.unmodifiable(tags);
  }
}
