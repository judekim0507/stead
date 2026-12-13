// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Appearance: page zoom, text size and the fonts pages fall back to.

#include <algorithm>
#include <cmath>
#include <utility>

#include "base/callback_list.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "chrome/browser/ui/zoom/chrome_zoom_level_prefs.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "third_party/blink/public/common/page/page_zoom.h"

namespace stead::settings {

namespace {

// The window's name for each font family pref.
constexpr std::pair<std::string_view, const char*> kFonts[] = {
    {"font_standard", prefs::kWebKitStandardFontFamily},
    {"font_serif", prefs::kWebKitSerifFontFamily},
    {"font_sans", prefs::kWebKitSansSerifFontFamily},
    {"font_fixed", prefs::kWebKitFixedFontFamily},
};

constexpr BooleanPref kBooleans[] = {
    {"focus_highlight", prefs::kAccessibilityFocusHighlightEnabled},
    {"caret_browsing", prefs::kCaretBrowsingEnabled},
};

class Appearance : public Section {
 public:
  Appearance(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)) {
    Watch({prefs::kWebKitDefaultFontSize, prefs::kWebKitMinimumFontSize,
           prefs::kWebKitStandardFontFamily, prefs::kWebKitSerifFontFamily,
           prefs::kWebKitSansSerifFontFamily, prefs::kWebKitFixedFontFamily,
           prefs::kAccessibilityFocusHighlightEnabled,
           prefs::kCaretBrowsingEnabled});
    if (ChromeZoomLevelPrefs* zoom = profile->GetZoomLevelPrefs()) {
      zoom_subscription_ = zoom->RegisterDefaultZoomLevelCallback(this->changed());
    }
  }

  void Add(base::DictValue& out) override {
    double level = 0;
    if (ChromeZoomLevelPrefs* zoom = profile()->GetZoomLevelPrefs()) {
      level = zoom->GetDefaultZoomLevelPref();
    }
    out.Set("zoom", static_cast<int>(
                        std::lround(blink::ZoomLevelToZoomFactor(level) * 100)));
    out.Set("font_size", prefs()->GetInteger(prefs::kWebKitDefaultFontSize));
    out.Set("minimum_font_size",
            prefs()->GetInteger(prefs::kWebKitMinimumFontSize));
    for (const auto& [key, path] : kFonts) {
      out.Set(key, prefs()->GetString(path));
    }
    AddBooleans(prefs(), kBooleans, out);
  }

  bool Set(std::string_view key, const base::Value& value) override {
    if (SetBoolean(prefs(), kBooleans, key, value)) {
      return true;
    }
    for (const auto& [name, path] : kFonts) {
      if (key == name && value.is_string()) {
        SetString(prefs(), path, value.GetString());
        return true;
      }
    }
    if (key == "zoom" && value.is_int()) {
      const int percent = std::clamp(value.GetInt(), 25, 500);
      if (ChromeZoomLevelPrefs* zoom = profile()->GetZoomLevelPrefs()) {
        zoom->SetDefaultZoomLevelPref(
            blink::ZoomFactorToZoomLevel(percent / 100.0));
      }
    } else if (key == "font_size" && value.is_int()) {
      // As Chromium's own settings do: monospace stays 3 px smaller.
      const int size = std::clamp(value.GetInt(), 6, 72);
      SetInteger(prefs(), prefs::kWebKitDefaultFontSize, size);
      SetInteger(prefs(), prefs::kWebKitDefaultFixedFontSize,
                 std::max(size - 3, 6));
    } else if (key == "minimum_font_size" && value.is_int()) {
      SetInteger(prefs(), prefs::kWebKitMinimumFontSize,
                 std::clamp(value.GetInt(), 0, 24));
    } else {
      return false;
    }
    return true;
  }

 private:
  base::CallbackListSubscription zoom_subscription_;
};

}  // namespace

std::unique_ptr<Section> MakeAppearance(Profile* profile,
                                        base::RepeatingClosure changed,
                                        Section::Emit emit) {
  return std::make_unique<Appearance>(profile, std::move(changed),
                                      std::move(emit));
}

}  // namespace stead::settings
