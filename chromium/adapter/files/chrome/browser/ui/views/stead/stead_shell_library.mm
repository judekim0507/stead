// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_shell_library.h"

#import <Foundation/Foundation.h>
#include <dlfcn.h>

#include <string>
#include <utility>

#include "base/apple/bundle_locations.h"
#include "base/command_line.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/location.h"
#include "base/logging.h"
#include "base/no_destructor.h"
#include "base/task/thread_pool.h"
#include "chrome/browser/ui/views/stead/stead_shell_verify.h"

namespace stead {

namespace {

std::string Verify(const base::FilePath& frameworks) {
  const std::string team = CurrentProcessTeamId();

  std::string real_path;
  const VerifyResult verified = VerifyShellLibrary(
      frameworks.value(), kSteadShellLibraryName, team, &real_path);
  if (verified != VerifyResult::kOk) {
    LOG(ERROR) << "Stead shell: refusing " << kSteadShellLibraryName << ": "
               << VerifyResultToString(verified)
               << (team.empty() ? " (ad-hoc host: any valid signature)"
                                : " (requires the host's team)");
    return {};
  }
  return real_path;
}

std::string VerifyOnce(const base::FilePath& frameworks) {
  static const base::NoDestructor<std::string> verified(Verify(frameworks));
  return *verified;
}

const SteadShellApi* LoadOnce(const std::string& real_path) {
  if (real_path.empty()) {
    return nullptr;
  }
  // RTLD_FIRST restricts dlsym() to this image, so a same-named symbol in an
  // already-loaded library can never be picked up instead.
  void* handle = dlopen(real_path.c_str(), RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
  if (!handle) {
    const char* error = dlerror();
    LOG(ERROR) << "Stead shell: dlopen failed: " << (error ? error : "?");
    return nullptr;
  }

  auto* api = new SteadShellApi;
  api->mount =
      reinterpret_cast<SteadMountV1Fn>(dlsym(handle, STEAD_MOUNT_V1_SYMBOL));
  api->favicon = reinterpret_cast<SteadFaviconV1Fn>(
      dlsym(handle, STEAD_FAVICON_V1_SYMBOL));
  api->sync =
      reinterpret_cast<SteadSyncV1Fn>(dlsym(handle, STEAD_SYNC_V1_SYMBOL));
  api->unmount = reinterpret_cast<SteadUnmountV1Fn>(
      dlsym(handle, STEAD_UNMOUNT_V1_SYMBOL));
  if (!api->mount || !api->sync || !api->unmount) {
    LOG(ERROR) << "Stead shell: missing a v1 entry point";
    delete api;
    // Nothing from the library has been called yet, so unloading is safe.
    dlclose(handle);
    return nullptr;
  }
  // The handle is intentionally leaked: Rust libraries with thread-local
  // destructors and registered Objective-C classes cannot be unloaded.
  return api;
}

}  // namespace

bool IsSteadShellRequested() {
  const auto* command = base::CommandLine::ForCurrentProcess();
  return !command->HasSwitch("disable-stead-shell") &&
         (command->HasSwitch(kSteadShellSwitch) ||
          [[NSBundle.mainBundle objectForInfoDictionaryKey:@"SteadShell"]
              boolValue]);
}

void LoadSteadShellLibrary(
    base::OnceCallback<void(const SteadShellApi*)> reply) {
  // Chromium's bundle overrides and the library's AppKit constructors both
  // require the main thread. Hash the signature on a blocking worker.
  const auto frameworks =
      base::apple::OuterBundlePath().Append("Contents").Append("Frameworks");
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE,
      {base::MayBlock(), base::TaskPriority::USER_BLOCKING,
       base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN},
      base::BindOnce(&VerifyOnce, frameworks),
      base::BindOnce([](std::string path) {
        static const SteadShellApi* const api = LoadOnce(path);
        return api;
      }).Then(std::move(reply)));
}

}  // namespace stead
