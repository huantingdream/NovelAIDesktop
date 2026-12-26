#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <windowsx.h>
#include <winhttp.h>

#include <algorithm>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "image_clipboard.h"
#include "resource.h"
#include "utils.h"

namespace {

constexpr UINT kTrayCallback = WM_APP + 81;
constexpr UINT kRestoreFromTray = WM_APP + 82;
constexpr UINT kTrayIconId = 1;
constexpr wchar_t kTrayProperty[] = L"NovelAIDesktop.InTray";

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif

using GetSystemMetricsForDpiFn = int(WINAPI*)(int, UINT);

int GetDpiMetric(int index, UINT dpi) {
  static auto* fn = []() -> GetSystemMetricsForDpiFn {
    HMODULE user32 = ::GetModuleHandleW(L"user32.dll");
    if (!user32) return nullptr;
    return reinterpret_cast<GetSystemMetricsForDpiFn>(
        ::GetProcAddress(user32, "GetSystemMetricsForDpi"));
  }();
  if (fn != nullptr) {
    return fn(index, dpi);
  }
  return ::GetSystemMetrics(index);
}

UINT GetWindowDpiSafe(HWND hwnd) {
  HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  return dpi > 0 ? dpi : 96;
}

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int input_len = static_cast<int>(utf8.size());
  const int needed = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), input_len, nullptr, 0);
  if (needed <= 0) return std::wstring();
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  const int converted = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), input_len, wide.data(), needed);
  if (converted <= 0) return std::wstring();
  return wide;
}

bool ShellOpenWide(HWND hwnd, const std::wstring& target) {
  if (target.empty()) return false;
  const auto res = reinterpret_cast<INT_PTR>(::ShellExecuteW(
      hwnd, L"open", target.c_str(), nullptr, nullptr, SW_SHOWNORMAL));
  return res > 32;
}

bool ShellRevealWide(HWND hwnd, std::wstring path) {
  if (path.empty()) return false;
  std::replace(path.begin(), path.end(), L'/', L'\\');
  const std::wstring arg = L"/select,\"" + path + L"\"";
  const auto res = reinterpret_cast<INT_PTR>(::ShellExecuteW(
      hwnd, L"open", L"explorer.exe", arg.c_str(), nullptr, SW_SHOWNORMAL));
  return res > 32;
}

flutter::EncodableMap ReadSystemProxySettings() {
  flutter::EncodableMap out;
  std::string raw_proxy;
  std::string bypass;
  WINHTTP_CURRENT_USER_IE_PROXY_CONFIG config{};
  if (::WinHttpGetIEProxyConfigForCurrentUser(&config)) {
    if (config.lpszProxy != nullptr) {
      raw_proxy = Utf8FromUtf16(config.lpszProxy);
      ::GlobalFree(config.lpszProxy);
    }
    if (config.lpszProxyBypass != nullptr) {
      bypass = Utf8FromUtf16(config.lpszProxyBypass);
      ::GlobalFree(config.lpszProxyBypass);
    }
    if (config.lpszAutoConfigUrl != nullptr) {
      ::GlobalFree(config.lpszAutoConfigUrl);
    }
  }
  out[flutter::EncodableValue("rawProxy")] = flutter::EncodableValue(raw_proxy);
  out[flutter::EncodableValue("bypass")] = flutter::EncodableValue(bypass);
  return out;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::RestoreBackgroundWindow() {
  HWND hwnd = ::FindWindowW(nullptr, L"NovelAI Desktop");
  if (!hwnd || !::GetPropW(hwnd, kTrayProperty)) return false;
  DWORD pid = 0;
  ::GetWindowThreadProcessId(hwnd, &pid);
  ::AllowSetForegroundWindow(pid);
  return ::PostMessageW(hwnd, kRestoreFromTray, 0, 0) != FALSE;
}

bool FlutterWindow::AddTrayIcon(HWND hwnd) {
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = hwnd;
  icon.uID = kTrayIconId;
  icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  icon.uCallbackMessage = kTrayCallback;
  icon.hIcon = ::LoadIconW(::GetModuleHandleW(nullptr),
                           MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon.szTip, L"NovelAI Desktop");
  if (!icon.hIcon || !::Shell_NotifyIconW(NIM_ADD, &icon)) return false;
  icon.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &icon);
  in_tray_ = true;
  ::SetPropW(hwnd, kTrayProperty, hwnd);
  return true;
}

void FlutterWindow::RemoveTrayIcon(HWND hwnd) {
  if (!in_tray_) return;
  in_tray_ = false;
  ::RemovePropW(hwnd, kTrayProperty);
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = hwnd;
  icon.uID = kTrayIconId;
  ::Shell_NotifyIconW(NIM_DELETE, &icon);
}

void FlutterWindow::RestoreFromTray(HWND hwnd) {
  RemoveTrayIcon(hwnd);
  ::ShowWindow(hwnd, ::IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::ShowTrayMenu(HWND hwnd) {
  HMENU menu = ::CreatePopupMenu();
  if (!menu) {
    RestoreFromTray(hwnd);
    return;
  }
  constexpr UINT kRestore = 1;
  constexpr UINT kQuit = 2;
  ::AppendMenuW(menu, MF_STRING, kRestore,
                tray_zh_ ? L"\u663e\u793a\u4e3b\u7a97\u53e3" : L"Show window");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kQuit,
                tray_zh_ ? L"\u9000\u51fa" : L"Quit");
  ::SetMenuDefaultItem(menu, kRestore, FALSE);
  POINT point{};
  ::GetCursorPos(&point);
  ::SetForegroundWindow(hwnd);
  const int command = ::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, point.x, point.y,
      0, hwnd, nullptr);
  ::DestroyMenu(menu);
  ::PostMessageW(hwnd, WM_NULL, 0, 0);
  if (command == kRestore) {
    RestoreFromTray(hwnd);
  } else if (command == kQuit) {
    ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
  }
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  HWND hwnd = GetHandle();
  if (hwnd) {
    // Enable modern frameless Win32 chrome while keeping native Windows 11
    // rounded corners, drop shadow, resize borders, and Aero Snap.
    const MARGINS margins = {0, 0, 1, 0};
    ::DwmExtendFrameIntoClientArea(hwnd, &margins);
    const DWORD corner_pref = DWMWCP_ROUND;
    ::DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &corner_pref,
                            sizeof(corner_pref));
    ::SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                   SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                       SWP_NOOWNERZORDER);
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "novelai_desktop/window",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HWND hwnd_handle = GetHandle();
        if (call.method_name() == "copyPng") {
          const auto* png = std::get_if<std::vector<uint8_t>>(call.arguments());
          result->Success(flutter::EncodableValue(
              png != nullptr && CopyPngToClipboard(hwnd_handle, *png)));
          return;
        }
        if (!hwnd_handle) {
          result->Success();
          return;
        }
        const std::string& method = call.method_name();
        if (method == "startDragging") {
          ::ReleaseCapture();
          ::SendMessage(hwnd_handle, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          result->Success();
        } else if (method == "minimize") {
          ::ShowWindow(hwnd_handle, SW_MINIMIZE);
          result->Success();
        } else if (method == "toggleMaximize") {
          bool maximized = ::IsZoomed(hwnd_handle) != 0;
          ::ShowWindow(hwnd_handle, maximized ? SW_RESTORE : SW_MAXIMIZE);
          result->Success(flutter::EncodableValue(!maximized));
        } else if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(::IsZoomed(hwnd_handle) != 0));
        } else if (method == "hideToTray") {
          const auto* zh = std::get_if<bool>(call.arguments());
          tray_zh_ = zh == nullptr || *zh;
          // Always leave an accessible window if Explorer rejects the icon.
          if (!in_tray_) {
            ::ShowWindow(hwnd_handle,
                         AddTrayIcon(hwnd_handle) ? SW_HIDE : SW_MINIMIZE);
          }
          result->Success();
        } else if (method == "close") {
          ::PostMessage(hwnd_handle, WM_CLOSE, 0, 0);
          result->Success();
        } else if (method == "openUrl" || method == "openPath") {
          const auto* arg = std::get_if<std::string>(call.arguments());
          const bool ok =
              arg != nullptr && ShellOpenWide(hwnd_handle, Utf16FromUtf8(*arg));
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "revealFile") {
          const auto* arg = std::get_if<std::string>(call.arguments());
          const bool ok = arg != nullptr &&
                          ShellRevealWide(hwnd_handle, Utf16FromUtf8(*arg));
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "getSystemProxy") {
          result->Success(flutter::EncodableValue(ReadSystemProxySettings()));
        } else {
          result->NotImplemented();
        }
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_DESTROY) {
    RemoveTrayIcon(hwnd);
  } else if (in_tray_) {
    if (message == kRestoreFromTray) {
      RestoreFromTray(hwnd);
      return 0;
    }
    if (taskbar_created_ != 0 && message == taskbar_created_) {
      // Explorer restarted. Without a replacement icon the app would be lost.
      if (!AddTrayIcon(hwnd)) RestoreFromTray(hwnd);
      return 0;
    }
    if (message == kTrayCallback) {
      switch (LOWORD(lparam)) {
        case NIN_SELECT:
        case NIN_KEYSELECT:
        case WM_LBUTTONUP:
          RestoreFromTray(hwnd);
          break;
        case WM_CONTEXTMENU:
        case WM_RBUTTONUP:
          ShowTrayMenu(hwnd);
          break;
      }
      return 0;
    }
  }

  if (message == WM_NCCALCSIZE && wparam == TRUE) {
    auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
    const UINT dpi = GetWindowDpiSafe(hwnd);
    const int border_x =
        GetDpiMetric(SM_CXFRAME, dpi) + GetDpiMetric(SM_CXPADDEDBORDER, dpi);
    const int border_y =
        GetDpiMetric(SM_CYFRAME, dpi) + GetDpiMetric(SM_CXPADDEDBORDER, dpi);

    params->rgrc[0].left += border_x;
    params->rgrc[0].right -= border_x;
    params->rgrc[0].bottom -= border_y;
    if (::IsZoomed(hwnd)) {
      // Prevent maximized client content from bleeding outside monitor bounds.
      params->rgrc[0].top += border_y;
    }
    return 0;
  }

  if (message == WM_GETMINMAXINFO) {
    auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
    const double scale = GetWindowDpiSafe(hwnd) / 96.0;
    info->ptMinTrackSize.x = static_cast<LONG>(960 * scale);
    info->ptMinTrackSize.y = static_cast<LONG>(640 * scale);
    return 0;
  }

  if (message == WM_NCHITTEST && !::IsZoomed(hwnd)) {
    const LRESULT base_hit = ::DefWindowProc(hwnd, message, wparam, lparam);
    if (base_hit == HTCLIENT) {
      RECT win_rect{};
      ::GetWindowRect(hwnd, &win_rect);
      const UINT dpi = GetWindowDpiSafe(hwnd);
      const int top_grip =
          GetDpiMetric(SM_CYFRAME, dpi) + GetDpiMetric(SM_CXPADDEDBORDER, dpi);
      const int corner_grip =
          GetDpiMetric(SM_CXFRAME, dpi) + GetDpiMetric(SM_CXPADDEDBORDER, dpi);
      const int x = GET_X_LPARAM(lparam);
      const int y = GET_Y_LPARAM(lparam);
      if (y >= win_rect.top && y < win_rect.top + top_grip) {
        if (x < win_rect.left + corner_grip * 2) return HTTOPLEFT;
        if (x > win_rect.right - corner_grip * 2) return HTTOPRIGHT;
        return HTTOP;
      }
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
