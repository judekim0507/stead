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
#include "chrome/browser/ui/tabs/tab_strip_model_observer.h"
#include "chrome/browser/ui/views/stead/stead_sidebar_model.h"
#include "chrome/browser/ui/views/stead/stead_spaces.h"
#include "components/prefs/pref_change_registrar.h"
#include "ui/base/page_transition_types.h"
#include "ui/gfx/geometry/rect.h"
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
class SteadSidebarHost : public TabStripModelObserver {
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

  void FocusAddress(const std::u16string& text);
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
  void OnTabPinnedStateChanged(tabs::TabInterface* tab, int index) override;
  void OnTabBlockedStateChanged(tabs::TabInterface* tab) override;
  void OnTabStripModelDestroyed(TabStripModel* tab_strip_model) override;

  // Entry point for deferred actions from the shell. Public for the task
  // posted by the C trampoline; not for other callers.
  void HandleAction(std::string action, uint64_t tab_id, std::string value);

  // Windows on different data that show as one (see stead_window_group.h).
  //
  // BrowserView::Show asks first: a window standing in for another shows in
  // its place instead (true: don't show here), and one restored hidden
  // stays so while another of its group shows.
  bool HoldsShow();
  // A space made with data of its own (`profile`, just created): the window
  // in front turns to it with a new tab. False without such a window.
  static bool OpenSpace(Profile* profile, const std::string& space);
  // Before `path`'s data is deleted: its windows that are shown give their
  // place to another of their group, which then stays open.
  static void LeaveProfile(const base::FilePath& path);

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

  // A space with no tabs shows the window's blank tab, which is never
  // listed. EnsureEmptyTab makes it if the window has none (and shows it
  // when `show`); Settle, after Chromium picks a tab itself (closing one),
  // keeps the window in its space: on the nearest of its tabs, else blank.
  void EnsureEmptyTab(bool show);
  void ScheduleSettle();
  void Settle();
  // The index of the unpinned tab of the shown space nearest `index`, other
  // than `skip`; or kNoTab.
  int NearestInSpace(int index, int skip) const;

  // Spaces, from the shell's + and a dot's right click, at `x, y` in the
  // shell's points: a popover naming a new space, with its color and whether
  // it shares another space's data; and a menu to edit, move or delete one.
  void NewSpace(double x, double y);
  // `share` is the profile path whose data it uses; empty for its own data
  // (a new profile, in a new window).
  void CreateSpace(const std::string& name,
                   const std::string& color,
                   const std::string& share);
  void SpaceMenu(const std::string& id, double x, double y);
  void EditSpace(const std::string& id, double x, double y);
  void MoveSpaceBy(const std::string& id, int delta);
  void DeleteSpace(const std::string& id);

  // The spaces the dots list: every space whose data still exists.
  static std::vector<SpaceInfo> ListedSpaces();
  // Every live host; this window's group, the others in it, and the one of
  // them with `profile`'s data (a ProfileKey).
  static std::vector<SteadSidebarHost*>& Hosts();
  std::vector<SteadSidebarHost*> Siblings() const;
  SteadSidebarHost* Sibling(const std::string& profile) const;
  static std::map<std::string, std::string> WindowData(
      BrowserWindowInterface* browser);
  std::string ProfileKeyHere() const;
  bool OnScreen() const;
  // Turns to `space` in this window's place: here, if it is on this
  // window's data, else in the group's window for its data (made first if
  // there is none), which takes this one's place. `new_tab` opens one there.
  void TurnTo(const SpaceInfo& space, bool new_tab);
  // Shows `space` here: its last tab, the nearest of its tabs, or blank.
  void Present(const std::string& space);
  // Takes `from`'s place on screen: its frame and sidebar, then shows while
  // `from` hides. `new_tab` opens one once shown.
  void ShowInPlaceOf(SteadSidebarHost* from, bool new_tab);
  // A window of `profile`'s data for `space`, joining this one's group, to
  // take this one's place.
  void OpenSibling(Profile* profile, const std::string& space, bool new_tab);
  // Off screen while a sibling shows `space`, which the shell stays on.
  void Park(const std::string& space);
  // The sidebar as `from` has it: docked or away, and its width.
  void MatchLook(const SteadSidebarHost& from);
  // The group and whether this window is the one shown, in the session.
  void SaveGroup();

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
  // The command bar opens a new tab; how far the surface reaches left of the
  // window, with the sidebar away.
  bool new_tab_bar_ = false;
  int bar_inset_ = 0;

  bool sync_scheduled_ = false;
  std::string last_json_;

  // The space this window shows: where its new tabs go. It follows the
  // active tab, and the shell as it turns to an empty space.
  std::string space_;
  // Local State's spaces, for their names, colors and order.
  PrefChangeRegistrar spaces_prefs_;
  // While the blank tab is being added: the inserted tab is it.
  bool making_empty_ = false;
  bool settle_scheduled_ = false;
  // Tabs that were the blank tab until something was opened in them: their
  // blank entry goes once the page commits, so Back doesn't lead to it.
  std::set<uint64_t> pruning_;

  // This window's group (stead_window_group.h). Hidden while a sibling
  // shows in its place; `away_` is the space that sibling shows.
  std::string group_;
  bool hidden_ = false;
  std::string away_;
  // Restored as not the shown one of its group: stays hidden if another is.
  bool restored_hidden_ = false;
  bool restored_shown_ = false;
  bool ever_shown_ = false;
  // Made to take `join_from_`'s place, showing `join_space_`.
  base::WeakPtr<SteadSidebarHost> join_from_;
  std::string join_space_;
  bool join_new_tab_ = false;
  bool joining_ = false;
  // The width the shell takes from the next snapshot.
  std::optional<int> give_width_;

  base::WeakPtrFactory<SteadSidebarHost> weak_factory_{this};
};

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SIDEBAR_HOST_H_
