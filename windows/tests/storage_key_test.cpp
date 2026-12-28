#include "../runner/storage_key.h"

#include <windows.h>

#include <fstream>
#include <string>

namespace fs = std::filesystem;

namespace {
bool CheckKey(const fs::path& path) {
  using storage_key::ReadAt;
  std::vector<uint8_t> first;
  std::vector<uint8_t> next;
  if (ReadAt(path, false, &first) != StorageKeyResult::kMissing ||
      fs::exists(path) ||
      ReadAt(path, true, &first) != StorageKeyResult::kSuccess ||
      first.size() != 32 || fs::file_size(path) <= first.size() ||
      ReadAt(path, false, &next) != StorageKeyResult::kSuccess ||
      first != next) {
    return false;
  }
  next.clear();
  if (ReadAt(path, true, &next) != StorageKeyResult::kSuccess ||
      first != next) {
    return false;
  }

  // Simulate a partial file. Even create=true must leave it intact.
  std::ofstream(path, std::ios::binary | std::ios::trunc) << "broken";
  if (ReadAt(path, false, &next) != StorageKeyResult::kError ||
      ReadAt(path, true, &next) != StorageKeyResult::kError) {
    return false;
  }
  std::string content;
  std::ifstream(path, std::ios::binary) >> content;
  return content == "broken";
}

bool CheckRecovery(const fs::path& legacy) {
  using storage_key::ReadAt;
  std::vector<uint8_t> original;
  std::vector<uint8_t> next;
  if (ReadAt(legacy, true, &original) != StorageKeyResult::kSuccess) {
    return false;
  }
  const std::string first = "0123456789abcdef0123456789abcdef";
  const std::string second = "0123456789abcdef0123456789abcde0";
  const std::string invalid[] = {
      "", first.substr(1), first + "0", first.substr(1) + "A",
      first.substr(1) + "g", first.substr(1) + "\n",
      first.substr(1) + '\0', "../" + first.substr(3),
  };
  for (const auto& id : invalid) {
    if (ReadAt(legacy, true, &next, &id) != StorageKeyResult::kError ||
        ReadAt(legacy, false, &next, &id) != StorageKeyResult::kError) {
      return false;
    }
  }
  std::vector<uint8_t> recovered;
  if (ReadAt(legacy, false, &next, &first) != StorageKeyResult::kMissing ||
      ReadAt(legacy, true, &recovered, &first) != StorageKeyResult::kSuccess ||
      recovered.size() != 32 || original == recovered ||
      ReadAt(legacy, false, &next) != StorageKeyResult::kSuccess ||
      next != original) {
    return false;
  }
  // An unreadable original must not block creating a different generation.
  std::ofstream(legacy, std::ios::binary | std::ios::trunc) << "damaged";
  if (ReadAt(legacy, false, &next, &second) != StorageKeyResult::kMissing ||
      ReadAt(legacy, true, &next, &second) != StorageKeyResult::kSuccess ||
      next.size() != 32 || next == recovered || next == original ||
      ReadAt(legacy, false, &next, &first) != StorageKeyResult::kSuccess ||
      next != recovered ||
      ReadAt(legacy, true, &next) != StorageKeyResult::kError) {
    return false;
  }
  std::string content;
  std::ifstream(legacy, std::ios::binary) >> content;
  return content == "damaged";
}
}  // namespace

int main() {
  std::error_code error;
  const auto root = fs::temp_directory_path(error) /
                    (L"novelai-key-test-" +
                     std::to_wstring(::GetCurrentProcessId()));
  if (error || !fs::create_directory(root, error)) return 1;
  const bool success = CheckKey(root / L"isolated" / L"key.bin") &&
                       CheckRecovery(root / L"recovery" / L"key.bin");
  fs::remove_all(root, error);
  return success && !error ? 0 : 1;
}
