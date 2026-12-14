// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SCHEME_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SCHEME_H_

#include <string>
#include <string_view>

#include "base/strings/string_util.h"

namespace stead {

// Stead's own pages read stead://settings, as Brave's read brave://. Inside,
// they stay chrome:// pages: only what the address field shows and takes
// changes, and chrome:// still works when typed.
inline constexpr std::u16string_view kSteadPrefix = u"stead://";
inline constexpr std::u16string_view kChromePrefix = u"chrome://";

// "chrome://flags" as the address field shows it: "stead://flags".
inline std::u16string SteadDisplayURL(std::u16string text) {
  if (base::StartsWith(text, kChromePrefix,
                       base::CompareCase::INSENSITIVE_ASCII)) {
    text.replace(0, kChromePrefix.size(), kSteadPrefix);
  }
  return text;
}

// What was typed, for Chrome's autocomplete: "stead://fl" → "chrome://fl".
inline std::u16string ChromeURLFromTyped(std::u16string text) {
  const size_t start = text.find_first_not_of(u" \t");
  if (start != std::u16string::npos &&
      base::StartsWith(std::u16string_view(text).substr(start), kSteadPrefix,
                       base::CompareCase::INSENSITIVE_ASCII)) {
    text.replace(start, kSteadPrefix.size(), kChromePrefix);
  }
  return text;
}

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SCHEME_H_
