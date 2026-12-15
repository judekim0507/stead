// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_sidebar_host.h"

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

#include <malloc/malloc.h>
#include <string.h>

#include <cmath>
#include "base/strings/sys_string_conversions.h"
#include "ui/views/background.h"

#include <algorithm>
#include <array>
#include <map>
#include <set>
#include <optional>
#include <unordered_map>
#include <unordered_set>
#include <tuple>
#include <utility>

#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/location.h"
#include "base/logging.h"
#include "base/memory/ptr_util.h"
#include "base/memory/scoped_refptr.h"
#include "base/numerics/safe_conversions.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/string_split.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "ui/base/clipboard/clipboard_buffer.h"
#include "ui/base/clipboard/scoped_clipboard_writer.h"
#include "base/task/cancelable_task_tracker.h"
#include "base/task/sequenced_task_runner.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_entry.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/delete_profile_helper.h"
#include "chrome/browser/profiles/profile_metrics.h"
#include "chrome/browser/profiles/profile_avatar_icon_util.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/grit/branded_strings.h"
#include "ui/base/l10n/l10n_util.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "chrome/common/webui_url_constants.h"
#include "components/split_tabs/split_tab_id.h"
#include "components/tabs/public/split_tab_data.h"
#include "chrome/browser/ui/browser_commands.h"
#include "chrome/browser/ui/browser_tabstrip.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/recently_audible_helper.h"
#include "chrome/browser/ui/tabs/tab_enums.h"
#include "chrome/browser/ui/tabs/tab_muted_utils.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/tabs/tab_strip_model_delegate.h"
#include "chrome/browser/ui/tabs/tab_strip_user_gesture_details.h"
#include "chrome/browser/ui/views/extensions/extensions_toolbar_button.h"
#include "chrome/browser/ui/views/frame/browser_view.h"
#include "chrome/browser/ui/views/toolbar/toolbar_view.h"
#include "ui/gfx/geometry/rect_conversions.h"
#include "ui/gfx/geometry/rect_f.h"
#include "chrome/browser/ui/views/frame/layout/browser_view_layout_params.h"
#include "chrome/browser/ui/views/stead/stead_omnibox.h"
#include "chrome/browser/ui/views/stead/stead_scheme.h"
#include "chrome/browser/ui/views/stead/stead_space_tag.h"
#include "chrome/browser/ui/views/stead/stead_spaces.h"
#include "chrome/browser/ui/views/stead/stead_settings.h"
#include "chrome/browser/ui/views/stead/stead_settings_redirect.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface_iterator.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "ui/base/base_window.h"
#include "base/no_destructor.h"
#include "components/prefs/pref_service.h"
#include "chrome/browser/ui/views/stead/stead_universal.h"
#include "chrome/browser/ui/views/stead/stead_web_store.h"
#include "chrome/browser/ui/views/stead/stead_shell_library.h"
#include "components/favicon/core/favicon_service.h"
#include "components/search_engines/template_url.h"
#include "components/keyed_service/core/service_access_type.h"
#include "components/omnibox/browser/autocomplete_match.h"
#include "components/omnibox/browser/autocomplete_result.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"
#include "components/tabs/public/tab_interface.h"
#include "content/public/browser/favicon_status.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/page_navigator.h"
#include "content/public/browser/reload_type.h"
#include "content/public/browser/render_process_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/referrer.h"
#include "extensions/browser/process_map.h"
#include "third_party/skia/include/core/SkPixmap.h"
#include "third_party/skia/include/core/SkSamplingOptions.h"
#include "ui/base/page_transition_types.h"
#include "ui/base/window_open_disposition.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/image/image_skia_rep.h"
#include "ui/gfx/native_ui_types.h"
#include "ui/views/controls/native/native_view_host.h"
#include "ui/views/view.h"
#include "ui/views/widget/widget.h"
#include "url/url_constants.h"

// The empty view handed to the shell. The shell adds its GPUI view inside it
// and is expected to track its bounds (e.g. with an autoresizing mask).
// It is as wide as the sidebar, and while the address field's suggestions
// are open, as wide as the page too: there it passes clicks through to the
// page everywhere but over the suggestions.
@interface SteadSidebarContainerView : NSView <NSTextFieldDelegate>
// What was typed: the whole field, and whether it shrank.
@property(nonatomic, copy) void (^textChanged)(NSString*, BOOL);
// Arrow keys: moves the highlight; whether it moved.
@property(nonatomic, copy) BOOL (^moveSelection)(NSInteger);
// Enter: opens the highlight; whether there was one.
@property(nonatomic, copy) BOOL (^submitSelection)(void);
// Tab: searches the site on offer; Backspace at the start stops. Each
// returns whether it did.
@property(nonatomic, copy) BOOL (^enterSite)(void);
@property(nonatomic, copy) BOOL (^leaveSite)(void);
@property(nonatomic, copy) void (^editingEnded)(void);
@property(nonatomic, copy) void (^restorePageFocus)(void);
@property(nonatomic, strong) NSView* editor;
@property(nonatomic, strong) NSTextField* field;
// The sidebar's width, and where the shell draws the suggestions (top-left
// origin, in this view's points).
@property(nonatomic) CGFloat sidebarWidth;
@property(nonatomic) NSRect panelRect;
// Where the shell draws the command bar's text (top-left origin), and how far
// the bar has faded in; the field follows both.
@property(nonatomic) NSRect fieldRect;
@property(nonatomic) CGFloat barAlpha;
- (void)editAddress:(NSString*)text;
- (void)setFieldText:(NSString*)text completion:(NSUInteger)completion;
// The field's text while empty.
- (void)setPlaceholder:(NSString*)text;
- (void)endEditing;
// Whether a click at `event`'s location is outside the field and its
// suggestions.
- (BOOL)isOutside:(NSEvent*)event;
@end

@implementation SteadSidebarContainerView {
  NSUInteger _lastLength;
  // While the window isn't key, the edit waits: Chromium hands focus back
  // to the page when the window returns, and the field takes it again.
  BOOL _away;
  NSRange _awaySelection;
  // Resizing a field that is being edited makes AppKit end the edit and
  // select all again; that is not the user ending it.
  BOOL _resizing;
  // Focus taken back recently, against a tug of war with Chromium.
  NSUInteger _refocuses;
  CFTimeInterval _refocusWindow;
  // The sidebar's strip, to tell the shell when the pointer leaves it.
  NSTrackingArea* _sidebarArea;
}
@synthesize field = _field;
@synthesize editor = _editor;
@synthesize textChanged = _textChanged;
@synthesize moveSelection = _moveSelection;
@synthesize submitSelection = _submitSelection;
@synthesize enterSite = _enterSite;
@synthesize leaveSite = _leaveSite;
@synthesize editingEnded = _editingEnded;
@synthesize restorePageFocus = _restorePageFocus;
@synthesize sidebarWidth = _sidebarWidth;
@synthesize panelRect = _panelRect;
@synthesize fieldRect = _fieldRect;
@synthesize barAlpha = _barAlpha;

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.autoresizesSubviews = YES;
    self.clipsToBounds = YES;
    self.wantsLayer = YES;
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Sidebar";
  }
  return self;
}

- (void)setSidebarWidth:(CGFloat)width {
  if (_sidebarWidth == width) {
    return;
  }
  _sidebarWidth = width;
  [self updateTrackingAreas];
}

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_sidebarArea) {
    [self removeTrackingArea:_sidebarArea];
  }
  _sidebarArea = [[NSTrackingArea alloc]
      initWithRect:NSMakeRect(0, 0, self.sidebarWidth, NSHeight(self.bounds))
           options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp
             owner:self
          userInfo:nil];
  [self addTrackingArea:_sidebarArea];
}

// The shell's view spans the page too, but the page sits over it and takes
// the pointer's moves there, so a quick flick from a sidebar button into the
// page left the shell's last move on the button and its hover stuck. When the
// pointer leaves the sidebar, the shell is told where it went.
- (void)mouseExited:(NSEvent*)event {
  if (event.trackingArea != _sidebarArea) {
    [super mouseExited:event];
    return;
  }
  // A drag (a tab dragged out over the page) carries its own moves.
  if (NSEvent.pressedMouseButtons) {
    return;
  }
  NSEvent* moved = [NSEvent mouseEventWithType:NSEventTypeMouseMoved
                                      location:event.locationInWindow
                                 modifierFlags:event.modifierFlags
                                     timestamp:event.timestamp
                                  windowNumber:event.windowNumber
                                       context:nil
                                   eventNumber:0
                                    clickCount:0
                                      pressure:0];
  // AccessKit subclasses the shell's view at run time.
  Class shell = NSClassFromString(@"GPUIView");
  for (NSView* view in self.subviews) {
    if (shell && [view isKindOfClass:shell]) {
      [view mouseMoved:moved];
    }
  }
}

// The field's frame: where the shell draws the command bar's text.
- (NSRect)editorFrame {
  const NSRect rect = self.fieldRect;
  return NSMakeRect(NSMinX(rect),
                    NSHeight(self.bounds) - NSMinY(rect) - NSHeight(rect),
                    NSWidth(rect), NSHeight(rect));
}

// GPUI draws the address control and its suggestions. Only mount an AppKit
// field editor for the duration of an edit, to participate in the native
// responder chain, input methods, selection, undo, and the standard Edit
// menu. It is clear: the shell draws everything under the text.
- (void)editAddress:(NSString*)text {
  if (!self.editor) {
    const NSRect frame = [self editorFrame];
    NSView* editor = [[NSView alloc] initWithFrame:frame];
    editor.autoresizingMask = NSViewMinYMargin;
    // Shown once the shell has drawn the bar under it.
    editor.alphaValue = self.barAlpha;
    NSTextField* field = [[NSTextField alloc]
        initWithFrame:NSMakeRect(0, 0, NSWidth(frame), NSHeight(frame))];
    // Sized only in -setFieldRect:, never by a later layout pass: resizing
    // a field mid-edit ends the edit.
    editor.autoresizesSubviews = NO;
    field.autoresizingMask = NSViewNotSizable;
    field.bezeled = NO;
    field.bordered = NO;
    field.drawsBackground = NO;
    field.usesSingleLineMode = YES;
    field.maximumNumberOfLines = 1;
    field.cell.wraps = NO;
    field.cell.scrollable = YES;
    field.lineBreakMode = NSLineBreakByClipping;
    field.allowsEditingTextAttributes = NO;
    field.focusRingType = NSFocusRingTypeNone;
    field.font = [NSFont systemFontOfSize:18 weight:NSFontWeightRegular];
    field.textColor = [NSColor colorWithWhite:1 alpha:0.95];
    field.accessibilityLabel = @"Address and search";
    field.delegate = self;
    [editor addSubview:field];
    [self addSubview:editor positioned:NSWindowAbove relativeTo:nil];
    self.editor = editor;
    [self setPlaceholder:@"Search or enter URL"];
    _away = NO;
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    [center addObserver:self
               selector:@selector(windowDidResignKey:)
                   name:NSWindowDidResignKeyNotification
                 object:self.window];
    [center addObserver:self
               selector:@selector(windowDidBecomeKey:)
                   name:NSWindowDidBecomeKeyNotification
                 object:self.window];
    self.field = field;
    field.stringValue = text;
    _lastLength = text.length;
  }
  [self.field selectText:nil];
  NSTextView* editorView = (NSTextView*)self.field.currentEditor;
  editorView.horizontallyResizable = YES;
  editorView.textContainer.widthTracksTextView = NO;
  editorView.textContainer.containerSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
  editorView.automaticQuoteSubstitutionEnabled = NO;
  editorView.automaticDashSubstitutionEnabled = NO;
  editorView.automaticTextReplacementEnabled = NO;
  editorView.automaticSpellingCorrectionEnabled = NO;
  editorView.insertionPointColor = NSColor.whiteColor;
  [editorView scrollRangeToVisible:NSMakeRange(0, 0)];
}

- (void)setFieldRect:(NSRect)rect {
  _fieldRect = rect;
  const NSRect frame = [self editorFrame];
  if (!self.editor || NSEqualRects(self.editor.frame, frame)) {
    return;
  }
  NSText* editor = self.field.currentEditor;
  const NSRange selection = editor.selectedRange;
  _resizing = YES;
  self.editor.frame = frame;
  self.field.frame = NSMakeRect(0, 0, NSWidth(frame), NSHeight(frame));
  _resizing = NO;
  if (editor && self.field.currentEditor) {
    const NSUInteger length = self.field.currentEditor.string.length;
    const NSUInteger location = std::min(selection.location, length);
    self.field.currentEditor.selectedRange = NSMakeRange(
        location, std::min(selection.length, length - location));
  }
}

- (void)setBarAlpha:(CGFloat)alpha {
  _barAlpha = alpha;
  self.editor.alphaValue = alpha;
}

- (void)setPlaceholder:(NSString*)text {
  NSTextField* field = self.field;
  if (!field || [field.placeholderAttributedString.string isEqualToString:text]) {
    return;
  }
  field.placeholderAttributedString = [[NSAttributedString alloc]
      initWithString:text
          attributes:@{
            NSFontAttributeName : field.font,
            NSForegroundColorAttributeName : [NSColor colorWithWhite:1
                                                               alpha:0.36],
          }];
}

// Replaces the text without it counting as typing, selecting the last
// `completion` characters (an inline completion), else with the caret at
// the end.
- (void)setFieldText:(NSString*)text completion:(NSUInteger)completion {
  NSTextView* editorView = (NSTextView*)self.field.currentEditor;
  if (!editorView || [editorView.string isEqualToString:text]) {
    return;
  }
  editorView.string = text;
  _lastLength = text.length;
  completion = std::min(completion, static_cast<NSUInteger>(text.length));
  editorView.selectedRange =
      NSMakeRange(text.length - completion, completion);
  [editorView scrollRangeToVisible:NSMakeRange(text.length - completion, 0)];
}

- (void)windowDidResignKey:(NSNotification*)notification {
  if (!self.editor) {
    return;
  }
  NSText* editor = self.field.currentEditor;
  if (editor) {
    _awaySelection = editor.selectedRange;
  }
  _away = YES;
}

- (void)windowDidBecomeKey:(NSNotification*)notification {
  if (self.editor && _away) {
    [self refocusSoon];
  }
}

// After whatever moved focus is done: the field takes it back, its
// selection as it was.
- (void)refocusSoon {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!self.editor || !self->_away || !self.window.isKeyWindow) {
      return;
    }
    const CFTimeInterval now = CACurrentMediaTime();
    if (now - self->_refocusWindow > 1) {
      self->_refocusWindow = now;
      self->_refocuses = 0;
    }
    if (++self->_refocuses > 8) {
      // Something keeps taking focus; let it.
      [self endEditing];
      return;
    }
    self->_away = NO;
    if (!self.field.currentEditor) {
      [self.window makeFirstResponder:self.field];
    }
    NSText* editor = self.field.currentEditor;
    const NSUInteger length = editor.string.length;
    const NSRange range = self->_awaySelection;
    const NSUInteger location = std::min(range.location, length);
    editor.selectedRange =
        NSMakeRange(location, std::min(range.length, length - location));
  });
}

- (void)endEditing {
  if (!self.editor) {
    return;
  }
  _away = NO;
  [NSNotificationCenter.defaultCenter removeObserver:self
                                                name:NSWindowDidResignKeyNotification
                                              object:nil];
  [NSNotificationCenter.defaultCenter removeObserver:self
                                                name:NSWindowDidBecomeKeyNotification
                                              object:nil];
  self.field.delegate = nil;
  [self.field abortEditing];
  [self.editor removeFromSuperview];
  self.field = nil;
  self.editor = nil;
  if (self.editingEnded) {
    self.editingEnded();
  }
}

- (BOOL)isOutside:(NSEvent*)event {
  if (!self.editor || event.window != self.window) {
    return NO;
  }
  const NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
  const NSPoint top = NSMakePoint(local.x, NSHeight(self.bounds) - local.y);
  const BOOL outside = !NSPointInRect(local, self.editor.frame) &&
                      !NSPointInRect(top, self.panelRect);
  // A click that brings the window back somewhere else ends the edit; the
  // field doesn't take focus back from where it landed.
  if (outside) {
    _away = NO;
  }
  return outside;
}

- (void)controlTextDidChange:(NSNotification*)notification {
  NSString* text = self.field.currentEditor.string ?: self.field.stringValue;
  const BOOL deleting = text.length < _lastLength;
  _lastLength = text.length;
  if (self.textChanged) {
    self.textChanged(text, deleting);
  }
}

// The bar closes on Esc, Enter, a click outside it or a tab switch, never
// because focus moved: Chromium moves it as the window loses and regains
// key status. The field takes it back.
- (void)controlTextDidEndEditing:(NSNotification*)notification {
  if (_resizing || !self.editor) {
    return;
  }
  NSText* editor = notification.userInfo[@"NSFieldEditor"];
  if (editor) {
    _awaySelection = editor.selectedRange;
  }
  _away = YES;
  if (self.window.isKeyWindow) {
    [self refocusSoon];
  }
}

- (BOOL)control:(NSControl*)control
               textView:(NSTextView*)textView
    doCommandBySelector:(SEL)command {
  if (command == @selector(cancelOperation:)) {
    // Searching a site, Esc first goes back to the default engine.
    if (self.leaveSite && self.leaveSite()) {
      return YES;
    }
    [self endEditing];
    if (self.restorePageFocus) {
      self.restorePageFocus();
    }
    return YES;
  }
  if (command == @selector(moveUp:) || command == @selector(moveDown:)) {
    if (self.moveSelection) {
      self.moveSelection(command == @selector(moveUp:) ? -1 : 1);
    }
    return YES;
  }
  // Tab never leaves the field: it searches the site on offer, if any.
  if (command == @selector(insertTab:) || command == @selector(insertBacktab:)) {
    if (command == @selector(insertTab:) && self.enterSite) {
      self.enterSite();
    }
    return YES;
  }
  if (command == @selector(deleteBackward:) &&
      NSEqualRanges(textView.selectedRange, NSMakeRange(0, 0)) &&
      self.leaveSite && self.leaveSite()) {
    return YES;
  }
  if (command != @selector(insertNewline:)) {
    return NO;
  }
  if (!self.submitSelection || !self.submitSelection()) {
    NSBeep();
  }
  return YES;
}

- (NSView*)hitTest:(NSPoint)point {
  NSPoint local = [self convertPoint:point fromView:self.superview];
  if (NSPointInRect(local, self.bounds)) {
    const CGFloat y = NSHeight(self.bounds) - local.y;
    // While the command bar is open, all of it is the bar's: a click
    // outside it only closes it.
    if (self.editor) {
      return [super hitTest:point];
    }
    // Beside the sidebar the page takes clicks.
    if (local.x >= self.sidebarWidth &&
        !(self.editor && NSPointInRect(NSMakePoint(local.x, y), self.panelRect)) &&
        !(self.editor && NSPointInRect(local, self.editor.frame))) {
      return nil;
    }
    // The toolbar row's empty space drags the window; its buttons (the last
    // 126 points of the row) don't.
    if (y < 44 && local.x < self.sidebarWidth - 126) {
      return self;
    }
  }
  return [super hitTest:point];
}

- (void)mouseDown:(NSEvent*)event {
  if (event.clickCount == 2) {
    [self.window performZoom:nil];
  } else {
    [self.window performWindowDragWithEvent:event];
  }
}

// Clicks in empty sidebar space must not drag the frameless window.
- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

@end

// The window's ground under the sidebar, below GPUI: the same as
// BrowserView's when docked, and over the page while the sidebar comes out
// over it. Never takes clicks.
@interface SteadSidebarGroundView : NSView
@end

@implementation SteadSidebarGroundView
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layer.backgroundColor =
        [NSColor colorWithSRGBRed:22 / 255.0 green:22 / 255.0 blue:22 / 255.0
                            alpha:1]
            .CGColor;
    self.autoresizingMask = NSViewHeightSizable;
  }
  return self;
}

- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
@end

// The window's leading edge while the sidebar is away: the pointer entering
// it brings the sidebar out, and leaving it (now as wide as the sidebar, with
// some slack) sends it away again. Never takes clicks.
@interface SteadSidebarEdgeView : NSView
@property(nonatomic, copy) void (^entered)(void);
@property(nonatomic, copy) void (^exited)(NSEvent*);
@end

@implementation SteadSidebarEdgeView
@synthesize entered = _entered;
@synthesize exited = _exited;

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    [self addTrackingArea:[[NSTrackingArea alloc]
                              initWithRect:NSZeroRect
                                   options:NSTrackingMouseEnteredAndExited |
                                           NSTrackingActiveInActiveApp |
                                           NSTrackingInVisibleRect
                                     owner:self
                                  userInfo:nil]];
  }
  return self;
}

- (NSView*)hitTest:(NSPoint)point {
  return nil;
}

- (void)mouseEntered:(NSEvent*)event {
  if (self.entered) {
    self.entered();
  }
}

- (void)mouseExited:(NSEvent*)event {
  if (self.exited) {
    self.exited(event);
  }
}
@end

// Over the page beside a sidebar that has come out over it: the window's
// ground in the page's two leading corners, so the page's edge steps aside
// to where it sits when docked, rounded as there, while its content stays
// put. Never takes clicks.
@interface SteadSidebarCornersView : NSView
@end

@implementation SteadSidebarCornersView {
  CAShapeLayer* _shape;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    _shape = [CAShapeLayer layer];
    _shape.fillColor = [NSColor colorWithSRGBRed:22 / 255.0
                                           green:22 / 255.0
                                            blue:22 / 255.0
                                           alpha:1]
                           .CGColor;
    _shape.actions = @{@"path" : [NSNull null], @"bounds" : [NSNull null],
                       @"position" : [NSNull null]};
    [self.layer addSublayer:_shape];
  }
  return self;
}

- (BOOL)isFlipped {
  return YES;
}

- (NSView*)hitTest:(NSPoint)point {
  return nil;
}

- (void)layout {
  [super layout];
  const CGFloat r = NSWidth(self.bounds);
  const CGFloat h = NSHeight(self.bounds);
  CGMutablePathRef path = CGPathCreateMutable();
  // The square at each corner, less the page's rounded corner.
  CGPathMoveToPoint(path, nullptr, 0, 0);
  CGPathAddLineToPoint(path, nullptr, r, 0);
  CGPathAddArc(path, nullptr, r, r, r, -M_PI_2, M_PI, true);
  CGPathCloseSubpath(path);
  CGPathMoveToPoint(path, nullptr, 0, h);
  CGPathAddLineToPoint(path, nullptr, r, h);
  CGPathAddArc(path, nullptr, r, h - r, r, M_PI_2, M_PI, false);
  CGPathCloseSubpath(path);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _shape.frame = self.layer.bounds;
  _shape.geometryFlipped = !self.layer.geometryFlipped;
  _shape.path = path;
  [CATransaction commit];
  CGPathRelease(path);
}
@end

// Drives the sidebar's springs once a frame while they move.
@interface SteadSidebarClock : NSObject
@property(nonatomic, copy) void (^tick)(void);
- (void)fire:(id)sender;
@end

@implementation SteadSidebarClock
@synthesize tick = _tick;
- (void)fire:(id)sender {
  if (self.tick) {
    self.tick();
  }
}
@end

// A menu item that runs a block.
@interface SteadBlockItem : NSMenuItem
@property(nonatomic, copy) void (^run)(void);
@end

@implementation SteadBlockItem
@synthesize run = _run;
- (instancetype)initWithTitle:(NSString*)title run:(void (^)(void))run {
  if ((self = [super initWithTitle:title
                            action:@selector(fire:)
                     keyEquivalent:@""])) {
    self.target = self;
    _run = [run copy];
  }
  return self;
}
- (void)fire:(id)sender {
  if (self.run) {
    self.run();
  }
}
@end

// A space color's RGB, by its name in kSpaceColors (Settings draws the
// same).
static NSColor* SpaceColor(NSString* name) {
  static const struct {
    const char* name;
    int rgb;
  } kColors[] = {{"gray", 0x8E8E93},   {"green", 0x0E8F5F},
                 {"blue", 0x0A7CC2},   {"purple", 0x6259B0},
                 {"yellow", 0xD08C00}, {"pink", 0xC85C78},
                 {"red", 0xD9475A},    {"orange", 0xD75A26}};
  int rgb = kColors[0].rgb;
  for (const auto& color : kColors) {
    if ([name isEqualToString:@(color.name)]) {
      rgb = color.rgb;
    }
  }
  return [NSColor colorWithSRGBRed:((rgb >> 16) & 0xFF) / 255.0
                             green:((rgb >> 8) & 0xFF) / 255.0
                              blue:(rgb & 0xFF) / 255.0
                             alpha:1];
}

// A filled circle in `color`, ringed when `ringed`: a swatch, or a menu
// item's dot.
static NSImage* SpaceDot(NSColor* color, CGFloat size, BOOL ringed) {
  return [NSImage
       imageWithSize:NSMakeSize(size, size)
             flipped:NO
      drawingHandler:^BOOL(NSRect rect) {
        const CGFloat inset = ringed ? 4 : 0;
        [color setFill];
        [[NSBezierPath
            bezierPathWithOvalInRect:NSInsetRect(rect, inset, inset)] fill];
        if (ringed) {
          [color setStroke];
          NSBezierPath* ring =
              [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(rect, 1, 1)];
          ring.lineWidth = 2;
          [ring stroke];
        }
        return YES;
      }];
}

// A space's name and color, and for a new one, whether it shares another
// space's data (and whose): a popover from the sidebar's + or a dot's Edit.
@interface SteadSpaceForm : NSViewController
// `share` is the index of the space whose data it shares, or -1 for its own.
@property(nonatomic, copy) void (^done)
    (NSString* name, NSString* color, NSInteger share);
@property(nonatomic, weak) NSPopover* popover;
// Without `spaces`, an edit: no sharing to pick.
- (instancetype)initWithTitle:(NSString*)title
                         name:(NSString*)name
                  placeholder:(NSString*)placeholder
                        color:(NSString*)color
                       spaces:(NSArray<NSString*>*)spaces
                  spaceColors:(NSArray<NSString*>*)spaceColors
                     selected:(NSInteger)selected
                      confirm:(NSString*)confirm;
@end

@implementation SteadSpaceForm {
  NSString* _title;
  NSString* _initial;
  NSString* _placeholder;
  NSString* _color;
  NSArray<NSString*>* _spaces;
  NSArray<NSString*>* _spaceColors;
  NSInteger _selected;
  NSString* _confirm;
  NSTextField* _name;
  NSMutableArray<NSButton*>* _swatches;
  NSButton* _share;
  NSPopUpButton* _with;
  NSTextField* _note;
}
@synthesize done = _done;
@synthesize popover = _popover;

- (instancetype)initWithTitle:(NSString*)title
                         name:(NSString*)name
                  placeholder:(NSString*)placeholder
                        color:(NSString*)color
                       spaces:(NSArray<NSString*>*)spaces
                  spaceColors:(NSArray<NSString*>*)spaceColors
                     selected:(NSInteger)selected
                      confirm:(NSString*)confirm {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _title = [title copy];
    _initial = [name copy];
    _placeholder = [placeholder copy];
    _color = [color copy];
    _spaces = [spaces copy];
    _spaceColors = [spaceColors copy];
    _selected = selected;
    _confirm = [confirm copy];
  }
  return self;
}

- (void)loadView {
  constexpr CGFloat kWidth = 260;
  NSTextField* heading = [NSTextField labelWithString:_title];
  heading.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];

  _name = [NSTextField textFieldWithString:_initial];
  _name.placeholderString = _placeholder;
  _name.bezelStyle = NSTextFieldRoundedBezel;
  [_name.widthAnchor constraintEqualToConstant:kWidth].active = YES;

  _swatches = [NSMutableArray array];
  for (const char* name : stead::kSpaceColors) {
    NSButton* swatch = [NSButton buttonWithImage:[[NSImage alloc] init]
                                          target:self
                                          action:@selector(pickColor:)];
    swatch.bordered = NO;
    swatch.identifier = @(name);
    swatch.toolTip = [@(name) capitalizedString];
    swatch.accessibilityLabel = swatch.toolTip;
    [swatch.widthAnchor constraintEqualToConstant:24].active = YES;
    [swatch.heightAnchor constraintEqualToConstant:24].active = YES;
    [_swatches addObject:swatch];
  }
  [self showColor];
  NSStackView* colors = [NSStackView stackViewWithViews:_swatches];
  colors.spacing = (kWidth - 24 * 8) / 7;

  NSMutableArray<NSView*>* rows =
      [NSMutableArray arrayWithObjects:heading, _name, colors, nil];
  if (_spaces.count > 0) {
    // Off by default: a new space keeps data of its own. On, it shares the
    // data of the space picked, the space shown to begin with.
    _share = [NSButton checkboxWithTitle:@"Share data with another space"
                                  target:self
                                  action:@selector(toggleShare:)];
    _share.state = NSControlStateValueOff;
    _with = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for (NSUInteger i = 0; i < _spaces.count; ++i) {
      [_with addItemWithTitle:_spaces[i]];
      _with.lastItem.image =
          SpaceDot(SpaceColor(_spaceColors[i]), 10, NO);
    }
    [_with selectItemAtIndex:_selected];
    [_with.widthAnchor constraintEqualToConstant:kWidth].active = YES;
    _note = [NSTextField wrappingLabelWithString:@""];
    _note.font = [NSFont systemFontOfSize:11];
    _note.textColor = NSColor.secondaryLabelColor;
    [_note.widthAnchor constraintEqualToConstant:kWidth].active = YES;
    [self toggleShare:nil];
    [rows addObjectsFromArray:@[ _share, _with, _note ]];
  }

  NSButton* cancel = [NSButton buttonWithTitle:@"Cancel"
                                        target:self
                                        action:@selector(cancel:)];
  cancel.keyEquivalent = @"\e";
  NSButton* confirm = [NSButton buttonWithTitle:_confirm
                                         target:self
                                         action:@selector(confirm:)];
  confirm.keyEquivalent = @"\r";
  NSStackView* buttons = [NSStackView
      stackViewWithViews:@[ [[NSView alloc] init], cancel, confirm ]];
  buttons.spacing = 8;
  [buttons.widthAnchor constraintEqualToConstant:kWidth].active = YES;
  [rows addObject:buttons];

  NSStackView* stack = [NSStackView stackViewWithViews:rows];
  stack.orientation = NSUserInterfaceLayoutOrientationVertical;
  stack.alignment = NSLayoutAttributeLeading;
  stack.spacing = 10;
  [stack setCustomSpacing:6 afterView:heading];
  [stack setCustomSpacing:14 afterView:colors];
  if (_with) {
    [stack setCustomSpacing:6 afterView:_share];
    [stack setCustomSpacing:6 afterView:_with];
    [stack setCustomSpacing:14 afterView:_note];
  }
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  // A popover sizes to its view's constraints; a stack's own edge insets
  // don't count there, so the margin is the container's.
  NSView* root = [[NSView alloc] init];
  [root addSubview:stack];
  [NSLayoutConstraint activateConstraints:@[
    [stack.topAnchor constraintEqualToAnchor:root.topAnchor constant:16],
    [stack.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-16],
    [stack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
    [stack.trailingAnchor constraintEqualToAnchor:root.trailingAnchor
                                         constant:-16],
  ]];
  self.view = root;
}

- (void)showColor {
  for (NSButton* swatch in _swatches) {
    const BOOL chosen = [swatch.identifier isEqualToString:_color] ||
                        (_color.length == 0 && swatch == _swatches.firstObject);
    swatch.image = SpaceDot(SpaceColor(swatch.identifier), 24, chosen);
    swatch.accessibilityValue = chosen ? @"selected" : nil;
  }
}

- (void)pickColor:(NSButton*)sender {
  _color = [sender.identifier copy];
  [self showColor];
}

- (void)toggleShare:(id)sender {
  const BOOL sharing = _share.state == NSControlStateValueOn;
  _with.enabled = sharing;
  _note.stringValue =
      sharing ? @"It shares history, passwords, extensions and sign-ins "
                @"with the space you pick. This can’t be changed later."
              : @"It keeps its own history, passwords, extensions and "
                @"sign-ins. This can’t be changed later.";
}

- (void)viewDidAppear {
  [super viewDidAppear];
  // Shown from a menu or the sidebar, the popover isn't key yet: typing
  // would go to the page.
  [self.view.window makeKeyWindow];
  [self.view.window makeFirstResponder:_name];
}

- (void)confirm:(id)sender {
  if (self.done) {
    const BOOL sharing = _share && _share.state == NSControlStateValueOn;
    self.done(_name.stringValue, _color ?: @"",
              sharing ? _with.indexOfSelectedItem : -1);
  }
  [self.popover performClose:nil];
}

- (void)cancel:(id)sender {
  [self.popover performClose:nil];
}
@end

namespace stead {

namespace {

// The gap left beside the page while the sidebar is away; the page's own
// inset on its other sides.
constexpr CGFloat kAwayGap = 8;

// Exclude profiles queued for deletion before Chromium removes their entries.
std::set<base::FilePath>& Doomed() {
  static base::NoDestructor<std::set<base::FilePath>> paths;
  return *paths;
}

// The blank tab's page: a shade lighter than the sidebar's ground.
constexpr SkColor kEmptyPageColor = SkColorSetRGB(30, 30, 30);

// `x, y` from the top-left in the shell's points, in `view`'s coordinates.
NSRect Anchor(NSView* view, double x, double y) {
  return NSMakeRect(x - 1, NSHeight(view.bounds) - y - 1, 2, 2);
}
// How near the leading edge the pointer brings the sidebar out, and how far
// past it the sidebar then stays.
constexpr CGFloat kPeekEdge = 12;
constexpr CGFloat kPeekSlack = 16;

// A critically damped spring, as the sidebar's own (src/motion.rs): moves
// can be interrupted, and it never overshoots.
struct Motion {
  double value;
  double target;
  double omega;
  double velocity = 0;

  // Returns whether it is still moving.
  bool Step(double dt) {
    const double x = value - target;
    if (std::abs(x) < 1e-3 && std::abs(velocity) < 1e-3) {
      value = target;
      velocity = 0;
      return false;
    }
    const double decay = std::exp(-omega * dt);
    const double c = velocity + omega * x;
    value = target + (x + c * dt) * decay;
    velocity = (c - omega * (x + c * dt)) * decay;
    return true;
  }
};

// Keeps `views` above every other subview of their superview, in order:
// over the page, without taking them out of the window.
NSComparisonResult FrontLast(__kindof NSView* a, __kindof NSView* b, void* context) {
  NSArray* views = (__bridge NSArray*)context;
  const NSUInteger ia = [views indexOfObjectIdenticalTo:a];
  const NSUInteger ib = [views indexOfObjectIdenticalTo:b];
  if (ia == ib) {
    return NSOrderedSame;
  }
  if (ia == NSNotFound) {
    return NSOrderedAscending;
  }
  if (ib == NSNotFound) {
    return NSOrderedDescending;
  }
  return ia < ib ? NSOrderedAscending : NSOrderedDescending;
}

}  // namespace

struct Icon {
  gfx::Image image;
  bool seen = false;
};

// Read only the small, already decoded favicon. No page pixels, cache
// paths, network requests, or PNG encoding cross the bridge.
void SendIcon(SteadFaviconV1Fn send,
              uint64_t shell_id,
              uint64_t tab_id,
              const gfx::Image& image) {
  if (!image.IsEmpty()) {
    const auto& rep = image.ToImageSkia()->GetRepresentation(2.0f);
    SkPixmap source;
    if (!rep.is_null() && rep.GetBitmap().peekPixels(&source)) {
      constexpr int kSize = 32;
      std::array<uint8_t, kSize * kSize * 4> bytes;
      SkPixmap target(SkImageInfo::Make(kSize, kSize, kBGRA_8888_SkColorType,
                                        kUnpremul_SkAlphaType),
                      bytes.data(), kSize * 4);
      if (source.scalePixels(target,
                             SkSamplingOptions(SkFilterMode::kLinear))) {
        send(shell_id, tab_id, bytes.data());
        return;
      }
    }
  }
  send(shell_id, tab_id, nullptr);
}

struct ObjCStorage {
  std::unordered_map<uint64_t, Icon> icons;
  // A space's name, from + or a dot's Rename.
  NSPopover* __strong popover = nil;
  SteadSidebarContainerView* __strong container = nil;
  // The window's own shortcuts; see OnLibraryLoaded().
  id __strong key_monitor = nil;
  SteadSidebarEdgeView* __strong edge = nil;
  SteadSidebarCornersView* __strong corners = nil;
  SteadSidebarClock* __strong clock = nil;
  SteadSidebarGroundView* __strong ground = nil;
  // Ends an edit on a click outside the field and its suggestions.
  id __strong mouse_monitor = nil;
  // Suggestions' favicons: ids by page, and those delivered to the shell.
  // Apart from tab ids (int32 handles).
  std::map<GURL, uint64_t> icon_ids;
  std::set<uint64_t> icons_loaded;
  uint64_t next_icon = uint64_t{1} << 40;
  base::CancelableTaskTracker icon_tracker;
  // A CADisplayLink on macOS 14 and later, else an NSTimer.
  id __strong ticker = nil;
  CFTimeInterval last_tick = 0;
  // How much room the page leaves the sidebar (1 docked, 0 away), and how
  // far out the sidebar is (1 in place, 0 off the leading edge). They
  // differ while it is out over the page.
  Motion room{1, 1, 22};
  Motion shown{1, 1, 30};
  // Where the traffic lights sit with the sidebar in place.
  std::optional<std::array<NSPoint, 3>> lights;
};

// The `ctx` handed to stead_mount_v1(). Outlives the mount: it is destroyed
// only after stead_unmount_v1() returns.
struct ActionSink {
  scoped_refptr<base::SequencedTaskRunner> task_runner;
  base::WeakPtr<SteadSidebarHost> host;
};

namespace {

// `send` for the shell. Never runs an action synchronously: the shell may call
// this from inside its own event dispatch or from inside stead_sync_v1(), and
// TabStripModel forbids re-entrant mutation. The strings are borrowed, so they
// are copied before posting. A task bound to a WeakPtr is dropped if the host
// is gone by the time it runs.
void SendTrampoline(void* ctx,
                    const char* action,
                    uint64_t tab_id,
                    const char* value) {
  if (!ctx || !action) {
    return;
  }
  auto* sink = static_cast<ActionSink*>(ctx);
  const size_t action_length = strnlen(action, kMaxActionLength + 1);
  if (action_length > kMaxActionLength) {
    return;
  }
  std::string value_copy;
  if (value) {
    const size_t value_length = strnlen(value, kMaxValueLength + 1);
    if (value_length > kMaxValueLength) {
      return;
    }
    value_copy.assign(value, value_length);
  }
  sink->task_runner->PostTask(
      FROM_HERE, base::BindOnce(&SteadSidebarHost::HandleAction, sink->host,
                                std::string(action, action_length), tab_id,
                                std::move(value_copy)));
}

uint64_t TabId(const tabs::TabInterface* tab) {
  // Tab handles are positive int32 values, unique and stable for the life of
  // the tab (they survive moves, pinning and contents replacement).
  const int32_t raw = tab->GetHandle().raw_value();
  return raw > 0 ? static_cast<uint64_t>(raw) : 0;
}

}  // namespace

// static
namespace {

// A profile nobody named carries Chromium's placeholder ("Your Chromium", or
// "Your Stead" since the rebrand), and the Profiles menu and window titles
// show it. Settings calls that profile by the person's own name; give it that
// name everywhere, once.
void NameUnnamedProfile() {
  static bool done = false;
  if (done || !g_browser_process->profile_manager()) {
    return;
  }
  done = true;
  const std::u16string own = base::SysNSStringToUTF16(NSFullUserName());
  if (own.empty()) {
    return;
  }
  ProfileAttributesStorage& storage =
      g_browser_process->profile_manager()->GetProfileAttributesStorage();
  const std::u16string placeholder =
      l10n_util::GetStringUTF16(IDS_PROFILE_MENU_PLACEHOLDER_PROFILE_NAME);
  std::vector<ProfileAttributesEntry*> entries =
      storage.GetAllProfilesAttributes();
  for (ProfileAttributesEntry* entry : entries) {
    if (entry->GetLocalProfileName() == own) {
      return;
    }
  }
  for (ProfileAttributesEntry* entry : entries) {
    const std::u16string name = entry->GetLocalProfileName();
    if (entry->IsUsingDefaultName() &&
        (name == placeholder || name == u"Your Chromium")) {
      entry->SetLocalProfileName(own, /*is_default_name=*/false);
      return;
    }
  }
}

// A new split's pane, still on Chrome's tab picker, or on the new tab page
// it shows instead in a private window or when it loads before its split.
bool IsSplitPicker(const tabs::TabInterface* tab) {
  if (!tab || !tab->IsSplit() || !tab->GetContents()) {
    return false;
  }
  const GURL& url = tab->GetContents()->GetVisibleURL();
  return url.spec() == chrome::kChromeUISplitViewNewTabPageURL ||
         (url.SchemeIs("chrome") &&
          (url.host() == "newtab" || url.host() == "new-tab-page"));
}

// The tab open at `url` that a new split's pane can take: one of `shown`, the
// space's, not a pinned tile or in a split already; kNoTab for none.
int SplitCandidate(TabStripModel* model,
                   const std::vector<int>& shown,
                   const GURL& url) {
  for (const int i : shown) {
    tabs::TabInterface* const tab = model->GetTabAtIndex(i);
    content::WebContents* const page = tab ? tab->GetContents() : nullptr;
    if (page && !tab->IsSplit() && !tab->IsPinned() &&
        (page->GetLastCommittedURL() == url || page->GetVisibleURL() == url)) {
      return i;
    }
  }
  return TabStripModel::kNoTab;
}

// Chrome's new tab page, not yet navigated away from.
bool IsFreshNewTabPage(content::WebContents* contents) {
  if (!contents || IsEmptyTab(contents) ||
      contents->GetController().GetEntryCount() > 1) {
    return false;
  }
  const GURL url = contents->GetVisibleURL();
  return url.SchemeIs("chrome") &&
         (url.host() == "newtab" || url.host() == "new-tab-page" ||
          url.host() == "new-tab-page-third-party");
}

}  // namespace

std::unique_ptr<SteadSidebarHost> SteadSidebarHost::MaybeCreate(
    BrowserWindowInterface* browser,
    views::View* browser_view) {
  if (!IsSteadShellRequested() || !browser || !browser_view ||
      !browser_view->GetWidget()) {
    return nullptr;
  }
  // Normal tabbed windows only: no popups, app windows, devtools or PiP.
  if (browser->GetType() != BrowserWindowInterface::TYPE_NORMAL) {
    return nullptr;
  }
  NameUnnamedProfile();
  StartUniversalSettings();
  auto host = base::WrapUnique(new SteadSidebarHost(browser, browser_view));
  host->Start();
  return host;
}

SteadSidebarHost::SteadSidebarHost(BrowserWindowInterface* browser,
                                   views::View* browser_view)
    : browser_(browser), browser_view_(browser_view) {}

SteadSidebarHost::~SteadSidebarHost() {
  Shutdown();
}

void SteadSidebarHost::Start() {
  Hosts().push_back(this);
  objc_ = std::make_unique<ObjCStorage>();
  objc_->container = [[SteadSidebarContainerView alloc]
      initWithFrame:NSMakeRect(0, 0, width_, 0)];

  native_host_ =
      browser_view_->AddChildView(std::make_unique<views::NativeViewHost>());
  native_host_->Attach(gfx::NativeView(objc_->container));
  browser_view_->InvalidateLayout();

  LoadSteadShellLibrary(base::BindOnce(&SteadSidebarHost::OnLibraryLoaded,
                                       weak_factory_.GetWeakPtr()));
}

gfx::Rect SteadSidebarHost::bounds() const {
  return native_host_ && native_host_->GetVisible() ? native_host_->bounds()
                                                    : gfx::Rect();
}

// One-shot memory reclamation for hidden renderers (background tabs) and
// extension background hosts (e.g. uBlock Origin after filter compilation,
// whose MV2 background page keeps VisibleClientCount() > 0) plus browser-
// process allocators. Leaves zero periodic wakeups or idle CPU.
class IdleMemoryTrimmer {
 public:
  static IdleMemoryTrimmer& Get() {
    static base::NoDestructor<IdleMemoryTrimmer> trimmer;
    return *trimmer;
  }

  void Schedule(base::TimeDelta delay) {
    timer_.Start(FROM_HERE, delay,
                 base::BindOnce(&IdleMemoryTrimmer::Trim,
                                base::Unretained(this),
                                /*repurge_extensions=*/false));
  }

  void ScheduleStartupMilestones() {
    startup_stage_ = 0;
    ScheduleNextStartupMilestone();
  }

 private:
  void ScheduleNextStartupMilestone() {
    static constexpr base::TimeDelta kDelays[] = {
        base::Seconds(5), base::Seconds(6), base::Seconds(6),
        base::Seconds(7), base::Seconds(2), base::Seconds(6)};
    if (startup_stage_ >= std::size(kDelays)) {
      return;
    }
    const base::TimeDelta delay = kDelays[startup_stage_++];
    startup_timer_.Start(FROM_HERE, delay,
                         base::BindOnce(&IdleMemoryTrimmer::OnStartupMilestone,
                                        base::Unretained(this)));
  }

  void OnStartupMilestone() {
    Trim(/*repurge_extensions=*/true);
    ScheduleNextStartupMilestone();
  }

  void Trim(bool repurge_extensions) {
    std::set<content::ChildProcessId> alive;
    for (auto it = content::RenderProcessHost::AllHostsIterator();
         !it.IsAtEnd(); it.Advance()) {
      content::RenderProcessHost* rph = it.GetCurrentValue();
      if (!rph || !rph->IsInitializedAndNotDead()) {
        continue;
      }
      const content::ChildProcessId id = rph->GetID();
      alive.insert(id);
      bool is_extension = false;
      if (content::BrowserContext* ctx = rph->GetBrowserContext()) {
        if (auto* map = extensions::ProcessMap::Get(ctx)) {
          is_extension = map->Contains(id);
        }
      }
      // Keep normal page renderers' Skia/Blink tile caches warm so Cmd+1..8
      // tab switches paint in a single frame; only purge extension background
      // hosts (e.g. uBlock Origin after filter-list compilation).
      if (!is_extension) {
        continue;
      }
      const bool inserted = purged_.insert(id).second;
      if (inserted || repurge_extensions) {
        rph->PurgeIdleMemory();
      }
    }
    std::erase_if(purged_, [&](const content::ChildProcessId& id) {
      return !alive.contains(id);
    });
    content::RenderProcessHost::PurgeBrowserIdleMemory();
    malloc_zone_pressure_relief(nullptr, 0);
  }

  base::OneShotTimer timer_;
  base::OneShotTimer startup_timer_;
  size_t startup_stage_ = 0;
  std::set<content::ChildProcessId> purged_;
};

void ScheduleIdleMemoryTrim(base::TimeDelta delay) {
  IdleMemoryTrimmer::Get().Schedule(delay);
}

void ScheduleStartupMemoryTrims() {
  IdleMemoryTrimmer::Get().ScheduleStartupMilestones();
}

void SteadSidebarHost::OnLibraryLoaded(const SteadShellApi* api) {
  if (!active_) {
    return;
  }
  if (!api) {
    Fail("libstead_shell.dylib unavailable");
    return;
  }
  if (!native_host_ || !native_host_->GetWidget() || !objc_ ||
      !objc_->container) {
    Fail("sidebar view detached before mount");
    return;
  }

  api_ = api;
  sink_ = std::make_unique<ActionSink>();
  sink_->task_runner = base::SequencedTaskRunner::GetCurrentDefault();
  sink_->host = weak_factory_.GetWeakPtr();

  const uint64_t shell_id = api_->mount((__bridge void*)objc_->container,
                                        sink_.get(), &SendTrampoline);
  if (!shell_id) {
    Fail("stead_mount_v1 returned 0");
    return;
  }
  shell_id_ = shell_id;

  browser_->GetTabStripModel()->AddObserver(this);
  {
    TabStripModel* const model = browser_->GetTabStripModel();
    const auto spaces = SpacesFor(browser_->GetProfile());
    if (!spaces.empty()) {
      space_ = spaces.front().id;
      // A new window opens on the space of the window it was opened from,
      // as in Arc; a restored one then follows its page.
      BrowserWindowInterface* const from =
          GlobalBrowserCollection::GetInstance()->GetLastActiveBrowser();
      if (SteadSidebarHost* const other = from && from != browser_ &&
                                                  from->GetProfile() ==
                                                      browser_->GetProfile()
                                              ? For(from)
                                              : nullptr;
          other && std::ranges::any_of(spaces, [&](const SpaceInfo& space) {
            return space.id == other->space_;
          })) {
        space_ = other->space_;
      }
    }
    FollowTab(model->GetActiveWebContents(), /*restoring=*/true);
    for (int i = 0; i < model->count(); ++i) {
      content::WebContents* const contents = model->GetWebContentsAt(i);
      stead::SteadWebStore::CreateForWebContents(contents);
      if (IsEmptyTab(contents)) {
        contents->SetPageBaseBackgroundColor(kEmptyPageColor);
        SaveSpaceInSession(contents);
      } else if (SpaceOf(contents).empty()) {
        PlaceInSpace(contents);
      }
      // A new window's first tab comes before the sidebar mounts.
      if (IsFreshNewTabPage(contents)) {
        ReplaceNewTabPage(contents);
      }
    }
    // Keep a blank tab so closing the last page leaves the window open.
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<SteadSidebarHost> host) {
                         if (!host) {
                           return;
                         }
                         host->Settle();
                       },
                       weak_factory_.GetWeakPtr()));
    if (PrefService* state = g_browser_process->local_state()) {
      spaces_prefs_.Init(state);
      spaces_prefs_.Add(
          kSpacesPref, base::BindRepeating(
                           [](base::WeakPtr<SteadSidebarHost> host) {
                             if (!host) {
                               return;
                             }
                             host->ScheduleSync();
                             // A renamed empty space retitles its window.
                             if (auto* view = views::AsViewClass<BrowserView>(
                                     host->browser_view_.get())) {
                               view->UpdateTitleBar();
                             }
                           },
                           weak_factory_.GetWeakPtr()));
    }
  }
  observing_ = true;

  browser_view_->SetBackground(
      views::CreateSolidBackground(SkColorSetRGB(22, 22, 22)));
  auto weak = weak_factory_.GetWeakPtr();
  // The ground under the sidebar only: beside it, while the suggestions
  // span the page, the page shows.
  objc_->container.layer.backgroundColor = NSColor.clearColor.CGColor;
  objc_->ground = [[SteadSidebarGroundView alloc]
      initWithFrame:NSMakeRect(0, 0, width_,
                               NSHeight(objc_->container.bounds))];
  [objc_->container addSubview:objc_->ground
                    positioned:NSWindowBelow
                    relativeTo:nil];
  objc_->container.sidebarWidth = width_;
  objc_->container.textChanged = ^(NSString* text, BOOL deleting) {
    if (weak && weak->omnibox_) {
      weak->omnibox_->Update(base::SysNSStringToUTF16(text), deleting);
    }
  };
  objc_->container.moveSelection = ^BOOL(NSInteger delta) {
    return weak && weak->omnibox_ &&
           weak->omnibox_->Move(static_cast<int>(delta));
  };
  objc_->container.submitSelection = ^BOOL {
    if (!weak || !weak->omnibox_) {
      return NO;
    }
    // An empty site search goes to the site.
    if (weak->omnibox_->Site() && weak->omnibox_->typed().empty()) {
      const GURL home = weak->omnibox_->SiteHome();
      if (!home.is_valid()) {
        return NO;
      }
      weak->Open(home, ui::PAGE_TRANSITION_KEYWORD, /*switch_to_tab=*/false);
      return YES;
    }
    const int selected = weak->omnibox_->selected();
    return weak->OpenSuggestion(selected >= 0 ? selected : 0);
  };
  objc_->container.enterSite = ^BOOL {
    return weak && weak->omnibox_ && weak->omnibox_->EnterSite();
  };
  objc_->container.leaveSite = ^BOOL {
    return weak && weak->omnibox_ && weak->omnibox_->LeaveSite();
  };
  objc_->container.editingEnded = ^{
    if (weak) {
      weak->OnEditingEnded();
    }
  };
  SteadSidebarContainerView* container = objc_->container;
  objc_->mouse_monitor = [NSEvent
      addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown |
                                           NSEventMaskRightMouseDown
                                   handler:^NSEvent*(NSEvent* event) {
                                     if ([container isOutside:event]) {
                                       // After the click lands where it
                                       // was meant to.
                                       dispatch_async(
                                           dispatch_get_main_queue(), ^{
                                             [container endEditing];
                                           });
                                     }
                                     return event;
                                   }];
  objc_->container.restorePageFocus = ^{
    if (weak) {
      auto* tab = weak->browser_->GetTabStripModel()->GetActiveWebContents();
      if (tab) {
        tab->Focus();
      }
    }
  };
  // Away, the leading edge brings the sidebar out over the page; past it
  // (and its slack) the sidebar goes again. Off the window's leading side
  // it stays: the pointer only overshot the edge.
  if (NSView* superview = objc_->container.superview) {
    objc_->corners = [[SteadSidebarCornersView alloc] initWithFrame:NSZeroRect];
    objc_->corners.hidden = YES;
    [superview addSubview:objc_->corners];
    objc_->edge = [[SteadSidebarEdgeView alloc] initWithFrame:NSZeroRect];
    objc_->edge.hidden = YES;
    objc_->edge.entered = ^{
      if (weak) {
        weak->SetPeeking(true);
      }
    };
    objc_->edge.exited = ^(NSEvent* event) {
      if (weak && event.locationInWindow.x >= 0) {
        weak->SetPeeking(false);
      }
    };
    [superview addSubview:objc_->edge];
  }
  objc_->clock = [[SteadSidebarClock alloc] init];
  objc_->clock.tick = ^{
    if (weak) {
      weak->Tick();
    }
  };
  // Browser shortcuts, as in Arc: ⌘S shows and hides the sidebar and ⌘⇧C
  // copies the page's address, whatever has focus. A page never sees them,
  // so it can't take them over.
  objc_->key_monitor = [NSEvent
      addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                   handler:^NSEvent*(NSEvent* event) {
                                     return weak && weak->HandleShortcut(event)
                                                ? nil
                                                : event;
                                   }];
  // Initial state, synchronously once the container has non-zero bounds.
  if (NSHeight(objc_->container.bounds) > 0) {
    SyncNow();
  } else {
    ScheduleSync();
  }
  // Prewarm Omnibox and Settings once after the first window is visible so
  // Cmd+L, Cmd+T, and Cmd+, open in one frame without delaying cold launch,
  // and reclaim startup garbage once extension workers settle.
  base::SequencedTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE,
      base::BindOnce(
          [](base::WeakPtr<SteadSidebarHost> host) {
            if (!host || !host->active_) {
              return;
            }
            if (!host->omnibox_) {
              host->omnibox_ = std::make_unique<SteadOmnibox>(
                  host->CurrentProfile(),
                  base::BindRepeating(&SteadSidebarHost::OnOmniboxChanged,
                                      host->weak_factory_.GetWeakPtr()));
            }
            // Pre-create a zero-renderer blank tab when multiple spaces exist
            // so swiping into an empty space never creates WebContents mid-gesture.
            if (SpacesFor(host->browser_->GetProfile()).size() > 1) {
              host->EnsureEmptyTab(/*show=*/false);
            }
          },
          weak_factory_.GetWeakPtr()),
      base::Milliseconds(250));
  static bool g_post_mount_warmed = false;
  if (!g_post_mount_warmed) {
    g_post_mount_warmed = true;
    base::SequencedTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<SteadSidebarHost> host) {
              PrewarmSteadSettingsLibrary(host ? host->CurrentProfile()
                                               : nullptr);
            },
            weak_factory_.GetWeakPtr()),
        base::Milliseconds(500));
    ScheduleStartupMemoryTrims();
  }
  auto* contents = browser_->GetTabStripModel()->GetActiveWebContents();
  if (contents && contents->FocusLocationBarByDefault()) {
    // Post so `BrowserView::stead_sidebar_` is assigned when mounting ran
    // synchronously inside Start().
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<SteadSidebarHost> host) {
                         if (host && host->shell_id_) {
                           chrome::FocusLocationBar(host->browser_);
                         }
                       },
                       weak_factory_.GetWeakPtr()));
  }
}

float SteadSidebarHost::page_corner_radius() const {
  // Concentric with the window's rounded corners (`inner = outer - inset`).
  // On macOS 26, Chromium's BrowserWindowFrame sets the window corner radius
  // to 20pt (13pt traffic-light inset + 7pt button radius); query the theme
  // frame directly so it stays exact if the window radius ever changes.
  CGFloat window_radius = 10.0;
  if (@available(macOS 26, *)) {
    window_radius = 20.0;
  }
  if (views::Widget* widget = browser_view_->GetWidget()) {
    NSWindow* window = widget->GetNativeWindow().GetNativeNSWindow();
    NSView* frame = window.contentView.superview;
    SEL selector = NSSelectorFromString(@"_getCachedWindowCornerRadius");
    if ([frame respondsToSelector:selector]) {
      using Getter = CGFloat (*)(id, SEL);
      const CGFloat radius =
          reinterpret_cast<Getter>([frame methodForSelector:selector])(
              frame, selector);
      if (radius > 0) {
        window_radius = radius;
      }
    }
  }
  return static_cast<float>(std::max<CGFloat>(0.0, window_radius - kAwayGap));
}

void SteadSidebarHost::Layout(const BrowserLayoutParams& local_params,
                              bool visible) {
  if (!native_host_) {
    return;
  }
  client_ = local_params.IsEmpty() ? gfx::Rect()
                                   : local_params.visual_client_area;
  visible_ = visible && width() > 0 && !client_.IsEmpty();
  Place();
  if (sync_scheduled_ && shell_id_ && objc_ && objc_->container &&
      NSHeight(objc_->container.bounds) > 0) {
    SyncNow();
  }
  if (focus_after_layout_ && !collapsed_ && visible_ &&
      std::min(width_, client_.width()) >= kMinSidebarWidth) {
    focus_after_layout_ = false;
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<SteadSidebarHost> host) {
                         if (host && !host->collapsed_ && host->shell_id_) {
                           chrome::FocusLocationBar(host->browser_);
                         }
                       },
                       weak_factory_.GetWeakPtr()));
  }
}

void SteadSidebarHost::Place() {
  if (!native_host_ || !objc_ || !objc_->container) {
    return;
  }
  const double shown = objc_->shown.value;
  // The sidebar's leading edge: 0 in place, its width off the window.
  const int sidebar_x = static_cast<int>(std::lround(-width_ * (1 - shown)));
  // The command bar floats over the whole window, the sidebar in or away.
  const bool bar = (panel_open_ || split_preview_) && !client_.IsEmpty();
  const bool out = (visible_ && shown > 0.001) || bar;
  const int sidebar_width = std::min(width_, client_.width());
  bar_inset_ = -sidebar_x;
  if (out) {
    native_host_->SetBoundsRect(
        gfx::Rect(client_.x() + sidebar_x, client_.y(),
                  bar ? client_.width() - sidebar_x : sidebar_width,
                  client_.height()));
  }
  native_host_->SetVisible(out);
  SteadSidebarContainerView* container = objc_->container;
  container.sidebarWidth = sidebar_width;
  objc_->ground.frame =
      NSMakeRect(0, 0, sidebar_width, NSHeight(container.bounds));

  NSView* superview = objc_->container.superview;
  views::Widget* widget = browser_view_->GetWidget();
  if (!superview || !widget) {
    return;
  }
  // BrowserView-local x and width, across the client area, in the
  // superview's coordinates (as NativeViewHostMac converts).
  const gfx::Rect client = browser_view_->ConvertRectToWidget(client_);
  const int height = widget->GetClientAreaBoundsInScreen().height();
  const auto cocoa = [&](CGFloat x, CGFloat width, CGFloat inset) {
    return [superview
        convertRect:NSMakeRect(client.x() + x,
                               height - client.bottom() + inset, width,
                               client.height() - inset * 2)
           fromView:nil];
  };

  // Out over the page, the page's edge steps aside to where it sits docked,
  // rounded as there.
  const CGFloat card = width_ * shown;
  const bool stepped = out && card > reserved_ + 0.5;
  objc_->corners.hidden = !stepped;
  if (stepped) {
    objc_->corners.frame = cocoa(card, page_corner_radius(), kAwayGap);
  }

  // Away: the edge that brings it out, as wide as the sidebar while it is.
  const bool away = visible_ && collapsed_;
  objc_->edge.hidden = !away;
  if (away) {
    objc_->edge.frame =
        cocoa(0, peeking_ ? width_ + kPeekSlack : kPeekEdge, 0);
  }

  // The traffic lights belong to the sidebar's top row and travel with it.
  NSWindow* window = superview.window;
  const std::array<NSWindowButton, 3> kinds = {
      NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton};
  if (sidebar_x == 0 || !visible_) {
    if (objc_->lights) {
      for (size_t i = 0; i < kinds.size(); ++i) {
        NSButton* button = [window standardWindowButton:kinds[i]];
        [button setFrameOrigin:(*objc_->lights)[i]];
        button.hidden = NO;
      }
      objc_->lights.reset();
    }
    return;
  }
  if (!objc_->lights) {
    std::array<NSPoint, 3> origins;
    for (size_t i = 0; i < kinds.size(); ++i) {
      origins[i] = [window standardWindowButton:kinds[i]].frame.origin;
    }
    objc_->lights = origins;
  }
  for (size_t i = 0; i < kinds.size(); ++i) {
    NSButton* button = [window standardWindowButton:kinds[i]];
    NSPoint origin = (*objc_->lights)[i];
    origin.x += sidebar_x;
    [button setFrameOrigin:origin];
    button.hidden = !out;
  }
}

void SteadSidebarHost::SetCollapsed(bool collapsed) {
  if (!active_ || collapsed == collapsed_) {
    return;
  }
  collapsed_ = collapsed;
  // Docking a peek opens the room under it; going away goes, even with the
  // pointer over it.
  peeking_ = false;
  SteadSidebarContainerView* view = objc_->container;
  [view endEditing];
  if (collapsed) {
    NSResponder* responder = view.window.firstResponder;
    if ([responder isKindOfClass:[NSView class]] &&
        [(NSView*)responder isDescendantOf:view] && view.restorePageFocus) {
      view.restorePageFocus();
    }
  }
  objc_->room.target = collapsed ? 0 : 1;
  objc_->shown.target = collapsed ? 0 : 1;
  Tick();
}

void SteadSidebarHost::SetPeeking(bool peeking) {
  // The command bar holds the window still.
  if (!active_ || !collapsed_ || peeking == peeking_ || (peeking && panel_open_)) {
    return;
  }
  peeking_ = peeking;
  objc_->shown.target = peeking ? 1 : 0;
  if (peeking) {
    [NSHapticFeedbackManager.defaultPerformer
        performFeedbackPattern:NSHapticFeedbackPatternAlignment
               performanceTime:NSHapticFeedbackPerformanceTimeNow];
  }
  Tick();
}

void SteadSidebarHost::Tick() {
  if (!objc_ || !objc_->container) {
    return;
  }
  const CFTimeInterval now = CACurrentMediaTime();
  const bool starting = !objc_->ticker;
  const bool reduce_motion =
      NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  NSView* superview = objc_->container.superview;
  NSView* source = superview ?: objc_->container;
  const double max_fps = static_cast<double>(
      std::max<NSInteger>(60, source.window.screen.maximumFramesPerSecond));
  const double dt =
      starting ? (reduce_motion ? 0 : 1.0 / max_fps)
               : std::min(now - objc_->last_tick, 1.0 / 30);
  objc_->last_tick = now;
  if (reduce_motion) {
    objc_->room.value = objc_->room.target;
    objc_->shown.value = objc_->shown.target;
  }
  bool moving = objc_->room.Step(dt);
  moving |= objc_->shown.Step(dt);

  if (!objc_->clock) {
    // Not mounted yet: nothing to animate.
    objc_->room.value = objc_->room.target;
    objc_->shown.value = objc_->shown.target;
    moving = false;
  }
  if (starting && moving) {
    // Over the page while it comes out.
    BringToFront();
    if (@available(macOS 14.0, *)) {
      CADisplayLink* link =
          [source displayLinkWithTarget:objc_->clock selector:@selector(fire:)];
      const float preferred = static_cast<float>(max_fps);
      link.preferredFrameRateRange =
          CAFrameRateRangeMake(preferred, preferred, preferred);
      [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
      objc_->ticker = link;
    } else {
      NSTimer* timer = [NSTimer timerWithTimeInterval:1.0 / max_fps
                                               target:objc_->clock
                                             selector:@selector(fire:)
                                             userInfo:nil
                                              repeats:YES];
      [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
      objc_->ticker = timer;
    }
  } else if (!moving && objc_->ticker) {
    [objc_->ticker invalidate];
    objc_->ticker = nil;
  }

  // The page's room, whole points; it lays out with the sidebar in one pass.
  const double room = objc_->room.value;
  const int reserved = static_cast<int>(
      std::lround(width_ * room + kAwayGap * (1 - room)));
  if (reserved != reserved_) {
    reserved_ = reserved;
    browser_view_->InvalidateLayout();
    if (views::Widget* widget = browser_view_->GetWidget()) {
      widget->LayoutRootViewIfNecessary();
    }
  }
  Place();
}

bool SteadSidebarHost::HandleShortcut(NSEvent* event) {
  if (!active_ || !objc_->container ||
      event.window != objc_->container.window) {
    return false;
  }
  const NSEventModifierFlags flags =
      event.modifierFlags &
      (NSEventModifierFlagCommand | NSEventModifierFlagShift |
       NSEventModifierFlagOption | NSEventModifierFlagControl);
  NSString* key = event.charactersIgnoringModifiers.lowercaseString;
  if (flags == NSEventModifierFlagCommand && [key isEqualToString:@"s"]) {
    // Held down, it toggles once.
    if (!event.ARepeat) {
      SetCollapsed(!collapsed_);
    }
    return true;
  }
  // Control-1 to 9 turn to the window's first to ninth space, as in Arc.
  if (flags == NSEventModifierFlagControl && key.length == 1 &&
      [key characterAtIndex:0] >= '1' && [key characterAtIndex:0] <= '9') {
    const size_t number = [key characterAtIndex:0] - '1';
    const std::vector<SpaceInfo> spaces =
        browser_->GetProfile()->IsRegularProfile()
            ? ListedSpaces()
            : SpacesFor(browser_->GetProfile());
    if (!event.ARepeat && number < spaces.size() &&
        spaces[number].id != space_) {
      TurnTo(spaces[number], /*new_tab=*/false, /*tab_id=*/0);
    }
    return true;
  }
  // A new tab starts as the command bar; what it opens is the tab.
  if (flags == NSEventModifierFlagCommand && [key isEqualToString:@"t"]) {
    if (!event.ARepeat) {
      OpenCommandBar(/*new_tab=*/true);
    }
    return true;
  }
  // Dispatch common browser shortcuts directly without walking NSMenu.
  if (flags == NSEventModifierFlagCommand && [key isEqualToString:@"l"]) {
    if (!event.ARepeat) {
      OpenCommandBar(/*new_tab=*/false);
    }
    return true;
  }
  if (flags == NSEventModifierFlagCommand && key.length == 1 &&
      [key characterAtIndex:0] >= '1' && [key characterAtIndex:0] <= '9') {
    if (!event.ARepeat) {
      const unichar ch = [key characterAtIndex:0];
      const int command = (ch == '9') ? IDC_SELECT_LAST_TAB
                                      : (IDC_SELECT_TAB_0 + (ch - '1'));
      chrome::ExecuteCommand(browser_, command);
    }
    return true;
  }
  if (flags == NSEventModifierFlagCommand && [key isEqualToString:@","]) {
    if (!event.ARepeat) {
      ShowSteadSettings(browser_);
    }
    return true;
  }
  if (flags == NSEventModifierFlagCommand && [key isEqualToString:@"n"]) {
    if (!event.ARepeat) {
      chrome::ExecuteCommand(browser_, IDC_NEW_WINDOW);
    }
    return true;
  }
  if (flags == (NSEventModifierFlagCommand | NSEventModifierFlagShift) &&
      [key isEqualToString:@"c"]) {
    if (!event.ARepeat) {
      chrome::ExecuteCommand(browser_, IDC_COPY_URL);
    }
    return true;
  }
  return false;
}

void SteadSidebarHost::FocusAddress(const std::u16string& text) {
  OpenCommandBar(/*new_tab=*/false, text);
}

void SteadSidebarHost::OpenCommandBar(bool new_tab, const std::u16string& text) {
  if (!active_ || !shell_id_ || !objc_ || !objc_->container) {
    return;
  }
  content::WebContents* const contents =
      browser_->GetTabStripModel()->GetActiveWebContents();
  const GURL url = contents && !new_tab ? contents->GetVisibleURL() : GURL();
  // The page's address to edit, selected; on a search engine's results, the
  // query; on a blank page or for a new tab, nothing.
  std::u16string field;
  std::u16string engine;
  std::u16string terms;
  if (SearchTerms(url, &engine, &terms)) {
    field = terms;
  } else if (url.is_valid() && !url.IsAboutBlank() &&
             !(url.SchemeIs("chrome") && url.host() == "newtab") &&
             // A new split's pane, until a tab or an address fills it.
             url.spec() != chrome::kChromeUISplitViewNewTabPageURL) {
    field = text.empty() ? SteadDisplayURL(base::UTF8ToUTF16(url.spec())) : text;
  }
  if (!omnibox_) {
    omnibox_ = std::make_unique<SteadOmnibox>(
        CurrentProfile(),
        base::BindRepeating(&SteadSidebarHost::OnOmniboxChanged,
                            weak_factory_.GetWeakPtr()));
  }
  new_tab_bar_ = new_tab;
  // The shell's surface spans the window for the bar to float over it.
  panel_open_ = true;
  Place();
  BringToFront();
  SteadSidebarContainerView* container = objc_->container;
  NSString* const initial = base::SysUTF16ToNSString(field);
  if (container.editor) {
    // Open already (a new tab from the address, say): start over.
    [container setFieldText:initial completion:initial.length];
  }
  [container editAddress:initial];
  suppress_omnibox_sync_ = true;
  omnibox_->Begin(url,
                  contents && !new_tab ? contents->GetTitle() : std::u16string(),
                  field);
  suppress_omnibox_sync_ = false;
  SyncNow();
  // A new split's pane: the space's other tabs, the last used first, to put
  // beside the page, until something is typed for an address.
  TabStripModel* const model = browser_->GetTabStripModel();
  if (!new_tab && omnibox_->editing() && IsSplitPicker(model->GetActiveTab())) {
    std::vector<std::pair<base::TimeTicks, SteadOmnibox::TabRow>> found;
    for (const int i : ShownTabs()) {
      tabs::TabInterface* const tab = model->GetTabAtIndex(i);
      content::WebContents* const page = tab ? tab->GetContents() : nullptr;
      // Not a pinned tile, which every space shows, or one in a split already.
      if (!page || tab->IsSplit() || tab->IsPinned()) {
        continue;
      }
      SteadOmnibox::TabRow row;
      row.id = TabId(tab);
      row.title = page->GetTitle();
      row.url = page->GetVisibleURL();
      found.emplace_back(page->GetLastActiveTimeTicks(), std::move(row));
    }
    std::ranges::stable_sort(found, std::ranges::greater(),
                             [](const auto& entry) { return entry.first; });
    std::vector<SteadOmnibox::TabRow> rows;
    rows.reserve(found.size());
    for (auto& entry : found) {
      rows.push_back(std::move(entry.second));
    }
    omnibox_->BeginTabs(std::move(rows), /*until_typed=*/true);
  }
}

void SteadSidebarHost::MoveSplit(int index, int to) {
  // A split moves as one, its two tabs side by side, as Chrome's tab strip
  // moves it. `to` counts the strip without the dragged tab: the tab it was
  // dropped before, or the end.
  TabStripModel* const model = browser_->GetTabStripModel();
  const split_tabs::SplitTabId split = *model->GetTabAtIndex(index)->GetSplit();
  tabs::TabInterface* next = nullptr;
  std::vector<tabs::TabInterface*> rest;
  for (int i = 0, without = 0; i < model->count(); ++i) {
    tabs::TabInterface* const tab = model->GetTabAtIndex(i);
    // Chrome's groups keep their own contiguity, which this doesn't check.
    if (tab->GetGroup()) {
      return;
    }
    if (i == index) {
      continue;
    }
    if (without++ == to) {
      next = tab;
    }
    if (tab->GetSplit() != split) {
      rest.push_back(tab);
    }
  }
  if (next && next->GetSplit() == split) {
    return;  // Dropped beside itself.
  }
  int dest = static_cast<int>(rest.size());
  if (next) {
    dest = static_cast<int>(std::ranges::find(rest, next) - rest.begin());
  }
  // Not between another split's two tabs: after them instead.
  if (dest > 0 && dest < static_cast<int>(rest.size()) &&
      rest[dest]->GetSplit() &&
      rest[dest - 1]->GetSplit() == rest[dest]->GetSplit()) {
    ++dest;
  }
  model->MoveSplitTo(split, dest, model->IsTabPinned(index), std::nullopt);
}

void SteadSidebarHost::ShowExtensionsMenu(const std::string& rect) {
  BrowserView* const view = views::AsViewClass<BrowserView>(browser_view_.get());
  ExtensionsToolbarButton* const button =
      view && view->toolbar() ? view->toolbar()->GetExtensionsButton()
                              : nullptr;
  SteadSidebarContainerView* const container = objc_ ? objc_->container : nil;
  NSWindow* const window = container.window;
  const std::vector<std::string_view> parts = base::SplitStringPiece(
      rect, ",", base::TRIM_WHITESPACE, base::SPLIT_WANT_ALL);
  double r[4];
  if (!button || !window || parts.size() != 4 ||
      !base::StringToDouble(parts[0], &r[0]) ||
      !base::StringToDouble(parts[1], &r[1]) ||
      !base::StringToDouble(parts[2], &r[2]) ||
      !base::StringToDouble(parts[3], &r[3])) {
    return;
  }
  // The shell draws from the container's top-left; the anchor is kept from
  // the window's, so the menu follows the window as it moves.
  const NSRect local = NSMakeRect(
      r[0], NSHeight(container.bounds) - r[1] - r[3], r[2], r[3]);
  const NSRect in_window = [container convertRect:local toView:nil];
  button->SetSteadAnchor(gfx::ToEnclosingRect(gfx::RectF(
      NSMinX(in_window), NSHeight(window.frame) - NSMaxY(in_window),
      NSWidth(in_window), NSHeight(in_window))));
  button->ToggleExtensionsMenu();
  extensions_menu_observation_.Reset();
  if (views::Widget* const menu = button->GetSteadMenuWidget()) {
    extensions_menu_observation_.Observe(menu);
  }
  ScheduleSync();
}

void SteadSidebarHost::OnWidgetDestroying(views::Widget* widget) {
  extensions_menu_observation_.Reset();
  ScheduleSync();
}

void SteadSidebarHost::OnOmniboxChanged() {
  SteadSidebarContainerView* container = objc_ ? objc_->container : nil;
  if (omnibox_ && omnibox_->editing() && container.field) {
    // The pointer highlights without changing what is typed.
    if (!omnibox_->pointed()) {
      size_t completion = 0;
      const std::u16string text = omnibox_->FieldText(&completion);
      [container setFieldText:base::SysUTF16ToNSString(text)
                   completion:completion];
    }
    const TemplateURL* site = omnibox_->Site();
    [container setPlaceholder:site ? base::SysUTF16ToNSString(
                                         u"Search " + site->short_name())
                              : omnibox_->tabs_until_typed()
                                  ? @"Choose a Tab or Enter URL"
                              : omnibox_->searching_tabs()
                                  ? @"Search Tabs"
                              : browser_->GetProfile()->IsOffTheRecord()
                                  ? @"Search privately or enter URL"
                                  : @"Search or enter URL"];
  }
  if (!suppress_omnibox_sync_) {
    SyncNow();
  }
}

void SteadSidebarHost::OnEditingEnded() {
  if (omnibox_) {
    omnibox_->End();
  }
  // Without suggestions shown there is nothing to wait for.
  if (objc_ && NSIsEmptyRect(objc_->container.panelRect)) {
    panel_open_ = false;
    Place();
  }
}

bool SteadSidebarHost::OpenSuggestion(int index) {
  if (const SteadOmnibox::TabRow* row =
          omnibox_ ? omnibox_->TabAt(index) : nullptr) {
    const uint64_t id = row->id;
    [objc_->container endEditing];
    TabStripModel* const model = browser_->GetTabStripModel();
    const int found = ResolveTab(id, /*allow_active=*/true);
    if (found == TabStripModel::kNoTab) {
      return true;
    }
    // Into a new split's pane, beside the page there.
    if (tabs::TabInterface* const active = model->GetActiveTab();
        IsSplitPicker(active)) {
      model->UpdateTabInSplit(active->GetHandle(),
                              model->GetTabAtIndex(found)->GetHandle(),
                              TabStripModel::SplitUpdateType::kReplace);
      return true;
    }
    // In another space, the sidebar turns to it.
    model->ActivateTabAt(
        found, TabStripUserGestureDetails(
                   TabStripUserGestureDetails::GestureType::kOther));
    if (content::WebContents* const contents = model->GetWebContentsAt(found)) {
      contents->Focus();
    }
    return true;
  }
  if (const SteadSettingsMatch* setting =
          omnibox_ ? omnibox_->SettingAt(index) : nullptr) {
    const std::string target = "open:" + setting->id;
    [objc_->container endEditing];
    ShowSteadSettings(browser_, target);
    return true;
  }
  const AutocompleteMatch* match = omnibox_ ? omnibox_->MatchAt(index) : nullptr;
  if (!match || !match->destination_url.is_valid()) {
    return false;
  }
  const GURL url = match->destination_url;
  const ui::PageTransition transition = match->transition;
  const bool open_tab =
      match->has_tab_match.value_or(false) ||
      match->type == omnibox::AutocompleteMatchType::kOpenTab;
  return Open(url, transition, open_tab);
}

bool SteadSidebarHost::Open(const GURL& url,
                            ui::PageTransition transition,
                            bool switch_to_tab) {
  const bool new_tab = new_tab_bar_;
  [objc_->container endEditing];

  TabStripModel* const model = browser_->GetTabStripModel();
  if (switch_to_tab) {
    // Into a new split's pane, beside the page there.
    if (tabs::TabInterface* const active = model->GetActiveTab();
        IsSplitPicker(active)) {
      const int into = SplitCandidate(model, ShownTabs(), url);
      if (into != TabStripModel::kNoTab) {
        model->UpdateTabInSplit(active->GetHandle(),
                                model->GetTabAtIndex(into)->GetHandle(),
                                TabStripModel::SplitUpdateType::kReplace);
        return true;
      }
    }
    for (int i = 0; i < model->count(); ++i) {
      content::WebContents* const contents = model->GetWebContentsAt(i);
      if (contents && contents->GetBrowserContext() == CurrentProfile() &&
          (contents->GetLastCommittedURL() == url ||
                       contents->GetVisibleURL() == url)) {
        model->ActivateTabAt(
            i, TabStripUserGestureDetails(
                   TabStripUserGestureDetails::GestureType::kOther));
        contents->Focus();
        return true;
      }
    }
  }
  if (new_tab) {
    content::WebContents* const opened = browser_->OpenURL(
        content::OpenURLParams(url, content::Referrer(),
                               WindowOpenDisposition::kNewForegroundTab,
                               transition, /*is_renderer_initiated=*/false),
        /*navigation_handle_callback=*/{});
    if (opened) {
      opened->Focus();
    }
    return true;
  }
  content::WebContents* const contents = model->GetActiveWebContents();
  if (!contents) {
    return true;
  }
  contents->OpenURL(
      content::OpenURLParams(url, content::Referrer(),
                             WindowOpenDisposition::kCurrentTab, transition,
                             /*is_renderer_initiated=*/false),
      /*navigation_handle_callback=*/{});
  contents->Focus();
  return true;
}

uint64_t SteadSidebarHost::SuggestionIcon(const GURL& url) {
  if (!api_ || !api_->favicon || !url.is_valid()) {
    return 0;
  }
  if (auto it = objc_->icon_ids.find(url); it != objc_->icon_ids.end()) {
    return objc_->icons_loaded.contains(it->second) ? it->second : 0;
  }
  // Enough for any session's suggestions; past it, glyphs.
  if (objc_->icon_ids.size() >= 512) {
    return 0;
  }
  favicon::FaviconService* const service = FaviconServiceFactory::GetForProfile(
      CurrentProfile(), ServiceAccessType::EXPLICIT_ACCESS);
  if (!service) {
    return 0;
  }
  const uint64_t id = objc_->next_icon++;
  objc_->icon_ids[url] = id;
  service->GetFaviconImageForPageURL(
      url,
      base::BindOnce(
          [](base::WeakPtr<SteadSidebarHost> host, uint64_t id,
             const favicon_base::FaviconImageResult& result) {
            if (!host || !host->shell_id_ || !host->api_ ||
                result.image.IsEmpty()) {
              return;
            }
            SendIcon(host->api_->favicon, host->shell_id_, id, result.image);
            host->objc_->icons_loaded.insert(id);
            host->last_json_.clear();
            host->ScheduleSync();
          },
          weak_factory_.GetWeakPtr(), id),
      &objc_->icon_tracker);
  return 0;
}

bool SteadSidebarHost::SearchTerms(const GURL& url,
                                   std::u16string* engine,
                                   std::u16string* terms) const {
  if (!url.SchemeIsHTTPOrHTTPS()) {
    return false;
  }
  TemplateURLService* const service =
      TemplateURLServiceFactory::GetForProfile(CurrentProfile());
  if (!service || !service->loaded()) {
    if (service) {
      service->Load();
    }
    return false;
  }
  const TemplateURL* const template_url =
      service->GetTemplateURLForHost(std::string(url.host()));
  if (!template_url ||
      !template_url->ExtractSearchTermsFromURL(
          url, service->search_terms_data(), terms) ||
      terms->empty()) {
    return false;
  }
  *engine = template_url->short_name();
  return true;
}

void SteadSidebarHost::BringToFront() {
  NSView* superview = objc_ ? objc_->container.superview : nil;
  if (!superview) {
    return;
  }
  NSArray* front = @[ objc_->container, objc_->corners ?: objc_->container,
                      objc_->edge ?: objc_->container ];
  [superview sortSubviewsUsingFunction:FrontLast context:(__bridge void*)front];
}

void SteadSidebarHost::Shutdown() {
  if (shut_down_) {
    return;
  }
  TearDown(/*relayout=*/false);
  shut_down_ = true;
}

void SteadSidebarHost::Fail(const char* reason) {
  LOG(ERROR) << "Stead shell: " << reason
             << "; restoring the standard window layout";
  TearDown(/*relayout=*/true);
}

void SteadSidebarHost::TearDown(bool relayout) {
  std::erase(Hosts(), this);
  // Drops queued actions, a pending sync and a pending library reply.
  weak_factory_.InvalidateWeakPtrs();
  sync_scheduled_ = false;
  active_ = false;

  if (observing_) {
    browser_->GetTabStripModel()->RemoveObserver(this);
    observing_ = false;
  }

  if (objc_ && objc_->key_monitor) {
    [NSEvent removeMonitor:objc_->key_monitor];
    objc_->key_monitor = nil;
  }
  if (objc_ && objc_->mouse_monitor) {
    [NSEvent removeMonitor:objc_->mouse_monitor];
    objc_->mouse_monitor = nil;
  }
  omnibox_.reset();
  if (objc_) {
    [objc_->ticker invalidate];
    objc_->ticker = nil;
    objc_->clock = nil;
    [objc_->edge removeFromSuperview];
    objc_->edge = nil;
    [objc_->corners removeFromSuperview];
    objc_->corners = nil;
    // Traffic lights back where they belong.
    if (objc_->lights && objc_->container.window) {
      NSWindow* window = objc_->container.window;
      const NSWindowButton kinds[] = {NSWindowCloseButton,
                                      NSWindowMiniaturizeButton,
                                      NSWindowZoomButton};
      for (size_t i = 0; i < 3; ++i) {
        NSButton* button = [window standardWindowButton:kinds[i]];
        [button setFrameOrigin:(*objc_->lights)[i]];
        button.hidden = NO;
      }
      objc_->lights.reset();
    }
  }
  [objc_->container endEditing];
  // Unmount while the NSView is still in the window, then free the ctx.
  if (shell_id_ && api_) {
    const uint64_t shell_id = shell_id_;
    shell_id_ = 0;
    api_->unmount(shell_id);
  }
  sink_.reset();

  if (native_host_) {
    views::NativeViewHost* host = native_host_;
    native_host_ = nullptr;
    host->Detach();
    if (host->parent() == browser_view_) {
      auto removed = browser_view_->RemoveChildViewT(host);
    }
  }
  if (objc_ && objc_->container) {
    [objc_->container removeFromSuperview];
    objc_->container = nil;
  }

  if (relayout && browser_view_) {
    browser_view_->InvalidateLayout();
  }
}

void SteadSidebarHost::OnSplitTabChanged(const SplitTabChange& change) {
  if (change.type != SplitTabChange::Type::kRemoved) {
    return;
  }
  const SplitTabChange::RemovedChange* const removed =
      change.GetRemovedChange();
  if (!removed || removed->reason() !=
                      SplitTabChange::SplitTabRemoveReason::kSplitTabRemoved) {
    return;
  }
  // A split's pane still empty, left on its own when its page closes or the
  // split comes apart, has nothing to show: it closes too, rather than
  // turning into Chromium's new tab page.
  for (const auto& [tab, index] : removed->tabs()) {
    content::WebContents* const page = tab ? tab->GetContents() : nullptr;
    if (!page || page->GetController().GetEntryCount() > 1 ||
        page->GetVisibleURL().spec() !=
            chrome::kChromeUISplitViewNewTabPageURL) {
      continue;
    }
    // Not while the tab strip is still telling its observers.
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<SteadSidebarHost> host,
                          base::WeakPtr<content::WebContents> page) {
                         if (!host || !page) {
                           return;
                         }
                         TabStripModel* const model =
                             host->browser_->GetTabStripModel();
                         if (!model || model->closing_all()) {
                           return;
                         }
                         const int at = model->GetIndexOfWebContents(page.get());
                         if (model->ContainsIndex(at) &&
                             !model->GetTabAtIndex(at)->IsSplit()) {
                           model->CloseWebContentsAt(at,
                                                     TabCloseTypes::CLOSE_NONE);
                         }
                       },
                       weak_factory_.GetWeakPtr(), page->GetWeakPtr()));
  }
}

void SteadSidebarHost::OnTabStripModelChanged(
    TabStripModel* tab_strip_model,
    const TabStripModelChange& change,
    const TabStripSelectionChange& selection) {
  if (change.type() == TabStripModelChange::kInserted) {
    for (const auto& inserted : change.GetInsert()->contents) {
      stead::SteadWebStore::CreateForWebContents(inserted.contents);
      if (IsEmptyTab(inserted.contents)) {
        inserted.contents->SetPageBaseBackgroundColor(kEmptyPageColor);
      } else if (SpaceOf(inserted.contents).empty()) {
        PlaceInSpace(inserted.contents);
      }
      if (IsFreshNewTabPage(inserted.contents)) {
        ReplaceNewTabPage(inserted.contents,
                          selection.old_tab
                              ? selection.old_tab->GetContents()
                              : nullptr);
      }
    }
  } else if (change.type() == TabStripModelChange::kReplaced) {
    const auto* replaced = change.GetReplace();
    PlaceInSpace(replaced->new_contents, SpaceOf(replaced->old_contents));
  }
  // A close may temporarily activate an unrelated tab. Settle it in the
  // current space before following Chromium's selection again.
  if (selection.active_tab_changed() && selection.new_tab &&
      change.type() != TabStripModelChange::kRemoved) {
    FollowTab(selection.new_tab->GetContents());
  }
  // Each space's tab used last, for turning back to it by its number.
  if (selection.active_tab_changed() && selection.new_tab) {
    content::WebContents* const shown = selection.new_tab->GetContents();
    const int at = tab_strip_model->GetIndexOfWebContents(shown);
    if (shown && !IsEmptyTab(shown) && tab_strip_model->ContainsIndex(at) &&
        !tab_strip_model->IsTabPinned(at) && !SpaceOf(shown).empty()) {
      last_tabs_[SpaceOf(shown)] = TabId(selection.new_tab);
    }
  }
  if (change.type() == TabStripModelChange::kRemoved ||
      (selection.active_tab_changed() && selection.new_tab &&
       IsEmptyTab(selection.new_tab->GetContents()))) {
    ScheduleSettle();
  }
  if (selection.active_tab_changed()) {
    focus_after_layout_ = false;
    [objc_->container endEditing];
    // Chromium may set the initial responder during insertion, before this
    // observer runs. Focus the new tab once its own focus transfer is done.
    // A new split's empty pane, turned back to, opens the bar again.
    if ((change.type() == TabStripModelChange::kInserted ||
         IsSplitPicker(selection.new_tab)) &&
        selection.new_tab) {
      base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(
                         [](base::WeakPtr<SteadSidebarHost> host, uint64_t id) {
                           if (!host || !host->shell_id_) {
                             return;
                           }
                           auto* strip = host->browser_->GetTabStripModel();
                           if (strip && strip->GetActiveTab() &&
                               TabId(strip->GetActiveTab()) == id &&
                               strip->GetActiveWebContents()
                                   ->FocusLocationBarByDefault()) {
                             chrome::FocusLocationBar(host->browser_);
                           }
                         },
                         weak_factory_.GetWeakPtr(), TabId(selection.new_tab)));
    }
  }
  if (selection.active_tab_changed() ||
      change.type() == TabStripModelChange::kRemoved) {
    ScheduleIdleMemoryTrim(base::Seconds(5));
  }
  ScheduleSync();
}

void SteadSidebarHost::OnTabChangedAt(tabs::TabInterface* tab,
                                      TabChangeType change_type) {
  // Title, URL, loading state and navigation history all arrive here via
  // Browser::NavigationStateChanged / LoadingStateChanged.
  if (tab && tab->GetContents() && !tab->GetContents()->IsLoading()) {
    ScheduleIdleMemoryTrim(base::Seconds(5));
  }
  ScheduleSync();
}

void SteadSidebarHost::OnTabPinnedStateChanged(tabs::TabInterface* tab,
                                               int index) {
  // Unpinned, a tab lands in the space it is dropped into: the one shown.
  TabStripModel* const model = browser_->GetTabStripModel();
  if (tab && model && model->ContainsIndex(index) &&
      !model->IsTabPinned(index)) {
    PlaceInSpace(tab->GetContents());
  }
  ScheduleSync();
}

void SteadSidebarHost::OnTabBlockedStateChanged(tabs::TabInterface* tab) {
  ScheduleSync();
}

void SteadSidebarHost::OnTabStripModelDestroyed(
    TabStripModel* tab_strip_model) {
  observing_ = false;
  Shutdown();
}

void SteadSidebarHost::ScheduleSync() {
  if (!shell_id_ || sync_scheduled_) {
    return;
  }
  // Coalesce: any number of notifications in one task become one snapshot.
  sync_scheduled_ = true;
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&SteadSidebarHost::SyncNow, weak_factory_.GetWeakPtr()));
}

void SteadSidebarHost::SyncNow() {
  sync_scheduled_ = false;
  if (!shell_id_ || !api_) {
    return;
  }
  bool icons_changed = false;
  std::string json = SnapshotToJson(BuildSnapshot(&icons_changed));
  if (!icons_changed && json == last_json_) {
    return;
  }
  last_json_ = std::move(json);
  api_->sync(shell_id_, last_json_.c_str());
}

void SteadSidebarHost::NewSpace(double x, double y) {
  if (!browser_->GetProfile()->IsRegularProfile() || !objc_ || !objc_->container) {
    return;
  }
  ProfileManager* const manager = g_browser_process->profile_manager();
  if (!manager) {
    return;
  }
  // Every space whose data still exists, to share; the one shown first in
  // line.
  const std::vector<SpaceInfo> spaces = ListedSpaces();
  NSMutableArray<NSString*>* names = [NSMutableArray array];
  NSMutableArray<NSString*>* colors = [NSMutableArray array];
  NSInteger selected = 0;
  for (const SpaceInfo& space : spaces) {
    if (space.id == space_) {
      selected = static_cast<NSInteger>(names.count);
    }
    [names addObject:base::SysUTF8ToNSString(space.name)];
    [colors addObject:base::SysUTF8ToNSString(space.color)];
  }
  // The first color no space has yet; gray once all are taken.
  std::string color;
  for (const char* candidate : kSpaceColors) {
    if (color.empty() && std::string_view(candidate) != kSpaceColors[0] &&
        std::ranges::none_of(spaces, [&](const SpaceInfo& space) {
          return space.color == candidate;
        })) {
      color = candidate;
    }
  }
  SteadSpaceForm* form = [[SteadSpaceForm alloc]
      initWithTitle:@"New Space"
               name:@""
        placeholder:base::SysUTF8ToNSString(NextSpaceName())
              color:base::SysUTF8ToNSString(color)
             spaces:names
        spaceColors:colors
           selected:selected
            confirm:@"Create Space"];
  auto weak = weak_factory_.GetWeakPtr();
  const base::FilePath user_data = manager->user_data_dir();
  form.done = ^(NSString* name, NSString* picked, NSInteger share) {
    if (!weak) {
      return;
    }
    const std::string path =
        share >= 0 && static_cast<size_t>(share) < spaces.size()
            ? user_data.AppendASCII(spaces[static_cast<size_t>(share)].profile)
                  .AsUTF8Unsafe()
            : std::string();
    weak->CreateSpace(base::SysNSStringToUTF8(name),
                      base::SysNSStringToUTF8(picked), path);
  };
  [objc_->popover close];
  NSPopover* popover = [[NSPopover alloc] init];
  popover.behavior = NSPopoverBehaviorSemitransient;
  popover.contentViewController = form;
  form.popover = popover;
  objc_->popover = popover;
  [popover showRelativeToRect:Anchor(objc_->container, x, y)
                       ofView:objc_->container
                preferredEdge:NSRectEdgeMaxY];
}

void SteadSidebarHost::CreateSpace(const std::string& name,
                                   const std::string& color,
                                   const std::string& share) {
  SpaceInfo space{
      .id = NewSpaceId(),
      .name = std::string(base::TrimWhitespaceASCII(name, base::TRIM_ALL)),
      .color = IsSpaceColor(color) ? color : std::string()};
  if (space.name.empty()) {
    space.name = NextSpaceName();
  }
  if (share.empty()) {
    ProfileManager::CreateMultiProfileAsync(
        base::UTF8ToUTF16(space.name), profiles::GetPlaceholderAvatarIndex(),
        /*is_hidden=*/false,
        base::BindOnce(
            [](base::WeakPtr<SteadSidebarHost> host, SpaceInfo space,
               Profile* created) {
              if (!created) {
                return;
              }
              space.profile = ProfileKey(created);
              const std::string id = ClaimFirstSpace(space);
              if (id.empty()) {
                return;
              }
              if (host) {
                host->Present(created, id, /*new_tab=*/true, 0);
              }
            },
            weak_factory_.GetWeakPtr(), space));
    return;
  }
  const base::FilePath path = base::FilePath::FromUTF8Unsafe(share);
  space.profile = path.BaseName().AsUTF8Unsafe();
  if (!AddSpace(space)) {
    return;
  }
  TurnTo(space, /*new_tab=*/true);
}

void SteadSidebarHost::SpaceMenu(const std::string& id, double x, double y) {
  if (!objc_ || !objc_->container) {
    return;
  }
  const std::vector<SpaceInfo> spaces = ListedSpaces();
  auto it = std::ranges::find(spaces, id, &SpaceInfo::id);
  if (it == spaces.end()) {
    return;
  }
  const size_t index = static_cast<size_t>(it - spaces.begin());
  auto weak = weak_factory_.GetWeakPtr();
  const std::string space = id;
  // Each runs once the menu has closed.
  const auto later = [weak](base::OnceCallback<void(SteadSidebarHost*)> run) {
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<SteadSidebarHost> host,
                          base::OnceCallback<void(SteadSidebarHost*)> run) {
                         if (host) {
                           std::move(run).Run(host.get());
                         }
                       },
                       weak, std::move(run)));
  };
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@""];
  menu.autoenablesItems = NO;
  [menu addItem:[[SteadBlockItem alloc]
                    initWithTitle:@"Edit…"
                              run:^{
                                later(base::BindOnce(
                                    [](std::string space, double x, double y,
                                       SteadSidebarHost* host) {
                                      host->EditSpace(space, x, y);
                                    },
                                    space, x, y));
                              }]];
  [menu addItem:NSMenuItem.separatorItem];
  for (const auto& [title, delta, enabled] :
       {std::tuple{@"Move Left", -1, index > 0},
        std::tuple{@"Move Right", 1, index + 1 < spaces.size()}}) {
    const int by = delta;
    SteadBlockItem* item = [[SteadBlockItem alloc]
        initWithTitle:title
                  run:^{
                    later(base::BindOnce(
                        [](std::string space, int by, SteadSidebarHost* host) {
                          host->MoveSpaceBy(space, by);
                        },
                        space, by));
                  }];
    item.enabled = enabled;
    [menu addItem:item];
  }
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItem:[[SteadBlockItem alloc]
                    initWithTitle:@"Space Settings…"
                              run:^{
                                later(base::BindOnce(
                                    [](std::string space,
                                       SteadSidebarHost* host) {
                                      ShowSteadSettings(
                                          host->CurrentProfile(),
                                          "profile/" + space);
                                    },
                                    space));
                              }]];
  [menu addItem:NSMenuItem.separatorItem];
  SteadBlockItem* remove = [[SteadBlockItem alloc]
      initWithTitle:@"Delete Space…"
                run:^{
                  later(base::BindOnce(
                      [](std::string space, SteadSidebarHost* host) {
                        host->DeleteSpace(space);
                      },
                      space));
                }];
  // The last space on its data goes with the data, unless it is the last
  // data there is.
  const auto path = g_browser_process->profile_manager()->user_data_dir()
                        .AppendASCII(it->profile);
  remove.enabled = spaces.size() > 1 &&
      (!OwnsWindow(path) ||
       std::ranges::count(spaces, it->profile, &SpaceInfo::profile) > 1);
  [menu addItem:remove];
  [menu popUpMenuPositioningItem:nil
                      atLocation:Anchor(objc_->container, x, y).origin
                          inView:objc_->container];
}

void SteadSidebarHost::TabMenu(uint64_t tab_id, double x, double y) {
  TabStripModel* const model = browser_->GetTabStripModel();
  const int index = ResolveTab(tab_id, /*allow_active=*/false);
  if (!objc_ || !objc_->container || !model || !model->ContainsIndex(index)) {
    return;
  }
  content::WebContents* const contents = model->GetWebContentsAt(index);
  const bool pinned = model->IsTabPinned(index);
  const std::string space = SpaceOf(contents);
  auto weak = weak_factory_.GetWeakPtr();
  // Each runs once the menu has closed, on the tab wherever it is by then.
  const auto action = [weak, tab_id](std::string name, std::string value) {
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&SteadSidebarHost::HandleAction, weak,
                                  std::move(name), tab_id, std::move(value)));
  };
  const auto command = [weak, tab_id](TabCommand which) {
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&SteadSidebarHost::RunTabCommand, weak,
                                  tab_id, which));
  };
  const auto item = [](NSString* title, void (^run)(void)) {
    return [[SteadBlockItem alloc] initWithTitle:title run:run];
  };
  // The other tabs of this space the close items would take.
  int others = 0;
  int below = 0;
  for (int i = 0; i < model->count(); ++i) {
    if (i != index && !model->IsTabPinned(i) &&
        SpaceOf(model->GetWebContentsAt(i)) == space) {
      ++others;
      below += i > index;
    }
  }

  NSMenu* menu = [[NSMenu alloc] initWithTitle:@""];
  menu.autoenablesItems = NO;
  [menu addItem:item(@"Reload", ^{ command(TabCommand::kReload); })];
  [menu addItem:item(@"Duplicate", ^{ command(TabCommand::kDuplicate); })];
  // A split's tab can't pin; its pair can swap sides or come apart.
  if (model->GetTabAtIndex(index)->IsSplit()) {
    [menu addItem:item(@"Swap Views", ^{ command(TabCommand::kSwapSplit); })];
    [menu addItem:item(@"Separate Views", ^{
            command(TabCommand::kSeparateSplit);
          })];
  } else {
    [menu addItem:item(pinned ? @"Unpin Tab" : @"Pin Tab", ^{
            action("pin", pinned ? "0" : "1");
          })];
    // Beside the page shown, or, for that page, beside a new pane to fill.
    // Pinned tiles stay out of splits, which would take them from every
    // space but one.
    const int active = model->active_index();
    if (!pinned && model->ContainsIndex(active) &&
        !model->IsTabPinned(active) &&
        !model->GetTabAtIndex(active)->IsSplit()) {
      [menu addItem:item(@"Open in Split View", ^{
              command(TabCommand::kOpenInSplit);
            })];
    }
  }
  const bool muted = contents->IsAudioMuted();
  [menu addItem:item(muted ? @"Unmute Tab" : @"Mute Tab", ^{
          action("mute", muted ? "0" : "1");
        })];
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItem:item(@"Copy Link", ^{ command(TabCommand::kCopyLink); })];
  // Another space of the same data takes it; pinned tabs show in them all.
  if (!pinned) {
    const std::vector<SpaceInfo> spaces = SpacesFor(
        Profile::FromBrowserContext(contents->GetBrowserContext()));
    NSMenu* move = [[NSMenu alloc] initWithTitle:@""];
    move.autoenablesItems = NO;
    for (const SpaceInfo& other : spaces) {
      if (other.id == space) {
        continue;
      }
      const std::string id = other.id;
      [move addItem:item(other.name.empty()
                             ? @"Untitled Space"
                             : base::SysUTF8ToNSString(other.name),
                         ^{
                           action("space-move", id);
                         })];
    }
    if (move.numberOfItems > 0) {
      NSMenuItem* parent = [[NSMenuItem alloc] initWithTitle:@"Move to Space"
                                                      action:nil
                                               keyEquivalent:@""];
      parent.submenu = move;
      [menu addItem:parent];
    }
  }
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItem:item(@"Close Tab", ^{ action("close", ""); })];
  if (!pinned) {
    SteadBlockItem* close_others =
        item(@"Close Other Tabs", ^{ command(TabCommand::kCloseOthers); });
    close_others.enabled = others > 0;
    [menu addItem:close_others];
    SteadBlockItem* close_below =
        item(@"Close Tabs Below", ^{ command(TabCommand::kCloseBelow); });
    close_below.enabled = below > 0;
    [menu addItem:close_below];
  }
  [menu popUpMenuPositioningItem:nil
                      atLocation:Anchor(objc_->container, x, y).origin
                          inView:objc_->container];
}

void SteadSidebarHost::RunTabCommand(uint64_t tab_id, TabCommand which) {
  TabStripModel* const model = browser_->GetTabStripModel();
  const int index = ResolveTab(tab_id, /*allow_active=*/false);
  if (!model || !model->ContainsIndex(index) || browser_->IsDeleteScheduled()) {
    return;
  }
  content::WebContents* const contents = model->GetWebContentsAt(index);
  switch (which) {
    case TabCommand::kReload:
      contents->GetController().Reload(content::ReloadType::NORMAL,
                                       /*check_for_repost=*/true);
      return;
    case TabCommand::kDuplicate:
      chrome::DuplicateTabAt(browser_, index);
      return;
    case TabCommand::kOpenInSplit: {
      const int active = model->active_index();
      if (model->IsTabPinned(index) || model->GetTabAtIndex(index)->IsSplit() ||
          !model->ContainsIndex(active) || model->IsTabPinned(active) ||
          model->GetTabAtIndex(active)->IsSplit()) {
        return;
      }
      model->ExecuteContextMenuCommand(index,
                                       TabStripModel::CommandAddToSplit);
      return;
    }
    case TabCommand::kSwapSplit:
    case TabCommand::kSeparateSplit: {
      const std::optional<split_tabs::SplitTabId> split =
          model->GetTabAtIndex(index)->GetSplit();
      if (!split) {
        return;
      }
      if (which == TabCommand::kSwapSplit) {
        model->ReverseTabsInSplit(*split);
        return;
      }
      // A pane still empty has nothing to stand on its own: it closes, and
      // the page beside it goes on alone.
      if (split_tabs::SplitTabData* const data = model->GetSplitData(*split)) {
        for (tabs::TabInterface* const pane : data->ListTabs()) {
          if (IsSplitPicker(pane)) {
            const int at = model->GetIndexOfTab(pane);
            if (model->ContainsIndex(at)) {
              model->CloseWebContentsAt(at, TabCloseTypes::CLOSE_USER_GESTURE);
              return;
            }
          }
        }
      }
      model->RemoveSplit(*split);
      return;
    }
    case TabCommand::kCopyLink:
      ui::ScopedClipboardWriter(ui::ClipboardBuffer::kCopyPaste)
          .WriteText(base::UTF8ToUTF16(contents->GetVisibleURL().spec()));
      return;
    case TabCommand::kCloseOthers:
    case TabCommand::kCloseBelow: {
      if (model->closing_all() || !model->delegate()->IsTabStripEditable()) {
        return;
      }
      // Within this space: the strip holds every space's tabs. The tab
      // stays and shows, so none of another space is picked to follow. A
      // pinned tile's are the tabs of the space shown.
      const std::string space =
          model->IsTabPinned(index) ? space_ : SpaceOf(contents);
      std::vector<content::WebContents*> closing;
      for (int i = 0; i < model->count(); ++i) {
        if (i != index && !model->IsTabPinned(i) &&
            (which == TabCommand::kCloseOthers || i > index) &&
            SpaceOf(model->GetWebContentsAt(i)) == space) {
          closing.push_back(model->GetWebContentsAt(i));
        }
      }
      if (closing.empty()) {
        return;
      }
      model->ActivateTabAt(index);
      for (content::WebContents* const tab : closing) {
        const int at = model->GetIndexOfWebContents(tab);
        if (model->ContainsIndex(at)) {
          model->CloseWebContentsAt(
              at, TabCloseTypes::CLOSE_USER_GESTURE |
                      TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
        }
      }
      return;
    }
  }
}

void SteadSidebarHost::EditSpace(const std::string& id, double x, double y) {
  const std::vector<SpaceInfo> spaces = ListedSpaces();
  auto it = std::ranges::find(spaces, id, &SpaceInfo::id);
  if (it == spaces.end() || !objc_ || !objc_->container) {
    return;
  }
  SteadSpaceForm* form = [[SteadSpaceForm alloc]
      initWithTitle:@"Edit Space"
               name:base::SysUTF8ToNSString(it->name)
        placeholder:@"Name"
              color:base::SysUTF8ToNSString(it->color)
             spaces:nil
        spaceColors:nil
           selected:0
            confirm:@"Save"];
  const SpaceInfo before = *it;
  form.done = ^(NSString* name, NSString* color, NSInteger) {
    SpaceInfo space = before;
    space.name = std::string(base::TrimWhitespaceASCII(
        base::SysNSStringToUTF8(name), base::TRIM_ALL));
    space.color = base::SysNSStringToUTF8(color);
    if (!space.name.empty() && IsSpaceColor(space.color)) {
      UpdateSpace(space);
    }
  };
  [objc_->popover close];
  NSPopover* popover = [[NSPopover alloc] init];
  popover.behavior = NSPopoverBehaviorSemitransient;
  popover.contentViewController = form;
  form.popover = popover;
  objc_->popover = popover;
  [popover showRelativeToRect:Anchor(objc_->container, x, y)
                       ofView:objc_->container
                preferredEdge:NSRectEdgeMaxY];
}

void SteadSidebarHost::MoveSpaceBy(const std::string& id, int delta) {
  const std::vector<SpaceInfo> spaces = ListedSpaces();
  auto it = std::ranges::find(spaces, id, &SpaceInfo::id);
  if (it == spaces.end()) {
    return;
  }
  const ptrdiff_t to = (it - spaces.begin()) + delta;
  if (to < 0 || to >= static_cast<ptrdiff_t>(spaces.size())) {
    return;
  }
  // Takes the neighbour's place in the whole list.
  const std::vector<SpaceInfo> all = AllSpaces();
  auto there = std::ranges::find(all, spaces[static_cast<size_t>(to)].id,
                                 &SpaceInfo::id);
  if (there != all.end()) {
    MoveSpace(id, static_cast<size_t>(there - all.begin()));
  }
}

void SteadSidebarHost::DeleteSpace(const std::string& id) {
  const std::vector<SpaceInfo> listed = ListedSpaces();
  auto it = std::ranges::find(listed, id, &SpaceInfo::id);
  if (it == listed.end() || !objc_ || !objc_->container.window) {
    return;
  }
  // Spaces sharing data can inherit each other's tabs.
  std::vector<SpaceInfo> spaces;
  std::ranges::copy_if(listed, std::back_inserter(spaces),
                       [&](const SpaceInfo& space) {
                         return space.profile == it->profile;
                       });
  if (spaces.size() < 2) {
    // The last on its data: close those tabs before deleting the profile.
    if (listed.size() < 2) {
      return;
    }
    NSAlert* alert = [[NSAlert alloc] init];
    alert.messageText =
        [NSString stringWithFormat:@"Delete “%@” and its data?",
                                   base::SysUTF8ToNSString(it->name)];
    alert.informativeText =
        @"No other space shares its data. Its history, passwords, "
        @"bookmarks and settings are erased from this Mac.";
    [alert addButtonWithTitle:@"Delete"];
    [alert addButtonWithTitle:@"Cancel"];
    alert.buttons.firstObject.hasDestructiveAction = YES;
    const base::FilePath path =
        g_browser_process->profile_manager()->user_data_dir().AppendASCII(
            it->profile);
    [alert beginSheetModalForWindow:objc_->container.window
                  completionHandler:^(NSModalResponse response) {
                    if (response != NSAlertFirstButtonReturn) {
                      return;
                    }
                    if (!LeaveProfile(path)) {
                      return;
                    }
                    g_browser_process->profile_manager()
                        ->GetDeleteProfileHelper()
                        .MaybeScheduleProfileForDeletion(
                            path, base::DoNothing(),
                            ProfileMetrics::DELETE_PROFILE_SETTINGS);
                  }];
    return;
  }
  // Its tabs go to the space before it on its data (the next, for the
  // first).
  auto mine = std::ranges::find(spaces, id, &SpaceInfo::id);
  const SpaceInfo& heir =
      mine == spaces.begin() ? *std::next(mine) : *std::prev(mine);
  int count = 0;
  {
    TabStripModel* const model = browser_->GetTabStripModel();
    for (int i = 0; i < model->count(); ++i) {
      if (!model->IsTabPinned(i) &&
          SpaceOf(model->GetWebContentsAt(i)) == id) {
        ++count;
      }
    }
  }
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = [NSString
      stringWithFormat:@"Delete “%@”?", base::SysUTF8ToNSString(it->name)];
  alert.informativeText =
      count == 0 ? @"It has no tabs."
      : count == 1
          ? [NSString stringWithFormat:@"Its tab moves to “%@”.",
                                       base::SysUTF8ToNSString(heir.name)]
          : [NSString stringWithFormat:@"Its %d tabs move to “%@”.", count,
                                       base::SysUTF8ToNSString(heir.name)];
  [alert addButtonWithTitle:@"Delete"];
  [alert addButtonWithTitle:@"Cancel"];
  alert.buttons.firstObject.hasDestructiveAction = YES;
  auto weak = weak_factory_.GetWeakPtr();
  const std::string doomed = id;
  const std::string to = heir.id;
  [alert beginSheetModalForWindow:objc_->container.window
                completionHandler:^(NSModalResponse response) {
                  if (response != NSAlertFirstButtonReturn) {
                    return;
                  }
                  if (weak) {
                    TabStripModel* const strip =
                        weak->browser_->GetTabStripModel();
                    for (int i = 0; strip && i < strip->count(); ++i) {
                      content::WebContents* const contents =
                          strip->GetWebContentsAt(i);
                      if (SpaceOf(contents) == doomed) {
                        weak->PlaceInSpace(contents, to);
                      }
                    }
                    if (weak->space_ == doomed) {
                      weak->space_ = to;
                    }
                  }
                  RemoveSpace(doomed);
                  if (weak) {
                    weak->ScheduleSync();
                  }
                }];
}

void SteadSidebarHost::PlaceInSpace(content::WebContents* contents,
                                    const std::string& space) {
  if (!contents) {
    return;
  }
  const std::string id = space.empty() ? SpaceForTab(contents) : space;
  if (id.empty() || SpaceOf(contents) == id) {
    return;
  }
  TagSpace(contents, id);
  // An empty space's window is titled with the space's name.
  if (browser_->GetTabStripModel() &&
      browser_->GetTabStripModel()->GetActiveWebContents() == contents) {
    if (auto* view = views::AsViewClass<BrowserView>(browser_view_.get())) {
      view->UpdateTitleBar();
    }
  }
  // Its window and tab ids may not be set yet while it is being inserted.
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(
          [](base::WeakPtr<content::WebContents> contents) {
            if (contents) {
              SaveSpaceInSession(contents.get());
            }
          },
          contents->GetWeakPtr()));
}

void SteadSidebarHost::EnsureEmptyTab(bool show) {
  TabStripModel* const model = browser_->GetTabStripModel();
  if (!model || model->empty() || model->closing_all() ||
      browser_->IsDeleteScheduled()) {
    return;
  }
  Profile* const profile = CurrentProfile();
  for (int i = 0; i < model->count(); ++i) {
    auto* contents = model->GetWebContentsAt(i);
    if (IsEmptyTab(contents) && contents->GetBrowserContext() == profile) {
      if (show) {
        PlaceInSpace(contents, kBlankPrefix + space_);
        if (model->active_index() != i) {
          model->ActivateTabAt(i);
        }
        if (contents->GetVisibleURL().is_empty()) {
          base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
              FROM_HERE,
              base::BindOnce(
                  [](base::WeakPtr<content::WebContents> page) {
                    if (page && page->GetVisibleURL().is_empty()) {
                      page->GetController().LoadURL(
                          GURL(url::kAboutBlankURL), content::Referrer(),
                          ui::PAGE_TRANSITION_TYPED, std::string());
                    }
                  },
                  contents->GetWeakPtr()));
        }
      }
      return;
    }
  }
  AddPage(profile, GURL(url::kAboutBlankURL), show, /*blank=*/true);
}

void SteadSidebarHost::ReplaceNewTabPage(content::WebContents* contents,
                                         content::WebContents* shown_before) {
  // Not while the tab strip is still telling its observers about the tab.
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(
          [](base::WeakPtr<SteadSidebarHost> host,
             base::WeakPtr<content::WebContents> page,
             base::WeakPtr<content::WebContents> before) {
            if (!host || !page || !IsFreshNewTabPage(page.get())) {
              return;
            }
            // A split's pane keeps its place: the bar lists tabs to put
            // there. It shows the empty pane a new split opens with, not
            // Chromium's new tab page.
            if (const tabs::TabInterface* const tab =
                    tabs::TabInterface::MaybeGetFromContents(page.get());
                tab && tab->IsSplit()) {
              content::NavigationController::LoadURLParams params{
                  GURL(chrome::kChromeUISplitViewNewTabPageURL)};
              params.transition_type = ui::PAGE_TRANSITION_AUTO_TOPLEVEL;
              params.should_replace_current_entry = true;
              page->GetController().LoadURLWithParams(params);
              return;
            }
            TabStripModel* const model = host->browser_->GetTabStripModel();
            if (!model || model->closing_all() ||
                host->browser_->IsDeleteScheduled()) {
              return;
            }
            int index = model->GetIndexOfWebContents(page.get());
            if (index == TabStripModel::kNoTab) {
              return;
            }
            const bool shown = model->active_index() == index;
            // From the menu bar (File › New Tab, Tab › New Tab Below), the
            // bar floats over the page that was showing, as Command-T's
            // does; on the blank page, the space's tabs would take its
            // place and the bar with it.
            const int back = before ? model->GetIndexOfWebContents(before.get())
                                    : TabStripModel::kNoTab;
            if (shown && back != TabStripModel::kNoTab &&
                !IsEmptyTab(before.get()) &&
                before->GetBrowserContext() == host->CurrentProfile() &&
                (model->IsTabPinned(back) ||
                 SpaceOf(before.get()) == host->space_)) {
              model->ActivateTabAt(back);
            } else {
              host->EnsureEmptyTab(shown);
            }
            index = model->GetIndexOfWebContents(page.get());
            if (index != TabStripModel::kNoTab && model->count() > 1) {
              model->CloseWebContentsAt(index, TabCloseTypes::CLOSE_NONE);
            }
            if (shown) {
              host->OpenCommandBar(/*new_tab=*/true);
            }
            host->ScheduleSync();
          },
          weak_factory_.GetWeakPtr(), contents->GetWeakPtr(),
          shown_before ? shown_before->GetWeakPtr()
                       : base::WeakPtr<content::WebContents>()));
}

// static
bool SteadSidebarHost::ListsTab(tabs::TabInterface* tab) {
  BrowserWindowInterface* const browser =
      tab ? tab->GetBrowserWindowInterface() : nullptr;
  SteadSidebarHost* const host = browser ? For(browser) : nullptr;
  if (!host) {
    return true;
  }
  // Not a pinned tile either: in a split, it would leave every space but one.
  if (tab->IsPinned()) {
    return false;
  }
  const int index = browser->GetTabStripModel()->GetIndexOfTab(tab);
  const std::vector<int> shown = host->ShownTabs();
  return std::ranges::find(shown, index) != shown.end();
}

std::vector<int> SteadSidebarHost::ShownTabs() const {
  std::vector<int> shown;
  TabStripModel* const model = browser_->GetTabStripModel();
  if (!model) {
    return shown;
  }
  // As the sidebar lists them: this data's pinned tiles, then the space's
  // tabs, each in strip order; never the hidden blank tab.
  const Profile* const profile = CurrentProfile();
  for (int pinned_pass = 1; pinned_pass >= 0; --pinned_pass) {
    for (int i = 0; i < model->count(); ++i) {
      content::WebContents* const contents = model->GetWebContentsAt(i);
      if (!contents || IsEmptyTab(contents) ||
          model->IsTabPinned(i) != static_cast<bool>(pinned_pass)) {
        continue;
      }
      if (pinned_pass ? contents->GetBrowserContext() == profile
                      : SpaceOf(contents) == space_) {
        shown.push_back(i);
      }
    }
  }
  return shown;
}

// static
SteadSidebarHost* SteadSidebarHost::For(
    const BrowserWindowInterface* browser) {
  for (SteadSidebarHost* host : Hosts()) {
    if (host->browser_ == browser && host->shell_id_ && host->active_) {
      return host;
    }
  }
  return nullptr;
}

// static
Profile* SteadSidebarHost::ShownProfile(const BrowserWindowInterface* browser) {
  SteadSidebarHost* const host = For(browser);
  return host ? host->CurrentProfile() : nullptr;
}

// static
bool SteadSidebarHost::SelectAdjacentTab(BrowserWindowInterface* browser,
                                         int delta) {
  SteadSidebarHost* const host = For(browser);
  if (!host) {
    return false;
  }
  const std::vector<int> shown = host->ShownTabs();
  TabStripModel* const model = browser->GetTabStripModel();
  if (shown.empty() || !model) {
    return true;
  }
  const int count = static_cast<int>(shown.size());
  const auto at = std::ranges::find(shown, model->active_index());
  const int next =
      at == shown.end()
          ? (delta > 0 ? 0 : count - 1)
          : ((static_cast<int>(at - shown.begin()) + delta) % count + count) %
                count;
  model->ActivateTabAt(shown[static_cast<size_t>(next)]);
  return true;
}

// static
bool SteadSidebarHost::SelectNumberedTab(BrowserWindowInterface* browser,
                                         int number) {
  SteadSidebarHost* const host = For(browser);
  if (!host) {
    return false;
  }
  const std::vector<int> shown = host->ShownTabs();
  TabStripModel* const model = browser->GetTabStripModel();
  if (shown.empty() || !model) {
    return true;
  }
  if (number < 0) {
    model->ActivateTabAt(shown.back());
  } else if (number < static_cast<int>(shown.size())) {
    model->ActivateTabAt(shown[static_cast<size_t>(number)]);
  }
  return true;
}

// static
bool SteadSidebarHost::CloseOtherTabs(BrowserWindowInterface* browser,
                                      bool below) {
  SteadSidebarHost* const host = For(browser);
  if (!host) {
    return false;
  }
  if (tabs::TabInterface* const tab = browser->GetTabStripModel()->GetActiveTab()) {
    host->RunTabCommand(TabId(tab), below ? TabCommand::kCloseBelow
                                          : TabCommand::kCloseOthers);
  }
  return true;
}

// static
bool SteadSidebarHost::SearchTabs(BrowserWindowInterface* browser) {
  SteadSidebarHost* const host = For(browser);
  if (!host) {
    return false;
  }
  host->OpenTabSearch();
  return true;
}

void SteadSidebarHost::OpenTabSearch() {
  if (!objc_ || !objc_->container) {
    return;
  }
  TabStripModel* const model = browser_->GetTabStripModel();
  content::WebContents* const current = model->GetActiveWebContents();
  const std::vector<SpaceInfo> spaces = AllSpaces();
  std::vector<std::pair<base::TimeTicks, SteadOmnibox::TabRow>> found;
  for (int i = 0; i < model->count(); ++i) {
    tabs::TabInterface* const tab = model->GetTabAtIndex(i);
    content::WebContents* const contents = tab ? tab->GetContents() : nullptr;
    // Not the tab shown, the blank one, or another data's pinned tiles,
    // which no space here shows.
    if (!contents || contents == current || IsEmptyTab(contents) ||
        (model->IsTabPinned(i) &&
         contents->GetBrowserContext() != CurrentProfile())) {
      continue;
    }
    SteadOmnibox::TabRow row;
    row.id = TabId(tab);
    row.title = contents->GetTitle();
    row.url = contents->GetVisibleURL();
    if (!model->IsTabPinned(i) && SpaceOf(contents) != space_) {
      const auto space =
          std::ranges::find(spaces, SpaceOf(contents), &SpaceInfo::id);
      if (space != spaces.end()) {
        row.space = base::UTF8ToUTF16(space->name);
      }
    }
    found.emplace_back(contents->GetLastActiveTimeTicks(), std::move(row));
  }
  std::ranges::stable_sort(found, std::ranges::greater(),
                           [](const auto& entry) { return entry.first; });
  std::vector<SteadOmnibox::TabRow> rows;
  rows.reserve(found.size());
  for (auto& entry : found) {
    rows.push_back(std::move(entry.second));
  }
  // The bar as for an address, empty, with the tabs for suggestions.
  OpenCommandBar(/*new_tab=*/false, std::u16string());
  if (!omnibox_ || !omnibox_->editing()) {
    return;
  }
  [objc_->container setFieldText:@"" completion:0];
  omnibox_->BeginTabs(std::move(rows));
}

int SteadSidebarHost::NearestInSpace(int index, int skip) const {
  TabStripModel* const model = browser_->GetTabStripModel();
  if (!model) {
    return TabStripModel::kNoTab;
  }
  int best = TabStripModel::kNoTab;
  for (int i = 0; i < model->count(); ++i) {
    if (i == skip || model->IsTabPinned(i) ||
        SpaceOf(model->GetWebContentsAt(i)) != space_) {
      continue;
    }
    // The next one wins a tie, as Chromium picks after a close.
    if (best == TabStripModel::kNoTab ||
        std::abs(i - index) < std::abs(best - index) ||
        (std::abs(i - index) == std::abs(best - index) && i > best)) {
      best = i;
    }
  }
  return best;
}

void SteadSidebarHost::ScheduleSettle() {
  if (settle_scheduled_) {
    return;
  }
  settle_scheduled_ = true;
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(
                     [](base::WeakPtr<SteadSidebarHost> host) {
                       if (host) {
                         host->settle_scheduled_ = false;
                         host->Settle();
                       }
                     },
                     weak_factory_.GetWeakPtr()));
}

void SteadSidebarHost::Settle() {
  TabStripModel* const model = browser_->GetTabStripModel();
  if (!shell_id_ || !model || model->empty() || model->closing_all() ||
      browser_->IsDeleteScheduled()) {
    return;
  }
  EnsureEmptyTab(/*show=*/false);
  const int active = model->active_index();
  if (!model->ContainsIndex(active) ||
      (model->IsTabPinned(active) &&
       model->GetWebContentsAt(active)->GetBrowserContext() == CurrentProfile())) {
    return;
  }
  const std::string tag = SpaceOf(model->GetWebContentsAt(active));
  if (tag == space_) {
    return;
  }
  // Blank, or in another space: the nearest tab of this one, else blank.
  if (const int nearest = NearestInSpace(active, TabStripModel::kNoTab);
      model->ContainsIndex(nearest)) {
    model->ActivateTabAt(nearest);
  } else {
    EnsureEmptyTab(/*show=*/true);
  }
  ScheduleSync();
}

WindowSnapshot SteadSidebarHost::BuildSnapshot(bool* icons_changed) {
  WindowSnapshot snapshot;
  snapshot.insecure = insecure && insecure.Run();
  snapshot.extensions_menu = extensions_menu_observation_.IsObserving();
  snapshot.off_the_record = browser_->GetProfile()->IsOffTheRecord();
  TabStripModel* const model = browser_->GetTabStripModel();
  if (!model) {
    return snapshot;
  }
  const auto spaces = browser_->GetProfile()->IsRegularProfile()
                          ? ListedSpaces()
                          : SpacesFor(browser_->GetProfile());
  for (const SpaceInfo& space : spaces) {
    snapshot.spaces.push_back(
        {.id = space.id, .name = space.name, .color = space.color});
  }
  if (std::ranges::find(spaces, space_, &SpaceInfo::id) == spaces.end()) {
    // Settings may have removed a shared space while this window was idle.
    const auto mine = SpacesFor(CurrentProfile());
    if (!mine.empty()) {
      space_ = mine.front().id;
    }
  }
  snapshot.space = space_;
  snapshot.tabs.reserve(static_cast<size_t>(model->count()));
  const auto send_icon = [&](uint64_t id, content::WebContents* contents) {
    if (!api_->favicon) {
      return;
    }
    auto* navigation = contents->GetController().GetVisibleEntry();
    const auto* status = navigation ? &navigation->GetFavicon() : nullptr;
    if (status && status->valid && !status->image.IsEmpty()) {
      auto& icon = objc_->icons[id];
      icon.seen = true;
      if (icon.image != status->image) {
        icon.image = status->image;
        SendIcon(api_->favicon, shell_id_, id, icon.image);
        *icons_changed = true;
      }
    }
  };
  // A tab that went quiet still shows its speaker for a moment.
  bool audio_fading = false;
  for (int index = 0; index < model->count(); ++index) {
    tabs::TabInterface* const tab = model->GetTabAtIndex(index);
    content::WebContents* const contents = tab ? tab->GetContents() : nullptr;
    if (!contents) {
      continue;
    }
    if (IsEmptyTab(contents)) {
      // Something was opened in it (from the address field): it is a tab
      // of the space shown now, and another blank one takes its place.
      // Not for a page Settings shows instead (About Stead, History): that
      // navigation is cancelled, and the blank page stays.
      const GURL& visible_url = contents->GetVisibleURL();
      if (!visible_url.is_empty() && visible_url != GURL(url::kAboutBlankURL) &&
          !NativeSettingsPageFor(visible_url)) {
        contents->SetPageBaseBackgroundColor(std::nullopt);
        PlaceInSpace(contents);
        pruning_.insert(TabId(tab));
        base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
            FROM_HERE, base::BindOnce(
                           [](base::WeakPtr<SteadSidebarHost> host) {
                             if (host) {
                               host->EnsureEmptyTab(/*show=*/false);
                             }
                           },
                           weak_factory_.GetWeakPtr()));
      } else {
        continue;
      }
    }
    TabSnapshot entry;
    entry.id = TabId(tab);
    if (!entry.id) {
      continue;
    }
    if (pruning_.contains(entry.id) && !contents->IsLoading()) {
      content::NavigationController& history = contents->GetController();
      content::NavigationEntry* const last = history.GetLastCommittedEntry();
      if (last && last->GetURL() != GURL(url::kAboutBlankURL)) {
        if (history.CanPruneAllButLastCommitted()) {
          history.PruneAllButLastCommitted();
        }
        pruning_.erase(entry.id);
      }
    }
    if (model->selection_model().size() > 1 && model->IsTabSelected(index)) {
      snapshot.selected.push_back(entry.id);
    }
    send_icon(entry.id, contents);
    entry.title = base::UTF16ToUTF8(contents->GetTitle());
    entry.url = contents->GetVisibleURL().possibly_invalid_spec();
    entry.pinned = model->IsTabPinned(index);
    // Never 0, which is no split.
    if (const std::optional<split_tabs::SplitTabId> split = tab->GetSplit()) {
      entry.split = split->token().low() | 1;
    }
    entry.loading = contents->IsLoading();
    entry.muted = contents->IsAudioMuted();
    if (const auto* audio = RecentlyAudibleHelper::FromWebContents(contents)) {
      entry.audible = audio->WasRecentlyAudible();
      audio_fading |= entry.audible && !audio->IsCurrentlyAudible();
    }
    const auto* context = contents->GetBrowserContext();
    if (entry.pinned && context != CurrentProfile()) {
      continue;
    }
    entry.space = SpaceOf(contents);
    const auto owner = std::ranges::find(spaces, entry.space, &SpaceInfo::id);
    if (owner == spaces.end() ||
        owner->profile != ProfileKey(Profile::FromBrowserContext(
                              contents->GetBrowserContext()))) {
      PlaceInSpace(contents);
      entry.space = SpaceOf(contents);
    }
    snapshot.tabs.push_back(std::move(entry));
  }
  if (audio_fading && !audio_timer_.IsRunning()) {
    audio_timer_.Start(FROM_HERE,
                       RecentlyAudibleHelper::kRecentlyAudibleTimeout +
                           base::Milliseconds(100),
                       base::BindOnce(&SteadSidebarHost::ScheduleSync,
                                      weak_factory_.GetWeakPtr()));
  }
  for (auto it = objc_->icons.begin(); it != objc_->icons.end();) {
    if (!it->second.seen) {
      api_->favicon(shell_id_, it->first, nullptr);
      it = objc_->icons.erase(it);
      *icons_changed = true;
    } else {
      it->second.seen = false;
      ++it;
    }
  }
  if (tabs::TabInterface* const active = model->GetActiveTab();
      active && !IsEmptyTab(active->GetContents())) {
    snapshot.active = TabId(active);
    if (content::WebContents* const contents = active->GetContents()) {
      snapshot.can_go_back = contents->GetController().CanGoBack();
      snapshot.can_go_forward = contents->GetController().CanGoForward();
      std::u16string engine;
      std::u16string terms;
      if (SearchTerms(contents->GetVisibleURL(), &engine, &terms)) {
        snapshot.search_engine = base::UTF16ToUTF8(engine);
        snapshot.search_terms = base::UTF16ToUTF8(terms);
      }
    }
  }
  if (omnibox_ && omnibox_->editing()) {
    snapshot.editing = true;
    snapshot.new_tab = new_tab_bar_;
    snapshot.inset = bar_inset_;
    NSText* const editor = objc_->container.field.currentEditor;
    snapshot.text = base::SysNSStringToUTF8(
        editor ? editor.string : objc_->container.field.stringValue ?: @"");
    snapshot.highlighted = omnibox_->selected();
    // Addresses without the scheme and "www.", as the field shows them.
    const auto tidy = [](std::u16string text) {
      text = SteadDisplayURL(std::move(text));
      for (std::u16string_view prefix : {u"https://", u"http://", u"www."}) {
        if (text.starts_with(prefix)) {
          text.erase(0, prefix.size());
        }
      }
      if (text.ends_with(u"/")) {
        text.pop_back();
      }
      return base::UTF16ToUTF8(text);
    };
    if (const TemplateURL* site = omnibox_->Site()) {
      snapshot.site.name = base::UTF16ToUTF8(site->short_name());
      snapshot.site.icon = SuggestionIcon(omnibox_->site_page());
    } else if (const TemplateURL* target = omnibox_->TabTarget()) {
      snapshot.tab_hint.name = base::UTF16ToUTF8(target->short_name());
      snapshot.tab_hint.icon =
          SuggestionIcon(omnibox_->TabOffer()->destination_url);
    }
    // An empty site search has nothing to suggest: Enter opens the site.
    const int rows = omnibox_->Site() && omnibox_->typed().empty()
                         ? 0
                         : omnibox_->RowCount();
    for (int i = 0; i < rows; ++i) {
      SuggestionSnapshot row;
      if (const SteadOmnibox::TabRow* tab = omnibox_->TabAt(i)) {
        row.kind = "tab";
        const std::string address =
            tidy(base::UTF8ToUTF16(tab->url.possibly_invalid_spec()));
        row.title = tab->title.empty() ? address
                                       : base::UTF16ToUTF8(tab->title);
        row.detail = tab->title.empty() ? std::string() : address;
        if (!tab->space.empty()) {
          row.detail = base::UTF16ToUTF8(tab->space) +
                       (row.detail.empty() ? "" : " · " + row.detail);
        }
        row.hint = omnibox_->tabs_until_typed() ? "Open in Split"
                                                 : "Switch to Tab";
        // Its favicon is already the shell's, by the tab's id.
        row.icon = objc_->icons.contains(tab->id) ? tab->id : 0;
        snapshot.suggestions.push_back(std::move(row));
        continue;
      }
      if (const SteadSettingsMatch* setting = omnibox_->SettingAt(i)) {
        row.kind = "setting";
        row.title = base::UTF16ToUTF8(setting->title);
        row.detail = setting->where.empty()
                         ? "Settings"
                         : "Settings › " + base::UTF16ToUTF8(setting->where);
        row.hint = "Open Settings";
        snapshot.suggestions.push_back(std::move(row));
        continue;
      }
      const AutocompleteMatch* found = omnibox_->MatchAt(i);
      if (!found) {
        continue;
      }
      const AutocompleteMatch& match = *found;
      if (AutocompleteMatch::IsSearchType(match.type)) {
        row.kind = match.type == omnibox::AutocompleteMatchType::kSearchHistory
                       ? "history"
                       : "search";
        row.title = base::UTF16ToUTF8(match.contents);
        const std::string engine =
            base::UTF16ToUTF8(omnibox_->EngineNameFor(match));
        row.hint = engine.empty() ? "Search" : "Search " + engine;
      } else {
        const bool open_tab =
            match.has_tab_match.value_or(false) ||
            match.type == omnibox::AutocompleteMatchType::kOpenTab;
        row.kind = open_tab ? "tab" : "url";
        if (match.description.empty()) {
          row.title = tidy(match.contents);
        } else {
          row.title = base::UTF16ToUTF8(match.description);
          row.detail = tidy(match.contents);
        }
        row.hint = !open_tab ? "Open"
                   : IsSplitPicker(browser_->GetTabStripModel()->GetActiveTab()) &&
                           SplitCandidate(browser_->GetTabStripModel(),
                                          ShownTabs(), match.destination_url) !=
                               TabStripModel::kNoTab
                       ? "Open in Split"
                       : "Switch to Tab";
        row.icon = SuggestionIcon(match.destination_url);
      }
      snapshot.suggestions.push_back(std::move(row));
    }
  }
  return snapshot;
}

int SteadSidebarHost::ResolveTab(uint64_t tab_id, bool allow_active) const {
  TabStripModel* const model = browser_->GetTabStripModel();
  if (!model) {
    return TabStripModel::kNoTab;
  }
  if (tab_id == 0) {
    return allow_active ? model->active_index() : TabStripModel::kNoTab;
  }
  if (tab_id > static_cast<uint64_t>(INT32_MAX)) {
    return TabStripModel::kNoTab;
  }
  const tabs::TabInterface* const tab =
      tabs::TabHandle(static_cast<int32_t>(tab_id)).Get();
  // GetIndexOfTab() returns kNoTab for a tab in another window.
  return tab ? model->GetIndexOfTab(tab) : TabStripModel::kNoTab;
}

void SteadSidebarHost::HandleAction(std::string action,
                                    uint64_t tab_id,
                                    std::string value) {
  if (!active_ || !shell_id_) {
    return;
  }
  const std::optional<ActionType> type = ParseActionType(action);
  if (!type) {
    DVLOG(1) << "Stead shell: ignoring unknown action";
    return;
  }
  TabStripModel* const model = browser_->GetTabStripModel();
  if (!model || model->empty() || browser_->IsDeleteScheduled()) {
    return;
  }
  // A drop moves the GPUI row optimistically. Even a denied or clamped
  // operation must acknowledge the real order. Coalesce pin + move.
  if (*type == ActionType::kMove || *type == ActionType::kPin) {
    last_json_.clear();
    ScheduleSync();
  }
  // Structural edits wait while Chromium itself drags tabs or closes them all.
  const bool editable =
      !model->closing_all() && model->delegate()->IsTabStripEditable();

  // The tab targeted by navigation actions: `tab_id`, or the active tab.
  const auto target_contents = [&]() -> content::WebContents* {
    const int index = ResolveTab(tab_id, /*allow_active=*/true);
    return model->ContainsIndex(index) ? model->GetWebContentsAt(index)
                                       : nullptr;
  };

  if (*type != ActionType::kOmnibox && *type != ActionType::kWidth &&
      *type != ActionType::kSuggestion &&
      *type != ActionType::kSuggestionPoint &&
      *type != ActionType::kOmniboxPanel) {
    [objc_->container endEditing];
  }
  switch (*type) {
    case ActionType::kCollapse:
      // The toolbar's sidebar button: away when docked; docks a peek.
      SetCollapsed(!collapsed_);
      return;
    case ActionType::kPageInfo:
      if (page_info && ResolveTab(tab_id, false) == model->active_index()) {
        page_info.Run();
      }
      return;
    case ActionType::kExtensions:
      ShowExtensionsMenu(value);
      return;
    case ActionType::kSelect: {
      // A space is a filtered view of the strip. Selecting between two
      // native indices could include unrelated tabs in other spaces.
      // Reconcile the optimistic highlight even if a posted request is stale.
      last_json_.clear();
      ScheduleSync();
      auto* active = model->GetActiveTab();
      if (!editable || !active || TabId(active) != tab_id) {
        return;
      }
      std::unordered_set<tabs::TabInterface*> selected;
      int previous = TabStripModel::kNoTab;
      for (const auto token : base::SplitStringPiece(
               value, ",", base::KEEP_WHITESPACE, base::SPLIT_WANT_ALL)) {
        uint64_t id = 0;
        if (!base::StringToUint64(token, &id)) {
          return;
        }
        const int index = ResolveTab(id, /*allow_active=*/false);
        // Chromium expands partial split selections to both panes. Don't
        // silently include a pane the sidebar didn't offer for selection.
        if (!model->ContainsIndex(index) || index <= previous ||
            model->IsTabPinned(index) || model->GetTabAtIndex(index)->IsSplit()) {
          return;
        }
        selected.insert(model->GetTabAtIndex(index));
        previous = index;
      }
      if (!selected.contains(active)) {
        return;
      }
      auto selection = model->selection_model();
      selection.SetSelectedTabs(std::move(selected), active, active);
      if (selection.Valid()) {
        model->SetSelectionFromModel(std::move(selection));
      }
      return;
    }
    case ActionType::kActivate: {
      const int index = ResolveTab(tab_id, /*allow_active=*/false);
      // A new split's empty pane, clicked again, opens its bar again.
      if (index == model->active_index() &&
          IsSplitPicker(model->GetActiveTab())) {
        chrome::FocusLocationBar(browser_);
        return;
      }
      if (model->ContainsIndex(index)) {
        model->ActivateTabAt(
            index, TabStripUserGestureDetails(
                       TabStripUserGestureDetails::GestureType::kOther));
        return;
      }
      return;
    }
    case ActionType::kClose: {
      int index = ResolveTab(tab_id, /*allow_active=*/false);
      if (editable && model->ContainsIndex(index)) {
        // The next tab is the nearest in this space, else the blank one; not
        // Chromium's pick, which may be in another space.
        if (index == model->active_index() && !model->IsTabPinned(index)) {
          content::WebContents* const closing =
              model->GetWebContentsAt(index);
          if (const int next = NearestInSpace(index, index);
              model->ContainsIndex(next)) {
            model->ActivateTabAt(next);
          } else {
            EnsureEmptyTab(/*show=*/true);
          }
          index = model->GetIndexOfWebContents(closing);
          if (!model->ContainsIndex(index)) {
            return;
          }
        }
        // Goes through beforeunload; a cancelled close leaves the tab and the
        // next snapshot still lists it.
        model->CloseWebContentsAt(
            index, TabCloseTypes::CLOSE_USER_GESTURE |
                       TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
      }
      return;
    }
    case ActionType::kSpace:
      // Turned to (from a swipe or a dot); its tab follows, or with none,
      // the blank tab.
      for (const SpaceInfo& space : ListedSpaces()) {
        if (space.id == value) {
          TurnTo(space, /*new_tab=*/false, tab_id);
          break;
        }
      }
      return;
    case ActionType::kSpaceNew: {
      const std::vector<std::string> at = base::SplitString(
          value, ",", base::TRIM_WHITESPACE, base::SPLIT_WANT_ALL);
      double x = 0;
      double y = 0;
      if (at.size() == 2 && base::StringToDouble(at[0], &x) &&
          base::StringToDouble(at[1], &y)) {
        NewSpace(x, y);
      }
      return;
    }
    case ActionType::kTabMenu: {
      const std::vector<std::string> at = base::SplitString(
          value, ",", base::TRIM_WHITESPACE, base::SPLIT_WANT_ALL);
      double x = 0;
      double y = 0;
      if (at.size() == 2 && base::StringToDouble(at[0], &x) &&
          base::StringToDouble(at[1], &y)) {
        TabMenu(tab_id, x, y);
      }
      return;
    }
    case ActionType::kSpaceMenu: {
      const std::vector<std::string> at = base::SplitString(
          value, ",", base::TRIM_WHITESPACE, base::SPLIT_WANT_ALL);
      double x = 0;
      double y = 0;
      if (at.size() == 3 && base::StringToDouble(at[1], &x) &&
          base::StringToDouble(at[2], &y)) {
        SpaceMenu(at[0], x, y);
      }
      return;
    }
    case ActionType::kSpaceMove: {
      const int index = ResolveTab(tab_id, /*allow_active=*/false);
      if (!model->ContainsIndex(index)) {
        return;
      }
      const auto spaces = SpacesFor(Profile::FromBrowserContext(
          model->GetWebContentsAt(index)->GetBrowserContext()));
      if (std::ranges::any_of(spaces, [&](const SpaceInfo& space) {
            return space.id == value;
          })) {
        // A split goes whole: its two tabs share a space.
        const std::optional<split_tabs::SplitTabId> split =
            model->GetTabAtIndex(index)->GetSplit();
        for (int i = 0; i < model->count(); ++i) {
          if (i == index ||
              (split && model->GetTabAtIndex(i)->GetSplit() == split)) {
            PlaceInSpace(model->GetWebContentsAt(i), value);
          }
        }
        ScheduleSync();
      }
      return;
    }
    case ActionType::kNew:
      if (editable) {
        OpenCommandBar(/*new_tab=*/true);
      }
      return;
    case ActionType::kOmnibox:
      if (value == "new-tab") {
        OpenCommandBar(/*new_tab=*/true);
      } else {
        chrome::FocusLocationBar(browser_);
      }
      return;
    case ActionType::kNavigate: {
      const std::optional<GURL> url = ParseNavigationUrl(value);
      content::WebContents* const contents = target_contents();
      if (url && contents) {
        contents->OpenURL(
            content::OpenURLParams(
                *url, content::Referrer(), WindowOpenDisposition::kCurrentTab,
                ui::PageTransitionFromInt(ui::PAGE_TRANSITION_TYPED |
                                          ui::PAGE_TRANSITION_FROM_ADDRESS_BAR),
                /*is_renderer_initiated=*/false),
            /*navigation_handle_callback=*/{});
      }
      return;
    }
    case ActionType::kBack:
      if (content::WebContents* const contents = target_contents();
          contents && chrome::CanGoBack(contents)) {
        chrome::GoBack(contents);
      }
      return;
    case ActionType::kForward:
      if (content::WebContents* const contents = target_contents();
          contents && chrome::CanGoForward(contents)) {
        chrome::GoForward(contents);
      }
      return;
    case ActionType::kReload:
      if (content::WebContents* const contents = target_contents()) {
        contents->GetController().Reload(content::ReloadType::NORMAL,
                                         /*check_for_repost=*/true);
      }
      return;
    case ActionType::kStop:
      if (content::WebContents* const contents = target_contents()) {
        contents->Stop();
      }
      return;
    case ActionType::kRestore:
      if (editable) {
        chrome::RestoreTab(browser_);
      }
      return;
    case ActionType::kMove: {
      const int index = ResolveTab(tab_id, /*allow_active=*/false);
      const std::optional<int> to = ParseIndex(value);
      if (!editable || !to || !model->ContainsIndex(index)) {
        return;
      }
      if (model->GetTabAtIndex(index)->IsSplit()) {
        MoveSplit(index, *to);
        return;
      }
      // Never between a split's two tabs, which would break it up: after
      // them. `to` counts the strip without this tab.
      int dest = std::min(*to, model->count() - 1);
      const auto without = [&](int i) {
        return model->GetTabAtIndex(i < index ? i : i + 1);
      };
      if (dest > 0 && dest < model->count() - 1) {
        const std::optional<split_tabs::SplitTabId> above =
            without(dest - 1)->GetSplit();
        if (above && above == without(dest)->GetSplit()) {
          ++dest;
        }
      }
      // TabStripModel keeps pinned tabs ahead of the rest and groups
      // contiguous; it constrains the destination accordingly.
      model->MoveWebContentsAt(index, dest, /*select_after_move=*/false);
      return;
    }
    case ActionType::kSplit: {
      // "1" and "0": a tab is held over the page, or no longer. "drop" and
      // "drop-left": let go there, it opens beside the page shown, on its
      // right or left.
      if (value == "1" || value == "0") {
        split_preview_ = value == "1";
        Place();
        return;
      }
      split_preview_ = false;
      Place();
      const int index = ResolveTab(tab_id, /*allow_active=*/false);
      const int active = model->active_index();
      if (!editable || (value != "drop" && value != "drop-left") ||
          !model->ContainsIndex(index) || !model->ContainsIndex(active) ||
          index == active || model->IsTabPinned(index) ||
          model->IsTabPinned(active) || model->GetTabAtIndex(index)->IsSplit() ||
          model->GetTabAtIndex(active)->IsSplit()) {
        return;
      }
      tabs::TabInterface* const shown = model->GetActiveTab();
      model->ExecuteContextMenuCommand(index, TabStripModel::CommandAddToSplit);
      // Chrome puts the new pane on the right.
      if (const std::optional<split_tabs::SplitTabId> split = shown->GetSplit();
          split && value == "drop-left") {
        model->ReverseTabsInSplit(*split);
      }
      return;
    }
    case ActionType::kMute: {
      // The speaker on a tab's row.
      const int index = ResolveTab(tab_id, /*allow_active=*/false);
      const std::optional<bool> muted = ParsePinned(value);
      if (muted && model->ContainsIndex(index)) {
        SetTabAudioMuted(model->GetWebContentsAt(index), *muted,
                         TabMutedReason::kAudioIndicator, std::string());
        ScheduleSync();
      }
      return;
    }
    case ActionType::kPin: {
      const int index = ResolveTab(tab_id, /*allow_active=*/false);
      const std::optional<bool> pinned = ParsePinned(value);
      if (editable && pinned && model->ContainsIndex(index) &&
          !model->GetTabAtIndex(index)->IsSplit()) {
        model->SetTabPinned(index, *pinned);
      }
      return;
    }
    case ActionType::kSuggestion: {
      if (const std::optional<int> index = ParseIndex(value)) {
        OpenSuggestion(*index);
      }
      return;
    }
    case ActionType::kSuggestionPoint: {
      const std::optional<int> index = ParseIndex(value);
      if (index && omnibox_) {
        omnibox_->Point(*index);
      }
      return;
    }
    case ActionType::kOmniboxPanel: {
      const std::optional<PanelRect> rect = ParsePanelRect(value);
      if (!rect) {
        return;
      }
      objc_->container.panelRect =
          NSMakeRect(rect->x, rect->y, rect->width, rect->height);
      objc_->container.fieldRect =
          NSMakeRect(rect->field_x, rect->field_y, rect->field_width,
                     rect->field_height);
      objc_->container.barAlpha = rect->alpha;
      // Closed: the sidebar narrows again once the shell has drawn it so.
      if (rect->width <= 0 && !(omnibox_ && omnibox_->editing())) {
        panel_open_ = false;
        Place();
      }
      return;
    }
    case ActionType::kWidth: {
      const std::optional<int> width = ParseWidth(value);
      if (width && *width != width_) {
        width_ = *width;
        if (!collapsed_ && !objc_->ticker) {
          reserved_ = width_;
        }
        browser_view_->InvalidateLayout();
      }
      return;
    }
  }
}

// Spaces and their profiles ------------------------------------------------

// static
std::vector<SpaceInfo> SteadSidebarHost::ListedSpaces() {
  std::vector<SpaceInfo> listed;
  ProfileManager* const manager = g_browser_process->profile_manager();
  if (!manager) {
    return listed;
  }
  ProfileAttributesStorage& storage = manager->GetProfileAttributesStorage();
  for (SpaceInfo& space : AllSpaces()) {
    const base::FilePath path =
        manager->user_data_dir().AppendASCII(space.profile);
    ProfileAttributesEntry* const entry =
        storage.GetProfileAttributesWithPath(path);
    if (entry && !entry->IsOmitted() && !entry->IsEphemeral() &&
        !entry->IsSigninRequired() && !Doomed().contains(path)) {
      listed.push_back(std::move(space));
    }
  }
  return listed;
}

// static
std::vector<SteadSidebarHost*>& SteadSidebarHost::Hosts() {
  static base::NoDestructor<std::vector<SteadSidebarHost*>> hosts;
  return *hosts;
}

// static
SteadSidebarHost* SteadSidebarHost::Front() {
  auto* last = GetLastActiveBrowserWindowInterfaceWithAnyProfile();
  SteadSidebarHost* front = nullptr;
  for (auto* host : Hosts()) {
    if (host->active_ && !host->browser_->IsDeleteScheduled() &&
        host->browser_->GetProfile()->IsRegularProfile() &&
        (!front || host->browser_ == last)) {
      front = host;
    }
  }
  return front;
}

// static
bool SteadSidebarHost::OpenSpace(const std::string& id, bool new_tab) {
  auto* host = Front();
  if (!host) {
    return false;
  }
  for (const auto& space : ListedSpaces()) {
    if (space.id == id) {
      host->TurnTo(space, new_tab);
      return true;
    }
  }
  return false;
}

// static
std::vector<SpaceInfo> SteadSidebarHost::MenuSpaces(std::string* shown) {
  SteadSidebarHost* const host = Front();
  if (!host) {
    return {};
  }
  *shown = host->space_;
  return ListedSpaces();
}

// static
bool SteadSidebarHost::OtherSpaces(const BrowserWindowInterface* browser,
                                   std::vector<SpaceInfo>* spaces) {
  SteadSidebarHost* const host = For(browser);
  if (!host) {
    return false;
  }
  if (browser->GetProfile()->IsRegularProfile()) {
    for (SpaceInfo& space : ListedSpaces()) {
      if (space.id != host->space_) {
        spaces->push_back(std::move(space));
      }
    }
  }
  return true;
}

// static
bool SteadSidebarHost::OpenLinkInSpace(BrowserWindowInterface* browser,
                                       const std::string& id,
                                       const GURL& url) {
  SteadSidebarHost* const host = For(browser);
  ProfileManager* const manager = g_browser_process->profile_manager();
  if (!host || !manager || !browser->GetProfile()->IsRegularProfile()) {
    return false;
  }
  const std::vector<SpaceInfo> spaces = ListedSpaces();
  const auto it = std::ranges::find(spaces, id, &SpaceInfo::id);
  if (it == spaces.end()) {
    return false;
  }
  // A turn already on its way gives way to this one.
  const uint64_t turn = ++host->turn_;
  manager->LoadProfileByPath(
      manager->user_data_dir().AppendASCII(it->profile), /*incognito=*/false,
      base::BindOnce(
          [](base::WeakPtr<SteadSidebarHost> host, uint64_t turn,
             SpaceInfo space, GURL url, Profile* profile) {
            if (!host || turn != host->turn_ || !profile ||
                !profile->IsRegularProfile() ||
                space.profile != ProfileKey(profile)) {
              return;
            }
            host->Present(profile, space.id, /*new_tab=*/false, 0);
            host->AddPage(profile, url, /*foreground=*/true, /*blank=*/false);
            host->ScheduleSync();
          },
          host->weak_factory_.GetWeakPtr(), turn, *it, url));
  return true;
}

// static
bool SteadSidebarHost::NewSpaceFromMenu() {
  SteadSidebarHost* const host = Front();
  if (!host || !host->objc_ || !host->objc_->container) {
    return false;
  }
  host->browser_->GetWindow()->Activate();
  if (host->collapsed_) {
    host->SetCollapsed(false);
  }
  // The shell's + sits in the sidebar's bottom trailing corner.
  NSView* const container = host->objc_->container;
  host->NewSpace(NSWidth(container.bounds) - 19,
                 NSHeight(container.bounds) - 26);
  return true;
}

// static
bool SteadSidebarHost::OpenInProfile(Profile* profile, const GURL& url) {
  auto* host = Front();
  if (!host || !profile->IsRegularProfile()) {
    return false;
  }
  const auto spaces = SpacesFor(profile);
  if (spaces.empty()) {
    return false;
  }
  if (host->CurrentProfile() != profile) {
    host->space_ = spaces.front().id;
  }
  host->AddPage(profile, url, /*foreground=*/true, /*blank=*/false);
  host->browser_->GetWindow()->Activate();
  return true;
}

Profile* SteadSidebarHost::CurrentProfile() const {
  return current_profile_ ? current_profile_.get() : browser_->GetProfile();
}

std::string SteadSidebarHost::SpaceForTab(
    content::WebContents* contents) const {
  auto* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
  if (profile == CurrentProfile()) {
    return space_;
  }
  const auto spaces = SpacesFor(profile);
  return spaces.empty() ? std::string() : spaces.front().id;
}

void SteadSidebarHost::ResetSuggestions() {
  [objc_->container endEditing];
  omnibox_.reset();
  objc_->icon_tracker.TryCancelAll();
  for (const auto id : objc_->icons_loaded) {
    if (api_->favicon) {
      api_->favicon(shell_id_, id, nullptr);
    }
  }
  objc_->icons_loaded.clear();
  objc_->icon_ids.clear();
}

void SteadSidebarHost::FollowTab(content::WebContents* contents,
                                 bool restoring) {
  if (!contents) {
    return;
  }
  ++turn_;
  auto* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
  auto* strip = browser_->GetTabStripModel();
  const int index = strip->GetIndexOfWebContents(contents);
  const bool pin = strip->ContainsIndex(index) && strip->IsTabPinned(index);
  const bool changed = profile != CurrentProfile();
  if (changed) {
    ResetSuggestions();
    current_profile_ = profile->GetWeakPtr();
  }
  if (restoring || changed || (!pin && !IsEmptyTab(contents))) {
    const auto spaces = SpacesFor(profile);
    std::string tag = SpaceOf(contents);
    if (tag.starts_with(kBlankPrefix)) {
      tag.erase(0, sizeof(kBlankPrefix) - 1);
    }
    const auto owner = std::ranges::find(spaces, tag, &SpaceInfo::id);
    if (owner != spaces.end()) {
      space_ = owner->id;
    } else if (!spaces.empty() && changed) {
      space_ = spaces.front().id;
    }
  }
}

void SteadSidebarHost::TurnTo(const SpaceInfo& space,
                              bool new_tab,
                              uint64_t selected) {
  auto* manager = g_browser_process->profile_manager();
  if (!manager) {
    return;
  }
  const uint64_t turn = ++turn_;
  // Never cross the private browsing boundary. Private tabs share only
  // the private BrowserContext of their own window.
  if (!browser_->GetProfile()->IsRegularProfile()) {
    if (space.profile == ProfileKey(browser_->GetProfile())) {
      Present(browser_->GetProfile(), space.id, new_tab, selected);
    }
    return;
  }
  const auto path = manager->user_data_dir().AppendASCII(space.profile);
  manager->LoadProfileByPath(
      path, /*incognito=*/false,
      base::BindOnce(
          [](base::WeakPtr<SteadSidebarHost> host, uint64_t turn,
             SpaceInfo space, bool new_tab, uint64_t selected,
             Profile* profile) {
            if (!host || turn != host->turn_) {
              return;
            }
            const auto spaces = ListedSpaces();
            const auto it = std::ranges::find(spaces, space.id, &SpaceInfo::id);
            if (!profile || !profile->IsRegularProfile() ||
                it == spaces.end() || it->profile != ProfileKey(profile)) {
              host->last_json_.clear();
              host->ScheduleSync();
              return;
            }
            host->Present(profile, space.id, new_tab, selected);
          },
          weak_factory_.GetWeakPtr(), turn, space, new_tab, selected));
}

void SteadSidebarHost::Present(Profile* profile,
                               const std::string& space,
                               bool new_tab,
                               uint64_t selected) {
  auto* model = browser_->GetTabStripModel();
  if (!model || model->closing_all() || browser_->IsDeleteScheduled()) {
    return;
  }
  ++turn_;
  // The space left keeps the tab it showed, to come back to.
  if (tabs::TabInterface* const shown = model->GetActiveTab();
      shown && !IsEmptyTab(shown->GetContents()) &&
      !model->IsTabPinned(model->active_index()) &&
      SpaceOf(shown->GetContents()) == space_) {
    last_tabs_[space_] = TabId(shown);
  }
  if (profile != CurrentProfile()) {
    ResetSuggestions();
    current_profile_ = profile->GetWeakPtr();
  }
  space_ = space;
  if (new_tab) {
    EnsureEmptyTab(/*show=*/true);
    OpenCommandBar(/*new_tab=*/true);
  } else {
    int next = ResolveTab(selected, /*allow_active=*/false);
    if (!model->ContainsIndex(next) ||
        model->GetWebContentsAt(next)->GetBrowserContext() != profile ||
        (!model->IsTabPinned(next) &&
         SpaceOf(model->GetWebContentsAt(next)) != space)) {
      // Unnamed (Control-1 to 9), the space's tab used last.
      next = TabStripModel::kNoTab;
      if (auto last = last_tabs_.find(space); last != last_tabs_.end()) {
        next = ResolveTab(last->second, /*allow_active=*/false);
        if (model->ContainsIndex(next) &&
            (model->IsTabPinned(next) ||
             SpaceOf(model->GetWebContentsAt(next)) != space ||
             model->GetWebContentsAt(next)->GetBrowserContext() != profile)) {
          next = TabStripModel::kNoTab;
        }
      }
      if (!model->ContainsIndex(next)) {
        next = NearestInSpace(std::max(0, model->active_index()),
                              TabStripModel::kNoTab);
      }
    }
    if (model->ContainsIndex(next)) {
      model->ActivateTabAt(next);
    } else {
      EnsureEmptyTab(/*show=*/true);
    }
  }
  ScheduleSync();
}

// A space's first tab has no opener. Create it in its own BrowserContext
// before attaching the usual Chromium tab helpers or starting navigation.
void SteadSidebarHost::AddPage(Profile* profile,
                               const GURL& url,
                               bool foreground,
                               bool blank) {
  auto* model = browser_->GetTabStripModel();
  content::WebContents::CreateParams params(profile);
  params.initially_hidden = !foreground;
  if (blank && !foreground) {
    params.desired_renderer_state =
        content::WebContents::CreateParams::kNoRendererProcess;
  }
  auto contents = content::WebContents::Create(params);
  TagSpace(contents.get(), blank ? kBlankPrefix + space_ : space_);
  auto* page = contents.get();
  model->InsertWebContentsAt(
      model->count(), std::move(contents),
      foreground ? AddTabTypes::ADD_ACTIVE : AddTabTypes::ADD_NONE);
  SaveSpaceInSession(page);
  if (!blank || foreground) {
    page->GetController().LoadURL(url, content::Referrer(),
                                  ui::PAGE_TRANSITION_TYPED, std::string());
  }
}

// static
bool SteadSidebarHost::OwnsWindow(const base::FilePath& path) {
  return std::ranges::any_of(Hosts(), [&](auto* host) {
    return host->browser_->GetProfile()->GetPath() == path;
  });
}

// static
bool SteadSidebarHost::LeaveProfile(const base::FilePath& path) {
  // Window-level services live until the window closes.
  if (OwnsWindow(path)) {
    return false;
  }
  for (auto* host : Hosts()) {
    auto* model = host->browser_->GetTabStripModel();
    if (host->CurrentProfile()->GetPath() == path) {
      auto* primary = host->browser_->GetProfile();
      host->Present(primary, SpacesFor(primary).front().id, false, 0);
    }
    for (int i = model->count() - 1; i >= 0; --i) {
      if (model->GetWebContentsAt(i)->GetBrowserContext()->GetPath() == path) {
        model->CloseWebContentsAt(i, TabCloseTypes::CLOSE_NONE);
      }
    }
    host->ScheduleSync();
    // A beforeunload handler may have deferred or cancelled a close.
    // Never delete the data underneath a live tab.
    for (int i = 0; i < model->count(); ++i) {
      if (model->GetWebContentsAt(i)->GetBrowserContext()->GetPath() == path) {
        return false;
      }
    }
  }
  Doomed().insert(path);
  return true;
}

}  // namespace stead
