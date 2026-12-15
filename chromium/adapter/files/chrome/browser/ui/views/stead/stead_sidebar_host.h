// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SIDEBAR_HOST_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SIDEBAR_HOST_H_

#include <stdint.h>

#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/timer/timer.h"
#include "chrome/browser/ui/tabs/tab_strip_model_observer.h"
#include "chrome/browser/ui/views/stead/stead_sidebar_model.h"
#include "chrome/browser/ui/views/stead/stead_space_tag.h"
#include "chrome/browser/ui/views/stead/stead_spaces.h"
#include "components/prefs/pref_change_registrar.h"
#include "ui/base/page_transition_types.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/views/widget/widget.h"
#include "ui/views/widget/widget_observer.h"
#include "url/gurl.h"

class BrowserWindowInterface;
class Profile;
namespace base {
class FilePath;
}
#ifdef __OBJC__
@class NSEvent;
#else
class NSEvent;
#endif
struct BrowserLayoutParams;

namespace content {
class WebContents;
}

namespace views {
class NativeViewHost;
class View;
}  // namespace views

namespace stead {

struct SteadShellApi;
struct ActionSink;
struct ObjCStorage;
class SteadOmnibox;

// Hosts the GPUI sidebar (libstead_shell.dylib) at the leading edge of one
// normal browser window and bridges it to that window's TabStripModel.
//
// BrowserView owns the window, event loop, navigation services and page.
// A full-height NSView hosts GPUI, with a temporary native text editor for
// the address field. Width zero restores the stock window after a failure.
class SteadSidebarHost : public TabStripModelObserver,
                         public views::WidgetObserver {
 public:
  // Returns nullptr unless --stead-shell is present and `browser` is a normal
  // tabbed window. `browser_view` must already be in a widget. Loading and
  // mounting finish asynchronously; on failure the host goes inert.
  static std::unique_ptr<SteadSidebarHost> MaybeCreate(
      BrowserWindowInterface* browser,
      views::View* browser_view);

  SteadSidebarHost(const SteadSidebarHost&) = delete;
  SteadSidebarHost& operator=(const SteadSidebarHost&) = delete;
  ~SteadSidebarHost() override;

  // Width in DIPs to reserve at the leading edge; 0 when inactive. It springs
  // between the sidebar's width and a narrow gap as the sidebar docks and
  // goes away.
  int width() const { return active_ ? reserved_ : 0; }

  // Corner radius in DIPs for the inset page card, concentric with the
  // window's rounded corners (`inner = outer - inset`).
  float page_corner_radius() const;

  void FocusAddress(const std::u16string& text);
  // The extensions menu, from the shell's button drawn at `rect`
  // ("x,y,w,h" in the container's points, top-left origin); open, closes it.
  // Moves the split view holding the tab at `index`, both its tabs, to
  // before the tab `to` names in the strip without that tab.
  void MoveSplit(int index, int to);
  void ShowExtensionsMenu(const std::string& rect);
  // Arc's command bar, floating over the window: for the page's address, or
  // empty for a tab it opens.
  void OpenCommandBar(bool new_tab, const std::u16string& text = {});
  // Docks the sidebar or sends it away, animated. Away, the pointer at the
  // window's leading edge brings it back over the page, which stays put.
  void SetCollapsed(bool collapsed);
  bool collapsed() const { return collapsed_; }
  base::RepeatingCallback<bool(const std::u16string&)> submit;
  base::RepeatingClosure page_info;
  base::RepeatingCallback<bool()> insecure;

  // Bounds relative to BrowserView for native mouse hit testing.
  gfx::Rect bounds() const;

  // Positions the sidebar from the frame's layout params in BrowserView-local
  // coordinates (before the sidebar inset is applied). The sidebar spans the
  // full height, with the native traffic lights in the GPUI toolbar row.
  // `visible` is false e.g. in tab (content) fullscreen.
  void Layout(const BrowserLayoutParams& local_params, bool visible);

  // Unmounts the shell and removes the view. Safe to call more than once.
  // BrowserView calls it when its widget is destroying, before tabs go away.
  void Shutdown();

  // TabStripModelObserver:
  void OnTabStripModelChanged(
      TabStripModel* tab_strip_model,
      const TabStripModelChange& change,
      const TabStripSelectionChange& selection) override;
  void OnTabChangedAt(tabs::TabInterface* tab,
                      TabChangeType change_type) override;
  void OnSplitTabChanged(const SplitTabChange& change) override;
  void OnTabPinnedStateChanged(tabs::TabInterface* tab, int index) override;
  void OnTabBlockedStateChanged(tabs::TabInterface* tab) override;
  void OnTabStripModelDestroyed(TabStripModel* tab_strip_model) override;

  // views::WidgetObserver: the extensions menu closing.
  void OnWidgetDestroying(views::Widget* widget) override;

  // Entry point for deferred actions from the shell. Public for the task
  // posted by the C trampoline; not for other callers.
  void HandleAction(std::string action, uint64_t tab_id, std::string value);

  // Settings operates on the front regular window, even while its own
  // native window has focus.
  static bool OpenSpace(const std::string& id, bool new_tab);
  // The menu bar's Spaces menu (stead_spaces_menu.mm): the front window's
  // spaces, setting `shown` to the one it shows (none without a window); and
  // New Space…, whose popover hangs from the sidebar's +.
  static std::vector<SpaceInfo> MenuSpaces(std::string* shown);
  static bool NewSpaceFromMenu();
  // The link menu's Open Link in Space: the spaces `browser`'s window can
  // open a link in, every one but the shown (none in a private window), false
  // when it has no sidebar; and opening `url` in one, turned to.
  static bool OtherSpaces(const BrowserWindowInterface* browser,
                          std::vector<SpaceInfo>* spaces);
  static bool OpenLinkInSpace(BrowserWindowInterface* browser,
                              const std::string& id,
                              const GURL& url);

  // Chromium's tab-switching commands (Control-Tab, Command-Option-arrows,
  // Command-1 to 9) for `browser`'s window, kept to the tabs its sidebar
  // shows, in that order, wrapping: the strip also holds other spaces' tabs
  // and a hidden blank one. `number` counts from 0; -1 is the last. False
  // when the window has no sidebar, for Chromium's own handling.
  static bool SelectAdjacentTab(BrowserWindowInterface* browser, int delta);
  static bool SelectNumberedTab(BrowserWindowInterface* browser, int number);
  // Search Tabs (Command-Shift-A): the command bar lists the window's open
  // tabs, every space's, the last used first, for typing to find one. False
  // when the window has no sidebar, for Chrome's tab search.
  static bool SearchTabs(BrowserWindowInterface* browser);
  // Tab › Close Other Tabs and Close Tabs Below, from the menu bar: as the
  // tab menu's, kept to the space shown. False without a sidebar.
  static bool CloseOtherTabs(BrowserWindowInterface* browser, bool below);
  // Whether Chrome's tab pickers (Split View's Choose a Tab) list `tab`: in a
  // window with a sidebar, only the shown space's tabs, not its pinned tiles
  // or the hidden blank tab.
  static bool ListsTab(tabs::TabInterface* tab);
  static bool OpenInProfile(Profile* profile, const GURL& url);
  // The profile of the space `browser`'s sidebar shows, or null for a window
  // without one.
  static Profile* ShownProfile(const BrowserWindowInterface* browser);
  static bool OwnsWindow(const base::FilePath& path);
  static bool LeaveProfile(const base::FilePath& path);

 private:
  SteadSidebarHost(BrowserWindowInterface* browser, views::View* browser_view);

  void Start();
  void OnLibraryLoaded(const SteadShellApi* api);
  void Fail(const char* reason);
  void TearDown(bool relayout);

  void ScheduleSync();
  // ⌘S and ⌘⇧C in this window; whether |event| was one of them.
  bool HandleShortcut(NSEvent* event);

  // The sidebar over the page while away, from the pointer at the edge.
  void SetPeeking(bool peeking);
  // Steps the springs a frame; stops the clock once they rest.
  void Tick();
  // Moves the sidebar, the page corners beside it, the edge that brings it
  // back and the traffic lights to the springs' current values.
  void Place();
  // Over the page: above whatever the page added since.
  void BringToFront();

  // The address field. Suggestions changed, or editing ended.
  void OnOmniboxChanged();
  void OnEditingEnded();
  // Opens the suggestion at `index` (switching to its tab if open), ending
  // the edit. Returns whether there was one.
  bool OpenSuggestion(int index);
  // Opens `url` where the command bar opens things: a new tab for Arc's new
  // tab, else this one; `switch_to_tab` first looks for a tab showing it.
  bool Open(const GURL& url, ui::PageTransition transition, bool switch_to_tab);
  // The favicon id for a suggestion's page, fetching it the first time;
  // 0 until it has arrived.
  uint64_t SuggestionIcon(const GURL& url);
  // Whether `url` is a search engine's results; its name and the query.
  bool SearchTerms(const GURL& url,
                   std::u16string* engine,
                   std::u16string* terms) const;
  void SyncNow();
  WindowSnapshot BuildSnapshot(bool* icons_changed);

  // Resolves `tab_id` to an index in this window's model; kNoTab if unknown
  // or in another window. When `allow_active` and `tab_id` is 0, the active
  // tab's index.
  int ResolveTab(uint64_t tab_id, bool allow_active) const;

  // Puts a tab in the space this window shows (or `space`), saved in the
  // session.
  void PlaceInSpace(content::WebContents* contents,
                    const std::string& space = std::string());

  // A space with no tabs shows its profile's blank tab, which is never
  // listed. EnsureEmptyTab makes it if needed (and shows it
  // when `show`); Settle, after Chromium picks a tab itself (closing one),
  // keeps the window in its space: on the nearest of its tabs, else blank.
  void EnsureEmptyTab(bool show);
  // A new tab is the command bar over the empty page: Chrome's new tab page,
  // however it was opened (a new window, File > New Tab), gives way to it.
  // `shown_before` is the tab shown when it opened, if any.
  void ReplaceNewTabPage(content::WebContents* contents,
                         content::WebContents* shown_before = nullptr);
  void ScheduleSettle();
  void Settle();
  // The index of the unpinned tab of the shown space nearest `index`, other
  // than `skip`; or kNoTab.
  int NearestInSpace(int index, int skip) const;
  // Strip indices of the tabs the sidebar shows, in its order.
  std::vector<int> ShownTabs() const;
  static SteadSidebarHost* For(const BrowserWindowInterface* browser);
  void OpenTabSearch();
  // Each space's tab used last, by id.
  std::map<std::string, uint64_t> last_tabs_;

  // Spaces, from the shell's + and a dot's right click, at `x, y` in the
  // shell's points: a popover naming a new space, with its color and whether
  // it shares another space's data; and a menu to edit, move or delete one.
  void NewSpace(double x, double y);
  // `share` is the profile path whose data it uses; empty for its own data
  // (a new profile).
  void CreateSpace(const std::string& name,
                   const std::string& color,
                   const std::string& share);
  void SpaceMenu(const std::string& id, double x, double y);
  // A tab's menu, from a right click on its row or tile, and what its items
  // do that the shell's own actions don't.
  enum class TabCommand {
    kReload,
    kDuplicate,
    kCopyLink,
    kCloseOthers,
    kCloseBelow,
    kSwapSplit,
    kSeparateSplit,
    kOpenInSplit,
  };
  void TabMenu(uint64_t tab_id, double x, double y);
  void RunTabCommand(uint64_t tab_id, TabCommand which);
  void EditSpace(const std::string& id, double x, double y);
  void MoveSpaceBy(const std::string& id, int delta);
  void DeleteSpace(const std::string& id);

  // The spaces the dots list: every space whose data still exists.
  static std::vector<SpaceInfo> ListedSpaces();
  static std::vector<SteadSidebarHost*>& Hosts();
  static SteadSidebarHost* Front();
  void TurnTo(const SpaceInfo& space, bool new_tab, uint64_t selected = 0);
  void Present(Profile* profile, const std::string& space, bool new_tab,
               uint64_t selected);
  void AddPage(Profile* profile, const GURL& url, bool foreground, bool blank);
  void FollowTab(content::WebContents* contents, bool restoring = false);
  Profile* CurrentProfile() const;
  std::string SpaceForTab(content::WebContents* contents) const;
  void ResetSuggestions();

  const raw_ptr<BrowserWindowInterface> browser_;
  raw_ptr<views::View> browser_view_;
  raw_ptr<views::NativeViewHost> native_host_ = nullptr;
  // Holds the container NSView; Objective-C stays out of this header because
  // browser_view.cc is plain C++.
  std::unique_ptr<ObjCStorage> objc_;

  raw_ptr<const SteadShellApi> api_ = nullptr;
  std::unique_ptr<ActionSink> sink_;
  uint64_t shell_id_ = 0;
  bool observing_ = false;

  // True from creation until failure or shutdown; the width is reserved even
  // while the library loads, so a successful mount does not shift the page.
  bool active_ = true;
  bool shut_down_ = false;
  bool collapsed_ = false;
  bool peeking_ = false;
  bool focus_after_layout_ = false;
  int width_ = kDefaultSidebarWidth;
  int reserved_ = kDefaultSidebarWidth;
  // BrowserView-local client area and visibility from the last Layout().
  gfx::Rect client_;
  bool visible_ = false;

  // The address field's suggestions, from the first edit; and whether the
  // sidebar spans the page for them (until the shell has closed them).
  std::unique_ptr<SteadOmnibox> omnibox_;
  bool panel_open_ = false;
  // A tab dragged out over the page: the surface goes out over it too, to
  // show where the tab would open in a split.
  bool split_preview_ = false;
  // The command bar opens a new tab; how far the surface reaches left of the
  // window, with the sidebar away.
  bool new_tab_bar_ = false;
  bool suppress_omnibox_sync_ = false;
  int bar_inset_ = 0;

  bool sync_scheduled_ = false;
  std::string last_json_;

  // The space this window shows: where its new tabs go. It follows the
  // active tab, and the shell as it turns to an empty space.
  std::string space_;
  // Local State's spaces, for their names, colors and order.
  PrefChangeRegistrar spaces_prefs_;
  bool settle_scheduled_ = false;
  // Tabs that were the blank tab until something was opened in them: their
  // blank entry goes once the page commits, so Back doesn't lead to it.
  std::set<uint64_t> pruning_;

  // Only the most recent turn can finish loading an unopened profile.
  uint64_t turn_ = 0;
  // A blank page, too, must belong to the right BrowserContext.
  base::WeakPtr<Profile> current_profile_;

  // The extensions menu while it is open: the shell's button shows pressed,
  // and a click on it closes the menu rather than opening it again.
  base::ScopedObservation<views::Widget, views::WidgetObserver>
      extensions_menu_observation_{this};

  // Syncs again once a tab that went quiet stops counting as playing, so
  // its speaker goes away as Chrome's tab strip's would.
  base::OneShotTimer audio_timer_;

  base::WeakPtrFactory<SteadSidebarHost> weak_factory_{this};
};

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SIDEBAR_HOST_H_
