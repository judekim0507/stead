// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SHELL_LIBRARY_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SHELL_LIBRARY_H_

#include "base/functional/callback_forward.h"
#include "chrome/browser/ui/views/stead/stead_shell_abi.h"

namespace stead {

// Boolean switch. Its value, if any, is ignored: the library path is fixed.
inline constexpr char kSteadShellSwitch[] = "stead-shell";

// Loaded from <App>.app/Contents/Frameworks only.
inline constexpr char kSteadShellLibraryName[] = "libstead_shell.dylib";

struct SteadShellApi {
  SteadMountV1Fn mount = nullptr;
  SteadFaviconV1Fn favicon = nullptr;
  SteadSyncV1Fn sync = nullptr;
  SteadUnmountV1Fn unmount = nullptr;
  // Optional: older libraries lack it.
  SteadPrewarmV1Fn prewarm = nullptr;
};

// True when the browser process was started with --stead-shell.
bool IsSteadShellRequested();

// Starts signature verification, dlopen and GPU/font prewarming early on the
// UI thread so the first window can mount synchronously.
void PrewarmSteadShellLibrary();

// Called on the UI thread. Only the signature check runs on a worker.
// Replies on the UI thread with a process-lifetime API, or null on failure.
// When already loaded, `reply` runs synchronously.
void LoadSteadShellLibrary(
    base::OnceCallback<void(const SteadShellApi*)> reply);

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SHELL_LIBRARY_H_
