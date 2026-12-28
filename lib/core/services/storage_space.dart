/// Byte counts for disjoint on-disk groups. Reclaimable bytes are a subset
/// of retiredBytes. Image output folders are deliberately outside the scan.
class StorageSpace {
  const StorageSpace({
    this.configBytes = 0,
    this.storyBytes = 0,
    this.usageBytes = 0,
    this.backupBytes = 0,
    this.assetBytes = 0,
    this.draftBytes = 0,
    this.cacheBytes = 0,
    this.retiredBytes = 0,
    this.reclaimableBytes = 0,
    this.tombstoneCount = 0,
    this.failures = 0,
    this.storyCount = 0,
  });
  final int configBytes,
      storyBytes,
      usageBytes,
      backupBytes,
      assetBytes,
      draftBytes,
      cacheBytes,
      retiredBytes,
      reclaimableBytes,
      tombstoneCount,
      failures,
      storyCount;

  int get totalBytes =>
      configBytes +
      storyBytes +
      usageBytes +
      backupBytes +
      assetBytes +
      draftBytes +
      cacheBytes +
      retiredBytes;
}
