// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_web_store.h"

#include "base/functional/callback_helpers.h"
#include "chrome/common/chrome_isolated_world_ids.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "url/gurl.h"
#include "url/url_constants.h"

namespace stead {

namespace {

bool IsWebStore(const GURL& url) {
  return url.SchemeIs(url::kHttpsScheme) &&
         url.host() == "chromewebstore.google.com";
}

// Runs once per document, in its own world: the store's scripts can't see
// or undo it. The store renders as it goes and navigates without reloading,
// so it watches the page, fixing only what appears, at most once a frame.
constexpr char16_t kScript[] = uR"JS((() => {
  if (window.__stead) return;
  window.__stead = true;

  const version = (navigator.userAgent.match(/Chrome\/([\d.]+)/) || [])[1] ||
                  '159.0.0.0';
  const itemId = () =>
      (location.pathname.match(/\/detail\/(?:[^/]+\/)?([a-p]{32})(?:\/|$)/) ||
       [])[1];

  // The store's own download link; Chromium asks before installing.
  const install = (event) => {
    const id = itemId();
    if (!id) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    location.href =
        'https://clients2.google.com/service/update2/crx?response=redirect' +
        '&prodversion=' + version + '&acceptformat=crx3' +
        '&x=id%3D' + id + '%26installsource%3Dondemand%26uc';
  };

  const relabel = (element) => {
    const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
    for (let node; (node = walker.nextNode());) {
      if (node.data.includes('Chrome')) {
        node.data = node.data.replace(/\bChrome\b/g, 'Stead');
      }
    }
  };

  const fix = () => {
    // "Switch to Chrome to install extensions and themes": the box holding
    // it and its "Install Chrome" link goes.
    const text = document.evaluate(
        '//*[contains(text(), "Switch to Chrome")]', document, null,
        XPathResult.FIRST_ORDERED_NODE_TYPE, null).singleNodeValue;
    if (text) {
      let box = text;
      for (let i = 0; i < 6 && box.parentElement &&
                      !box.textContent.includes('Install Chrome');
           i++) {
        box = box.parentElement;
      }
      if (box.textContent.includes('Install Chrome') &&
          box !== document.body && box.style.display !== 'none') {
        box.style.display = 'none';
      }
    }
    for (const button of document.querySelectorAll('button')) {
      const label = button.textContent.trim();
      if (label === 'Add to Chrome' || label === 'Add to Stead') {
        if (label !== 'Add to Stead') relabel(button);
        if (button.disabled) button.disabled = false;
        if (button.hasAttribute('aria-disabled')) {
          button.removeAttribute('aria-disabled');
        }
        if (!button.__stead) {
          button.__stead = true;
          button.addEventListener('click', install, true);
        }
      }
    }
  };

  let queued = false;
  const queue = () => {
    if (queued) return;
    queued = true;
    requestAnimationFrame(() => {
      queued = false;
      fix();
    });
  };
  new MutationObserver(queue).observe(document, {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: ['disabled', 'aria-disabled'],
  });
  queue();
})();)JS";

}  // namespace

SteadWebStore::SteadWebStore(content::WebContents* contents)
    : content::WebContentsObserver(contents),
      content::WebContentsUserData<SteadWebStore>(*contents) {}

SteadWebStore::~SteadWebStore() = default;

void SteadWebStore::DidFinishNavigation(content::NavigationHandle* navigation) {
  // As soon as a store page commits, so the banner never shows.
  if (navigation->IsInPrimaryMainFrame() && navigation->HasCommitted() &&
      !navigation->IsSameDocument() && !navigation->IsErrorPage()) {
    Inject(navigation->GetRenderFrameHost());
  }
}

void SteadWebStore::DOMContentLoaded(content::RenderFrameHost* frame) {
  if (frame->IsInPrimaryMainFrame()) {
    Inject(frame);
  }
}

void SteadWebStore::Inject(content::RenderFrameHost* frame) {
  if (frame && IsWebStore(frame->GetLastCommittedURL())) {
    frame->ExecuteJavaScriptInIsolatedWorld(kScript, base::NullCallback(),
                                            ISOLATED_WORLD_ID_CHROME_INTERNAL);
  }
}

WEB_CONTENTS_USER_DATA_KEY_IMPL(SteadWebStore);

}  // namespace stead
