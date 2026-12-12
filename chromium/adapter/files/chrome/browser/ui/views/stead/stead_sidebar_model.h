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

  bool operator==(const TabSnapshot&) const = default;
};

struct WindowSnapshot {
  std::vector<TabSnapshot> tabs;
  uint64_t active = 0;
  // In strip order, only for multi-selection.
  std::vector<uint64_t> selected;
  bool insecure = false;
  bool can_go_back = false;
  bool can_go_forward = false;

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
  kCollapse,
  kNavigate,
  kBack,
  kForward,
  kReload,
  kStop,
  kRestore,
  kMove,
  kPin,
  kWidth,
};

std::optional<ActionType> ParseActionType(std::string_view action);

// A non-negative decimal tab index for "move".
std::optional<int> ParseIndex(std::string_view value);

// "1"/"true" or "0"/"false" for "pin".
std::optional<bool> ParsePinned(std::string_view value);

// Points for "width", rounded and clamped to the bounds above. Rejects
// non-numeric, non-finite and non-positive values.
std::optional<int> ParseWidth(std::string_view value);

// URL for "navigate": trimmed, fixed up like typed input ("example.com" ->
// "http://example.com/"). Returns nullopt for empty or invalid input and for
// javascript: URLs, which the omnibox never runs as a navigation either.
std::optional<GURL> ParseNavigationUrl(std::string_view value);

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SIDEBAR_MODEL_H_
