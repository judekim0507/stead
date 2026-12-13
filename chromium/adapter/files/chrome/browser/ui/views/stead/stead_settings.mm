// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Stead's Settings window lives in libstead_settings.dylib (SwiftUI, see
// settings/ in the Stead repository). This side owns every value: it sends
// the window a JSON snapshot, applies the small JSON actions the window sends
// back, and answers each change with a fresh snapshot.

#include "chrome/browser/ui/views/stead/stead_settings.h"

#import <Foundation/Foundation.h>
#include <dlfcn.h>

#include <algorithm>
#include <cmath>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "base/apple/bundle_locations.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/location.h"
#include "base/logging.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/scoped_observation.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/string_util.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/values.h"
#include "base/version_info/version_info.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/download/download_prefs.h"
#include "chrome/browser/prefs/session_startup_pref.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_entry.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_observer.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "chrome/browser/shell_integration.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface_iterator.h"
#include "chrome/browser/ui/chrome_pages.h"
#include "chrome/browser/ui/singleton_tabs.h"
#include "chrome/browser/ui/views/stead/stead_shell_verify.h"
#include "chrome/browser/ui/zoom/chrome_zoom_level_prefs.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/content_settings/core/common/content_settings.h"
#include "components/content_settings/core/common/content_settings_types.h"
#include "components/prefs/pref_change_registrar.h"
#include "components/prefs/pref_service.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"
#include "components/search_engines/template_url_service_observer.h"
#include "extensions/browser/disable_reason.h"
#include "extensions/browser/extension_registrar.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "extensions/browser/extension_system.h"
#include "extensions/browser/management_policy.h"
#include "extensions/browser/ui_util.h"
#include "extensions/browser/uninstall_reason.h"
#include "extensions/common/extension.h"
#include "extensions/common/extension_id.h"
#include "extensions/common/extension_set.h"
#include "extensions/common/icons/extension_icon_set.h"
#include "extensions/common/manifest_handlers/description_info.h"
#include "extensions/common/manifest_handlers/icons_handler.h"
#include "third_party/blink/public/common/page/page_zoom.h"
#include "ui/base/base_window.h"
#include "url/gurl.h"

namespace stead {

namespace {

// libstead_settings.dylib's C ABI (settings/Bridge.swift).
using SettingsActionFn = void (*)(void* context, const char* json);
using SettingsShowFn = void (*)(const char* json,
                                SettingsActionFn action,
                                void* context);
using SettingsUpdateFn = void (*)(const char* json);
using SettingsCloseFn = void (*)();

struct SettingsApi {
  SettingsShowFn show = nullptr;
  SettingsUpdateFn update = nullptr;
  SettingsCloseFn close = nullptr;
};

// Plain boolean prefs, by the window's name for each.
constexpr std::pair<std::string_view, const char*> kBooleanPrefs[] = {
    {"ask_download", "download.prompt_for_download"},
    {"suggest", "search.suggest_enabled"},
    {"https_first", "https_only_mode_enabled"},
    {"dnt", "enable_do_not_track"},
    {"save_passwords", "credentials_enable_service"},
    {"autosignin", "credentials_enable_autosignin"},
    {"autofill_addresses", "autofill.profile_enabled"},
    {"autofill_cards", "autofill.credit_card_enabled"},
};

constexpr char kCookieControlsMode[] = "profile.cookie_controls_mode";
constexpr int kBlockThirdPartyCookies = 1;  // CookieControlsMode::kBlockThirdParty
constexpr char kFontSize[] = "webkit.webprefs.default_font_size";
constexpr char kFixedFontSize[] = "webkit.webprefs.default_fixed_font_size";

// Every pref the snapshot reads, so a change made anywhere shows at once.
constexpr const char* kWatchedPrefs[] = {
    "download.default_directory",
    "session.restore_on_startup",
    "profile.default_content_setting_values.popups",
    "profile.default_content_setting_values.notifications",
    kCookieControlsMode,
    kFontSize,
};

std::string Verify(const base::FilePath& frameworks) {
  std::string real_path;
  const VerifyResult verified =
      VerifyShellLibrary(frameworks.value(), kSteadSettingsLibraryName,
                         CurrentProcessTeamId(), &real_path);
  if (verified != VerifyResult::kOk) {
    LOG(ERROR) << "Stead settings: refusing " << kSteadSettingsLibraryName
               << ": " << VerifyResultToString(verified);
    return {};
  }
  return real_path;
}

std::string VerifyOnce(const base::FilePath& frameworks) {
  static const base::NoDestructor<std::string> verified(Verify(frameworks));
  return *verified;
}

const SettingsApi* LoadOnce(const std::string& real_path) {
  if (real_path.empty()) {
    return nullptr;
  }
  void* handle = dlopen(real_path.c_str(), RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
  if (!handle) {
    const char* error = dlerror();
    LOG(ERROR) << "Stead settings: dlopen failed: " << (error ? error : "?");
    return nullptr;
  }
  auto* api = new SettingsApi;
  api->show = reinterpret_cast<SettingsShowFn>(
      dlsym(handle, "stead_settings_show_v1"));
  api->update = reinterpret_cast<SettingsUpdateFn>(
      dlsym(handle, "stead_settings_update_v1"));
  api->close = reinterpret_cast<SettingsCloseFn>(
      dlsym(handle, "stead_settings_close_v1"));
  if (!api->show || !api->update || !api->close) {
    LOG(ERROR) << "Stead settings: missing a v1 entry point";
    delete api;
    dlclose(handle);
    return nullptr;
  }
  // Leaked on purpose: Swift registers Objective-C classes on load.
  return api;
}

// Main thread only. Replies with a process-lifetime API, or null.
void LoadSettingsLibrary(base::OnceCallback<void(const SettingsApi*)> reply) {
  const auto frameworks =
      base::apple::OuterBundlePath().Append("Contents").Append("Frameworks");
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE,
      {base::MayBlock(), base::TaskPriority::USER_BLOCKING,
       base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN},
      base::BindOnce(&VerifyOnce, frameworks),
      base::BindOnce([](std::string path) {
        static const SettingsApi* const api = LoadOnce(path);
        return api;
      }).Then(std::move(reply)));
}

// The most recently active normal window of `profile`, if any.
BrowserWindowInterface* FindBrowser(Profile* profile) {
  BrowserWindowInterface* found = nullptr;
  ForEachCurrentBrowserWindowInterfaceOrderedByActivation(
      [&](BrowserWindowInterface* browser) {
        if (browser->GetProfile()->GetOriginalProfile() == profile &&
            browser->GetType() == BrowserWindowInterface::TYPE_NORMAL) {
          found = browser;
          return false;
        }
        return true;
      });
  return found;
}

// Pages the window may open: Chromium's own, and the Web Store.
bool MayOpen(const GURL& url) {
  return url.is_valid() &&
         (url.SchemeIs("chrome") ||
          (url.SchemeIs("https") &&
           url.host() == "chromewebstore.google.com"));
}

class SettingsController : public ProfileObserver,
                           public TemplateURLServiceObserver,
                           public extensions::ExtensionRegistryObserver {
 public:
  static SettingsController& Get() {
    static base::NoDestructor<SettingsController> controller;
    return *controller;
  }

  void Show(const SettingsApi* api, Profile* profile) {
    api_ = api;
    if (profile != profile_) {
      Bind(profile);
    }
    open_ = true;
    CheckDefaultBrowser();
    const std::string snapshot = Snapshot();
    api_->show(snapshot.c_str(), &SettingsController::OnAction, this);
  }

 private:
  friend class base::NoDestructor<SettingsController>;

  SettingsController() = default;
  ~SettingsController() override = default;

  void Bind(Profile* profile) {
    Unbind();
    profile_ = profile;
    profile_observation_.Observe(profile);

    prefs_.Init(profile->GetPrefs());
    const auto changed = base::BindRepeating(
        &SettingsController::ScheduleUpdate, base::Unretained(this));
    for (const auto& [key, path] : kBooleanPrefs) {
      prefs_.Add(path, changed);
    }
    for (const char* path : kWatchedPrefs) {
      prefs_.Add(path, changed);
    }
    if (ChromeZoomLevelPrefs* zoom = profile->GetZoomLevelPrefs()) {
      zoom_subscription_ = zoom->RegisterDefaultZoomLevelCallback(changed);
    }
    if (TemplateURLService* engines =
            TemplateURLServiceFactory::GetForProfile(profile)) {
      template_observation_.Observe(engines);
      engines->Load();
    }
    registry_observation_.Observe(extensions::ExtensionRegistry::Get(profile));
  }

  void Unbind() {
    registry_observation_.Reset();
    template_observation_.Reset();
    zoom_subscription_ = {};
    prefs_.RemoveAll();
    profile_observation_.Reset();
    profile_ = nullptr;
  }

  // ProfileObserver:
  void OnProfileWillBeDestroyed(Profile* profile) override {
    Unbind();
    if (open_ && api_) {
      open_ = false;
      api_->close();
    }
  }

  // TemplateURLServiceObserver:
  void OnTemplateURLServiceChanged() override { ScheduleUpdate(); }
  void OnTemplateURLServiceShuttingDown() override {
    template_observation_.Reset();
  }

  // extensions::ExtensionRegistryObserver:
  void OnExtensionLoaded(content::BrowserContext*,
                         const extensions::Extension*) override {
    ScheduleUpdate();
  }
  void OnExtensionUnloaded(content::BrowserContext*,
                           const extensions::Extension*,
                           extensions::UnloadedExtensionReason) override {
    ScheduleUpdate();
  }
  void OnExtensionUninstalled(content::BrowserContext*,
                              const extensions::Extension*,
                              extensions::UninstallReason) override {
    ScheduleUpdate();
  }

  // Changes often come in bursts (a font size sets two prefs); send one
  // snapshot for them, and never from inside the window's own callback.
  void ScheduleUpdate() {
    if (!open_ || update_pending_) {
      return;
    }
    update_pending_ = true;
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&SettingsController::PushUpdate,
                                  weak_factory_.GetWeakPtr()));
  }

  void PushUpdate() {
    update_pending_ = false;
    if (!open_ || !profile_ || !api_) {
      return;
    }
    const std::string snapshot = Snapshot();
    api_->update(snapshot.c_str());
  }

  void CheckDefaultBrowser() {
    base::MakeRefCounted<shell_integration::DefaultBrowserWorker>()
        ->StartCheckIsDefault(
            base::BindOnce(&SettingsController::OnDefaultBrowser,
                           weak_factory_.GetWeakPtr()));
  }

  void OnDefaultBrowser(shell_integration::DefaultWebClientState state) {
    switch (state) {
      case shell_integration::IS_DEFAULT:
        default_browser_ = "yes";
        break;
      case shell_integration::NOT_DEFAULT:
      case shell_integration::OTHER_MODE_IS_DEFAULT:
        default_browser_ = "no";
        break;
      default:
        default_browser_ = "unknown";
        break;
    }
    ScheduleUpdate();
  }

  std::string Snapshot() {
    Profile* const profile = profile_;
    PrefService* const prefs = profile->GetPrefs();
    base::DictValue out;

    std::string name;
    if (ProfileAttributesEntry* entry =
            g_browser_process->profile_manager()
                ->GetProfileAttributesStorage()
                .GetProfileAttributesWithPath(profile->GetPath())) {
      if (!entry->IsUsingDefaultName()) {
        name = base::UTF16ToUTF8(entry->GetLocalProfileName());
      }
    }
    if (name.empty()) {
      // Chromium's default ("Your Chromium") says nothing; the person's own
      // name does.
      name = base::SysNSStringToUTF8(NSFullUserName());
    }
    out.Set("profile", base::DictValue().Set("name", name));
    out.Set("version", version_info::GetVersionNumber());
    out.Set("default_browser", default_browser_);

    const SessionStartupPref::Type startup =
        SessionStartupPref::GetStartupPref(profile).type;
    out.Set("startup", startup == SessionStartupPref::LAST ||
                               startup == SessionStartupPref::LAST_AND_URLS
                           ? "restore"
                           : "new_tab");
    out.Set("download_dir", DownloadPrefs::FromBrowserContext(profile)
                                ->DownloadPath()
                                .value());

    for (const auto& [key, path] : kBooleanPrefs) {
      out.Set(key, prefs->GetBoolean(path));
    }
    out.Set("block_third_party_cookies",
            prefs->GetInteger(kCookieControlsMode) == kBlockThirdPartyCookies);

    HostContentSettingsMap* content =
        HostContentSettingsMapFactory::GetForProfile(profile);
    out.Set("block_popups", content->GetDefaultContentSetting(
                                ContentSettingsType::POPUPS) ==
                                CONTENT_SETTING_BLOCK);
    out.Set("notifications", content->GetDefaultContentSetting(
                                 ContentSettingsType::NOTIFICATIONS) !=
                                 CONTENT_SETTING_BLOCK);

    double zoom_level = 0;
    if (ChromeZoomLevelPrefs* zoom = profile->GetZoomLevelPrefs()) {
      zoom_level = zoom->GetDefaultZoomLevelPref();
    }
    out.Set("zoom", static_cast<int>(std::lround(
                        blink::ZoomLevelToZoomFactor(zoom_level) * 100)));
    out.Set("font_size", prefs->GetInteger(kFontSize));

    AddEngines(out);
    AddExtensions(out);

    return base::WriteJson(out).value_or("{}");
  }

  void AddEngines(base::DictValue& out) {
    base::ListValue engines;
    std::vector<const TemplateURL*> sites;
    std::string selected;
    TemplateURLService* service =
        TemplateURLServiceFactory::GetForProfile(profile_);
    if (service && service->loaded()) {
      if (const TemplateURL* chosen = service->GetDefaultSearchProvider()) {
        selected = base::NumberToString(chosen->id().value());
      }
      for (const TemplateURL* engine : service->GetTemplateURLs()) {
        if (service->ShowInDefaultList(engine)) {
          engines.Append(Engine(*engine));
        } else if (engine->type() == TemplateURL::NORMAL &&
                   engine->starter_pack_id() ==
                       template_url_starter_pack_data::StarterPackId::kNone &&
                   engine->CanBeUsedForKeywordMatching() &&
                   !engine->keyword().empty()) {
          // What Tab searches in the command bar (patch 0007).
          sites.push_back(engine);
        }
      }
    }
    // The ones used most; the rest are a click away in Manage.
    std::ranges::sort(sites, [](const TemplateURL* a, const TemplateURL* b) {
      return std::pair(a->usage_count(), a->last_visited()) >
             std::pair(b->usage_count(), b->last_visited());
    });
    base::ListValue site_search;
    for (size_t i = 0; i < std::min<size_t>(sites.size(), 8); ++i) {
      site_search.Append(Engine(*sites[i]));
    }
    out.Set("engine", selected);
    out.Set("engines", std::move(engines));
    out.Set("site_search", std::move(site_search));
  }

  static base::DictValue Engine(const TemplateURL& engine) {
    return base::DictValue()
        .Set("id", base::NumberToString(engine.id().value()))
        .Set("name", engine.short_name())
        .Set("keyword", engine.keyword());
  }

  void AddExtensions(base::DictValue& out) {
    auto* registry = extensions::ExtensionRegistry::Get(profile_);
    extensions::ManagementPolicy* policy =
        extensions::ExtensionSystem::Get(profile_)->management_policy();
    std::vector<const extensions::Extension*> shown;
    const extensions::ExtensionSet installed =
        registry->GenerateInstalledExtensionsSet(
            extensions::ExtensionRegistry::ENABLED |
            extensions::ExtensionRegistry::DISABLED |
            extensions::ExtensionRegistry::TERMINATED);
    for (const auto& extension : installed) {
      if (extensions::ui_util::ShouldDisplayInExtensionSettings(*extension)) {
        shown.push_back(extension.get());
      }
    }
    std::ranges::sort(shown, {}, [](const extensions::Extension* extension) {
      return base::ToLowerASCII(extension->name());
    });

    base::ListValue list;
    for (const extensions::Extension* extension : shown) {
      const ExtensionIconSet& icons =
          extensions::IconsInfo::GetIcons(extension);
      std::string icon = icons.Get(64, ExtensionIconSet::Match::kBigger);
      if (icon.empty()) {
        icon = icons.Get(64, ExtensionIconSet::Match::kSmaller);
      }
      list.Append(
          base::DictValue()
              .Set("id", extension->id())
              .Set("name", extension->name())
              .Set("version", extension->VersionString())
              .Set("description",
                   extensions::DescriptionInfo::GetDescription(*extension))
              .Set("icon", icon.empty()
                               ? std::string()
                               : extension->path().AppendASCII(icon).value())
              .Set("enabled",
                   registry->enabled_extensions().Contains(extension->id()))
              .Set("removable",
                   policy->UserMayModifySettings(extension, nullptr) &&
                       !policy->MustRemainInstalled(extension, nullptr)));
    }
    out.Set("extensions", std::move(list));
  }

  static void OnAction(void* context, const char* json) {
    auto* self = static_cast<SettingsController*>(context);
    if (!json || !self->profile_) {
      return;
    }
    std::optional<base::DictValue> action = base::JSONReader::ReadDict(json, base::JSON_PARSE_RFC);
    if (!action) {
      return;
    }
    const base::Value* value = action->Find("value");
    if (!value) {
      return;
    }
    if (const std::string* key = action->FindString("set")) {
      self->Set(*key, *value);
    } else if (const std::string* command = action->FindString("command")) {
      self->Command(*command, *value);
    }
    // The window shows its change at once; this confirms or corrects it.
    self->ScheduleUpdate();
  }

  void SetBooleanPref(const char* path, bool value) {
    PrefService* prefs = profile_->GetPrefs();
    if (prefs->IsUserModifiablePreference(path)) {
      prefs->SetBoolean(path, value);
    }
  }

  void Set(const std::string& key, const base::Value& value) {
    Profile* const profile = profile_;
    for (const auto& [name, path] : kBooleanPrefs) {
      if (key == name && value.is_bool()) {
        SetBooleanPref(path, value.GetBool());
        return;
      }
    }
    PrefService* prefs = profile->GetPrefs();
    if (key == "startup" && value.is_string()) {
      SessionStartupPref::SetStartupPref(
          profile, SessionStartupPref(value.GetString() == "restore"
                                          ? SessionStartupPref::LAST
                                          : SessionStartupPref::DEFAULT));
    } else if (key == "download_dir" && value.is_string()) {
      const base::FilePath path(value.GetString());
      if (path.IsAbsolute()) {
        DownloadPrefs::FromBrowserContext(profile)->SetDownloadPath(path);
      }
    } else if (key == "engine" && value.is_string()) {
      TemplateURLService* service =
          TemplateURLServiceFactory::GetForProfile(profile);
      int64_t id = 0;
      if (!service || !base::StringToInt64(value.GetString(), &id)) {
        return;
      }
      for (TemplateURL* engine : service->GetTemplateURLs()) {
        if (engine->id().value() == id && service->CanMakeDefault(engine)) {
          service->SetUserSelectedDefaultSearchProvider(engine);
          return;
        }
      }
    } else if (key == "block_third_party_cookies" && value.is_bool()) {
      if (prefs->IsUserModifiablePreference(kCookieControlsMode)) {
        prefs->SetInteger(kCookieControlsMode,
                          value.GetBool() ? kBlockThirdPartyCookies : 0);
      }
    } else if (key == "block_popups" && value.is_bool()) {
      HostContentSettingsMapFactory::GetForProfile(profile)
          ->SetDefaultContentSetting(ContentSettingsType::POPUPS,
                                     value.GetBool() ? CONTENT_SETTING_BLOCK
                                                     : CONTENT_SETTING_ALLOW);
    } else if (key == "notifications" && value.is_bool()) {
      HostContentSettingsMapFactory::GetForProfile(profile)
          ->SetDefaultContentSetting(ContentSettingsType::NOTIFICATIONS,
                                     value.GetBool() ? CONTENT_SETTING_ASK
                                                     : CONTENT_SETTING_BLOCK);
    } else if (key == "zoom" && value.is_int()) {
      const int percent = std::clamp(value.GetInt(), 25, 500);
      if (ChromeZoomLevelPrefs* zoom = profile->GetZoomLevelPrefs()) {
        zoom->SetDefaultZoomLevelPref(
            blink::ZoomFactorToZoomLevel(percent / 100.0));
      }
    } else if (key == "font_size" && value.is_int()) {
      // As Chromium's own settings do: monospace stays 3 px smaller.
      const int size = std::clamp(value.GetInt(), 6, 72);
      prefs->SetInteger(kFontSize, size);
      prefs->SetInteger(kFixedFontSize, std::max(size - 3, 6));
    }
  }

  void Command(const std::string& name, const base::Value& value) {
    if (name == "closed") {
      open_ = false;
    } else if (name == "activated") {
      // Back from the system's "change default browser" prompt, maybe.
      CheckDefaultBrowser();
    } else if (name == "make_default") {
      base::MakeRefCounted<shell_integration::DefaultBrowserWorker>()
          ->StartSetAsDefault(
              base::BindOnce(&SettingsController::OnDefaultBrowser,
                             weak_factory_.GetWeakPtr()));
    } else if (name == "open" && value.is_string()) {
      const GURL url(value.GetString());
      if (!MayOpen(url)) {
        return;
      }
      if (BrowserWindowInterface* browser = FindBrowser(profile_)) {
        ShowSingletonTab(browser, url);
        browser->GetWindow()->Activate();
      } else {
        ShowSingletonTab(profile_, url);
      }
    } else if (name == "remove_extension" && value.is_string()) {
      // The window has already asked the person to confirm.
      const std::string& id = value.GetString();
      auto* registry = extensions::ExtensionRegistry::Get(profile_);
      const extensions::Extension* extension = registry->GetInstalledExtension(id);
      extensions::ManagementPolicy* policy =
          extensions::ExtensionSystem::Get(profile_)->management_policy();
      if (!extension || policy->MustRemainInstalled(extension, nullptr)) {
        return;
      }
      std::u16string error;
      if (!extensions::ExtensionRegistrar::Get(profile_)->UninstallExtension(
              id, extensions::UNINSTALL_REASON_USER_INITIATED, &error)) {
        LOG(ERROR) << "Stead settings: couldn't remove " << id << ": "
                   << error;
      }
    } else if (name == "extension_enabled" && value.is_dict()) {
      const std::string* id = value.GetDict().FindString("id");
      const std::optional<bool> enabled = value.GetDict().FindBool("enabled");
      if (!id || !enabled) {
        return;
      }
      auto* registry = extensions::ExtensionRegistry::Get(profile_);
      const extensions::Extension* extension =
          registry->GetInstalledExtension(*id);
      extensions::ManagementPolicy* policy =
          extensions::ExtensionSystem::Get(profile_)->management_policy();
      if (!extension || !policy->UserMayModifySettings(extension, nullptr)) {
        return;
      }
      auto* registrar = extensions::ExtensionRegistrar::Get(profile_);
      if (*enabled) {
        registrar->EnableExtension(*id);
      } else if (!policy->MustRemainEnabled(extension, nullptr)) {
        registrar->DisableExtension(
            *id, {extensions::disable_reason::DISABLE_USER_ACTION});
      }
    }
  }

  raw_ptr<Profile> profile_ = nullptr;
  raw_ptr<const SettingsApi> api_ = nullptr;
  bool open_ = false;
  bool update_pending_ = false;
  std::string default_browser_ = "unknown";
  PrefChangeRegistrar prefs_;
  base::CallbackListSubscription zoom_subscription_;
  base::ScopedObservation<Profile, ProfileObserver> profile_observation_{this};
  base::ScopedObservation<TemplateURLService, TemplateURLServiceObserver>
      template_observation_{this};
  base::ScopedObservation<extensions::ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      registry_observation_{this};
  base::WeakPtrFactory<SettingsController> weak_factory_{this};
};

}  // namespace

void ShowSteadSettings(BrowserWindowInterface* browser) {
  ShowSteadSettings(browser->GetProfile());
}

void ShowSteadSettings(Profile* profile) {
  const base::FilePath path = profile->GetOriginalProfile()->GetPath();
  LoadSettingsLibrary(base::BindOnce(
      [](base::FilePath path, const SettingsApi* api) {
        Profile* profile =
            g_browser_process->profile_manager()->GetProfileByPath(path);
        if (!profile) {
          return;
        }
        if (api) {
          SettingsController::Get().Show(api, profile);
        } else if (BrowserWindowInterface* browser = FindBrowser(profile)) {
          chrome::ShowSettings(browser);
        } else {
          ShowSingletonTab(profile, GURL("chrome://settings"));
        }
      },
      path));
}

}  // namespace stead
