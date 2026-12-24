// Owner: Time And Time Studio
// Date: 2026-10-09 08:50 +0700

#include "tma/browser/tma_browser_main_parts.h"

#include <memory>

#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/memory/ref_counted_memory.h"
#include "content/shell/browser/shell.h"
#include "content/shell/browser/shell_browser_context.h"
#include "net/base/module/net_module.h"
#include "net/grit/net_resources.h"
#include "tma/app/tma_single_instance.h"
#include "tma/browser/tma_metrics.h"
#include "tma/browser/tma_platform_delegate.h"
#include "ui/base/resource/resource_bundle.h"
#include "ui/gfx/geometry/size.h"
#include "ui/views/widget/widget.h"
#include "url/gurl.h"

namespace tma {

namespace {

// Percent-encoded page, shown only if main() allowed a URL through that GURL
// still rejects. A launch with no URL is refused before Chromium starts.
constexpr char kInvalidUrlPage[] =
    "data:text/html;charset=utf-8,"
    "%3C!doctype%20html%3E%3Cmeta%20charset%3Dutf-8%3E"
    "%3Ctitle%3E" TMA_APP_NAME "%3C%2Ftitle%3E"
    "%3Cbody%20style%3D%22font%3A16px%20system-ui%2Csans-serif%3B"
    "margin%3A4rem%3Bcolor%3A%23444%22%3E"
    "%3Ch1%3E" TMA_APP_NAME "%3C%2Fh1%3E"
    "%3Cp%3EThe%20URL%20supplied%20at%20runtime%20is%20not%20usable.%3C%2Fp%3E"
    "%3Cp%3EStart%20TMA%20with%20%3Ccode%3E--open-url%20URL%3C%2Fcode%3E%20"
    "or%20a%20URL%20argument.%3C%2Fp%3E"
    "%3C%2Fbody%3E";

// Content shell registers a resource provider so that net/ can look up
// IDR_DIR_HEADER_HTML (used to render directory listings). TMA re-registers
// the equivalent provider because it deliberately skips the DevTools HTTP
// handler that would otherwise be started alongside it.
scoped_refptr<base::RefCountedMemory> TmaPlatformResourceProvider(int key) {
  if (key == IDR_DIR_HEADER_HTML) {
    return ui::ResourceBundle::GetSharedInstance().LoadDataResourceBytes(
        IDR_DIR_HEADER_HTML);
  }
  return nullptr;
}

}  // namespace

TmaBrowserMainParts::TmaBrowserMainParts() = default;

TmaBrowserMainParts::~TmaBrowserMainParts() = default;

int TmaBrowserMainParts::PreMainMessageLoopRun() {
  InitializeBrowserContexts();
  content::Shell::Initialize(CreateShellPlatformDelegate());
  net::NetModule::SetResourceProvider(TmaPlatformResourceProvider);

  // Deliberately not calling
  // content::ShellDevToolsManagerDelegate::StartHttpHandler() here: TMA is a
  // display shell and must not open a remote debugging port. The matching
  // StopHttpHandler() in ShellBrowserMainParts::PostMainMessageLoopRun() is
  // safe to call without a preceding Start.
  InitializeMessageLoopContext();
  return 0;
}

void TmaBrowserMainParts::InitializeMessageLoopContext() {
  // The window opens at min_width x min_height from tma.conf -- which is also
  // the floor, so there is no size between what opens and what may be asked
  // for -- and nothing can change it: the --window-size switch is deliberately
  // gone.
  shell_ = content::Shell::CreateNewWindow(
      browser_context(), GetStartupURL(), /*site_instance=*/nullptr,
      gfx::Size(RuntimeWindowWidth(), RuntimeWindowHeight()));

  // The launch lock in managed_app_lifecycle.sh is the authority on "already
  // running"; this socket only exists so that a second launch can raise the
  // window instead of doing nothing. Failure to bind is not fatal.
  activation_server_ = std::make_unique<SingleInstanceServer>();
  if (!activation_server_->Start(
          RuntimeAppId(),
          base::BindRepeating(&TmaBrowserMainParts::RaiseWindow,
                              base::Unretained(this)))) {
    LOG(WARNING) << "activation pipe unavailable; a repeated launch will "
                    "not raise the existing window";
  }
}

void TmaBrowserMainParts::RaiseWindow() {
  if (!shell_) {
    return;
  }
  gfx::NativeWindow native_window = shell_->window();
  if (!native_window) {
    return;
  }
  views::Widget* widget =
      views::Widget::GetWidgetForNativeWindow(native_window);
  if (!widget) {
    return;
  }
  if (widget->IsMinimized()) {
    widget->Restore();
  }
  widget->Show();
  widget->Activate();
}

GURL TmaBrowserMainParts::GetStartupURL() const {
  // TMA has no compiled-in startup URL. main() refuses a launch with no URL;
  // this validates the runtime URL that was supplied.
  const GURL requested(RequestedUrl());
  if (requested.is_valid() && requested.has_scheme()) {
    return requested;
  }
  LOG(WARNING) << "requested TMA URL is not usable: " << RequestedUrl();
  return GURL(kInvalidUrlPage);
}

std::unique_ptr<content::ShellPlatformDelegate>
TmaBrowserMainParts::CreateShellPlatformDelegate() {
  // content::ShellBrowserMainParts::CreateShellPlatformDelegate() returns the
  // stock content::ShellPlatformDelegate, which would create a content-shell
  // window with a native frame. TMA needs its own.
  return std::make_unique<TmaPlatformDelegate>();
}

}  // namespace tma
