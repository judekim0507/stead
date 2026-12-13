// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Profiles: every profile on this Mac, opening one, adding one and deleting
// one, in place of Chromium's profile picker. The snapshot's "profiles"
// lists them: {path, name, avatar_png, current}.

#include <memory>
#include <string>
#include <utility>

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
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "ui/base/resource/resource_bundle.h"
#include "ui/gfx/image/image.h"

namespace stead::settings {

namespace {

ProfileAttributesStorage& Storage() {
  return g_browser_process->profile_manager()->GetProfileAttributesStorage();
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
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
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
        Fail(reply, "Open another profile to delete this one.");
        return true;
      }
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
