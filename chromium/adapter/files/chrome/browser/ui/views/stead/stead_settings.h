// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_H_

#include <string>
#include <string_view>
#include <vector>

class BrowserWindowInterface;
class Profile;

namespace stead {

// Loaded from <App>.app/Contents/Frameworks only.
inline constexpr char kSteadSettingsLibraryName[] = "libstead_settings.dylib";

// Opens Stead's native Settings window for `browser`'s profile, or Chromium's
// settings page when the window's library can't be loaded. `page` names one of
// the window's pages ("search", "sites/location", ...); empty keeps the last.
void ShowSteadSettings(BrowserWindowInterface* browser,
                       std::string_view page = {});
void ShowSteadSettings(Profile* profile, std::string_view page = {});

// Verifies, loads and prewarms the Settings window in the background after
// startup so the first Cmd+, opens synchronously within a single frame.
void PrewarmSteadSettingsLibrary(Profile* profile = nullptr);

// A setting the address bar offers: Settings' own search, by name.
struct SteadSettingsMatch {
  std::string id;      // What ShowSteadSettings(…, "open:" + id) opens.
  std::u16string title;
  std::u16string where;  // "Websites › Permissions".
};

// The few settings named like `query`, strongest first. Empty until the
// window's library has loaded; the first call starts loading it.
std::vector<SteadSettingsMatch> SearchSteadSettings(std::string_view query);

// True once the window's library failed to load, when chrome://settings is
// Chromium's page again.
bool NativeSettingsFailedToLoad();

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_H_
