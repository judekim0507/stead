// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Profiles: every profile on this Mac, opening one, adding one and deleting
// one, in place of Chromium's profile picker. The snapshot's "profiles"
// lists them: {path, name, avatar_png, current}.
//
// Spaces, which Settings shows in their place: each uses one profile's data,
// and spaces on the same profile share it. The snapshot's "spaces" lists
// them in order: {id, name, color, profile (its path)}.

#include <algorithm>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/base64.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/memory/ref_counted_memory.h"
#include "base/scoped_observation.h"
#include "base/strings/utf_string_conversions.h"
#include "base/strings/string_util.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/delete_profile_helper.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_entry.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/profile_attributes_storage_observer.h"
#include "chrome/browser/profiles/profile_avatar_icon_util.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_metrics.h"
#include "chrome/browser/profiles/profile_window.h"
#include "chrome/browser/ui/views/stead/stead_sidebar_host.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "chrome/browser/ui/views/stead/stead_spaces.h"
#include "ui/base/resource/resource_bundle.h"
#include "ui/gfx/image/image.h"

namespace stead::settings {

namespace {

ProfileAttributesStorage& Storage() {
  return g_browser_process->profile_manager()->GetProfileAttributesStorage();
}

base::FilePath PathOfKey(const std::string& key) {
  return g_browser_process->profile_manager()->user_data_dir().Append(
      base::FilePath::FromUTF8Unsafe(key));
}

std::string KeyOfPath(const base::FilePath& path) {
  return path.BaseName().AsUTF8Unsafe();
}

std::string Trimmed(const std::string* text) {
  return text ? std::string(base::TrimWhitespaceASCII(*text, base::TRIM_ALL))
              : std::string();
}

// One of kSpaceColors, else the first.
std::string Color(const std::string* text) {
  return text && IsSpaceColor(*text) ? *text : std::string();
}

// The chosen picture as a base64 PNG, or nothing for initials.
std::string AvatarPng(const ProfileAttributesEntry& entry) {
  if (entry.IsUsingDefaultAvatar() ||
      entry.GetAvatarIconIndex() == profiles::GetPlaceholderAvatarIndex()) {
    return std::string();
  }
  const gfx::Image& image = ui::ResourceBundle::GetSharedInstance().GetImageNamed(
      profiles::GetDefaultAvatarIconResourceIDAtIndex(
          entry.GetAvatarIconIndex()));
  if (image.IsEmpty()) {
    return std::string();
  }
  scoped_refptr<base::RefCountedMemory> bytes = image.As1xPNGBytes();
  return bytes ? base::Base64Encode(*bytes) : std::string();
}

class Profiles : public Section, public ProfileAttributesStorageObserver {
 public:
  Profiles(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)) {
    observation_.Observe(&Storage());
    WatchLocal({kSpacesPref});
  }

  void Add(base::DictValue& out) override {
    base::ListValue list;
    for (ProfileAttributesEntry* entry :
         Storage().GetAllProfilesAttributesSortedForDisplay()) {
      if (entry->IsOmitted() || entry->IsEphemeral()) {
        continue;
      }
      list.Append(
          base::DictValue()
              .Set("path", entry->GetPath().AsUTF8Unsafe())
              .Set("name", entry->GetLocalProfileName())
              .Set("avatar_png", AvatarPng(*entry))
              .Set("current", entry->GetPath() == profile()->GetPath()));
    }
    out.Set("profiles", std::move(list));

    // Every profile shows as at least one space; spaces of a deleted
    // profile are left out.
    std::vector<std::string> keys;
    for (ProfileAttributesEntry* entry :
         Storage().GetAllProfilesAttributesSortedForDisplay()) {
      if (!entry->IsOmitted() && !entry->IsEphemeral()) {
        keys.push_back(KeyOfPath(entry->GetPath()));
        EnsureSpaceFor(keys.back(),
                       base::UTF16ToUTF8(entry->GetLocalProfileName()));
      }
    }
    base::ListValue spaces;
    for (const SpaceInfo& space : AllSpaces()) {
      if (std::ranges::find(keys, space.profile) == keys.end()) {
        continue;
      }
      spaces.Append(base::DictValue()
                        .Set("id", space.id)
                        .Set("name", space.name)
                        .Set("color", space.color)
                        .Set("profile", PathOfKey(space.profile).AsUTF8Unsafe()));
    }
    out.Set("spaces", std::move(spaces));
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name.starts_with("space_")) {
      return SpaceCommand(name, value, reply);
    }
    if (name == "profile_open" && value.is_string()) {
      profiles::SwitchToProfile(base::FilePath::FromUTF8Unsafe(value.GetString()),
                                /*always_create=*/false);
    } else if (name == "profile_add" && value.is_dict()) {
      const std::string* label = value.GetDict().FindString("name");
      const std::optional<int> avatar = value.GetDict().FindInt("avatar");
      std::u16string name16 = base::UTF8ToUTF16(
          label ? base::TrimWhitespaceASCII(*label, base::TRIM_ALL)
                : std::string_view());
      if (name16.empty()) {
        Fail(reply, "Give the profile a name.");
        return true;
      }
      const size_t icon =
          avatar && profiles::IsDefaultAvatarIconIndex(*avatar)
              ? static_cast<size_t>(*avatar)
              : profiles::GetPlaceholderAvatarIndex();
      ProfileManager::CreateMultiProfileAsync(
          name16, icon, /*is_hidden=*/false,
          base::BindOnce([](Profile* created) {
            if (created) {
              profiles::OpenBrowserWindowForProfile(
                  base::DoNothing(), /*always_create=*/true,
                  /*is_new_profile=*/true, /*open_command_line_urls=*/false,
                  created);
            }
          }));
    } else if (name == "profile_delete" && value.is_string()) {
      const base::FilePath path =
          base::FilePath::FromUTF8Unsafe(value.GetString());
      // This window belongs to the current profile; it can't remove itself.
      if (path == profile()->GetPath() ||
          !Storage().GetProfileAttributesWithPath(path)) {
        Fail(reply, "Open Settings from another space’s window to delete this one and its data.");
        return true;
      }
      SteadSidebarHost::LeaveProfile(path);
      g_browser_process->profile_manager()
          ->GetDeleteProfileHelper()
          .MaybeScheduleProfileForDeletion(
              path, base::DoNothing(),
              ProfileMetrics::DELETE_PROFILE_SETTINGS);
    } else {
      return false;
    }
    return true;
  }

  bool SpaceCommand(std::string_view name,
                    const base::Value& value,
                    base::DictValue& reply) {
    const base::DictValue* dict = value.GetIfDict();
    if (!dict) {
      return false;
    }
    const std::string* id = dict->FindString("id");
    if (name == "space_add") {
      const std::string label = Trimmed(dict->FindString("name"));
      const std::string color = Color(dict->FindString("color"));
      if (label.empty()) {
        Fail(reply, "Give the space a name.");
        return true;
      }
      // Shares a profile's data, or gets its own.
      if (const std::string* share = dict->FindString("share");
          share && !share->empty()) {
        const base::FilePath path = base::FilePath::FromUTF8Unsafe(*share);
        if (!Storage().GetProfileAttributesWithPath(path)) {
          Fail(reply, "That space's data is gone.");
          return true;
        }
        AddSpace({.id = NewSpaceId(),
                  .name = label,
                  .color = color,
                  .profile = KeyOfPath(path)});
        return true;
      }
      ProfileManager::CreateMultiProfileAsync(
          base::UTF8ToUTF16(label), profiles::GetPlaceholderAvatarIndex(),
          /*is_hidden=*/false,
          base::BindOnce(
              [](std::string label, std::string color, Profile* created) {
                if (!created) {
                  return;
                }
                const std::string id =
                    ClaimFirstSpace({.id = NewSpaceId(),
                                     .name = std::move(label),
                                     .color = std::move(color),
                                     .profile = ProfileKey(created)});
                // In the window in front, as any space; a window of its
                // own only without one.
                if (id.empty() || !SteadSidebarHost::OpenSpace(created, id)) {
                  profiles::OpenBrowserWindowForProfile(
                      base::DoNothing(), /*always_create=*/true,
                      /*is_new_profile=*/true,
                      /*open_command_line_urls=*/false, created);
                }
              },
              label, color));
      return true;
    }
    if (!id) {
      return false;
    }
    const std::vector<SpaceInfo> all = AllSpaces();
    auto it = std::ranges::find(all, *id, &SpaceInfo::id);
    if (it == all.end()) {
      Fail(reply, "That space is gone.");
      return true;
    }
    if (name == "space_update") {
      SpaceInfo space = *it;
      if (dict->Find("name")) {
        space.name = Trimmed(dict->FindString("name"));
        if (space.name.empty()) {
          Fail(reply, "Give the space a name.");
          return true;
        }
      }
      if (dict->Find("color")) {
        space.color = Color(dict->FindString("color"));
      }
      UpdateSpace(space);
    } else if (name == "space_remove") {
      if (!RemoveSpace(*id)) {
        Fail(reply, "No other space shares its data. Delete it with its data instead.");
      }
    } else if (name == "space_move") {
      const std::optional<int> index = dict->FindInt("index");
      if (!index || *index < 0) {
        return false;
      }
      MoveSpace(*id, static_cast<size_t>(*index));
    } else {
      return false;
    }
    return true;
  }

  // ProfileAttributesStorageObserver:
  void OnProfileAdded(const base::FilePath&) override { changed().Run(); }
  void OnProfileWasRemoved(const base::FilePath&,
                           const std::u16string&) override {
    changed().Run();
  }
  void OnProfileNameChanged(const base::FilePath&,
                            const std::u16string&) override {
    changed().Run();
  }
  void OnProfileAvatarChanged(const base::FilePath&) override {
    changed().Run();
  }
  void OnProfileIsOmittedChanged(const base::FilePath&) override {
    changed().Run();
  }

 private:
  base::ScopedObservation<ProfileAttributesStorage,
                          ProfileAttributesStorageObserver>
      observation_{this};
};

}  // namespace

std::unique_ptr<Section> MakeProfiles(Profile* profile,
                                      base::RepeatingClosure changed,
                                      Section::Emit emit) {
  return std::make_unique<Profiles>(profile, std::move(changed),
                                    std::move(emit));
}

}  // namespace stead::settings
