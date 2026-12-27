#include "flutter_window.h"
#include "fullscreen_utils.h"
#include "external_player_utils.h"
#include "shortcut_utils.h"

#include <optional>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter/plugin_registrar_windows.h>
#include <windows.h>
#include <commctrl.h>

#include "flutter/generated_plugin_registrant.h"

namespace {

// The engine turns on semantics the first time any UIA/MSAA client sends
// WM_GETOBJECT to the Flutter view, and never turns them off again. Answering
// with the system default keeps the accessibility bridge from ever being
// created, which avoids the engine's AXTree crashes
// (flutter/flutter#175041).
LRESULT CALLBACK FlutterViewSubclassProc(HWND hwnd, UINT message,
                                         WPARAM wparam, LPARAM lparam,
                                         UINT_PTR subclass_id, DWORD_PTR) {
  switch (message) {
    case WM_GETOBJECT:
      return DefWindowProc(hwnd, message, wparam, lparam);
    case WM_NCDESTROY:
      RemoveWindowSubclass(hwnd, FlutterViewSubclassProc, subclass_id);
      break;
  }
  return DefSubclassProc(hwnd, message, wparam, lparam);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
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
  HWND flutter_view = flutter_controller_->view()->GetNativeWindow();
  SetWindowSubclass(flutter_view, FlutterViewSubclassProc, 0, 0);
  SetChildContent(flutter_view);

  // Removed automatic window show to let window_manager plugin control visibility
  // This prevents window flashing during startup
  // flutter_controller_->engine()->SetNextFrameCallback([&]() {
  //   this->Show();
  // });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  // Register Intent MethodChannel
  RegisterIntentChannel();

  // Register Storage MethodChannel
  RegisterStorageChannel();

  // Register Shortcut MethodChannel
  RegisterShortcutChannel();

  // B350 (#8): OS-global hotkeys.
  RegisterHotkeyChannel();

  return true;
}

void FlutterWindow::OnDestroy() {
  UnregisterAllHotkeys();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
    case WM_HOTKEY: {
      auto it = hotkey_actions_.find(static_cast<int>(wparam));
      if (it != hotkey_actions_.end() && hotkey_channel_) {
        hotkey_channel_->InvokeMethod(
            "onHotkey",
            std::make_unique<flutter::EncodableValue>(it->second));
      }
      return 0;
    }
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

// Intent MethodChannel setup
void FlutterWindow::RegisterIntentChannel() {
  auto window_channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "com.anikumo.app/intent",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name().compare("enterFullscreen") == 0) {
      FullscreenUtils::EnterNativeFullscreen(GetHandle());
      result->Success();
    } else if (call.method_name().compare("exitFullscreen") == 0) {
      FullscreenUtils::ExitNativeFullscreen(GetHandle());
      result->Success();
    } else if (call.method_name().compare("openWithMime") == 0) {
      const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments());
      if (arguments) {
        auto url_it = arguments->find(flutter::EncodableValue("url"));
        if (url_it != arguments->end()) {
          const std::string& url = std::get<std::string>(url_it->second);
          ExternalPlayerUtils::OpenWithPlayer(url.c_str());
          result->Success();
        } else {
          result->Error("InvalidArguments", "Missing 'url' argument");
        }
      } else {
        result->Error("InvalidArguments", "Arguments are not a map");
      }
    } else {
      result->NotImplemented();
    }
  });
}

// Storage MethodChannel setup
void FlutterWindow::RegisterStorageChannel() {
  auto storage_channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "com.anikumo.app/storage",
          &flutter::StandardMethodCodec::GetInstance());

  storage_channel->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name().compare("getAvailableStorage") == 0) {
      std::wstring path = L"C:\\";
      const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments());
      if (arguments) {
        auto path_it = arguments->find(flutter::EncodableValue("path"));
        if (path_it != arguments->end()) {
          const std::string& path_str = std::get<std::string>(path_it->second);
          // Extract drive root from path (e.g. "C:\Users\..." -> "C:\")
          if (path_str.length() >= 2 && path_str[1] == ':') {
            path = std::wstring(1, static_cast<wchar_t>(path_str[0])) + L":\\";
          }
        }
      }

      ULARGE_INTEGER free_bytes_available;
      if (GetDiskFreeSpaceExW(path.c_str(), &free_bytes_available, nullptr, nullptr)) {
        result->Success(flutter::EncodableValue(static_cast<int64_t>(free_bytes_available.QuadPart)));
      } else {
        result->Success(flutter::EncodableValue(static_cast<int64_t>(-1)));
      }
    } else {
      result->NotImplemented();
    }
  });
}

// Shortcut MethodChannel setup
void FlutterWindow::RegisterShortcutChannel() {
  auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "com.anikumo.app/shortcut",
      &flutter::StandardMethodCodec::GetInstance());

  channel->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "createDesktopShortcut") {
      result->NotImplemented();
      return;
    }

    bool success = ShortcutUtils::CreateDesktopShortcut(L"anikumo", L"anikumo - Anime Player");
    if (success) {
      result->Success(flutter::EncodableValue(true));
    } else {
      result->Error("Failed", "Failed to create desktop shortcut");
    }
  });
}

// B350 (#8): OS-global hotkey channel. Dart sends
// registerAll with [{id, action, modifiers, vk}]; each is
// RegisterHotKey'd on this window and WM_HOTKEY forwards
// the action name back. Returns how many registered
// (a combo already taken by another app fails singly).
void FlutterWindow::RegisterHotkeyChannel() {
  hotkey_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "com.anikumo.app/hotkeys",
          &flutter::StandardMethodCodec::GetInstance());
  hotkey_channel_->SetMethodCallHandler([this](const auto& call,
                                                auto result) {
    if (call.method_name() == "unregisterAll") {
      UnregisterAllHotkeys();
      result->Success();
      return;
    }
    if (call.method_name() != "registerAll") {
      result->NotImplemented();
      return;
    }
    UnregisterAllHotkeys();
    int registered = 0;
    const auto* list = std::get_if<flutter::EncodableList>(call.arguments());
    if (list) {
      for (const auto& item : *list) {
        const auto* map = std::get_if<flutter::EncodableMap>(&item);
        if (!map) continue;
        auto get_int = [&map](const char* key) -> int {
          auto it = map->find(flutter::EncodableValue(key));
          if (it == map->end()) return 0;
          if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
          if (const auto* v = std::get_if<int64_t>(&it->second)) {
            return static_cast<int>(*v);
          }
          return 0;
        };
        auto action_it = map->find(flutter::EncodableValue("action"));
        if (action_it == map->end()) continue;
        const auto* action = std::get_if<std::string>(&action_it->second);
        if (!action) continue;
        const int id = get_int("id");
        const UINT modifiers =
            static_cast<UINT>(get_int("modifiers")) | MOD_NOREPEAT;
        const UINT vk = static_cast<UINT>(get_int("vk"));
        if (id <= 0 || vk == 0) continue;
        if (RegisterHotKey(GetHandle(), id, modifiers, vk)) {
          hotkey_actions_[id] = *action;
          registered++;
        }
      }
    }
    result->Success(flutter::EncodableValue(registered));
  });
}

void FlutterWindow::UnregisterAllHotkeys() {
  for (const auto& [id, action] : hotkey_actions_) {
    UnregisterHotKey(GetHandle(), id);
  }
  hotkey_actions_.clear();
}
