#ifndef RUNNER_STORAGE_KEY_H_
#define RUNNER_STORAGE_KEY_H_

#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

enum class StorageKeyResult { kSuccess, kMissing, kError };

// Only kMissing permits first-time provisioning. Never replace a damaged key.
// A null ID selects the original installation key. A recovery ID always
// selects a separate file, even when the original key can no longer be read.
StorageKeyResult ReadStorageKey(bool create, std::vector<uint8_t>* key,
                                const std::string* key_id = nullptr);

namespace storage_key {
// Tests use an isolated temporary directory; the platform channel always
// uses the fixed LocalAppData location resolved by ReadStorageKey.
StorageKeyResult ReadAt(const std::filesystem::path& legacy_path, bool create,
                        std::vector<uint8_t>* key,
                        const std::string* key_id = nullptr);
}  // namespace storage_key

#endif  // RUNNER_STORAGE_KEY_H_
