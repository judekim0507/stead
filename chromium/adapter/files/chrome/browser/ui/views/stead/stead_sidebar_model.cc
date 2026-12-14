// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_sidebar_model.h"

#include <cmath>
#include <string>
#include <utility>

#include "base/json/string_escape.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/string_split.h"
#include "base/strings/string_util.h"
#include "components/url_formatter/url_fixer.h"
#include "url/url_constants.h"

namespace stead {

namespace {

void AppendKey(std::string_view key, std::string* out) {
  out->push_back('"');
  out->append(key);
  out->append("\":");
}

void AppendString(std::string_view key,
                  std::string_view value,
                  std::string* out) {
  AppendKey(key, out);
  base::EscapeJSONString(value, /*put_in_quotes=*/true, out);
}

void AppendBool(std::string_view key, bool value, std::string* out) {
  AppendKey(key, out);
  out->append(value ? "true" : "false");
}

void AppendU64(std::string_view key, uint64_t value, std::string* out) {
  AppendKey(key, out);
  out->append(base::NumberToString(value));
}

}  // namespace

std::string SnapshotToJson(const WindowSnapshot& snapshot) {
  std::string out;
  out.reserve(64 + snapshot.tabs.size() * 160);
  out.append("{\"tabs\":[");
  bool first = true;
  for (const TabSnapshot& tab : snapshot.tabs) {
    if (!first) {
      out.push_back(',');
    }
    first = false;
    out.push_back('{');
    AppendU64("id", tab.id, &out);
    out.push_back(',');
    AppendString("title", tab.title, &out);
    out.push_back(',');
    std::string_view url = tab.url;
    if (url.size() > kMaxSnapshotUrlLength) {
      url = url.substr(0, kMaxSnapshotUrlLength);
    }
    AppendString("url", url, &out);
    out.push_back(',');
    AppendBool("pinned", tab.pinned, &out);
    out.push_back(',');
    AppendBool("loading", tab.loading, &out);
    if (tab.audible) {
      out.push_back(',');
      AppendBool("audible", true, &out);
    }
    if (tab.muted) {
      out.push_back(',');
      AppendBool("muted", true, &out);
    }
    if (!tab.space.empty()) {
      out.push_back(',');
      AppendString("space", tab.space, &out);
    }
    if (tab.split) {
      out.push_back(',');
      AppendU64("split", tab.split, &out);
    }
    out.push_back('}');
  }
  out.append("],");
  AppendU64("active", snapshot.active, &out);
  out.push_back(',');
  AppendBool("can_go_back", snapshot.can_go_back, &out);
  out.push_back(',');
  AppendBool("can_go_forward", snapshot.can_go_forward, &out);
  if (!snapshot.selected.empty()) {
    out.append(",\"selected\":[");
    bool first_selected = true;
    for (uint64_t id : snapshot.selected) {
      if (!first_selected) {
        out.push_back(',');
      }
      first_selected = false;
      out.append(base::NumberToString(id));
    }
    out.push_back(']');
  }
  if (!snapshot.spaces.empty()) {
    out.append(",\"spaces\":[");
    bool first_space = true;
    for (const SpaceSnapshot& space : snapshot.spaces) {
      if (!first_space) {
        out.push_back(',');
      }
      first_space = false;
      out.push_back('{');
      AppendString("id", space.id, &out);
      out.push_back(',');
      AppendString("name", space.name, &out);
      out.push_back(',');
      AppendString("color", space.color, &out);
      out.push_back('}');
    }
    out.append("],");
    AppendString("space", snapshot.space, &out);
  }
  if (snapshot.insecure) {
    out.push_back(',');
    AppendBool("insecure", true, &out);
  }
  if (snapshot.extensions_menu) {
    out.push_back(',');
    AppendBool("extensions_menu", true, &out);
  }
  if (snapshot.off_the_record) {
    out.push_back(',');
    AppendBool("private", true, &out);
  }
  if (!snapshot.search_terms.empty()) {
    out.append(",\"query\":{");
    AppendString("engine", snapshot.search_engine, &out);
    out.push_back(',');
    AppendString("terms", snapshot.search_terms, &out);
    out.push_back('}');
  }
  if (snapshot.editing) {
    out.append(",\"omnibox\":{");
    AppendKey("selected", &out);
    out.append(base::NumberToString(snapshot.highlighted));
    out.push_back(',');
    AppendString("text", snapshot.text, &out);
    out.push_back(',');
    AppendBool("new_tab", snapshot.new_tab, &out);
    out.push_back(',');
    AppendKey("inset", &out);
    out.append(base::NumberToString(snapshot.inset));
    out.append(",\"suggestions\":[");
    bool first_suggestion = true;
    for (const SuggestionSnapshot& row : snapshot.suggestions) {
      if (!first_suggestion) {
        out.push_back(',');
      }
      first_suggestion = false;
      out.push_back('{');
      AppendString("kind", row.kind, &out);
      out.push_back(',');
      AppendString("title", row.title, &out);
      out.push_back(',');
      AppendString("detail", row.detail, &out);
      out.push_back(',');
      AppendString("hint", row.hint, &out);
      out.push_back(',');
      AppendU64("icon", row.icon, &out);
      out.push_back('}');
    }
    out.push_back(']');
    for (const auto& [key, site] :
         {std::pair{"site", &snapshot.site},
          std::pair{"tab_hint", &snapshot.tab_hint}}) {
      if (site->name.empty()) {
        continue;
      }
      out.push_back(',');
      AppendKey(key, &out);
      out.push_back('{');
      AppendString("name", site->name, &out);
      out.push_back(',');
      AppendU64("icon", site->icon, &out);
      out.push_back('}');
    }
    out.push_back('}');
  }
  out.push_back('}');
  return out;
}

std::optional<ActionType> ParseActionType(std::string_view action) {
  static constexpr struct {
    std::string_view name;
    ActionType type;
  } kActions[] = {
      {"activate", ActionType::kActivate}, {"close", ActionType::kClose},
      {"new", ActionType::kNew},           {"navigate", ActionType::kNavigate},
      {"omnibox", ActionType::kOmnibox},   {"back", ActionType::kBack},
      {"forward", ActionType::kForward},   {"reload", ActionType::kReload},
      {"stop", ActionType::kStop},         {"restore", ActionType::kRestore},
      {"move", ActionType::kMove},         {"pin", ActionType::kPin},
      {"width", ActionType::kWidth},          {"page-info", ActionType::kPageInfo},
      {"collapse", ActionType::kCollapse},  {"select", ActionType::kSelect},
      {"extensions", ActionType::kExtensions},
      {"suggestion", ActionType::kSuggestion},
      {"suggestion-point", ActionType::kSuggestionPoint},
      {"omnibox-panel", ActionType::kOmniboxPanel},
      {"space", ActionType::kSpace},
      {"space-new", ActionType::kSpaceNew},
      {"space-move", ActionType::kSpaceMove},
      {"space-menu", ActionType::kSpaceMenu},
      {"mute", ActionType::kMute},
      {"tab-menu", ActionType::kTabMenu},
      {"split", ActionType::kSplit},
  };
  for (const auto& entry : kActions) {
    if (entry.name == action) {
      return entry.type;
    }
  }
  return std::nullopt;
}

std::optional<int> ParseIndex(std::string_view value) {
  int index = 0;
  if (!base::StringToInt(base::TrimWhitespaceASCII(value, base::TRIM_ALL),
                         &index) ||
      index < 0) {
    return std::nullopt;
  }
  return index;
}

std::optional<bool> ParsePinned(std::string_view value) {
  value = base::TrimWhitespaceASCII(value, base::TRIM_ALL);
  if (value == "1" || value == "true") {
    return true;
  }
  if (value == "0" || value == "false") {
    return false;
  }
  return std::nullopt;
}

std::optional<int> ParseWidth(std::string_view value) {
  double width = 0;
  if (!base::StringToDouble(base::TrimWhitespaceASCII(value, base::TRIM_ALL),
                            &width) ||
      !std::isfinite(width) || width <= 0) {
    return std::nullopt;
  }
  width = std::round(width);
  if (width < kMinSidebarWidth) {
    return kMinSidebarWidth;
  }
  if (width > kMaxSidebarWidth) {
    return kMaxSidebarWidth;
  }
  return static_cast<int>(width);
}

std::optional<PanelRect> ParsePanelRect(std::string_view value) {
  value = base::TrimWhitespaceASCII(value, base::TRIM_ALL);
  if (value.empty()) {
    return PanelRect();
  }
  const std::vector<std::string_view> parts = base::SplitStringPiece(
      value, ",", base::TRIM_WHITESPACE, base::SPLIT_WANT_ALL);
  if (parts.size() != 9) {
    return std::nullopt;
  }
  double numbers[9];
  for (size_t i = 0; i < 9; ++i) {
    if (!base::StringToDouble(parts[i], &numbers[i]) ||
        !std::isfinite(numbers[i]) || std::abs(numbers[i]) > 100000) {
      return std::nullopt;
    }
  }
  if (numbers[2] < 0 || numbers[3] < 0 || numbers[6] < 0 || numbers[7] < 0 ||
      numbers[8] < 0 || numbers[8] > 1) {
    return std::nullopt;
  }
  return PanelRect{numbers[0], numbers[1], numbers[2], numbers[3], numbers[4],
                   numbers[5], numbers[6], numbers[7], numbers[8]};
}

std::optional<GURL> ParseNavigationUrl(std::string_view value) {
  value = base::TrimWhitespaceASCII(value, base::TRIM_ALL);
  if (value.empty() || value.size() > kMaxValueLength) {
    return std::nullopt;
  }
  GURL url = url_formatter::FixupURL(std::string(value), std::string());
  if (!url.is_valid() || url.SchemeIs(url::kJavaScriptScheme)) {
    return std::nullopt;
  }
  return url;
}

}  // namespace stead
