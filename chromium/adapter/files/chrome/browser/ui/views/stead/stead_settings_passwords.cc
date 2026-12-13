// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Passwords & Autofill: whether Stead offers to save and fill.

#include <utility>

#include "chrome/browser/ui/views/stead/stead_settings_section.h"

namespace stead::settings {

namespace {

constexpr BooleanPref kBooleans[] = {
    {"save_passwords", "credentials_enable_service"},
    {"autosignin", "credentials_enable_autosignin"},
    {"autofill_addresses", "autofill.profile_enabled"},
    {"autofill_cards", "autofill.credit_card_enabled"},
};

class Passwords : public Section {
 public:
  Passwords(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)) {
    for (const BooleanPref& pref : kBooleans) {
      Watch({pref.path});
    }
  }

  void Add(base::DictValue& out) override {
    AddBooleans(prefs(), kBooleans, out);
  }

  bool Set(std::string_view key, const base::Value& value) override {
    return SetBoolean(prefs(), kBooleans, key, value);
  }
};

}  // namespace

std::unique_ptr<Section> MakePasswords(Profile* profile,
                                       base::RepeatingClosure changed,
                                       Section::Emit emit) {
  return std::make_unique<Passwords>(profile, std::move(changed),
                                     std::move(emit));
}

}  // namespace stead::settings
