// Standalone checks for the parts of the adapter that build without //base:
// the code-signature/placement verifier and the v1 C ABI, exercised against
// the mock shell. Driven by run_tests.sh, which passes the scratch directory
// holding the freshly built, ad-hoc signed mock as Frameworks/.
//
// Usage: verify_test <work_dir>

#import <AppKit/AppKit.h>
#include <dlfcn.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

#include <string>
#include <vector>

#include "chrome/browser/ui/views/stead/stead_shell_abi.h"
#include "chrome/browser/ui/views/stead/stead_shell_verify.h"

using stead::VerifyResult;

namespace {

int g_failures = 0;

void Expect(bool ok, const std::string& what) {
  printf("%s %s\n", ok ? "PASS" : "FAIL", what.c_str());
  if (!ok) {
    ++g_failures;
  }
}

void ExpectResult(VerifyResult got,
                  VerifyResult want,
                  const std::string& what) {
  Expect(got == want, what + " -> " + stead::VerifyResultToString(got));
}

VerifyResult Verify(const std::string& dir, const std::string& team = "") {
  std::string real;
  return stead::VerifyShellLibrary(dir, "libstead_shell.dylib", team, &real);
}

int Run(const std::string& command) {
  return system(command.c_str());
}

struct Sent {
  std::string action;
  uint64_t tab_id;
  std::string value;
};
std::vector<Sent> g_sent;

void RecordSend(void* ctx,
                const char* action,
                uint64_t tab_id,
                const char* value) {
  Expect(ctx == &g_sent, "send receives the ctx given to mount");
  g_sent.push_back({action ? action : "", tab_id, value ? value : ""});
}

NSButton* FindButton(NSView* view, NSString* title) {
  for (NSView* child in view.subviews) {
    if ([child isKindOfClass:[NSButton class]] &&
        [((NSButton*)child).title isEqualToString:title]) {
      return (NSButton*)child;
    }
    if (NSButton* found = FindButton(child, title)) {
      return found;
    }
  }
  return nil;
}

void TestVerifier(const std::string& work) {
  const std::string good = work + "/Frameworks";
  const std::string lib = good + "/libstead_shell.dylib";

  ExpectResult(Verify(good), VerifyResult::kOk,
               "ad-hoc signed library, no team required");
  ExpectResult(Verify(good, "ABCDE12345"), VerifyResult::kWrongSigner,
               "ad-hoc signed library, team required");
  ExpectResult(Verify(good, "bad\" or true"), VerifyResult::kInternalError,
               "malformed team id is never spliced into a requirement");
  ExpectResult(Verify(work + "/Empty"), VerifyResult::kMissing,
               "missing library");

  std::string real;
  Expect(stead::VerifyShellLibrary(good, "../Frameworks/libstead_shell.dylib",
                                   "", &real) == VerifyResult::kInternalError,
         "file name with a path separator is refused");

  Run("mkdir -p '" + work + "/Linked' && ln -sf '" + lib + "' '" + work +
      "/Linked/libstead_shell.dylib'");
  ExpectResult(Verify(work + "/Linked"), VerifyResult::kNotRegularFile,
               "symlinked library");

  Run("mkdir -p '" + work + "/Writable' && cp '" + lib + "' '" + work +
      "/Writable/' && chmod 664 '" + work + "/Writable/libstead_shell.dylib'");
  ExpectResult(Verify(work + "/Writable"), VerifyResult::kUnsafePermissions,
               "group-writable library");

  Run("mkdir -p '" + work + "/Unsigned' && cp '" + lib + "' '" + work +
      "/Unsigned/' && codesign --remove-signature '" + work +
      "/Unsigned/libstead_shell.dylib'");
  ExpectResult(Verify(work + "/Unsigned"), VerifyResult::kUnsigned,
               "unsigned library");

  // Flip one byte inside __TEXT (past the Mach-O header) after signing.
  const std::string tampered = work + "/Tampered/libstead_shell.dylib";
  Run("mkdir -p '" + work + "/Tampered' && cp '" + lib + "' '" + tampered +
      "'");
  if (FILE* file = fopen(tampered.c_str(), "r+b")) {
    fseek(file, 0x1000 + 0x80, SEEK_SET);
    const int byte = fgetc(file);
    fseek(file, 0x1000 + 0x80, SEEK_SET);
    fputc(byte ^ 0xFF, file);
    fclose(file);
  }
  ExpectResult(Verify(work + "/Tampered"), VerifyResult::kInvalidSignature,
               "library modified after signing");

  Run("ln -sfn '" + good + "' '" + work + "/AliasDir'");
  ExpectResult(Verify(work + "/AliasDir"), VerifyResult::kOk,
               "directory reached through a symlink still resolves inside");
}

void TestAbi(const std::string& work) {
  std::string real;
  if (stead::VerifyShellLibrary(work + "/Frameworks", "libstead_shell.dylib",
                                "", &real) != VerifyResult::kOk) {
    Expect(false, "verified library for ABI test");
    return;
  }
  void* handle = dlopen(real.c_str(), RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
  Expect(handle != nullptr, "dlopen verified library");
  if (!handle) {
    return;
  }
  auto mount =
      reinterpret_cast<SteadMountV1Fn>(dlsym(handle, STEAD_MOUNT_V1_SYMBOL));
  auto sync =
      reinterpret_cast<SteadSyncV1Fn>(dlsym(handle, STEAD_SYNC_V1_SYMBOL));
  auto unmount = reinterpret_cast<SteadUnmountV1Fn>(
      dlsym(handle, STEAD_UNMOUNT_V1_SYMBOL));
  Expect(mount && sync && unmount, "all v1 symbols exported");
  Expect(dlsym(handle, "stead_mount_v2") == nullptr,
         "RTLD_FIRST lookups stay inside the library");
  if (!mount || !sync || !unmount) {
    return;
  }

  NSView* container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 236, 600)];
  Expect(mount((__bridge void*)container, &g_sent, nullptr) == 0,
         "mount without a send callback fails with 0");

  const uint64_t id = mount((__bridge void*)container, &g_sent, &RecordSend);
  Expect(id != 0, "mount returns a non-zero shell id");
  Expect(container.subviews.count == 1, "shell attached one root view");

  sync(id,
       "{\"tabs\":[{\"id\":4,\"title\":\"One\",\"url\":\"https://a/\","
       "\"pinned\":false,\"loading\":false},{\"id\":9,\"title\":\"Two\","
       "\"url\":\"https://b/\",\"pinned\":true,\"loading\":true}],"
       "\"active\":9,\"can_go_back\":true,\"can_go_forward\":false}");

  [FindButton(container, @"Close active") performClick:nil];
  [FindButton(container, @"Wider") performClick:nil];
  Expect(g_sent.size() == 2, "two actions sent");
  if (g_sent.size() == 2) {
    Expect(g_sent[0].action == "close" && g_sent[0].tab_id == 9,
           "close targets the active tab id from the snapshot");
    Expect(g_sent[1].action == "width" && g_sent[1].value == "276",
           "width carries points as a string");
  }

  unmount(id);
  Expect(container.subviews.count == 0, "unmount detaches the shell's views");
  // The library stays loaded, as in Chromium.
}

}  // namespace

int main(int argc, char** argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: %s <work_dir>\n", argv[0]);
    return 2;
  }
  @autoreleasepool {
    [NSApplication sharedApplication];
    const std::string work = argv[1];
    TestVerifier(work);
    TestAbi(work);
  }
  printf("%s (%d failure%s)\n", g_failures ? "FAILED" : "ALL PASSED",
         g_failures, g_failures == 1 ? "" : "s");
  return g_failures ? 1 : 0;
}
