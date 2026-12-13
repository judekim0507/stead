// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Passwords & Autofill: whether Stead offers to save and fill, and the saved
// passwords themselves. Sites and usernames are in the snapshot; a password
// leaves only in the reply to "password_reveal", which the window asks for
// after the person proves who they are (Touch ID or the Mac's password).
// Each one is checked on this Mac, never against a server, for being weak or
// used on more than one site.

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/task/thread_pool.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/affiliations/affiliation_service_factory.h"
#include "chrome/browser/password_manager/factories/account_password_store_factory.h"
#include "chrome/browser/password_manager/factories/profile_password_store_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "components/keyed_service/core/service_access_type.h"
#include "components/password_manager/core/browser/export/password_csv_writer.h"
#include "components/password_manager/core/browser/form_parsing/form_data_parser.h"
#include "components/password_manager/core/browser/import/import_results.h"
#include "components/password_manager/core/browser/import/password_importer.h"
#include "components/password_manager/core/browser/password_form.h"
#include "components/password_manager/core/browser/password_manager_util.h"
#include "components/password_manager/core/browser/password_string.h"
#include "components/password_manager/core/browser/ui/credential_ui_entry.h"
#include "components/password_manager/core/browser/ui/insecure_credentials_manager.h"
#include "components/password_manager/core/browser/ui/saved_passwords_presenter.h"
#include "url/gurl.h"

namespace stead::settings {

namespace {

using password_manager::CredentialFacet;
using password_manager::CredentialUIEntry;
using password_manager::SavedPasswordsPresenter;

constexpr BooleanPref kBooleans[] = {
    {"save_passwords", "credentials_enable_service"},
    {"autosignin", "credentials_enable_autosignin"},
    {"autofill_addresses", "autofill.profile_enabled"},
    {"autofill_cards", "autofill.credit_card_enabled"},
    {"can_make_payment", "payments.can_make_payment_enabled"},
    {"save_cvc", "autofill.payment_cvc_storage"},
    {"card_reauth", "autofill.payment_methods_mandatory_reauth"},
};

// Names one saved login across snapshots: its site and username.
std::string Key(const CredentialUIEntry& credential) {
  return credential.GetFirstSignonRealm() + "\n" +
         base::UTF16ToUTF8(credential.username);
}

// What a person calls the site: "example.com", or its app's name.
std::string SiteName(const CredentialUIEntry& credential) {
  std::string name = credential.GetDisplayName();
  if (name.empty()) {
    name = credential.GetURL().host();
  }
  return name.empty() ? credential.GetFirstSignonRealm() : name;
}

const std::string* FindString(const base::Value& value, std::string_view key) {
  const base::DictValue* dict = value.GetIfDict();
  return dict ? dict->FindString(key) : nullptr;
}

using password_manager::InsecureCredentialsManager;

class Passwords : public Section,
                  public SavedPasswordsPresenter::Observer,
                  public InsecureCredentialsManager::Observer {
 public:
  Passwords(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)) {
    for (const BooleanPref& pref : kBooleans) {
      Watch({pref.path});
    }
  }

  void Add(base::DictValue& out) override {
    AddBooleans(prefs(), kBooleans, out);
    Start();
    out.Set("passwords_ready", ready_);
    base::ListValue passwords;
    base::ListValue blocked;
    if (ready_) {
      // What the checkup found: "leaked", "weak" or "reused", by login.
      std::map<std::string, base::ListValue> issues;
      if (insecure_) {
        for (const CredentialUIEntry& credential :
             insecure_->GetInsecureCredentialEntries()) {
          base::ListValue& found = issues[Key(credential)];
          if ((credential.IsLeaked() || credential.IsPhished()) &&
              !credential.IsMuted()) {
            found.Append("leaked");
          }
          if (credential.IsWeak()) {
            found.Append("weak");
          }
          if (credential.IsReused()) {
            found.Append("reused");
          }
        }
      }
      for (const CredentialUIEntry& credential :
           presenter_->GetSavedPasswords()) {
        const std::string key = Key(credential);
        auto it = issues.find(key);
        passwords.Append(
            base::DictValue()
                .Set("id", key)
                .Set("site", SiteName(credential))
                .Set("url", credential.GetURL().spec())
                .Set("username", base::UTF16ToUTF8(credential.username))
                .Set("has_note", !credential.note.empty())
                .Set("issues", it == issues.end() ? base::ListValue()
                                                  : std::move(it->second)));
      }
      for (const CredentialUIEntry& credential :
           presenter_->GetBlockedSites()) {
        blocked.Append(base::DictValue()
                           .Set("id", Key(credential))
                           .Set("site", SiteName(credential)));
      }
    }
    out.Set("passwords", std::move(passwords));
    out.Set("never_saved", std::move(blocked));
  }

  bool Set(std::string_view key, const base::Value& value) override {
    return SetBoolean(prefs(), kBooleans, key, value);
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "password_reveal") {
      std::optional<CredentialUIEntry> credential = FindSaved(value);
      if (!credential) {
        Fail(reply, "That password is gone.");
        return true;
      }
      reply.Set("password", base::UTF16ToUTF8(credential->password.value()));
      reply.Set("note", base::UTF16ToUTF8(credential->note));
    } else if (name == "password_save") {
      Save(value, reply);
    } else if (name == "password_remove") {
      if (std::optional<CredentialUIEntry> credential = FindSaved(value)) {
        presenter_->RemoveCredential(*credential);
      }
    } else if (name == "passwords_export" && value.is_string()) {
      Export(base::FilePath(value.GetString()), reply);
    } else if (name == "passwords_import" && value.is_string()) {
      Import(base::FilePath(value.GetString()), reply);
    } else if (name == "never_saved_remove") {
      if (std::optional<CredentialUIEntry> site = FindBlocked(value)) {
        presenter_->RemoveCredential(*site);
      }
    } else {
      return false;
    }
    return true;
  }

  void Shown() override { Start(); }

  // InsecureCredentialsManager::Observer:
  void OnInsecureCredentialsChanged() override { changed().Run(); }

  // SavedPasswordsPresenter::Observer:
  void OnEdited(const CredentialUIEntry&) override { changed().Run(); }
  void OnSavedPasswordsChanged(
      const password_manager::PasswordStoreChangeList&) override {
    changed().Run();
  }

 private:
  // The store loads once, the first time the window asks for it.
  void Start() {
    if (presenter_) {
      return;
    }
    scoped_refptr<password_manager::PasswordStoreInterface> profile_store =
        ProfilePasswordStoreFactory::GetForProfile(
            profile(), ServiceAccessType::EXPLICIT_ACCESS);
    if (!profile_store) {
      return;
    }
    presenter_ = std::make_unique<SavedPasswordsPresenter>(
        AffiliationServiceFactory::GetForProfile(profile()),
        std::move(profile_store),
        AccountPasswordStoreFactory::GetForProfile(
            profile(), ServiceAccessType::EXPLICIT_ACCESS));
    observation_.Observe(presenter_.get());
    insecure_ = std::make_unique<InsecureCredentialsManager>(presenter_.get());
    insecure_observation_.Observe(insecure_.get());
    presenter_->Init(base::BindOnce(&Passwords::OnReady,
                                    weak_factory_.GetWeakPtr()));
  }

  // Every saved password, in the CSV Chrome and other browsers read. The
  // window asked for Touch ID first; the file is readable only by its owner.
  void Export(const base::FilePath& path, base::DictValue& reply) {
    if (!ready_ || !path.IsAbsolute()) {
      Fail(reply, "Passwords are still loading.");
      return;
    }
    std::string csv = password_manager::PasswordCSVWriter::SerializePasswords(
        presenter_->GetSavedPasswords());
    base::ThreadPool::PostTaskAndReplyWithResult(
        FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_BLOCKING},
        base::BindOnce(
            [](const base::FilePath& path, const std::string& csv) {
              return base::WriteFile(path, csv) &&
                     base::SetPosixFilePermissions(
                         path, base::FILE_PERMISSION_READ_BY_USER |
                                   base::FILE_PERMISSION_WRITE_BY_USER);
            },
            path, std::move(csv)),
        base::BindOnce(&Passwords::Exported, weak_factory_.GetWeakPtr()));
  }

  void Exported(bool ok) {
    emit().Run(base::DictValue()
                   .Set("event", "passwords_exported")
                   .Set("ok", ok)
                   .Set("error", ok ? "" : "Stead couldn’t write the file."));
  }

  // A CSV of passwords, as Chrome, Safari and other password managers export
  // them. Passwords already saved for a site and username stay as they are.
  void Import(const base::FilePath& path, base::DictValue& reply) {
    if (!ready_ || !path.IsAbsolute()) {
      Fail(reply, "Passwords are still loading.");
      return;
    }
    if (importer_ &&
        importer_->IsState(password_manager::PasswordImporter::kInProgress)) {
      Fail(reply, "Stead is already importing passwords.");
      return;
    }
    importer_ =
        std::make_unique<password_manager::PasswordImporter>(*presenter_);
    importer_->Import(
        path, password_manager::PasswordForm::Store::kProfileStore,
        base::BindOnce(&Passwords::Imported, weak_factory_.GetWeakPtr()));
  }

  void Imported(const password_manager::ImportResults& results) {
    using Results = password_manager::ImportResults;
    if (results.status == Results::CONFLICTS) {
      // Keep what's saved: replace none of the conflicting passwords.
      importer_->ContinueImport(
          {}, base::BindOnce(&Passwords::Imported, weak_factory_.GetWeakPtr()));
      return;
    }
    std::string error;
    switch (results.status) {
      case Results::SUCCESS:
        break;
      case Results::BAD_FORMAT:
        error = "That file isn’t a passwords CSV.";
        break;
      case Results::MAX_FILE_SIZE:
        error = "That file is too big.";
        break;
      case Results::NUM_PASSWORDS_EXCEEDED:
        error = "That file has too many passwords.";
        break;
      case Results::IO_ERROR:
        error = "Stead couldn’t read the file.";
        break;
      default:
        error = "The import didn’t work.";
        break;
    }
    emit().Run(base::DictValue()
                   .Set("event", "passwords_imported")
                   .Set("ok", error.empty())
                   .Set("error", error)
                   .Set("imported", static_cast<int>(results.number_imported))
                   .Set("skipped",
                        static_cast<int>(results.displayed_entries.size())));
  }

  void OnReady() {
    ready_ = true;
    insecure_->StartWeakCheck();
    insecure_->StartReuseCheck();
    changed().Run();
  }

  std::optional<CredentialUIEntry> Find(
      const std::vector<CredentialUIEntry>& among,
      const base::Value& value) const {
    const std::string* id = FindString(value, "id");
    if (!id) {
      return std::nullopt;
    }
    for (const CredentialUIEntry& credential : among) {
      if (Key(credential) == *id) {
        return credential;
      }
    }
    return std::nullopt;
  }

  std::optional<CredentialUIEntry> FindSaved(const base::Value& value) const {
    return ready_ ? Find(presenter_->GetSavedPasswords(), value)
                  : std::nullopt;
  }

  std::optional<CredentialUIEntry> FindBlocked(const base::Value& value) const {
    return ready_ ? Find(presenter_->GetBlockedSites(), value) : std::nullopt;
  }

  // {"id"?, "url", "username", "password", "note"}: edits the login named by
  // "id", or adds one.
  void Save(const base::Value& value, base::DictValue& reply) {
    const std::string* username = FindString(value, "username");
    const std::string* password = FindString(value, "password");
    const std::string* note = FindString(value, "note");
    if (!ready_ || !username || !password || !note) {
      Fail(reply, "Passwords aren’t ready yet.");
      return;
    }
    if (password->empty()) {
      Fail(reply, "Give it a password.");
      return;
    }
    if (FindString(value, "id")) {
      std::optional<CredentialUIEntry> original = FindSaved(value);
      if (!original) {
        Fail(reply, "That password is gone.");
        return;
      }
      CredentialUIEntry updated = *original;
      updated.username = base::UTF8ToUTF16(*username);
      updated.password =
          password_manager::PasswordString(base::UTF8ToUTF16(*password));
      updated.note = base::UTF8ToUTF16(*note);
      switch (presenter_->EditSavedCredentials(*original, updated)) {
        case SavedPasswordsPresenter::EditResult::kSuccess:
        case SavedPasswordsPresenter::EditResult::kNothingChanged:
          break;
        case SavedPasswordsPresenter::EditResult::kAlreadyExisits:
          Fail(reply, "This site already has a password for that username.");
          break;
        case SavedPasswordsPresenter::EditResult::kEmptyPassword:
          Fail(reply, "Give it a password.");
          break;
        case SavedPasswordsPresenter::EditResult::kNotFound:
          Fail(reply, "That password is gone.");
          break;
      }
      return;
    }
    const std::string* url = FindString(value, "url");
    const GURL site = url ? password_manager_util::StripAuthAndParams(
                                password_manager_util::ConstructGURLWithScheme(
                                    *url))
                          : GURL();
    if (!site.is_valid() || !site.SchemeIsHTTPOrHTTPS() || site.host().empty()) {
      Fail(reply, "That isn’t a web address.");
      return;
    }
    CredentialUIEntry credential;
    CredentialFacet facet;
    facet.url = site;
    facet.signon_realm = password_manager::GetSignonRealm(site);
    credential.facets.push_back(std::move(facet));
    credential.username = base::UTF8ToUTF16(*username);
    credential.password =
        password_manager::PasswordString(base::UTF8ToUTF16(*password));
    credential.note = base::UTF8ToUTF16(*note);
    credential.stored_in = {password_manager::PasswordForm::Store::kProfileStore};
    if (!presenter_->AddCredential(credential)) {
      Fail(reply, "This site already has a password for that username.");
    }
  }

  std::unique_ptr<SavedPasswordsPresenter> presenter_;
  std::unique_ptr<password_manager::PasswordImporter> importer_;
  base::ScopedObservation<SavedPasswordsPresenter,
                          SavedPasswordsPresenter::Observer>
      observation_{this};
  std::unique_ptr<InsecureCredentialsManager> insecure_;
  base::ScopedObservation<InsecureCredentialsManager,
                          InsecureCredentialsManager::Observer>
      insecure_observation_{this};
  bool ready_ = false;
  base::WeakPtrFactory<Passwords> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Section> MakePasswords(Profile* profile,
                                       base::RepeatingClosure changed,
                                       Section::Emit emit) {
  return std::make_unique<Passwords>(profile, std::move(changed),
                                     std::move(emit));
}

}  // namespace stead::settings
