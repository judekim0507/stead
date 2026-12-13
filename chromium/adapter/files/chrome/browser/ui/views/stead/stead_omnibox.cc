// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_omnibox.h"

#include <algorithm>
#include <utility>

#include "chrome/browser/autocomplete/chrome_autocomplete_provider_client.h"
#include "chrome/browser/autocomplete/chrome_autocomplete_scheme_classifier.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "components/omnibox/browser/autocomplete_classifier.h"
#include "components/omnibox/browser/autocomplete_controller_config.h"
#include "components/omnibox/browser/autocomplete_enums.h"
#include "components/omnibox/browser/autocomplete_input.h"
#include "components/omnibox/browser/autocomplete_match.h"
#include "components/omnibox/browser/autocomplete_result.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"
#include "third_party/metrics_proto/omnibox_event.pb.h"
#include "third_party/metrics_proto/omnibox_focus_type.pb.h"
#include "url/url_constants.h"

namespace stead {

namespace {

// A blank page gets suggestions as Chrome's new tab page does.
bool IsBlankPage(const GURL& url) {
  return url.is_empty() || url.IsAboutBlank() ||
         (url.SchemeIs("chrome") &&
          (url.host() == "newtab" || url.host() == "new-tab-page"));
}

}  // namespace

SteadOmnibox::SteadOmnibox(Profile* profile, base::RepeatingClosure changed)
    : profile_(profile), changed_(std::move(changed)) {
  controller_ = std::make_unique<AutocompleteController>(
      std::make_unique<ChromeAutocompleteProviderClient>(profile_),
      AutocompleteControllerConfig{
          .provider_types = AutocompleteClassifier::DefaultOmniboxProviders()});
  controller_->AddObserver(this);
}

SteadOmnibox::~SteadOmnibox() {
  controller_->RemoveObserver(this);
}

void SteadOmnibox::Begin(const GURL& page_url,
                         const std::u16string& page_title,
                         const std::u16string& text) {
  editing_ = true;
  page_url_ = page_url;
  page_title_ = page_title;
  typed_ = text;
  selected_ = -1;
  Start(/*focus=*/true, /*prevent_inline=*/true);
}

void SteadOmnibox::Update(const std::u16string& text, bool deleting) {
  if (!editing_) {
    return;
  }
  typed_ = text;
  Start(/*focus=*/false, deleting);
}

void SteadOmnibox::End() {
  if (!editing_) {
    return;
  }
  editing_ = false;
  controller_->Stop(AutocompleteStopReason::kInteraction);
  changed_.Run();
}

void SteadOmnibox::Start(bool focus, bool prevent_inline) {
  prevent_inline_ = prevent_inline;
  const bool blank = IsBlankPage(page_url_);
  AutocompleteInput input(
      typed_, typed_.size(),
      blank ? metrics::OmniboxEventProto::INSTANT_NTP_WITH_OMNIBOX_AS_STARTING_FOCUS
            : metrics::OmniboxEventProto::OTHER,
      ChromeAutocompleteSchemeClassifier(profile_));
  if (!blank && page_url_.is_valid()) {
    input.set_current_url(page_url_);
  }
  input.set_current_title(page_title_);
  input.set_prevent_inline_autocomplete(prevent_inline);
  input.set_focus_type(focus ? metrics::OmniboxFocusType::INTERACTION_FOCUS
                             : metrics::OmniboxFocusType::INTERACTION_DEFAULT);
  controller_->Start(input);
  // The synchronous providers have already answered; show them now.
  OnResultChanged(controller_.get(), true);
}

void SteadOmnibox::OnResultChanged(AutocompleteController* controller,
                                   bool default_match_changed) {
  if (!editing_) {
    return;
  }
  const AutocompleteResult& matches = controller_->result();
  // Typing highlights the first suggestion (what Enter opens), as in
  // Chrome; on focus nothing is highlighted until an arrow key.
  const bool typed = !typed_.empty() && controller_->input().focus_type() !=
                                            metrics::OmniboxFocusType::
                                                INTERACTION_FOCUS;
  if (matches.empty()) {
    selected_ = -1;
  } else if (typed && default_match_changed) {
    selected_ = 0;
  } else {
    selected_ = std::min(selected_, static_cast<int>(matches.size()) - 1);
  }
  changed_.Run();
}

bool SteadOmnibox::Move(int delta) {
  const int count = static_cast<int>(result().size());
  if (!editing_ || !count) {
    return false;
  }
  const int next = std::clamp(selected_ + delta, 0, count - 1);
  if (next == selected_) {
    return false;
  }
  selected_ = next;
  changed_.Run();
  return true;
}

std::u16string SteadOmnibox::FieldText(size_t* completion) const {
  *completion = 0;
  const AutocompleteMatch* match = MatchAt(selected_);
  if (!match) {
    return typed_;
  }
  if (selected_ == 0 && match->allowed_to_be_default_match) {
    if (!prevent_inline_ && !match->inline_autocompletion.empty()) {
      *completion = match->inline_autocompletion.size();
      return typed_ + match->inline_autocompletion;
    }
    return typed_;
  }
  return match->fill_into_edit;
}

const AutocompleteMatch* SteadOmnibox::MatchAt(int index) const {
  if (index < 0 || static_cast<size_t>(index) >= result().size()) {
    return nullptr;
  }
  return &result().match_at(static_cast<size_t>(index));
}

std::u16string SteadOmnibox::EngineName() const {
  const TemplateURLService* service =
      TemplateURLServiceFactory::GetForProfile(profile_);
  const TemplateURL* engine =
      service ? service->GetDefaultSearchProvider() : nullptr;
  return engine ? engine->short_name() : std::u16string();
}

}  // namespace stead
