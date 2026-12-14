// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_OMNIBOX_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_OMNIBOX_H_

#include <stddef.h>

#include <stdint.h>

#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "components/omnibox/browser/autocomplete_controller.h"
#include "url/gurl.h"

class Profile;
class TemplateURL;
class TemplateURLService;
struct AutocompleteMatch;

#include "chrome/browser/ui/views/stead/stead_settings.h"

namespace stead {

// The sidebar's address field, run by Chrome's own autocomplete: the same
// providers, ranking, inline completion and search suggestions as Chrome's
// omnibox, with the sidebar drawing the results.
class SteadOmnibox : public AutocompleteController::Observer {
 public:
  // `changed` runs whenever the suggestions or the selection change.
  SteadOmnibox(Profile* profile, base::RepeatingClosure changed);
  SteadOmnibox(const SteadOmnibox&) = delete;
  SteadOmnibox& operator=(const SteadOmnibox&) = delete;
  ~SteadOmnibox() override;

  // Editing starts with `text` in the field (the page's address, or its
  // search terms): suggestions for the field as it stands.
  void Begin(const GURL& page_url,
             const std::u16string& page_title,
             const std::u16string& text);
  // An open tab, for Search Tabs.
  struct TabRow {
    uint64_t id = 0;
    std::u16string title;
    GURL url;
    // The space it is in, when that isn't the one shown; else empty.
    std::u16string space;
  };
  // Search Tabs: the rows are `tabs`, in order, kept to those whose title or
  // address holds every word typed. Ends with the next Begin(). With
  // `until_typed`, the tabs show only while the field is empty, and anything
  // typed is an address, as after Begin().
  void BeginTabs(std::vector<TabRow> tabs, bool until_typed = false);
  bool searching_tabs() const { return searching_tabs_; }
  // Whether the tabs listed give way to an address once something is typed.
  bool tabs_until_typed() const { return idle_tabs_.has_value(); }
  // The tab at row `index`, while searching tabs.
  const TabRow* TabAt(int index) const;

  // The person typed: `text` is the whole field. Deleting asks for no inline
  // completion, as in Chrome.
  void Update(const std::u16string& text, bool deleting);
  // Editing ended. The last suggestions stay until the next Begin(), so a
  // click that ended editing can still open one.
  void End();

  bool editing() const { return editing_; }
  const AutocompleteResult& result() const { return controller_->result(); }
  // The highlighted suggestion; -1 for none.
  int selected() const { return selected_; }
  // Moves the highlight by `delta`, clamped. Returns whether it moved.
  bool Move(int delta);
  // The pointer is over suggestion `index`: it is highlighted, and what Enter
  // opens, but the field keeps its text.
  void Point(int index);
  // The highlight came from the pointer since the field last changed.
  bool pointed() const { return pointed_; }

  // Site search, Chrome's keyword mode ("Tab to search"). The suggestion
  // whose site Tab would search: the highlighted one, if it has a site, or
  // else, while the first row is highlighted, one whose site's name starts
  // with what is typed ("y", YouTube).
  // Null while searching a site, or with none on offer.
  const AutocompleteMatch* TabOffer() const;
  // That site's engine.
  const TemplateURL* TabTarget() const;
  // The site being searched; null when searching the default engine.
  const TemplateURL* Site() const;
  // The page that offered the site, for its favicon.
  const GURL& site_page() const { return site_page_; }
  // Tab: searches TabTarget() with an empty field. Returns whether it did.
  bool EnterSite();
  // Backspace at the field's start: back to the default engine, keeping
  // what is typed. Returns whether a site was being searched.
  bool LeaveSite();
  // Where Enter goes in an empty site search: the site's home page.
  GURL SiteHome() const;
  // The field's text for the highlight: what was typed plus its inline
  // completion for the first suggestion, else the suggestion's own text.
  // `completion` is how much of the end is completion (to select it).
  std::u16string FieldText(size_t* completion) const;
  const std::u16string& typed() const { return typed_; }

  // The rows as shown: the first suggestion, then settings named like
  // what's typed, then the other suggestions.
  int RowCount() const;
  // The suggestion at row `index`, if it is one.
  const AutocompleteMatch* MatchAt(int index) const;
  // The setting at row `index`, if it is one.
  const SteadSettingsMatch* SettingAt(int index) const;
  // The search engine's name ("Google").
  std::u16string EngineName() const;
  // The name of the engine `match` searches with.
  std::u16string EngineNameFor(const AutocompleteMatch& match) const;

  // AutocompleteController::Observer:
  void OnResultChanged(AutocompleteController* controller,
                       bool default_match_changed) override;

 private:
  void Start(bool focus, bool prevent_inline);
  // Search Tabs: keeps the tabs that match what is typed.
  void FilterTabs();
  // How many of the autocomplete results are shown.
  int MatchCount() const;
  TemplateURLService* service() const;

  raw_ptr<Profile> profile_;
  base::RepeatingClosure changed_;
  std::unique_ptr<AutocompleteController> controller_;
  GURL page_url_;
  std::u16string page_title_;
  std::u16string typed_;
  bool editing_ = false;
  bool prevent_inline_ = false;
  int selected_ = -1;
  bool pointed_ = false;
  // The searched site's keyword ("youtube.com"); empty for none.
  std::u16string keyword_;
  GURL site_page_;
  std::vector<SteadSettingsMatch> settings_;
  bool searching_tabs_ = false;
  std::vector<TabRow> tabs_;
  // The tabs listed while the field is empty, for BeginTabs(until_typed).
  std::optional<std::vector<TabRow>> idle_tabs_;
  // Indices into `tabs_` of the rows shown.
  std::vector<size_t> shown_tabs_;
};

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_OMNIBOX_H_
