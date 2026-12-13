// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Extensions: what's installed, turning each on or off, removing them, and
// each one's details: site access, incognito, file access, permissions. With
// developer mode on, unpacked extensions load and reload here too, and each
// one's errors show with its details.

#include <algorithm>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/strings/string_util.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/extensions/commands/command_service.h"
#include "chrome/browser/extensions/error_console/error_console.h"
#include "chrome/browser/extensions/extension_tab_util.h"
#include "chrome/browser/extensions/extension_util.h"
#include "chrome/browser/extensions/updater/extension_updater.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface_iterator.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "extensions/browser/disable_reason.h"
#include "extensions/browser/error_map.h"
#include "extensions/browser/extension_error.h"
#include "extensions/browser/extension_registrar.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "extensions/browser/extension_system.h"
#include "extensions/browser/extension_util.h"
#include "extensions/browser/management_policy.h"
#include "extensions/browser/permissions/scripting_permissions_modifier.h"
#include "extensions/browser/permissions_manager.h"
#include "extensions/browser/ui_util.h"
#include "extensions/browser/uninstall_reason.h"
#include "extensions/browser/unpacked_installer.h"
#include "extensions/browser/updater/extension_downloader_types.h"
#include "extensions/common/api/extension_action/action_info.h"
#include "extensions/common/command.h"
#include "extensions/common/extension.h"
#include "extensions/common/extension_set.h"
#include "extensions/common/icons/extension_icon_set.h"
#include "extensions/common/manifest_handlers/description_info.h"
#include "extensions/common/manifest_handlers/icons_handler.h"
#include "extensions/common/manifest_handlers/manifest_url_handlers.h"
#include "extensions/common/manifest_handlers/options_page_info.h"
#include "extensions/common/permissions/permission_message.h"
#include "extensions/common/permissions/permission_set.h"
#include "extensions/common/permissions/permissions_data.h"
#include "ui/base/accelerators/command.h"
#include "ui/events/keycodes/keyboard_codes.h"

namespace stead::settings {

namespace {

using extensions::Extension;
using extensions::ExtensionRegistry;

class Extensions : public Section,
                   public extensions::ExtensionRegistryObserver,
                   public extensions::ErrorConsole::Observer {
 public:
  Extensions(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)),
        registry_(ExtensionRegistry::Get(profile)),
        errors_(extensions::ErrorConsole::Get(profile)) {
    observation_.Observe(registry_.get());
    if (errors_) {
      errors_observation_.Observe(errors_.get());
    }
    Watch({prefs::kExtensionsUIDeveloperMode});
  }

  // extensions::ErrorConsole::Observer:
  void OnErrorAdded(const extensions::ExtensionError*) override {
    changed().Run();
  }
  void OnErrorsRemoved(const std::set<std::string>&) override {
    changed().Run();
  }
  void OnErrorConsoleDestroyed() override {
    errors_observation_.Reset();
    errors_ = nullptr;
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
      base::DictValue item = Details(*extension);
      item.Merge(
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
      list.Append(std::move(item));
    }
    out.Set("extensions", std::move(list));
    out.Set("developer_mode",
            prefs()->GetBoolean(prefs::kExtensionsUIDeveloperMode));
    out.Set("extensions_updating", updating_);
  }

  bool Set(std::string_view key, const base::Value& value) override {
    if (key == "developer_mode" && value.is_bool()) {
      prefs()->SetBoolean(prefs::kExtensionsUIDeveloperMode, value.GetBool());
      return true;
    }
    return false;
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
    } else if (name == "extension_load") {
      LoadUnpacked(value, reply);
    } else if (name == "extensions_update") {
      UpdateNow(reply);
    } else if (name.starts_with("extension_")) {
      Edit(name, value, reply);
    } else {
      return false;
    }
    return true;
  }

 private:
  base::DictValue Details(const Extension& extension) const {
    auto* permissions = extensions::PermissionsManager::Get(profile());
    std::string access = "none";
    base::ListValue sites;
    if (permissions->CanAffectExtension(extension)) {
      if (permissions->HasWithheldHostPermissions(extension)) {
        access = "click";
        std::unique_ptr<extensions::PermissionSet> granted =
            permissions->GetRuntimePermissionsFromPrefs(extension);
        if (granted) {
          for (const std::string& site :
               granted->explicit_hosts().ToStringVector()) {
            sites.Append(site);
          }
        }
      } else {
        access = "all";
      }
    }
    base::ListValue messages;
    for (const extensions::PermissionMessage& message :
         extension.permissions_data()->GetPermissionMessages()) {
      messages.Append(message.message());
    }
    const bool unpacked =
        extensions::Manifest::IsUnpackedLocation(extension.location());
    return base::DictValue()
        .Set("commands", Commands(extension.id()))
        .Set("errors", Errors(extension.id()))
        .Set("site_access", access)
        .Set("sites", std::move(sites))
        .Set("permissions", std::move(messages))
        .Set("incognito",
             extensions::util::IsIncognitoEnabled(extension.id(), profile()))
        .Set("can_incognito", extensions::util::CanBeIncognitoEnabled(&extension))
        .Set("file_access",
             extensions::util::AllowFileAccess(extension.id(), profile()))
        .Set("wants_file_access", extension.wants_file_access())
        .Set("options",
             extensions::OptionsPageInfo::HasOptionsPage(&extension))
        .Set("unpacked", unpacked)
        .Set("path", unpacked ? extension.path().value() : std::string())
        .Set("web_store",
             extensions::ManifestURL::UpdatesFromGallery(&extension));
  }

  // Its keyboard shortcuts, as chrome://extensions/shortcuts lists them:
  // opening its action first, then its named commands.
  // What the error console caught, newest first: manifest problems always,
  // and with developer mode on, what its pages and workers logged.
  base::ListValue Errors(const extensions::ExtensionId& id) const {
    base::ListValue list;
    if (!errors_) {
      return list;
    }
    const extensions::ErrorList& errors = errors_->GetErrorsForExtension(id);
    for (auto it = errors.rbegin(); it != errors.rend() && list.size() < 50;
         ++it) {
      const extensions::ExtensionError& error = **it;
      const char* level = error.level() >= logging::LOGGING_ERROR ? "error"
                          : error.level() == logging::LOGGING_WARNING
                              ? "warning"
                              : "info";
      base::DictValue item =
          base::DictValue()
              .Set("id", error.id())
              .Set("level", level)
              .Set("message", base::UTF16ToUTF8(error.message()))
              .Set("source", base::UTF16ToUTF8(error.source()))
              .Set("count", static_cast<int>(error.occurrences()));
      base::ListValue stack;
      if (error.type() == extensions::ExtensionError::Type::kRuntimeError) {
        const auto& runtime =
            static_cast<const extensions::RuntimeError&>(error);
        item.Set("context", runtime.context_url().spec());
        for (const extensions::StackFrame& frame : runtime.stack_trace()) {
          stack.Append(
              base::DictValue()
                  .Set("function", base::UTF16ToUTF8(frame.function))
                  .Set("source", base::UTF16ToUTF8(frame.source))
                  .Set("line", static_cast<int>(frame.line_number))
                  .Set("column", static_cast<int>(frame.column_number)));
        }
      } else if (error.type() ==
                 extensions::ExtensionError::Type::kManifestError) {
        const auto& manifest =
            static_cast<const extensions::ManifestError&>(error);
        item.Set("context", manifest.manifest_key());
      }
      if (!item.FindString("context")) {
        item.Set("context", std::string());
      }
      item.Set("stack", std::move(stack));
      list.Append(std::move(item));
    }
    return list;
  }

  base::ListValue Commands(const extensions::ExtensionId& id) const {
    auto* service = extensions::CommandService::Get(profile());
    base::ListValue out;
    if (!service) {
      return out;
    }
    auto describe = [](const ui::Command& command, bool active,
                       bool action) {
      return base::DictValue()
          .Set("name", command.command_name())
          .Set("description",
               action ? std::string("Open the extension")
                      : base::UTF16ToUTF8(command.description()))
          .Set("shortcut",
               active ? base::UTF16ToUTF8(
                            command.accelerator().GetShortcutText())
                      : std::string())
          .Set("global", command.global());
    };
    for (auto type : {extensions::ActionInfo::Type::kBrowser,
                      extensions::ActionInfo::Type::kPage,
                      extensions::ActionInfo::Type::kAction}) {
      bool active = false;
      extensions::Command command;
      if (service->GetExtensionActionCommand(
              id, type, extensions::CommandService::ALL, &command, &active)) {
        out.Append(describe(command, active, true));
      }
    }
    ui::CommandMap named;
    if (service->GetNamedCommands(id, extensions::CommandService::ALL,
                                  extensions::CommandService::ANY_SCOPE,
                                  &named)) {
      for (auto& [name, command] : named) {
        // As Chromium's own page does: the live key, the manifest's words.
        extensions::Command live = service->FindCommandByName(id, name);
        command.set_accelerator(live.accelerator());
        command.set_global(live.global());
        out.Append(describe(
            command, command.accelerator().key_code() != ui::VKEY_UNKNOWN,
            false));
      }
    }
    return out;
  }

  // extension_incognito / extension_file_access {id, on};
  // extension_site_access {id, access: "all" | "click"};
  // extension_site_remove {id, site}; extension_options and
  // extension_reload take the id.
  void Edit(std::string_view name,
            const base::Value& value,
            base::DictValue& reply) {
    const std::string* id = value.is_string() ? &value.GetString()
                            : value.is_dict() ? value.GetDict().FindString("id")
                                              : nullptr;
    const Extension* extension =
        id ? registry_->GetInstalledExtension(*id) : nullptr;
    if (!extension) {
      Fail(reply, "That extension is gone.");
      return;
    }
    const base::DictValue* dict = value.GetIfDict();
    const std::optional<bool> on =
        dict ? dict->FindBool("on") : std::optional<bool>();
    auto* permissions = extensions::PermissionsManager::Get(profile());
    if (name == "extension_options") {
      BrowserWindowInterface* browser = LastBrowser();
      if (!browser ||
          !extensions::ExtensionTabUtil::OpenOptionsPage(extension, browser)) {
        Fail(reply, "This extension has no options.");
      }
      return;
    }
    if (name == "extension_reload") {
      extensions::ExtensionRegistrar::Get(profile())->ReloadExtension(*id);
      return;
    }
    // extension_errors_clear {id, error?}: one error, or all of them.
    if (name == "extension_errors_clear") {
      if (!errors_) {
        return;
      }
      const std::optional<int> error =
          dict ? dict->FindInt("error") : std::optional<int>();
      errors_->RemoveErrors(
          error ? extensions::ErrorMap::Filter::ErrorsForExtensionWithIds(
                      *id, {*error})
                : extensions::ErrorMap::Filter::ErrorsForExtension(*id));
      return;
    }
    // {id, name, keys}: "Command+Shift+Y" as Chromium spells it, or "" for
    // none. {id, name, global} for whether it works outside Stead.
    if (name == "extension_shortcut" && dict) {
      auto* service = extensions::CommandService::Get(profile());
      const std::string* command = dict->FindString("name");
      const std::string* keys = dict->FindString("keys");
      const std::optional<bool> global = dict->FindBool("global");
      if (!service || !command) {
        Fail(reply, "Missing fields.");
        return;
      }
      if (keys && keys->empty()) {
        service->RemoveKeybindingPrefs(*id, *command);
      } else if (keys) {
        if (ui::Command::StringToAccelerator(*keys).key_code() ==
            ui::VKEY_UNKNOWN) {
          Fail(reply, "Use a letter, number or key with ⌘, ⌃ or ⌥.");
          return;
        }
        const ui::Accelerator wanted = ui::Command::StringToAccelerator(*keys);
        service->UpdateKeybindingPrefs(*id, *command, *keys);
        // Chromium drops keys it won't bind, like ⌃⌥ together, without a word.
        if (service->FindCommandByName(*id, *command).accelerator() != wanted) {
          Fail(reply, "Stead can’t use that shortcut. Try another.");
          return;
        }
      }
      if (global) {
        service->SetScope(*id, *command, *global);
      }
      changed().Run();
      return;
    }
    if (!Policy()->UserMayModifySettings(extension, nullptr)) {
      Fail(reply, "Your organization manages this extension.");
      return;
    }
    if (name == "extension_incognito" && on) {
      extensions::util::SetIsIncognitoEnabled(*id, profile(), *on);
    } else if (name == "extension_file_access" && on) {
      extensions::util::SetAllowFileAccess(*id, profile(), *on);
    } else if (name == "extension_site_access" && dict &&
               permissions->CanAffectExtension(*extension)) {
      const std::string* access = dict->FindString("access");
      extensions::ScriptingPermissionsModifier(profile(), extension)
          .SetWithholdHostPermissions(access && *access == "click");
    } else if (name == "extension_site_remove" && dict &&
               permissions->CanAffectExtension(*extension)) {
      const std::string* site = dict->FindString("site");
      URLPattern pattern(Extension::kValidHostPermissionSchemes);
      if (!site ||
          pattern.Parse(*site) != URLPattern::ParseResult::kSuccess) {
        Fail(reply, "That site is gone.");
        return;
      }
      extensions::ScriptingPermissionsModifier(profile(), extension)
          .RemoveHostPermissions(pattern, base::DoNothing());
    } else {
      Fail(reply, "Stead doesn’t know that.");
      return;
    }
    changed().Run();
  }

  void LoadUnpacked(const base::Value& value, base::DictValue& reply) {
    if (!prefs()->GetBoolean(prefs::kExtensionsUIDeveloperMode)) {
      Fail(reply, "Turn on developer mode first.");
      return;
    }
    if (!value.is_string() || value.GetString().empty()) {
      Fail(reply, "Choose the extension’s folder.");
      return;
    }
    scoped_refptr<extensions::UnpackedInstaller> installer =
        extensions::UnpackedInstaller::Create(profile());
    installer->set_be_noisy_on_failure(false);
    installer->set_completion_callback(base::BindOnce(
        [](base::WeakPtr<Extensions> self, const Extension* extension,
           const base::FilePath&, const std::u16string& error) {
          if (self && !error.empty()) {
            self->emit().Run(base::DictValue()
                                 .Set("event", "extension_load_failed")
                                 .Set("error", error));
          }
        },
        weak_factory_.GetWeakPtr()));
    installer->Load(base::FilePath(value.GetString()));
  }

  BrowserWindowInterface* LastBrowser() const {
    BrowserWindowInterface* found = nullptr;
    ForEachCurrentBrowserWindowInterfaceOrderedByActivation(
        [&](BrowserWindowInterface* browser) {
          if (!found && browser->GetProfile() == profile() &&
              browser->GetType() == BrowserWindowInterface::TYPE_NORMAL) {
            found = browser;
          }
          return !found;
        });
    return found;
  }

  extensions::ManagementPolicy* Policy() const {
    return extensions::ExtensionSystem::Get(profile())->management_policy();
  }

  raw_ptr<ExtensionRegistry> registry_;
  base::ScopedObservation<ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      observation_{this};
  raw_ptr<extensions::ErrorConsole> errors_;
  base::ScopedObservation<extensions::ErrorConsole,
                          extensions::ErrorConsole::Observer>
      errors_observation_{this};
  // Checking every extension for an update now, as Chromium's own Update
  // button does, and installing what it finds at once.
  void UpdateNow(base::DictValue& reply) {
    extensions::ExtensionUpdater* updater =
        extensions::ExtensionUpdater::Get(profile());
    if (!updater || !updater->enabled()) {
      Fail(reply, "Extensions can’t be updated here.");
      return;
    }
    if (updating_) {
      return;
    }
    updating_ = true;
    changed().Run();
    extensions::ExtensionUpdater::CheckParams params;
    params.fetch_priority = extensions::DownloadFetchPriority::kForeground;
    params.install_immediately = true;
    const int check = ++checks_;
    params.callback =
        base::BindOnce(&Extensions::OnUpdated, weak_factory_.GetWeakPtr(), check);
    updater->CheckNow(std::move(params));
    // A server that never answers is retried for a long while; the window
    // stops waiting after a minute.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE,
        base::BindOnce(&Extensions::OnUpdated, weak_factory_.GetWeakPtr(),
                       check),
        base::Minutes(1));
  }

  void OnUpdated(int check) {
    if (!updating_ || check != checks_) {
      return;
    }
    updating_ = false;
    changed().Run();
    emit().Run(base::DictValue().Set("event", "extensions_updated"));
  }

  bool updating_ = false;
  int checks_ = 0;
  base::WeakPtrFactory<Extensions> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Section> MakeExtensions(Profile* profile,
                                        base::RepeatingClosure changed,
                                        Section::Emit emit) {
  return std::make_unique<Extensions>(profile, std::move(changed),
                                      std::move(emit));
}

}  // namespace stead::settings
