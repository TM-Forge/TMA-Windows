// Owner: Time And Time Studio
// Date: 2026-10-09 08:50 +0700

#include "tma/app/tma_main_delegate.h"

#include <string>
#include <string_view>
#include <utility>

#include "base/base_switches.h"
#include "base/command_line.h"
#include "base/logging.h"
#include "base/strings/string_split.h"
#include "content/public/browser/content_browser_client.h"
#include "content/public/common/content_switches.h"
#include "content/public/renderer/content_renderer_client.h"
#include "tma/browser/tma_content_browser_client.h"
#include "tma/browser/tma_content_client.h"
#include "tma/renderer/tma_content_renderer_client.h"

namespace tma {

namespace {

void MergeFeatureSwitch(const char* switch_name,
                        const char* feature,
                        base::CommandLine* command_line) {
  const std::string existing = command_line->GetSwitchValueASCII(switch_name);
  for (const std::string& item :
       base::SplitString(existing, ",", base::TRIM_WHITESPACE,
                         base::SPLIT_WANT_NONEMPTY)) {
    if (item == feature) return;
  }
  command_line->AppendSwitchASCII(
      switch_name,
      existing.empty() ? std::string(feature) : existing + "," + feature);
}

// Windows TMA uses ANGLE's D3D11 backend and keeps WebGPU's Vulkan path
// explicitly enabled. Unknown switches from Chromium's default platform
// configuration are never needed by the shell.
void ConfigureTmaGraphics(base::CommandLine* command_line) {
  MergeFeatureSwitch(switches::kEnableFeatures, "Vulkan", command_line);
  command_line->AppendSwitchASCII("use-vulkan", "native");
  command_line->AppendSwitchASCII("use-angle", "d3d11");
  command_line->AppendSwitch("disable-webgl");
  MergeFeatureSwitch(switches::kDisableBlinkFeatures, "FedCm", command_line);
}

}  // namespace

TmaMainDelegate::TmaMainDelegate() = default;

TmaMainDelegate::~TmaMainDelegate() = default;

std::optional<int> TmaMainDelegate::BasicStartupComplete() {
  base::CommandLine* command_line = base::CommandLine::ForCurrentProcess();
  ConfigureTmaGraphics(command_line);
  command_line->AppendSwitchASCII(switches::kEnableLogging, "stderr");
  VLOG(1) << "TMA starting with command line: "
          << command_line->GetCommandLineString();
  return content::ShellMainDelegate::BasicStartupComplete();
}

content::ContentClient* TmaMainDelegate::CreateContentClient() {
  tma_content_client_ = std::make_unique<TmaContentClient>();
  return tma_content_client_.get();
}

content::ContentRendererClient* TmaMainDelegate::CreateContentRendererClient() {
  if (!tma_renderer_client_) {
    tma_renderer_client_ = std::make_unique<TmaContentRendererClient>();
  }
  return tma_renderer_client_.get();
}

content::ContentBrowserClient* TmaMainDelegate::CreateContentBrowserClient() {
  if (!browser_client_) {
    browser_client_ = std::make_unique<TmaContentBrowserClient>();
  }
  return browser_client_.get();
}

}  // namespace tma
