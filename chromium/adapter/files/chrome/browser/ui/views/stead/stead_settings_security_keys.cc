// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Security keys: setting or changing a USB key's PIN, resetting it, and the
// sign-ins (passkeys) stored on it. Each
// runs as a conversation with the key, so progress goes to the window as
// "security_key" events with a "step":
//   pin       the key wants a PIN: {has_pin, retries?, min_length}
//   pin_wrong the current PIN was wrong: {retries}
//   confirm   a reset was sent; touch the key again to confirm it
//   unlock    the key's sign-ins need its PIN: {min_length, retries, again}
//   signins   what the key holds: {signins: [{id, site, user}], message?}
//   done      finished: {message}
//   failed    stopped: {message}
// Mirrors chrome/browser/ui/webui/settings/settings_security_key_handler.cc.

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
    if (discovery_) {
      runner->DeleteSoon(FROM_HERE, std::move(discovery_));
    }
    provide_pin_.Reset();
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

  struct Signin {
    std::vector<uint8_t> id;
    std::string site;
    std::string user;
    std::string display;
  };

  std::unique_ptr<device::FidoDiscoveryFactory> discovery_;
  std::unique_ptr<device::CredentialManagementHandler> signins_;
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
