// Code-signature and placement checks for libstead_shell.dylib.
//
// Deliberately free of //base so the same file builds in a standalone test
// harness (chromium/adapter/testing). Uses only POSIX, CoreFoundation and
// Security.framework. May block (hashes the file); never call on the UI
// thread inside Chromium.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SHELL_VERIFY_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SHELL_VERIFY_H_

#include <string>

namespace stead {

enum class VerifyResult {
  kOk,
  kMissing,             // No file at the expected path.
  kNotRegularFile,      // A symlink, directory or other special file.
  kOutsideDirectory,    // Resolves somewhere other than `directory`.
  kUnsafePermissions,   // Group- or world-writable.
  kUnsigned,            // No code signature at all.
  kInvalidSignature,    // Signature broken, or file modified after signing.
  kWrongSigner,         // Valid, but not signed by the required team.
  kInternalError,
};

const char* VerifyResultToString(VerifyResult result);

// Team identifier of the running process's code signature, or "" when the
// process is unsigned or ad-hoc signed (local development builds).
std::string CurrentProcessTeamId();

// Checks `directory`/`file_name`:
//  - it is a regular file (not a symlink) whose real path is directly inside
//    the real path of `directory`;
//  - it is not group- or world-writable;
//  - it has a valid code signature (strict validation, all architectures);
//  - if `required_team_id` is not empty, the signature chains to Apple and
//    its leaf certificate's OU equals `required_team_id`. If it is empty, any
//    valid signature is accepted, including ad-hoc signatures.
// On kOk, `*real_path` receives the resolved path to load.
VerifyResult VerifyShellLibrary(const std::string& directory,
                                const std::string& file_name,
                                const std::string& required_team_id,
                                std::string* real_path);

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SHELL_VERIFY_H_
