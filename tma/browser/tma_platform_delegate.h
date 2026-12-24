// Owner: Time And Time Studio
// Date: 2026-10-09 08:50 +0700

#ifndef TMA_BROWSER_TMA_PLATFORM_DELEGATE_H_
#define TMA_BROWSER_TMA_PLATFORM_DELEGATE_H_

#include <memory>
#include <string>

#include "base/containers/flat_map.h"
#include "base/memory/raw_ptr.h"
#include "content/shell/browser/shell_platform_delegate.h"
#include "tma/browser/tma_fullscreen.h"
#include "tma/browser/tma_spotify_login_filter.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/gfx/geometry/size.h"
#include "ui/gfx/native_ui_types.h"

class GURL;

namespace content {
class Shell;
}

namespace views {
class Widget;
class WidgetDelegate;
}  // namespace views

namespace tma {

// Owns the TMA top-level windows and process-wide Views state on Windows.
// Mirrors content::ShellPlatformDelegate but draws TMA's own client-side
// frame and keeps its own per-Shell map.
class TmaPlatformDelegate : public content::ShellPlatformDelegate {
 public:
  TmaPlatformDelegate();
  TmaPlatformDelegate(const TmaPlatformDelegate&) = delete;
  TmaPlatformDelegate& operator=(const TmaPlatformDelegate&) = delete;
  ~TmaPlatformDelegate() override;

  // content::ShellPlatformDelegate:
  void Initialize(const gfx::Size& default_window_size) override;
  void CreatePlatformWindow(content::Shell* shell,
                            const gfx::Size& initial_size) override;
  gfx::NativeWindow GetNativeWindow(content::Shell* shell) override;
  void CleanUp(content::Shell* shell) override;
  void SetContents(content::Shell* shell) override;
  void ResizeWebContent(content::Shell* shell,
                        const gfx::Size& content_size) override;
  void EnableUIControl(content::Shell* shell,
                       UIControl control,
                       bool is_enabled) override;
  void SetAddressBarURL(content::Shell* shell, const GURL& url) override;
  void SetIsLoading(content::Shell* shell, bool loading) override;
  void SetTitle(content::Shell* shell, const std::u16string& title) override;
  bool DestroyShell(content::Shell* shell) override;
  void RunFileChooser(content::RenderFrameHost* render_frame_host,
                      scoped_refptr<content::FileSelectListener> listener,
                      const blink::mojom::FileChooserParams& params) override;

 private:
  struct TmaShellData {
    gfx::Size content_size;
    std::unique_ptr<views::WidgetDelegate> widget_delegate;
    raw_ptr<views::Widget> window_widget = nullptr;
    std::unique_ptr<TmaFullscreenObserver> fullscreen_observer;
    std::unique_ptr<TmaSpotifyLoginFilter> spotify_login_filter;
  };

  struct TmaPlatformData;

  TmaShellData& GetShellData(content::Shell* shell);

  base::flat_map<content::Shell*, TmaShellData> shell_data_map_;
  raw_ptr<content::Shell> main_shell_ = nullptr;
  bool main_window_closed_ = false;
  std::unique_ptr<TmaPlatformData> platform_;
};

}  // namespace tma

#endif  // TMA_BROWSER_TMA_PLATFORM_DELEGATE_H_
