// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_web_store.h"

#include <utility>

#include "base/functional/callback_helpers.h"
#include "base/json/json_writer.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "base/unguessable_token.h"
#include "base/values.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/common/chrome_isolated_world_ids.h"
#include "components/crx_file/id_util.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "extensions/common/extension.h"
#include "extensions/common/extension_set.h"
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
// Stead calls window.__stead.sync() with the installed extensions' ids; a
// removal goes back as a console message carrying the nonce, which the
// store's own scripts never see.
constexpr char16_t kScript[] = uR"JS((() => {
  if (window.__stead) return;
  let installed = new Set();
  window.__stead = {
    sync(ids) {
      installed = new Set(ids);
      queue();
    },
  };

  const version = (navigator.userAgent.match(/Chrome\/([\d.]+)/) || [])[1] ||
                  '159.0.0.0';
  const itemId = () =>
      (location.pathname.match(/\/detail\/(?:[^/]+\/)?([a-p]{32})(?:\/|$)/) ||
       [])[1];

  // Installs through the store's own download link; Chromium asks first.
  // Removes through Stead, which asks too.
  const press = (event) => {
    const id = itemId();
    if (!id) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    if (installed.has(id)) {
      console.debug('stead-web-store:$NONCE:remove:' + id);
      return;
    }
    location.href =
        'https://clients2.google.com/service/update2/crx?response=redirect' +
        '&prodversion=' + version + '&acceptformat=crx3' +
        '&x=id%3D' + id + '%26installsource%3Dondemand%26uc';
  };

  const LABEL = /(Add to|Remove from) (Chrome|Stead)/;
  const label = (button, text) => {
    const walker = document.createTreeWalker(button, NodeFilter.SHOW_TEXT);
    for (let node; (node = walker.nextNode());) {
      if (LABEL.test(node.data)) {
        const data = node.data.replace(LABEL, text);
        if (data !== node.data) node.data = data;
        return;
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
    const id = itemId();
    const want = id && installed.has(id) ? 'Remove from Stead' : 'Add to Stead';
    for (const button of document.querySelectorAll('button')) {
      const match = button.textContent.trim().match(LABEL);
      if (!match || match[0] !== button.textContent.trim()) continue;
      label(button, want);
      if (button.disabled) button.disabled = false;
      if (button.hasAttribute('aria-disabled')) {
        button.removeAttribute('aria-disabled');
      }
      if (!button.__stead) {
        button.__stead = true;
        button.addEventListener('click', press, true);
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

constexpr char16_t kRemove[] = u"stead-web-store:";

}  // namespace

SteadWebStore::SteadWebStore(content::WebContents* contents)
    : content::WebContentsObserver(contents),
      content::WebContentsUserData<SteadWebStore>(*contents),
      nonce_(base::UTF8ToUTF16(base::UnguessableToken::Create().ToString())) {
  registry_.Observe(
      extensions::ExtensionRegistry::Get(contents->GetBrowserContext()));
}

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

void SteadWebStore::OnDidAddMessageToConsole(
    content::RenderFrameHost* frame,
    blink::mojom::ConsoleMessageLevel level,
    const std::u16string& message,
    int32_t line,
    const std::u16string& source,
    const std::optional<std::u16string>& stack_trace) {
  // "stead-web-store:<nonce>:remove:<id>", from a store page only.
  const std::u16string prefix =
      std::u16string(kRemove) + nonce_ + u":remove:";
  if (!frame || !frame->IsInPrimaryMainFrame() ||
      !IsWebStore(frame->GetLastCommittedURL()) ||
      !base::StartsWith(message, prefix)) {
    return;
  }
  const std::string id = base::UTF16ToUTF8(message.substr(prefix.size()));
  if (crx_file::id_util::IdIsValid(id)) {
    Remove(id);
  }
}

void SteadWebStore::OnExtensionInstalled(content::BrowserContext* context,
                                         const extensions::Extension* extension,
                                         bool is_update) {
  Sync(web_contents()->GetPrimaryMainFrame());
}

void SteadWebStore::OnExtensionUninstalled(
    content::BrowserContext* context,
    const extensions::Extension* extension,
    extensions::UninstallReason reason) {
  Sync(web_contents()->GetPrimaryMainFrame());
}

void SteadWebStore::Inject(content::RenderFrameHost* frame) {
  if (frame && IsWebStore(frame->GetLastCommittedURL())) {
    std::u16string script(kScript);
    base::ReplaceFirstSubstringAfterOffset(&script, 0, u"$NONCE", nonce_);
    frame->ExecuteJavaScriptInIsolatedWorld(script, base::NullCallback(),
                                            ISOLATED_WORLD_ID_CHROME_INTERNAL);
    Sync(frame);
  }
}

void SteadWebStore::Sync(content::RenderFrameHost* frame) {
  if (!frame || !IsWebStore(frame->GetLastCommittedURL())) {
    return;
  }
  base::ListValue ids;
  for (const auto& extension :
       extensions::ExtensionRegistry::Get(web_contents()->GetBrowserContext())
           ->GenerateInstalledExtensionsSet()) {
    ids.Append(extension->id());
  }
  frame->ExecuteJavaScriptInIsolatedWorld(
      u"window.__stead && window.__stead.sync(" +
          base::UTF8ToUTF16(base::WriteJson(ids).value_or("[]")) + u")",
      base::NullCallback(), ISOLATED_WORLD_ID_CHROME_INTERNAL);
}

void SteadWebStore::Remove(const std::string& id) {
  const scoped_refptr<const extensions::Extension> extension =
      extensions::ExtensionRegistry::Get(web_contents()->GetBrowserContext())
          ->GetInstalledExtension(id);
  if (!extension || uninstall_) {
    return;
  }
  // Chromium's own prompt; it uninstalls if the user confirms, and the
  // registry tells the page.
  uninstall_ = extensions::ExtensionUninstallDialog::Create(
      Profile::FromBrowserContext(web_contents()->GetBrowserContext()),
      web_contents()->GetTopLevelNativeWindow(), this);
  uninstall_->ConfirmUninstall(extension,
                               extensions::UNINSTALL_REASON_USER_INITIATED,
                               extensions::UNINSTALL_SOURCE_CHROME_WEBSTORE);
}

void SteadWebStore::OnExtensionUninstallDialogClosed(
    bool did_start_uninstall,
    const std::u16string& error) {
  // Not from inside its own callback.
  base::SequencedTaskRunner::GetCurrentDefault()->DeleteSoon(
      FROM_HERE, std::move(uninstall_));
}

WEB_CONTENTS_USER_DATA_KEY_IMPL(SteadWebStore);

}  // namespace stead
