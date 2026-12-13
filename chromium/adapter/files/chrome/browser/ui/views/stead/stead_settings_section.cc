// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_settings_section.h"

#include <utility>

#include "base/logging.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/profile.h"
#include "components/prefs/pref_service.h"

namespace stead::settings {

Section::Section(Profile* profile, base::RepeatingClosure changed, Emit emit)
    : profile_(profile), changed_(std::move(changed)), emit_(std::move(emit)) {
  registrar_.Init(profile->GetPrefs());
  local_registrar_.Init(g_browser_process->local_state());
}

Section::~Section() = default;

bool Section::Set(std::string_view, const base::Value&) {
  return false;
}

bool Section::Command(std::string_view, const base::Value&, base::DictValue&) {
  return false;
}

PrefService* Section::prefs() const {
  return profile_->GetPrefs();
}

PrefService* Section::local_state() const {
  return g_browser_process->local_state();
}

void Section::Watch(std::initializer_list<const char*> paths) {
  for (const char* path : paths) {
    if (Registered(prefs(), path)) {
      registrar_.Add(path, changed_);
    }
  }
}

void Section::WatchLocal(std::initializer_list<const char*> paths) {
  for (const char* path : paths) {
    if (Registered(local_state(), path)) {
      local_registrar_.Add(path, changed_);
    }
  }
}

bool Registered(PrefService* prefs, const char* path) {
  if (prefs->FindPreference(path)) {
    return true;
  }
  // A pref that moved between Chromium versions, or between local state and
  // the profile, shouldn't take the browser down with it.
  LOG(ERROR) << "Stead settings: no pref " << path;
  return false;
}

void AddBooleans(PrefService* prefs,
                 base::span<const BooleanPref> table,
                 base::DictValue& out) {
  for (const BooleanPref& pref : table) {
    if (!Registered(prefs, pref.path)) {
      continue;
    }
    out.Set(pref.key, prefs->GetBoolean(pref.path));
    if (prefs->IsManagedPreference(pref.path)) {
      out.Set(std::string(pref.key) + "_managed", true);
    }
  }
}

bool SetBoolean(PrefService* prefs,
                base::span<const BooleanPref> table,
                std::string_view key,
                const base::Value& value) {
  for (const BooleanPref& pref : table) {
    if (pref.key != key) {
      continue;
    }
    if (value.is_bool() && Registered(prefs, pref.path) &&
        prefs->IsUserModifiablePreference(pref.path)) {
      prefs->SetBoolean(pref.path, value.GetBool());
    }
    return true;
  }
  return false;
}

void SetInteger(PrefService* prefs, const char* path, int value) {
  if (Registered(prefs, path) && prefs->IsUserModifiablePreference(path)) {
    prefs->SetInteger(path, value);
  }
}

void SetString(PrefService* prefs,
               const char* path,
               const std::string& value) {
  if (Registered(prefs, path) && prefs->IsUserModifiablePreference(path)) {
    prefs->SetString(path, value);
  }
}

void Fail(base::DictValue& reply, std::string_view error) {
  reply.Set("ok", false);
  reply.Set("error", error);
}

Sections MakeSections(Profile* profile,
                      base::RepeatingClosure changed,
                      Section::Emit emit) {
  Sections sections;
  for (auto* make : {&MakeGeneral, &MakeAppearance, &MakeSearch, &MakePrivacy,
                     &MakeSites, &MakeExtensions, &MakePasswords,
                     &MakeAutofill, &MakeImport, &MakeSiteData,
                     &MakeHandlers, &MakeSecurityKeys, &MakeFlags, &MakeHistory, &MakeDownloads, &MakeProfiles, &MakeBookmarks}) {
    sections.push_back(make(profile, changed, emit));
  }
  return sections;
}

}  // namespace stead::settings
