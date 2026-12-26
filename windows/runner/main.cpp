#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  if (FlutterWindow::RestoreBackgroundWindow()) {
    return EXIT_SUCCESS;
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
