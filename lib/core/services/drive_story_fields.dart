import '../models/story_models.dart';

/// Legacy snapshots could contain absolute paths from another computer.
/// Use an old cover path only to identify a row in its own snapshot. Never
/// pass such paths through to the file system or conflict dialog.
StoryDocument driveRemoteStory(StoryDocument story) {
  if (story.coverImagePath.isEmpty &&
      !story.illustrations.any((i) => i.imagePath.isNotEmpty)) {
    return story;
  }
  final json = story.toPortableJson();
  if (!story.hasExplicitBook) json.remove('book');
  return StoryDocument.fromJson(json);
}

String driveCoverId(StoryDocument story) =>
    story.coverIllustration?.id ?? story.coverIllustrationId;

bool sameDriveOriginal(StoryIllustration a, StoryIllustration b) {
  if (a.assetHash.isNotEmpty && b.assetHash.isNotEmpty) {
    return a.assetHash.toLowerCase() == b.assetHash.toLowerCase();
  }
  if (a.isCloud || b.isCloud) return a.cloudFileId == b.cloudFileId;
  return a.id == b.id && a.assetHash.isEmpty && b.assetHash.isEmpty;
}

/// Older devices can edit captions but may have only a local file path.
/// Omission of a link on the same row is not deletion of the shared original.
StoryIllustration completeDriveOriginal(
  StoryIllustration image,
  StoryIllustration? other,
) {
  if (other == null || image.id != other.id) return image;
  final same = sameDriveOriginal(image, other);
  if (!same && (image.isCloud || image.assetHash.isNotEmpty)) return image;
  final fileId = image.isCloud ? image.cloudFileId : other.cloudFileId;
  final hash = image.assetHash.isEmpty ? other.assetHash : image.assetHash;
  if (fileId == image.cloudFileId && hash == image.assetHash) return image;
  return image.copyWith(
    imagePath: same ? image.imagePath : '',
    cloudFileId: fileId,
    assetHash: hash,
  );
}

Map<String, dynamic> driveIllustrationFields(StoryIllustration image) {
  final fields = image.toJson()
    ..remove('imagePath')
    ..remove('updatedAtMs')
    ..remove('createdAtMs');
  // Copies of one original can have different Drive IDs. A verified digest
  // identifies its content across folders, devices and client versions.
  if (image.assetHash.isNotEmpty) {
    fields['assetHash'] = image.assetHash.toLowerCase();
    fields.remove('cloudFileId');
  }
  return fields;
}

/// The whole-story digest is still needed for a deletion of the entire book.
/// Chapter clocks and retired IDs must not turn a timestamp change into an edit.
Map<String, dynamic> driveStoryFields(StoryDocument story) {
  final json = story.toPortableJson()
    ..remove('coverIllustrationId')
    ..remove('coverUpdatedAtMs')
    ..remove('priorDeletionMs')
    ..remove('deletedIllustrations');
  final cover = driveCoverId(story);
  if (cover.isNotEmpty) json['coverIllustrationId'] = cover;
  if (story.illustrations.isNotEmpty) {
    final images = story.illustrations.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    json['illustrations'] = images.map(driveIllustrationFields).toList();
  }
  final book = json['book'] as Map<String, dynamic>;
  book
    ..remove('orderUpdatedAtMs')
    ..remove('metadataUpdatedAtMs')
    ..remove('deletedChapters')
    ..remove('deletedVolumes');
  for (final field in ['chapters', 'volumes']) {
    for (final row in book[field] as List) {
      (row as Map).remove('updatedAtMs');
    }
  }
  return json;
}

Map<String, dynamic> driveStoryMetadata(StoryDocument story) =>
    story.toPortableJson()
      ..remove('content')
      ..remove('book')
      ..remove('createdAtMs')
      ..remove('updatedAtMs')
      ..remove('illustrations')
      ..remove('coverIllustrationId')
      ..remove('coverUpdatedAtMs')
      ..remove('priorDeletionMs')
      ..remove('deletedIllustrations')
      ..['outline'] = story.book.outline;

Map<String, List<String>> driveStoryOrder(StoryBook book) => {
  'chapters': [for (final c in book.chapters) c.id],
  'volumes': [for (final v in book.volumes) v.id],
};
