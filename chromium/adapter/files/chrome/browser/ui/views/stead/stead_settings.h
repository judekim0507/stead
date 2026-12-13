// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_H_

class BrowserWindowInterface;
class Profile;

namespace stead {

// Loaded from <App>.app/Contents/Frameworks only.
inline constexpr char kSteadSettingsLibraryName[] = "libstead_settings.dylib";

// Opens Stead's native Settings window for `browser`'s profile, or Chromium's
// settings page when the window's library can't be loaded.
void ShowSteadSettings(BrowserWindowInterface* browser);
void ShowSteadSettings(Profile* profile);

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_H_
