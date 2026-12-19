#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <propkey.h>
#include <shobjidl.h>

#include <optional>
#include <utility>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

// Posted to the main window when another window was shown, hidden, moved,
// minimised or brought to the front, for Dart to recheck whether one now
// covers it. One at a time: a drag moves a window many times between pumps.
constexpr UINT kCoverEventMessage = WM_APP + 0x48;

HWND g_cover_window = nullptr;
bool g_cover_pending = false;

void CALLBACK OnWindowEvent(HWINEVENTHOOK, DWORD, HWND hwnd, LONG object,
                            LONG child, DWORD, DWORD) {
  // Top-level windows only: the cursor, carets and controls move far more
  // often, and can't cover anything.
  if (object != OBJID_WINDOW || child != CHILDID_SELF || !hwnd ||
      ::GetAncestor(hwnd, GA_ROOT) != hwnd) {
    return;
  }
  if (g_cover_pending || !g_cover_window) return;
  g_cover_pending = true;
  ::PostMessage(g_cover_window, kCoverEventMessage, 0, 0);
}

// A flash as gaia_flash.dart sends it.
GaiaFlash ParseFlash(const flutter::EncodableMap& args) {
  auto number = [&](const char* key) -> int {
    const auto found = args.find(flutter::EncodableValue(key));
    return found == args.end() || found->second.IsNull()
               ? 0
               : static_cast<int>(found->second.LongValue());
  };
  auto text = [&](const char* key) -> std::string {
    const auto found = args.find(flutter::EncodableValue(key));
    const auto* value =
        found == args.end() ? nullptr : std::get_if<std::string>(&found->second);
    return value ? *value : std::string();
  };
  static const std::pair<const char*, GaiaFlash::Kind> kKinds[] = {
      {"click", GaiaFlash::Kind::kClick},   {"double", GaiaFlash::Kind::kDouble},
      {"right", GaiaFlash::Kind::kRight},   {"scroll", GaiaFlash::Kind::kScroll},
      {"type", GaiaFlash::Kind::kType},     {"key", GaiaFlash::Kind::kKey},
      {"window", GaiaFlash::Kind::kWindow}, {"mark", GaiaFlash::Kind::kMark},
      {"drag", GaiaFlash::Kind::kDrag},
  };
  static const char* kDirections[] = {"up", "down", "left", "right"};
  GaiaFlash flash;
  const std::string style = text("style");
  if (style == "classic") flash.style = GaiaFlash::Style::kClassic;
  if (style == "astral") flash.style = GaiaFlash::Style::kAstral;
  if (style == "echo") flash.style = GaiaFlash::Style::kEcho;
  if (style == "glide") flash.style = GaiaFlash::Style::kGlide;
  const std::string click_variant = text("click_variant");
  if (click_variant == "trace") flash.click_variant = GaiaFlash::ClickVariant::kTrace;
  if (click_variant == "bloom") flash.click_variant = GaiaFlash::ClickVariant::kBloom;
  if (click_variant == "traceBloom") flash.click_variant = GaiaFlash::ClickVariant::kTraceBloom;
  const std::string kind = text("kind");
  for (const auto& [name, value] : kKinds) {
    if (kind == name) flash.kind = value;
  }
  const std::string direction = text("direction");
  for (int i = 0; i < 4; ++i) {
    if (direction == kDirections[i]) flash.direction = i;
  }
  flash.point = {number("x"), number("y")};
  flash.to = {number("to_x"), number("to_y")};
  flash.rect = {number("left"), number("top"), number("right"),
                number("bottom")};
  flash.amount = number("amount");
  flash.duration_ms = number("ms");
  flash.accent = static_cast<unsigned int>(number("accent"));
  const std::string label = text("label");
  const int size = ::MultiByteToWideChar(
      CP_UTF8, 0, label.data(), static_cast<int>(label.size()), nullptr, 0);
  flash.label.assign(size, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, label.data(),
                        static_cast<int>(label.size()), flash.label.data(),
                        size);
  return flash;
}

// UiaRootObjectId, from UIAutomationCoreApi.h.
constexpr LONG kUiaRootObjectId = -25;

WNDPROC g_flutter_view_proc = nullptr;

// The view, with the engine's accessibility off: an accessibility query
// (UI Automation or MSAA) is what turns Flutter's semantics on, and the
// Windows engine can't keep up with the updates either window sends. In Gaia,
// an OverlayPortal's node comes before its parent lists it, the engine roots
// its tree there, and later crashes on it
// (AccessibilityBridge::CreateRemoveReparentedNodesUpdate). In the main
// window, Gaia's own reads of it turn semantics on, and an update the engine
// rejects ("Failed to update ui::AXTree, error: N will not be in the tree")
// leaves its tree out of step for good, failing again on every later frame.
// Answered with Windows' default instead, so the engine never sees one;
// screen readers see Voyager and Gaia as plain windows. Installed as soon as
// the view exists, before the plugins register: one of their COM or OLE calls
// can let a query in, as the touch keyboard (TabTip) sends one to a new window.
LRESULT CALLBACK ViewProc(HWND hwnd, UINT message, WPARAM wparam,
                          LPARAM lparam) {
  if (message == WM_GETOBJECT) {
    // Only the low 32 bits are valid, as the engine reads it.
    const auto object = static_cast<DWORD>(static_cast<DWORD_PTR>(lparam));
    if (object == static_cast<DWORD>(kUiaRootObjectId) ||
        object == static_cast<DWORD>(OBJID_CLIENT)) {
      return ::DefWindowProcW(hwnd, message, wparam, lparam);
    }
  }
  return ::CallWindowProcW(g_flutter_view_proc, hwnd, message, wparam, lparam);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_hidden)
    : project_(project),
      start_hidden_(start_hidden),
      gaia_border_([this] {
        gaia_border_channel_->InvokeMethod("revoke", nullptr);
      }) {}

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
  g_flutter_view_proc = reinterpret_cast<WNDPROC>(::SetWindowLongPtrW(
      flutter_controller_->view()->GetNativeWindow(), GWLP_WNDPROC,
      reinterpret_cast<LONG_PTR>(ViewProc)));
  RegisterPlugins(flutter_controller_->engine());
  instance_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "voyager/instance",
          &flutter::StandardMethodCodec::GetInstance());
  show_main_window_message_ = ::RegisterWindowMessage(
      ProfileScopedName(kShowMainWindowMessage).c_str());
  quit_message_ =
      ::RegisterWindowMessage(ProfileScopedName(kQuitMessage).c_str());
  show_gaia_message_ =
      ::RegisterWindowMessage(ProfileScopedName(kShowGaiaMessage).c_str());
  gaia_pipe_ = std::make_unique<GaiaPipe>(GetHandle());
  gaia_pipe_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "voyager/gaia_pipe",
          &flutter::StandardMethodCodec::GetInstance());
  gaia_pipe_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "startCompanion") {
          const auto* log_dir = std::get_if<std::string>(call.arguments());
          result->Success(flutter::EncodableValue(static_cast<int64_t>(
              gaia_pipe_->StartCompanion(log_dir ? *log_dir : std::string()))));
        } else if (method == "connect") {
          result->Success(flutter::EncodableValue(gaia_pipe_->Connect()));
        } else if (method == "send") {
          const auto* frame = std::get_if<std::string>(call.arguments());
          if (frame) gaia_pipe_->Send(*frame);
          result->Success();
        } else if (method == "close") {
          gaia_pipe_->Close();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  gaia_tool_pipe_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "voyager/gaia_tools",
          &flutter::StandardMethodCodec::GetInstance());
  gaia_tool_pipe_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        auto id = [&]() -> int64_t {
          const auto found = args->find(flutter::EncodableValue("id"));
          return found == args->end() ? 0 : found->second.LongValue();
        };
        if (method == "listen") {
          if (!gaia_tool_pipe_) {
            gaia_tool_pipe_ = std::make_unique<GaiaToolPipe>(GetHandle());
          }
          result->Success(flutter::EncodableValue(gaia_tool_pipe_->Listen()));
        } else if (method == "send" && args && gaia_tool_pipe_) {
          const auto line = args->find(flutter::EncodableValue("line"));
          if (line != args->end()) {
            gaia_tool_pipe_->Send(id(), std::get<std::string>(line->second));
          }
          result->Success();
        } else if (method == "drop" && args && gaia_tool_pipe_) {
          gaia_tool_pipe_->Drop(id());
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  gaia_border_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "voyager/gaia_border",
          &flutter::StandardMethodCodec::GetInstance());
  gaia_border_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto* args =
            std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() == "flash" && args) {
          gaia_flashes_.Play(ParseFlash(*args));
          result->Success();
          return;
        }
        if (call.method_name() == "stopFlashes") {
          gaia_flashes_.StopAll();
          result->Success();
          return;
        }
        if (call.method_name() != "show") {
          result->NotImplemented();
          return;
        }
        if (args) {
          const auto& label = std::get<std::string>(
              args->at(flutter::EncodableValue("label")));
          const int size = ::MultiByteToWideChar(
              CP_UTF8, 0, label.data(), static_cast<int>(label.size()),
              nullptr, 0);
          std::wstring wide(size, L'\0');
          ::MultiByteToWideChar(CP_UTF8, 0, label.data(),
                                static_cast<int>(label.size()), wide.data(),
                                size);
          const auto accent = static_cast<unsigned int>(
              args->at(flutter::EncodableValue("accent")).LongValue());
          const auto style = ParseFlash(*args).style;
          // A turn done with the screen: its last word, then a fade.
          if (args->count(flutter::EncodableValue("done"))) {
            gaia_border_.Finish(wide, accent, style);
          } else {
            gaia_border_.Show(wide, accent, style);
          }
        } else {
          gaia_border_.Hide();
        }
        result->Success();
      });
  g_cover_window = GetHandle();
  cover_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "voyager/cover",
          &flutter::StandardMethodCodec::GetInstance());
  cover_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto* watch = std::get_if<bool>(call.arguments());
        if (call.method_name() == "watch" && watch) {
          WatchCover(*watch);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  secure_window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "voyager/secure_window",
          &flutter::StandardMethodCodec::GetInstance());
  secure_window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto* secure = std::get_if<bool>(call.arguments());
        if (call.method_name() == "set" && secure) {
          secure_ = *secure;
          ApplySecure();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  if (start_hidden_) {
    return true;
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

namespace {

// Clears the taskbar properties main.cpp sets on Gaia's window, while it
// still exists, as SHGetPropertyStoreForWindow's docs ask. A window without
// an AppUserModel ID, like the main one, is left alone.
void ClearAppUserModelProperties(HWND hwnd) {
  IPropertyStore* store = nullptr;
  if (FAILED(::SHGetPropertyStoreForWindow(hwnd, IID_PPV_ARGS(&store)))) {
    return;
  }
  PROPVARIANT id{};
  if (SUCCEEDED(store->GetValue(PKEY_AppUserModel_ID, &id)) &&
      id.vt != VT_EMPTY) {
    const PROPERTYKEY* keys[] = {
        &PKEY_AppUserModel_ID,
        &PKEY_AppUserModel_RelaunchCommand,
        &PKEY_AppUserModel_RelaunchDisplayNameResource,
        &PKEY_AppUserModel_RelaunchIconResource,
    };
    const PROPVARIANT empty{};
    for (const auto* key : keys) store->SetValue(*key, empty);
    store->Commit();
  }
  ::PropVariantClear(&id);
  store->Release();
}

}  // namespace

void FlutterWindow::OnDestroy() {
  WatchCover(false);
  g_cover_window = nullptr;
  gaia_border_channel_ = nullptr;
  gaia_border_.Hide();
  cover_channel_ = nullptr;
  secure_window_channel_ = nullptr;
  instance_channel_ = nullptr;
  gaia_pipe_channel_ = nullptr;
  gaia_pipe_ = nullptr;
  gaia_tool_pipe_channel_ = nullptr;
  gaia_tool_pipe_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Before Flutter: a plugin handling it would skip this.
  if (message == WM_DESTROY) ClearAppUserModelProperties(hwnd);

  // window_manager's hidden title bar keeps a 1px border along the top on
  // Windows 11 (its version check is backwards), and that pixel hit-tests as
  // the resize edge. With the window's top at the screen's top, as the split
  // hotkey or a snap leaves it, the cursor pushed up there never reaches the
  // app, so the title bar never slides down. Take the pixel back.
  const bool calc_size = message == WM_NCCALCSIZE && wparam;
  const LONG proposed_top =
      calc_size ? reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0].top
                : 0;

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      if (calc_size && !::IsZoomed(hwnd)) {
        RECT& client = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0];
        if (client.top == proposed_top + 1) client.top = proposed_top;
      }
      return *result;
    }
  }

  if (message == show_main_window_message_ && instance_channel_) {
    instance_channel_->InvokeMethod("showMainWindow", nullptr);
    return 0;
  }
  if (message == quit_message_ && instance_channel_) {
    instance_channel_->InvokeMethod("quit", nullptr);
    return 0;
  }
  if (message == show_gaia_message_ && instance_channel_) {
    instance_channel_->InvokeMethod("showGaia", nullptr);
    return 0;
  }
  if (message == kGaiaPipeEventMessage && gaia_pipe_ && gaia_pipe_channel_) {
    for (auto& event : gaia_pipe_->TakeEvents()) {
      switch (event.kind) {
        case GaiaPipe::Event::Kind::kConnected:
          gaia_pipe_channel_->InvokeMethod("connected", nullptr);
          break;
        case GaiaPipe::Event::Kind::kMessage:
          gaia_pipe_channel_->InvokeMethod(
              "message", std::make_unique<flutter::EncodableValue>(
                             std::move(event.data)));
          break;
        case GaiaPipe::Event::Kind::kDisconnected:
          gaia_pipe_channel_->InvokeMethod("disconnected", nullptr);
          break;
      }
    }
    return 0;
  }

  if (message == kGaiaToolPipeEventMessage && gaia_tool_pipe_ &&
      gaia_tool_pipe_channel_) {
    for (auto& event : gaia_tool_pipe_->TakeEvents()) {
      flutter::EncodableMap args{
          {flutter::EncodableValue("id"), flutter::EncodableValue(event.id)}};
      const char* method = "disconnected";
      switch (event.kind) {
        case GaiaToolPipe::Event::Kind::kConnected:
          method = "connected";
          args[flutter::EncodableValue("ancestry")] =
              flutter::EncodableValue(std::move(event.data));
          break;
        case GaiaToolPipe::Event::Kind::kMessage:
          method = "message";
          args[flutter::EncodableValue("line")] =
              flutter::EncodableValue(std::move(event.data));
          break;
        case GaiaToolPipe::Event::Kind::kDisconnected:
          break;
      }
      gaia_tool_pipe_channel_->InvokeMethod(
          method, std::make_unique<flutter::EncodableValue>(std::move(args)));
    }
    return 0;
  }

  if (message == kCoverEventMessage) {
    g_cover_pending = false;
    if (cover_channel_) cover_channel_->InvokeMethod("changed", nullptr);
    return 0;
  }

  if (message == WM_WINDOWPOSCHANGED && secure_ &&
      (reinterpret_cast<const WINDOWPOS*>(lparam)->flags & SWP_SHOWWINDOW)) {
    ApplySecure();
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_SYSCOMMAND:
      // A lone Alt press-and-release (lparam 0) would enter keyboard menu
      // mode, which this frameless window has no menu to show for. The mode
      // is invisible but holds mouse capture on this window, so the Flutter
      // view gets no hover until the next click or key. The global hotkeys
      // are all Ctrl+Alt+<key>: their letter goes to the hotkey, and the
      // floater they open sees only Alt coming up. Alt+Space (lparam ' ')
      // would pop the Restore/Move/Size/Close system menu, which this
      // window's own chrome replaces. The taskbar's right-click menu comes
      // by another route and is unaffected.
      if ((wparam & 0xFFF0) == SC_KEYMENU) {
        return 0;
      }
      break;
    case WM_MENUCHAR:
      // Alt+<letter> that no Flutter shortcut takes looks for a menu
      // mnemonic; with no menu to match, Windows plays the default beep.
      // MNC_CLOSE ends that lookup silently.
      return MAKELRESULT(0, MNC_CLOSE);
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

void FlutterWindow::ApplySecure() {
  HWND window = GetHandle();
  if (!window || !::IsWindowVisible(window)) return;
  // From Windows 10 2004; older ones ignore it.
  ::SetWindowDisplayAffinity(window,
                             secure_ ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE);
}

void FlutterWindow::WatchCover(bool watch) {
  for (HWINEVENTHOOK hook : cover_hooks_) ::UnhookWinEvent(hook);
  cover_hooks_.clear();
  if (!watch) return;
  // Out of context, so the events arrive through this thread's message loop.
  constexpr std::pair<DWORD, DWORD> kEvents[] = {
      {EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND},
      {EVENT_SYSTEM_MINIMIZESTART, EVENT_SYSTEM_MINIMIZEEND},
      {EVENT_OBJECT_SHOW, EVENT_OBJECT_HIDE},
      {EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_LOCATIONCHANGE},
      {EVENT_OBJECT_CLOAKED, EVENT_OBJECT_UNCLOAKED},
  };
  for (const auto& [first, last] : kEvents) {
    HWINEVENTHOOK hook = ::SetWinEventHook(first, last, nullptr, OnWindowEvent,
                                          0, 0, WINEVENT_OUTOFCONTEXT);
    if (hook) cover_hooks_.push_back(hook);
  }
}
