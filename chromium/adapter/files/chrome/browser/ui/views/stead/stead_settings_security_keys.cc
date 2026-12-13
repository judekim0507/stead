// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Security keys: setting or changing a USB key's PIN, resetting it, the
// sign-ins (passkeys) stored on it and its fingerprints. Each
// runs as a conversation with the key, so progress goes to the window as
// "security_key" events with a "step":
//   pin       the key wants a PIN: {has_pin, retries?, min_length}
//   pin_wrong the current PIN was wrong: {retries}
//   confirm   a reset was sent; touch the key again to confirm it
//   unlock    the key's sign-ins need its PIN: {min_length, retries, again}
//   signins   what the key holds: {signins: [{id, site, user}], message?}
//   fingerprints  the key's fingerprints: {fingerprints: [{id, name}],
//             max_name, added?, message?}
//   enrolling a fingerprint is being added: {remaining, total?, hint}
//   done      finished: {message}
//   failed    stopped: {message}
// Mirrors chrome/browser/ui/webui/settings/settings_security_key_handler.cc.

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/containers/flat_set.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/task/sequenced_task_runner.h"
#include "base/strings/string_number_conversions.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "device/fido/bio/enrollment.h"
#include "device/fido/bio/enrollment_handler.h"
#include "device/fido/credential_management.h"
#include "device/fido/credential_management_handler.h"
#include "device/fido/fido_discovery_factory.h"
#include "device/fido/pin.h"
#include "device/fido/public/public_key_credential_descriptor.h"
#include "device/fido/public/public_key_credential_user_entity.h"
#include "device/fido/public/fido_constants.h"
#include "device/fido/public/fido_transport_protocol.h"
#include "device/fido/reset_request_handler.h"
#include "device/fido/set_pin_request_handler.h"

namespace stead::settings {

namespace {

using device::CtapDeviceResponseCode;

// Only USB keys: desktops have no NFC, and Bluetooth keys would need more
// of the window than this.
base::flat_set<device::FidoTransportProtocol> Transports() {
  return {device::FidoTransportProtocol::kUsbHumanInterfaceDevice};
}

// What to do differently after a fingerprint sample, or nothing.
std::string Hint(device::BioEnrollmentSampleStatus status) {
  using Status = device::BioEnrollmentSampleStatus;
  switch (status) {
    case Status::kGood:
      return {};
    case Status::kTooHigh:
      return "Move your finger a little lower.";
    case Status::kTooLow:
      return "Move your finger a little higher.";
    case Status::kTooLeft:
      return "Move your finger a little to the right.";
    case Status::kTooRight:
      return "Move your finger a little to the left.";
    case Status::kTooFast:
      return "Touch a little more slowly.";
    case Status::kTooSlow:
      return "Touch a little more quickly.";
    case Status::kPoorQuality:
      return "Try again with a clean, dry finger.";
    case Status::kTooSkewed:
      return "Keep your finger straight.";
    case Status::kTooShort:
      return "Hold your finger there a little longer.";
    case Status::kMergeFailure:
      return "That touch didn’t match the others. Try again.";
    case Status::kExists:
      return "That fingerprint is already on this key.";
    case Status::kNoUserActivity:
      return "Touch the sensor on your key.";
    case Status::kNoUserPresenceTransition:
      return "Lift your finger, then touch again.";
  }
  return {};
}

std::string Unknown(CtapDeviceResponseCode code) {
  return "Something went wrong with the key (error " +
         base::NumberToString(static_cast<int>(code)) + ").";
}

class SecurityKeys : public Section {
 public:
  using Section::Section;

  void Add(base::DictValue&) override {}

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "security_key_pin") {
      Cancel();
      set_pin_ = std::make_unique<device::SetPINRequestHandler>(
          Transports(),
          base::BindOnce(&SecurityKeys::OnGatherPIN,
                         weak_factory_.GetWeakPtr()),
          base::BindRepeating(&SecurityKeys::OnSetPINComplete,
                              weak_factory_.GetWeakPtr()));
    } else if (name == "security_key_set_pin" && value.is_dict()) {
      SetPIN(value.GetDict(), reply);
    } else if (name == "security_key_reset") {
      Cancel();
      reset_ = std::make_unique<device::ResetRequestHandler>(
          Transports(),
          base::BindOnce(&SecurityKeys::OnResetSent,
                         weak_factory_.GetWeakPtr()),
          base::BindOnce(&SecurityKeys::OnResetFinished,
                         weak_factory_.GetWeakPtr()));
    } else if (name == "security_key_signins") {
      Cancel();
      discovery_ = std::make_unique<device::FidoDiscoveryFactory>();
      signins_ = std::make_unique<device::CredentialManagementHandler>(
          discovery_.get(), Transports(),
          base::BindOnce(&SecurityKeys::OnSigninsReady,
                         weak_factory_.GetWeakPtr()),
          base::BindRepeating(&SecurityKeys::OnSigninsPIN,
                              weak_factory_.GetWeakPtr()),
          base::BindOnce(&SecurityKeys::OnSigninsFinished,
                         weak_factory_.GetWeakPtr()));
    } else if (name == "security_key_fingerprints") {
      Cancel();
      discovery_ = std::make_unique<device::FidoDiscoveryFactory>();
      bio_ = std::make_unique<device::BioEnrollmentHandler>(
          Transports(),
          base::BindOnce(&SecurityKeys::OnBioReady,
                         weak_factory_.GetWeakPtr()),
          base::BindOnce(&SecurityKeys::OnBioError,
                         weak_factory_.GetWeakPtr()),
          base::BindRepeating(&SecurityKeys::OnBioPIN,
                              weak_factory_.GetWeakPtr()),
          discovery_.get());
    } else if (name == "security_key_enroll") {
      if (!bio_ || !unlocked_ || enrolling_) {
        Fail(reply, "Plug in your security key and start again.");
        return true;
      }
      enrolling_ = true;
      base::DictValue info;
      info.Set("hint", "");
      if (sensor_.max_samples_for_enroll) {
        info.Set("remaining", static_cast<int>(*sensor_.max_samples_for_enroll));
        info.Set("total", static_cast<int>(*sensor_.max_samples_for_enroll));
      }
      Send("enrolling", std::move(info));
      bio_->EnrollTemplate(
          base::BindRepeating(&SecurityKeys::OnSample,
                              weak_factory_.GetWeakPtr()),
          base::BindOnce(&SecurityKeys::OnEnrolled,
                         weak_factory_.GetWeakPtr()));
    } else if (name == "security_key_enroll_cancel") {
      if (bio_ && enrolling_) {
        bio_->CancelEnrollment();
      }
    } else if (name == "security_key_fingerprint_delete" &&
               value.is_string()) {
      std::vector<uint8_t> id;
      if (!bio_ || !unlocked_ || enrolling_ ||
          !base::HexStringToBytes(value.GetString(), &id)) {
        Fail(reply, "Plug in your security key and start again.");
        return true;
      }
      bio_->DeleteTemplate(
          std::move(id),
          base::BindOnce(&SecurityKeys::OnFingerprintChanged,
                         weak_factory_.GetWeakPtr(),
                         "The key didn’t remove that fingerprint. Try again."));
    } else if (name == "security_key_fingerprint_rename" &&
               value.is_dict()) {
      const std::string* hex = value.GetDict().FindString("id");
      const std::string* label = value.GetDict().FindString("name");
      std::vector<uint8_t> id;
      if (!bio_ || !unlocked_ || enrolling_ || !hex || !label ||
          !base::HexStringToBytes(*hex, &id)) {
        Fail(reply, "Plug in your security key and start again.");
        return true;
      }
      bio_->RenameTemplate(
          std::move(id), *label,
          base::BindOnce(&SecurityKeys::OnFingerprintChanged,
                         weak_factory_.GetWeakPtr(),
                         "The key didn’t rename that fingerprint. Try again."));
    } else if (name == "security_key_unlock" && value.is_string()) {
      if (!provide_pin_) {
        Fail(reply, "Plug in your security key and start again.");
        return true;
      }
      std::move(provide_pin_).Run(value.GetString());
    } else if (name == "security_key_delete" && value.is_string()) {
      DeleteSignin(value.GetString(), reply);
    } else if (name == "security_key_cancel") {
      Cancel();
    } else {
      return false;
    }
    return true;
  }

 private:
  void Cancel() {
    weak_factory_.InvalidateWeakPtrs();
    set_pin_.reset();
    reset_.reset();
    // The handler may be what called; it goes once the call returns, and
    // the discovery factory it points at after it.
    auto runner = base::SequencedTaskRunner::GetCurrentDefault();
    if (signins_) {
      runner->DeleteSoon(FROM_HERE, std::move(signins_));
    }
    if (bio_) {
      runner->DeleteSoon(FROM_HERE, std::move(bio_));
    }
    if (discovery_) {
      runner->DeleteSoon(FROM_HERE, std::move(discovery_));
    }
    provide_pin_.Reset();
    enrolling_ = false;
    sensor_ = device::BioEnrollmentHandler::SensorInfo();
    unlocked_ = false;
    unlocked_attempted_ = false;
    has_pin_ = false;
    retries_.reset();
    min_length_ = device::kMinPinLength;
  }

  void Send(std::string_view step, base::DictValue extra = {}) {
    extra.Set("event", "security_key");
    extra.Set("step", step);
    emit().Run(std::move(extra));
  }

  void Finish(std::string_view step, std::string message) {
    Send(step, base::DictValue().Set("message", std::move(message)));
  }

  // The key answered and wants a PIN: a new one, or the current one too.
  void OnGatherPIN(uint32_t current_min_length,
                   uint32_t new_min_length,
                   std::optional<int64_t> retries) {
    if (retries && *retries == 0) {
      set_pin_.reset();
      Finish("failed",
             "This key is locked after too many wrong PINs. Reset it to use "
             "it again.");
      return;
    }
    has_pin_ = retries.has_value();
    retries_ = retries;
    min_length_ = new_min_length;
    base::DictValue info;
    info.Set("has_pin", has_pin_);
    info.Set("min_length", static_cast<int>(new_min_length));
    info.Set("current_min_length", static_cast<int>(current_min_length));
    if (retries) {
      info.Set("retries", static_cast<int>(*retries));
    }
    Send("pin", std::move(info));
  }

  // {old, new}: the window has checked that the two new entries match.
  void SetPIN(const base::DictValue& args, base::DictValue& reply) {
    const std::string* old_pin = args.FindString("old");
    const std::string* new_pin = args.FindString("new");
    if (!set_pin_ || !old_pin || !new_pin ||
        has_pin_ == old_pin->empty()) {
      Fail(reply, "Plug in your security key and start again.");
      return;
    }
    switch (device::pin::ValidatePIN(
        *new_pin, min_length_,
        has_pin_ ? std::optional<std::string>(*old_pin) : std::nullopt)) {
      case device::pin::PINEntryError::kNoError:
        break;
      case device::pin::PINEntryError::kTooShort:
        Fail(reply, "The new PIN needs at least " +
                        base::NumberToString(min_length_) + " characters.");
        return;
      case device::pin::PINEntryError::kSameAsCurrentPIN:
        Fail(reply, "The new PIN is the same as the current one.");
        return;
      default:
        Fail(reply, "The new PIN has characters a key can’t use.");
        return;
    }
    set_pin_->ProvidePIN(*old_pin, *new_pin);
  }

  void OnSetPINComplete(CtapDeviceResponseCode code) {
    if (code == CtapDeviceResponseCode::kCtap2ErrPinInvalid) {
      // The current PIN was wrong; the key lets the window ask again.
      if (retries_ && *retries_ > 0) {
        --*retries_;
      }
      base::DictValue info;
      if (retries_) {
        info.Set("retries", static_cast<int>(*retries_));
      }
      Send("pin_wrong", std::move(info));
      return;
    }
    set_pin_.reset();
    switch (code) {
      case CtapDeviceResponseCode::kSuccess:
        Finish("done", has_pin_ ? "Your security key has its new PIN."
                                : "Your security key has a PIN now.");
        return;
      case CtapDeviceResponseCode::kCtap1ErrInvalidCommand:
        Finish("failed", "This security key can’t have a PIN.");
        return;
      case CtapDeviceResponseCode::kCtap2ErrPinAuthBlocked:
        Finish("failed",
               "Too many wrong PINs for now. Unplug the key, plug it back in "
               "and try again.");
        return;
      case CtapDeviceResponseCode::kCtap2ErrPinBlocked:
        Finish("failed",
               "This key is locked after too many wrong PINs. Reset it to "
               "use it again.");
        return;
      default:
        Finish("failed", Unknown(code));
    }
  }

  void OnResetSent() { Send("confirm"); }

  void OnResetFinished(CtapDeviceResponseCode code) {
    reset_.reset();
    switch (code) {
      case CtapDeviceResponseCode::kSuccess:
        Finish("done",
               "Your security key is reset. Its PIN and the sign-ins on it "
               "are gone.");
        return;
      case CtapDeviceResponseCode::kCtap1ErrInvalidCommand:
        Finish("failed", "This security key can’t be reset.");
        return;
      case CtapDeviceResponseCode::kCtap2ErrNotAllowed:
        Finish("failed",
               "Keys reset only in the first seconds after they’re plugged "
               "in. Unplug it, plug it back in and try again.");
        return;
      case CtapDeviceResponseCode::kCtap2ErrActionTimeout:
      case CtapDeviceResponseCode::kCtap2ErrUserActionTimeout:
        Finish("failed", "The key wasn’t touched in time. Try again.");
        return;
      default:
        Finish("failed", Unknown(code));
    }
  }

  // Sign-ins: the key asks for its PIN (perhaps again, after a wrong one),
  // then lists what it holds.
  void OnSigninsPIN(
      device::CredentialManagementHandler::AuthenticatorProperties properties,
      base::OnceCallback<void(std::string)> provide) {
    provide_pin_ = std::move(provide);
    base::DictValue info;
    info.Set("min_length", static_cast<int>(properties.min_pin_length));
    info.Set("retries", static_cast<int>(properties.pin_retries));
    info.Set("again", unlocked_attempted_);
    unlocked_attempted_ = true;
    Send("unlock", std::move(info));
  }

  void OnSigninsReady() {
    unlocked_ = true;
    unlocked_attempted_ = false;
    signins_->GetCredentials(base::BindOnce(&SecurityKeys::OnHaveSignins,
                                            weak_factory_.GetWeakPtr()));
  }

  void OnHaveSignins(
      CtapDeviceResponseCode status,
      std::optional<std::vector<device::AggregatedEnumerateCredentialsResponse>>
          responses,
      std::optional<size_t>) {
    list_.clear();
    if (status != CtapDeviceResponseCode::kSuccess &&
        status != CtapDeviceResponseCode::kCtap2ErrNoCredentials) {
      Cancel();
      Finish("failed", Unknown(status));
      return;
    }
    if (responses) {
      for (const auto& response : *responses) {
        for (const auto& credential : response.credentials) {
          list_.push_back({credential.credential_id.id, response.rp.id,
                           credential.user.name.value_or(""),
                           credential.user.display_name.value_or("")});
        }
      }
    }
    SendSignins({});
  }

  void SendSignins(std::string message) {
    base::ListValue list;
    for (const Signin& signin : list_) {
      list.Append(base::DictValue()
                      .Set("id", base::HexEncode(signin.id))
                      .Set("site", signin.site)
                      .Set("user", signin.user.empty() ? signin.display
                                                       : signin.user));
    }
    Send("signins", base::DictValue()
                        .Set("signins", std::move(list))
                        .Set("message", std::move(message)));
  }

  void DeleteSignin(const std::string& id, base::DictValue& reply) {
    std::vector<uint8_t> bytes;
    if (!signins_ || !unlocked_ || !base::HexStringToBytes(id, &bytes)) {
      Fail(reply, "Plug in your security key and start again.");
      return;
    }
    std::vector<device::PublicKeyCredentialDescriptor> ids;
    ids.emplace_back(device::CredentialType::kPublicKey, bytes);
    signins_->DeleteCredentials(
        std::move(ids), base::BindOnce(&SecurityKeys::OnSigninDeleted,
                                       weak_factory_.GetWeakPtr(), bytes));
  }

  void OnSigninDeleted(std::vector<uint8_t> id, CtapDeviceResponseCode status) {
    if (status != CtapDeviceResponseCode::kSuccess) {
      SendSignins("The key didn’t remove that sign-in. Try again.");
      return;
    }
    std::erase_if(list_, [&](const Signin& signin) { return signin.id == id; });
    SendSignins({});
  }

  void OnSigninsFinished(device::CredentialManagementStatus status) {
    using Status = device::CredentialManagementStatus;
    std::string message;
    switch (status) {
      case Status::kSoftPINBlock:
        message =
            "Too many wrong PINs for now. Unplug the key, plug it back in and "
            "try again.";
        break;
      case Status::kHardPINBlock:
        message =
            "This key is locked after too many wrong PINs. Reset it to use it "
            "again.";
        break;
      case Status::kNoCredentials:
        Cancel();
        list_.clear();
        SendSignins({});
        return;
      case Status::kAuthenticatorMissingCredentialManagement:
        message = "This security key can’t list its sign-ins.";
        break;
      case Status::kNoPINSet:
        message = "This key has no PIN. Set one first, then its sign-ins show here.";
        break;
      case Status::kForcePINChange:
        message = "This key needs a new PIN first. Set one, then try again.";
        break;
      case Status::kAuthenticatorResponseInvalid:
        message = "The key gave an answer Stead couldn’t read. Try again.";
        break;
      case Status::kSuccess:
        message = "The key was unplugged.";
        break;
    }
    Cancel();
    Finish("failed", std::move(message));
  }

  // Fingerprints: the key asks for its PIN like it does for sign-ins, then
  // lists the fingerprints on it.
  void OnBioPIN(uint32_t min_length,
                int64_t retries,
                base::OnceCallback<void(std::string)> provide) {
    provide_pin_ = std::move(provide);
    base::DictValue info;
    info.Set("min_length", static_cast<int>(min_length));
    info.Set("retries", static_cast<int>(retries));
    info.Set("again", unlocked_attempted_);
    unlocked_attempted_ = true;
    Send("unlock", std::move(info));
  }

  void OnBioReady(device::BioEnrollmentHandler::SensorInfo sensor) {
    unlocked_ = true;
    unlocked_attempted_ = false;
    sensor_ = std::move(sensor);
    Enumerate({}, {});
  }

  void Enumerate(std::string message, std::vector<uint8_t> added) {
    bio_->EnumerateTemplates(base::BindOnce(
        &SecurityKeys::OnHaveFingerprints, weak_factory_.GetWeakPtr(),
        std::move(message), std::move(added)));
  }

  void OnHaveFingerprints(
      std::string message,
      std::vector<uint8_t> added,
      CtapDeviceResponseCode,
      std::optional<std::map<std::vector<uint8_t>, std::string>> templates) {
    // A key with none answers with an error and no map.
    base::ListValue list;
    if (templates) {
      for (const auto& [id, label] : *templates) {
        list.Append(base::DictValue()
                        .Set("id", base::HexEncode(id))
                        .Set("name", label));
      }
    }
    base::DictValue info = base::DictValue()
                               .Set("fingerprints", std::move(list))
                               .Set("message", std::move(message))
                               .Set("max_name", static_cast<int>(
                                   sensor_.max_template_friendly_name));
    if (!added.empty()) {
      info.Set("added", base::HexEncode(added));
    }
    Send("fingerprints", std::move(info));
  }

  void OnSample(device::BioEnrollmentSampleStatus status, uint8_t remaining) {
    base::DictValue info;
    info.Set("remaining", static_cast<int>(remaining));
    info.Set("hint", Hint(status));
    if (sensor_.max_samples_for_enroll) {
      info.Set("total", static_cast<int>(*sensor_.max_samples_for_enroll));
    }
    Send("enrolling", std::move(info));
  }

  void OnEnrolled(CtapDeviceResponseCode code, std::vector<uint8_t> id) {
    enrolling_ = false;
    switch (code) {
      case CtapDeviceResponseCode::kSuccess:
        Enumerate({}, std::move(id));
        return;
      case CtapDeviceResponseCode::kCtap2ErrKeepAliveCancel:
        Enumerate({}, {});
        return;
      case CtapDeviceResponseCode::kCtap2ErrFpDatabaseFull:
        Enumerate("This key has no room for another fingerprint. Remove one "
                  "first.",
                  {});
        return;
      case CtapDeviceResponseCode::kCtap2ErrUserActionTimeout:
      case CtapDeviceResponseCode::kCtap2ErrActionTimeout:
        Enumerate("The sensor wasn’t touched in time. Try again.", {});
        return;
      default:
        Cancel();
        Finish("failed", Unknown(code));
    }
  }

  void OnFingerprintChanged(std::string failure, CtapDeviceResponseCode code) {
    Enumerate(code == CtapDeviceResponseCode::kSuccess ? std::string()
                                                       : std::move(failure),
              {});
  }

  void OnBioError(device::BioEnrollmentHandler::Error error) {
    using Error = device::BioEnrollmentHandler::Error;
    std::string message;
    switch (error) {
      case Error::kAuthenticatorRemoved:
        message = "The key was unplugged.";
        break;
      case Error::kAuthenticatorResponseInvalid:
        message = "The key gave an answer Stead couldn’t read. Try again.";
        break;
      case Error::kSoftPINBlock:
        message =
            "Too many wrong PINs for now. Unplug the key, plug it back in and "
            "try again.";
        break;
      case Error::kHardPINBlock:
        message =
            "This key is locked after too many wrong PINs. Reset it to use it "
            "again.";
        break;
      case Error::kNoPINSet:
        message =
            "This key has no PIN. Set one first, then add fingerprints to it.";
        break;
      case Error::kAuthenticatorMissingBioEnrollment:
        message = "This security key has no fingerprint sensor.";
        break;
      case Error::kForcePINChange:
        message = "This key needs a new PIN first. Set one, then try again.";
        break;
    }
    Cancel();
    Finish("failed", std::move(message));
  }

  struct Signin {
    std::vector<uint8_t> id;
    std::string site;
    std::string user;
    std::string display;
  };

  std::unique_ptr<device::FidoDiscoveryFactory> discovery_;
  std::unique_ptr<device::CredentialManagementHandler> signins_;
  std::unique_ptr<device::BioEnrollmentHandler> bio_;
  device::BioEnrollmentHandler::SensorInfo sensor_;
  bool enrolling_ = false;
  base::OnceCallback<void(std::string)> provide_pin_;
  std::vector<Signin> list_;
  bool unlocked_ = false;
  bool unlocked_attempted_ = false;
  std::unique_ptr<device::SetPINRequestHandler> set_pin_;
  std::unique_ptr<device::ResetRequestHandler> reset_;
  bool has_pin_ = false;
  std::optional<int64_t> retries_;
  uint32_t min_length_ = device::kMinPinLength;
  base::WeakPtrFactory<SecurityKeys> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Section> MakeSecurityKeys(Profile* profile,
                                          base::RepeatingClosure changed,
                                          Section::Emit emit) {
  return std::make_unique<SecurityKeys>(profile, std::move(changed),
                                        std::move(emit));
}

}  // namespace stead::settings
