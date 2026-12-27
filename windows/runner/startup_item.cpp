#include "startup_item.h"

#include <windows.h>

#include <cwchar>

std::string StartupItemStatus(std::optional<bool> enable) {
#ifndef NOVELAI_RELEASE_BUILD
  return "development";
#else
  constexpr wchar_t kRun[] =
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
  constexpr wchar_t kApproval[] =
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run";
  constexpr wchar_t kName[] = L"NovelAI Desktop";
  wchar_t path[MAX_PATH + 1]{};
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH + 1);
  if (length == 0 || length > static_cast<DWORD>(MAX_PATH - 2)) return "unavailable";
  const std::wstring command = L"\"" + std::wstring(path, length) + L"\"";
  if (enable.has_value()) {
    if (*enable) {
      const auto bytes = static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t));
      if (::RegSetKeyValueW(HKEY_CURRENT_USER, kRun, kName, REG_SZ,
                            command.c_str(), bytes) != ERROR_SUCCESS) {
        return "unavailable";
      }
    } else {
      const LSTATUS removed = ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRun, kName);
      if (removed != ERROR_SUCCESS && removed != ERROR_FILE_NOT_FOUND) {
        return "unavailable";
      }
    }
  }
  wchar_t actual[MAX_PATH + 2]{};
  DWORD size = sizeof(actual);
  const LSTATUS read = ::RegGetValueW(HKEY_CURRENT_USER, kRun, kName,
                                      RRF_RT_REG_SZ, nullptr, actual, &size);
  if (read == ERROR_FILE_NOT_FOUND || read == ERROR_PATH_NOT_FOUND) {
    return "disabled";
  }
  if (read != ERROR_SUCCESS) return "unavailable";
  if (::_wcsicmp(command.c_str(), actual) != 0) return "moved";
  // The Startup Apps page may disable a Run item without deleting it.
  // Read known disabled states only. Never change Windows' approval policy.
  BYTE approval[32]{};
  size = sizeof(approval);
  if (::RegGetValueW(HKEY_CURRENT_USER, kApproval, kName, RRF_RT_REG_BINARY,
                     nullptr, approval, &size) == ERROR_SUCCESS &&
      size > 0 && (approval[0] == 3 || approval[0] == 7)) {
    return "blocked";
  }
  return "enabled";
#endif
}
