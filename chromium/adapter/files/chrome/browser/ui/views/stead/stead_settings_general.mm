// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// General, Downloads, System and Performance: the profile, the default
// browser, what opens at launch, where downloads go, and the browser-wide
// (local state) switches.

#import <Foundation/Foundation.h>

#include <algorithm>
#include <map>
#include <string>
#include <utility>
#include <vector>

#include "base/base64.h"
#include "base/no_destructor.h"
#include "base/memory/ref_counted_memory.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/string_split.h"
#include "base/strings/string_util.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/version_info/version_info.h"
#include "build/build_config.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/download/download_prefs.h"
#include "chrome/browser/lifetime/application_lifetime.h"
#include "chrome/browser/prefs/session_startup_pref.h"
#include "chrome/browser/profile_resetter/brandcoded_default_settings.h"
#include "chrome/browser/profile_resetter/profile_resetter.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_entry.h"
#include "chrome/browser/profiles/profile_avatar_icon_util.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/shell_integration.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface_iterator.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "chrome/common/buildflags.h"
#include "chrome/common/pref_names.h"
#include "components/language/core/browser/pref_names.h"
#include "components/performance_manager/public/user_tuning/prefs.h"
#include "components/url_matcher/url_util.h"
#include "components/spellcheck/browser/pref_names.h"
#include "ui/base/l10n/l10n_util.h"
#include "ui/base/resource/resource_bundle.h"
#include "ui/gfx/image/image.h"
#include "components/prefs/pref_service.h"
#include "components/url_formatter/url_fixer.h"
#include "content/public/browser/web_contents.h"
#include "url/gurl.h"

namespace stead::settings {

namespace {

namespace perf = performance_manager::user_tuning::prefs;

constexpr BooleanPref kBooleans[] = {
    {"ask_download", prefs::kPromptForDownload},
    {"download_bubble", prefs::kDownloadBubblePartialViewEnabled},
    {"spellcheck", spellcheck::prefs::kSpellCheckEnable},
};

// Browser-wide, in local state.
constexpr BooleanPref kLocalBooleans[] = {
    {"confirm_quit", prefs::kConfirmToQuitEnabled},
    {"hardware_acceleration", prefs::kHardwareAccelerationModeEnabled},
#if BUILDFLAG(ENABLE_BACKGROUND_MODE)
    {"background_apps", prefs::kBackgroundModeEnabled},
#endif
};

// Hardware acceleration takes effect at launch; remember what this run uses.
bool LaunchedWithAcceleration() {
  static const bool launched = g_browser_process->local_state()->GetBoolean(
      prefs::kHardwareAccelerationModeEnabled);
  return launched;
}

class General : public Section {
 public:
  General(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)) {
    LaunchedWithAcceleration();
    Watch({prefs::kPromptForDownload, prefs::kDownloadBubblePartialViewEnabled,
           prefs::kDownloadDefaultDirectory, prefs::kDownloadExtensionsToOpen,
           prefs::kRestoreOnStartup, prefs::kURLsToRestoreOnStartup,
           language::prefs::kAcceptLanguages,
           spellcheck::prefs::kSpellCheckEnable,
           perf::kTabDiscardingExceptionsWithTime});
    WatchLocal({prefs::kConfirmToQuitEnabled,
                prefs::kHardwareAccelerationModeEnabled,
#if BUILDFLAG(ENABLE_BACKGROUND_MODE)
                prefs::kBackgroundModeEnabled,
#endif
                perf::kMemorySaverModeState, perf::kMemorySaverModeAggressiveness,
                perf::kBatterySaverModeState});
  }

  void Shown() override {
    // The default browser can change behind the window, through the system
    // prompt or another browser.
    base::MakeRefCounted<shell_integration::DefaultBrowserWorker>()
        ->StartCheckIsDefault(base::BindOnce(&General::OnDefaultBrowser,
                                             weak_factory_.GetWeakPtr()));
  }

  void Add(base::DictValue& out) override {
    out.Set("profile", base::DictValue()
                           .Set("name", ProfileName())
                           .Set("avatar", AvatarIndex())
                           .Set("avatar_png", AvatarPng()));
    out.Set("version", version_info::GetVersionNumber());
    out.Set("default_browser", default_browser_);

    const SessionStartupPref startup =
        SessionStartupPref::GetStartupPref(profile());
    switch (startup.type) {
      case SessionStartupPref::LAST:
      case SessionStartupPref::LAST_AND_URLS:
        out.Set("startup", "restore");
        break;
      case SessionStartupPref::URLS:
        out.Set("startup", "urls");
        break;
      default:
        out.Set("startup", "new_tab");
        break;
    }
    base::ListValue urls;
    for (const GURL& url : startup.urls) {
      urls.Append(url.spec());
    }
    out.Set("startup_urls", std::move(urls));

    out.Set("download_dir",
            DownloadPrefs::FromBrowserContext(profile())->DownloadPath().value());
    out.Set("auto_open",
            DownloadPrefs::FromBrowserContext(profile())->IsAutoOpenByUserUsed());
    AddBooleans(prefs(), kBooleans, out);
    AddBooleans(local_state(), kLocalBooleans, out);
    out.Set("relaunch_needed",
            local_state()->GetBoolean(prefs::kHardwareAccelerationModeEnabled) !=
                LaunchedWithAcceleration());

    out.Set("memory_saver",
            local_state()->GetInteger(perf::kMemorySaverModeState) ==
                static_cast<int>(perf::MemorySaverModeState::kEnabled));
    out.Set("memory_saver_level",
            local_state()->GetInteger(perf::kMemorySaverModeAggressiveness));
    out.Set("energy_saver",
            local_state()->GetInteger(perf::kBatterySaverModeState));
    // Sites Memory Saver leaves alone, as the dictionary keeps them: sorted.
    base::ListValue keep_active;
    for (const auto [site, added] :
         prefs()->GetDict(perf::kTabDiscardingExceptionsWithTime)) {
      keep_active.Append(site);
    }
    out.Set("keep_active", std::move(keep_active));

    base::ListValue languages;
    for (const std::string& code : Languages()) {
      languages.Append(Language(code));
    }
    out.Set("languages", std::move(languages));
  }

  bool Set(std::string_view key, const base::Value& value) override {
    if (SetBoolean(prefs(), kBooleans, key, value) ||
        SetBoolean(local_state(), kLocalBooleans, key, value)) {
      return true;
    }
    if (key == "startup" && value.is_string()) {
      SessionStartupPref pref = SessionStartupPref::GetStartupPref(profile());
      const std::string& choice = value.GetString();
      pref.type = choice == "restore" ? SessionStartupPref::LAST
                  : choice == "urls"  ? SessionStartupPref::URLS
                                      : SessionStartupPref::DEFAULT;
      SessionStartupPref::SetStartupPref(profile(), pref);
    } else if (key == "download_dir" && value.is_string()) {
      const base::FilePath path(value.GetString());
      if (path.IsAbsolute()) {
        DownloadPrefs::FromBrowserContext(profile())->SetDownloadPath(path);
      }
    } else if (key == "memory_saver" && value.is_bool()) {
      SetInteger(local_state(), perf::kMemorySaverModeState,
                 static_cast<int>(
                     value.GetBool() ? perf::MemorySaverModeState::kEnabled
                                     : perf::MemorySaverModeState::kDisabled));
    } else if (key == "memory_saver_level" && value.is_int()) {
      SetInteger(local_state(), perf::kMemorySaverModeAggressiveness,
                 std::clamp(value.GetInt(), 0, 2));
    } else if (key == "energy_saver" && value.is_int()) {
      SetInteger(local_state(), perf::kBatterySaverModeState,
                 std::clamp(value.GetInt(), 0, 3));
    } else {
      return false;
    }
    return true;
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "keep_active_add" && value.is_string()) {
      const std::string site(
          base::TrimWhitespaceASCII(value.GetString(), base::TRIM_ALL));
      if (site.empty() ||
          !url_matcher::util::FilterToComponents(site).has_value()) {
        Fail(reply, "Enter a site, like example.com.");
        return true;
      }
      perf::AddSiteToTabDiscardExceptionsList(prefs(), site);
    } else if (name == "keep_active_remove" && value.is_string()) {
      base::DictValue sites =
          prefs()->GetDict(perf::kTabDiscardingExceptionsWithTime).Clone();
      sites.Remove(value.GetString());
      prefs()->SetDict(perf::kTabDiscardingExceptionsWithTime,
                       std::move(sites));
    } else if (name == "make_default") {
      base::MakeRefCounted<shell_integration::DefaultBrowserWorker>()
          ->StartSetAsDefault(base::BindOnce(&General::OnDefaultBrowser,
                                             weak_factory_.GetWeakPtr()));
    } else if (name == "startup_add" && value.is_string()) {
      const GURL url =
          url_formatter::FixupURL(value.GetString(), std::string());
      if (!url.is_valid()) {
        Fail(reply, "That isn’t a web address.");
        return true;
      }
      EditStartupUrls([&](std::vector<GURL>& urls) { urls.push_back(url); });
    } else if (name == "startup_remove" && value.is_int()) {
      const size_t index = value.GetInt();
      EditStartupUrls([&](std::vector<GURL>& urls) {
        if (index < urls.size()) {
          urls.erase(urls.begin() + index);
        }
      });
    } else if (name == "startup_use_open") {
      std::vector<GURL> open;
      ForEachCurrentBrowserWindowInterfaceOrderedByActivation(
          [&](BrowserWindowInterface* browser) {
            if (browser->GetProfile() == profile() &&
                browser->GetType() == BrowserWindowInterface::TYPE_NORMAL) {
              TabStripModel* tabs = browser->GetTabStripModel();
              for (int i = 0; i < tabs->count(); ++i) {
                const GURL& url = tabs->GetWebContentsAt(i)->GetURL();
                if (url.SchemeIsHTTPOrHTTPS()) {
                  open.push_back(url);
                }
              }
            }
            return true;
          });
      EditStartupUrls([&](std::vector<GURL>& urls) { urls = open; });
    } else if (name == "profile_rename" && value.is_string()) {
      const std::u16string name16 = base::CollapseWhitespace(
          base::UTF8ToUTF16(value.GetString()), false);
      ProfileAttributesEntry* entry = Attributes();
      if (name16.empty() || !entry) {
        Fail(reply, "Give the profile a name.");
        return true;
      }
      entry->SetLocalProfileName(name16, /*is_default_name=*/false);
      changed();
    } else if (name == "clear_auto_open") {
      DownloadPrefs::FromBrowserContext(profile())->ResetAutoOpenByUser();
    } else if (name == "relaunch") {
      chrome::AttemptRestart();
    } else if (name == "reset_settings") {
      Reset(reply);
    } else if (name == "profile_avatars") {
      base::ListValue avatars;
      for (size_t i = profiles::GetModernAvatarIconStartIndex();
           i < profiles::GetDefaultAvatarIconCount(); ++i) {
        avatars.Append(
            base::DictValue()
                .Set("index", static_cast<int>(i))
                .Set("label",
                     l10n_util::GetStringUTF16(
                         profiles::GetDefaultAvatarLabelResourceIDAtIndex(i)))
                .Set("png", CachedAvatarPng(
                                profiles::GetDefaultAvatarIconResourceIDAtIndex(
                                    i))));
      }
      reply.Set("avatars", std::move(avatars));
    } else if (name == "profile_avatar" && value.is_int()) {
      ProfileAttributesEntry* entry = Attributes();
      const int index = value.GetInt();
      if (!entry) {
        Fail(reply, "This profile is gone.");
      } else if (index < 0) {
        // Back to initials.
        entry->SetAvatarIconIndex(profiles::GetPlaceholderAvatarIndex());
        entry->SetIsUsingDefaultAvatar(true);
      } else if (profiles::IsDefaultAvatarIconIndex(index)) {
        entry->SetAvatarIconIndex(index);
        entry->SetIsUsingDefaultAvatar(false);
      } else {
        Fail(reply, "That picture is gone.");
      }
      changed().Run();
    } else if (name == "language_choices") {
      base::ListValue choices;
      for (const std::string& code :
           l10n_util::GetAcceptLanguagesForLocale(Locale())) {
        choices.Append(Language(code));
      }
      reply.Set("languages", std::move(choices));
    } else if (name.starts_with("language_")) {
      EditLanguages(name, value, reply);
    } else {
      return false;
    }
    return true;
  }

 private:
  template <typename Edit>
  void EditStartupUrls(Edit edit) {
    SessionStartupPref pref = SessionStartupPref::GetStartupPref(profile());
    edit(pref.urls);
    // Adding pages means wanting them at launch.
    pref.type = SessionStartupPref::URLS;
    SessionStartupPref::SetStartupPref(profile(), pref);
  }

  static std::string Locale() {
    return g_browser_process->GetApplicationLocale();
  }

  base::DictValue Language(const std::string& code) const {
    return base::DictValue().Set("code", code).Set(
        "name", l10n_util::GetDisplayNameForLocale(code, Locale(),
                                                   /*is_for_ui=*/true));
  }

  std::vector<std::string> Languages() const {
    return base::SplitString(prefs()->GetString(language::prefs::kAcceptLanguages),
                             ",", base::TRIM_WHITESPACE,
                             base::SPLIT_WANT_NONEMPTY);
  }

  // language_add / language_remove take a code; language_move takes
  // {code, by}, where by is -1 to move it up a place.
  void EditLanguages(std::string_view name,
                     const base::Value& value,
                     base::DictValue& reply) {
    const std::string* code = value.is_string() ? &value.GetString()
                              : value.is_dict() ? value.GetDict().FindString("code")
                                                : nullptr;
    if (!code || code->empty()) {
      Fail(reply, "Choose a language.");
      return;
    }
    std::vector<std::string> languages = Languages();
    auto at = std::ranges::find(languages, *code);
    if (name == "language_add") {
      if (at == languages.end()) {
        languages.push_back(*code);
      }
    } else if (at == languages.end()) {
      Fail(reply, "That language is gone.");
      return;
    } else if (name == "language_remove") {
      if (languages.size() == 1) {
        Fail(reply, "Keep at least one language.");
        return;
      }
      languages.erase(at);
    } else if (name == "language_move") {
      const int by = value.is_dict() ? value.GetDict().FindInt("by").value_or(0) : 0;
      const int from = at - languages.begin();
      const int to = std::clamp(from + by, 0, static_cast<int>(languages.size()) - 1);
      std::string moved = *at;
      languages.erase(at);
      languages.insert(languages.begin() + to, moved);
    } else {
      Fail(reply, "Stead doesn’t know that.");
      return;
    }
    SetString(prefs(), language::prefs::kAcceptLanguages,
              base::JoinString(languages, ","));
  }

  ProfileAttributesEntry* Attributes() const {
    return g_browser_process->profile_manager()
        ->GetProfileAttributesStorage()
        .GetProfileAttributesWithPath(profile()->GetPath());
  }

  static std::string Png(const gfx::Image& image) {
    if (image.IsEmpty()) {
      return std::string();
    }
    scoped_refptr<base::RefCountedMemory> bytes = image.As1xPNGBytes();
    return bytes ? base::Base64Encode(*bytes) : std::string();
  }

  // The chosen picture, or -1 for initials.
  int AvatarIndex() const {
    ProfileAttributesEntry* entry = Attributes();
    if (!entry || entry->IsUsingDefaultAvatar() ||
        entry->GetAvatarIconIndex() == profiles::GetPlaceholderAvatarIndex()) {
      return -1;
    }
    return static_cast<int>(entry->GetAvatarIconIndex());
  }

  static const std::string& CachedAvatarPng(int resource_id) {
    static base::NoDestructor<std::map<int, std::string>> cache;
    auto it = cache->find(resource_id);
    if (it != cache->end()) {
      return it->second;
    }
    return (*cache)
        .emplace(resource_id,
                 Png(ui::ResourceBundle::GetSharedInstance().GetImageNamed(
                     resource_id)))
        .first->second;
  }

  std::string AvatarPng() const {
    const int index = AvatarIndex();
    if (index < 0) {
      return std::string();
    }
    return CachedAvatarPng(
        profiles::GetDefaultAvatarIconResourceIDAtIndex(index));
  }

  std::string ProfileName() const {
    if (ProfileAttributesEntry* entry = Attributes()) {
      if (!entry->IsUsingDefaultName()) {
        return base::UTF16ToUTF8(entry->GetLocalProfileName());
      }
    }
    // Chromium's default ("Your Chromium") says nothing; the person's own
    // name does.
    return base::SysNSStringToUTF8(NSFullUserName());
  }

  void OnDefaultBrowser(shell_integration::DefaultWebClientState state) {
    default_browser_ = state == shell_integration::IS_DEFAULT ? "yes"
                       : state == shell_integration::NOT_DEFAULT ||
                               state == shell_integration::OTHER_MODE_IS_DEFAULT
                           ? "no"
                           : "unknown";
    changed().Run();
  }

  // Chromium's "Reset settings", less pinned tabs: they are Stead's pins.
  void Reset(base::DictValue& reply) {
    if (!resetter_) {
      resetter_ = std::make_unique<ProfileResetter>(profile());
    }
    if (resetter_->IsActive()) {
      Fail(reply, "Stead is still resetting.");
      return;
    }
    resetter_->ResetSettings(
        ProfileResetter::PROFILE_RESETS & ~ProfileResetter::PINNED_TABS,
        std::make_unique<BrandcodedDefaultSettings>(),
        base::BindOnce(&General::OnReset, weak_factory_.GetWeakPtr()));
  }

  void OnReset() {
    emit().Run(base::DictValue().Set("event", "reset"));
    changed().Run();
  }

  std::string default_browser_ = "unknown";
  std::unique_ptr<ProfileResetter> resetter_;
  base::WeakPtrFactory<General> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Section> MakeGeneral(Profile* profile,
                                     base::RepeatingClosure changed,
                                     Section::Emit emit) {
  return std::make_unique<General>(profile, std::move(changed),
                                   std::move(emit));
}

}  // namespace stead::settings
