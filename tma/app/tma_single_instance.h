// Owner: Time And Time Studio
// Date: 2026-11-18

#ifndef TMA_APP_TMA_SINGLE_INSTANCE_H_
#define TMA_APP_TMA_SINGLE_INSTANCE_H_

#include <atomic>
#include <cstdint>
#include <string>
#include <string_view>
#include <thread>

#include "base/functional/callback.h"
#include "base/memory/scoped_refptr.h"
#include "base/task/sequenced_task_runner.h"

namespace tma {

// Windows process-lifetime named-mutex lock.
// Returns 1 when this process owns the lock, 0 when another instance owns it,
// and -1 when the lock cannot be checked.
int AcquireSingleInstance();

// Shared TMA runtime values. The Windows binary has no compiled-in app id or
// window size; every launch must pass --app-id / --size / --open-url.
void SetRequestedUrl(std::string url);
const std::string& RequestedUrl();
void SetRuntimeAppId(std::string app_id);
const std::string& RuntimeAppId();
void SetRuntimeWindowSize(int width, int height);
int RuntimeWindowWidth();
int RuntimeWindowHeight();
// Optional window/taskbar icon supplied by the host app (e.g. TMG's .ico).
void SetRuntimeIconPath(std::string path);
const std::string& RuntimeIconPath();

// Named-pipe activation server for a running Windows TMA instance.
class SingleInstanceServer {
 public:
  using RaiseCallback = base::RepeatingClosure;

  SingleInstanceServer();
  SingleInstanceServer(const SingleInstanceServer&) = delete;
  SingleInstanceServer& operator=(const SingleInstanceServer&) = delete;
  ~SingleInstanceServer();

  bool Start(std::string_view app_id, RaiseCallback on_raise);
  static bool Activate(std::string_view app_id);

 private:
  void Run();

  std::intptr_t pipe_handle_ = -1;
  std::atomic<bool> stop_{false};
  std::thread thread_;
  scoped_refptr<base::SequencedTaskRunner> task_runner_;
  RaiseCallback on_raise_;
};

}  // namespace tma

#endif  // TMA_APP_TMA_SINGLE_INSTANCE_H_
