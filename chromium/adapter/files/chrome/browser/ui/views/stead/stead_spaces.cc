// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_spaces.h"

#include <algorithm>
#include <optional>
#include <utility>

#include "base/strings/string_number_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/uuid.h"
#include "base/values.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/keep_alive/profile_keep_alive_types.h"
#include "chrome/browser/profiles/keep_alive/scoped_profile_keep_alive.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_entry.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/sessions/session_service.h"
#include "chrome/browser/sessions/session_service_factory.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/views/stead/stead_shell_library.h"
#include "chrome/browser/ui/views/stead/stead_space_tag.h"
#include "components/prefs/pref_service.h"
#include "components/prefs/scoped_user_pref_update.h"
#include "components/sessions/content/session_tab_helper.h"
#include "content/public/browser/web_contents.h"

namespace stead {

namespace {

PrefService* LocalState() {
  return g_browser_process ? g_browser_process->local_state() : nullptr;
}

std::optional<SpaceInfo> FromValue(const base::Value& value) {
  const base::DictValue* dict = value.GetIfDict();
  if (!dict) {
    return std::nullopt;
  }
  SpaceInfo space;
  for (auto [key, field] : {std::pair{"id", &space.id},
                            std::pair{"name", &space.name},
                            std::pair{"color", &space.color},
                            std::pair{"profile", &space.profile}}) {
    if (const std::string* text = dict->FindString(key)) {
      *field = *text;
    }
  }
  if (!IsValidSpaceId(space.id) || space.profile.empty()) {
    return std::nullopt;
  }
  if (!IsSpaceColor(space.color)) {
    space.color.clear();
  }
  return space;
}

base::Value ToValue(const SpaceInfo& space) {
  return base::Value(base::DictValue()
                         .Set("id", space.id)
                         .Set("name", space.name)
                         .Set("color", space.color)
                         .Set("profile", space.profile));
}

void Store(const std::vector<SpaceInfo>& spaces) {
  PrefService* const state = LocalState();
  if (!state) {
    return;
  }
  base::ListValue list;
  for (const SpaceInfo& space : spaces) {
    list.Append(ToValue(space));
  }
  state->SetList(kSpacesPref, std::move(list));
}

std::string ProfileName(Profile* profile) {
  ProfileManager* const manager = g_browser_process->profile_manager();
  if (!manager) {
    return std::string();
  }
  ProfileAttributesEntry* const entry =
      manager->GetProfileAttributesStorage().GetProfileAttributesWithPath(
          profile->GetPath());
  return entry ? base::UTF16ToUTF8(entry->GetLocalProfileName())
               : std::string();
}

}  // namespace

std::string ProfileKey(Profile* profile) {
  return profile ? profile->GetOriginalProfile()->GetBaseName().AsUTF8Unsafe()
                 : std::string();
}

std::vector<SpaceInfo> AllSpaces() {
  std::vector<SpaceInfo> spaces;
  PrefService* const state = LocalState();
  if (!state) {
    return spaces;
  }
  for (const base::Value& value : state->GetList(kSpacesPref)) {
    if (std::optional<SpaceInfo> space = FromValue(value)) {
      if (std::ranges::none_of(spaces, [&](const SpaceInfo& other) {
            return other.id == space->id;
          })) {
        spaces.push_back(std::move(*space));
      }
    }
  }
  return spaces;
}

std::vector<SpaceInfo> SpacesFor(Profile* profile) {
  const std::string key = ProfileKey(profile);
  std::vector<SpaceInfo> all = AllSpaces();
  std::vector<SpaceInfo> mine;
  for (const SpaceInfo& space : all) {
    if (space.profile == key) {
      mine.push_back(space);
    }
  }
  if (mine.empty() && !key.empty() && LocalState()) {
    SpaceInfo first;
    first.id = NewSpaceId();
    first.profile = key;
    first.name = all.empty() ? "Personal" : ProfileName(profile);
    if (first.name.empty()) {
      first.name = NextSpaceName();
    }
    all.push_back(first);
    Store(all);
    mine.push_back(std::move(first));
  }
  return mine;
}

void EnsureSpaceFor(const std::string& key, const std::string& name) {
  std::vector<SpaceInfo> all = AllSpaces();
  if (key.empty() || !LocalState() ||
      std::ranges::any_of(all, [&](const SpaceInfo& space) {
        return space.profile == key;
      })) {
    return;
  }
  all.push_back({.id = NewSpaceId(),
                 .name = name.empty() ? NextSpaceName() : name,
                 .profile = key});
  Store(all);
}

int SpaceColorRgb(std::string_view color) {
  static constexpr struct {
    std::string_view name;
    int rgb;
  } kColors[] = {{"gray", 0x8E8E93},   {"green", 0x0E8F5F},
                 {"blue", 0x0A7CC2},   {"purple", 0x6259B0},
                 {"yellow", 0xD08C00}, {"pink", 0xC85C78},
                 {"red", 0xD9475A},    {"orange", 0xD75A26}};
  for (const auto& entry : kColors) {
    if (entry.name == color) {
      return entry.rgb;
    }
  }
  return kColors[0].rgb;
}

bool IsSpaceColor(std::string_view color) {
  return color.empty() || std::ranges::find(kSpaceColors, color) !=
                              std::ranges::end(kSpaceColors);
}

bool IsValidSpaceId(std::string_view id) {
  return !id.empty() && id.size() <= 64 &&
         std::ranges::all_of(id, [](char c) {
           return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || c == '-';
         });
}

std::string NewSpaceId() {
  return base::Uuid::GenerateRandomV4().AsLowercaseString();
}

std::string NextSpaceName() {
  const std::vector<SpaceInfo> spaces = AllSpaces();
  for (int n = 2;; ++n) {
    std::string name = "Space " + base::NumberToString(n);
    if (std::ranges::none_of(spaces, [&](const SpaceInfo& space) {
          return space.name == name;
        })) {
      return name;
    }
  }
}

bool AddSpace(SpaceInfo space) {
  std::vector<SpaceInfo> spaces = AllSpaces();
  if (!IsValidSpaceId(space.id) || space.profile.empty() ||
      std::ranges::any_of(spaces, [&](const SpaceInfo& other) {
        return other.id == space.id;
      })) {
    return false;
  }
  if (space.name.empty()) {
    space.name = NextSpaceName();
  }
  spaces.push_back(std::move(space));
  Store(spaces);
  return true;
}

std::string ClaimFirstSpace(SpaceInfo space) {
  for (SpaceInfo first : AllSpaces()) {
    if (first.profile == space.profile) {
      first.name = space.name.empty() ? first.name : space.name;
      first.color = space.color;
      return UpdateSpace(first) ? first.id : std::string();
    }
  }
  return AddSpace(space) ? space.id : std::string();
}

bool UpdateSpace(const SpaceInfo& space) {
  std::vector<SpaceInfo> spaces = AllSpaces();
  auto it = std::ranges::find(spaces, space.id, &SpaceInfo::id);
  if (it == spaces.end() || space.profile.empty()) {
    return false;
  }
  // A profile keeps at least one space.
  if (it->profile != space.profile &&
      std::ranges::count(spaces, it->profile, &SpaceInfo::profile) < 2) {
    return false;
  }
  *it = space;
  if (it->name.empty()) {
    it->name = NextSpaceName();
  }
  Store(spaces);
  return true;
}

bool RemoveSpace(std::string_view id) {
  std::vector<SpaceInfo> spaces = AllSpaces();
  auto it = std::ranges::find(spaces, id, &SpaceInfo::id);
  if (it == spaces.end() ||
      std::ranges::count(spaces, it->profile, &SpaceInfo::profile) < 2) {
    return false;
  }
  spaces.erase(it);
  Store(spaces);
  return true;
}

bool MoveSpace(std::string_view id, size_t index) {
  std::vector<SpaceInfo> spaces = AllSpaces();
  auto it = std::ranges::find(spaces, id, &SpaceInfo::id);
  if (it == spaces.end()) {
    return false;
  }
  SpaceInfo space = std::move(*it);
  spaces.erase(it);
  index = std::min(index, spaces.size());
  spaces.insert(spaces.begin() + static_cast<ptrdiff_t>(index),
                std::move(space));
  Store(spaces);
  return true;
}

namespace {

// A regular tab in a different profile has no Browser of its own to keep
// its profile alive. Hold that lease until the WebContents is destroyed.
struct TabProfiles : base::SupportsUserData::Data {
  base::WeakPtr<Profile> window;
  std::unique_ptr<ScopedProfileKeepAlive> keep_alive;
};
constexpr int kTabProfiles = 0;

}  // namespace

Profile* NavigationProfile(BrowserWindowInterface* browser,
                           content::WebContents* source) {
  Profile* window = browser->GetProfile();
  if (!window->IsRegularProfile() ||
      browser->GetType() != BrowserWindowInterface::TYPE_NORMAL) {
    return window;
  }
  auto* strip = browser->GetTabStripModel();
  if (!source) {
    source = strip->GetActiveWebContents();
  }
  if (!source || source->GetBrowserContext() == window ||
      !strip->ContainsIndex(strip->GetIndexOfWebContents(source)) ||
      !IsSteadShellRequested()) {
    return window;
  }
  auto* profile = Profile::FromBrowserContext(source->GetBrowserContext());
  return profile->IsRegularProfile() ? profile : window;
}

void BindTabToWindow(content::WebContents* contents, Profile* window_profile) {
  auto* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
  if (profile == window_profile) {
    contents->RemoveUserData(&kTabProfiles);
    return;
  }
  if (!profile->IsRegularProfile() || !window_profile->IsRegularProfile() ||
      !IsSteadShellRequested()) {
    return;
  }
  auto binding = std::make_unique<TabProfiles>();
  binding->window = window_profile->GetWeakPtr();
  binding->keep_alive = ScopedProfileKeepAlive::TryAcquire(
      profile, ProfileKeepAliveOrigin::kBrowserWindow);
  contents->SetUserData(&kTabProfiles, std::move(binding));
}

Profile* SessionProfile(content::WebContents* contents) {
  auto* profiles =
      static_cast<TabProfiles*>(contents->GetUserData(&kTabProfiles));
  return profiles && profiles->window
             ? profiles->window.get()
             : Profile::FromBrowserContext(contents->GetBrowserContext());
}

Profile* RestoreProfile(Profile* fallback,
                        const std::map<std::string, std::string>& extra_data) {
  auto key = extra_data.find(kProfileExtraDataKey);
  if (key == extra_data.end() || key->second == ProfileKey(fallback)) {
    return fallback;
  }
  if (!fallback->IsRegularProfile() || !IsSteadShellRequested()) {
    return nullptr;
  }
  auto* manager = g_browser_process->profile_manager();
  // Resolve only a profile registered on this Mac. Never turn a value
  // from a session into an unchecked path or recreate deleted data.
  for (auto* entry :
       manager->GetProfileAttributesStorage().GetAllProfilesAttributes()) {
    if (entry->GetPath().BaseName().AsUTF8Unsafe() == key->second &&
        !entry->IsOmitted() && !entry->IsEphemeral() &&
        !entry->IsSigninRequired()) {
      return manager->GetProfile(entry->GetPath());
    }
  }
  return nullptr;
}

void SaveSpaceInSession(content::WebContents* contents) {
  const std::string id = SpaceOf(contents);
  if (id.empty()) {
    return;
  }
  Profile* const profile =
      Profile::FromBrowserContext(contents->GetBrowserContext());
  SessionService* const session =
      SessionServiceFactory::GetForProfileIfExisting(SessionProfile(contents));
  if (!session) {
    return;
  }
  const SessionID window =
      sessions::SessionTabHelper::IdForWindowContainingTab(contents);
  const SessionID tab = sessions::SessionTabHelper::IdForTab(contents);
  if (window.is_valid() && tab.is_valid()) {
    session->AddTabExtraData(window, tab, kProfileExtraDataKey,
                             ProfileKey(profile));
    session->AddTabExtraData(window, tab, kSpaceExtraDataKey, id);
  }
}

}  // namespace stead
