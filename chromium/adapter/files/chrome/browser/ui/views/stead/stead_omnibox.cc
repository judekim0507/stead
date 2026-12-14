// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_omnibox.h"

#include <algorithm>
#include <utility>

#include "chrome/browser/autocomplete/chrome_autocomplete_provider_client.h"
#include "chrome/browser/autocomplete/chrome_autocomplete_scheme_classifier.h"
#include "base/i18n/case_conversion.h"
#include "base/strings/string_split.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_scheme.h"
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

// At most this many rows, settings included.
constexpr int kMaxRows = 8;
constexpr size_t kMaxSettings = 2;

// Settings are offered for words, not for addresses.
bool LooksLikeWords(std::u16string_view text) {
  const std::u16string_view trimmed =
      base::TrimWhitespace(text, base::TRIM_ALL);
  return trimmed.size() >= 3 &&
         trimmed.find_first_of(u"./:") == std::u16string_view::npos;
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
  searching_tabs_ = false;
  idle_tabs_.reset();
  tabs_.clear();
  shown_tabs_.clear();
  page_url_ = page_url;
  page_title_ = page_title;
  typed_ = text;
  selected_ = -1;
  keyword_.clear();
  site_page_ = GURL();
  Start(/*focus=*/true, /*prevent_inline=*/true);
}

void SteadOmnibox::Update(const std::u16string& text, bool deleting) {
  if (!editing_) {
    return;
  }
  typed_ = text;
  if (idle_tabs_) {
    // The tabs while the field is empty; an address once anything is typed.
    if (text.empty()) {
      if (!searching_tabs_) {
        controller_->Stop(AutocompleteStopReason::kInteraction);
        searching_tabs_ = true;
        tabs_ = *idle_tabs_;
        settings_.clear();
      }
    } else if (searching_tabs_) {
      searching_tabs_ = false;
      tabs_.clear();
      shown_tabs_.clear();
    }
  }
  if (searching_tabs_) {
    FilterTabs();
    return;
  }
  Start(/*focus=*/false, deleting);
}

void SteadOmnibox::BeginTabs(std::vector<TabRow> tabs, bool until_typed) {
  controller_->Stop(AutocompleteStopReason::kInteraction);
  editing_ = true;
  searching_tabs_ = true;
  if (until_typed) {
    idle_tabs_ = tabs;
  } else {
    idle_tabs_.reset();
  }
  tabs_ = std::move(tabs);
  page_url_ = GURL();
  page_title_.clear();
  typed_.clear();
  keyword_.clear();
  site_page_ = GURL();
  settings_.clear();
  FilterTabs();
}

void SteadOmnibox::FilterTabs() {
  const std::vector<std::u16string> words =
      base::SplitString(base::i18n::ToLower(typed_), u" \t",
                        base::TRIM_WHITESPACE, base::SPLIT_WANT_NONEMPTY);
  shown_tabs_.clear();
  for (size_t i = 0; i < tabs_.size() && shown_tabs_.size() < kMaxRows; ++i) {
    const TabRow& tab = tabs_[i];
    const std::u16string text = base::i18n::ToLower(
        tab.title + u" " + SteadDisplayURL(base::UTF8ToUTF16(tab.url.spec())) +
        u" " + tab.space);
    if (std::ranges::all_of(words, [&](const std::u16string& word) {
          return text.find(word) != std::u16string::npos;
        })) {
      shown_tabs_.push_back(i);
    }
  }
  // Enter switches to the first: on opening, the tab used last.
  selected_ = shown_tabs_.empty() ? -1 : 0;
  pointed_ = false;
  changed_.Run();
}

const SteadOmnibox::TabRow* SteadOmnibox::TabAt(int index) const {
  if (!searching_tabs_ || index < 0 ||
      static_cast<size_t>(index) >= shown_tabs_.size()) {
    return nullptr;
  }
  return &tabs_[shown_tabs_[static_cast<size_t>(index)]];
}

void SteadOmnibox::End() {
  if (!editing_) {
    return;
  }
  editing_ = false;
  keyword_.clear();
  site_page_ = GURL();
  controller_->Stop(AutocompleteStopReason::kInteraction);
  changed_.Run();
}

void SteadOmnibox::Start(bool focus, bool prevent_inline) {
  prevent_inline_ = prevent_inline;
  pointed_ = false;
  const bool blank = IsBlankPage(page_url_);
  // Searching a site, autocomplete takes "<keyword> <query>", as from
  // Chrome's omnibox in keyword mode.
  // stead://flags is typed for chrome://flags.
  const std::u16string text = keyword_.empty()
                                  ? ChromeURLFromTyped(typed_)
                                  : keyword_ + u" " + typed_;
  AutocompleteInput input(
      text, text.size(),
      blank ? metrics::OmniboxEventProto::INSTANT_NTP_WITH_OMNIBOX_AS_STARTING_FOCUS
            : metrics::OmniboxEventProto::OTHER,
      ChromeAutocompleteSchemeClassifier(profile_));
  if (!blank && page_url_.is_valid()) {
    input.set_current_url(page_url_);
  }
  input.set_current_title(page_title_);
  input.set_prevent_inline_autocomplete(prevent_inline || !keyword_.empty());
  input.set_in_keyword_mode(!keyword_.empty());
  input.set_allow_exact_keyword_match(!keyword_.empty());
  input.set_focus_type(focus ? metrics::OmniboxFocusType::INTERACTION_FOCUS
                             : metrics::OmniboxFocusType::INTERACTION_DEFAULT);
  settings_.clear();
  if (keyword_.empty() && LooksLikeWords(typed_)) {
    settings_ = SearchSteadSettings(base::UTF16ToUTF8(
        base::TrimWhitespace(typed_, base::TRIM_ALL)));
    if (settings_.size() > kMaxSettings) {
      settings_.resize(kMaxSettings);
    }
  }
  controller_->Start(input);
  // The synchronous providers have already answered; show them now.
  OnResultChanged(controller_.get(), true);
}

void SteadOmnibox::OnResultChanged(AutocompleteController* controller,
                                   bool default_match_changed) {
  if (!editing_ || searching_tabs_) {
    return;
  }
  const int rows = RowCount();
  // Typing highlights the first suggestion (what Enter opens), as in
  // Chrome; on focus nothing is highlighted until an arrow key.
  const bool typed = (!typed_.empty() || !keyword_.empty()) &&
                     controller_->input().focus_type() !=
                                            metrics::OmniboxFocusType::
                                                INTERACTION_FOCUS;
  if (!rows) {
    selected_ = -1;
  } else if (typed && default_match_changed) {
    selected_ = 0;
  } else {
    selected_ = std::min(selected_, rows - 1);
  }
  changed_.Run();
}

bool SteadOmnibox::Move(int delta) {
  const int count = RowCount();
  if (!editing_ || !count) {
    return false;
  }
  const int next = std::clamp(selected_ + delta, 0, count - 1);
  if (next == selected_) {
    return false;
  }
  selected_ = next;
  pointed_ = false;
  changed_.Run();
  return true;
}

void SteadOmnibox::Point(int index) {
  if (!editing_ || (!MatchAt(index) && !SettingAt(index) && !TabAt(index)) ||
      (index == selected_ && pointed_)) {
    return;
  }
  selected_ = index;
  pointed_ = true;
  changed_.Run();
}

TemplateURLService* SteadOmnibox::service() const {
  return TemplateURLServiceFactory::GetForProfile(profile_);
}

const AutocompleteMatch* SteadOmnibox::TabOffer() const {
  if (!editing_ || searching_tabs_ || !keyword_.empty() || !service()) {
    return nullptr;
  }
  const AutocompleteMatch* selected = MatchAt(std::max(selected_, 0));
  if (selected && !selected->associated_keyword.empty()) {
    return selected;
  }
  // Arrowed or pointed to another row, only that row's own site counts.
  if (selected_ > 0) {
    return nullptr;
  }
  const std::u16string_view typed =
      base::TrimWhitespace(typed_, base::TRIM_ALL);
  if (typed.empty()) {
    return nullptr;
  }
  for (const AutocompleteMatch& match : result()) {
    const TemplateURL* site =
        match.associated_keyword.empty()
            ? nullptr
            : service()->GetTemplateURLForKeyword(match.associated_keyword);
    if (site &&
        (base::StartsWith(site->keyword(), typed,
                          base::CompareCase::INSENSITIVE_ASCII) ||
         base::StartsWith(site->short_name(), typed,
                          base::CompareCase::INSENSITIVE_ASCII))) {
      return &match;
    }
  }
  return nullptr;
}

const TemplateURL* SteadOmnibox::TabTarget() const {
  const AutocompleteMatch* offer = TabOffer();
  return offer ? service()->GetTemplateURLForKeyword(offer->associated_keyword)
               : nullptr;
}

const TemplateURL* SteadOmnibox::Site() const {
  return keyword_.empty() || !service()
             ? nullptr
             : service()->GetTemplateURLForKeyword(keyword_);
}

bool SteadOmnibox::EnterSite() {
  const TemplateURL* site = TabTarget();
  if (!site) {
    return false;
  }
  site_page_ = TabOffer()->destination_url;
  keyword_ = site->keyword();
  typed_.clear();
  selected_ = -1;
  Start(/*focus=*/false, /*prevent_inline=*/true);
  return true;
}

bool SteadOmnibox::LeaveSite() {
  if (!editing_ || keyword_.empty()) {
    return false;
  }
  keyword_.clear();
  site_page_ = GURL();
  selected_ = -1;
  Start(/*focus=*/false, /*prevent_inline=*/true);
  return true;
}

GURL SteadOmnibox::SiteHome() const {
  const TemplateURL* site = Site();
  if (!site) {
    return GURL();
  }
  const GURL url(site->url());
  return url.is_valid() ? url.GetWithEmptyPath() : GURL();
}

std::u16string SteadOmnibox::FieldText(size_t* completion) const {
  *completion = 0;
  const AutocompleteMatch* match = MatchAt(selected_);
  // A setting leaves the field as typed.
  if (!match) {
    return typed_;
  }
  // A site's suggestions carry its keyword; the badge shows it instead.
  if (!keyword_.empty()) {
    if (selected_ == 0) {
      return typed_;
    }
    const std::u16string prefix = keyword_ + u" ";
    return match->fill_into_edit.starts_with(prefix)
               ? match->fill_into_edit.substr(prefix.size())
               : match->fill_into_edit;
  }
  if (selected_ == 0 && match->allowed_to_be_default_match) {
    if (!prevent_inline_ && !match->inline_autocompletion.empty()) {
      *completion = match->inline_autocompletion.size();
      return typed_ + match->inline_autocompletion;
    }
    return typed_;
  }
  return SteadDisplayURL(match->fill_into_edit);
}

namespace {

// Chrome's tips ("Type @history to…") and message-only rows can't be
// opened; the sidebar shows only suggestions that go somewhere.
bool Openable(const AutocompleteMatch& match) {
  return match.type != omnibox::AutocompleteMatchType::kNullResultMessage &&
         match.iph_type == IphType::kNone;
}

}  // namespace

int SteadOmnibox::MatchCount() const {
  const int openable = static_cast<int>(
      std::ranges::count_if(result(), [](const AutocompleteMatch& match) {
        return Openable(match);
      }));
  return std::min(openable, kMaxRows - static_cast<int>(settings_.size()));
}

int SteadOmnibox::RowCount() const {
  if (searching_tabs_) {
    return static_cast<int>(shown_tabs_.size());
  }
  return MatchCount() + static_cast<int>(settings_.size());
}

// Row 0 is the first suggestion (what Enter opens as typed), settings
// follow it, then the rest.
const AutocompleteMatch* SteadOmnibox::MatchAt(int index) const {
  const int matches = MatchCount();
  const int settings = static_cast<int>(settings_.size());
  if (index < 0 || !matches || searching_tabs_) {
    return nullptr;
  }
  int match = -1;
  if (index == 0) {
    match = 0;
  } else if (index > settings) {
    match = index - settings;
  }
  if (match < 0 || match >= matches) {
    return nullptr;
  }
  for (const AutocompleteMatch& candidate : result()) {
    if (Openable(candidate) && match-- == 0) {
      return &candidate;
    }
  }
  return nullptr;
}

const SteadSettingsMatch* SteadOmnibox::SettingAt(int index) const {
  const int settings = static_cast<int>(settings_.size());
  if (searching_tabs_) {
    return nullptr;
  }
  // With no suggestions yet, the settings are the rows.
  const int first = MatchCount() ? 1 : 0;
  const int at = index - first;
  if (at < 0 || at >= settings) {
    return nullptr;
  }
  return &settings_[static_cast<size_t>(at)];
}

std::u16string SteadOmnibox::EngineName() const {
  const TemplateURL* engine =
      service() ? service()->GetDefaultSearchProvider() : nullptr;
  return engine ? engine->short_name() : std::u16string();
}

std::u16string SteadOmnibox::EngineNameFor(
    const AutocompleteMatch& match) const {
  const TemplateURL* engine =
      service() ? match.GetTemplateURL(service()) : nullptr;
  return engine ? engine->short_name() : EngineName();
}

}  // namespace stead
