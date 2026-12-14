// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SPACES_MENU_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SPACES_MENU_H_

#ifdef __OBJC__
@class NSMenu;
@class NSMenuItem;

namespace stead {

// Makes `item`, Chrome's Profiles menu in the menu bar, the Spaces menu, as
// in Arc: every space in order, each by its color, the first nine with
// Control-1 to 9 (the sidebar takes those keys first) and a check by the one
// the front window shows; then New Space… and Edit Spaces….
void MakeSpacesMenu(NSMenuItem* item);

// Adds the spaces to the Dock icon's menu, each turning the front window to
// it; returns whether there were any (none without a window).
bool AddSpacesToDockMenu(NSMenu* menu);

}  // namespace stead
#endif  // __OBJC__

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SPACES_MENU_H_
