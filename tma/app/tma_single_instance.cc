// Owner: Time And Time Studio
// Date: 2026-11-18

#include "tma/app/tma_single_instance.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <cstdlib>
#include <string>
#include <string_view>
#include <utility>

#include "base/functional/bind.h"
#include "base/location.h"
#include "base/logging.h"

namespace tma {

namespace {

constexpr char kRaiseRequest[] = "raise\n";
HANDLE g_instance_mutex = nullptr;

std::wstring Utf8ToWide(std::string_view value) {
  if (value.empty()) return std::wstring();
  const int size = MultiByteToWideChar(CP_UTF8, 0, value.data(),
                                       static_cast<int>(value.size()), nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring result(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
                      result.data(), size);
  return result;
}

std::wstring MutexName() {
  return L"Local\\TMOS-TMA-" + Utf8ToWide(RuntimeAppId()) + L"-instance";
}

std::wstring PipeName(std::string_view app_id) {
  return L"\\\\.\\pipe\\TMOS-TMA-" + Utf8ToWide(app_id) + L"-activate";
}

std::string* RequestedUrlStorage() {
  static std::string* value = new std::string();
  return value;
}

std::string* RuntimeAppIdStorage() {
  static std::string* value = new std::string();
  return value;
}

int g_runtime_width = 0;
int g_runtime_height = 0;

}  // namespace

void SetRequestedUrl(std::string url) {
  *RequestedUrlStorage() = std::move(url);
}

const std::string& RequestedUrl() {
  return *RequestedUrlStorage();
}

void SetRuntimeAppId(std::string app_id) {
  *RuntimeAppIdStorage() = std::move(app_id);
}

const std::string& RuntimeAppId() {
#ifndef TMA_APP_ID
#define TMA_APP_ID "tma"
#endif
  std::string& value = *RuntimeAppIdStorage();
  if (value.empty()) {
    static std::string* fallback = new std::string(TMA_APP_ID);
    return *fallback;
  }
  return value;
}

void SetRuntimeWindowSize(int width, int height) {
  g_runtime_width = width;
  g_runtime_height = height;
}

int RuntimeWindowWidth() {
#ifndef TMA_MIN_WIDTH
#define TMA_MIN_WIDTH 320
#endif
  return g_runtime_width > 0 ? g_runtime_width : TMA_MIN_WIDTH;
}

int RuntimeWindowHeight() {
#ifndef TMA_MIN_HEIGHT
#define TMA_MIN_HEIGHT 200
#endif
  return g_runtime_height > 0 ? g_runtime_height : TMA_MIN_HEIGHT;
}

int AcquireSingleInstance() {
  if (g_instance_mutex != nullptr) {
    return 1;
  }
  const std::wstring name = MutexName();
  g_instance_mutex = CreateMutexW(nullptr, FALSE, name.c_str());
  if (g_instance_mutex == nullptr) {
    return -1;
  }
  if (GetLastError() == ERROR_ALREADY_EXISTS) {
    CloseHandle(g_instance_mutex);
    g_instance_mutex = nullptr;
    return 0;
  }
  return 1;
}

SingleInstanceServer::SingleInstanceServer() = default;

SingleInstanceServer::~SingleInstanceServer() {
  stop_.store(true);
  if (pipe_handle_ != -1) {
    HANDLE pipe = reinterpret_cast<HANDLE>(pipe_handle_);
    DisconnectNamedPipe(pipe);
    CloseHandle(pipe);
    pipe_handle_ = -1;
  }
  if (thread_.joinable()) {
    thread_.join();
  }
}

bool SingleInstanceServer::Start(std::string_view app_id,
                                 RaiseCallback on_raise) {
  if (pipe_handle_ != -1) {
    return true;
  }
  if (app_id.empty()) {
    return false;
  }
  const std::wstring name = PipeName(app_id);
  HANDLE pipe = CreateNamedPipeW(
      name.c_str(), PIPE_ACCESS_DUPLEX,
      PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
      PIPE_UNLIMITED_INSTANCES, 64, 64, 0, nullptr);
  if (pipe == INVALID_HANDLE_VALUE) {
    PLOG(WARNING) << "cannot create activation pipe";
    return false;
  }
  pipe_handle_ = reinterpret_cast<std::intptr_t>(pipe);
  task_runner_ = base::SequencedTaskRunner::GetCurrentDefault();
  on_raise_ = std::move(on_raise);
  thread_ = std::thread(&SingleInstanceServer::Run, this);
  return true;
}

void SingleInstanceServer::Run() {
  HANDLE pipe = reinterpret_cast<HANDLE>(pipe_handle_);
  while (!stop_.load()) {
    const BOOL connected = ConnectNamedPipe(pipe, nullptr);
    const DWORD error = connected ? ERROR_SUCCESS : GetLastError();
    if (!connected && error != ERROR_PIPE_CONNECTED) {
      if (stop_.load() || error == ERROR_INVALID_HANDLE) {
        break;
      }
      continue;
    }
    char buffer[32] = {};
    DWORD read = 0;
    if (ReadFile(pipe, buffer, sizeof(buffer) - 1, &read, nullptr) &&
        read > 0) {
      const std::string_view request(buffer, static_cast<size_t>(read));
      if (request.find("raise") != std::string_view::npos) {
        task_runner_->PostTask(FROM_HERE, on_raise_);
      }
    }
    FlushFileBuffers(pipe);
    DisconnectNamedPipe(pipe);
  }
}

bool SingleInstanceServer::Activate(std::string_view app_id) {
  if (app_id.empty()) {
    return false;
  }
  const std::wstring name = PipeName(app_id);
  HANDLE pipe = CreateFileW(name.c_str(), GENERIC_WRITE, 0, nullptr,
                            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (pipe == INVALID_HANDLE_VALUE) {
    return false;
  }
  DWORD written = 0;
  const BOOL ok = WriteFile(pipe, kRaiseRequest,
                            static_cast<DWORD>(sizeof(kRaiseRequest) - 1),
                            &written, nullptr);
  CloseHandle(pipe);
  return ok && written == sizeof(kRaiseRequest) - 1;
}

}  // namespace tma
