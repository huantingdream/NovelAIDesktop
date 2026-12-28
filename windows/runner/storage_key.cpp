#include "storage_key.h"

#include <windows.h>
#include <bcrypt.h>
#include <dpapi.h>
#include <shlobj.h>

#include <memory>
#include <string>

namespace {
using Handle = std::unique_ptr<void, decltype(&::CloseHandle)>;
using Path = std::filesystem::path;
constexpr DWORD kKeyBytes = 32;

StorageKeyResult Load(const Path& path, std::vector<uint8_t>* key) {
  HANDLE raw = ::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
                             nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL,
                             nullptr);
  if (raw == INVALID_HANDLE_VALUE) {
    const DWORD error = ::GetLastError();
    return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND
               ? StorageKeyResult::kMissing
               : StorageKeyResult::kError;
  }
  Handle file(raw, ::CloseHandle);
  LARGE_INTEGER size{};
  if (!::GetFileSizeEx(file.get(), &size) || size.QuadPart <= 0 ||
      size.QuadPart > 65536) {
    return StorageKeyResult::kError;
  }
  std::vector<BYTE> data(static_cast<size_t>(size.QuadPart));
  DATA_BLOB encrypted{static_cast<DWORD>(data.size()), data.data()};
  DWORD read = 0;
  if (!::ReadFile(file.get(), data.data(), encrypted.cbData, &read, nullptr) ||
      read != encrypted.cbData) {
    return StorageKeyResult::kError;
  }
  DATA_BLOB plain{};
  if (!::CryptUnprotectData(&encrypted, nullptr, nullptr, nullptr, nullptr,
                            CRYPTPROTECT_UI_FORBIDDEN, &plain)) {
    return StorageKeyResult::kError;
  }
  const bool valid = plain.cbData == kKeyBytes;
  if (valid) key->assign(plain.pbData, plain.pbData + plain.cbData);
  SecureZeroMemory(plain.pbData, plain.cbData);
  ::LocalFree(plain.pbData);
  return valid ? StorageKeyResult::kSuccess : StorageKeyResult::kError;
}

bool Publish(const Path& path, const DATA_BLOB& encrypted) {
  // Flush in the same directory, then publish without replacing a winner
  // of a concurrent first launch. Never expose a partial key.bin.
  const Path temp = path.wstring() + L"." +
                    std::to_wstring(::GetCurrentProcessId()) + L".tmp";
  HANDLE file = ::CreateFileW(temp.c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  const bool complete =
      ::WriteFile(file, encrypted.pbData, encrypted.cbData, &written, nullptr) &&
      written == encrypted.cbData && ::FlushFileBuffers(file);
  ::CloseHandle(file);
  if (complete && ::MoveFileExW(temp.c_str(), path.c_str(),
                                 MOVEFILE_WRITE_THROUGH)) {
    return true;
  }
  const DWORD error = ::GetLastError();
  ::DeleteFileW(temp.c_str());
  return complete && (error == ERROR_ALREADY_EXISTS ||
                      error == ERROR_FILE_EXISTS);
}
}  // namespace

StorageKeyResult ReadStorageKey(bool create, std::vector<uint8_t>* key,
                                const std::string* key_id) {
  PWSTR local = nullptr;
  if (FAILED(::SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_DEFAULT,
                                    nullptr, &local))) {
    return StorageKeyResult::kError;
  }
  const Path path = Path(local) / L"huantingdream" / L"NovelAIDesktop" /
                    L"secure" / L"key.bin";
  ::CoTaskMemFree(local);
  return storage_key::ReadAt(path, create, key, key_id);
}

StorageKeyResult storage_key::ReadAt(const Path& legacy_path, bool create,
                                     std::vector<uint8_t>* key,
                                     const std::string* key_id) {
  Path path = legacy_path;
  if (key_id != nullptr) {
    if (key_id->size() != 32 ||
        key_id->find_first_not_of("0123456789abcdef") != std::string::npos) {
      return StorageKeyResult::kError;
    }
    path = legacy_path.parent_path() / ("key-" + *key_id + ".bin");
  }
  const auto existing = Load(path, key);
  if (existing != StorageKeyResult::kMissing || !create) return existing;

  std::error_code error;
  std::filesystem::create_directories(path.parent_path(), error);
  if (error) return StorageKeyResult::kError;

  BYTE raw[kKeyBytes]{};
  DATA_BLOB plain{kKeyBytes, raw};
  DATA_BLOB encrypted{};
  // DPAPI's default scope is the current Windows user, never the machine.
  const bool ok =
      ::BCryptGenRandom(nullptr, raw, kKeyBytes,
                        BCRYPT_USE_SYSTEM_PREFERRED_RNG) == 0 &&
      ::CryptProtectData(&plain, nullptr, nullptr, nullptr, nullptr,
                         CRYPTPROTECT_UI_FORBIDDEN, &encrypted);
  SecureZeroMemory(raw, sizeof(raw));
  if (!ok) return StorageKeyResult::kError;
  const bool saved = Publish(path, encrypted);
  ::LocalFree(encrypted.pbData);
  if (!saved || Load(path, key) != StorageKeyResult::kSuccess) {
    return StorageKeyResult::kError;
  }
  return StorageKeyResult::kSuccess;
}
