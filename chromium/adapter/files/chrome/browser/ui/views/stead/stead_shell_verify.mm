// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_shell_verify.h"

#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include <string>

namespace stead {

namespace {

// Minimal owning wrapper for CoreFoundation references, so this file does not
// need //base.
template <typename T>
class ScopedCF {
 public:
  ScopedCF() = default;
  explicit ScopedCF(T ref) : ref_(ref) {}
  ScopedCF(const ScopedCF&) = delete;
  ScopedCF& operator=(const ScopedCF&) = delete;
  ~ScopedCF() {
    if (ref_) {
      CFRelease(ref_);
    }
  }
  T get() const { return ref_; }
  T* Receive() { return &ref_; }

 private:
  T ref_ = nullptr;
};

bool RealPath(const std::string& path, std::string* out) {
  char buffer[PATH_MAX];
  if (!realpath(path.c_str(), buffer)) {
    return false;
  }
  *out = buffer;
  return true;
}

std::string CFStringToStdString(CFStringRef string) {
  if (!string) {
    return std::string();
  }
  if (const char* fast =
          CFStringGetCStringPtr(string, kCFStringEncodingUTF8)) {
    return fast;
  }
  const CFIndex length = CFStringGetLength(string);
  const CFIndex size =
      CFStringGetMaximumSizeForEncoding(length, kCFStringEncodingUTF8) + 1;
  std::string result(static_cast<size_t>(size), '\0');
  if (!CFStringGetCString(string, result.data(), size,
                          kCFStringEncodingUTF8)) {
    return std::string();
  }
  result.resize(strlen(result.c_str()));
  return result;
}

// Team identifiers are ten upper-case alphanumerics. Reject anything else so
// the value can never alter the requirement expression it is spliced into.
bool IsPlausibleTeamId(const std::string& team) {
  if (team.empty() || team.size() > 32) {
    return false;
  }
  for (char c : team) {
    const bool ok = (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
    if (!ok) {
      return false;
    }
  }
  return true;
}

}  // namespace

const char* VerifyResultToString(VerifyResult result) {
  switch (result) {
    case VerifyResult::kOk:
      return "ok";
    case VerifyResult::kMissing:
      return "missing";
    case VerifyResult::kNotRegularFile:
      return "not a regular file";
    case VerifyResult::kOutsideDirectory:
      return "resolves outside the expected directory";
    case VerifyResult::kUnsafePermissions:
      return "group- or world-writable";
    case VerifyResult::kUnsigned:
      return "unsigned";
    case VerifyResult::kInvalidSignature:
      return "invalid signature";
    case VerifyResult::kWrongSigner:
      return "signed by a different team";
    case VerifyResult::kInternalError:
      return "internal error";
  }
  return "unknown";
}

std::string CurrentProcessTeamId() {
  ScopedCF<SecCodeRef> self;
  if (SecCodeCopySelf(kSecCSDefaultFlags, self.Receive()) != errSecSuccess) {
    return std::string();
  }
  ScopedCF<SecStaticCodeRef> static_self;
  if (SecCodeCopyStaticCode(self.get(), kSecCSDefaultFlags,
                            static_self.Receive()) != errSecSuccess) {
    return std::string();
  }
  ScopedCF<CFDictionaryRef> info;
  if (SecCodeCopySigningInformation(static_self.get(),
                                    kSecCSSigningInformation,
                                    info.Receive()) != errSecSuccess ||
      !info.get()) {
    return std::string();
  }
  CFTypeRef team = CFDictionaryGetValue(info.get(), kSecCodeInfoTeamIdentifier);
  if (!team || CFGetTypeID(team) != CFStringGetTypeID()) {
    return std::string();
  }
  return CFStringToStdString(static_cast<CFStringRef>(team));
}

VerifyResult VerifyShellLibrary(const std::string& directory,
                                const std::string& file_name,
                                const std::string& required_team_id,
                                std::string* real_path) {
  if (file_name.empty() || file_name.find('/') != std::string::npos ||
      file_name == "." || file_name == "..") {
    return VerifyResult::kInternalError;
  }
  const std::string path = directory + "/" + file_name;

  struct stat link_info;
  if (lstat(path.c_str(), &link_info) != 0) {
    return VerifyResult::kMissing;
  }
  if (!S_ISREG(link_info.st_mode)) {
    return VerifyResult::kNotRegularFile;
  }
  if (link_info.st_mode & (S_IWGRP | S_IWOTH)) {
    return VerifyResult::kUnsafePermissions;
  }

  std::string real_directory;
  std::string resolved;
  if (!RealPath(directory, &real_directory) || !RealPath(path, &resolved)) {
    return VerifyResult::kMissing;
  }
  if (resolved != real_directory + "/" + file_name) {
    return VerifyResult::kOutsideDirectory;
  }

  ScopedCF<CFURLRef> url(CFURLCreateFromFileSystemRepresentation(
      kCFAllocatorDefault, reinterpret_cast<const UInt8*>(resolved.c_str()),
      static_cast<CFIndex>(resolved.size()), /*isDirectory=*/false));
  if (!url.get()) {
    return VerifyResult::kInternalError;
  }
  ScopedCF<SecStaticCodeRef> code;
  if (SecStaticCodeCreateWithPath(url.get(), kSecCSDefaultFlags,
                                  code.Receive()) != errSecSuccess) {
    return VerifyResult::kInvalidSignature;
  }

  ScopedCF<SecRequirementRef> requirement;
  if (!required_team_id.empty()) {
    if (!IsPlausibleTeamId(required_team_id)) {
      return VerifyResult::kInternalError;
    }
    const std::string text =
        "anchor apple generic and certificate leaf[subject.OU] = \"" +
        required_team_id + "\"";
    ScopedCF<CFStringRef> cf_text(CFStringCreateWithCString(
        kCFAllocatorDefault, text.c_str(), kCFStringEncodingUTF8));
    if (!cf_text.get() ||
        SecRequirementCreateWithString(cf_text.get(), kSecCSDefaultFlags,
                                       requirement.Receive()) !=
            errSecSuccess) {
      return VerifyResult::kInternalError;
    }
  }

  const SecCSFlags flags = kSecCSStrictValidate | kSecCSCheckAllArchitectures;
  const OSStatus status =
      SecStaticCodeCheckValidity(code.get(), flags, requirement.get());
  switch (status) {
    case errSecSuccess:
      break;
    case errSecCSUnsigned:
      return VerifyResult::kUnsigned;
    case errSecCSReqFailed:
      return VerifyResult::kWrongSigner;
    default:
      return VerifyResult::kInvalidSignature;
  }

  *real_path = resolved;
  return VerifyResult::kOk;
}

}  // namespace stead
