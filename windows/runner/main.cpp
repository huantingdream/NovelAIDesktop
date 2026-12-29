#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>
#include <sddl.h>

#include <algorithm>
#include <memory>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {
using Handle = std::unique_ptr<void, decltype(&::CloseHandle)>;

std::wstring UserSid(HANDLE process) {
  HANDLE raw_token = nullptr;
  if (!::OpenProcessToken(process, TOKEN_QUERY, &raw_token)) return {};
  Handle token(raw_token, ::CloseHandle);
  alignas(TOKEN_USER) BYTE buffer[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE];
  DWORD length = 0;
  if (!::GetTokenInformation(token.get(), TokenUser, buffer, sizeof(buffer),
                             &length)) {
    return {};
  }
  wchar_t* sid = nullptr;
  if (!::ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(buffer)->User.Sid,
                               &sid)) {
    return {};
  }
  std::wstring result(sid);
  ::LocalFree(sid);
  return result;
}

// The old runner also understands this message, but only advertised its
// presence when minimized. Match the window class, title and owning user.
bool ActivateExistingWindow(const std::wstring& sid) {
  HWND hwnd = nullptr;
  while ((hwnd = ::FindWindowExW(nullptr, hwnd, L"FLUTTER_RUNNER_WIN32_WINDOW",
                                 L"NovelAI Desktop")) != nullptr) {
    DWORD pid = 0;
    ::GetWindowThreadProcessId(hwnd, &pid);
    Handle process(::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid),
                   ::CloseHandle);
    if (!process || UserSid(process.get()) != sid) continue;
    ::AllowSetForegroundWindow(pid);
    if (::PostMessageW(hwnd, FlutterWindow::kRestoreFromTray, 0, 0)) return true;
  }
  return false;
}

struct InstanceLock {
  Handle mutex{nullptr, ::CloseHandle};
  bool owned = false;
  ~InstanceLock() {
    if (owned) ::ReleaseMutex(mutex.get());
  }
};
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Acquire before initializing Flutter or reading the shared user profile.
  // Another launch can arrive before the first process has created its HWND.
  const auto sid = UserSid(::GetCurrentProcess());
  if (sid.empty()) return EXIT_FAILURE;
  InstanceLock lock;
  const auto name = L"Global\\com.huantingdream.NovelAIDesktop." + sid;
  lock.mutex.reset(::CreateMutexW(nullptr, FALSE, name.c_str()));
  if (!lock.mutex) {
    if (::GetLastError() == ERROR_ACCESS_DENIED) {
      if (ActivateExistingWindow(sid)) return EXIT_SUCCESS;
      ::MessageBoxW(nullptr, L"NovelAI Desktop is already running.\n"
                             L"\u7a0b\u5e8f\u5df2\u5728\u8fd0\u884c\u3002",
                    L"NovelAI Desktop", MB_OK | MB_ICONINFORMATION);
    }
    return EXIT_FAILURE;
  }
  const auto deadline = ::GetTickCount64() + 10000;
  while (!lock.owned) {
    const DWORD state = ::WaitForSingleObject(lock.mutex.get(), 50);
    if (state == WAIT_FAILED) return EXIT_FAILURE;
    lock.owned = state == WAIT_OBJECT_0 || state == WAIT_ABANDONED;
    if (ActivateExistingWindow(sid)) return EXIT_SUCCESS;
    if (!lock.owned && ::GetTickCount64() >= deadline) {
      ::MessageBoxW(nullptr, L"NovelAI Desktop is already running.\n"
                             L"\u7a0b\u5e8f\u5df2\u5728\u8fd0\u884c\u3002",
                    L"NovelAI Desktop", MB_OK | MB_ICONINFORMATION);
      return EXIT_FAILURE;
    }
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // Center initial window gracefully within the primary monitor's work area,
  // adapting cleanly to 1080p laptops at 125%-150% DPI as well as 2K/4K screens.
  RECT work_area{0, 0, 1440, 900};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work_area, 0);
  const POINT primary_pt{work_area.left + 1, work_area.top + 1};
  HMONITOR monitor = ::MonitorFromPoint(primary_pt, MONITOR_DEFAULTTOPRIMARY);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale = (dpi > 0 ? dpi : 96) / 96.0;

  const int logical_work_w =
      static_cast<int>((work_area.right - work_area.left) / scale);
  const int logical_work_h =
      static_cast<int>((work_area.bottom - work_area.top) / scale);
  const int target_w = std::min(
      logical_work_w,
      std::max(960, std::min(1380, static_cast<int>(logical_work_w * 0.92))));
  const int target_h = std::min(
      logical_work_h,
      std::max(640, std::min(860, static_cast<int>(logical_work_h * 0.92))));
  const int origin_x =
      static_cast<int>(work_area.left / scale) +
      std::max(0, (logical_work_w - target_w) / 2);
  const int origin_y =
      static_cast<int>(work_area.top / scale) +
      std::max(0, (logical_work_h - target_h) / 2);

  FlutterWindow window(project);
  Win32Window::Point origin(origin_x, origin_y);
  Win32Window::Size size(target_w, target_h);
  if (!window.Create(L"NovelAI Desktop", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
