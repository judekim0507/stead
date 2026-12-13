// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_WEB_STORE_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_WEB_STORE_H_

#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"

namespace stead {

// The Chrome Web Store, made to install into Stead. Ungoogled Chromium
// removes Chrome's own store integration, so the store asks to switch to
// Chrome and greys out its button. On the store's pages only, a small script
// in an isolated world hides that banner and turns "Add to Chrome" into a
// working "Add to Stead": it downloads the extension from the store's own
// link, and Chromium's install prompt takes it from there (patch 0008).
// Every other page is untouched.
class SteadWebStore : public content::WebContentsObserver,
                      public content::WebContentsUserData<SteadWebStore> {
 public:
  SteadWebStore(const SteadWebStore&) = delete;
  SteadWebStore& operator=(const SteadWebStore&) = delete;
  ~SteadWebStore() override;

  // content::WebContentsObserver:
  void DidFinishNavigation(content::NavigationHandle* navigation) override;
  void DOMContentLoaded(content::RenderFrameHost* frame) override;

 private:
  friend class content::WebContentsUserData<SteadWebStore>;
  explicit SteadWebStore(content::WebContents* contents);

  void Inject(content::RenderFrameHost* frame);

  WEB_CONTENTS_USER_DATA_KEY_DECL();
};

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_WEB_STORE_H_
