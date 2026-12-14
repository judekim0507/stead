// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Pure value types and parsing for the Stead sidebar bridge. No browser
// state here, so it is unit tested on its own.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SIDEBAR_MODEL_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SIDEBAR_MODEL_H_

#include <stdint.h>

#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "url/gurl.h"

namespace stead {

// Sidebar width bounds, in points. The shell clamps more tightly itself; these
// only keep a misbehaving shell from hiding the page.
inline constexpr int kDefaultSidebarWidth = 236;
inline constexpr int kMinSidebarWidth = 120;
inline constexpr int kMaxSidebarWidth = 600;

// Upper bounds on strings accepted from the shell through `send`.
inline constexpr size_t kMaxActionLength = 32;
inline constexpr size_t kMaxValueLength = 2 * 1024 * 1024;  // url::kMaxURLChars

// Longer URLs are cut in snapshots; the sidebar only displays them.
inline constexpr size_t kMaxSnapshotUrlLength = 8 * 1024;

struct TabSnapshot {
  uint64_t id = 0;
  std::string title;  // UTF-8.
  std::string url;    // Canonical spec.
  bool pinned = false;
  bool loading = false;
  // Playing sound now or a moment ago, and muted.
  bool audible = false;
  bool muted = false;
  std::string space;  // Its space's id; empty without spaces.
  // Its split's id, the same for both tabs of a split view; 0 outside one.
  uint64_t split = 0;

  bool operator==(const TabSnapshot&) const = default;
};

// One row of the address field's suggestions.
struct SuggestionSnapshot {
  // "search", "history" (a past search), "url", "tab" (switch to it) or
  // "setting" (opens Settings there).
  std::string kind;
  std::string title;   // UTF-8: the query, or the page's title.
  std::string detail;  // UTF-8: the page's address, if titled.
  std::string hint;    // UTF-8: what Enter does ("Search Google").
  uint64_t icon = 0;   // A favicon id delivered like a tab's; 0 for none.

  bool operator==(const SuggestionSnapshot&) const = default;
};

// A site the command bar searches ("Tab to search"): its engine's name and
// the favicon of the page that offered it.
struct SiteSnapshot {
  std::string name;  // UTF-8; empty for none.
  uint64_t icon = 0;

  bool operator==(const SiteSnapshot&) const = default;
};

// One of the window's spaces, in order.
struct SpaceSnapshot {
  std::string id;
  std::string name;  // UTF-8.
  std::string color;  // A kSpaceColors name; empty for the first.

  bool operator==(const SpaceSnapshot&) const = default;
};

struct WindowSnapshot {
  std::vector<TabSnapshot> tabs;
  // The window's spaces and the one it shows; none before they load.
  std::vector<SpaceSnapshot> spaces;
  std::string space;
  uint64_t active = 0;
  // In strip order, only for multi-selection.
  std::vector<uint64_t> selected;
  bool insecure = false;
  // The extensions menu is open from the shell's button.
  bool extensions_menu = false;
  // The window browses privately (an off-the-record profile).
  bool off_the_record = false;
  bool can_go_back = false;
  bool can_go_forward = false;
  // The active tab is a search engine's results: its name and the query.
  std::string search_engine;
  std::string search_terms;
  // While the command bar is open: what is typed, its suggestions and the
  // highlighted one (-1 for none), whether it opens a new tab, and how far
  // the shell's surface extends left of the window (a hidden sidebar).
  bool editing = false;
  std::string text;
  bool new_tab = false;
  int inset = 0;
  int highlighted = -1;
  std::vector<SuggestionSnapshot> suggestions;
  // The site being searched, and the one Tab would search.
  SiteSnapshot site;
  SiteSnapshot tab_hint;

  bool operator==(const WindowSnapshot&) const = default;
};

// Serializes to the v1 snapshot JSON documented in stead_shell_abi.h.
// Invalid UTF-8 in strings is replaced with U+FFFD.
std::string SnapshotToJson(const WindowSnapshot& snapshot);

enum class ActionType {
  kActivate,
  kSelect,
  kClose,
  kNew,
  kOmnibox,
  kPageInfo,
  kExtensions,
  kCollapse,
  kNavigate,
  kBack,
  kForward,
  kReload,
  kStop,
  kRestore,
  kMove,
  kPin,
  kMute,
  kTabMenu,
  kWidth,
  kSuggestion,
  kSuggestionPoint,
  kOmniboxPanel,
  kSpace,
  kSpaceNew,
  kSpaceMove,
  kSpaceMenu,
  kSplit,
};

std::optional<ActionType> ParseActionType(std::string_view action);

// A non-negative decimal tab index for "move".
std::optional<int> ParseIndex(std::string_view value);

// "1"/"true" or "0"/"false" for "pin" and "mute".
std::optional<bool> ParsePinned(std::string_view value);

// Points for "width", rounded and clamped to the bounds above. Rejects
// non-numeric, non-finite and non-positive values.
std::optional<int> ParseWidth(std::string_view value);

// For "omnibox-panel", in points from the surface's top-left: the command
// bar "x,y,w,h", then where its text sits "x,y,w,h", then how far it has
// faded in (0 to 1). Empty for none.
struct PanelRect {
  double x = 0;
  double y = 0;
  double width = 0;
  double height = 0;
  double field_x = 0;
  double field_y = 0;
  double field_width = 0;
  double field_height = 0;
  double alpha = 0;
};
std::optional<PanelRect> ParsePanelRect(std::string_view value);

// URL for "navigate": trimmed, fixed up like typed input ("example.com" ->
// "http://example.com/"). Returns nullopt for empty or invalid input and for
// javascript: URLs, which the omnibox never runs as a navigation either.
std::optional<GURL> ParseNavigationUrl(std::string_view value);

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SIDEBAR_MODEL_H_
