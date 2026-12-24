// Owner: Time And Time Studio
// Date: 2026-10-09 08:50 +0700

#include "tma/browser/tma_platform_delegate.h"

#include <memory>
#include <utility>

#include "base/check.h"
#include "base/functional/bind.h"
#include "base/location.h"
#include "base/task/single_thread_task_runner.h"
#include "content/public/browser/web_contents.h"
#include "content/shell/browser/shell.h"
#include "content/shell/browser/shell_file_select_helper.h"
#include "third_party/skia/include/core/SkColor.h"
#include "tma/browser/tma_view.h"
#include "tma/browser/tma_widget_delegate.h"
#include "ui/aura/window.h"
#include "ui/aura/window_tree_host.h"
#include "ui/color/color_id.h"
#include "ui/color/color_provider.h"
#include "ui/display/screen.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/views/controls/webview/web_contents_set_background_color.h"
#include "ui/views/test/desktop_test_views_delegate.h"
#include "ui/views/widget/desktop_aura/desktop_screen.h"
#include "ui/views/widget/widget.h"
#include "ui/views/widget/widget_delegate.h"
#include "ui/wm/core/wm_state.h"

namespace tma {

struct TmaPlatformDelegate::TmaPlatformData {
  std::unique_ptr<wm::WMState> wm_state;
  std::unique_ptr<display::Screen> screen;
  std::unique_ptr<views::ViewsDelegate> views_delegate;
};

namespace {

TmaView* TmaViewForWidget(views::Widget* widget) {
  return static_cast<TmaView*>(widget->widget_delegate()->GetContentsView());
}

}  // namespace

TmaPlatformDelegate::TmaPlatformDelegate() = default;
TmaPlatformDelegate::~TmaPlatformDelegate() = default;

void TmaPlatformDelegate::Initialize(const gfx::Size& default_window_size) {
  platform_ = std::make_unique<TmaPlatformData>();
  platform_->wm_state = std::make_unique<wm::WMState>();
  if (!display::Screen::HasScreen()) {
    platform_->screen = views::CreateDesktopScreen();
  }
  platform_->views_delegate =
      std::make_unique<views::DesktopTestViewsDelegate>();
}

void TmaPlatformDelegate::CreatePlatformWindow(content::Shell* shell,
                                               const gfx::Size& initial_size) {
  DCHECK(!shell_data_map_.contains(shell));
  if (!main_shell_ && !main_window_closed_) main_shell_ = shell;
  TmaShellData& shell_data = shell_data_map_[shell];
  shell_data.content_size = initial_size;

  auto widget_delegate = std::make_unique<TmaWidgetDelegate>();
  widget_delegate->SetContentsView(std::make_unique<TmaView>(shell));
  widget_delegate->SetHasWindowSizeControls(true);
  shell_data.widget_delegate = std::move(widget_delegate);

  shell_data.window_widget = new views::Widget();
  views::Widget::InitParams params(
      views::Widget::InitParams::NATIVE_WIDGET_OWNS_WIDGET);
  params.bounds = gfx::Rect(initial_size);
  params.remove_standard_frame = true;
  params.delegate = shell_data.widget_delegate.get();
  shell_data.window_widget->Init(std::move(params));
}

gfx::NativeWindow TmaPlatformDelegate::GetNativeWindow(content::Shell* shell) {
  return GetShellData(shell).window_widget->GetNativeWindow();
}

void TmaPlatformDelegate::CleanUp(content::Shell* shell) {
  DCHECK(shell_data_map_.contains(shell));
  shell_data_map_.erase(shell);
}

void TmaPlatformDelegate::SetContents(content::Shell* shell) {
  TmaShellData& shell_data = GetShellData(shell);
  views::Widget* widget = shell_data.window_widget;
  TmaViewForWidget(widget)->SetWebContents(shell->web_contents(),
                                           shell_data.content_size);
  const ui::ColorId background_id = ui::kColorWindowBackground;
  const SkColor background =
      widget->GetColorProvider()->GetColor(background_id);
  views::WebContentsSetBackgroundColor::CreateForWebContentsWithColor(
      shell->web_contents(), background);
  widget->GetNativeWindow()->GetHost()->Show();
  widget->Show();
  shell_data.fullscreen_observer =
      std::make_unique<TmaFullscreenObserver>(shell->web_contents(), widget);
  shell_data.spotify_login_filter =
      std::make_unique<TmaSpotifyLoginFilter>(shell->web_contents());
}

void TmaPlatformDelegate::ResizeWebContent(content::Shell* shell,
                                           const gfx::Size& content_size) {
  shell->web_contents()->Resize(gfx::Rect(content_size));
}

void TmaPlatformDelegate::EnableUIControl(content::Shell* shell,
                                          UIControl control,
                                          bool is_enabled) {}

void TmaPlatformDelegate::SetAddressBarURL(content::Shell* shell,
                                           const GURL& url) {}

void TmaPlatformDelegate::SetIsLoading(content::Shell* shell, bool loading) {}

void TmaPlatformDelegate::SetTitle(content::Shell* shell,
                                   const std::u16string& title) {
  (void)shell;
  (void)title;
}

bool TmaPlatformDelegate::DestroyShell(content::Shell* shell) {
  const bool closing_main = shell == main_shell_;
  if (closing_main) {
    main_shell_ = nullptr;
    main_window_closed_ = true;
  }
  TmaShellData& shell_data = GetShellData(shell);
  shell_data.fullscreen_observer.reset();
  shell_data.spotify_login_filter.reset();
  shell_data.window_widget->CloseNow();
  if (closing_main && !content::Shell::windows().empty()) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce([] { content::Shell::Shutdown(); }));
  }
  return true;
}

void TmaPlatformDelegate::RunFileChooser(
    content::RenderFrameHost* render_frame_host,
    scoped_refptr<content::FileSelectListener> listener,
    const blink::mojom::FileChooserParams& params) {
  content::ShellFileSelectHelper::RunFileChooser(render_frame_host,
                                                 std::move(listener), params);
}

TmaPlatformDelegate::TmaShellData& TmaPlatformDelegate::GetShellData(
    content::Shell* shell) {
  DCHECK(shell_data_map_.contains(shell));
  return shell_data_map_.find(shell)->second;
}

}  // namespace tma
