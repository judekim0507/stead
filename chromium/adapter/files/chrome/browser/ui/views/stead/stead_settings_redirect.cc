// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_settings_redirect.h"

#include <memory>
#include <string_view>
#include <utility>

#include "base/containers/fixed_flat_map.h"
#include "base/functional/bind.h"
#include "base/strings/string_util.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings.h"
#include "chrome/browser/ui/views/stead/stead_shell_library.h"
#include "chrome/common/webui_url_constants.h"
#include "components/crx_file/id_util.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/navigation_throttle.h"
#include "content/public/browser/navigation_throttle_registry.h"
#include "content/public/browser/restore_type.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/url_constants.h"
#include "net/base/url_util.h"
#include "url/gurl.h"

namespace stead {

namespace {

// chrome://settings/content/<name> to the window's Websites pages.
constexpr auto kSites = base::MakeFixedFlatMap<std::string_view,
                                               std::string_view>({
    {"ads", "ads"},
    {"ar", "ar"},
    {"autoPictureInPicture", "auto_pip"},
    {"automaticDownloads", "downloads"},
    {"backgroundSync", "background_sync"},
    {"bluetoothDevices", "bluetooth"},
    {"camera", "camera"},
    {"capturedSurfaceControl", "surface_control"},
    {"clipboard", "clipboard"},
    {"federatedIdentityApi", "sign_in"},
    {"automaticFullScreen", "auto_fullscreen"},
    {"filesystem", "file_editing"},
    {"handTracking", "hand_tracking"},
    {"hidDevices", "hid"},
    {"idleDetection", "idle"},
    {"images", "images"},
    {"insecureContent", "insecure_content"},
    {"javascript", "javascript"},
    {"keyboardLock", "keyboard_lock"},
    {"localFonts", "fonts"},
    {"localNetwork", "local_network"},
    {"localNetworkAccess", "local_network"},
    {"location", "location"},
    {"microphone", "microphone"},
    {"midiDevices", "midi"},
    {"notifications", "notifications"},
    {"paymentHandler", "payment_handlers"},
    {"pointerLock", "pointer_lock"},
    {"popups", "popups"},
    {"sensors", "sensors"},
    {"serialPorts", "serial"},
    {"storageAccess", "storage_access"},
    {"sound", "sound"},
    {"usbDevices", "usb"},
    {"v8", "v8_optimizer"},
    {"vr", "vr"},
    {"webAppInstallation", "web_apps"},
    {"webAppInstallations", "web_apps"},
    {"webPrinting", "web_printing"},
    {"windowManagement", "window_management"},
});

// The first part of a settings path to the window's page.
constexpr auto kPages = base::MakeFixedFlatMap<std::string_view,
                                               std::string_view>({
    {"", "general"},
    {"accessibility", "appearance"},
    {"account", "general"},
    {"addresses", "autofill"},
    {"addProfile", "general/add_profile"},  // Stead's own, for the menu bar.
    {"adPrivacy", "privacy"},
    {"advanced", "general"},
    {"appearance", "appearance"},
    {"autofill", "autofill"},
    {"captions", "appearance"},
    {"clearBrowserData", "privacy/clear"},
    {"contactInfo", "autofill"},
    {"content", "sites"},
    {"siteData", "sites/data"},
    {"cookies", "privacy"},
    {"defaultBrowser", "general"},
    {"downloads", "general"},
    {"editDictionary", "general"},
    {"enhancedAutofill", "autofill"},
    {"fonts", "appearance"},
    {"general", "general"},
    {"handlers", "sites/handlers"},
    {"googleServices", "privacy"},
    {"help", "about"},
    {"identityDocs", "autofill"},
    {"importData", "general/import"},
    {"languages", "general"},
    {"manageProfile", "general"},
    {"onStartup", "general"},
    {"passkeys", "passwords"},
    {"passwords", "passwords"},
    {"payments", "autofill"},
    {"people", "general"},
    {"performance", "system"},
    {"privacy", "privacy"},
    {"reset", "system"},
    {"resetProfileSettings", "system/reset"},
    {"safetyCheck", "privacy"},
    {"search", "search"},
    {"searchEngines", "search"},
    {"security", "privacy"},
    {"securityKeys", "privacy/security_keys"},
    {"shopping", "autofill"},
    {"signOut", "general"},
    {"syncSetup", "general"},
    {"system", "system"},
    {"travel", "autofill"},
    {"triggeredResetProfileSettings", "system/reset"},
});

class NativeSettingsThrottle : public content::NavigationThrottle {
 public:
  using content::NavigationThrottle::NavigationThrottle;

  ThrottleCheckResult WillStartRequest() override { return Check(); }
  ThrottleCheckResult WillRedirectRequest() override { return Check(); }
  const char* GetNameForLogging() override { return "SteadNativeSettings"; }

 private:
  ThrottleCheckResult Check() {
    content::NavigationHandle* handle = navigation_handle();
    std::optional<std::string> page = NativeSettingsPageFor(handle->GetURL());
    if (!page) {
      return PROCEED;
    }
    content::WebContents* contents = handle->GetWebContents();
    Profile* profile =
        Profile::FromBrowserContext(contents->GetBrowserContext());
    // A tab that has shown nothing yet was opened for this; it goes. So does
    // one restored from an earlier session, without opening the window: no
    // one asked for it this time.
    const bool restored =
        handle->GetRestoreType() == content::RestoreType::kRestored;
    content::NavigationEntry* last =
        contents->GetController().GetLastCommittedEntry();
    const bool empty = restored || !last || last->IsInitialEntry();
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<Profile> profile, std::string page,
               base::WeakPtr<content::WebContents> contents, bool empty,
               bool restored) {
              if (profile && !restored) {
                ShowSteadSettings(profile.get(), page);
              }
              if (empty && contents) {
                contents->ClosePage();
              }
            },
            profile->GetWeakPtr(), std::move(*page),
            contents->GetWeakPtr(), empty, restored));
    return CANCEL;
  }
};

}  // namespace

// chrome://extensions, chrome://extensions/?id=<id> (or ?errors=<id>) for one
// extension's details, and its shortcuts.
std::optional<std::string> NativeExtensionsPageFor(const GURL& url) {
  const std::string_view path =
      base::TrimString(url.path(), "/", base::TRIM_ALL);
  if (path == "shortcuts") {
    return "extensions/shortcuts";
  }
  if (!path.empty()) {
    return std::nullopt;
  }
  // Its errors show with its details.
  std::string id;
  if ((net::GetValueForKeyInQuery(url, "id", &id) ||
       net::GetValueForKeyInQuery(url, "errors", &id)) &&
      crx_file::id_util::IdIsValid(id)) {
    return "extensions/" + id;
  }
  return "extensions";
}

std::optional<std::string> NativeSettingsPageFor(const GURL& url) {
  if (!url.SchemeIs(content::kChromeUIScheme) || !IsSteadShellRequested() ||
      NativeSettingsFailedToLoad()) {
    return std::nullopt;
  }
  if (url.host() == chrome::kChromeUIExtensionsHost) {
    return NativeExtensionsPageFor(url);
  }
  // chrome://help, which About Stead opens, is rewritten to
  // chrome://settings/help, but tabs still show it.
  if (url.host() == chrome::kChromeUIHelpHost) {
    return "about";
  }
  if (url.host() == chrome::kChromeUIHistoryHost) {
    return "history";
  }
  if (url.host() == chrome::kChromeUIDownloadsHost) {
    return "downloads";
  }
  if (url.host() == chrome::kChromeUIBookmarksHost) {
    return "bookmarks";
  }
  // chrome://flags, or chrome://flags/#name for one of them.
  if (url.host() == chrome::kChromeUIFlagsHost) {
    return url.has_ref() ? "experiments/" + std::string(url.ref()) : "experiments";
  }
  // Google Password Manager's page: every part of it is the Passwords page.
  if (url.host() == "password-manager") {
    return "passwords";
  }
  if (url.host() != chrome::kChromeUISettingsHost) {
    return std::nullopt;
  }
  std::string_view path = url.path();
  path = base::TrimString(path, "/", base::TRIM_ALL);
  // chrome://settings?search=cookies, as Chromium's own links and help
  // pages use: the window's search, with that typed in.
  std::string search;
  if (path.empty() && net::GetValueForKeyInQuery(url, "search", &search) &&
      !base::TrimWhitespaceASCII(search, base::TRIM_ALL).empty()) {
    return "find:" + search;
  }
  std::string_view first = path.substr(0, path.find('/'));
  if (first == "content" && first.size() < path.size()) {
    std::string_view name = path.substr(first.size() + 1);
    name = name.substr(0, name.find('/'));
    if (name == "all" || name == "siteData") {
      return "sites/data";
    }
    if (name == "handlers") {
      return "sites/handlers";
    }
    if (name == "zoomLevels") {
      return "appearance";
    }
    // One site's permissions, as page info's Site settings opens them.
    std::string site;
    if (name == "siteDetails" && net::GetValueForKeyInQuery(url, "site", &site) &&
        GURL(site).SchemeIsHTTPOrHTTPS()) {
      return "sites/origin:" + site;
    }
    if (auto it = kSites.find(name); it != kSites.end()) {
      return "sites/" + std::string(it->second);
    }
    return "sites";
  }
  if (auto it = kPages.find(first); it != kPages.end()) {
    return std::string(it->second);
  }
  // A page the window has nothing for, like Google AI, stays on the web
  // rather than dead-ending somewhere else.
  return std::nullopt;
}

bool MaybeShowNativeSettings(Profile* profile, const GURL& url) {
  std::optional<std::string> page = NativeSettingsPageFor(url);
  if (!page || !profile) {
    return false;
  }
  ShowSteadSettings(profile, *page);
  return true;
}

void MaybeAddNativeSettingsThrottle(
    content::NavigationThrottleRegistry& registry) {
  content::NavigationHandle& handle = registry.GetNavigationHandle();
  if (handle.IsInPrimaryMainFrame() &&
      NativeSettingsPageFor(handle.GetURL()).has_value()) {
    registry.AddThrottle(std::make_unique<NativeSettingsThrottle>(registry));
  }
}

}  // namespace stead
