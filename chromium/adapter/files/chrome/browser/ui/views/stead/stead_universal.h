// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_UNIVERSAL_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_UNIVERSAL_H_

namespace stead {

// Keeps the settings Stead shows once for every profile the same in each:
// the search engine, appearance, what opens on launch, the downloads
// folder and languages. Chromium keeps them per profile; a change in any
// profile is written into the others, and a profile that loads later takes
// them on. The values live in Local State's "stead.universal". Starting
// again does nothing.
void StartUniversalSettings();

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_UNIVERSAL_H_
