// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Privacy & Security: cookies, tracking, secure connections and DNS, and
// clearing browsing data.

#include <algorithm>
#include <memory>
#include <string>
#include <utility>

#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/time/time.h"
#include "chrome/browser/browsing_data/chrome_browsing_data_remover_constants.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/net/secure_dns_config.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "chrome/common/pref_names.h"
#include "components/browsing_data/core/browsing_data_utils.h"
#include "components/content_settings/core/browser/content_settings_observer.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/content_settings/core/common/content_settings.h"
#include "components/content_settings/core/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "content/public/browser/browser_context.h"
#include "content/public/browser/browsing_data_remover.h"

namespace stead::settings {

namespace {

constexpr BooleanPref kBooleans[] = {
    {"dnt", prefs::kEnableDoNotTrack},
    {"https_first", prefs::kHttpsOnlyModeEnabled},
};

// Reports back when a clear finishes, then deletes itself.
class ClearObserver : public content::BrowsingDataRemover::Observer {
 public:
  ClearObserver(content::BrowsingDataRemover* remover,
                base::OnceClosure done)
      : done_(std::move(done)) {
    observation_.Observe(remover);
  }

  void OnBrowsingDataRemoverDone(uint64_t failed_data_types) override {
    std::move(done_).Run();
    delete this;
  }

 private:
  base::OnceClosure done_;
  base::ScopedObservation<content::BrowsingDataRemover,
                          content::BrowsingDataRemover::Observer>
      observation_{this};
};

class Privacy : public Section, public content_settings::Observer {
 public:
  Privacy(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)),
        map_(HostContentSettingsMapFactory::GetForProfile(profile)) {
    Watch({prefs::kEnableDoNotTrack, prefs::kHttpsOnlyModeEnabled,
           prefs::kCookieControlsMode, prefs::kNetworkPredictionOptions});
    WatchLocal({prefs::kDnsOverHttpsMode, prefs::kDnsOverHttpsTemplates});
    observation_.Observe(map_.get());
  }

  ~Privacy() override = default;

  // content_settings::Observer:
  void OnContentSettingChanged(const ContentSettingsPattern&,
                               const ContentSettingsPattern&,
                               ContentSettingsTypeSet types) override {
    if (types.Contains(ContentSettingsType::COOKIES)) {
      changed().Run();
    }
  }

  void Add(base::DictValue& out) override {
    AddBooleans(prefs(), kBooleans, out);
    // 0: allow all, 1: block third-party, 2: block third-party in Incognito.
    out.Set("cookies", prefs()->GetInteger(prefs::kCookieControlsMode));
    // 2 is off; 0 and the retired 1 and 3 all preload.
    out.Set("preload",
            prefs()->GetInteger(prefs::kNetworkPredictionOptions) != 2);
    out.Set("clear_on_exit",
            map_->GetDefaultContentSetting(ContentSettingsType::COOKIES) ==
                CONTENT_SETTING_SESSION_ONLY);
    out.Set("secure_dns", local_state()->GetString(prefs::kDnsOverHttpsMode));
    out.Set("secure_dns_templates",
            local_state()->GetString(prefs::kDnsOverHttpsTemplates));
    out.Set("secure_dns_managed",
            local_state()->IsManagedPreference(prefs::kDnsOverHttpsMode));
  }

  bool Set(std::string_view key, const base::Value& value) override {
    if (SetBoolean(prefs(), kBooleans, key, value)) {
      return true;
    }
    if (key == "cookies" && value.is_int()) {
      SetInteger(prefs(), prefs::kCookieControlsMode, std::clamp(value.GetInt(), 0, 2));
    } else if (key == "preload" && value.is_bool()) {
      SetInteger(prefs(), prefs::kNetworkPredictionOptions,
                 value.GetBool() ? 0 : 2);
    } else if (key == "clear_on_exit" && value.is_bool()) {
      map_->SetDefaultContentSetting(ContentSettingsType::COOKIES,
                                     value.GetBool()
                                         ? CONTENT_SETTING_SESSION_ONLY
                                         : CONTENT_SETTING_ALLOW);
    } else if (key == "secure_dns" && value.is_string()) {
      const std::string& mode = value.GetString();
      if (mode == SecureDnsConfig::kModeOff ||
          mode == SecureDnsConfig::kModeAutomatic ||
          mode == SecureDnsConfig::kModeSecure) {
        SetString(local_state(), prefs::kDnsOverHttpsMode, mode);
      }
    } else if (key == "secure_dns_templates" && value.is_string()) {
      SetString(local_state(), prefs::kDnsOverHttpsTemplates,
                value.GetString());
    } else {
      return false;
    }
    return true;
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name != "clear_data") {
      return false;
    }
    const base::DictValue* what = value.GetIfDict();
    if (!what) {
      Fail(reply, "Missing fields.");
      return true;
    }
    namespace data = chrome_browsing_data_remover;
    using Remover = content::BrowsingDataRemover;
    uint64_t mask = 0;
    uint64_t origins = Remover::ORIGIN_TYPE_UNPROTECTED_WEB;
    if (what->FindBool("history").value_or(false)) {
      mask |= data::DATA_TYPE_HISTORY | Remover::DATA_TYPE_DOWNLOADS;
    }
    if (what->FindBool("cookies").value_or(false)) {
      mask |= data::DATA_TYPE_SITE_DATA;
      origins |= Remover::ORIGIN_TYPE_PROTECTED_WEB;
    }
    if (what->FindBool("cache").value_or(false)) {
      mask |= Remover::DATA_TYPE_CACHE;
    }
    if (what->FindBool("passwords").value_or(false)) {
      mask |= data::DATA_TYPE_PASSWORDS;
    }
    if (what->FindBool("autofill").value_or(false)) {
      mask |= data::DATA_TYPE_FORM_DATA;
    }
    if (what->FindBool("site_settings").value_or(false)) {
      mask |= data::DATA_TYPE_CONTENT_SETTINGS;
    }
    if (!mask) {
      Fail(reply, "Choose what to clear.");
      return true;
    }
    const std::string* range = what->FindString("range");
    using browsing_data::TimePeriod;
    TimePeriod period = TimePeriod::ALL_TIME;
    if (range) {
      if (*range == "hour") period = TimePeriod::LAST_HOUR;
      if (*range == "day") period = TimePeriod::LAST_DAY;
      if (*range == "week") period = TimePeriod::LAST_WEEK;
      if (*range == "month") period = TimePeriod::FOUR_WEEKS;
    }
    content::BrowsingDataRemover* remover =
        profile()->GetBrowsingDataRemover();
    auto* observer = new ClearObserver(
        remover, base::BindOnce(&Privacy::Cleared, weak_factory_.GetWeakPtr()));
    remover->RemoveAndReply(browsing_data::CalculateBeginDeleteTime(period),
                            base::Time::Max(), mask, origins, observer);
    return true;
  }

 private:
  void Cleared() { emit().Run(base::DictValue().Set("event", "cleared")); }

  raw_ptr<HostContentSettingsMap> map_;
  base::ScopedObservation<HostContentSettingsMap, content_settings::Observer>
      observation_{this};
  base::WeakPtrFactory<Privacy> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Section> MakePrivacy(Profile* profile,
                                     base::RepeatingClosure changed,
                                     Section::Emit emit) {
  return std::make_unique<Privacy>(profile, std::move(changed),
                                   std::move(emit));
}

}  // namespace stead::settings
