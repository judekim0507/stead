// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Which space a tab belongs to, carried on its WebContents and saved in the
// session as tab extra data. Header-only: session code outside this target
// (patch 0017) saves and restores it.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SPACE_TAG_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SPACE_TAG_H_

#include <map>
#include <memory>
#include <string>
#include <utility>

#include "base/supports_user_data.h"
#include "content/public/browser/web_contents.h"

namespace stead {

inline constexpr char kSpaceExtraDataKey[] = "stead.space";
// Each visited profile has its own blank page. Remember which empty
// space was showing it. Older sessions only stored the bare tag.
inline constexpr char kEmptyTabSpace[] = "stead-empty";

class SpaceTag : public base::SupportsUserData::Data {
 public:
  explicit SpaceTag(std::string id) : id_(std::move(id)) {}
  const std::string& id() const { return id_; }

  static const void* Key() {
    static const int key = 0;
    return &key;
  }

 private:
  std::string id_;
};

// The space's id, or empty for a tab not yet placed in one.
inline std::string SpaceOf(content::WebContents* contents) {
  if (!contents) {
    return std::string();
  }
  auto* tag = static_cast<SpaceTag*>(contents->GetUserData(SpaceTag::Key()));
  return tag ? tag->id() : std::string();
}

inline void TagSpace(content::WebContents* contents, std::string id) {
  if (contents) {
    contents->SetUserData(SpaceTag::Key(),
                          std::make_unique<SpaceTag>(std::move(id)));
  }
}

inline constexpr char kBlankPrefix[] = "stead-empty:";

inline bool IsEmptyTab(content::WebContents* contents) {
  const auto id = SpaceOf(contents);
  return id == kEmptyTabSpace || id.starts_with(kBlankPrefix);
}

inline void RestoreSpaceFromExtraData(
    content::WebContents* contents,
    const std::map<std::string, std::string>& extra_data) {
  auto it = extra_data.find(kSpaceExtraDataKey);
  if (it != extra_data.end() && !it->second.empty()) {
    TagSpace(contents, it->second);
  }
}

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SPACE_TAG_H_
