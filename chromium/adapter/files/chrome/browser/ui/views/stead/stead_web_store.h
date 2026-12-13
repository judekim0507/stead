// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_WEB_STORE_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_WEB_STORE_H_

#include <memory>
#include <optional>
#include <string>

#include "base/scoped_observation.h"
#include "chrome/browser/extensions/extension_uninstall_dialog.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"

namespace stead {

// The Chrome Web Store, made to install into Stead. Ungoogled Chromium
// removes Chrome's own store integration, so the store asks to switch to
// Chrome and greys out its button. On the store's pages only, a small script
// in an isolated world hides that banner and turns "Add to Chrome" into a
// working "Add to Stead": it downloads the extension from the store's own
// link, and Chromium's install prompt takes it from there (patch 0008).
// An installed extension's button reads "Remove from Stead" instead and
// opens Chromium's uninstall prompt. Every other page is untouched.
class SteadWebStore : public content::WebContentsObserver,
                      public content::WebContentsUserData<SteadWebStore>,
                      public extensions::ExtensionRegistryObserver,
                      public extensions::ExtensionUninstallDialog::Delegate {
 public:
  SteadWebStore(const SteadWebStore&) = delete;
  SteadWebStore& operator=(const SteadWebStore&) = delete;
  ~SteadWebStore() override;

  // content::WebContentsObserver:
  void DidFinishNavigation(content::NavigationHandle* navigation) override;
  void DOMContentLoaded(content::RenderFrameHost* frame) override;
  void OnDidAddMessageToConsole(
      content::RenderFrameHost* frame,
      blink::mojom::ConsoleMessageLevel level,
      const std::u16string& message,
      int32_t line,
      const std::u16string& source,
      const std::optional<std::u16string>& stack_trace) override;

  // extensions::ExtensionRegistryObserver:
  void OnExtensionInstalled(content::BrowserContext* context,
                            const extensions::Extension* extension,
                            bool is_update) override;
  void OnExtensionUninstalled(content::BrowserContext* context,
                              const extensions::Extension* extension,
                              extensions::UninstallReason reason) override;

  // extensions::ExtensionUninstallDialog::Delegate:
  void OnExtensionUninstallDialogClosed(bool did_start_uninstall,
                                        const std::u16string& error) override;

 private:
  friend class content::WebContentsUserData<SteadWebStore>;
  explicit SteadWebStore(content::WebContents* contents);

  // The script, once per document, then the installed extensions.
  void Inject(content::RenderFrameHost* frame);
  // Tells the store page what's installed now.
  void Sync(content::RenderFrameHost* frame);
  void Remove(const std::string& id);

  // Only the script knows it, so only the script can ask to remove.
  const std::u16string nonce_;
  std::unique_ptr<extensions::ExtensionUninstallDialog> uninstall_;
  base::ScopedObservation<extensions::ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      registry_{this};

  WEB_CONTENTS_USER_DATA_KEY_DECL();
};

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_WEB_STORE_H_
