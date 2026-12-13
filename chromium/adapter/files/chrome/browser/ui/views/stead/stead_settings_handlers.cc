// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Protocol handlers: sites that open mailto: and other links, which one each
// link opens in, and whether sites may ask to be one.

#include <algorithm>
#include <string>
#include <utility>
#include <vector>

#include "base/memory/raw_ptr.h"
#include "base/scoped_observation.h"
#include "chrome/browser/custom_handlers/protocol_handler_registry_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "components/custom_handlers/protocol_handler.h"
#include "components/custom_handlers/protocol_handler_registry.h"
#include "url/gurl.h"

namespace stead::settings {

namespace {

using custom_handlers::ProtocolHandler;
using custom_handlers::ProtocolHandlerRegistry;

base::DictValue Describe(const ProtocolHandler& handler) {
  return base::DictValue()
      .Set("protocol", handler.protocol())
      .Set("url", handler.url().spec())
      .Set("host", handler.url().host());
}

class Handlers : public Section, public ProtocolHandlerRegistry::Observer {
 public:
  Handlers(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)),
        registry_(
            ProtocolHandlerRegistryFactory::GetForBrowserContext(profile)) {
    if (registry_) {
      observation_.Observe(registry_.get());
    }
  }

  // ProtocolHandlerRegistry::Observer:
  void OnProtocolHandlerRegistryChanged() override { changed().Run(); }

  void Add(base::DictValue& out) override {
    if (!registry_) {
      return;
    }
    out.Set("handlers_enabled", registry_->enabled());
    std::vector<std::string> protocols;
    registry_->GetRegisteredProtocols(&protocols);
    std::ranges::sort(protocols);
    base::ListValue list;
    for (const std::string& protocol : protocols) {
      base::ListValue handlers;
      for (const ProtocolHandler& handler :
           registry_->GetHandlersFor(protocol)) {
        handlers.Append(
            Describe(handler).Set("default", registry_->IsDefault(handler)));
      }
      if (!handlers.empty()) {
        list.Append(base::DictValue()
                        .Set("protocol", protocol)
                        .Set("handlers", std::move(handlers)));
      }
    }
    out.Set("handlers", std::move(list));
    base::ListValue ignored;
    for (const ProtocolHandler& handler : registry_->GetIgnoredHandlers()) {
      ignored.Append(Describe(handler).Set("default", false));
    }
    out.Set("handlers_ignored", std::move(ignored));
  }

  bool Set(std::string_view key, const base::Value& value) override {
    if (key != "handlers_enabled" || !value.is_bool() || !registry_) {
      return false;
    }
    if (value.GetBool()) {
      registry_->Enable();
    } else {
      registry_->Disable();
    }
    return true;
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name != "handler_default" && name != "handler_remove" &&
        name != "handler_unignore") {
      return false;
    }
    const base::DictValue* dict = value.GetIfDict();
    const std::string* protocol = dict ? dict->FindString("protocol") : nullptr;
    const std::string* url = dict ? dict->FindString("url") : nullptr;
    if (!registry_ || !protocol || !url) {
      Fail(reply, "Missing fields.");
      return true;
    }
    const ProtocolHandler handler =
        ProtocolHandler::CreateProtocolHandler(*protocol, GURL(*url));
    if (name == "handler_default") {
      // As Chromium's own settings do: accepting it again makes it default.
      registry_->OnAcceptRegisterProtocolHandler(handler);
    } else if (name == "handler_remove") {
      registry_->RemoveHandler(handler);
    } else {
      registry_->RemoveIgnoredHandler(handler);
    }
    return true;
  }

 private:
  raw_ptr<ProtocolHandlerRegistry> registry_;
  base::ScopedObservation<ProtocolHandlerRegistry,
                          ProtocolHandlerRegistry::Observer>
      observation_{this};
};

}  // namespace

std::unique_ptr<Section> MakeHandlers(Profile* profile,
                                      base::RepeatingClosure changed,
                                      Section::Emit emit) {
  return std::make_unique<Handlers>(profile, std::move(changed),
                                    std::move(emit));
}

}  // namespace stead::settings
