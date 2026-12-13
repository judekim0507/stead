// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Autofill: the addresses and cards Stead fills into forms. A card's full
// number leaves only in the reply to "card_reveal", which the window asks for
// after the person proves who they are.

#include <memory>
#include <string>
#include <utility>

#include "base/scoped_observation.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/time/time.h"
#include "base/uuid.h"
#include "chrome/browser/autofill/personal_data_manager_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "components/autofill/core/browser/data_manager/addresses/address_data_manager.h"
#include "components/autofill/core/browser/data_manager/payments/payments_data_manager.h"
#include "components/autofill/core/browser/data_manager/personal_data_manager.h"
#include "components/autofill/core/browser/data_model/addresses/autofill_profile.h"
#include "components/autofill/core/browser/data_model/addresses/autofill_structured_address_component.h"
#include "components/autofill/core/browser/data_model/payments/credit_card.h"
#include "components/autofill/core/browser/field_types.h"
#include "components/autofill/core/common/credit_card_number_validation.h"
#include "components/prefs/pref_service.h"

namespace stead::settings {

namespace {

using autofill::AddressDataManager;
using autofill::AutofillProfile;
using autofill::CreditCard;
using autofill::FieldType;
using autofill::PaymentsDataManager;

struct AddressField {
  std::string_view key;
  FieldType type;
};

constexpr AddressField kAddressFields[] = {
    {"name", autofill::NAME_FULL},
    {"company", autofill::COMPANY_NAME},
    {"street", autofill::ADDRESS_HOME_STREET_ADDRESS},
    {"city", autofill::ADDRESS_HOME_CITY},
    {"state", autofill::ADDRESS_HOME_STATE},
    {"zip", autofill::ADDRESS_HOME_ZIP},
    {"country", autofill::ADDRESS_HOME_COUNTRY},
    {"phone", autofill::PHONE_HOME_WHOLE_NUMBER},
    {"email", autofill::EMAIL_ADDRESS},
};

std::string Get(const autofill::FormGroup& group, FieldType type) {
  return base::UTF16ToUTF8(group.GetRawInfo(type));
}

std::u16string Field(const base::DictValue& dict, std::string_view key) {
  const std::string* value = dict.FindString(key);
  std::u16string trimmed;
  base::TrimWhitespace(base::UTF8ToUTF16(value ? *value : ""), base::TRIM_ALL,
                       &trimmed);
  return trimmed;
}

class Autofill : public Section,
                 public AddressDataManager::Observer,
                 public PaymentsDataManager::Observer {
 public:
  Autofill(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)),
        data_(autofill::PersonalDataManagerFactory::GetForBrowserContext(
            profile)) {
    if (data_) {
      addresses_.Observe(&data_->address_data_manager());
      payments_.Observe(&data_->payments_data_manager());
    }
  }

  void Add(base::DictValue& out) override {
    base::ListValue addresses;
    base::ListValue cards;
    const bool ready = data_ &&
                       data_->address_data_manager().has_initial_load_finished() &&
                       data_->payments_data_manager().is_payments_data_loaded();
    if (ready) {
      for (const AutofillProfile* address :
           data_->address_data_manager().GetProfilesForSettings()) {
        base::DictValue fields;
        for (const AddressField& field : kAddressFields) {
          fields.Set(field.key, Get(*address, field.type));
        }
        addresses.Append(base::DictValue()
                             .Set("id", address->guid())
                             .Set("fields", std::move(fields)));
      }
      const base::Time now = base::Time::Now();
      for (const CreditCard* card :
           data_->payments_data_manager().GetCreditCards()) {
        cards.Append(
            base::DictValue()
                .Set("id", card->guid())
                .Set("name", Get(*card, autofill::CREDIT_CARD_NAME_FULL))
                .Set("nickname", base::UTF16ToUTF8(card->nickname()))
                .Set("network", card->network())
                .Set("last_four", base::UTF16ToUTF8(card->LastFourDigits()))
                .Set("month", card->expiration_month())
                .Set("year", card->expiration_year())
                .Set("local", card->record_type() ==
                                  CreditCard::RecordType::kLocalCard)
                .Set("expired", card->IsExpired(now)));
      }
    }
    out.Set("autofill_ready", ready);
    out.Set("addresses", std::move(addresses));
    out.Set("cards", std::move(cards));
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    const base::DictValue* dict = value.GetIfDict();
    if (!data_ || !dict) {
      return false;
    }
    const std::string* id = dict->FindString("id");
    AddressDataManager& addresses = data_->address_data_manager();
    PaymentsDataManager& payments = data_->payments_data_manager();
    if (name == "address_save") {
      if (!Enabled("autofill.profile_enabled")) {
        Fail(reply, "Turn on Fill in addresses first.");
        return true;
      }
      const AutofillProfile* existing =
          id ? addresses.GetProfileByGUID(*id) : nullptr;
      if (id && !existing) {
        Fail(reply, "That address is gone.");
        return true;
      }
      const std::string country = base::UTF16ToUTF8(Field(*dict, "country"));
      AutofillProfile address =
          existing ? *existing
                   : AutofillProfile(autofill::AddressCountryCode(
                         country.empty() ? "US" : country));
      for (const AddressField& field : kAddressFields) {
        address.SetRawInfoWithVerificationStatus(
            field.type, Field(*dict, field.key),
            autofill::VerificationStatus::kUserVerified);
      }
      address.FinalizeAfterImport();
      if (existing) {
        addresses.UpdateProfile(address);
      } else {
        addresses.AddProfile(address);
      }
    } else if (name == "address_remove" && id) {
      addresses.RemoveProfile(*id);
    } else if (name == "card_reveal" && id) {
      const CreditCard* card = payments.GetCreditCardByGUID(*id);
      if (!card || card->record_type() != CreditCard::RecordType::kLocalCard) {
        Fail(reply, "Stead doesn’t have this card’s number.");
        return true;
      }
      reply.Set("number", base::UTF16ToUTF8(card->number()));
    } else if (name == "card_save") {
      SaveCard(*dict, id, reply);
    } else if (name == "card_remove" && id) {
      payments.RemoveByGUID(*id);
    } else {
      return false;
    }
    return true;
  }

  // AddressDataManager::Observer, PaymentsDataManager::Observer:
  void OnAddressDataChanged() override { changed().Run(); }
  void OnPaymentsDataChanged() override { changed().Run(); }

 private:
  // Chromium drops new and changed entries while their kind is turned off.
  bool Enabled(const char* path) const {
    return Registered(prefs(), path) && prefs()->GetBoolean(path);
  }

  // {"id"?, "name", "number", "month", "year", "nickname"}. Editing, an empty
  // number keeps the card's.
  void SaveCard(const base::DictValue& dict,
                const std::string* id,
                base::DictValue& reply) {
    PaymentsDataManager& payments = data_->payments_data_manager();
    if (!Enabled("autofill.credit_card_enabled")) {
      Fail(reply, "Turn on Fill in payment methods first.");
      return;
    }
    const CreditCard* existing = id ? payments.GetCreditCardByGUID(*id) : nullptr;
    if (id && (!existing ||
               existing->record_type() != CreditCard::RecordType::kLocalCard)) {
      Fail(reply, "That card is gone.");
      return;
    }
    std::u16string number;
    for (char16_t c : Field(dict, "number")) {
      if (base::IsAsciiDigit(c)) {
        number.push_back(c);
      }
    }
    if (number.empty() && existing) {
      number = existing->number();
    }
    if (!autofill::IsValidCreditCardNumber(number)) {
      Fail(reply, "That isn’t a valid card number.");
      return;
    }
    const int month = dict.FindInt("month").value_or(0);
    const int year = dict.FindInt("year").value_or(0);
    if (month < 1 || month > 12 || year < 2000) {
      Fail(reply, "Choose when the card expires.");
      return;
    }
    CreditCard card =
        existing ? *existing
                 : CreditCard(base::Uuid::GenerateRandomV4().AsLowercaseString());
    if (!existing) {
      card.set_is_user_confirmed(true);
    }
    card.SetRawInfo(autofill::CREDIT_CARD_NAME_FULL, Field(dict, "name"));
    card.SetRawInfo(autofill::CREDIT_CARD_NUMBER, number);
    card.SetExpirationMonth(month);
    card.SetExpirationYear(year);
    card.SetNickname(Field(dict, "nickname"));
    if (existing) {
      payments.UpdateCreditCard(card);
    } else {
      payments.AddCreditCard(card);
    }
  }

  raw_ptr<autofill::PersonalDataManager> data_;
  base::ScopedObservation<AddressDataManager, AddressDataManager::Observer>
      addresses_{this};
  base::ScopedObservation<PaymentsDataManager, PaymentsDataManager::Observer>
      payments_{this};
};

}  // namespace

std::unique_ptr<Section> MakeAutofill(Profile* profile,
                                      base::RepeatingClosure changed,
                                      Section::Emit emit) {
  return std::make_unique<Autofill>(profile, std::move(changed),
                                    std::move(emit));
}

}  // namespace stead::settings
