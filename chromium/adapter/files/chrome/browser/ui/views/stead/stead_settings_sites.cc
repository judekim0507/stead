// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Site settings: what sites may do by default, permission by permission, and
// the sites with their own allow or block.

#include <string>
#include <utility>

#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "chrome/common/pref_names.h"
#include "components/content_settings/core/browser/content_settings_info.h"
#include "components/content_settings/core/browser/content_settings_observer.h"
#include "components/content_settings/core/browser/content_settings_registry.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/content_settings/core/common/content_settings.h"
#include "components/content_settings/core/common/content_settings_pattern.h"
#include "components/content_settings/core/common/content_settings_types.h"
#include "components/content_settings/core/common/content_settings_utils.h"
#include "components/component_updater/component_updater_service.h"
#include "components/component_updater/pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/update_client/update_client_errors.h"
#include "components/url_formatter/url_fixer.h"
#include "net/base/registry_controlled_domains/registry_controlled_domain.h"
#include "url/gurl.h"
#include "url/origin.h"

namespace stead::settings {

namespace {

// The permissions the window lists, by its name for each. The window knows
// their titles, symbols and which choices each default offers.
constexpr std::pair<std::string_view, ContentSettingsType> kTypes[] = {
    {"location", ContentSettingsType::GEOLOCATION},
    {"camera", ContentSettingsType::MEDIASTREAM_CAMERA},
    {"microphone", ContentSettingsType::MEDIASTREAM_MIC},
    {"notifications", ContentSettingsType::NOTIFICATIONS},
    {"javascript", ContentSettingsType::JAVASCRIPT},
    {"images", ContentSettingsType::IMAGES},
    {"popups", ContentSettingsType::POPUPS},
    {"sound", ContentSettingsType::SOUND},
    {"downloads", ContentSettingsType::AUTOMATIC_DOWNLOADS},
    {"clipboard", ContentSettingsType::CLIPBOARD_READ_WRITE},
    {"sensors", ContentSettingsType::SENSORS},
    {"midi", ContentSettingsType::MIDI_SYSEX},
    {"usb", ContentSettingsType::USB_GUARD},
    {"serial", ContentSettingsType::SERIAL_GUARD},
    {"hid", ContentSettingsType::HID_GUARD},
    {"bluetooth", ContentSettingsType::BLUETOOTH_GUARD},
    {"file_editing", ContentSettingsType::FILE_SYSTEM_WRITE_GUARD},
    {"background_sync", ContentSettingsType::BACKGROUND_SYNC},
    {"window_management", ContentSettingsType::WINDOW_MANAGEMENT},
    {"fonts", ContentSettingsType::LOCAL_FONTS},
    {"ads", ContentSettingsType::ADS},
    {"idle", ContentSettingsType::IDLE_DETECTION},
    {"payment_handlers", ContentSettingsType::PAYMENT_HANDLER},
    {"v8_optimizer", ContentSettingsType::JAVASCRIPT_OPTIMIZER},
    {"sign_in", ContentSettingsType::FEDERATED_IDENTITY_API},
    {"local_network", ContentSettingsType::LOCAL_NETWORK_ACCESS},
    {"vr", ContentSettingsType::VR},
    {"ar", ContentSettingsType::AR},
    {"auto_pip", ContentSettingsType::AUTO_PICTURE_IN_PICTURE},
    {"keyboard_lock", ContentSettingsType::KEYBOARD_LOCK},
    {"pointer_lock", ContentSettingsType::POINTER_LOCK},
    {"insecure_content", ContentSettingsType::MIXEDSCRIPT},
    {"cookies", ContentSettingsType::COOKIES},
    {"storage_access", ContentSettingsType::STORAGE_ACCESS},
    {"auto_fullscreen", ContentSettingsType::AUTOMATIC_FULLSCREEN},
    {"web_printing", ContentSettingsType::WEB_PRINTING},
    {"hand_tracking", ContentSettingsType::HAND_TRACKING},
    {"surface_control", ContentSettingsType::CAPTURED_SURFACE_CONTROL},
    {"web_apps", ContentSettingsType::WEB_APP_INSTALLATION},
};

constexpr BooleanPref kBooleans[] = {
    {"pdf_external", prefs::kPluginsAlwaysOpenPdfExternally},
    {"protected_content", prefs::kEnableEncryptedMedia},
    {"revoke_unused", "safety_hub.unused_site_permissions_revocation.enabled"},
};

// Google's Widevine module, which plays copy-protected media. Stead fetches
// it from Google only when asked; see component_updater_service.cc.
constexpr char kWidevineId[] = "oimompecagnajdejgnnjijobebaeigek";

const char* Name(ContentSetting setting) {
  switch (setting) {
    case CONTENT_SETTING_ALLOW:
      return "allow";
    case CONTENT_SETTING_BLOCK:
      return "block";
    case CONTENT_SETTING_ASK:
      return "ask";
    case CONTENT_SETTING_SESSION_ONLY:
      return "session";
    default:
      return "default";
  }
}

std::optional<ContentSetting> Parse(std::string_view name) {
  if (name == "allow") return CONTENT_SETTING_ALLOW;
  if (name == "block") return CONTENT_SETTING_BLOCK;
  if (name == "ask") return CONTENT_SETTING_ASK;
  if (name == "session") return CONTENT_SETTING_SESSION_ONLY;
  if (name == "default") return CONTENT_SETTING_DEFAULT;
  return std::nullopt;
}

const content_settings::ContentSettingsInfo* Info(ContentSettingsType type) {
  return content_settings::ContentSettingsRegistry::GetInstance()->Get(type);
}

std::optional<ContentSettingsType> Find(const base::DictValue& fields) {
  const std::string* key = fields.FindString("type");
  if (!key) {
    return std::nullopt;
  }
  for (const auto& [name, type] : kTypes) {
    if (name == *key && Info(type)) {
      return type;
    }
  }
  return std::nullopt;
}

class Sites : public Section, public content_settings::Observer {
 public:
  Sites(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)),
        map_(HostContentSettingsMapFactory::GetForProfile(profile)) {
    observation_.Observe(map_.get());
    Watch({prefs::kPluginsAlwaysOpenPdfExternally, prefs::kEnableEncryptedMedia,
           "safety_hub.unused_site_permissions_revocation.enabled"});
    WatchLocal({prefs::kSteadWidevineAllowed});
  }

  bool Set(std::string_view key, const base::Value& value) override {
    return SetBoolean(prefs(), kBooleans, key, value);
  }

  // content_settings::Observer:
  void OnContentSettingChanged(const ContentSettingsPattern&,
                               const ContentSettingsPattern&,
                               ContentSettingsTypeSet) override {
    changed().Run();
  }

  void Add(base::DictValue& out) override {
    base::ListValue sites;
    for (const auto& [name, type] : kTypes) {
      const content_settings::ContentSettingsInfo* info = Info(type);
      if (!info) {
        continue;
      }
      content_settings::ProviderType provider;
      const ContentSetting setting =
          map_->GetDefaultContentSetting(type, &provider);
      base::ListValue exceptions;
      for (const ContentSettingPatternSource& rule :
           map_->GetSettingsForOneType(type)) {
        if (rule.incognito || rule.primary_pattern.MatchesAllHosts() ||
            rule.source != content_settings::ProviderType::kPrefProvider) {
          continue;
        }
        exceptions.Append(
            base::DictValue()
                .Set("pattern", rule.primary_pattern.ToString())
                .Set("secondary", rule.secondary_pattern.ToString())
                .Set("value", Name(rule.GetContentSetting())));
      }
      sites.Append(base::DictValue()
                    .Set("id", name)
                    .Set("default", Name(setting))
                    .Set("managed",
                         provider != content_settings::ProviderType::kDefaultProvider &&
                             provider != content_settings::ProviderType::kPrefProvider)
                    .Set("exceptions", std::move(exceptions)));
    }
    out.Set("sites", std::move(sites));
    AddBooleans(prefs(), kBooleans, out);
    out.Set("widevine_version", WidevineVersion());
    out.Set("widevine_installing", installing_);
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "site_origin") {
      Origin(value, reply);
      return true;
    }
    if (name == "site_origin_set") {
      OriginSet(value, reply);
      return true;
    }
    if (name == "widevine_install") {
      InstallWidevine();
      return true;
    }
    if (name != "site_default" && name != "site_set") {
      return false;
    }
    const base::DictValue* fields = value.GetIfDict();
    const std::optional<ContentSettingsType> type =
        fields ? Find(*fields) : std::nullopt;
    const std::string* choice = fields ? fields->FindString("value") : nullptr;
    const std::optional<ContentSetting> setting =
        choice ? Parse(*choice) : std::nullopt;
    if (!type || !setting) {
      Fail(reply, "Missing fields.");
      return true;
    }
    if (name == "site_default") {
      if (*setting == CONTENT_SETTING_DEFAULT ||
          !Info(*type)->IsDefaultSettingValid(*setting)) {
        Fail(reply, "Not a choice for this permission.");
      } else {
        map_->SetDefaultContentSetting(*type, *setting);
      }
      return true;
    }
    // site_set: a site of its own, or "default" to forget it.
    const std::string* site = fields->FindString("pattern");
    const std::string* secondary = fields->FindString("secondary");
    ContentSettingsPattern primary =
        site ? ContentSettingsPattern::FromString(*site)
             : ContentSettingsPattern();
    if (!primary.IsValid() || primary.MatchesAllHosts()) {
      Fail(reply, "Enter a site, like example.com.");
      return true;
    }
    if (*setting != CONTENT_SETTING_DEFAULT &&
        !Info(*type)->IsSettingValid(*setting)) {
      Fail(reply, "Not a choice for this permission.");
      return true;
    }
    map_->SetContentSettingCustomScope(
        primary,
        secondary ? ContentSettingsPattern::FromString(*secondary)
                  : ContentSettingsPattern::Wildcard(),
        *type, *setting);
    return true;
  }

 private:
  // The installed Widevine version, or "" when there is none yet.
  static std::string WidevineVersion() {
    component_updater::ComponentUpdateService* updater =
        g_browser_process->component_updater();
    if (!updater) {
      return std::string();
    }
    for (const component_updater::ComponentInfo& info :
         updater->GetComponents()) {
      if (info.id == kWidevineId && info.version.IsValid() &&
          info.version.components()[0] > 0) {
        return info.version.GetString();
      }
    }
    return std::string();
  }

  // Lets the updater fetch Widevine from Google, from now on, and fetches it.
  void InstallWidevine() {
    component_updater::ComponentUpdateService* updater =
        g_browser_process->component_updater();
    if (!updater || installing_) {
      return;
    }
    local_state()->SetBoolean(prefs::kSteadWidevineAllowed, true);
    installing_ = true;
    changed().Run();
    component_updater::SteadFetchWidevine(
        updater,
        base::BindOnce(&Sites::OnWidevine, weak_factory_.GetWeakPtr()));
  }

  void OnWidevine(update_client::Error error) {
    installing_ = false;
    const bool ok = !WidevineVersion().empty();
    emit().Run(base::DictValue()
                   .Set("event", "widevine_installed")
                   .Set("ok", ok)
                   .Set("error", static_cast<int>(error)));
    changed().Run();
  }

  // "example.com" or "https://example.com/page" to its origin's URL.
  static GURL OriginURL(const base::Value& value) {
    const base::DictValue* dict = value.GetIfDict();
    const std::string* text =
        value.is_string() ? &value.GetString()
                          : (dict ? dict->FindString("origin") : nullptr);
    if (!text) {
      return GURL();
    }
    const GURL url = url_formatter::FixupURL(*text, std::string());
    if (!url.is_valid() || !url.SchemeIsHTTPOrHTTPS()) {
      return GURL();
    }
    return url::Origin::Create(url).GetURL();
  }

  // Every permission for one origin: its own choice, or "default", and what
  // it gets in the end.
  void Origin(const base::Value& value, base::DictValue& reply) {
    const GURL url = OriginURL(value);
    if (!url.is_valid()) {
      Fail(reply, "That isn’t a website.");
      return;
    }
    base::ListValue permissions;
    for (const auto& [name, type] : kTypes) {
      if (!Info(type)) {
        continue;
      }
      content_settings::SettingInfo info;
      const ContentSetting effective =
          content_settings::ValueToContentSetting(
              map_->GetWebsiteSetting(url, url, type, &info));
      const bool own =
          info.source == content_settings::SettingSource::kUser &&
          !info.primary_pattern.MatchesAllHosts();
      permissions.Append(base::DictValue()
                             .Set("id", name)
                             .Set("value", own ? Name(effective) : "default")
                             .Set("effective", Name(effective)));
    }
    const std::string host(url.host());
    std::string domain = net::registry_controlled_domains::GetDomainAndRegistry(
        host, net::registry_controlled_domains::INCLUDE_PRIVATE_REGISTRIES);
    reply.Set("origin", url::Origin::Create(url).Serialize());
    reply.Set("host", host);
    reply.Set("domain", domain.empty() ? host : domain);
    reply.Set("permissions", std::move(permissions));
  }

  // {"origin", "type", "value"}: "default" forgets the origin's own choice,
  // whatever pattern it was made with.
  void OriginSet(const base::Value& value, base::DictValue& reply) {
    const GURL url = OriginURL(value);
    const base::DictValue* fields = value.GetIfDict();
    const std::optional<ContentSettingsType> type =
        fields ? Find(*fields) : std::nullopt;
    const std::string* choice = fields ? fields->FindString("value") : nullptr;
    const std::optional<ContentSetting> setting =
        choice ? Parse(*choice) : std::nullopt;
    if (!url.is_valid() || !type || !setting) {
      Fail(reply, "Missing fields.");
      return;
    }
    if (*setting == CONTENT_SETTING_DEFAULT) {
      content_settings::SettingInfo info;
      map_->GetWebsiteSetting(url, url, *type, &info);
      if (info.source == content_settings::SettingSource::kUser &&
          !info.primary_pattern.MatchesAllHosts()) {
        map_->SetContentSettingCustomScope(info.primary_pattern,
                                           info.secondary_pattern, *type,
                                           CONTENT_SETTING_DEFAULT);
      }
      map_->SetContentSettingDefaultScope(url, url, *type,
                                          CONTENT_SETTING_DEFAULT);
      return;
    }
    if (!Info(*type)->IsSettingValid(*setting)) {
      Fail(reply, "Not a choice for this permission.");
      return;
    }
    map_->SetContentSettingDefaultScope(url, url, *type, *setting);
  }

  raw_ptr<HostContentSettingsMap> map_;
  base::ScopedObservation<HostContentSettingsMap, content_settings::Observer>
      observation_{this};
  bool installing_ = false;
  base::WeakPtrFactory<Sites> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Section> MakeSites(Profile* profile,
                                   base::RepeatingClosure changed,
                                   Section::Emit emit) {
  return std::make_unique<Sites>(profile, std::move(changed),
                                 std::move(emit));
}

}  // namespace stead::settings
