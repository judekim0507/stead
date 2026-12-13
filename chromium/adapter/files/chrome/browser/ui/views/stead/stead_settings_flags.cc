// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The ungoogled-chromium switches worth having as settings: fingerprinting
// noise, referrers, pop-ups as tabs and the like. They live in
// chrome://flags, so they take effect on the next launch.
//
// The snapshot's "flags" maps each one's internal name to a number: 0 or 1
// for a switch, the chosen option's index for a choice. Setting
// "flag:<name>" to a number changes it.

#include <memory>
#include <optional>
#include <set>
#include <string>
#include <string_view>

#include <algorithm>
#include "base/feature_list.h"
#include "base/no_destructor.h"
#include "base/strings/string_number_conversions.h"
#include "chrome/browser/about_flags.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "components/prefs/pref_service.h"
#include "components/webui/flags/feature_entry.h"
#include "components/webui/flags/flags_state.h"
#include "components/webui/flags/pref_service_flags_storage.h"

namespace stead::settings {

namespace {

using flags_ui::FeatureEntry;

// The flags the window shows. Each is a switch, on or off, unless it is a
// choice (MULTI_VALUE), whose value is the option's index.
constexpr std::string_view kFlags[] = {
    "clear-data-on-exit",
    "disable-beforeunload",
    "disable-search-engine-collection",
    "enforce-certificate-transparency",
    "extension-mime-request-handling",
    "fingerprinting-canvas-image-data-noise",
    "fingerprinting-canvas-measuretext-noise",
    "fingerprinting-client-rects-noise",
    "force-punycode-hostnames",
    "keep-old-history",
    "minimal-referrers",
    "popups-to-tabs",
    "reduced-system-info",
    "remove-client-hints",
    "remove-cross-origin-referrers",
    "remove-referrers",
    "spoof-webgl-info",
};

const FeatureEntry* Find(std::string_view name) {
  return about_flags::GetCurrentFlagsState()->FindFeatureEntryByName(
      std::string(name));
}

bool OnByDefault(const FeatureEntry& entry) {
  return entry.feature.feature->GetDefaultState() ==
         base::FEATURE_ENABLED_BY_DEFAULT;
}

bool IsFeature(const FeatureEntry& entry) {
  return entry.type == FeatureEntry::FEATURE_VALUE ||
         entry.type == FeatureEntry::FEATURE_WITH_PARAMS_VALUE;
}

// Which option of |entry| is chosen in |flags|, 0 being the default.
int Chosen(const FeatureEntry& entry, const std::set<std::string>& flags) {
  for (int i = 1; i < entry.NumOptions(); ++i) {
    if (flags.contains(entry.NameForOption(i))) {
      return i;
    }
  }
  return 0;
}

int Value(const FeatureEntry& entry, const std::set<std::string>& flags) {
  switch (entry.type) {
    case FeatureEntry::SINGLE_VALUE:
      return flags.contains(entry.internal_name) ? 1 : 0;
    case FeatureEntry::MULTI_VALUE:
      return Chosen(entry, flags);
    default:
      break;
  }
  if (!IsFeature(entry)) {
    return 0;
  }
  // A feature: Enabled is the second option, Disabled the last, and
  // Default whatever the feature is without either.
  const int chosen = Chosen(entry, flags);
  if (chosen == 0) {
    return OnByDefault(entry) ? 1 : 0;
  }
  return chosen == entry.NumOptions() - 1 ? 0 : 1;
}

class Flags : public Section {
 public:
  Flags(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)) {
    Launched();
    WatchLocal({"browser.enabled_labs_experiments"});
  }

  void Add(base::DictValue& out) override {
    flags_ui::PrefServiceFlagsStorage storage(local_state());
    const std::set<std::string> flags = storage.GetFlags();
    base::DictValue values;
    for (std::string_view name : kFlags) {
      if (const FeatureEntry* entry = Find(name)) {
        values.Set(name, Value(*entry, flags));
      }
    }
    out.Set("flags", std::move(values));
    out.Set("flags_relaunch", flags != Launched());
  }

  // The Experiments page: every flag chrome://flags offers on this Mac.
  //   experiments          → {"experiments": [chrome://flags' entries]}
  //   experiment_set       {"name": entry or option name, "enabled": bool}
  //   experiments_reset    every flag back to its default
  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "experiments") {
      flags_ui::PrefServiceFlagsStorage storage(local_state());
      base::ListValue supported;
      base::ListValue unsupported;
      about_flags::GetFlagFeatureEntries(
          &storage, flags_ui::kGeneralAccessFlagsOnly, supported, unsupported);
      reply.Set("experiments", std::move(supported));
      return true;
    }
    if (name == "experiment_set") {
      const base::DictValue* fields = value.GetIfDict();
      const std::string* flag = fields ? fields->FindString("name") : nullptr;
      const std::optional<bool> enabled =
          fields ? fields->FindBool("enabled") : std::nullopt;
      if (!flag || !enabled) {
        Fail(reply, "Missing fields.");
        return true;
      }
      flags_ui::PrefServiceFlagsStorage storage(local_state());
      about_flags::SetFeatureEntryEnabled(&storage, *flag, *enabled);
      storage.CommitPendingWrites();
      changed().Run();
      return true;
    }
    // A flag that takes text, like a list of origins.
    if (name == "experiment_text") {
      const base::DictValue* fields = value.GetIfDict();
      const std::string* flag = fields ? fields->FindString("name") : nullptr;
      const std::string* text = fields ? fields->FindString("value") : nullptr;
      const FeatureEntry* entry = flag ? Find(*flag) : nullptr;
      if (!entry || !text) {
        Fail(reply, "Missing fields.");
        return true;
      }
      flags_ui::PrefServiceFlagsStorage storage(local_state());
      if (entry->type == FeatureEntry::ORIGIN_LIST_VALUE) {
        about_flags::SetOriginListFlag(*flag, *text, &storage);
      } else if (entry->type == FeatureEntry::STRING_VALUE) {
        about_flags::SetStringFlag(*flag, *text, &storage);
      }
      storage.CommitPendingWrites();
      changed().Run();
      return true;
    }
    if (name == "experiments_reset") {
      flags_ui::PrefServiceFlagsStorage storage(local_state());
      about_flags::ResetAllFlags(&storage);
      storage.CommitPendingWrites();
      changed().Run();
      return true;
    }
    return false;
  }

  bool Set(std::string_view key, const base::Value& value) override {
    if (!key.starts_with("flag:") || !value.is_int()) {
      return false;
    }
    const std::string_view name = key.substr(5);
    const FeatureEntry* entry = Find(name);
    if (!entry || !std::ranges::contains(kFlags, name)) {
      return true;
    }
    flags_ui::PrefServiceFlagsStorage storage(local_state());
    const int wanted = value.GetInt();
    if (entry->type == FeatureEntry::SINGLE_VALUE) {
      about_flags::SetFeatureEntryEnabled(&storage, entry->internal_name,
                                          wanted != 0);
    } else if (entry->type == FeatureEntry::MULTI_VALUE) {
      if (wanted >= 0 && wanted < entry->NumOptions()) {
        about_flags::SetFeatureEntryEnabled(
            &storage, entry->NameForOption(wanted), true);
      }
    } else if (IsFeature(*entry)) {
      // Back to Default when that gives what was asked for, so the flag
      // leaves chrome://flags' list of changes.
      const bool on_by_default = OnByDefault(*entry);
      const int option = (wanted != 0) == on_by_default ? 0
                         : wanted != 0                  ? 1
                                       : entry->NumOptions() - 1;
      about_flags::SetFeatureEntryEnabled(
          &storage, entry->NameForOption(option), true);
    }
    storage.CommitPendingWrites();
    changed().Run();
    return true;
  }

 private:
  // The flags Stead was launched with: the first look at them, which comes
  // before anyone can change them here.
  static const std::set<std::string>& Launched() {
    static const base::NoDestructor<std::set<std::string>> launched([] {
      flags_ui::PrefServiceFlagsStorage storage(
          g_browser_process->local_state());
      return storage.GetFlags();
    }());
    return *launched;
  }
};

}  // namespace

std::unique_ptr<Section> MakeFlags(Profile* profile,
                                   base::RepeatingClosure changed,
                                   Section::Emit emit) {
  return std::make_unique<Flags>(profile, std::move(changed), std::move(emit));
}

}  // namespace stead::settings
