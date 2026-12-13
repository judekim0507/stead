// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_REDIRECT_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_REDIRECT_H_

#include <optional>
#include <string>

class GURL;
class Profile;

namespace content {
class NavigationThrottleRegistry;
}

namespace stead {

// In Stead, chrome://settings is the native Settings window. For a settings
// URL this names the window's page that matches it ("sites/camera",
// "privacy/clear", ...); otherwise, or outside Stead's shell, nullopt.
std::optional<std::string> NativeSettingsPageFor(const GURL& url);

// Opens the native window instead when `url` is a settings URL. True if it
// did, so the caller drops its navigation.
bool MaybeShowNativeSettings(Profile* profile, const GURL& url);

// Catches what reaches chrome://settings without chrome::Navigate: a typed
// address in the command bar, a link on a page. The navigation is cancelled,
// the window opens, and a tab opened only for it closes.
void MaybeAddNativeSettingsThrottle(content::NavigationThrottleRegistry& registry);

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_REDIRECT_H_
