// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_spaces_menu.h"

#import <AppKit/AppKit.h>

#include <string>
#include <vector>

#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/ui/views/stead/stead_settings.h"
#include "chrome/browser/ui/views/stead/stead_sidebar_host.h"
#include "chrome/browser/ui/views/stead/stead_spaces.h"

namespace {

// A space's dot, as the sidebar draws it.
NSImage* Dot(const std::string& color) {
  const int rgb = stead::SpaceColorRgb(color);
  NSColor* fill = [NSColor colorWithSRGBRed:((rgb >> 16) & 0xFF) / 255.0
                                      green:((rgb >> 8) & 0xFF) / 255.0
                                       blue:(rgb & 0xFF) / 255.0
                                      alpha:1];
  return [NSImage imageWithSize:NSMakeSize(12, 12)
                        flipped:NO
                 drawingHandler:^BOOL(NSRect rect) {
                   [fill setFill];
                   [[NSBezierPath
                       bezierPathWithOvalInRect:NSInsetRect(rect, 1.5, 1.5)]
                       fill];
                   return YES;
                 }];
}

}  // namespace

@interface SteadSpacesMenu : NSObject <NSMenuDelegate>
@end

@implementation SteadSpacesMenu {
  // Whether a window was there to act on when the menu was filled.
  BOOL _window;
}

- (void)menuNeedsUpdate:(NSMenu*)menu {
  [menu removeAllItems];
  std::string shown;
  const std::vector<stead::SpaceInfo> spaces =
      stead::SteadSidebarHost::MenuSpaces(&shown);
  _window = !shown.empty();
  for (size_t i = 0; i < spaces.size(); ++i) {
    const stead::SpaceInfo& space = spaces[i];
    NSString* key = i < 9 ? [NSString stringWithFormat:@"%zu", i + 1] : @"";
    NSMenuItem* item =
        [[NSMenuItem alloc] initWithTitle:base::SysUTF8ToNSString(space.name)
                                   action:@selector(turnTo:)
                            keyEquivalent:key];
    item.keyEquivalentModifierMask = NSEventModifierFlagControl;
    item.target = self;
    item.representedObject = base::SysUTF8ToNSString(space.id);
    item.state =
        space.id == shown ? NSControlStateValueOn : NSControlStateValueOff;
    item.image = Dot(space.color);
    [menu addItem:item];
  }
  if (!spaces.empty()) {
    [menu addItem:[NSMenuItem separatorItem]];
  }
  NSMenuItem* add = [[NSMenuItem alloc] initWithTitle:@"New Space…"
                                               action:@selector(newSpace:)
                                        keyEquivalent:@""];
  add.target = self;
  [menu addItem:add];
  NSMenuItem* edit = [[NSMenuItem alloc] initWithTitle:@"Edit Spaces…"
                                                action:@selector(editSpaces:)
                                         keyEquivalent:@""];
  edit.target = self;
  [menu addItem:edit];
}

- (BOOL)validateMenuItem:(NSMenuItem*)item {
  return item.action == @selector(editSpaces:) || _window;
}

- (void)turnTo:(NSMenuItem*)sender {
  stead::SteadSidebarHost::OpenSpace(
      base::SysNSStringToUTF8(sender.representedObject), /*new_tab=*/false);
}

- (void)newSpace:(id)sender {
  stead::SteadSidebarHost::NewSpaceFromMenu();
}

- (void)editSpaces:(id)sender {
  if (Profile* profile = ProfileManager::GetLastUsedProfileIfLoaded()) {
    stead::ShowSteadSettings(profile, "spaces");
  }
}

@end

namespace stead {

void MakeSpacesMenu(NSMenuItem* item) {
  static SteadSpacesMenu* delegate = [[SteadSpacesMenu alloc] init];
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Spaces"];
  menu.delegate = delegate;
  item.title = @"Spaces";
  item.submenu = menu;
  item.hidden = NO;
}

}  // namespace stead
