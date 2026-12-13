// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Extensions: what's installed, turning each on or off, and removing them.

#include <algorithm>
#include <string>
#include <utility>
#include <vector>

#include "base/scoped_observation.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "extensions/browser/disable_reason.h"
#include "extensions/browser/extension_registrar.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "extensions/browser/extension_system.h"
#include "extensions/browser/management_policy.h"
#include "extensions/browser/ui_util.h"
#include "extensions/browser/uninstall_reason.h"
#include "extensions/common/extension.h"
#include "extensions/common/extension_set.h"
#include "extensions/common/icons/extension_icon_set.h"
#include "extensions/common/manifest_handlers/description_info.h"
#include "extensions/common/manifest_handlers/icons_handler.h"

namespace stead::settings {

namespace {

using extensions::Extension;
using extensions::ExtensionRegistry;

class Extensions : public Section,
                   public extensions::ExtensionRegistryObserver {
 public:
  Extensions(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)),
        registry_(ExtensionRegistry::Get(profile)) {
    observation_.Observe(registry_.get());
  }

  // extensions::ExtensionRegistryObserver:
  void OnExtensionLoaded(content::BrowserContext*, const Extension*) override {
    changed().Run();
  }
  void OnExtensionUnloaded(content::BrowserContext*,
                           const Extension*,
                           extensions::UnloadedExtensionReason) override {
    changed().Run();
  }
  void OnExtensionUninstalled(content::BrowserContext*,
                              const Extension*,
                              extensions::UninstallReason) override {
    changed().Run();
  }
  void OnShutdown(ExtensionRegistry*) override { observation_.Reset(); }

  void Add(base::DictValue& out) override {
    extensions::ManagementPolicy* policy = Policy();
    std::vector<const Extension*> shown;
    const extensions::ExtensionSet installed =
        registry_->GenerateInstalledExtensionsSet(
            ExtensionRegistry::ENABLED | ExtensionRegistry::DISABLED |
            ExtensionRegistry::TERMINATED);
    for (const auto& extension : installed) {
      if (extensions::ui_util::ShouldDisplayInExtensionSettings(*extension)) {
        shown.push_back(extension.get());
      }
    }
    std::ranges::sort(shown, {}, [](const Extension* extension) {
      return base::ToLowerASCII(extension->name());
    });

    base::ListValue list;
    for (const Extension* extension : shown) {
      const ExtensionIconSet& icons = extensions::IconsInfo::GetIcons(extension);
      std::string icon = icons.Get(64, ExtensionIconSet::Match::kBigger);
      if (icon.empty()) {
        icon = icons.Get(64, ExtensionIconSet::Match::kSmaller);
      }
      list.Append(
          base::DictValue()
              .Set("id", extension->id())
              .Set("name", extension->name())
              .Set("version", extension->VersionString())
              .Set("description",
                   extensions::DescriptionInfo::GetDescription(*extension))
              .Set("icon", icon.empty()
                               ? std::string()
                               : extension->path().AppendASCII(icon).value())
              .Set("enabled",
                   registry_->enabled_extensions().Contains(extension->id()))
              .Set("removable",
                   policy->UserMayModifySettings(extension, nullptr) &&
                       !policy->MustRemainInstalled(extension, nullptr)));
    }
    out.Set("extensions", std::move(list));
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "remove_extension" && value.is_string()) {
      // The window has already asked the person to confirm.
      const std::string& id = value.GetString();
      const Extension* extension = registry_->GetInstalledExtension(id);
      if (!extension || Policy()->MustRemainInstalled(extension, nullptr)) {
        Fail(reply, "This extension can’t be removed.");
        return true;
      }
      std::u16string error;
      if (!extensions::ExtensionRegistrar::Get(profile())->UninstallExtension(
              id, extensions::UNINSTALL_REASON_USER_INITIATED, &error)) {
        Fail(reply, base::UTF16ToUTF8(error));
      }
    } else if (name == "extension_enabled" && value.is_dict()) {
      const std::string* id = value.GetDict().FindString("id");
      const std::optional<bool> enabled = value.GetDict().FindBool("enabled");
      const Extension* extension =
          id ? registry_->GetInstalledExtension(*id) : nullptr;
      if (!extension || !enabled ||
          !Policy()->UserMayModifySettings(extension, nullptr)) {
        Fail(reply, "This extension can’t be changed.");
        return true;
      }
      auto* registrar = extensions::ExtensionRegistrar::Get(profile());
      if (*enabled) {
        registrar->EnableExtension(*id);
      } else if (!Policy()->MustRemainEnabled(extension, nullptr)) {
        registrar->DisableExtension(
            *id, {extensions::disable_reason::DISABLE_USER_ACTION});
      }
    } else {
      return false;
    }
    return true;
  }

 private:
  extensions::ManagementPolicy* Policy() const {
    return extensions::ExtensionSystem::Get(profile())->management_policy();
  }

  raw_ptr<ExtensionRegistry> registry_;
  base::ScopedObservation<ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      observation_{this};
};

}  // namespace

std::unique_ptr<Section> MakeExtensions(Profile* profile,
                                        base::RepeatingClosure changed,
                                        Section::Emit emit) {
  return std::make_unique<Extensions>(profile, std::move(changed),
                                      std::move(emit));
}

}  // namespace stead::settings
