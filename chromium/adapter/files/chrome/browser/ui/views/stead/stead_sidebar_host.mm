// Copyright 2026 The Stead Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "chrome/browser/ui/views/stead/stead_sidebar_host.h"

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

#include <string.h>
#include "base/strings/sys_string_conversions.h"
#include "ui/views/background.h"

#include <algorithm>
#include <array>
#include <optional>
#include <unordered_map>
#include <unordered_set>
#include <utility>

#include "base/functional/bind.h"
#include "base/location.h"
#include "base/logging.h"
#include "base/memory/ptr_util.h"
#include "base/memory/scoped_refptr.h"
#include "base/numerics/safe_conversions.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/string_split.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/browser/ui/browser_commands.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/tabs/tab_enums.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/tabs/tab_strip_model_delegate.h"
#include "chrome/browser/ui/tabs/tab_strip_user_gesture_details.h"
#include "chrome/browser/ui/views/frame/layout/browser_view_layout_params.h"
#include "chrome/browser/ui/views/stead/stead_shell_library.h"
#include "components/tabs/public/tab_interface.h"
#include "content/public/browser/favicon_status.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/page_navigator.h"
#include "content/public/browser/reload_type.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/referrer.h"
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

// The empty view handed to the shell. The shell adds its GPUI view inside it
// and is expected to track its bounds (e.g. with an autoresizing mask).
@interface SteadSidebarContainerView : NSView <NSTextFieldDelegate>
@property(nonatomic, copy) BOOL (^submitText)(NSString*);
@property(nonatomic, copy) void (^reveal)(void);
@property(nonatomic, copy) void (^restorePageFocus)(void);
@property(nonatomic, strong) NSView* editor;
@property(nonatomic, strong) NSTextField* field;
@property(nonatomic, strong) NSTrackingArea* edge;
- (void)editAddress:(NSString*)text;
- (void)endEditing;
@end

@implementation SteadSidebarContainerView
@synthesize field = _field;
@synthesize editor = _editor;
@synthesize edge = _edge;
@synthesize submitText = _submitText;
@synthesize reveal = _reveal;
@synthesize restorePageFocus = _restorePageFocus;

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.autoresizesSubviews = YES;
    self.clipsToBounds = YES;
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Sidebar";
  }
  return self;
}

// GPUI draws the address control. Only mount an AppKit field editor for
// the duration of an edit, to participate in the native responder chain,
// input methods, selection, undo, and the standard Edit menu.
- (void)editAddress:(NSString*)text {
  if (!self.editor) {
    NSRect frame = NSMakeRect(8, NSHeight(self.bounds) - 80,
                              NSWidth(self.bounds) - 16, 36);
    NSView* editor = [[NSView alloc] initWithFrame:frame];
    editor.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    editor.wantsLayer = YES;
    editor.layer.cornerRadius = 12;
    editor.layer.backgroundColor =
        [NSColor colorWithSRGBRed:.17 green:.17 blue:.17 alpha:1].CGColor;
    editor.layer.borderColor = [NSColor colorWithWhite:1 alpha:.20].CGColor;
    editor.layer.borderWidth = 1;
    NSTextField* field = [[NSTextField alloc]
        initWithFrame:NSMakeRect(10, 9, NSWidth(frame) - 20, 18)];
    field.autoresizingMask = NSViewWidthSizable;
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
    field.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    field.textColor = NSColor.labelColor;
    field.accessibilityLabel = @"Address and search";
    field.placeholderString = @"Search or enter address";
    field.delegate = self;
    [editor addSubview:field];
    [self addSubview:editor positioned:NSWindowAbove relativeTo:nil];
    self.editor = editor;
    self.field = field;
    field.stringValue = text;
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
  [editorView scrollRangeToVisible:NSMakeRange(0, 0)];
}

- (void)endEditing {
  if (!self.editor) {
    return;
  }
  self.field.delegate = nil;
  [self.field abortEditing];
  [self.editor removeFromSuperview];
  self.field = nil;
  self.editor = nil;
}

- (void)controlTextDidEndEditing:(NSNotification*)notification {
  [self endEditing];
}

- (BOOL)control:(NSControl*)control
               textView:(NSTextView*)textView
    doCommandBySelector:(SEL)command {
  if (command == @selector(cancelOperation:)) {
    [self endEditing];
    if (self.restorePageFocus) {
      self.restorePageFocus();
    }
    return YES;
  }
  if (command != @selector(insertNewline:)) {
    return NO;
  }
  NSString* text = [textView.string
      stringByTrimmingCharactersInSet:NSCharacterSet
                                          .whitespaceAndNewlineCharacterSet];
  if (!text.length || (self.submitText && self.submitText(text))) {
    [self endEditing];
  } else {
    NSBeep();
  }
  return YES;
}

- (void)mouseEntered:(NSEvent*)event {
  if (event.trackingArea == self.edge && self.reveal) {
    self.reveal();
  }
}

- (NSView*)hitTest:(NSPoint)point {
  NSPoint local = [self convertPoint:point fromView:self.superview];
  if (NSPointInRect(local, self.bounds)) {
    const CGFloat y = NSHeight(self.bounds) - local.y;
    if (y < 44 && local.x < NSWidth(self.bounds) - 126) {
      return self;
    }
  }
  return [super hitTest:point];
}

- (void)mouseDown:(NSEvent*)event {
  if (self.edge && self.reveal) {
    self.reveal();
  } else if (event.clickCount == 2) {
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

namespace stead {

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
  SteadSidebarContainerView* __strong container = nil;
  // The window's own shortcuts; see OnLibraryLoaded().
  id __strong key_monitor = nil;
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
  observing_ = true;

  browser_view_->SetBackground(
      views::CreateSolidBackground(SkColorSetRGB(22, 22, 22)));
  auto weak = weak_factory_.GetWeakPtr();
  objc_->container.submitText = ^BOOL(NSString* text) {
    return weak && weak->submit &&
           weak->submit.Run(base::SysNSStringToUTF16(text));
  };
  objc_->container.restorePageFocus = ^{
    if (weak) {
      auto* tab = weak->browser_->GetTabStripModel()->GetActiveWebContents();
      if (tab) {
        tab->Focus();
      }
    }
  };
  objc_->container.reveal = ^{
    if (weak) {
      weak->SetCollapsed(false);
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
  // Initial state, synchronously after a successful mount.
  SyncNow();
  auto* contents = browser_->GetTabStripModel()->GetActiveWebContents();
  if (contents && contents->FocusLocationBarByDefault()) {
    chrome::FocusLocationBar(browser_);
  }
}

void SteadSidebarHost::Layout(const BrowserLayoutParams& local_params,
                              bool visible) {
  if (!native_host_) {
    return;
  }
  const int reserved = width();
  if (!visible || reserved <= 0 || local_params.IsEmpty()) {
    native_host_->SetVisible(false);
    return;
  }

  const gfx::Rect& client = local_params.visual_client_area;
  const gfx::Rect bounds(client.x(), client.y(),
                         std::min(reserved, client.width()), client.height());
  native_host_->SetBoundsRect(bounds);
  native_host_->SetVisible(!bounds.IsEmpty());
  if (focus_after_layout_ && !collapsed_ &&
      bounds.width() >= kMinSidebarWidth) {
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

void SteadSidebarHost::SetCollapsed(bool collapsed) {
  if (!active_ || collapsed == collapsed_) {
    return;
  }
  collapsed_ = collapsed;
  SteadSidebarContainerView* view = objc_->container;
  [view endEditing];
  if (collapsed) {
    view.edge = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingActiveInKeyWindow |
                     NSTrackingMouseEnteredAndExited | NSTrackingInVisibleRect
               owner:view
            userInfo:nil];
    [view addTrackingArea:view.edge];
  } else if (view.edge) {
    [view removeTrackingArea:view.edge];
    view.edge = nil;
  }
  for (NSWindowButton button :
       {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
    [view.window standardWindowButton:button].hidden = collapsed;
  }
  browser_view_->InvalidateLayout();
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
  if (!active_ || !shell_id_) {
    return;
  }
  if (collapsed_ || NSWidth(objc_->container.bounds) < kMinSidebarWidth) {
    focus_after_layout_ = true;
    SetCollapsed(false);
    browser_view_->InvalidateLayout();
    return;
  }
  [objc_->container editAddress:base::SysUTF16ToNSString(text)];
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

void SteadSidebarHost::OnTabStripModelChanged(
    TabStripModel* tab_strip_model,
    const TabStripModelChange& change,
    const TabStripSelectionChange& selection) {
  if (selection.active_tab_changed()) {
    focus_after_layout_ = false;
    [objc_->container endEditing];
    // Chromium may set the initial responder during insertion, before this
    // observer runs. Focus the new tab once its own focus transfer is done.
    if (change.type() == TabStripModelChange::kInserted && selection.new_tab) {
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
  ScheduleSync();
}

void SteadSidebarHost::OnTabChangedAt(tabs::TabInterface* tab,
                                      TabChangeType change_type) {
  // Title, URL, loading state and navigation history all arrive here via
  // Browser::NavigationStateChanged / LoadingStateChanged.
  ScheduleSync();
}

void SteadSidebarHost::OnTabPinnedStateChanged(tabs::TabInterface* tab,
                                               int index) {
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

WindowSnapshot SteadSidebarHost::BuildSnapshot(bool* icons_changed) {
  WindowSnapshot snapshot;
  snapshot.insecure = insecure && insecure.Run();
  TabStripModel* const model = browser_->GetTabStripModel();
  if (!model) {
    return snapshot;
  }
  snapshot.tabs.reserve(static_cast<size_t>(model->count()));
  for (int index = 0; index < model->count(); ++index) {
    tabs::TabInterface* const tab = model->GetTabAtIndex(index);
    content::WebContents* const contents = tab ? tab->GetContents() : nullptr;
    if (!contents) {
      continue;
    }
    TabSnapshot entry;
    entry.id = TabId(tab);
    if (!entry.id) {
      continue;
    }
    if (model->selection_model().size() > 1 && model->IsTabSelected(index)) {
      snapshot.selected.push_back(entry.id);
    }
    if (api_->favicon) {
      auto* navigation = contents->GetController().GetVisibleEntry();
      const auto* status = navigation ? &navigation->GetFavicon() : nullptr;
      if (status && status->valid && !status->image.IsEmpty()) {
        auto& icon = objc_->icons[entry.id];
        icon.seen = true;
        if (icon.image != status->image) {
          icon.image = status->image;
          SendIcon(api_->favicon, shell_id_, entry.id, icon.image);
          *icons_changed = true;
        }
      }
    }
    entry.title = base::UTF16ToUTF8(contents->GetTitle());
    entry.url = contents->GetVisibleURL().possibly_invalid_spec();
    entry.pinned = model->IsTabPinned(index);
    entry.loading = contents->IsLoading();
    snapshot.tabs.push_back(std::move(entry));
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
  if (tabs::TabInterface* const active = model->GetActiveTab()) {
    snapshot.active = TabId(active);
    if (content::WebContents* const contents = active->GetContents()) {
      snapshot.can_go_back = contents->GetController().CanGoBack();
      snapshot.can_go_forward = contents->GetController().CanGoForward();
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

  if (*type != ActionType::kOmnibox && *type != ActionType::kWidth) {
    [objc_->container endEditing];
  }
  switch (*type) {
    case ActionType::kCollapse:
      SetCollapsed(true);
      return;
    case ActionType::kPageInfo:
      if (page_info && ResolveTab(tab_id, false) == model->active_index()) {
        page_info.Run();
      }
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
      if (model->ContainsIndex(index)) {
        model->ActivateTabAt(
            index, TabStripUserGestureDetails(
                       TabStripUserGestureDetails::GestureType::kOther));
      }
      return;
    }
    case ActionType::kClose: {
      const int index = ResolveTab(tab_id, /*allow_active=*/false);
      if (editable && model->ContainsIndex(index)) {
        // Goes through beforeunload; a cancelled close leaves the tab and the
        // next snapshot still lists it.
        model->CloseWebContentsAt(
            index, TabCloseTypes::CLOSE_USER_GESTURE |
                       TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
      }
      return;
    }
    case ActionType::kNew:
      if (editable) {
        chrome::NewTab(browser_, NewTabTypes::kNewTabCommand);
      }
      return;
    case ActionType::kOmnibox:
      chrome::FocusLocationBar(browser_);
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
      if (!editable || !to || !model->ContainsIndex(index) ||
          model->GetTabAtIndex(index)->IsSplit()) {
        return;
      }
      // TabStripModel keeps pinned tabs ahead of the rest and groups
      // contiguous; it constrains the destination accordingly.
      model->MoveWebContentsAt(index, std::min(*to, model->count() - 1),
                               /*select_after_move=*/false);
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
    case ActionType::kWidth: {
      const std::optional<int> width = ParseWidth(value);
      if (width && *width != width_) {
        width_ = *width;
        browser_view_->InvalidateLayout();
      }
      return;
    }
  }
}

}  // namespace stead
