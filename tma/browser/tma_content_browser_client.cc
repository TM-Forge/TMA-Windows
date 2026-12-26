// Owner: Time And Time Studio
// Date: 2026-10-09 08:50 +0700

#include "tma/browser/tma_content_browser_client.h"
#include "tma/browser/tma_network_allowlist.h"
#include "third_party/blink/public/common/loader/url_loader_throttle.h"

#include <string>
#include <utility>

#include "content/shell/browser/shell_content_browser_client.h"
#include "services/network/public/cpp/resource_request.h"
#include "services/network/public/mojom/network_context.mojom.h"
#include "tma/browser/tma_browser_main_parts.h"
#include "third_party/blink/public/common/user_agent/user_agent_metadata.h"
#include "third_party/blink/public/common/web_preferences/web_preferences.h"
#include "ui/native_theme/native_theme.h"

namespace tma {

TmaContentBrowserClient::TmaContentBrowserClient() = default;

TmaContentBrowserClient::~TmaContentBrowserClient() = default;

std::vector<std::unique_ptr<blink::URLLoaderThrottle>>
TmaContentBrowserClient::CreateURLLoaderThrottles(
    const network::ResourceRequest& request,
    content::BrowserContext* browser_context,
    const base::RepeatingCallback<content::WebContents*()>& wc_getter,
    content::NavigationUIData* navigation_ui_data,
    content::FrameTreeNodeId frame_tree_node_id,
    std::optional<int64_t> navigation_id) {
  auto throttles = content::ShellContentBrowserClient::CreateURLLoaderThrottles(
      request, browser_context, wc_getter, navigation_ui_data,
      frame_tree_node_id, navigation_id);
  throttles.push_back(CreateNetworkAllowlistThrottle());
  return throttles;
}


std::unique_ptr<content::BrowserMainParts>
TmaContentBrowserClient::CreateBrowserMainParts(bool is_integration_test) {
  auto parts = std::make_unique<TmaBrowserMainParts>();
  // Required by ShellContentBrowserClient whenever CreateBrowserMainParts() is
  // overridden in a subclass.
  set_browser_main_parts(parts.get());
  return parts;
}

void TmaContentBrowserClient::OverrideWebPreferences(
    content::WebContents* web_contents,
    content::SiteInstance& main_frame_site,
    blink::web_pref::WebPreferences* prefs) {
  content::ShellContentBrowserClient::OverrideWebPreferences(
      web_contents, main_frame_site, prefs);

  // Follow the Windows NativeTheme colour scheme for pages that do not pick
  // one themselves. blink::mojom::PreferredColorScheme has no "no preference"
  // value, so an undecided theme keeps the base implementation's choice.
  if (ui::NativeTheme::GetInstanceForWeb()->preferred_color_scheme() ==
      ui::NativeTheme::PreferredColorScheme::kDark) {
    prefs->preferred_color_scheme = blink::mojom::PreferredColorScheme::kDark;
  }
}

void TmaContentBrowserClient::ConfigureNetworkContextParamsForShell(
    content::BrowserContext* context,
    network::mojom::NetworkContextParams* context_params,
    cert_verifier::mojom::CertVerifierCreationParams*
        cert_verifier_creation_params) {
  content::ShellContentBrowserClient::ConfigureNetworkContextParamsForShell(
      context, context_params, cert_verifier_creation_params);
  // The content_shell embedder does not provide a CookieEncryptionProvider.
  context_params->enable_encrypted_cookies = false;
  // TMA-Windows builds Chromium with enable_device_bound_sessions = false.
  // The stock shell default enables the matching runtime feature, which makes
  // URLRequestContextBuilder::set_has_device_bound_session_service() hit
  // NOTREACHED() and kills the network service at startup.
  context_params->device_bound_sessions_enabled = false;
}

// Keep Client Hints consistent with the Chromium version and the classic UA
// string inherited from ShellContentBrowserClient. Asset decoding and site
// behavior must be tested separately from these metadata values.
blink::UserAgentMetadata TmaContentBrowserClient::GetUserAgentMetadata() {
  const std::string full = TMA_CHROMIUM_VERSION;
  const std::string major = full.substr(0, full.find('.'));

  blink::UserAgentMetadata metadata;
  metadata.brand_version_list.emplace_back("Chrome", major);
  metadata.brand_full_version_list.emplace_back("Chrome", full);
  metadata.full_version = full;
  metadata.platform = "Windows";
  metadata.platform_version = "";
  metadata.architecture = "x86";
  metadata.model = "";
  metadata.bitness = "64";
  metadata.form_factors = {blink::kDesktopFormFactor};
  return metadata;
}

}  // namespace tma
