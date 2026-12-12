// A stand-in libstead_shell.dylib for testing the Chromium side without Rust.
//
// Build: chromium/adapter/testing/run_tests.sh builds it as
// out/libstead_shell.dylib. Copy it to <App>.app/Contents/Frameworks/ (and
// re-sign the app) to see the sidebar slot, the snapshots and the actions
// working in a real Chromium build.
//
// It fills the view with a flat colour, lists tab titles from each snapshot
// and offers buttons that call `send`. Every call is logged to stderr with a
// "stead-mock:" prefix, so `chrome --stead-shell 2>&1 | grep stead-mock` shows
// the traffic.

#import <AppKit/AppKit.h>
#include <stdint.h>
#include <stdio.h>

#include "chrome/browser/ui/views/stead/stead_shell_abi.h"

#if !__has_feature(objc_arc)
#error "Build with -fobjc-arc"
#endif

@interface SteadMockShell : NSObject
@property(nonatomic) uint64_t shellId;
@property(nonatomic) void* ctx;
@property(nonatomic) SteadSendFn send;
@property(nonatomic, strong) NSView* root;
@property(nonatomic, strong) NSTextField* list;
@property(nonatomic) uint64_t activeTab;
@property(nonatomic) int width;
- (void)sendAction:(const char*)action tab:(uint64_t)tab value:(const char*)value;
@end

@implementation SteadMockShell

- (void)sendAction:(const char*)action
               tab:(uint64_t)tab
             value:(const char*)value {
  fprintf(stderr, "stead-mock: send %s tab=%llu value=%s\n", action,
          (unsigned long long)tab, value ? value : "");
  if (self.send) {
    self.send(self.ctx, action, tab, value);
  }
}

- (void)onNew:(id)sender {
  [self sendAction:"new" tab:0 value:""];
}
- (void)onBack:(id)sender {
  [self sendAction:"back" tab:0 value:""];
}
- (void)onForward:(id)sender {
  [self sendAction:"forward" tab:0 value:""];
}
- (void)onReload:(id)sender {
  [self sendAction:"reload" tab:0 value:""];
}
- (void)onClose:(id)sender {
  [self sendAction:"close" tab:self.activeTab value:""];
}
- (void)onPin:(id)sender {
  [self sendAction:"pin" tab:self.activeTab value:"1"];
}
- (void)onExample:(id)sender {
  [self sendAction:"navigate" tab:0 value:"example.com"];
}
- (void)onWider:(id)sender {
  self.width = self.width + 40 > 360 ? 200 : self.width + 40;
  char value[16];
  snprintf(value, sizeof(value), "%d", self.width);
  [self sendAction:"width" tab:0 value:value];
}

@end

static NSMutableDictionary<NSNumber*, SteadMockShell*>* Shells() {
  static NSMutableDictionary* shells = [NSMutableDictionary dictionary];
  return shells;
}

static NSButton* AddButton(SteadMockShell* shell,
                           NSView* parent,
                           NSString* title,
                           SEL action,
                           CGFloat y) {
  NSButton* button = [NSButton buttonWithTitle:title
                                        target:shell
                                        action:action];
  button.frame = NSMakeRect(8, y, 120, 24);
  button.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
  [parent addSubview:button];
  return button;
}

extern "C" __attribute__((visibility("default"))) uint64_t
stead_mount_v1(void* ns_view, void* ctx, SteadSendFn send) {
  static uint64_t next_id = 1;
  if (!ns_view || !send || ![NSThread isMainThread]) {
    fprintf(stderr, "stead-mock: mount rejected\n");
    return 0;
  }
  NSView* host = (__bridge NSView*)ns_view;

  SteadMockShell* shell = [[SteadMockShell alloc] init];
  shell.shellId = next_id++;
  shell.ctx = ctx;
  shell.send = send;
  shell.width = 236;

  NSView* root = [[NSView alloc] initWithFrame:host.bounds];
  root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  root.wantsLayer = YES;
  root.layer.backgroundColor =
      [NSColor colorWithCalibratedRed:0.16 green:0.22 blue:0.34 alpha:1]
          .CGColor;
  [host addSubview:root];
  shell.root = root;

  CGFloat top = NSHeight(host.bounds);
  const struct {
    NSString* title;
    SEL action;
  } buttons[] = {
      {@"New tab", @selector(onNew:)},       {@"Back", @selector(onBack:)},
      {@"Forward", @selector(onForward:)},   {@"Reload", @selector(onReload:)},
      {@"Close active", @selector(onClose:)}, {@"Pin active", @selector(onPin:)},
      {@"example.com", @selector(onExample:)}, {@"Wider", @selector(onWider:)},
  };
  CGFloat y = top - 32;
  for (const auto& entry : buttons) {
    AddButton(shell, root, entry.title, entry.action, y);
    y -= 28;
  }

  NSTextField* list = [NSTextField wrappingLabelWithString:@""];
  list.frame = NSMakeRect(8, 8, NSWidth(host.bounds) - 16, y - 8);
  list.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
  list.textColor = NSColor.whiteColor;
  [root addSubview:list];
  shell.list = list;

  Shells()[@(shell.shellId)] = shell;
  fprintf(stderr, "stead-mock: mount -> %llu\n",
          (unsigned long long)shell.shellId);
  return shell.shellId;
}

extern "C" __attribute__((visibility("default"))) void stead_sync_v1(
    uint64_t shell_id,
    const char* json) {
  SteadMockShell* shell = Shells()[@(shell_id)];
  if (!shell || !json) {
    fprintf(stderr, "stead-mock: sync for unknown shell %llu\n",
            (unsigned long long)shell_id);
    return;
  }
  fprintf(stderr, "stead-mock: sync %llu %s\n", (unsigned long long)shell_id,
          json);
  NSData* data = [NSData dataWithBytes:json length:strlen(json)];
  NSDictionary* snapshot = [NSJSONSerialization JSONObjectWithData:data
                                                           options:0
                                                             error:nil];
  if (![snapshot isKindOfClass:[NSDictionary class]]) {
    fprintf(stderr, "stead-mock: snapshot is not a JSON object\n");
    return;
  }
  shell.activeTab = [snapshot[@"active"] unsignedLongLongValue];
  NSMutableString* text = [NSMutableString string];
  for (NSDictionary* tab in snapshot[@"tabs"]) {
    const bool active = [tab[@"id"] unsignedLongLongValue] == shell.activeTab;
    [text appendFormat:@"%@%@%@ %@\n", active ? @"▶ " : @"   ",
                       [tab[@"pinned"] boolValue] ? @"📌" : @"",
                       [tab[@"loading"] boolValue] ? @"…" : @"",
                       tab[@"title"]];
  }
  shell.list.stringValue = text;
}

extern "C" __attribute__((visibility("default"))) void stead_unmount_v1(
    uint64_t shell_id) {
  SteadMockShell* shell = Shells()[@(shell_id)];
  fprintf(stderr, "stead-mock: unmount %llu%s\n", (unsigned long long)shell_id,
          shell ? "" : " (unknown)");
  if (!shell) {
    return;
  }
  [shell.root removeFromSuperview];
  shell.send = nullptr;
  [Shells() removeObjectForKey:@(shell_id)];
}
