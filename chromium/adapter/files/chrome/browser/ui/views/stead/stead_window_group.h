// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_WINDOW_GROUP_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_WINDOW_GROUP_H_

#include <map>
#include <string>

class BrowserWindowInterface;

namespace stead {

// A Chromium window holds one profile's tabs. Spaces on different data still
// share one window to the eye: each data's window in a group stands in the
// same place, and only the one showing the space turned to is on screen.
// The session keeps each window's group and whether it was the one shown.
inline constexpr char kWindowGroupKey[] = "stead.group";
inline constexpr char kWindowShownKey[] = "stead.shown";

// The session's extra data for a window: its group, from its sidebar host.
// Set once a host exists; read when the session file is rewritten.
using WindowDataGetter =
    std::map<std::string, std::string> (*)(BrowserWindowInterface* browser);
inline WindowDataGetter& WindowDataHook() {
  static WindowDataGetter getter = nullptr;
  return getter;
}

// The extra data of the window session restore is making, while it makes
// it: the window's sidebar host joins the group it names.
inline const std::map<std::string, std::string>*& RestoringWindowData() {
  static const std::map<std::string, std::string>* data = nullptr;
  return data;
}

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_WINDOW_GROUP_H_
