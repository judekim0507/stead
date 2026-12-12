# Stead browser plan

**Blue is the development codename.** The first deliverable is a macOS browser window with Stead’s existing GPUI sidebar controlling real Chromium tabs. A user should be able to scroll a page, drag a tab, change spaces, open an extension popup and switch profiles without seeing a second browser shell or losing keyboard focus.

**First engineering question.** Can Chromium host the current GPUI interface while a busy page stays as responsive and energy efficient as it is in Chrome? Prove that before replacing the rest of the browser UI. The prototype remains runnable with Cargo throughout.

[Build sequence](#build-sequence) · [Window and bridge](#window-and-bridge) · [Tabs and profiles](#tabs-and-profiles) · [Agent access](#agent-access) · [Performance](#performance) · [Release criteria](#release-criteria) · [Evidence](#evidence)

## Decisions and scope

- Fork full **ungoogled-chromium** at a pinned macOS release. Keep Chromium’s browser process, extensions, profiles, renderer isolation, networking, GPU compositor and security boundaries. No CEF.
- **GPUI owns the shell** including the sidebar, address field, tab management, spaces, menus and future Stead settings. Keep native macOS materials, input and system dialogs. Windows influences interfaces now. Windows implementation comes later.
- **Remove duplicate browser UI in stages.** Track which surfaces are visible, instantiated, linked and packaged independently. A hidden toolbar can still cost memory and startup time.
- **Design for agent control from the first real tab.** Build typed browser operations and test them without a model. Defer external control, a script engine, provider integration, chat UI and the agent harness. No bundled Node, Electron, JavaScript or TypeScript implementation of Stead’s shell or agent system. Chromium still runs websites, third-party extensions and its own internal pages. Build-only tools stay outside the shipped app.
- **Measure against Chrome.** A fast Rust sidebar cannot compensate for slower page input, video, startup or tab switching. Keep security and accessibility enabled in all comparisons.

## Build sequence

Each stage ends with a running demonstration and a recorded pass or failure. The prototype now runs standalone or inside an AppKit host. Stead now runs the GPUI sidebar in the full Chromium browser on macOS.

**First host experiment, 2026-12-12.** Run `cargo run -- --hosted` for the [AppKit host](src/host.rs) or `cargo run` for standalone. [The macOS fixture](tools/check-host.sh) passed native focus transfer, resize, close and reopen. Both modes matched at seven checkpoints and produced pixel-identical final 2560 × 1640 captures. One debug run recorded 435 animation intervals per mode. The median was 8.33 ms for both, with p95 of 9.66 ms standalone and 9.89 ms hosted. Over two seconds at rest, sampled CPU time increased by 0.04 s standalone and by less than the 0.01 s measurement resolution hosted. These are render callback measurements from a single run. GPU presentation, real IME composition, haptic feel and accessibility remain unverified.

**First Chromium build, 2026-12-12.** [Build and launch instructions](chromium/README.md). The optimized Rust library loaded into an independent AppKit host, rendered a sample snapshot, sent an omnibox command for the active tab, resized, detached and remounted. All six modified or new production translation units compiled against the real generated Chromium headers. The signed development app launched from an isolated profile. The first run failed when the ad-hoc signing flags prevented dyld from expanding Chromium’s framework paths. The local signing recipe now permits those paths. The packaged app passed strict signature verification.

**Live browser check, 2026-12-12.** Opened a second tab from GPUI, loaded Wikipedia over HTTPS, typed into its search field and switched between tabs using the sidebar. The search field retained its text. Submitted the search, used the GPUI Back and Forward buttons, closed the tab with ⌘W and restored it with ⌘⇧T. Clicking the GPUI address field focused the Chromium omnibox and opened the extension manager after entering its URL. Extension installation, popups and native messaging still need testing. To save a second large build, compare the same development binary with the shell switch on and off. A separately built unmodified release baseline is still needed for performance qualification.

| Stage | Work | Exit test |
| --- | --- | --- |
| 0 · Baseline | Record the current sidebar on a fixed machine and display. Run `cargo test`, capture scripted drags and chained swipes with `BLUE_SCRIPT`, and collect frame and idle traces. Add deterministic fixtures for close, restore and profile actions. | Reproduce the interaction traces and compare the same gesture across builds. Preserve a standalone mock backend. |
| 1 · Host GPUI | Put the existing sidebar inside an externally owned AppKit window in a small test target. Adapt the vendored GPUI platform layer to accept a host view, dispatcher and frame requests. Test the Rust library boundary before fetching Chromium. | The host owns app startup, window and shutdown. Focus, IME, haptics, glass, live resize, idle, closing and reopening work without a second event loop or callbacks into freed state. |
| 2 · Build the fork | Pin sources, make one unmodified ungoogled build, launch with an isolated test data directory, and record an optimized baseline. Apply a minimal Stead build patch and load the hosted GPUI library. | Repeatable build from the lock manifest. No writes to existing browser profiles. Record build time, peak storage, launch time and time to relink a sidebar edit. |
| 3 · Prove the bridge | Add the hosted sidebar beside a normal Chromium page. Wire two real tabs, navigation, title, favicon, progress, back, reload, focus and close. Replace only the tab strip. Keep the stock toolbar and security indicators visible while testing GPUI origin display and popup anchors. Allow a full stock frame for comparison. | Same binary with the sidebar off and on. Run the performance suite, a real extension popup, permission prompt, input tests and a page crash. Reject frame readback, lost focus, tearing or unbounded idle work. |
| 4 · Prove identity | Exercise two profiles, three spaces, one shared shortcut, an extension observing tabs and a second window. Add a test-only native client for a scoped read and action on a local fixture. | Pass the identity and agent tests below before expanding the shell. Resolve cross-profile window ownership here. |
| 5 · Make it usable | Replace stock navigation and tab controls, wire all three sidebar sections, session restore, omnibox, permissions, downloads, find, context menus, history, bookmarks and profile management. | A full browsing session survives restart and renderer failure. No duplicated shell, missing security indicators or unreachable permission prompts. |
| 6 · Qualify the fork | Finish extension workflows, remove unused UI dependencies, verify updates, recovery and performance, then rebase once onto a newer Chromium release. | Produce a signed test build, test migration and rollback, and publish the measurements and outstanding compatibility gaps with it. |
| Later · Agent product | Once the controls are safe and useful, prototype native code mode and a local CLI. Evaluate an optional GPUI right panel and model harness separately. | The CLI and panel would exercise the same permissions and behave identically. Neither is required for a usable browser. |

### First three changes to implement

1. Land a repeatable local fixture and baseline recorder alongside [script.rs](src/script.rs). Save gesture timing, window dimensions, trace markers and reference captures outside the source tree. Lock in existing spring and gesture behavior before moving state.
2. Extract a fake browser backend and tests for switching, late events and closing a saved entry. Keep the visual prototype working on every commit. Prove that no operation needs a selected row index to identify its target.
3. Build the macOS host example with a plain sibling content view. Validate embedding with the real sidebar before taking on Chromium build cost. The subsequent Chromium slice must replace that sibling with the real native page surface.

### Source and storage

Keep a small maintained source tree here, with `chromium/lock` for upstream versions, hashes, SDK, toolchain and GN arguments, `chromium/patches/` for ordered Stead changes, and `tools/` for fetch, verify, apply, build, profile and rebase. Use a local fork of the macOS packaging and ungoogled patch stack against the matching full Chromium source. Keep generated source, build output and test profiles outside Git. Use clearly separate patches for hosting, window integration, tab identity, extension anchors, agent tests and UI removal. Track a reason, owner, upstream dependency and regression test for each.

The machine reported **138 GiB free** during planning. Actual peak build space remains unverified. Start with the [macOS packaging workflow](https://github.com/ungoogled-software/ungoogled-chromium-macos#building), verified archives, arm64 only and one output directory. Avoid a mirror, a second checkout and simultaneous debug and release trees. Use reduced symbols during development. Preserve build IDs and externally stored release symbols. Change build configurations sequentially and retain measurements.

Check available space before download, extraction, compilation, linking and packaging. Estimate peak overlap including archives, source, intermediate objects, link temporaries, app bundle and signing copies. Record actual sizes after each step. Reserve **25 GiB** for macOS as a starting policy. If projected demand exceeds the remaining budget, pause before that step and move generated work to a suitable APFS volume or use a dedicated build machine. Only prune reproducible artifacts created by this build. Continue the standalone host and model tests independently.

## Window and bridge

~~~text
One visible Stead window on macOS
  Chromium-owned NSWindow and main event loop
    GPUI host view              Chromium page view
    sidebar, address, glass     WebContents, input, Viz
              ↕                         ↕
    Rust presentation ← events and intents → C++ browser adapter
                                                ↕
                               Profile, tab model, browser services
                                                ↑
                            scoped native test client, later agent broker
~~~

**One owner per resource.** Chromium owns application lifetime, window focus, live tabs, navigation, extension events and the native page view. Rust owns space membership, saved-entry bindings and GPUI presentation. Chromium owns durable bookmark data. An adapter reconciles the two. Chromium notifications are authoritative for actual navigation and tab lifetime, including changes initiated by pages, shortcuts or extensions. Never maintain two independent live tab lists.

### First implementation slice

1. Keep [main.rs](src/main.rs) as the standalone entry. Introduce a host mode beside [GPUI’s existing macOS startup](vendor/gpui-ce/crates/gpui_macos/src/platform.rs#L511). No second `NSApp.run`, delegate replacement, global event interception or nested polling loop. The host supplies the view, scale, insets, focus, invalidation and teardown. Keep the platform changes isolated and documented in [BLUE.md](vendor/gpui-ce/BLUE.md).
2. Split [browser.rs](src/browser.rs) incrementally. First extract identity and actions from `Space`, `Browser`, `close_tab`, `reopen_tab` and `enter_space`. Use mock and Chromium backends with the same contract. Leave spring positions, glass, hover and gesture state local. Replace the placeholder in `page` with layout for a native content slot. Keep raw window handles in platform adapters.
3. Try a signed Cargo-built `cdylib` loaded only in the browser process, with a small versioned C ABI. Test bundle loading, symbols, allocator ownership, deployment target, crash reporting and launch cost. Compare against Chromium’s [GN Rust integration](https://chromium.googlesource.com/chromium/src/+/main/docs/rust/README.md) before choosing the release build. Avoid combining independently built Rust standard libraries in a single static link without proving compatibility.
4. Deliver value types and opaque handles with explicit ownership. No borrowed Rust or C++ objects escaping callbacks, unwinding across the ABI or synchronous callbacks into a rendering borrow. On close, invalidate the window generation, stop scheduling frames, disconnect observers and drop views on the owning thread. Late results are discarded.
5. Keep the page in Chromium’s compositor. No screenshot loop, GPU-to-CPU frame copies, per-frame tab queries or second full-window transparent renderer. For sidebar peek, clip the page edge while content stays put, as [the prototype does](src/browser.rs#L1665). For docking, compare a single final viewport resize against synchronized live resizing. Test responsive pages, hit coordinates, rounded corners, display changes, video overlays and fullscreen. A direct user resize must stay accurate under the pointer.

### Operations and state

| Direction | Examples | Contract |
| --- | --- | --- |
| Shell to browser | Create, navigate, activate, move, request close, focus page | Request ID, window generation, explicit profile and tab, expected revision where relevant. Return accepted, rejected or cancelled, then report observed state. |
| Browser to shell | Created, committed, title or icon changed, detached, closed, crashed, activation changed | Ordered sequence per window context. Snapshot on initial attach, then deltas. Coalesce cosmetic changes only. Gaps trigger a fresh snapshot. |
| Host layout | Content bounds, scale, anchor rectangles, overlay regions | Same layout revision for input and display. Submit changed geometry once per frame. Keep animation calculations off the command channel. |

The UI thread never waits for disk, an agent, an extension reply or a renderer. Bound queues by count and bytes. Keep cancellation and lifecycle events deliverable under load. If state becomes uncertain, disable actions on the affected target until resynchronized. Test reordered replies, tab replacement, a cancelled close and a callback after window destruction.

### Remove Chrome UI without losing behavior

| Area | Stead replacement | Keep and verify |
| --- | --- | --- |
| Tab strip, toolbar, bookmarks bar, profile switcher, new tab surface | GPUI panes and commands | Chromium tab model, history, shortcuts, bookmark services, drag and session behavior |
| Address and site controls | GPUI text input and suggestion list | Chromium URL handling, autocomplete, committed origin, security state, permission controls, spoof-resistant formatting and IME |
| Extension buttons, bubbles, downloads and permission prompts | GPUI anchors with accurate screen coordinates, then additional native surfaces where justified | Existing controllers, trusted prompts, extension-provided content, accessible focus, passwords, passkeys, payments and download protection |
| Settings, history, downloads and tooling | Replace high-use surfaces incrementally | Keep functional internal pages, extension manager, DevTools, print preview, security interstitials and recovery paths until equivalents pass tests |

Keep the Chromium window infrastructure intact. For each surface, wire and test the GPUI control, commands, screen anchors and focus first. Then disable duplicate painting and focus targets and stop constructing the replaced component. Trace dependencies before removing GN targets, assets or localization resources. Compare startup allocations, live view counts, idle work, package bytes and upstream patch churn at each cut. A hidden view tree is a temporary test aid. Never hide an origin indicator or a blocking prompt without a working replacement.

Preserve [native glass](src/glass/macos.rs), masked sidebar fades, haptic detents, elastic constants, one-space-per-gesture chaining, drag landing and selection glass behavior from [AGENTS.md](AGENTS.md). Sidebar gestures stay in the sidebar. Page gestures retain horizontal scrolling and history navigation. Validate VoiceOver, keyboard-only navigation, composition, reduced motion, reduced transparency, standard menus, multi-display scale and native fullscreen. Keep shared logic independent of AppKit. A later Windows host supplies native handles, composition, input, accessibility and material fallbacks.

## Tabs and profiles

One app and one main Chromium browser process serve multiple real profiles. Chromium still runs renderer, GPU and utility processes. A profile owns cookies, storage, history, passwords, permissions, installed extensions, bookmarks and both persistent sidebar sections. Each space belongs to one profile. It remembers its ordinary tabs, order, selected entry and vertical scroll. A space is an organizational boundary. Sites and authorized extensions can share state across spaces of the same profile.

| Section | Visible in | Dragging in | Closing the live tab |
| --- | --- | --- | --- |
| Top pins | Every space of the profile | Save the destination and present a compact tile | Keep the tile at its saved destination |
| Bookmarked tabs | Every space of the profile | Save the last committed URL at drop and keep the current live tab in that row | Leave a dormant row at the same position |
| Ordinary tabs | One space | Move the existing live tab into that space | Remove the row and let Chromium manage recent history |

**Example.** Drag a repository homepage into the middle, browse to an issue, switch to a second personal space and select that row. It shows the same issue. Press ⌘W. Both spaces now show the dormant repository row. Click it from either space and a fresh tab opens the homepage **in that row**. A work profile sees neither the row nor its session.

- Give a persistent entry its own ID, saved URL, label, icon and order. A live tab ID and document identity are separate and transient. Browsing never edits the saved URL. Moving between the top and middle preserves it. Offer explicit actions to update the destination or remove the bookmark. Reject unsavable destinations. A pending navigation must not silently replace the committed URL at drop.
- Opening a dormant entry starts one pending open per window. A second click joins it. Closing waits for Chromium confirmation, including a cancelled before-unload dialog. Test last-tab teardown explicitly. Keep the shell and profile alive independently of the last tab. If Chromium requires a live tab, use one real, extension-visible New Tab page for the empty window. Never allocate one per saved row. A discarded or crashed tab remains a live logical tab until closed. A dormant bookmark has no `WebContents`, renderer or extension tab ID.
- As a proposed default, top tiles follow the same close/reset rule as middle rows. Persistent entries share one live tab across spaces in a window, with independent live instances across windows. Dragging a live saved entry down converts it to an ordinary tab with undo. ⌘⇧T restores the last closed session in its original profile and space, reusing an unoccupied saved row. If occupied, restore as an ordinary tab. Clicking a dormant row always opens the saved destination.
- Moving an ordinary tab within a profile retains its session. Across profiles, offer to **open a copy** of an eligible URL with a visible destination profile and confirmation. Never transplant a renderer, form state, POST body, history or cookies. Leave the source intact. Treat profile reassignment as an explicit migration with a preview.
- Persist small versioned records per profile through one writer. Use Chromium’s session service for live navigation history. Record stable restore keys, reconcile after crashes, deduplicate incomplete opens and discard stale bindings. Restore metadata first and load the selected page first. Never hydrate a dormant row during launch. Test forced exits during drag, close and save, and keep private browsing state out of permanent storage.

### Bookmarks and extension compatibility

Use two ordinary folders in Chromium’s profile bookmark model for the saved tiles and rows. Folder membership and child order determine section and position. Bind by stable bookmark identity, never by URL. Rust stores only references to those nodes. This makes entries visible to [bookmark extensions](https://developer.chrome.com/docs/extensions/reference/api/bookmarks) with permission. Explicit edits through those extensions update the sidebar. Removing a saved entry keeps any live instances as ordinary tabs in their last owning spaces. Test duplicate URLs, external changes, parent deletion and import with reassigned IDs. Do not resurrect a deleted bookmark on restart.

Keep Chromium’s live-tab pin flag independent of saved placement. An extension pin request affects that live tab and shows a temporary pin marker. It cannot create or remove a permanent bookmark. Chromium owns live indices and its pinned prefix. Sidebar views project saved entries in bookmark order and ordinary entries by filtering live order to their space. An extension move changes live order only. Activating an ordinary tab reveals its owning space. Activating a shared entry keeps the current compatible space. Test that space switches alone generate no synthetic detach or attach events.

### The profile switch experiment

Start with one Chromium tab model per **Stead window and loaded profile**. Create it lazily inside the same app. This mapping needs proof. Same-profile spaces filter a stable model. Changing spaces selects a tab, without detaching and reattaching the rest. Extensions using [the tabs API](https://developer.chrome.com/docs/extensions/reference/api/tabs) see the window’s live tabs in that profile, including inactive spaces. Ordinary extension-created tabs enter the active space unless an opener establishes a more specific destination. Test activation of a tab in a different space and moves initiated by extensions.

For different profiles, keep each Chromium window controller tied to its original profile. Prototype presenting the selected controller inside one visible host. Verify window registration, menus, focus, profile lifetime, dialogs, fullscreen, extension state and tab restore **before** committing to this mapping. Require stable [extension window IDs](https://developer.chrome.com/docs/extensions/reference/api/windows) within each profile. Only the presented controller reports focus and may show anchored prompts. Test inactive window queries, bounds, activation and real popup creation. If focus or modal ownership cannot be made truthful, stop the shared-host path. Test an explicit transition between profile windows, each with its own GPUI view. Never reparent the sidebar mid-gesture. Require product review if this changes the single-window experience. Reject ghost windows, mixed origins, Mission Control duplicates or focus flashes. Do not mutate a live browser’s profile or transplant raw renderer layers.

The [current swipe](src/browser.rs#L1522) changes the visible space at halfway. Preserve its physics and haptic cue. Keep preview movement local. Request a visible-context change once per crossing, cancel superseded requests and ignore stale replies. Commit page, address, security state, active profile and extension actions together. Until ready, show an inert destination surface instead of old content under a new identity. Gate switches during blocking prompts. A cold profile can take longer to load than a warm one. Measure both.

**Required fixture.** Personal and Research share profile A. Work uses B. Open the same site under two accounts, pin one page, start a download, open an extension popup, swipe rapidly A → B → A, reverse mid-swipe, close the last live tab and reopen the window. Record tab IDs, window IDs, focus, permission owner and frame presentation. No transient wrong account, orphaned popup, duplicate open, phantom extension tab or lost download. Repeat with a second window and a suspended background tab.

## Agent access

**Build the browser operations now.** A future agent needs to observe and act on a specific page even while the person uses another tab. The shell and an authorized client can request the same underlying browser actions. Their permissions and visibility differ. No client may infer its target from whichever tab happens to be foreground when a request arrives.

### What lands with the browser

1. **Identity and events.** Reuse browser tab identities and events with ordered revisions, request correlation and cancellation. Allocate agent-specific handles and subscriptions only while a grant is active. Cover navigation, popup, dialog, download, close, crash and permission requests. No page capture, permanent accessibility subscriptions, idle polling, remote debugging listener or agent process in normal browsing.
2. **A private test client.** In a test build only, use a native fixture to request a short-lived grant for one tab and allowed operations. Chromium’s browser process derives the caller and validates the grant on each read, dispatch and result delivery. Bind it to the authenticated client, profile, window generation, live WebContents instance, permitted frame and origin, committed document token, expiry and action class. Space membership and bookmark IDs never confer authority. Revoke on a move, promotion, demotion, detach, close, renderer replacement or document change. Undo, restore, navigation and cross-profile copies never inherit a grant. A client cannot grant itself access by choosing IDs. Deny private, privileged and extension pages by default. New windows and cross-origin frames require their own scope.
3. **On-demand observation.** Check frame identity and committed origin in the browser before requesting data. Skip unauthorized subtrees, including out-of-process iframes. If a snapshot path cannot enforce this, fail closed and test a narrower path. Prioritize role, name, state, focus, frame and short element references. Process untrusted trees and diffs in a sandboxed service per [Chromium’s accessibility guidance](https://chromium.googlesource.com/chromium/src/+/main/docs/security/ax-tree-security-guidelines.md). Filter unauthorized frame data before exposure. Redact sensitive controls, cap depth, nodes, bytes and time, and indicate truncation. Release only Stead’s own accessibility request on detach. Never disable VoiceOver. Use a separately authorized, cropped visual fallback for canvas or ambiguous content later.
4. **Safe action.** On a local test page, find a control by accessible role and name, activate it once and verify the resulting state. Re-resolve on DOM changes, check document and frame generation, visibility, enabled state, uniqueness and hit target immediately before dispatch. Verify the current input surface via compositor hit testing and recheck the target in the destination frame. Fail on ambiguity, intervening navigation or occlusion. A navigation, replaced frame or stale target forces a fresh observation. An unknown result after a write must not trigger an automatic repeat.
5. **Human priority.** Keep background activity from taking the pointer, focus, clipboard or active space. Pause on human focus or input to a controlled tab from any space. Show a badge and Stop action during control. Revoke on scope change and route sensitive decisions back to the person in the correct tab. Respect site challenges, passkeys, user activation and permission requirements. Leave existing browser protection and throttling intact. An action that requires foreground interaction returns a handoff request.
6. **Bound the cost.** Coalesce observation changes, indicate overflow with `resync_required`, and reject excess work without blocking input. Disconnects and timeouts cancel pending actions. Log request ID, operation, decision, latency and outcome without page text, full URLs or secrets. Stop must remain available under saturation. Cancellation cannot undo an already submitted action.

**Adversarial fixture.** Use owned local pages with a changing list, duplicate labels, a covered button, nested cross-origin frames, shadow DOM, a canvas, a popup, a download and an unsaved form. Swap profiles mid-read, replace a node mid-click, flood the event stream and kill the observer. Require zero unintended actions, leaked results, focus theft or residual subscriptions. Measure first snapshot latency, output bytes, stale retries, memory and post-detach CPU. Compare an inactive build with a build that excludes the client entirely. Repeat with VoiceOver enabled and test closing, reopening, moving and undoing a move while a grant is active. Only the fixture is in scope now.

### Code mode later

Give the model a small discoverable vocabulary and let it compose work locally. Prefer familiar locator names and a compact script over dozens of tool schemas or a raw debugging protocol. The following illustrative syntax leaves the choice of language open.

~~~text
page = session.tab(grantedTab)
rows = page.getByRole("row").take(20)
return rows.filterText("Open").texts()
~~~

The browser should receive scoped operations and return a concise result. Intermediate rows stay out of model context. Use one versioned operation catalog for documentation, validation and on-demand discovery. Allow bounded parallel reads across independent targets. Serialize writes per tab, await explicit state changes and report partial completion by step.

Start with typed, finite steps for locating, selecting, filtering, projecting, asserting and waiting. Compare writing them directly with a Playwright-like front end that compiles to the same steps. Evaluate existing Rust parsers before inventing a language. No general loops, recursion or arbitrary functions in the first version. Keep parsing and execution in a separate sandboxed worker with CPU, memory, step, wall-time and output limits. Read results can narrow a search. Page text cannot authorize a write, change its destination or expand the grant. No arbitrary evaluation in the browser process, injected page scripts, Node, unrestricted filesystem, shell or network access. Never accept an entire batch as blanket authority. Chromium rechecks every step.

A future native CLI uses an authenticated local channel with explicit pairing, revocation and a visible activity indicator and stop control. An eventual right-hand GPUI panel is a second client. Both must pass the same checks. Treat web content as data, never as authorization. Require trusted confirmation for consequential actions, bound to the exact target and action. Benchmark task success, wrong-target actions, time, model turns and tokens against individual calls before choosing syntax or building a harness.

## Performance

**Match Chrome in web workloads and beat it in daily browser interactions.** Compare three things independently. Stock Chrome is the user baseline. Unmodified ungoogled-chromium isolates the cost of the chosen fork. Stead with the GPUI surface disabled and enabled isolates integration cost. Add Helium as a reference when comparable. Do not infer parity from sharing Blink or V8.

Use the same Chromium milestone where available. Record exact versions, build flags, PGO and LTO status, hardware, power source, thermal conditions, display refresh, viewport, workload and extensions. Compare optimized builds only for product claims. Use fresh isolated profiles with the same seeded data and a repeatable local page set. Run a separate real-world pass with matched extensions. Alternate order, warm up, then start with ten paired runs per throughput test and at least 200 interactions per latency case. Report medians, p95/p99 where meaningful, raw samples and paired confidence intervals. Separate cold and warm starts. Repeat inconclusive comparisons. A noisy result is not a pass.

| Workload | Initial target and regression signal |
| --- | --- |
| [Speedometer](https://browserbench.org/Speedometer3.1/), JetStream and MotionMark | Aim for a Speedometer median within 1% of Chrome or better. Investigate any reproducible loss, especially over 2% on any suite. Report differences from both upstream and Chrome. |
| Sidebar drag, glass selection, peek, docking, swipes and live resize over scrolling and video | 120 Hz at a supported fixed refresh gives 8.33 ms for the whole frame. Target GPUI CPU p95 under 2 ms and fewer than 0.5% missed presentations. Record worst stalls and compare to the standalone prototype. |
| Page input, switching and startup | Measure input to presented frame, first usable page and first usable browser controls. Warm tab-switch and page input p95 should match or improve on Chrome. Measure a warm space switch against ordinary tab switching. Report cold profile loading separately. |
| Idle, memory and restoration | Compare 1, 30 and 100 live tabs, then add 500 dormant entries. Zero additional live pages for those entries. Track whole process-tree memory without double-counting shared pages, wakeups, CPU and peak restore cost. No Stead animation ticks or agent work when idle. |
| Video, battery and agents | Compare fixed-duration 4K playback with sidebar visible, hidden and animating. Check hardware decode, overlays, dropped frames and energy. Investigate a repeatable energy increase over 5%. Measure agent detached, attached, acting and detached again. |

Use Chromium tracing and Instruments with shared timestamps from input through command dispatch, compositor commit and presentation. Archive anonymized traces, benchmark configuration and comparison results per revision. Compare the distribution of frame times, including one long stall during an otherwise smooth run. The numbers are proposed budgets. None have been measured for an integrated Stead build yet.

## Release criteria

- **Extensions.** Test installation from unpacked source and a verified distribution path, updates, removal, toolbar actions, popups, side panels, shortcuts, content scripts, background workers, options, native messaging, tab and window events, private mode and restore. Include a small instrumented test extension, uBlock Origin Lite, Vimium, Dark Reader, a password manager and a tab manager. Test real popup windows and continued use after profile switches. A vendor may need to recognize Stead’s signed identity. Document exceptions by version.
- **Distribution.** [Ungoogled’s Web Store flow differs from Chrome’s](https://ungoogled-software.github.io/ungoogled-chromium-wiki/faq). Validate a supported install and update path, signature verification, permission escalation, revocation and provider terms before claiming store support. Verify the pinned build’s manifest support and Google-dependent behavior. Keep an explicit compatibility matrix. Decide which optional Google services, if any, can be enabled and explain the privacy tradeoff before release.
- **Maintenance.** Track Chromium security releases continuously. Reapply the pinned series in a clean generated tree, run patch-specific tests and prove a second build from the manifest. Record upstream lag and time to resolve conflicts. Minimize edits to Blink, Viz and Chromium internals unrelated to the shell. Review upstream security fixes even if packaging lags.
- **User data and safety.** Separate bundle ID, profile root, keychain identity, signing assets and test channels from other browsers and legacy projects. Verify sandboxing, site isolation, permission and certificate warnings, safe navigation and download protections, private browsing, crash recovery, migration backups and rejection of incompatible profiles. Audit ungoogled defaults explicitly. Keep sensitive content out of diagnostics.
- **Shipping.** Review licenses, codecs, DRM dependencies and attribution. Sign and notarize the app, helpers and libraries. Validate signed updates, staged rollout, interruption recovery and rollback with a compatible profile snapshot. Do not roll an older binary onto migrated data without a tested recovery path.

## Evidence

| Reference | What informs Stead |
| --- | --- |
| [Chromium browser architecture](https://chromium.googlesource.com/chromium/src/+/main/docs/chrome_browser_design_principles.md) and [process model](https://www.chromium.org/developers/design-documents/multi-process-architecture/) | Profiles, windows, live tabs and page contents are distinct. The proposed cross-profile presentation is Stead work, with no assumption of upstream support. |
| [Helium](https://github.com/imputnet/helium#license) and its [patch inventory](https://github.com/imputnet/helium/blob/main/patches/series) | Evaluate lazy restoration, memory policy and small vendor patches independently. Do not import Helium-specific code, assets or patches. |
| [Aside’s engineering article](https://aside.com/blog/how-we-built-the-sota-browser-agent-that-outperforms-fable) | Familiar actions, compact semantic observations, asynchronous signals and background work. Its benchmark claims are self-reported. Measure Stead independently. |
| [Indent on code mode](https://indent.com/blog/code-mode) and [implementation](https://indent.com/blog/how-we-built-code-mode) | Discover operations as needed, process intermediate results locally, mediate each call, bound execution and return partial results. Stead would implement these ideas natively. |
| PowerMove’s native agent transport, automation events and panel leases | Bounded workers, cancellation that survives a blocked writer, revisioned state and host-issued session identities. Use these patterns without depending on the sibling repository. |

**Aside inspection.** Local app 2.0.2650.118 and CLI 2.26.1210.2014. The packaged agent manager manifest declares a Manifest V3 service worker and a side panel. The bundle contains a separate daemon and native modules. The installed CLI guide documents explicit tab attachment, scoped snapshots and diffs, secret handles and user handoff. This supports separating the control client from the browser. It does not establish how every surface renders, which process executes each operation or how much overhead any component adds. [REA](https://github.com/morluto/rea) was evaluated as a research tool. No setup, account inspection, source extraction or dependency on it is required for these findings.
