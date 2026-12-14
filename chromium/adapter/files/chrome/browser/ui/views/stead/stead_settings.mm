// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Stead's Settings window lives in libstead_settings.dylib (SwiftUI, see
// settings/ in the Stead repository). This side owns every value: it sends
// the window a JSON snapshot, applies the small JSON actions the window sends
// back, and answers each change with a fresh snapshot. The values themselves
// come from sections (stead_settings_section.h), one per part of the window.

#include "chrome/browser/ui/views/stead/stead_sidebar_host.h"
#include "chrome/browser/ui/views/stead/stead_settings.h"
#include "chrome/browser/ui/views/stead/stead_spaces.h"

#import <Foundation/Foundation.h>
#include <dlfcn.h>

#include <algorithm>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "base/apple/bundle_locations.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/location.h"
#include "base/logging.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/scoped_observation.h"
#include "base/task/sequenced_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/strings/utf_string_conversions.h"
#include "base/time/time.h"
#include "base/values.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/delete_profile_helper.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_entry.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_metrics.h"
#include "chrome/browser/profiles/profile_observer.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface_iterator.h"
#include "chrome/browser/ui/chrome_pages.h"
#include "chrome/browser/ui/singleton_tabs.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "chrome/browser/ui/views/stead/stead_shell_verify.h"
#include "chrome/browser/ui/views/stead/stead_universal.h"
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
using SettingsEventFn = void (*)(const char* json);
// The address bar's search: a malloc'd JSON list, freed by SettingsFreeFn.
using SettingsSearchFn = char* (*)(const char* query);
using SettingsFreeFn = void (*)(char* json);
using SettingsPrewarmFn = void (*)();

struct SettingsApi {
  SettingsShowFn show = nullptr;
  SettingsUpdateFn update = nullptr;
  SettingsCloseFn close = nullptr;
  // Replies to the window's requests, and events outside the snapshot.
  SettingsEventFn event = nullptr;
  // Optional: older libraries lack them.
  SettingsSearchFn search = nullptr;
  SettingsFreeFn free = nullptr;
  SettingsPrewarmFn prewarm = nullptr;
};

// Set once the library has loaded, for synchronous callers.
const SettingsApi* g_loaded_api = nullptr;
bool g_load_complete = false;
bool g_loading_api = false;

std::vector<base::OnceCallback<void(const SettingsApi*)>>& PendingReplies() {
  static base::NoDestructor<
      std::vector<base::OnceCallback<void(const SettingsApi*)>>>
      replies;
  return *replies;
}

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
  api->event = reinterpret_cast<SettingsEventFn>(
      dlsym(handle, "stead_settings_event_v1"));
  api->search = reinterpret_cast<SettingsSearchFn>(
      dlsym(handle, "stead_settings_search_v1"));
  api->free = reinterpret_cast<SettingsFreeFn>(
      dlsym(handle, "stead_settings_free_v1"));
  api->prewarm = reinterpret_cast<SettingsPrewarmFn>(
      dlsym(handle, "stead_settings_prewarm_v1"));
  if (!api->search || !api->free) {
    api->search = nullptr;
    api->free = nullptr;
  }
  if (!api->show || !api->update || !api->close || !api->event) {
    LOG(ERROR) << "Stead settings: missing a v1 entry point";
    delete api;
    dlclose(handle);
    return nullptr;
  }
  // Leaked on purpose: Swift registers Objective-C classes on load.
  return api;
}

void PrewarmSettingsController(const SettingsApi* api, Profile* profile);

// Main thread only. Replies with a process-lifetime API, or null.
void StartSettingsLoad(bool run_prewarm,
                       base::FilePath prewarm_profile = {}) {
  if (g_load_complete || g_loading_api) {
    return;
  }
  g_loading_api = true;
  const auto frameworks =
      base::apple::OuterBundlePath().Append("Contents").Append("Frameworks");
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE,
      {base::MayBlock(), base::TaskPriority::USER_BLOCKING,
       base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN},
      base::BindOnce(&VerifyOnce, frameworks),
      base::BindOnce(
          [](bool prewarm, base::FilePath profile_path, std::string path) {
            static const SettingsApi* const api = LoadOnce(path);
            g_loaded_api = api;
            g_load_complete = true;
            g_loading_api = false;
            if (prewarm && api && PendingReplies().empty()) {
              Profile* profile =
                  !profile_path.empty() && g_browser_process->profile_manager()
                      ? g_browser_process->profile_manager()->GetProfileByPath(
                            profile_path)
                      : nullptr;
              if (profile) {
                PrewarmSettingsController(api, profile);
              } else if (api->prewarm) {
                api->prewarm();
              }
            }
            auto replies = std::move(PendingReplies());
            PendingReplies().clear();
            for (auto& reply : replies) {
              std::move(reply).Run(api);
            }
          },
          run_prewarm, std::move(prewarm_profile)));
}

void LoadSettingsLibrary(base::OnceCallback<void(const SettingsApi*)> reply) {
  if (g_load_complete) {
    std::move(reply).Run(g_loaded_api);
    return;
  }
  PendingReplies().push_back(std::move(reply));
  StartSettingsLoad(/*run_prewarm=*/false);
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

std::string ToJson(const base::DictValue& value) {
  return base::WriteJson(value).value_or("{}");
}

class SettingsController : public ProfileObserver {
 public:
  static SettingsController& Get() {
    static base::NoDestructor<SettingsController> controller;
    return *controller;
  }

  void Prewarm(const SettingsApi* api, Profile* profile) {
    if (!api || !profile || open_ || profile_) {
      return;
    }
    StartUniversalSettings();
    api_ = api;
    Bind(profile->GetOriginalProfile());
    api_->update(ToJson(Snapshot()).c_str());
    if (api_->prewarm) {
      api_->prewarm();
    }
  }

  void Show(const SettingsApi* api, Profile* profile, std::string_view page) {
    StartUniversalSettings();
    api_ = api;
    // Settings look the same from every profile's window: opening it keeps
    // the profile on show. A link to a page (chrome://passwords) is about
    // the profile it came from.
    const bool rebind = !profile_ || (!page.empty() && profile != profile_);
    if (rebind) {
      Bind(profile);
    }
    open_ = true;
    for (auto& section : sections_) {
      section->Shown();
    }
    showing_ = true;
    api_->show(ToJson(Snapshot()).c_str(), &SettingsController::OnAction,
               this);
    showing_ = false;
    if (rebind) {
      Emit(base::DictValue()
               .Set("event", "profile_shown")
               .Set("path", profile_->GetPath().AsUTF8Unsafe()));
    }
    if (!page.empty()) {
      api_->event(ToJson(base::DictValue()
                             .Set("event", "page")
                             .Set("page", page))
                      .c_str());
    }
  }

 private:
  friend class base::NoDestructor<SettingsController>;

  SettingsController() = default;
  ~SettingsController() override = default;

  void Bind(Profile* profile) {
    Unbind();
    profile_ = profile;
    profile_observation_.Observe(profile);
    sections_ = settings::MakeSections(
        profile,
        base::BindRepeating(&SettingsController::ScheduleUpdate,
                            base::Unretained(this)),
        base::BindRepeating(&SettingsController::Emit,
                            base::Unretained(this)));
  }

  void Unbind() {
    sections_.clear();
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
    if (open_ && profile_ && api_) {
      const base::TimeTicks started = base::TimeTicks::Now();
      const std::string json = ToJson(Snapshot());
      const base::TimeDelta built = base::TimeTicks::Now() - started;
      api_->update(json.c_str());
      const base::TimeDelta total = base::TimeTicks::Now() - started;
      if (total > base::Milliseconds(8)) {
        LOG(WARNING) << "Stead settings: snapshot " << json.size()
                     << " bytes, built in " << built.InMillisecondsF()
                     << " ms, shown in " << total.InMillisecondsF() << " ms";
      }
    }
  }

  void Emit(base::DictValue event) {
    if (open_ && api_) {
      api_->event(ToJson(event).c_str());
    }
  }

  base::DictValue Snapshot() {
    base::DictValue out;
    for (auto& section : sections_) {
      // A section slow to describe makes every change in the window lag.
      std::vector<std::string> keys;
      for (const auto [key, value] : out) {
        keys.push_back(key);
      }
      const base::TimeTicks started = base::TimeTicks::Now();
      section->Add(out);
      const base::TimeDelta took = base::TimeTicks::Now() - started;
      if (took > base::Milliseconds(4)) {
        std::string added;
        for (const auto [key, value] : out) {
          if (std::ranges::find(keys, key) == keys.end()) {
            added += key + " ";
          }
        }
        LOG(WARNING) << "Stead settings: section took "
                     << took.InMillisecondsF() << " ms: " << added;
      }
    }
    return out;
  }

  static void OnAction(void* context, const char* json) {
    auto* self = static_cast<SettingsController*>(context);
    if (!json || !self->profile_) {
      return;
    }
    std::optional<base::DictValue> action =
        base::JSONReader::ReadDict(json, base::JSON_PARSE_RFC);
    if (!action) {
      return;
    }
    const base::Value none;
    const base::Value* value = action->Find("value");
    if (!value) {
      value = &none;
    }
    const base::TimeTicks started = base::TimeTicks::Now();
    base::DictValue reply;
    reply.Set("ok", true);
    const std::string* command = action->FindString("command");
    const bool lifecycle_event =
        command && (*command == "closed" || *command == "activated");
    if (const std::string* key = action->FindString("set")) {
      for (auto& section : self->sections_) {
        if (section->Set(*key, *value)) {
          break;
        }
      }
    } else if (command) {
      if (!self->Command(*command, *value, reply)) {
        bool handled = false;
        for (auto& section : self->sections_) {
          if (section->Command(*command, *value, reply)) {
            handled = true;
            break;
          }
        }
        if (!handled) {
          settings::Fail(reply, "Unknown command.");
        }
      }
    }
    // A request waits on its reply, which arrives before this returns.
    if (std::optional<int> id = action->FindInt("id")) {
      reply.Set("reply", *id);
      self->api_->event(ToJson(reply).c_str());
    }
    const base::TimeDelta took = base::TimeTicks::Now() - started;
    if (took > base::Milliseconds(8)) {
      const std::string* name = command ? command : action->FindString("set");
      LOG(WARNING) << "Stead settings: " << (name ? *name : "?") << " took "
                   << took.InMillisecondsF() << " ms";
    }
    // The window shows its change at once; this confirms or corrects it.
    if (!lifecycle_event) {
      self->ScheduleUpdate();
    }
  }

  // Commands about the window itself, not any one section.
  bool Command(const std::string& name,
               const base::Value& value,
               base::DictValue& reply) {
    if (name == "profile_view" && value.is_string()) {
      View(base::FilePath::FromUTF8Unsafe(value.GetString()),
           base::OnceClosure());
    } else if (name == "profile_delete" && value.is_string() && profile_ &&
               base::FilePath::FromUTF8Unsafe(value.GetString()) ==
                   profile_->GetPath()) {
      DeleteShown(reply);
    } else if (name == "closed") {
      open_ = false;
    } else if (name == "activated") {
      if (!showing_) {
        for (auto& section : sections_) {
          section->Shown();
        }
      }
    } else if (name == "open" && value.is_string()) {
      const GURL url(value.GetString());
      if (!MayOpen(url)) {
        return true;
      }
      if (SteadSidebarHost::OpenInProfile(profile_, url)) {
        return true;
      }
      if (BrowserWindowInterface* browser = FindBrowser(profile_)) {
        ShowSingletonTab(browser, url);
        browser->GetWindow()->Activate();
      } else {
        ShowSingletonTab(profile_, url);
      }
    } else {
      return false;
    }
    return true;
  }

  // Shows the profile at `path`, loading it if no window has, then runs
  // `then`. The window shows one profile's settings at a time; its pages
  // for every profile are the same.
  void View(const base::FilePath& path, base::OnceClosure then) {
    ProfileManager* const manager = g_browser_process->profile_manager();
    if (!manager->GetProfileAttributesStorage().GetProfileAttributesWithPath(
            path)) {
      return;
    }
    // Not from inside the window's own callback: binding replaces the
    // sections that may be handling it, and a loaded profile can answer
    // at once.
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<SettingsController> self, base::FilePath path,
               base::OnceClosure then) {
              if (!self) {
                return;
              }
              g_browser_process->profile_manager()->LoadProfileByPath(
                  path, /*incognito=*/false,
                  base::BindOnce(&SettingsController::Rebind, self,
                                 std::move(then)));
            },
            weak_factory_.GetWeakPtr(), path, std::move(then)));
  }

  void Rebind(base::OnceClosure then, Profile* profile) {
    if (!profile) {
      return;
    }
    profile = profile->GetOriginalProfile();
    if (profile != profile_) {
      Bind(profile);
      for (auto& section : sections_) {
        section->Shown();
      }
    }
    ScheduleUpdate();
    Emit(base::DictValue()
             .Set("event", "profile_shown")
             .Set("path", profile->GetPath().AsUTF8Unsafe()));
    if (then) {
      std::move(then).Run();
    }
  }

  // Deleting the profile on show: the window moves to another first, as
  // the profile's sections go with it.
  void DeleteShown(base::DictValue& reply) {
    const base::FilePath doomed = profile_->GetPath();
    if (SteadSidebarHost::OwnsWindow(doomed)) {
      settings::Fail(reply, "This window uses that data. Keep at least one space on it.");
      return;
    }
    ProfileAttributesStorage& storage =
        g_browser_process->profile_manager()->GetProfileAttributesStorage();
    std::optional<base::FilePath> other;
    for (ProfileAttributesEntry* entry :
         storage.GetAllProfilesAttributesSortedForDisplay()) {
      if (entry->GetPath() != doomed && !entry->IsOmitted() &&
          !entry->IsEphemeral()) {
        other = entry->GetPath();
        break;
      }
    }
    if (!other) {
      settings::Fail(reply, "Stead needs one space with its own data. Make another before deleting this one.");
      return;
    }
    View(*other, base::BindOnce(
                     [](base::FilePath doomed) {
                       if (!SteadSidebarHost::LeaveProfile(doomed)) {
                         return;
                       }
                       g_browser_process->profile_manager()
                           ->GetDeleteProfileHelper()
                           .MaybeScheduleProfileForDeletion(
                               doomed, base::DoNothing(),
                               ProfileMetrics::DELETE_PROFILE_SETTINGS);
                     },
                     doomed));
  }

  raw_ptr<Profile> profile_ = nullptr;
  raw_ptr<const SettingsApi> api_ = nullptr;
  bool open_ = false;
  bool showing_ = false;
  bool update_pending_ = false;
  settings::Sections sections_;
  base::ScopedObservation<Profile, ProfileObserver> profile_observation_{this};
  base::WeakPtrFactory<SettingsController> weak_factory_{this};
};

void PrewarmSettingsController(const SettingsApi* api, Profile* profile) {
  SettingsController::Get().Prewarm(api, profile);
}

}  // namespace

void ShowSteadSettings(BrowserWindowInterface* browser, std::string_view page) {
  ShowSteadSettings(NavigationProfile(browser, nullptr), page);
}

namespace {
bool g_failed_to_load = false;
}  // namespace

bool NativeSettingsFailedToLoad() {
  return g_failed_to_load;
}

void PrewarmSteadSettingsLibrary(Profile* profile) {
  base::FilePath path =
      profile ? profile->GetOriginalProfile()->GetPath() : base::FilePath();
  if (g_loaded_api) {
    if (profile) {
      SettingsController::Get().Prewarm(g_loaded_api, profile);
    }
    return;
  }
  StartSettingsLoad(/*run_prewarm=*/true, std::move(path));
}

std::vector<SteadSettingsMatch> SearchSteadSettings(std::string_view query) {
  if (!g_loaded_api) {
    if (!g_loading_api && !g_failed_to_load) {
      StartSettingsLoad(/*run_prewarm=*/false);
    }
    return {};
  }
  if (!g_loaded_api->search) {
    return {};
  }
  char* json = g_loaded_api->search(std::string(query).c_str());
  if (!json) {
    return {};
  }
  std::optional<base::Value> parsed = base::JSONReader::Read(
      json, base::JSON_PARSE_RFC);
  g_loaded_api->free(json);
  std::vector<SteadSettingsMatch> matches;
  if (!parsed || !parsed->is_list()) {
    return matches;
  }
  for (const base::Value& item : parsed->GetList()) {
    const base::DictValue* dict = item.GetIfDict();
    if (!dict) {
      continue;
    }
    const std::string* id = dict->FindString("id");
    const std::string* title = dict->FindString("title");
    const std::string* where = dict->FindString("where");
    if (id && title) {
      matches.push_back({*id, base::UTF8ToUTF16(*title),
                         where ? base::UTF8ToUTF16(*where) : std::u16string()});
    }
  }
  return matches;
}

void ShowSteadSettings(Profile* profile, std::string_view page) {
  Profile* original = profile->GetOriginalProfile();
  if (g_loaded_api) {
    SettingsController::Get().Show(g_loaded_api, original, page);
    return;
  }
  const base::FilePath path = original->GetPath();
  LoadSettingsLibrary(base::BindOnce(
      [](base::FilePath path, std::string page, const SettingsApi* api) {
        Profile* profile =
            g_browser_process->profile_manager()->GetProfileByPath(path);
        if (!profile) {
          return;
        }
        if (api) {
          SettingsController::Get().Show(api, profile, page);
          return;
        }
        // Chromium's own page, which no longer redirects here.
        g_failed_to_load = true;
        if (BrowserWindowInterface* browser = FindBrowser(profile)) {
          chrome::ShowSettings(browser);
        } else {
          ShowSingletonTab(profile, GURL("chrome://settings"));
        }
      },
      path, std::string(page)));
}

}  // namespace stead
