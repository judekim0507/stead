// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_SECTION_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_SECTION_H_

#include <initializer_list>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

#include "base/containers/span.h"
#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "base/values.h"
#include "components/prefs/pref_change_registrar.h"

class PrefService;
class Profile;

namespace stead::settings {

// One part of the Settings window's state. Sections add their keys to the
// snapshot, apply the window's changes and commands for those keys, and call
// `changed` whenever anything they report may have changed.
class Section {
 public:
  using Emit = base::RepeatingCallback<void(base::DictValue)>;

  Section(Profile* profile, base::RepeatingClosure changed, Emit emit);
  Section(const Section&) = delete;
  Section& operator=(const Section&) = delete;
  virtual ~Section();

  virtual void Add(base::DictValue& out) = 0;

  // `set` changes one value; return false for a key this section doesn't own.
  virtual bool Set(std::string_view key, const base::Value& value);

  // Returns false for a command this section doesn't own. `reply` starts as
  // {"ok": true}; a section reports failure with "ok": false and "error".
  virtual bool Command(std::string_view name,
                       const base::Value& value,
                       base::DictValue& reply);

  // The window opened, or came back to the front.
  virtual void Shown() {}

 protected:
  Profile* profile() const { return profile_; }
  PrefService* prefs() const;
  PrefService* local_state() const;
  const base::RepeatingClosure& changed() const { return changed_; }
  // Sends the window an event outside the snapshot (such as "cleared").
  const Emit& emit() const { return emit_; }

  // Calls `changed` when any of these prefs change.
  void Watch(std::initializer_list<const char*> paths);
  void WatchLocal(std::initializer_list<const char*> paths);

 private:
  raw_ptr<Profile> profile_;
  base::RepeatingClosure changed_;
  Emit emit_;
  PrefChangeRegistrar registrar_;
  PrefChangeRegistrar local_registrar_;
};

// A boolean pref the window shows under `key`.
struct BooleanPref {
  std::string_view key;
  const char* path;
};

// Adds each pref under its key, and "<key>_managed" when policy sets it.
void AddBooleans(PrefService* prefs,
                 base::span<const BooleanPref> table,
                 base::DictValue& out);

// Sets the pref for `key`, if it is in `table` and the user may change it.
bool SetBoolean(PrefService* prefs,
                base::span<const BooleanPref> table,
                std::string_view key,
                const base::Value& value);

// Sets an int/string pref only when the user may change it.
void SetInteger(PrefService* prefs, const char* path, int value);
void SetString(PrefService* prefs, const char* path, const std::string& value);

void Fail(base::DictValue& reply, std::string_view error);

// Whether `path` is registered in `prefs`; logs when it isn't.
bool Registered(PrefService* prefs, const char* path);

using Sections = std::vector<std::unique_ptr<Section>>;
Sections MakeSections(Profile* profile,
                      base::RepeatingClosure changed,
                      Section::Emit emit);

// Each section, in stead_settings_<name>.cc.
#define STEAD_SECTION(Name)                                    \
  std::unique_ptr<Section> Make##Name(Profile* profile,        \
                                      base::RepeatingClosure changed, \
                                      Section::Emit emit)
STEAD_SECTION(General);
STEAD_SECTION(Appearance);
STEAD_SECTION(Search);
STEAD_SECTION(Privacy);
STEAD_SECTION(Sites);
STEAD_SECTION(Extensions);
STEAD_SECTION(Passwords);
STEAD_SECTION(Autofill);
STEAD_SECTION(Import);
STEAD_SECTION(SiteData);
STEAD_SECTION(Handlers);
STEAD_SECTION(SecurityKeys);
STEAD_SECTION(Flags);
STEAD_SECTION(History);
STEAD_SECTION(Downloads);
STEAD_SECTION(Profiles);
STEAD_SECTION(Bookmarks);
#undef STEAD_SECTION

}  // namespace stead::settings

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SETTINGS_SECTION_H_
