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

enum GallerySortMode {
  newest(zhLabel: '最新优先', enLabel: 'Newest'),
  oldest(zhLabel: '最早优先', enLabel: 'Oldest'),
  nameAsc(zhLabel: '文件名 A-Z', enLabel: 'Name A-Z'),
  sizeDesc(zhLabel: '文件最大', enLabel: 'Largest');

  const GallerySortMode({required this.zhLabel, required this.enLabel});

  final String zhLabel;
  final String enLabel;

  String label(bool zh) => zh ? zhLabel : enLabel;
}

enum GalleryGroupMode {
  flat(zhLabel: '平铺', enLabel: 'Grid'),
  byDate(zhLabel: '按日期', enLabel: 'By Date');

  const GalleryGroupMode({required this.zhLabel, required this.enLabel});

  final String zhLabel;
  final String enLabel;

  String label(bool zh) => zh ? zhLabel : enLabel;
}

/// User-defined Gallery Collection (Album / Category) that works across both
/// Local images and Google Drive Cloud images without moving disk files.
class GalleryCollection {
  const GalleryCollection({
    required this.id,
    required this.name,
    this.colorIndex = 0,
    this.iconKey = 'folder',
    this.createdAtMs = 0,
    this.updatedAtMs = 0,
  });

  final String id;
  final String name;
  final int colorIndex;
  final String iconKey;
  final int createdAtMs;
  final int updatedAtMs;

  static const List<String> iconKeys = [
    'folder',
    'star',
    'person',
    'palette',
    'landscape',
    'book',
    'sparkles',
    'favorite',
  ];

  GalleryCollection copyWith({
    String? id,
    String? name,
    int? colorIndex,
    String? iconKey,
    int? createdAtMs,
    int? updatedAtMs,
  }) {
    return GalleryCollection(
      id: id ?? this.id,
      name: name ?? this.name,
      colorIndex: colorIndex ?? this.colorIndex,
      iconKey: iconKey ?? this.iconKey,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'colorIndex': colorIndex,
    'iconKey': iconKey,
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
  };

  factory GalleryCollection.fromJson(Map<String, dynamic> json) {
    return GalleryCollection(
      id: (json['id'] ?? '').toString().trim(),
      name: (json['name'] ?? '').toString().trim(),
      colorIndex: (json['colorIndex'] as num?)?.toInt() ?? 0,
      iconKey: (json['iconKey'] ?? 'folder').toString(),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}
