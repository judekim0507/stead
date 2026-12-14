// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_universal.h"

#include <map>
#include <memory>
#include <string>
#include <utility>

#include "base/auto_reset.h"
#include "base/callback_list.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/no_destructor.h"
#include "base/scoped_multi_source_observation.h"
#include "base/scoped_observation.h"
#include "base/strings/utf_string_conversions.h"
#include "base/values.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/new_tab_page/prefs/ntp_pref_names.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_manager_observer.h"
#include "chrome/browser/profiles/profile_observer.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "chrome/browser/themes/theme_service.h"
#include "chrome/browser/themes/theme_service_factory.h"
#include "chrome/browser/ui/zoom/chrome_zoom_level_prefs.h"
#include "chrome/common/pref_names.h"
#include "components/language/core/browser/pref_names.h"
#include "components/prefs/pref_change_registrar.h"
#include "components/prefs/pref_service.h"
#include "components/prefs/scoped_user_pref_update.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_data.h"
#include "components/search_engines/template_url_service.h"
#include "components/search_engines/template_url_service_observer.h"
#include "components/spellcheck/browser/pref_names.h"
#include "third_party/blink/public/common/page/page_zoom.h"

namespace stead {

namespace {

constexpr char kUniversal[] = "stead.universal";
// Keys of "stead.universal" besides the prefs' own names.
constexpr char kZoomKey[] = "stead:default_zoom";
constexpr char kSearchKey[] = "stead:search_engine";

// Profile prefs every profile shares, by their names.
constexpr const char* kShared[] = {
    // Appearance.
    prefs::kBrowserColorScheme,
    prefs::kWebKitDefaultFontSize,
    prefs::kWebKitDefaultFixedFontSize,
    prefs::kWebKitMinimumFontSize,
    prefs::kWebKitStandardFontFamily,
    prefs::kWebKitSerifFontFamily,
    prefs::kWebKitSansSerifFontFamily,
    prefs::kWebKitFixedFontFamily,
    prefs::kAccessibilityFocusHighlightEnabled,
    prefs::kCaretBrowsingEnabled,
    prefs::kWebkitTabsToLinks,
    ntp_prefs::kNtpShortcutsVisible,
    ntp_prefs::kNtpCustomLinksVisible,
    // Search.
    prefs::kSearchSuggestEnabled,
    // General.
    prefs::kRestoreOnStartup,
    prefs::kURLsToRestoreOnStartup,
    prefs::kDownloadDefaultDirectory,
    prefs::kSaveFileDefaultDirectory,
    prefs::kPromptForDownload,
    prefs::kDownloadBubblePartialViewEnabled,
    language::prefs::kAcceptLanguages,
    spellcheck::prefs::kSpellCheckEnable,
    spellcheck::prefs::kSpellCheckDictionaries,
};

// The default search engine, as every profile can find or add it.
base::DictValue Describe(const TemplateURL& engine) {
  return base::DictValue()
      .Set("prepopulate_id", engine.prepopulate_id())
      .Set("name", engine.short_name())
      .Set("keyword", engine.keyword())
      .Set("url", engine.url());
}

bool Matches(const TemplateURL& engine, const base::DictValue& wanted) {
  const int prepopulate_id = wanted.FindInt("prepopulate_id").value_or(0);
  if (prepopulate_id > 0) {
    return engine.prepopulate_id() == prepopulate_id;
  }
  const std::string* keyword = wanted.FindString("keyword");
  const std::string* url = wanted.FindString("url");
  return keyword && url && base::UTF16ToUTF8(engine.keyword()) == *keyword &&
         engine.url() == *url;
}

class Universal;

// What one profile is watched through.
class Watch : public TemplateURLServiceObserver {
 public:
  Watch(Universal* owner, Profile* profile)
      : owner_(owner), profile_(profile) {
    prefs.Init(profile->GetPrefs());
  }
  ~Watch() override = default;

  // TemplateURLServiceObserver:
  void OnTemplateURLServiceChanged() override;
  void OnTemplateURLServiceShuttingDown() override { search.Reset(); }

  PrefChangeRegistrar prefs;
  base::CallbackListSubscription zoom;
  base::CallbackListSubscription search_loaded;
  base::ScopedObservation<TemplateURLService, TemplateURLServiceObserver>
      search{this};

 private:
  raw_ptr<Universal> owner_;
  raw_ptr<Profile> profile_;
};

class Universal : public ProfileManagerObserver, public ProfileObserver {
 public:
  static Universal& Get() {
    static base::NoDestructor<Universal> universal;
    return *universal;
  }

  void Start() {
    ProfileManager* const manager = g_browser_process->profile_manager();
    if (started_ || !manager || !g_browser_process->local_state()) {
      return;
    }
    started_ = true;
    manager_observation_.Observe(manager);
    for (Profile* profile : manager->GetLoadedProfiles()) {
      Adopt(profile);
    }
  }

  void SearchChanged(Profile* profile) {
    if (applying_) {
      return;
    }
    TemplateURLService* const service =
        TemplateURLServiceFactory::GetForProfile(profile);
    const TemplateURL* chosen =
        service && service->loaded() ? service->GetDefaultSearchProvider()
                                     : nullptr;
    if (!chosen) {
      return;
    }
    base::DictValue wanted = Describe(*chosen);
    const base::DictValue* stored = Stored().FindDict(kSearchKey);
    if (stored && *stored == wanted) {
      return;
    }
    Store(kSearchKey, base::Value(wanted.Clone()));
    for (const auto& [other, watch] : watches_) {
      if (other != profile) {
        ApplySearch(other, wanted);
      }
    }
  }

 private:
  friend class base::NoDestructor<Universal>;

  Universal() = default;
  ~Universal() override = default;

  const base::DictValue& Stored() {
    return g_browser_process->local_state()->GetDict(kUniversal);
  }

  void Store(const std::string& key, base::Value value) {
    ScopedDictPrefUpdate update(g_browser_process->local_state(), kUniversal);
    update->Set(key, std::move(value));
  }

  // Takes a profile in: it gets the shared values, or, first of all, gives
  // them.
  void Adopt(Profile* profile) {
    if (!profile->IsRegularProfile() || watches_.contains(profile)) {
      return;
    }
    profile_observations_.AddObservation(profile);
    auto watch = std::make_unique<Watch>(this, profile);
    for (const char* path : kShared) {
      if (!profile->GetPrefs()->FindPreference(path)) {
        continue;
      }
      if (const base::Value* shared = Stored().Find(path)) {
        Apply(profile, path, *shared);
      } else {
        Store(path, profile->GetPrefs()->GetValue(path).Clone());
      }
      watch->prefs.Add(path,
                       base::BindRepeating(&Universal::PrefChanged,
                                           base::Unretained(this), profile,
                                           std::string(path)));
    }
    if (ChromeZoomLevelPrefs* zoom = profile->GetZoomLevelPrefs()) {
      if (std::optional<double> shared = Stored().FindDouble(kZoomKey)) {
        ApplyZoom(profile, *shared);
      } else {
        Store(kZoomKey, base::Value(zoom->GetDefaultZoomLevelPref()));
      }
      watch->zoom = zoom->RegisterDefaultZoomLevelCallback(base::BindRepeating(
          &Universal::ZoomChanged, base::Unretained(this), profile));
    }
    if (TemplateURLService* service =
            TemplateURLServiceFactory::GetForProfile(profile)) {
      watch->search.Observe(service);
      if (service->loaded()) {
        SearchReady(profile);
      } else {
        watch->search_loaded = service->RegisterOnLoadedCallback(
            base::BindOnce(&Universal::SearchReady, base::Unretained(this),
                           profile));
        service->Load();
      }
    }
    watches_[profile] = std::move(watch);
  }

  void PrefChanged(Profile* profile, const std::string& path) {
    if (applying_) {
      return;
    }
    const base::Value& value = profile->GetPrefs()->GetValue(path);
    const base::Value* shared = Stored().Find(path);
    if (shared && *shared == value) {
      return;
    }
    Store(path, value.Clone());
    for (const auto& [other, watch] : watches_) {
      if (other != profile) {
        Apply(other, path, value);
      }
    }
  }

  void Apply(Profile* profile, const std::string& path, const base::Value& value) {
    PrefService* const prefs = profile->GetPrefs();
    const PrefService::Preference* pref = prefs->FindPreference(path);
    if (!pref || !pref->IsUserModifiable() || *pref->GetValue() == value ||
        pref->GetType() != value.type()) {
      return;
    }
    base::AutoReset<bool> applying(&applying_, true);
    // The theme keeps its own copy of the color scheme.
    if (path == prefs::kBrowserColorScheme) {
      if (ThemeService* theme = ThemeServiceFactory::GetForProfile(profile)) {
        theme->SetBrowserColorScheme(
            static_cast<ThemeService::BrowserColorScheme>(value.GetInt()));
        return;
      }
    }
    prefs->Set(path, value);
  }

  void ZoomChanged(Profile* profile) {
    if (applying_) {
      return;
    }
    ChromeZoomLevelPrefs* const zoom = profile->GetZoomLevelPrefs();
    if (!zoom) {
      return;
    }
    const double level = zoom->GetDefaultZoomLevelPref();
    const std::optional<double> shared = Stored().FindDouble(kZoomKey);
    if (shared && blink::ZoomValuesEqual(*shared, level)) {
      return;
    }
    Store(kZoomKey, base::Value(level));
    for (const auto& [other, watch] : watches_) {
      if (other != profile) {
        ApplyZoom(other, level);
      }
    }
  }

  void ApplyZoom(Profile* profile, double level) {
    ChromeZoomLevelPrefs* const zoom = profile->GetZoomLevelPrefs();
    if (!zoom || blink::ZoomValuesEqual(zoom->GetDefaultZoomLevelPref(), level)) {
      return;
    }
    base::AutoReset<bool> applying(&applying_, true);
    zoom->SetDefaultZoomLevelPref(level);
  }

  void SearchReady(Profile* profile) {
    if (const base::DictValue* shared = Stored().FindDict(kSearchKey)) {
      ApplySearch(profile, *shared);
    } else {
      SearchChanged(profile);
    }
  }

  void ApplySearch(Profile* profile, const base::DictValue& wanted) {
    TemplateURLService* const service =
        TemplateURLServiceFactory::GetForProfile(profile);
    if (!service || !service->loaded()) {
      return;  // SearchReady applies it once loaded.
    }
    const TemplateURL* chosen = service->GetDefaultSearchProvider();
    if (chosen && Matches(*chosen, wanted)) {
      return;
    }
    base::AutoReset<bool> applying(&applying_, true);
    TemplateURL* found = nullptr;
    for (TemplateURL* engine : service->GetTemplateURLs()) {
      if (Matches(*engine, wanted)) {
        found = engine;
        break;
      }
    }
    const int prepopulate_id = wanted.FindInt("prepopulate_id").value_or(0);
    if (!found && prepopulate_id > 0) {
      service->SetUserSelectedDefaultSearchProviderByPrepopulateId(
          prepopulate_id);
      return;
    }
    if (!found) {
      const std::string* name = wanted.FindString("name");
      const std::string* keyword = wanted.FindString("keyword");
      const std::string* url = wanted.FindString("url");
      if (!name || !keyword || !url) {
        return;
      }
      TemplateURLData data;
      data.SetShortName(base::UTF8ToUTF16(*name));
      data.SetKeyword(base::UTF8ToUTF16(*keyword));
      data.SetURL(*url);
      found = service->Add(std::make_unique<TemplateURL>(data));
    }
    if (found && service->CanMakeDefault(found)) {
      service->SetUserSelectedDefaultSearchProvider(found);
    }
  }

  // ProfileManagerObserver:
  void OnProfileAdded(Profile* profile) override { Adopt(profile); }
  void OnProfileManagerDestroying() override {
    watches_.clear();
    profile_observations_.RemoveAllObservations();
    manager_observation_.Reset();
  }

  // ProfileObserver:
  void OnProfileWillBeDestroyed(Profile* profile) override {
    watches_.erase(profile);
    profile_observations_.RemoveObservation(profile);
  }

  bool started_ = false;
  // Set while writing a shared value into a profile, whose own change
  // notice it answers.
  bool applying_ = false;
  std::map<Profile*, std::unique_ptr<Watch>> watches_;
  base::ScopedObservation<ProfileManager, ProfileManagerObserver>
      manager_observation_{this};
  base::ScopedMultiSourceObservation<Profile, ProfileObserver>
      profile_observations_{this};
};

void Watch::OnTemplateURLServiceChanged() {
  owner_->SearchChanged(profile_);
}

}  // namespace

void StartUniversalSettings() {
  Universal::Get().Start();
}

}  // namespace stead
