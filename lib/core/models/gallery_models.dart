import 'generation_models.dart';

class ParsedPngMeta {
  const ParsedPngMeta({
    this.title = '',
    this.source = '',
    this.software = '',
    this.generationTime = '',
    this.prompt = '',
    this.negative = '',
    this.modelLabel = '',
    this.sampler = '',
    this.width,
    this.height,
    this.steps,
    this.scale,
    this.seed,
    this.useCoords = false,
    this.characters = const [],
    this.rawComment = const {},
  });

  final String title;
  final String source;
  final String software;
  final String generationTime;
  final String prompt;
  final String negative;
  final String modelLabel;
  final String sampler;
  final int? width;
  final int? height;
  final int? steps;
  final double? scale;
  final int? seed;
  final bool useCoords;
  final List<CharacterPrompt> characters;
  final Map<String, dynamic> rawComment;

  bool get hasMetadata =>
      prompt.isNotEmpty ||
      negative.isNotEmpty ||
      source.isNotEmpty ||
      rawComment.isNotEmpty;
}

class GalleryItem {
  const GalleryItem({
    required this.path,
    required this.fileName,
    required this.folderName,
    required this.modifiedAt,
    required this.fileSize,
    this.isFavorite = false,
    this.meta,
  });

  final String path;
  final String fileName;
  final String folderName;
  final DateTime modifiedAt;
  final int fileSize;
  final bool isFavorite;
  final ParsedPngMeta? meta;

  GalleryItem copyWith({bool? isFavorite, ParsedPngMeta? meta}) {
    return GalleryItem(
      path: path,
      fileName: fileName,
      folderName: folderName,
      modifiedAt: modifiedAt,
      fileSize: fileSize,
      isFavorite: isFavorite ?? this.isFavorite,
      meta: meta ?? this.meta,
    );
  }
}
