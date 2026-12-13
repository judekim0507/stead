// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Appearance: light or dark, page zoom, the sites zoomed on their own, text
// size, the fonts pages fall back to, and what a new tab shows.

#include <algorithm>
#include <cmath>
#include <utility>

#include "base/callback_list.h"
#include "base/functional/bind.h"
#include "base/files/file_path.h"
#include "chrome/browser/new_tab_page/prefs/ntp_pref_names.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/search/background/ntp_custom_background_service.h"
#include "chrome/browser/search/background/ntp_custom_background_service_factory.h"
#include "chrome/browser/themes/theme_service.h"
#include "chrome/browser/themes/theme_service_factory.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "chrome/browser/ui/zoom/chrome_zoom_level_prefs.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "content/public/browser/host_zoom_map.h"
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
    {"tabs_to_links", prefs::kWebkitTabsToLinks},
    {"ntp_shortcuts", ntp_prefs::kNtpShortcutsVisible},
    // On: the shortcuts you added. Off: the sites you visit most.
    {"ntp_own_shortcuts", ntp_prefs::kNtpCustomLinksVisible},
};

class Appearance : public Section {
 public:
  Appearance(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)) {
    Watch({prefs::kWebKitDefaultFontSize, prefs::kWebKitMinimumFontSize,
           prefs::kWebKitStandardFontFamily, prefs::kWebKitSerifFontFamily,
           prefs::kWebKitSansSerifFontFamily, prefs::kWebKitFixedFontFamily,
           prefs::kAccessibilityFocusHighlightEnabled,
           prefs::kCaretBrowsingEnabled, prefs::kWebkitTabsToLinks,
           prefs::kBrowserColorScheme, ntp_prefs::kNtpShortcutsVisible,
           ntp_prefs::kNtpCustomLinksVisible,
           prefs::kNtpCustomBackgroundDict,
           prefs::kNtpCustomBackgroundLocalToDevice});
    if (ChromeZoomLevelPrefs* zoom = profile->GetZoomLevelPrefs()) {
      zoom_subscription_ = zoom->RegisterDefaultZoomLevelCallback(this->changed());
    }
    host_zoom_subscription_ = zoom_map()->AddZoomLevelChangedCallback(
        base::BindRepeating(
            [](base::RepeatingClosure changed,
               const content::HostZoomMap::ZoomLevelChange&) {
              changed.Run();
            },
            this->changed()));
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "ntp_background_choose" || name == "ntp_background_remove") {
      NtpCustomBackgroundService* backgrounds = background_service();
      if (!backgrounds) {
        Fail(reply, "New tabs can’t have a background here.");
      } else if (name == "ntp_background_remove") {
        backgrounds->ResetCustomBackgroundInfo();
      } else if (value.is_string()) {
        backgrounds->SelectLocalBackgroundImage(
            base::FilePath::FromUTF8Unsafe(value.GetString()));
      } else {
        Fail(reply, "Missing image.");
      }
      return true;
    }
    if (name != "zoom_site_remove") {
      return false;
    }
    if (!value.is_string()) {
      Fail(reply, "Missing site.");
      return true;
    }
    // As Chromium's own list does: the site goes back to the default zoom.
    zoom_map()->SetZoomLevelForHost(value.GetString(),
                                    zoom_map()->GetDefaultZoomLevel());
    return true;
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
    if (ThemeService* theme = ThemeServiceFactory::GetForProfile(profile())) {
      out.Set("color_scheme",
              static_cast<int>(theme->GetBrowserColorScheme()));
    }
    NtpCustomBackgroundService* backgrounds = background_service();
    out.Set("ntp_background",
            backgrounds && !backgrounds->IsCustomBackgroundDisabledByPolicy() &&
                backgrounds->GetCustomBackground().has_value());
    out.Set("ntp_background_allowed",
            backgrounds && !backgrounds->IsCustomBackgroundDisabledByPolicy());

    // Sites zoomed on their own, by host.
    content::HostZoomMap::ZoomLevelVector levels =
        zoom_map()->GetAllZoomLevels();
    std::ranges::sort(levels, {}, &content::HostZoomMap::ZoomLevelChange::host);
    base::ListValue sites;
    for (const auto& change : levels) {
      if (change.mode != content::HostZoomMap::ZOOM_CHANGED_FOR_HOST ||
          change.host.empty()) {
        continue;
      }
      sites.Append(base::DictValue()
                       .Set("host", change.host)
                       .Set("zoom", static_cast<int>(std::lround(
                                        blink::ZoomLevelToZoomFactor(
                                            change.zoom_level) *
                                        100))));
    }
    out.Set("zoom_sites", std::move(sites));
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
    if (key == "color_scheme" && value.is_int()) {
      const int scheme = value.GetInt();
      ThemeService* theme = ThemeServiceFactory::GetForProfile(profile());
      if (theme && scheme >= 0 && scheme <= 2) {
        theme->SetBrowserColorScheme(
            static_cast<ThemeService::BrowserColorScheme>(scheme));
      }
    } else if (key == "zoom" && value.is_int()) {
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
  NtpCustomBackgroundService* background_service() {
    return NtpCustomBackgroundServiceFactory::GetForProfile(profile());
  }

  content::HostZoomMap* zoom_map() {
    return content::HostZoomMap::GetDefaultForBrowserContext(profile());
  }

  base::CallbackListSubscription zoom_subscription_;
  base::CallbackListSubscription host_zoom_subscription_;
};

}  // namespace

std::unique_ptr<Section> MakeAppearance(Profile* profile,
                                        base::RepeatingClosure changed,
                                        Section::Emit emit) {
  return std::make_unique<Appearance>(profile, std::move(changed),
                                      std::move(emit));
}

}  // namespace stead::settings
