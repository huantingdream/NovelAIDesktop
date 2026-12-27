#include "window_layout.h"

#include <flutter_windows.h>

#include <algorithm>
#include <cwchar>

namespace {
constexpr wchar_t kSettingsKey[] = L"Software\\NovelAI Desktop";
constexpr wchar_t kLayoutValue[] = L"WindowLayoutV1";

struct SavedLayout {
  wchar_t device[CCHDEVICENAME];
  LONG x;
  LONG y;
  LONG width;
  LONG height;
  DWORD dpi;
  DWORD maximized;
};

UINT MonitorDpi(HMONITOR monitor) {
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  return dpi == 0 ? 96U : dpi;
}

bool ReadMonitor(HMONITOR monitor, MONITORINFOEXW* info) {
  info->cbSize = sizeof(*info);
  return ::GetMonitorInfoW(monitor, info) != FALSE;
}

struct MonitorSearch {
  const wchar_t* device;
  HMONITOR match;
};

BOOL CALLBACK FindMonitor(HMONITOR monitor, HDC, LPRECT, LPARAM data) {
  auto* search = reinterpret_cast<MonitorSearch*>(data);
  MONITORINFOEXW info{};
  if (ReadMonitor(monitor, &info) &&
      std::wcscmp(info.szDevice, search->device) == 0) {
    search->match = monitor;
    return FALSE;
  }
  return TRUE;
}

bool Apply(HWND hwnd, HMONITOR monitor, const SavedLayout* saved,
           bool center) {
  MONITORINFOEXW info{};
  WINDOWPLACEMENT placement{};
  placement.length = sizeof(placement);
  if (!ReadMonitor(monitor, &info) ||
      !::GetWindowPlacement(hwnd, &placement)) {
    return false;
  }
  const LONG work_w = info.rcWork.right - info.rcWork.left;
  const LONG work_h = info.rcWork.bottom - info.rcWork.top;
  if (work_w <= 0 || work_h <= 0) return false;
  const int dpi = static_cast<int>(MonitorDpi(monitor));
  const auto scale = [dpi](LONG value, int old_dpi = 96) -> LONG {
    return ::MulDiv(value, dpi, old_dpi);
  };
  const int old_dpi = saved ? static_cast<int>(saved->dpi) : 96;
  const LONG width = std::clamp(
      saved ? scale(saved->width, old_dpi)
            : std::min(scale(1380), work_w * 92 / 100),
      std::min(work_w, scale(960)), work_w);
  const LONG height = std::clamp(
      saved ? scale(saved->height, old_dpi)
            : std::min(scale(860), work_h * 92 / 100),
      std::min(work_h, scale(640)), work_h);
  const LONG x = saved && !center
                     ? std::clamp(scale(saved->x, old_dpi), 0L, work_w - width)
                     : (work_w - width) / 2;
  const LONG y = saved && !center
                     ? std::clamp(scale(saved->y, old_dpi), 0L, work_h - height)
                     : (work_h - height) / 2;
  // WINDOWPLACEMENT uses workspace coordinates. Adding rcWork.left/top
  // here would apply the taskbar offset a second time on every launch.
  const LONG left = info.rcMonitor.left + x;
  const LONG top = info.rcMonitor.top + y;
  placement.rcNormalPosition = {left, top, left + width, top + height};
  placement.flags = 0;
  placement.ptMaxPosition = {-1, -1};
  placement.showCmd = !::IsWindowVisible(hwnd)
                          ? SW_HIDE
                          : (saved && saved->maximized ? SW_SHOWMAXIMIZED
                                                       : SW_SHOWNORMAL);
  const bool changing_displays =
      ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST) != monitor;
  if (!::SetWindowPlacement(hwnd, &placement)) return false;
  // Crossing monitors can synchronously trigger WM_DPICHANGED. Its suggested
  // size is based on the old window, whereas our rectangle is already scaled.
  WINDOWPLACEMENT actual{};
  actual.length = sizeof(actual);
  if (changing_displays && ::GetWindowPlacement(hwnd, &actual) &&
      !::EqualRect(&actual.rcNormalPosition, &placement.rcNormalPosition)) {
    return ::SetWindowPlacement(hwnd, &placement) != FALSE;
  }
  return true;
}
}  // namespace

namespace window_layout {
bool Restore(HWND hwnd, bool* maximized) {
  SavedLayout saved{};
  DWORD bytes = sizeof(saved);
  if (::RegGetValueW(HKEY_CURRENT_USER, kSettingsKey, kLayoutValue,
                     RRF_RT_REG_BINARY, nullptr, &saved, &bytes) != ERROR_SUCCESS ||
      bytes != sizeof(saved) || saved.device[CCHDEVICENAME - 1] != L'\0' ||
      saved.dpi < 48 || saved.dpi > 960 || saved.width <= 0 ||
      saved.height <= 0 || saved.width > 100000 || saved.height > 100000 ||
      saved.maximized > 1) {
    return false;
  }
  MonitorSearch search{saved.device, nullptr};
  ::EnumDisplayMonitors(nullptr, nullptr, FindMonitor,
                        reinterpret_cast<LPARAM>(&search));
  const HMONITOR monitor = search.match ? search.match :
      ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY);
  if (!Apply(hwnd, monitor, &saved, !search.match)) return false;
  *maximized = saved.maximized != 0;
  return true;
}

bool Reset(HWND hwnd) {
  return Apply(hwnd, ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
               nullptr, true);
}

void EnsureVisible(HWND hwnd) {
  if (::IsZoomed(hwnd) || ::IsIconic(hwnd)) return;
  RECT frame{};
  MONITORINFOEXW info{};
  const HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  if (!::GetWindowRect(hwnd, &frame) || !ReadMonitor(monitor, &info)) return;
  const RECT& work = info.rcWork;
  const LONG width = std::min(frame.right - frame.left, work.right - work.left);
  const LONG height = std::min(frame.bottom - frame.top, work.bottom - work.top);
  if (width <= 0 || height <= 0) return;
  const LONG left = std::clamp(frame.left, work.left, work.right - width);
  const LONG top = std::clamp(frame.top, work.top, work.bottom - height);
  if (left != frame.left || top != frame.top ||
      width != frame.right - frame.left || height != frame.bottom - frame.top) {
    ::SetWindowPos(hwnd, nullptr, left, top, width, height,
                   SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOOWNERZORDER);
  }
}

void Save(HWND hwnd, bool maximized) {
  WINDOWPLACEMENT placement{};
  placement.length = sizeof(placement);
  MONITORINFOEXW info{};
  const HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  if (!::GetWindowPlacement(hwnd, &placement) || !ReadMonitor(monitor, &info)) {
    return;
  }
  const RECT& rect = placement.rcNormalPosition;
  if (rect.right <= rect.left || rect.bottom <= rect.top) return;
  SavedLayout saved{};
  wcscpy_s(saved.device, info.szDevice);
  saved.x = rect.left - info.rcMonitor.left;
  saved.y = rect.top - info.rcMonitor.top;
  saved.width = rect.right - rect.left;
  saved.height = rect.bottom - rect.top;
  saved.dpi = MonitorDpi(monitor);
  saved.maximized = maximized ? 1U : 0U;
  ::RegSetKeyValueW(HKEY_CURRENT_USER, kSettingsKey, kLayoutValue, REG_BINARY,
                    &saved, sizeof(saved));
}

void Clear() {
  ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kSettingsKey, kLayoutValue);
}
}  // namespace window_layout
