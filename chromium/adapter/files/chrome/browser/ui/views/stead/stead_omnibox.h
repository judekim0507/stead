// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_OMNIBOX_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_OMNIBOX_H_

#include <stddef.h>

#include <memory>
#include <optional>
#include <string>

#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "components/omnibox/browser/autocomplete_controller.h"
#include "url/gurl.h"

class Profile;
struct AutocompleteMatch;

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
  // The field's text for the highlight: what was typed plus its inline
  // completion for the first suggestion, else the suggestion's own text.
  // `completion` is how much of the end is completion (to select it).
  std::u16string FieldText(size_t* completion) const;
  const std::u16string& typed() const { return typed_; }

  // The suggestion at `index`, if any.
  const AutocompleteMatch* MatchAt(int index) const;
  // The search engine's name ("Google").
  std::u16string EngineName() const;

  // AutocompleteController::Observer:
  void OnResultChanged(AutocompleteController* controller,
                       bool default_match_changed) override;

 private:
  void Start(bool focus, bool prevent_inline);

  raw_ptr<Profile> profile_;
  base::RepeatingClosure changed_;
  std::unique_ptr<AutocompleteController> controller_;
  GURL page_url_;
  std::u16string page_title_;
  std::u16string typed_;
  bool editing_ = false;
  bool prevent_inline_ = false;
  int selected_ = -1;
};

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_OMNIBOX_H_
