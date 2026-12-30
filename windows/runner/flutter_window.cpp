#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <windowsx.h>
#include <winhttp.h>

#include <algorithm>
#include <cwctype>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "image_clipboard.h"
#include "resource.h"
#include "startup_item.h"
#include "storage_key.h"
#include "utils.h"
#include "window_layout.h"

namespace {

constexpr UINT kTrayCallback = WM_APP + 81;
constexpr UINT kTrayIconId = 1;
constexpr UINT_PTR kWindowSaveTimer = 0x4E414957;
constexpr UINT_PTR kNotificationTimer = 0x4E41494E;
constexpr wchar_t kTrayProperty[] = L"NovelAIDesktop.InTray";

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif

using GetSystemMetricsForDpiFn = int(WINAPI*)(int, UINT);

bool ReadOption(const flutter::EncodableMap& options, const char* key,
                bool fallback = false) {
  const auto it = options.find(flutter::EncodableValue(key));
  if (it == options.end()) return fallback;
  const auto* value = std::get_if<bool>(&it->second);
  return value ? *value : fallback;
}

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

bool IsAllowedHttpUrl(const std::wstring& url) {
  if (url.empty()) return false;
  for (wchar_t ch : url) {
    if (ch < 0x20 || std::iswspace(ch)) return false;
  }
  std::wstring lower;
  lower.reserve(std::min<size_t>(url.size(), 8));
  for (size_t i = 0; i < url.size() && i < 8; ++i) {
    lower.push_back(static_cast<wchar_t>(std::towlower(url[i])));
  }
  size_t prefix_len = 0;
  if (lower.rfind(L"https://", 0) == 0) {
    prefix_len = 8;
  } else if (lower.rfind(L"http://", 0) == 0) {
    prefix_len = 7;
  } else {
    return false;
  }
  if (url.size() <= prefix_len) return false;
  const wchar_t first_host = url[prefix_len];
  return first_host != L'/' && first_host != L'\\' && first_host != L'?' &&
         first_host != L'#';
}

bool ShellOpenWide(HWND hwnd, const std::wstring& target) {
  if (target.empty()) return false;
  const auto res = reinterpret_cast<INT_PTR>(::ShellExecuteW(
      hwnd, L"open", target.c_str(), nullptr, nullptr, SW_SHOWNORMAL));
  return res > 32;
}

bool ShellRevealWide(HWND hwnd, std::wstring path) {
  if (path.empty()) return false;
  for (wchar_t ch : path) {
    if (ch < 0x20 || ch == L'"') return false;
  }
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

bool FlutterWindow::AddTrayIcon(HWND hwnd) {
  if (tray_icon_added_) return true;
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
  tray_icon_added_ = true;
  return true;
}

void FlutterWindow::RemoveTrayIcon(HWND hwnd) {
  if (!tray_icon_added_) return;
  tray_icon_added_ = false;
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = hwnd;
  icon.uID = kTrayIconId;
  ::Shell_NotifyIconW(NIM_DELETE, &icon);
}

void FlutterWindow::HideToTray(HWND hwnd) {
  if (!AddTrayIcon(hwnd)) {
    ::ShowWindow(hwnd, SW_MINIMIZE);
    return;
  }
  hidden_to_tray_ = true;
  if (remember_window_) window_layout::Save(hwnd, window_maximized_);
  ::ShowWindow(hwnd, SW_HIDE);
}

void FlutterWindow::RestoreFromTray(HWND hwnd) {
  // A second launch can precede the first frame and startup preferences.
  // Do not flash an empty window or minimize it again after activation.
  activation_requested_ = true;
  start_minimized_ = false;
  if (!first_frame_shown_) return;
  const bool was_hidden = hidden_to_tray_;
  hidden_to_tray_ = false;
  if (!always_show_tray_icon_) RemoveTrayIcon(hwnd);
  ::ShowWindow(hwnd, ::IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  // Explorer may leave a hidden window on a disconnected display.
  if (was_hidden) window_layout::EnsureVisible(hwnd);
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::ConfigureWindow(HWND hwnd,
                                    const flutter::EncodableMap& preferences) {
  tray_zh_ = ReadOption(preferences, "zh", true);
  close_to_tray_ = ReadOption(preferences, "closeToTray", true);
  always_show_tray_icon_ = ReadOption(preferences, "alwaysShowTrayIcon", true);
  if (always_show_tray_icon_ || hidden_to_tray_) {
    AddTrayIcon(hwnd);
  } else {
    RemoveTrayIcon(hwnd);
  }
  const bool remember = ReadOption(preferences, "rememberWindow", true);
  if (!preferences_applied_ && remember) {
    window_layout::Restore(hwnd, &window_maximized_);
  } else if (!remember && (!preferences_applied_ || remember_window_)) {
    ::KillTimer(hwnd, kWindowSaveTimer);
    window_layout::Clear();
  }
  if (!preferences_applied_) {
    start_minimized_ =
        !activation_requested_ && ReadOption(preferences, "startMinimized");
    if (first_frame_shown_ && start_minimized_) ApplyStartupVisibility(hwnd);
  }
  preferences_applied_ = true;
  remember_window_ = remember;
}

void FlutterWindow::ApplyStartupVisibility(HWND hwnd) {
  if (start_minimized_) {
    // Use the taskbar even when the user has disabled the permanent icon.
    WINDOWPLACEMENT placement{};
    placement.length = sizeof(placement);
    if (::GetWindowPlacement(hwnd, &placement)) {
      placement.showCmd = SW_SHOWMINIMIZED;
      placement.flags = window_maximized_ ? WPF_RESTORETOMAXIMIZED : 0;
      if (::SetWindowPlacement(hwnd, &placement)) return;
    }
    ::ShowWindow(hwnd, SW_SHOWMINNOACTIVE);
  } else {
    ::ShowWindow(hwnd, window_maximized_ ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL);
  }
}

void FlutterWindow::DismissTemporaryIcon(HWND hwnd) {
  ::KillTimer(hwnd, kNotificationTimer);
  if (!always_show_tray_icon_ && !hidden_to_tray_) RemoveTrayIcon(hwnd);
}

bool FlutterWindow::NotifyCompletion(HWND hwnd,
                                     const flutter::EncodableMap& options) {
  const auto it = options.find(flutter::EncodableValue("count"));
  if (it == options.end()) return false;
  const auto* count = std::get_if<int32_t>(&it->second);
  if (!count || *count <= 0) return false;
  const bool sound = ReadOption(options, "sound");
  if (!ReadOption(options, "notify")) {
    return sound && ::MessageBeep(MB_ICONINFORMATION) != FALSE;
  }
  if (!AddTrayIcon(hwnd)) return false;
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = hwnd;
  icon.uID = kTrayIconId;
  icon.uFlags = NIF_INFO;
  icon.dwInfoFlags = NIIF_INFO | NIIF_RESPECT_QUIET_TIME;
  if (!sound) icon.dwInfoFlags |= NIIF_NOSOUND;
  wcscpy_s(icon.szInfoTitle, L"NovelAI Desktop");
  if (ReadOption(options, "zh", true)) {
    swprintf_s(icon.szInfo, L"\u5df2\u751f\u6210 %d \u5f20\u56fe\u7247\u3002", *count);
  } else {
    swprintf_s(icon.szInfo, L"Generated %d image%ls.", *count,
               *count == 1 ? L"" : L"s");
  }
  if (!::Shell_NotifyIconW(NIM_MODIFY, &icon)) {
    DismissTemporaryIcon(hwnd);
    return false;
  }
  if (!always_show_tray_icon_ && !hidden_to_tray_) {
    ::SetTimer(hwnd, kNotificationTimer, 30000, nullptr);
  }
  return true;
}

void FlutterWindow::ShowTrayMenu(HWND hwnd) {
  HMENU menu = ::CreatePopupMenu();
  if (!menu) {
    RestoreFromTray(hwnd);
    return;
  }
  constexpr int kRestore = 1;
  constexpr int kQuit = 2;
  ::AppendMenuW(menu, MF_STRING, static_cast<UINT_PTR>(kRestore),
                tray_zh_ ? L"\u663e\u793a\u4e3b\u7a97\u53e3" : L"Show window");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, static_cast<UINT_PTR>(kQuit),
                tray_zh_ ? L"\u9000\u51fa" : L"Quit");
  ::SetMenuDefaultItem(menu, static_cast<UINT>(kRestore), FALSE);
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
    // Older releases only forward a launch to a window with this property.
    // Keep it on visible windows too so a legacy shortcut cannot open a
    // second writer while the new app is in the foreground.
    ::SetPropW(hwnd, kTrayProperty, hwnd);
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
        if (call.method_name() == "getStorageKey") {
          const auto* create = std::get_if<bool>(call.arguments());
          const std::string* key_id = nullptr;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            const auto flag = args->find(flutter::EncodableValue("create"));
            const auto id = args->find(flutter::EncodableValue("keyId"));
            if (args->size() == 2 && flag != args->end() && id != args->end()) {
              key_id = std::get_if<std::string>(&id->second);
              if (key_id) create = std::get_if<bool>(&flag->second);
            }
          }
          std::vector<uint8_t> key;
          const auto status = create ? ReadStorageKey(*create, &key, key_id)
                                     : StorageKeyResult::kError;
          if (status == StorageKeyResult::kSuccess) {
            flutter::EncodableValue value(std::move(key));
            result->Success(value);
            auto& bytes = std::get<std::vector<uint8_t>>(value);
            SecureZeroMemory(bytes.data(), bytes.size());
          } else if (status == StorageKeyResult::kMissing) {
            result->Success();
          } else {
            result->Error("storage_key_failed", "Local key unavailable.");
          }
          return;
        }
        if (call.method_name() == "readImages") {
          flutter::EncodableList images;
          for (auto& bytes : ReadImagesFromClipboard(hwnd_handle)) {
            images.emplace_back(std::move(bytes));
          }
          result->Success(flutter::EncodableValue(std::move(images)));
          return;
        }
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
        } else if (method == "getStartupStatus") {
          result->Success(flutter::EncodableValue(StartupItemStatus()));
        } else if (method == "setStartupEnabled") {
          const auto* enable = std::get_if<bool>(call.arguments());
          result->Success(flutter::EncodableValue(
              enable ? StartupItemStatus(*enable) : std::string("unavailable")));
        } else if (method == "openStartupSettings") {
          result->Success(flutter::EncodableValue(
              ShellOpenWide(hwnd_handle, L"ms-settings:startupapps")));
        } else if (method == "notifyGenerationComplete") {
          const auto* options = std::get_if<flutter::EncodableMap>(call.arguments());
          result->Success(flutter::EncodableValue(
              options && NotifyCompletion(hwnd_handle, *options)));
        } else if (method == "setWindowPreferences") {
          const auto* prefs = std::get_if<flutter::EncodableMap>(call.arguments());
          if (prefs) ConfigureWindow(hwnd_handle, *prefs);
          result->Success();
        } else if (method == "resetWindow") {
          const bool reset = window_layout::Reset(hwnd_handle);
          if (reset) {
            window_maximized_ = false;
            window_layout::Clear();
          }
          result->Success(flutter::EncodableValue(reset));
        } else if (method == "hideToTray") {
          const auto* zh = std::get_if<bool>(call.arguments());
          tray_zh_ = zh == nullptr || *zh;
          HideToTray(hwnd_handle);
          result->Success();
        } else if (method == "showWindow") {
          RestoreFromTray(hwnd_handle);
          result->Success();
        } else if (method == "close") {
          ::PostMessage(hwnd_handle, WM_CLOSE, 0, 0);
          result->Success();
        } else if (method == "openUrl") {
          const auto* arg = std::get_if<std::string>(call.arguments());
          const std::wstring wide = arg != nullptr ? Utf16FromUtf8(*arg) : L"";
          const bool ok =
              IsAllowedHttpUrl(wide) && ShellOpenWide(hwnd_handle, wide);
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "openPath") {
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

  speech_player_ = std::make_unique<SpeechPlayer>();
  speech_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "novelai_desktop/speech",
          &flutter::StandardMethodCodec::GetInstance());
  speech_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "play") {
          const auto* mp3 = std::get_if<std::vector<uint8_t>>(call.arguments());
          result->Success(flutter::EncodableValue(
              mp3 != nullptr && speech_player_->Play(*mp3)));
        } else if (call.method_name() == "stop") {
          speech_player_->Stop();
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "isPlaying") {
          const auto playing = speech_player_->IsPlaying();
          if (playing.has_value()) {
            result->Success(flutter::EncodableValue(*playing));
          } else {
            result->Error("playback_failed", "Audio playback failed.");
          }
        } else {
          result->NotImplemented();
        }
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    first_frame_shown_ = true;
    ApplyStartupVisibility(GetHandle());
    if (activation_requested_) RestoreFromTray(GetHandle());
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  speech_channel_.reset();
  speech_player_.reset();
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
  if (message == WM_SIZE && wparam != SIZE_MINIMIZED) {
    window_maximized_ = ::IsZoomed(hwnd) != FALSE;
  }
  if (remember_window_) {
    if (message == WM_MOVE || message == WM_SIZE) {
      ::SetTimer(hwnd, kWindowSaveTimer, 400, nullptr);
    } else if ((message == WM_TIMER && wparam == kWindowSaveTimer) ||
               message == WM_CLOSE || message == WM_ENDSESSION ||
               message == WM_DESTROY) {
      ::KillTimer(hwnd, kWindowSaveTimer);
      window_layout::Save(hwnd, window_maximized_);
      if (message == WM_TIMER) return 0;
    }
  }
  if (message == WM_DESTROY) {
    ::KillTimer(hwnd, kWindowSaveTimer);
    ::KillTimer(hwnd, kNotificationTimer);
    ::RemovePropW(hwnd, kTrayProperty);
    RemoveTrayIcon(hwnd);
  } else if (message == WM_TIMER && wparam == kNotificationTimer) {
    DismissTemporaryIcon(hwnd);
    return 0;
  } else if (message == kRestoreFromTray) {
    RestoreFromTray(hwnd);
    return 0;
  } else if (message == WM_SYSCOMMAND && (wparam & 0xFFF0) == SC_CLOSE &&
             close_to_tray_) {
    // Explicit Quit and the updater post WM_CLOSE directly and still exit.
    HideToTray(hwnd);
    return 0;
  } else if (taskbar_created_ != 0 && message == taskbar_created_ &&
             (always_show_tray_icon_ || hidden_to_tray_)) {
    tray_icon_added_ = false;
    if (!AddTrayIcon(hwnd) && hidden_to_tray_) RestoreFromTray(hwnd);
    return 0;
  } else if (tray_icon_added_) {
    if (message == kTrayCallback) {
      switch (LOWORD(lparam)) {
        case NIN_BALLOONHIDE:
        case NIN_BALLOONTIMEOUT:
          DismissTemporaryIcon(hwnd);
          break;
        case NIN_BALLOONUSERCLICK:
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
