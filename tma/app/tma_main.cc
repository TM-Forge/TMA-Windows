// Owner: Time And Time Studio
// Date: 2026-10-09 08:50 +0700

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <aclapi.h>
#include <sddl.h>
#include <shellapi.h>

#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "base/base_switches.h"
#include "base/command_line.h"
#include "base/win/dark_mode_support.h"
#include "base/win/win_util.h"
#include "content/public/app/content_main.h"
#include "content/public/app/sandbox_helper_win.h"
#include "sandbox/win/src/sandbox_types.h"
#include "tma/app/tma_main_delegate.h"
#include "tma/app/tma_single_instance.h"

namespace {

using Args = std::span<const char* const>;

void WriteText(DWORD std_handle, std::string_view text) {
  HANDLE handle = GetStdHandle(std_handle);
  if (handle == nullptr || handle == INVALID_HANDLE_VALUE) return;
  DWORD written = 0;
  ::WriteFile(handle, text.data(), static_cast<DWORD>(text.size()), &written,
              nullptr);
}

bool HasAppContainerAce(const std::wstring& path) {
  PSID sid = nullptr;
  if (!::ConvertStringSidToSidW(L"S-1-15-2-2", &sid)) return false;
  PACL dacl = nullptr;
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  const DWORD result = ::GetNamedSecurityInfoW(
      path.c_str(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, nullptr,
      nullptr, &dacl, nullptr, &descriptor);
  bool found = false;
  if (result == ERROR_SUCCESS && dacl) {
    for (DWORD i = 0; i < dacl->AceCount; ++i) {
      void* raw_ace = nullptr;
      if (!::GetAce(dacl, i, &raw_ace)) continue;
      const auto* header = static_cast<const ACE_HEADER*>(raw_ace);
      if (header->AceType != ACCESS_ALLOWED_ACE_TYPE) continue;
      const auto* ace = static_cast<const ACCESS_ALLOWED_ACE*>(raw_ace);
      if (::EqualSid(sid, reinterpret_cast<PSID>(
                              const_cast<DWORD*>(&ace->SidStart)))) {
        found = true;
        break;
      }
    }
  }
  if (descriptor) ::LocalFree(descriptor);
  if (sid) ::LocalFree(sid);
  return found;
}

void EnsureAppContainerExecutableAccess() {
  std::vector<wchar_t> module_path(32768);
  const DWORD length = ::GetModuleFileNameW(
      nullptr, module_path.data(), static_cast<DWORD>(module_path.size()));
  if (length == 0 || length >= module_path.size()) return;
  const std::wstring exe_path(module_path.data(), length);
  if (HasAppContainerAce(exe_path)) return;
  const size_t slash = exe_path.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return;
  const std::wstring directory = exe_path.substr(0, slash);

  wchar_t system_dir[MAX_PATH] = {0};
  const UINT system_len = ::GetSystemDirectoryW(system_dir, MAX_PATH);
  if (system_len == 0 || system_len >= MAX_PATH) return;
  const std::wstring icacls =
      std::wstring(system_dir, system_len) + L"\\icacls.exe";
  std::wstring command = L"\"" + icacls + L"\" \"" + directory +
                         L"\" /grant *S-1-15-2-2:(OI)(CI)(RX) /T /Q";
  std::vector<wchar_t> command_line(command.begin(), command.end());
  command_line.push_back(L'\0');

  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESHOWWINDOW;
  startup.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION process = {};
  if (::CreateProcessW(icacls.c_str(), command_line.data(), nullptr, nullptr,
                       FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &startup,
                       &process)) {
    ::WaitForSingleObject(process.hProcess, 5000);
    ::CloseHandle(process.hProcess);
    ::CloseHandle(process.hThread);
  }
}

bool LaunchedByChromium(Args args) {
  for (const char* const arg : args) {
    if (std::string_view(arg).starts_with("--type=")) {
      return true;
    }
  }
  return false;
}

bool PrintVersion(Args args) {
  if (args.size() != 1) {
    return false;
  }
  const std::string_view arg(args.front());
  if (arg == "--version") {
    const std::string line =
        std::string(TMA_APP_NAME) + " " + TMA_VERSION + "\n";
    WriteText(STD_OUTPUT_HANDLE, line);
    return true;
  }
  if (arg == "--version-browser") {
    const std::string line =
        std::string("Chromium ") + TMA_CHROMIUM_VERSION + "\n";
    WriteText(STD_OUTPUT_HANDLE, line);
    return true;
  }
  return false;
}

bool ValidUrl(std::string_view value) {
  if (value.empty() || value.size() > 8192) return false;
  const size_t colon = value.find(':');
  if (colon == std::string_view::npos || colon == 0) return false;
  const char first = value[0];
  if (!((first >= 'a' && first <= 'z') || (first >= 'A' && first <= 'Z'))) {
    return false;
  }
  for (size_t i = 1; i < colon; i++) {
    const char c = value[i];
    if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
          (c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.')) {
      return false;
    }
  }
  for (char c : value) {
    const unsigned char u = static_cast<unsigned char>(c);
    if (u <= 0x20 || u == 0x7f) return false;
  }
  return true;
}

bool ValidAppId(std::string_view value) {
  if (value.empty() || value.size() > 64) return false;
  for (char c : value) {
    if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
          (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-')) {
      return false;
    }
  }
  return true;
}

bool ParseSize(std::string_view value, int* width, int* height) {
  const size_t x = value.find_first_of("xX");
  if (x == std::string_view::npos || x == 0 || x + 1 >= value.size()) {
    return false;
  }
  int w = 0;
  int h = 0;
  for (size_t i = 0; i < value.size(); i++) {
    if (i == x) continue;
    const char c = value[i];
    if (c < '0' || c > '9') return false;
    int* target = i < x ? &w : &h;
    *target = *target * 10 + (c - '0');
    if (*target > 16384) return false;
  }
  if (w < 64 || h < 64) return false;
  *width = w;
  *height = h;
  return true;
}

void RefuseArguments(Args args) {
  std::string joined;
  bool first = true;
  for (const char* const arg : args) {
    if (!first) joined += ' ';
    first = false;
    joined += arg;
  }
  std::string message = "error: TMA refused '";
  message += joined;
  message +=
      "'.\n"
      "       Every option must start with '--'.\n"
      "       Accepted: --version, --version-browser, --activate,\n"
      "       --open-url URL, --app-id ID, --size WxH.\n";
  WriteText(STD_ERROR_HANDLE, message);
}

void PrintValueError(std::string_view label, std::string_view value) {
  std::string message = "error: ";
  message.append(label);
  message.append(": ");
  message.append(value);
  message.push_back('\n');
  WriteText(STD_ERROR_HANDLE, message);
}

bool ActivateExistingInstance() {
  return tma::SingleInstanceServer::Activate(tma::RuntimeAppId());
}

std::string WideToUtf8(const wchar_t* value) {
  if (!value) return std::string();
  const int size = WideCharToMultiByte(CP_UTF8, 0, value, -1, nullptr, 0,
                                       nullptr, nullptr);
  if (size <= 1) return std::string();
  std::string out(static_cast<size_t>(size - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, value, -1, out.data(), size, nullptr,
                      nullptr);
  return out;
}

int RunTma(int argc, const char** argv, HINSTANCE instance) {
  const Args all{argv, static_cast<size_t>(argc)};
  const Args tail = all.subspan(1);
  const bool is_browser = !LaunchedByChromium(tail);
  bool activate_requested = false;
  std::string url;
  std::string app_id;
  std::string icon_path;
  int width = 0;
  int height = 0;

  if (!tail.empty() && is_browser) {
    if (PrintVersion(tail)) return 0;
    for (size_t i = 0; i < tail.size();) {
      const std::string_view arg(tail[i]);
      if (arg == "--activate") {
        activate_requested = true;
        i++;
        continue;
      }
      if (arg == "--open-url" || arg == "--app-id" || arg == "--size" ||
          arg == "--icon") {
        if (i + 1 >= tail.size()) {
          RefuseArguments(tail);
          return 2;
        }
        const std::string_view value(tail[i + 1]);
        if (arg == "--open-url") {
          if (!ValidUrl(value)) {
            PrintValueError("invalid URL", value);
            return 2;
          }
          url.assign(value);
        } else if (arg == "--app-id") {
          if (!ValidAppId(value)) {
            PrintValueError("invalid app id", value);
            return 2;
          }
          app_id.assign(value);
        } else if (arg == "--icon") {
          if (value.empty()) {
            PrintValueError("invalid icon path", value);
            return 2;
          }
          icon_path.assign(value);
        } else {
          if (!ParseSize(value, &width, &height)) {
            PrintValueError("invalid size (expected WxH)", value);
            return 2;
          }
        }
        i += 2;
        continue;
      }
      if (arg.starts_with("--open-url=")) {
        const std::string_view value = arg.substr(11);
        if (!ValidUrl(value)) {
          PrintValueError("invalid URL", value);
          return 2;
        }
        url.assign(value);
        i++;
        continue;
      }
      if (arg.starts_with("--app-id=")) {
        const std::string_view value = arg.substr(9);
        if (!ValidAppId(value)) {
          PrintValueError("invalid app id", value);
          return 2;
        }
        app_id.assign(value);
        i++;
        continue;
      }
      if (arg.starts_with("--size=")) {
        const std::string_view value = arg.substr(7);
        if (!ParseSize(value, &width, &height)) {
          PrintValueError("invalid size (expected WxH)", value);
          return 2;
        }
        i++;
        continue;
      }
      if (arg.starts_with("--icon=")) {
        const std::string_view value = arg.substr(7);
        if (value.empty()) {
          PrintValueError("invalid icon path", value);
          return 2;
        }
        icon_path.assign(value);
        i++;
        continue;
      }
      RefuseArguments(tail);
      return 2;
    }
  }

  if (is_browser) {
    bool missing = false;
    if (app_id.empty()) {
      WriteText(STD_ERROR_HANDLE, "error: TMA requires --app-id ID\n");
      missing = true;
    } else {
      tma::SetRuntimeAppId(app_id);
    }
    if (!app_id.empty() && activate_requested && url.empty()) {
      if (ActivateExistingInstance()) return 0;
    }
    if (width <= 0 || height <= 0) {
      WriteText(STD_ERROR_HANDLE, "error: TMA requires --size WxH\n");
      missing = true;
    }
    if (url.empty()) {
      WriteText(STD_ERROR_HANDLE, "error: TMA requires --open-url URL\n");
      missing = true;
    }
    if (missing) return 2;
    tma::SetRuntimeWindowSize(width, height);
    tma::SetRuntimeIconPath(icon_path);
    tma::SetRequestedUrl(url);
  }

  if (is_browser) EnsureAppContainerExecutableAccess();
  base::win::PinUser32();
  base::win::AllowDarkModeForApp(true);
  sandbox::SandboxInterfaceInfo sandbox_info = {nullptr};
  content::InitializeSandboxInfo(&sandbox_info);

  tma::TmaMainDelegate delegate;
  content::ContentMainParams params(&delegate);
  params.instance = instance;
  params.sandbox_info = &sandbox_info;
  return content::ContentMain(std::move(params));
}

}  // namespace

int APIENTRY wWinMain(HINSTANCE instance, HINSTANCE, wchar_t*, int) {
  // Declare per-monitor DPI awareness before creating any window. Without it
  // Windows bitmap-stretches the whole window on scaled displays, which makes
  // the UI text and custom title-bar glyphs look blurry.
  if (HMODULE user32 = ::GetModuleHandleW(L"user32.dll")) {
    using SetDpiAwarenessFn = BOOL(WINAPI*)(DPI_AWARENESS_CONTEXT);
    auto set_awareness = reinterpret_cast<SetDpiAwarenessFn>(
        ::GetProcAddress(user32, "SetProcessDpiAwarenessContext"));
    if (set_awareness) {
      set_awareness(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    } else {
      ::SetProcessDPIAware();
    }
  }

  // Initialize the command line before sandbox setup. ContentMain needs it,
  // and sandbox initialization uses it to classify child process types.
  base::CommandLine::Init(0, nullptr);

  // Split the raw command line without delay-loading shell32.dll, which is
  // unavailable inside the sandboxed renderer process. base::CommandLine
  // itself uses this apiset when present; fall back for older systems.
  using CommandLineToArgvWFn = LPWSTR*(WINAPI*)(LPCWSTR, int*);
  int argc = 0;
  LPWSTR* wide_argv = nullptr;
  HMODULE shell32_apiset = ::LoadLibraryExW(
      L"api-ms-win-downlevel-shell32-l1-1-0.dll", nullptr,
      LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (shell32_apiset) {
    auto fn = reinterpret_cast<CommandLineToArgvWFn>(
        ::GetProcAddress(shell32_apiset, "CommandLineToArgvW"));
    if (fn) wide_argv = fn(::GetCommandLineW(), &argc);
  }
  if (!wide_argv) {
    wide_argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  }
  if (!wide_argv) {
    if (shell32_apiset) ::FreeLibrary(shell32_apiset);
    return 1;
  }

  std::vector<std::string> storage;
  storage.reserve(static_cast<size_t>(argc));
  const std::span<wchar_t*> wide_args(wide_argv, static_cast<size_t>(argc));
  for (wchar_t* arg : wide_args) {
    storage.push_back(WideToUtf8(arg));
  }
  ::LocalFree(wide_argv);
  if (shell32_apiset) ::FreeLibrary(shell32_apiset);

  std::vector<const char*> argv;
  argv.reserve(storage.size());
  for (const std::string& arg : storage) argv.push_back(arg.c_str());
  return RunTma(argc, argv.data(), instance);
}
