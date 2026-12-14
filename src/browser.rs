use std::{
    cell::Cell,
    collections::VecDeque,
    f32::consts::TAU,
    path::{Path, PathBuf},
    rc::Rc,
    time::Instant,
};

use gpui::{
    AnyElement, Bounds, BoxShadow, ClickEvent, Context, CursorStyle, DispatchPhase, EntityId,
    FocusHandle, FontWeight, Hsla, KeyDownEvent, MouseButton, MouseDownEvent, MouseMoveEvent,
    MouseUpEvent, Pixels, Point, ScrollDelta, ScrollWheelEvent, SharedString, TouchPhase,
    Transformation, Window, canvas, div, hsla, img, linear_color_stop, linear_gradient, point,
    prelude::*, px, radians, rgb, rgba, svg,
};

use crate::{
    elastic::ElasticScroll,
    glass::{self, Glass},
    motion::Spring,
};

// Geometry. The page card sits `INSET` inside the window's rounded corner, so
// its radius follows `inner = outer - padding` and the corners stay concentric.
const WINDOW_RADIUS: f32 = 16.;
const INSET: f32 = 8.;
const CARD_RADIUS: f32 = WINDOW_RADIUS - INSET;
/// The sidebar's width: resizable by dragging its edge, sticking (with a
/// haptic tick) at the limits and at the default. Where GPUI draws the
/// window's buttons, the toolbar keeps room for them beside its own.
const SIDEBAR_MIN: f32 = if glass::NATIVE_FRAME {
    200.
} else {
    crate::frame::RESERVED + TOOLBAR_BUTTONS
};
const SIDEBAR_DEFAULT: f32 = if SIDEBAR_MIN > 236. { SIDEBAR_MIN } else { 236. };
/// The toolbar's own buttons and the space right of them.
const TOOLBAR_BUTTONS: f32 = 120.;
const SIDEBAR_MAX: f32 = 360.;
/// How near the default a drag must come to stick to it.
const SIDEBAR_SNAP: f32 = 8.;
/// The grab area over the sidebar's edge.
const RESIZE_HANDLE: f32 = 8.;
/// Pinned tiles share a row evenly, at most this many to a row.
const PINNED_COLUMNS: usize = 3;
const PINNED_GAP: f32 = 6.;
const TILE_HEIGHT: f32 = 44.;
const TILE_STEP: f32 = TILE_HEIGHT + PINNED_GAP;
/// Space between the pinned tiles and the divider under them.
const GRID_BOTTOM: f32 = 10.;
const TOOLBAR_HEIGHT: f32 = 44.;
/// The command bar (Arc's): a pane of glass floating over the window, the
/// typed text on its top row (Chromium's field, at the rect reported for it)
/// and the suggestions under it.
const BAR_WIDTH: f32 = 640.;
const BAR_RADIUS: f32 = 22.;
const BAR_FIELD: f32 = 48.;
/// The text's left edge, past the search glyph, and its line's height.
const BAR_TEXT_LEFT: f32 = 52.;
const BAR_TEXT_HEIGHT: f32 = 24.;
/// Around the suggestions; their highlight's corners follow the bar's.
const BAR_PAD: f32 = 8.;
const SUGGESTION_HEIGHT: f32 = 38.;
/// Between rows, so neighbouring highlights never touch.
const SUGGESTION_GAP: f32 = 2.;
/// The site chip's height, and how long the glow's flare plays.
const BADGE_HEIGHT: f32 = 26.;
const STAMP_SECS: f32 = 0.9;
/// Opening eases in; closing gets out of the way faster.
const BAR_OPEN_OMEGA: f32 = 26.;
const BAR_CLOSE_OMEGA: f32 = 40.;
const ROW_HEIGHT: f32 = 36.;
const ROW_GAP: f32 = 2.;
const PITCH: f32 = ROW_HEIGHT + ROW_GAP;
/// Space above the first tab.
const LIST_TOP: f32 = 8.;
/// How close to the window's left edge the pointer brings the sidebar out,
/// and how far past its edge the pointer may stray before it slides away.
const PEEK_EDGE: f32 = 12.;
const PEEK_SLACK: f32 = 16.;
const ROW_RADIUS: f32 = 10.;
const TILE_RADIUS: f32 = 12.;
/// Long titles fade out over this width instead of ending in an ellipsis.
const TITLE_FADE: f32 = 24.;
/// What a title gives up while the close button shows over its end.
const CLOSE_ROOM: f32 = 22.;
/// Room the title leaves for a tab's speaker.
const AUDIO_ROOM: f32 = 24.;
const BAR_HEIGHT: f32 = 44.;
/// How far above the bottom bar tabs start to dissolve, and the top edge's band.
const BOTTOM_FADE: f32 = 60.;
const TOP_FADE: f32 = 32.;

// Dragging.
/// How far the pointer must travel before a press becomes a drag, so a
/// slightly shaky click still clicks.
const DRAG_THRESHOLD: f32 = 4.;
/// Tabs and tiles making way, landing, and reflowing: snappy, no overshoot.
const SLOT_OMEGA: f32 = 30.;
/// A dragged tab turning into a tile over the pinned grid, and back.
const MORPH_OMEGA: f32 = 32.;
/// A dropped item settling from lifted to flat.
const LIFT_OMEGA: f32 = 16.;
/// Dragging near the tab list's top or bottom scrolls it, up to this speed
/// (px/s) at the very edge.
const AUTOSCROLL_EDGE: f32 = 44.;
const AUTOSCROLL_SPEED: f32 = 1100.;
/// Lightness of a lifted item: opaque, so it reads above the rows it
/// passes over.
const LIFTED: f32 = 0.165;
const LIFTED_SELECTED: f32 = 0.205;
/// How far a dragged row gives sideways at most, however far it's pulled.
const ROW_GIVE: f32 = 8.;
/// How far past the sidebar a dragged tab goes before dropping it opens
/// it beside the page, in a split.
const SPLIT_EDGE: f32 = 40.;
// Swiping between spaces.
/// Fingers travel this far before a gesture picks an axis: across switches
/// spaces, along scrolls the tabs.
const AXIS_SLOP: f32 = 4.;
/// Across must beat along by this much, so a slightly slanted scroll still
/// scrolls.
const AXIS_BIAS: f32 = 1.15;
/// How far ahead a release's speed carries it (s), to decide where it lands:
/// a flick switches even from a short swipe, a slow release settles nearest.
const SWIPE_PROJECTION: f32 = 0.16;
/// The settle after release, carrying the fingers' speed.
const SWIPE_OMEGA: f32 = 21.;
/// Past the first or last space the strip resists, as UIScrollView's
/// rubber band does (`(1 - 1 / (x·c/d + 1))·d`).
const SWIPE_RUBBER: f32 = 0.55;
/// Pulled past the one space a turn may go, the strip gives at most this
/// much of a space: well short of halfway, so it can never turn a second.
const TURN_GIVE: f32 = 0.3;
/// The selection glass growing over shift-clicked tabs, or shrinking back.
const GLASS_OMEGA: f32 = 26.;

pub fn traffic_lights() -> Point<Pixels> {
    // Vertically centred in the sidebar's toolbar row.
    point(px(16.), px((TOOLBAR_HEIGHT - 14.) / 2.))
}

/// The sidebar and window ground: a neutral near-black (#161616), as in
/// Radian and Dia. The window paints it; GPUI only fades into it.
const GROUND: f32 = 0.086;
fn ground(alpha: f32) -> Hsla {
    hsla(0., 0., GROUND, alpha)
}
fn white(alpha: f32) -> Hsla {
    hsla(0., 0., 1., alpha)
}
fn black(alpha: f32) -> Hsla {
    hsla(0., 0., 0., alpha)
}
/// A space's color by the name Chromium gives it (Settings draws the same);
/// gray, the default, is plain white like the sidebar's other marks.
fn space_color(name: &str) -> Option<u32> {
    Some(match name {
        "green" => 0x0e8f5f,
        "blue" => 0x0a7cc2,
        "purple" => 0x6259b0,
        "yellow" => 0xd08c00,
        "pink" => 0xc85c78,
        "red" => 0xd9475a,
        "orange" => 0xd75a26,
        _ => return None,
    })
}

fn lerp(a: f32, b: f32, t: f32) -> f32 {
    a + (b - a) * t
}
/// A swell and a slow settle: 0 at `t` = 0, 1 at `peak` seconds, then easing
/// back toward 0. An impact's shape.
fn pulse(t: f32, peak: f32) -> f32 {
    if t <= 0. {
        0.
    } else {
        let u = t / peak;
        u * (1. - u).exp()
    }
}
/// RGB (0..1) as GPUI's hue, saturation and lightness.
fn hsl([r, g, b]: [f32; 3]) -> (f32, f32, f32) {
    let (max, min) = (r.max(g).max(b), r.min(g).min(b));
    let l = (max + min) / 2.;
    let d = max - min;
    if d == 0. {
        return (0., 0., l);
    }
    let s = d / (1. - (2. * l - 1.).abs());
    let h = if max == r {
        ((g - b) / d).rem_euclid(6.)
    } else if max == g {
        (b - r) / d + 2.
    } else {
        (r - g) / d + 4.
    } / 6.;
    (h, s, l)
}
/// How wide `text` sets in the window's font.
fn text_width(window: &Window, text: &str, size: f32, weight: FontWeight) -> f32 {
    let mut font = window.text_style().font();
    font.weight = weight;
    let run = gpui::TextRun {
        len: text.len(),
        font,
        color: white(1.),
        ..Default::default()
    };
    f32::from(window.text_system().layout_line(text, px(size), &[run]).width)
}
/// `d` passed through a soft limit: 1:1 at first, never past `limit`.
/// With `BLUE_TRACE` set, the time since launch (ms) to log trackpad input
/// and space turns at; otherwise `None`.
fn tracing() -> Option<f32> {
    static START: std::sync::OnceLock<Option<Instant>> = std::sync::OnceLock::new();
    START
        .get_or_init(|| std::env::var_os("BLUE_TRACE").map(|_| Instant::now()))
        .map(|start| start.elapsed().as_secs_f32() * 1000.)
}

macro_rules! trace {
    ($($arg:tt)*) => {
        if let Some(t) = tracing() {
            eprintln!("{t:9.1} {}", format!($($arg)*));
        }
    };
}

fn rubber_band(d: f32, limit: f32) -> f32 {
    limit * (d / limit).tanh()
}

/// Real tabs and their glow share a single GPU image. RenderImage equality
/// uses GPUI's image ID, so identical snapshots never compare pixel buffers.
#[derive(Clone, PartialEq)]
enum Favicon {
    Demo(PathBuf),
    #[cfg(target_os = "macos")]
    Live(std::sync::Arc<gpui::RenderImage>),
}

impl Favicon {
    fn image(&self) -> gpui::Img {
        match self {
            Self::Demo(path) => img(path.clone()),
            #[cfg(target_os = "macos")]
            Self::Live(image) => img(image.clone()),
        }
    }
}

/// A site the command bar searches, as its badge shows it.
#[derive(Clone)]
struct SiteBadge {
    name: SharedString,
    /// Its favicon's colour: hue, saturation, lightness. None for a grey one.
    accent: Option<(f32, f32, f32)>,
}

impl SiteBadge {
    #[cfg(target_os = "macos")]
    fn live(site: crate::engine::Site) -> Self {
        Self {
            name: site.name.into(),
            accent: site.accent.map(hsl),
        }
    }

    /// Its colour at `alpha` and at least `light` lightness (readable on the
    /// dark bar); a grey icon's is white.
    fn tint(&self, light: f32, alpha: f32) -> Hsla {
        match self.accent {
            Some((h, s, l)) => hsla(h, s, l.max(light), alpha),
            None => white(alpha),
        }
    }

    /// The chip's width: its name and padding.
    fn width(&self, window: &Window) -> f32 {
        (20. + text_width(window, &self.name, 13., FontWeight::SEMIBOLD)).ceil()
    }

    /// The chip's solid fill: the site's colour, dark enough for white text.
    fn fill(&self) -> Hsla {
        match self.accent {
            Some((h, s, l)) => hsla(h, s, l.clamp(0.36, 0.5), 1.),
            None => hsla(0., 0., 0.32, 1.),
        }
    }

    /// "Search YouTube" and its Tab key, on the field's right.
    fn hint_text(&self) -> SharedString {
        format!("Search {}", self.name).into()
    }

    fn hint_width(&self, window: &Window) -> f32 {
        (text_width(window, &self.hint_text(), 13., FontWeight::NORMAL)
            + 8.
            + text_width(window, "tab", 11., FontWeight::MEDIUM)
            + 12.)
            .ceil()
    }
}

/// One of the address field's suggestions.
struct SuggestionRow {
    /// "search", "history" (a past search), "url", "tab" (switch to it) or
    /// "setting" (opens Settings there).
    kind: SharedString,
    title: SharedString,
    detail: SharedString,
    /// What Enter does, shown on the highlighted row.
    hint: SharedString,
    icon: Option<Favicon>,
}

#[cfg(target_os = "macos")]
impl SuggestionRow {
    fn live(row: crate::engine::Suggestion) -> Self {
        Self {
            kind: row.kind.into(),
            title: row.title.into(),
            detail: row.detail.into(),
            hint: row.hint.into(),
            icon: row.favicon.map(Favicon::Live),
        }
    }
}

/// The list under the field: a hairline, then the rows, padded.
fn suggestions_height(rows: usize) -> f32 {
    if rows == 0 {
        0.
    } else {
        1. + BAR_PAD * 2. + rows as f32 * SUGGESTION_HEIGHT
            + (rows - 1) as f32 * SUGGESTION_GAP
    }
}

#[derive(Clone, PartialEq)]
struct Site {
    title: SharedString,
    host: SharedString,
    color: u32,
    loading: bool,
    /// Playing sound now or a moment ago, and muted: a speaker shows.
    audible: bool,
    muted: bool,
    /// Its split view's id, shared by both its tabs; 0 outside one.
    split: u64,
    icon: Option<Favicon>,
    /// Drawn in place of a favicon: a page of the browser's own with a
    /// meaning of its own, as a new split's pane.
    glyph: Option<&'static str>,
}

impl Site {
    #[cfg(target_os = "macos")]
    fn live(tab: crate::engine::Tab) -> Self {
        // Keep credentials out of the compact label. The focused editor
        // gets the full display URL directly from Chromium.
        let mut title = tab.title;
        let mut glyph = None;
        let host = match url::Url::parse(&tab.url) {
            Ok(url) => {
                // A page not loaded yet is titled with its address, as
                // Chromium formats it: the host reads better.
                let bare = |text: &str| {
                    let text = text.strip_prefix("https://").or_else(|| text.strip_prefix("http://")).unwrap_or(text);
                    text.trim_end_matches('/').to_owned()
                };
                if !url.username().is_empty()
                    || url.password().is_some()
                    || title == tab.url
                    || bare(&title) == bare(&tab.url)
                {
                    title.clear();
                }
                match (url.scheme(), url.host_str()) {
                    ("chrome", Some("newtab" | "new-tab-page")) => String::new(),
                    // A new split's pane, until a tab or an address fills it.
                    ("chrome", Some("tab-search.top-chrome"))
                        if url.path() == "/split_new_tab_page.html" =>
                    {
                        glyph = Some("split");
                        String::new()
                    }
                    ("http" | "https", Some(_)) => {
                        let host = &url[url::Position::BeforeHost..url::Position::AfterPort];
                        host.strip_prefix("www.").unwrap_or(host).to_owned()
                    }
                    // A local file reads as its name, as in the Finder.
                    ("file", _) => url
                        .to_file_path()
                        .ok()
                        .and_then(|path| Some(path.file_name()?.to_string_lossy().into_owned()))
                        .unwrap_or_else(|| "file:".into()),
                    (scheme, Some(host)) => format!("{scheme}://{host}"),
                    (scheme, None) => format!("{scheme}:"),
                }
            }
            Err(_) => String::new(),
        };
        if title.trim().is_empty() {
            title = if host.is_empty() {
                "New Tab".into()
            } else {
                host.clone()
            };
        }
        Self {
            title: title.into(),
            host: host.into(),
            color: 0x6b7280,
            icon: tab.favicon.filter(|_| glyph.is_none()).map(Favicon::Live),
            glyph,
            loading: tab.loading,
            audible: tab.audible,
            muted: tab.muted,
            split: tab.split,
        }
    }

    fn new(title: &str, host: &str, color: u32) -> Self {
        let icon = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("assets/favicons")
            .join(format!("{host}.png"));
        Self {
            title: title.to_owned().into(),
            host: host.to_owned().into(),
            color,
            loading: false,
            audible: false,
            muted: false,
            split: 0,
            icon: (!host.is_empty() && icon.exists()).then_some(Favicon::Demo(icon)),
            glyph: None,
        }
    }

    /// Dark artwork on a transparent ground disappears on the sidebar, so it
    /// gets a light tile, as browsers do for such favicons.
    fn needs_backing(&self) -> bool {
        matches!(self.host.as_ref(), "doc.rust-lang.org" | "zed.dev")
    }
}

type Id = u64;

/// A tab or a pinned tile. Its identity survives reordering, pinning and
/// unpinning, so selection and hover follow it.
struct Item {
    id: Id,
    site: Site,
    /// Where it is drawn, in slots (the row for a tab; the column and row
    /// for a tile), so a reflow at any sidebar width keeps its place.
    /// Springs: making way and landing glide.
    x: Spring,
    y: Spring,
    /// 1 just dropped (still lifted), settling to 0.
    lift: Spring,
    /// 0 just opened, rising to 1.
    appear: Spring,
}

impl Item {
    fn new(id: Id, site: Site) -> Self {
        Self {
            id,
            site,
            x: Spring::new(0., SLOT_OMEGA),
            y: Spring::new(0., SLOT_OMEGA),
            lift: Spring::new(0., LIFT_OMEGA),
            appear: Spring::new(1., 22.),
        }
    }

    fn step(&mut self, dt: f32) -> bool {
        // `|`, not `||`: every spring steps.
        self.x.step(dt) | self.y.step(dt) | self.lift.step(dt) | self.appear.step(dt)
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Zone {
    Pinned,
    Tabs,
}

/// A place in a list: `index` counts the list without the dragged item.
#[derive(Clone, Copy, PartialEq, Debug)]
struct Target {
    zone: Zone,
    index: usize,
}

/// A press on a tab or tile, which becomes a drag once the pointer travels.
#[derive(Clone, Copy)]
struct Drag {
    id: Id,
    origin: Target,
    target: Target,
    press: (f32, f32),
    pointer: (f32, f32),
    /// Where in the item the pointer holds it (fractions of its size), so
    /// it stays under the same spot as the item changes shape.
    grab: (f32, f32),
    active: bool,
    /// 0 a tab's row, 1 a tile.
    morph: Spring,
    /// Rising from 0 as it lifts off, so it rises rather than pops.
    lift: Spring,
    /// A split view's other tab, lifted with it: its id, and whether it is
    /// the upper of the two. A split stays a pair of rows; it never pins.
    pair: Option<(Id, bool)>,
}

impl Drag {
    fn partner(&self) -> Option<Id> {
        self.pair.map(|(id, _)| id)
    }

    fn holds(&self, id: Id) -> bool {
        self.id == id || self.partner() == Some(id)
    }
}

/// A rectangle in window coordinates.
#[derive(Clone, Copy)]
struct Rect {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
}

/// The pinned tiles' geometry: `columns` tiles share the sidebar's row.
/// Between whole numbers while it springs, so tiles widen and narrow as
/// pins come and go.
#[derive(Clone, Copy)]
struct Grid {
    tile: f32,
}

impl Grid {
    fn new(sidebar_width: f32, columns: f32) -> Self {
        let inner = sidebar_width - INSET * 2.;
        let columns = columns.max(1.);
        Self {
            tile: (inner - PINNED_GAP * (columns - 1.)) / columns,
        }
    }

    fn step_x(self) -> f32 {
        self.tile + PINNED_GAP
    }
}

/// How many of `count` pinned tiles share a row: one fills it, two halve
/// it, three or more take thirds.
fn pinned_columns(count: usize) -> usize {
    count.clamp(1, PINNED_COLUMNS)
}

/// The column and row of the `index`th tile, `columns` to a row.
fn tile_slot(index: usize, columns: usize) -> (f32, f32) {
    ((index % columns) as f32, (index / columns) as f32)
}

/// The tab list's height with the New Tab row at `slot`: room below it for
/// the bottom bar.
fn list_height(slot: f32) -> f32 {
    row_top(slot) + ROW_HEIGHT + BAR_HEIGHT + 8.
}

fn grid_height(rows: f32) -> f32 {
    (rows * TILE_STEP - PINNED_GAP).max(0.)
}

fn row_top(slot: f32) -> f32 {
    LIST_TOP + slot * PITCH
}

#[derive(Clone, Copy, PartialEq)]
enum Detent {
    Min,
    Default,
    Max,
}

#[derive(Clone, Copy, PartialEq)]
enum Row {
    Tab(Id),
    NewTab,
}

/// A space's tabs while another space is shown, and its place in them.
struct Space {
    /// Chromium's id for it; empty in the prototype.
    id: String,
    /// Shown over its dot.
    name: SharedString,
    /// Its dot's color: one of `space_color`'s names.
    color: SharedString,
    tabs: Vec<Item>,
    selection: Option<Id>,
    scroll: f32,
}

impl Space {
    fn new(tabs: Vec<Item>) -> Self {
        Self {
            id: String::new(),
            name: SharedString::default(),
            color: SharedString::default(),
            selection: tabs.first().map(|item| item.id),
            tabs,
            scroll: 0.,
        }
    }

    fn with_id(id: String) -> Self {
        Self {
            id,
            ..Self::new(Vec::new())
        }
    }
}

/// A two-finger gesture over the sidebar: undecided for its first few
/// points, then a swipe across spaces or a scroll of the tabs.
#[derive(Clone, Copy, PartialEq)]
enum Axis {
    Undecided { x: f32, y: f32 },
    Across,
    Along,
}

struct Swipe {
    axis: Axis,
    /// Where the fingers hold the strip (in spaces), before the rubber band.
    raw: f32,
    /// The spaces it may end on: the one it turns from and its neighbours.
    range: (f32, f32),
    /// Recent travel (spaces) for the release speed.
    samples: VecDeque<(Instant, f32)>,
    /// Over the tab list when it began, so scrolling along applies.
    over_list: bool,
    /// The fingers have lifted; what follows is AppKit's momentum.
    lifted: bool,
}

/// Past the strip's end by `over` (px), drawn this far: 1:1 at first,
/// tiring towards `size`.
fn rubber_band_end(over: f32, size: f32) -> f32 {
    (1. - 1. / (over * SWIPE_RUBBER / size + 1.)) * size
}

/// The inverse: how far past the end the fingers are, for a drawn `r`.
fn unrubber_band_end(r: f32, size: f32) -> f32 {
    let r = r.min(size * 0.999);
    (1. / (1. - r / size) - 1.) * size / SWIPE_RUBBER
}

pub struct Browser {
    #[cfg(target_os = "macos")]
    session: Option<crate::engine::Session>,
    can_go_back: bool,
    can_go_forward: bool,
    insecure: bool,
    /// The extensions menu is open from the address row's button, and was
    /// open when the button was last pressed: that click closes it, so it
    /// must not open it again.
    extensions_menu: bool,
    extensions_dismiss: bool,
    /// The window browses privately: the address row says so.
    private: bool,
    /// The active tab is a search engine's results: its name and the query.
    query: Option<(SharedString, SharedString)>,
    /// Editing the address field (Chromium's text field sits over ours), its
    /// suggestions (kept while they close) and the highlighted one.
    editing: bool,
    suggestions: Vec<SuggestionRow>,
    highlighted: Option<usize>,
    /// The command bar open (1) or closed (0), and its list's height.
    panel_t: Spring,
    panel_h: Spring,
    /// Where Chromium was last told the bar is ("" for nowhere).
    panel_sent: String,
    /// Chromium has the sidebar's surface out over the page, for a tab
    /// dragged there to show where it would open in a split.
    split_preview: bool,
    /// Where that tab would open: Some(true) the page's left half, else its
    /// right. None while it is over the sidebar.
    split_drop: Option<bool>,
    /// The bar's text (drawn by the shell only while it fades out), whether
    /// it opens a new tab, and how far the surface reaches left of the window.
    bar_text: SharedString,
    bar_new_tab: bool,
    bar_inset: f32,
    bar_glass: Option<Rc<Glass>>,
    /// The highlight: one pane gliding from row to row (its row, fractional
    /// while it moves) and how much of it shows.
    glide_y: Spring,
    glide_alpha: Spring,
    /// Site search: the site searched (kept while its badge leaves), whether
    /// it still is, how much its badge shows and when the badge stamped down;
    /// then the site Tab would search, likewise.
    site: Option<SiteBadge>,
    site_on: bool,
    site_t: Spring,
    site_stamp: Option<Instant>,
    tab_hint: Option<SiteBadge>,
    tab_hint_on: bool,
    hint_t: Spring,
    /// Chromium keeps a single tab strip per window. Space lists are projections
    /// of that order; use native indices for moves across interleaved spaces.
    strip_order: Vec<Id>,
    /// Chromium may activate a tab before the first sidebar layout.
    reveal_active: bool,
    focus: FocusHandle,
    next_id: Id,
    pinned: Vec<Item>,
    /// The shown space's tabs; the others wait in `spaces`.
    tabs: Vec<Item>,
    spaces: Vec<Space>,
    space: usize,
    /// The space Chromium last said it shows: followed when it changes.
    reported_space: String,
    /// The spaces side by side, one sidebar wide each, and where the view
    /// is along them (in spaces). Fingers drag it; a release or a click
    /// springs it to a space; whichever space is mostly in view is current.
    strip: Spring,
    swipe: Option<Swipe>,
    /// The space the latest swipe turns from: the strip shows no further
    /// than its neighbours.
    turn_from: Option<usize>,
    /// Glass under the selected tab of the space sliding in beside.
    peer_glass: Option<Rc<Glass>>,
    selection: Option<Id>,
    /// Shift-clicked: the other end of a run of selected tabs, from
    /// `selection` (which stays the one shown) to here.
    extent: Option<Id>,
    /// Recently closed tabs and where they were, for reopening.
    closed: Vec<(Site, usize)>,
    scroll: ElasticScroll,
    /// The scroll offset drawn in the last frame.
    offset: f32,
    /// Heights measured during the last layout: the tab viewport and its content.
    viewport: Rc<Cell<f32>>,
    content: Rc<Cell<f32>>,
    /// The tab viewport's and pinned grid's window bounds in the last layout.
    viewport_bounds: Rc<Cell<Bounds<Pixels>>>,
    grid_bounds: Rc<Cell<Bounds<Pixels>>>,
    /// The extensions button's window bounds: the extensions menu and
    /// extension popups hang from it.
    extensions_bounds: Rc<Cell<Bounds<Pixels>>>,
    /// The pinned grid's height, in rows, and how many tiles share a row:
    /// both glide as tiles come and go.
    grid_rows: Spring,
    grid_columns: Spring,
    /// The New Tab row's slot, gliding as tabs come and go.
    new_tab_y: Spring,
    /// Liquid glass under the selected tab and the selected pinned tile.
    tab_glass: Option<Rc<Glass>>,
    tile_glass: Option<Rc<Glass>>,
    glass_installed: bool,
    /// The row under the pointer: it shows its close button and its title
    /// makes room for it. Kept here because the title's width changes, and
    /// GPUI's hover styles don't lay out again.
    hovered_row: Option<Row>,
    /// The selected tabs' glass rides on them, one pane from the first to
    /// the last. Growing or shrinking over tabs it already covers, its
    /// edges spring from where they were by these offsets, decaying to 0;
    /// anywhere else it is simply there.
    glass_top: Spring,
    glass_bottom: Spring,
    /// The first and last tabs the glass covers, and its top and bottom
    /// last frame.
    glass_for: Option<(Id, Id)>,
    glass_at: Option<(f32, f32)>,
    drag: Option<Drag>,
    /// A drag just ended: the click its release makes is not a click.
    just_dragged: bool,
    /// Docked, or away; while away, the pointer at the left edge brings it
    /// back over the page (`peeking`), laid out exactly as docked, and the
    /// page doesn't move.
    sidebar_open: bool,
    peeking: bool,
    sidebar_width: f32,
    /// While dragging the sidebar's edge: where the drag began and the width
    /// then, and the limit or default it is stuck to, if any.
    resize: Option<(f32, f32)>,
    resize_detent: Option<Detent>,
    /// How much room the page leaves the sidebar (1 docked, 0 away)...
    room_t: Spring,
    /// ...and how far out the sidebar itself is (1 in place, 0 off the left
    /// edge). They differ while peeking, and while a peek is pinned.
    shown_t: Spring,
    /// Moved with the sidebar while it is away or on its way.
    traffic_lights: Option<glass::TrafficLights>,
    /// The reload arrow's turns.
    reload_turn: Spring,
    last_frame: Instant,
    animating: bool,
    /// Ends a drag or resize when the window loses focus mid-gesture.
    _activation: Option<gpui::Subscription>,
}

#[cfg(target_os = "macos")]
impl Browser {
    pub fn connect(&mut self, session: crate::engine::Session, cx: &mut Context<Self>) {
        // Connect before mounting. A caller switching from the prototype
        // must not reuse its synthetic IDs, history or selection.
        self.pinned.clear();
        self.tabs.clear();
        self.spaces.truncate(1);
        self.space = 0;
        self.reported_space.clear();
        self.selection = None;
        self.session = Some(session);
        self.layout_slots();
        self.settle();
        cx.notify();
    }

    /// Takes Chromium's list of spaces: their order, names and icons. Each
    /// keeps its tabs, scroll and selection by id. The shown one stays shown
    /// wherever it moves to, unless Chromium turns to another or it is gone.
    fn reconcile_spaces(&mut self, listed: &[crate::engine::SpaceInfo], shown: &str) -> bool {
        let current = self.spaces[self.space].id.clone();
        let before: Vec<String> = self.spaces.iter().map(|space| space.id.clone()).collect();
        let old_index = self.space;
        let mut old: Vec<Option<Space>> =
            std::mem::take(&mut self.spaces).into_iter().map(Some).collect();
        let mut take = |id: &str| {
            old.iter_mut()
                .find(|space| space.as_ref().is_some_and(|space| space.id == id))
                .and_then(Option::take)
                .unwrap_or_else(|| Space::with_id(id.to_owned()))
        };
        let spaces: Vec<Space> = listed
            .iter()
            .map(|info| {
                let mut space = take(&info.id);
                space.name = info.name.clone().into();
                space.color = info.color.clone().into();
                space
            })
            .collect();
        self.spaces = spaces;
        let changed = self.spaces.iter().map(|space| &space.id).ne(before.iter());

        trace!(
            "spaces {:?} shown {shown}",
            listed.iter().map(|space| &space.name).collect::<Vec<_>>()
        );
        let followed = shown != self.reported_space;
        self.reported_space = shown.to_owned();
        let from = self.spaces.iter().position(|space| space.id == current);
        let to = followed
            .then(|| self.spaces.iter().position(|space| space.id == shown))
            .flatten()
            .or(from)
            .or_else(|| self.spaces.iter().position(|space| space.id == shown))
            .unwrap_or(0);
        match from {
            Some(from) => {
                self.space = from;
                self.enter_space(to);
            }
            None => {
                // The shown space is gone; its tabs are sorted anew.
                self.space = to;
                self.load_space(to);
            }
        }
        let moved = self.space != old_index || from.is_none() || from != Some(to);
        if moved {
            self.strip.snap(self.space as f32);
            self.turn_from = None;
            self.swipe = None;
        }
        changed || moved
    }

    pub fn sync_tabs(&mut self, mut snapshot: crate::engine::Snapshot, cx: &mut Context<Self>) {
        if self.session.is_none() {
            return;
        }
        let mut changed = self.insecure != snapshot.insecure
            || self.extensions_menu != snapshot.extensions_menu
            || self.private != snapshot.private
            || self.can_go_back != snapshot.can_go_back
            || self.can_go_forward != snapshot.can_go_forward;
        let query = snapshot
            .query
            .take()
            .map(|query| (query.engine.into(), query.terms.into()));
        if query != self.query {
            self.query = query;
            changed = true;
        }
        if let Some(omnibox) = snapshot.omnibox.take() {
            self.suggestions = omnibox
                .suggestions
                .into_iter()
                .map(SuggestionRow::live)
                .collect();
            self.highlighted = usize::try_from(omnibox.selected).ok();
            self.bar_text = omnibox.text.into();
            self.bar_new_tab = omnibox.new_tab;
            self.bar_inset = omnibox.inset.max(0.);
            match omnibox.site.map(SiteBadge::live) {
                Some(site) => {
                    // Tabbed in: the chip fades in and the glow flares.
                    if !self.site_on {
                        self.site_on = true;
                        self.site_stamp = Some(Instant::now());
                    }
                    self.site = Some(site);
                }
                None => {
                    self.site_on = false;
                    self.site_stamp = None;
                }
            }
            self.tab_hint_on = omnibox.tab_hint.is_some();
            if let Some(hint) = omnibox.tab_hint.map(SiteBadge::live) {
                self.tab_hint = Some(hint);
            }
            // Opening from closed, the list starts at its size; it only
            // glides as results come and go.
            if !self.editing && self.panel_t.value < 0.01 {
                self.panel_h.snap(suggestions_height(self.suggestions.len()));
            }
            self.editing = true;
            changed = true;
        } else if self.editing {
            self.editing = false;
            self.highlighted = None;
            self.site_on = false;
            self.site_stamp = None;
            self.tab_hint_on = false;
            changed = true;
        }
        self.insecure = snapshot.insecure;
        self.extensions_menu = snapshot.extensions_menu;
        self.private = snapshot.private;
        self.can_go_back = snapshot.can_go_back;
        self.can_go_forward = snapshot.can_go_forward;
        let was_empty = self.tabs.is_empty() && self.pinned.is_empty();
        self.strip_order.clear();
        self.strip_order
            .extend(snapshot.tabs.iter().map(|tab| tab.id));
        if !snapshot.spaces.is_empty() {
            changed |= self.reconcile_spaces(&snapshot.spaces, &snapshot.space);
        }
        let by_id = !snapshot.spaces.is_empty();
        let incoming = if self.spaces.len() == 1 {
            snapshot.tabs
        } else {
            let (visible, peers) = if by_id {
                partition_by_space(&self.spaces, self.space, snapshot.tabs)
            } else {
                partition_tabs(&self.spaces, self.space, snapshot.tabs)
            };
            for (ix, tabs) in peers.into_iter().enumerate() {
                if ix == self.space {
                    continue;
                }
                let space = &mut self.spaces[ix];
                if reconcile_tabs(&mut Vec::new(), &mut space.tabs, tabs) {
                    changed = true;
                    for (slot, item) in space.tabs.iter_mut().enumerate() {
                        item.y.snap(slot as f32);
                    }
                    if !space.selection.is_some_and(|id| {
                        space
                            .tabs
                            .iter()
                            .chain(&self.pinned)
                            .any(|item| item.id == id)
                    }) {
                        space.selection = space.tabs.first().map(|item| item.id);
                    }
                }
            }
            visible
        };
        changed |= reconcile_tabs(&mut self.pinned, &mut self.tabs, incoming);
        // An extension or a Chromium keyboard shortcut can activate a tab
        // outside this space. Follow the real selection without moving it.
        if let Some(owner) = self
            .spaces
            .iter()
            .position(|space| space.tabs.iter().any(|item| item.id == snapshot.active))
        {
            self.strip.snap(owner as f32);
            self.turn_from = None;
            self.swipe = None;
            self.enter_space(owner);
            changed = true;
        }
        let active = self.find(snapshot.active);
        let selection = active.map(|_| snapshot.active);
        if selection != self.selection {
            changed = true;
            self.selection = selection;
            self.extent = None;
            self.reveal_active = matches!(active, Some((Zone::Tabs, _)));
        }
        // Selection-only notifications can arrive without any tab changing.
        // Reconcile the glass even if the active page stayed put.
        let extent = live_extent(&self.tabs, snapshot.active, &snapshot.selected);
        if self.extent != extent {
            self.extent = extent;
            changed = true;
        }
        if !changed {
            return;
        }
        if let Some(Row::Tab(id)) = self.hovered_row
            && !matches!(self.find(id), Some((Zone::Tabs, _)))
        {
            self.hovered_row = None;
        }
        // The tab strip can change underneath a held mouse, including
        // removal or pinning of the very tab being dragged.
        if let Some(mut drag) = self.drag {
            match self.find(drag.id) {
                Some((zone, index)) if zone == drag.origin.zone => {
                    // A split's pair stays one, or the drag ends.
                    let pair = drag.pair.map(|(partner, _)| match self.find(partner) {
                        Some((Zone::Tabs, other)) if other.abs_diff(index) == 1 => {
                            Some((partner, other < index))
                        }
                        _ => None,
                    });
                    if pair == Some(None) {
                        self.drag = None;
                        self.just_dragged = true;
                        self.end_split_preview(drag.id);
                    } else {
                        drag.pair = pair.flatten();
                        drag.origin.index =
                            index - usize::from(drag.pair.is_some_and(|(_, above)| above));
                        self.drag = Some(drag);
                    }
                }
                _ => {
                    self.drag = None;
                    self.just_dragged = true;
                    self.end_split_preview(drag.id);
                }
            }
        }
        if was_empty {
            self.layout_slots();
            self.settle();
        }
        cx.notify();
    }
}

/// A glass pane represents one contiguous range in the current space.
/// Chromium reports selection in strip order, even for an upward shift-click.
#[cfg(target_os = "macos")]
fn live_extent(tabs: &[Item], active: Id, selected: &[Id]) -> Option<Id> {
    let [first, .., last] = selected else {
        return None;
    };
    let other = if *first == active {
        *last
    } else if *last == active {
        *first
    } else {
        return None;
    };
    let start = tabs.iter().position(|tab| tab.id == *first)?;
    tabs[start..]
        .iter()
        .take(selected.len())
        .map(|tab| tab.id)
        .eq(selected.iter().copied())
        .then_some(other)
}

/// Chromium's spaces: each tab names its own. Pins, and tabs of a space not
/// (yet) listed, show in the current one.
#[cfg(target_os = "macos")]
fn partition_by_space(
    spaces: &[Space],
    current: usize,
    incoming: Vec<crate::engine::Tab>,
) -> (Vec<crate::engine::Tab>, Vec<Vec<crate::engine::Tab>>) {
    let mut peers: Vec<Vec<_>> = (0..spaces.len()).map(|_| Vec::new()).collect();
    let mut visible = Vec::new();
    for tab in incoming {
        match spaces.iter().position(|space| space.id == tab.space) {
            Some(ix) if !tab.pinned && ix != current => peers[ix].push(tab),
            _ => visible.push(tab),
        }
    }
    (visible, peers)
}

/// The active space's items are held by Browser, not duplicated in spaces.
/// A new unpinned tab belongs there. Pins are shared by every space.
#[cfg(target_os = "macos")]
fn partition_tabs(
    spaces: &[Space],
    current: usize,
    incoming: Vec<crate::engine::Tab>,
) -> (Vec<crate::engine::Tab>, Vec<Vec<crate::engine::Tab>>) {
    let owners: std::collections::HashMap<Id, usize> = spaces
        .iter()
        .enumerate()
        .filter(|(ix, _)| *ix != current)
        .flat_map(|(ix, space)| space.tabs.iter().map(move |item| (item.id, ix)))
        .collect();
    let mut peers: Vec<Vec<_>> = (0..spaces.len()).map(|_| Vec::new()).collect();
    let mut visible = Vec::new();
    for tab in incoming {
        if !tab.pinned
            && let Some(&ix) = owners.get(&tab.id)
        {
            peers[ix].push(tab);
        } else {
            visible.push(tab);
        }
    }
    (visible, peers)
}

/// Chromium owns the order and lifetime. Retain each item's actual springs
/// by tab ID, even when a page requests a new tab or an extension reorders.
#[cfg(target_os = "macos")]
fn reconcile_tabs(
    pinned: &mut Vec<Item>,
    tabs: &mut Vec<Item>,
    incoming: Vec<crate::engine::Tab>,
) -> bool {
    let same_order = pinned
        .iter()
        .map(|item| (item.id, true))
        .chain(tabs.iter().map(|item| (item.id, false)))
        .eq(incoming.iter().map(|tab| (tab.id, tab.pinned)));
    if same_order {
        let mut changed = false;
        for (item, tab) in pinned.iter_mut().chain(tabs).zip(incoming) {
            let site = Site::live(tab);
            if item.site != site {
                item.site = site;
                changed = true;
            }
        }
        return changed;
    }

    let initial = tabs.is_empty() && pinned.is_empty();
    let columns = pinned_columns(incoming.iter().filter(|tab| tab.pinned).count());
    let mut previous: std::collections::HashMap<_, _> = pinned
        .drain(..)
        .map(|item| (item.id, (true, item)))
        .chain(tabs.drain(..).map(|item| (item.id, (false, item))))
        .collect();
    for tab in incoming {
        let (id, pin) = (tab.id, tab.pinned);
        let site = Site::live(tab);
        let list = if pin { &mut *pinned } else { &mut *tabs };
        let (mut item, place) = match previous.remove(&id) {
            Some((was_pinned, mut item)) => {
                item.site = site;
                (item, was_pinned != pin)
            }
            None => {
                let mut item = Item::new(id, site);
                if !initial && !pin {
                    item.appear.snap(0.);
                    item.appear.set(1.);
                }
                (item, true)
            }
        };
        if place {
            let (x, y) = if pin {
                tile_slot(list.len(), columns)
            } else {
                (0., list.len() as f32)
            };
            item.x.snap(x);
            item.y.snap(y);
        }
        list.push(item);
    }
    true
}

impl Browser {
    pub fn new(cx: &mut Context<Self>) -> Self {
        let mut next_id = 0;
        let mut items = |sites: Vec<Site>| -> Vec<Item> {
            sites
                .into_iter()
                .map(|site| {
                    next_id += 1;
                    Item::new(next_id, site)
                })
                .collect()
        };
        let pinned = items(vec![
            Site::new("Gmail", "mail.google.com", 0xea4335),
            Site::new("Calendar", "calendar.google.com", 0x4285f4),
            Site::new("Linear", "linear.app", 0x5e6ad2),
            Site::new("Figma", "figma.com", 0xa259ff),
            Site::new("YouTube", "youtube.com", 0xff0033),
            Site::new("GitHub", "github.com", 0x8b949e),
        ]);
        let tabs = items(vec![
            Site::new("zen-browser/desktop", "github.com", 0x8b949e),
            Site::new("GPUI CE", "gpui-ce.github.io", 0x3b82f6),
            Site::new("The Browser Company", "thebrowser.company", 0xf43f5e),
            Site::new("Hacker News", "news.ycombinator.com", 0xff6600),
            Site::new(
                "Liquid Glass – Apple Developer",
                "developer.apple.com",
                0x9ca3af,
            ),
            Site::new("expo-progressive-blur", "github.com", 0x8b949e),
            Site::new("Figma – Browser explorations", "figma.com", 0xa259ff),
            Site::new("Rust std::time", "doc.rust-lang.org", 0xdea584),
            Site::new("Things I want to read", "notion.so", 0x9ca3af),
            Site::new("Vercel Dashboard", "vercel.com", 0x6b7280),
            Site::new(
                "NSScrollView | Apple Developer",
                "developer.apple.com",
                0x9ca3af,
            ),
            Site::new("Raycast Store", "raycast.com", 0xff6363),
            Site::new("Linear – Inbox", "linear.app", 0x5e6ad2),
            Site::new("Zed – Releases", "zed.dev", 0x0751cf),
            Site::new(
                "Apple Human Interface Guidelines",
                "developer.apple.com",
                0x9ca3af,
            ),
            Site::new("crates.io: gpui-ce", "crates.io", 0xf5a623),
            Site::new("Stripe Docs", "docs.stripe.com", 0x635bff),
            Site::new("Gmail – Inbox (12)", "mail.google.com", 0xea4335),
        ]);
        let personal = items(vec![
            Site::new("YouTube", "youtube.com", 0xff0033),
            Site::new("Arc Max", "arc.net", 0xfd5a5a),
            Site::new("Wikipedia – Liquid crystal", "en.wikipedia.org", 0x9ca3af),
            Site::new("Things I want to read", "notion.so", 0x9ca3af),
        ]);
        let reading = items(vec![
            Site::new("Hacker News", "news.ycombinator.com", 0xff6600),
            Site::new("Rust std::time", "doc.rust-lang.org", 0xdea584),
            Site::new(
                "Apple Human Interface Guidelines",
                "developer.apple.com",
                0x9ca3af,
            ),
        ]);
        let mut browser = Self::empty(cx);
        browser.next_id = next_id;
        browser.pinned = pinned;
        browser.selection = tabs.first().map(|item| item.id);
        browser.tabs = tabs;
        browser.spaces.push(Space::new(personal));
        browser.spaces.push(Space::new(reading));
        // Everything starts in place, not gliding in.
        browser.layout_slots();
        browser.settle();
        for space in &mut browser.spaces {
            for (slot, item) in space.tabs.iter_mut().enumerate() {
                item.y.snap(slot as f32);
            }
        }
        browser
    }

    /// A fresh window for a live session. No demo tabs or filesystem probes.
    pub fn empty(cx: &mut Context<Self>) -> Self {
        Self {
            #[cfg(target_os = "macos")]
            session: None,
            can_go_back: false,
            can_go_forward: false,
            insecure: false,
            extensions_menu: false,
            extensions_dismiss: false,
            private: false,
            query: None,
            editing: false,
            suggestions: Vec::new(),
            highlighted: None,
            panel_t: Spring::new(0., BAR_OPEN_OMEGA).with_rest(0.002),
            panel_h: Spring::new(0., 32.).with_rest(0.1),
            panel_sent: String::new(),
            split_preview: false,
            split_drop: None,
            bar_text: SharedString::default(),
            bar_new_tab: false,
            bar_inset: 0.,
            bar_glass: None,
            glide_y: Spring::new(0., 38.).with_rest(0.001),
            glide_alpha: Spring::new(0., 30.),
            site: None,
            site_on: false,
            site_t: Spring::new(0., 30.),
            site_stamp: None,
            tab_hint: None,
            tab_hint_on: false,
            hint_t: Spring::new(0., 30.),
            strip_order: Vec::new(),
            reveal_active: false,
            focus: cx.focus_handle(),
            next_id: 0,
            pinned: Vec::new(),
            tabs: Vec::new(),
            spaces: vec![Space::new(Vec::new())],
            space: 0,
            reported_space: String::new(),
            strip: Spring::new(0., SWIPE_OMEGA).with_rest(0.0004),
            swipe: None,
            turn_from: None,
            peer_glass: None,
            selection: None,
            extent: None,
            closed: Vec::new(),
            scroll: ElasticScroll::default(),
            offset: 0.,
            viewport: Rc::default(),
            content: Rc::default(),
            viewport_bounds: Rc::default(),
            grid_bounds: Rc::default(),
            extensions_bounds: Rc::default(),
            grid_rows: Spring::new(0., SLOT_OMEGA),
            grid_columns: Spring::new(1., SLOT_OMEGA),
            new_tab_y: Spring::new(0., SLOT_OMEGA),
            tab_glass: None,
            tile_glass: None,
            glass_installed: false,
            hovered_row: None,
            glass_top: Spring::new(0., GLASS_OMEGA),
            glass_bottom: Spring::new(0., GLASS_OMEGA),
            glass_for: None,
            glass_at: None,
            drag: None,
            just_dragged: false,
            sidebar_open: true,
            peeking: false,
            sidebar_width: SIDEBAR_DEFAULT,
            resize: None,
            resize_detent: None,
            room_t: Spring::new(1., 22.),
            shown_t: Spring::new(1., 30.),
            traffic_lights: None,
            reload_turn: Spring::new(0., 13.),
            last_frame: Instant::now(),
            animating: false,
            _activation: None,
        }
    }

    fn hosted(&self) -> bool {
        #[cfg(target_os = "macos")]
        return self.session.is_some();
        #[cfg(not(target_os = "macos"))]
        false
    }

    /// Returns whether Chromium owns this action. Commands are requests,
    /// never evidence that navigation, activation or a close succeeded.
    fn command(&self, action: &str, id: Id, value: &str) -> bool {
        #[cfg(target_os = "macos")]
        if let Some(session) = &self.session {
            session.command(action, id, value);
            return true;
        }
        #[cfg(not(target_os = "macos"))]
        let _ = (action, id, value);
        false
    }

    /// The address field, for the selected tab; in an empty space, for a
    /// new one.
    fn edit_address(&self) {
        if self.selection.is_some() {
            self.active_command("omnibox", "");
        } else {
            self.command("omnibox", 0, "new-tab");
        }
    }

    fn active_command(&self, action: &str, value: &str) {
        if let Some(id) = self.selection {
            self.command(action, id, value);
        }
    }

    /// A deterministic snapshot for comparing scripted runs across hosts.
    pub(crate) fn script_state(&self) -> String {
        let ids = |items: &[Item]| items.iter().map(|item| item.id).collect::<Vec<_>>();
        format!(
            "space={} selection={:?} extent={:?} pinned={:?} tabs={:?} width={} settled={}",
            self.space,
            self.selection,
            self.extent,
            ids(&self.pinned),
            ids(&self.tabs),
            self.sidebar_width,
            !self.animating
        )
    }

    fn new_item(&mut self, site: Site) -> Item {
        self.next_id += 1;
        Item::new(self.next_id, site)
    }

    /// Jumps every slot spring to its target.
    fn settle(&mut self) {
        for item in self.pinned.iter_mut().chain(&mut self.tabs) {
            item.x.snap(item.x.target());
            item.y.snap(item.y.target());
        }
        self.grid_rows.snap(self.grid_rows.target());
        self.grid_columns.snap(self.grid_columns.target());
        self.new_tab_y.snap(self.new_tab_y.target());
    }

    fn find(&self, id: Id) -> Option<(Zone, usize)> {
        if let Some(ix) = self.pinned.iter().position(|item| item.id == id) {
            return Some((Zone::Pinned, ix));
        }
        self.tabs
            .iter()
            .position(|item| item.id == id)
            .map(|ix| (Zone::Tabs, ix))
    }

    fn list(&self, zone: Zone) -> &Vec<Item> {
        match zone {
            Zone::Pinned => &self.pinned,
            Zone::Tabs => &self.tabs,
        }
    }

    fn list_mut(&mut self, zone: Zone) -> &mut Vec<Item> {
        match zone {
            Zone::Pinned => &mut self.pinned,
            Zone::Tabs => &mut self.tabs,
        }
    }

    fn current(&self) -> Option<&Site> {
        let (zone, ix) = self.find(self.selection?)?;
        Some(&self.list(zone)[ix].site)
    }

    fn select(&mut self, id: Id, cx: &mut Context<Self>) {
        if self.find(id).is_some() {
            if !self.command("activate", id, "") {
                self.selection = Some(id);
            }
            self.extent = None;
            cx.notify();
        }
    }

    /// Shift-click: selects every tab from the selected one to `id`. From
    /// a pinned tile (or nothing), just selects `id`.
    fn select_to(&mut self, id: Id, cx: &mut Context<Self>) {
        let anchored = self
            .selection
            .is_some_and(|anchor| self.tabs.iter().any(|item| item.id == anchor));
        if !anchored || !self.tabs.iter().any(|item| item.id == id) {
            return self.select(id, cx);
        }
        self.extent = (self.selection != Some(id)).then_some(id);
        if self.hosted()
            && let Some((first, last)) = self.selected_run()
        {
            // Chromium receives ⌘W even when the page owns keyboard focus.
            // Send the actual visible IDs, preserving the active tab as anchor.
            let ids = self.tabs[first..=last]
                .iter()
                .map(|item| item.id.to_string())
                .collect::<Vec<_>>()
                .join(",");
            self.active_command("select", &ids);
        }
        cx.notify();
    }

    /// The selected run of tabs, as indices into `tabs` (first, last).
    fn selected_run(&self) -> Option<(usize, usize)> {
        let at = |id: Id| self.tabs.iter().position(|item| item.id == id);
        let anchor = at(self.selection?)?;
        let extent = self.extent.and_then(at).unwrap_or(anchor);
        Some((anchor.min(extent), anchor.max(extent)))
    }

    /// Pinned tiles, then tabs, in order: what ⌘1–9 and ⌃Tab walk.
    fn order(&self) -> Vec<Id> {
        self.pinned
            .iter()
            .chain(&self.tabs)
            .map(|item| item.id)
            .collect()
    }

    fn select_relative(&mut self, delta: isize, cx: &mut Context<Self>) {
        let order = self.order();
        if order.is_empty() {
            return;
        }
        let at = self
            .selection
            .and_then(|id| order.iter().position(|&o| o == id));
        let next = match at {
            Some(at) => (at as isize + delta).rem_euclid(order.len() as isize) as usize,
            None if delta < 0 => order.len() - 1,
            None => 0,
        };
        self.select(order[next], cx);
    }

    fn hover_row(&mut self, row: Row, hovered: bool, cx: &mut Context<Self>) {
        let now = if hovered {
            Some(row)
        } else {
            self.hovered_row.filter(|&h| h != row)
        };
        if now != self.hovered_row {
            self.hovered_row = now;
            cx.notify();
        }
    }

    /// Sets the width a drag asks for, sticking to the limits and the
    /// default, with a haptic tick on arriving at one.
    fn resize_sidebar(&mut self, wanted: f32, cx: &mut Context<Self>) {
        let (width, detent) = if wanted <= SIDEBAR_MIN {
            (SIDEBAR_MIN, Some(Detent::Min))
        } else if wanted >= SIDEBAR_MAX {
            (SIDEBAR_MAX, Some(Detent::Max))
        } else if (wanted - SIDEBAR_DEFAULT).abs() <= SIDEBAR_SNAP {
            (SIDEBAR_DEFAULT, Some(Detent::Default))
        } else {
            (wanted, None)
        };
        if detent.is_some() && detent != self.resize_detent {
            cx.play_haptic_feedback(gpui::HapticFeedbackStyle::Alignment);
        }
        self.resize_detent = detent;
        let width = if self.hosted() { width.round() } else { width };
        if width != self.sidebar_width {
            self.sidebar_width = width;
            if self.hosted() {
                self.command("width", 0, &width.to_string());
            }
            cx.notify();
        }
    }

    fn toggle_sidebar(&mut self, cx: &mut Context<Self>) {
        self.sidebar_open = !self.sidebar_open;
        self.peeking = false;
        cx.notify();
    }

    fn new_tab(&mut self, cx: &mut Context<Self>) {
        // In Stead a new tab starts as the command bar.
        if self.command("omnibox", 0, "new-tab") {
            return;
        }
        let mut item = self.new_item(Site::new("New Tab", "", 0x6b7280));
        item.y.snap(self.tabs.len() as f32);
        item.appear.snap(0.);
        item.appear.set(1.);
        let id = item.id;
        self.tabs.push(item);
        self.scroll.follow_end();
        self.select(id, cx);
    }

    fn close_tab(&mut self, id: Id, cx: &mut Context<Self>) {
        if self.command("close", id, "") {
            return;
        }
        let Some(ix) = self.tabs.iter().position(|item| item.id == id) else {
            return;
        };
        let item = self.tabs.remove(ix);
        self.closed.push((item.site, ix));
        if self.hovered_row == Some(Row::Tab(id)) {
            self.hovered_row = None;
        }
        if self.extent.is_some() {
            self.extent = None;
        }
        if self.selection == Some(id) {
            // The tab above takes over, as the list closes up under it.
            self.selection = (!self.tabs.is_empty())
                .then(|| self.tabs[ix.saturating_sub(1).min(self.tabs.len() - 1)].id);
        }
        cx.notify();
    }

    /// ⌘W: the selected tab, or every tab of a shift-clicked run.
    fn close_selected(&mut self, cx: &mut Context<Self>) {
        let Some((first, last)) = self.selected_run().filter(|_| self.extent.is_some()) else {
            if let Some(id) = self.selection {
                self.close_tab(id, cx);
            }
            return;
        };
        let ids: Vec<Id> = self.tabs[first..=last].iter().map(|item| item.id).collect();
        // The tab above the run takes over, or else the one after it.
        let next = first
            .checked_sub(1)
            .or((last + 1 < self.tabs.len()).then_some(last + 1))
            .map(|ix| self.tabs[ix].id);
        // Last first, so ⇧⌘T brings them back top down.
        for &id in ids.iter().rev() {
            self.close_tab(id, cx);
        }
        if !self.hosted() {
            self.selection = next;
        }
        self.extent = None;
        cx.notify();
    }

    fn reopen_tab(&mut self, cx: &mut Context<Self>) {
        if self.command("restore", 0, "") {
            return;
        }
        let Some((site, ix)) = self.closed.pop() else {
            return;
        };
        let ix = ix.min(self.tabs.len());
        let mut item = self.new_item(site);
        item.y.snap(ix as f32);
        item.appear.snap(0.);
        item.appear.set(1.);
        let id = item.id;
        self.tabs.insert(ix, item);
        self.select(id, cx);
    }

    /// Moves the selected item between the pinned tiles and the tabs; it
    /// glides from where it is to its new place.
    fn toggle_pin(&mut self, cx: &mut Context<Self>) {
        let Some(id) = self.selection else { return };
        self.extent = None;
        let Some((zone, ix)) = self.find(id) else {
            return;
        };
        let grid = self.grid();
        let rect = self.item_rect(zone, &self.list(zone)[ix], grid);
        let mut item = self.list_mut(zone).remove(ix);
        let to = match zone {
            Zone::Pinned => Target {
                zone: Zone::Tabs,
                index: 0,
            },
            Zone::Tabs => Target {
                zone: Zone::Pinned,
                index: self.pinned.len(),
            },
        };
        self.place_item(to.zone, &mut item, rect, grid);
        self.list_mut(to.zone).insert(to.index, item);
        cx.play_haptic_feedback(gpui::HapticFeedbackStyle::Alignment);
        cx.notify();
    }

    fn reload(&mut self, cx: &mut Context<Self>) {
        if self.current().is_some_and(|site| site.loading) {
            self.active_command("stop", "");
            return;
        }
        self.active_command("reload", "");
        self.reload_turn.set(self.reload_turn.target().round() + 1.);
        cx.notify();
    }

    /// Slides to a space (a dot, a shortcut): the strip springs there.
    fn switch_space(&mut self, to: usize, cx: &mut Context<Self>) {
        if to >= self.spaces.len() || self.drag.is_some() {
            return;
        }
        self.turn_from = None;
        self.strip.set(to as f32);
        cx.notify();
    }

    /// Makes `to` the current space, at once: its tabs come out of
    /// `spaces`, the current ones go back in, each list keeping its place.
    fn enter_space(&mut self, to: usize) {
        if to == self.space || to >= self.spaces.len() {
            return;
        }
        let from = self.space;
        let mut tabs = std::mem::take(&mut self.tabs);
        // Drawn from here on as they stand, so let them finish moving.
        for item in &mut tabs {
            item.y.snap(item.y.target());
        }
        let scroll = self.scroll.position();
        let left = &mut self.spaces[from];
        left.tabs = tabs;
        left.selection = self.selection;
        left.scroll = scroll;
        self.load_space(to);
    }

    /// Shows space `to`'s tabs, taking them out of `spaces`.
    fn load_space(&mut self, to: usize) {
        let space = &mut self.spaces[to];
        let tabs = std::mem::take(&mut space.tabs);
        let selection = space.selection.take();
        let scroll = std::mem::take(&mut space.scroll);
        self.tabs = tabs;
        self.space = to;
        self.extent = None;
        // Its last selection, if that is still around.
        self.selection = selection
            .filter(|&id| self.find(id).is_some())
            .or_else(|| self.tabs.first().map(|item| item.id));
        // Its height is known now; the measured one arrives next frame.
        let content = list_height(self.tabs.len() as f32);
        self.content.set(content);
        self.scroll.restore(scroll, content);
        self.hovered_row = None;
        // The glass appears in place on the new list instead of gliding
        // in from the old one.
        self.glass_for = None;
        self.glass_at = None;
        // A page turn: the new list is simply there, nothing in it glides
        // or fades in from the old one.
        let count = self.tabs.len() as f32;
        self.new_tab_y.snap(count);
        for (slot, item) in self.tabs.iter_mut().enumerate() {
            item.y.snap(slot as f32);
            item.lift.snap(0.);
            item.appear.snap(1.);
        }
    }

    /// `at`: where it was asked for, for Chromium's popover there, which
    /// names the space and picks its profile.
    fn new_space(&mut self, at: Point<Pixels>, cx: &mut Context<Self>) {
        if self.spaces.len() >= 8 || self.drag.is_some() {
            return;
        }
        if self.hosted() {
            self.command("space-new", 0, &format!("{},{}", f32::from(at.x), f32::from(at.y)));
            return;
        }
        let tabs = vec![self.new_item(Site::new("New Tab", "", 0x6b7280))];
        self.spaces.push(Space::new(tabs));
        self.switch_space(self.spaces.len() - 1, cx);
    }

    /// Two fingers over the sidebar: across, the spaces follow them; along,
    /// the tabs scroll (natively elastic). The axis is picked once per
    /// gesture, from its first few points.
    fn on_scroll(&mut self, event: &ScrollWheelEvent, cx: &mut Context<Self>) {
        if !event.delta.precise() {
            // A mouse wheel only scrolls.
            if self.scroll.scroll(event) {
                cx.notify();
            }
            return;
        }
        let delta = event.delta.pixel_delta(px(1.));
        let (dx, dy) = (f32::from(delta.x), f32::from(delta.y));
        let now = Instant::now();
        trace!(
            "scroll {:?} dx {dx:.1} dy {dy:.1} strip {:.3} v {:.2} space {} from {:?}",
            event.touch_phase,
            self.strip.value,
            self.strip.velocity(),
            self.space,
            self.turn_from
        );

        if event.touch_phase == TouchPhase::Started {
            let over_list = self.viewport_bounds.get().contains(&event.position);
            // Where the strip is now, though frames may have stalled
            // (a covered window draws slowly): fingers catch it there.
            self.strip
                .step(now.duration_since(self.last_frame).as_secs_f32());
            // Fingers landing on a strip between spaces (still settling, or
            // caught a moment ago: a touch starts twice, as it may begin and
            // as it begins) hold it there.
            let moving = (self.strip.value - self.strip.value.round()).abs() > 0.001
                || self.strip.velocity().abs() > 0.01;
            // One space per swipe, from the space the strip rests on or,
            // caught still sliding, the one it is heading to: swipe after
            // swipe chains on through the spaces, never two at once. A touch
            // starts twice (as it may begin and as it begins); the second
            // keeps the first's space, as the strip is held by then.
            let held = self.swipe.as_ref().is_some_and(|swipe| !swipe.lifted);
            let from = match self.turn_from {
                Some(from) if held => from,
                _ => {
                    let to = if moving {
                        self.strip.target()
                    } else {
                        self.strip.value
                    };
                    (to.round().max(0.) as usize).min(self.spaces.len() - 1)
                }
            };
            trace!("  start: moving {moving} held {held} -> from {from}");
            self.turn_from = Some(from);
            let range = self.neighbours(from);
            let raw = self.unrubber(self.strip.value, range);
            if moving {
                self.strip.snap(self.strip.value);
            }
            self.swipe = Some(Swipe {
                axis: if moving && self.drag.is_none() {
                    Axis::Across
                } else {
                    Axis::Undecided { x: 0., y: 0. }
                },
                raw,
                range,
                samples: VecDeque::new(),
                over_list,
                lifted: false,
            });
        }
        let Some(swipe) = &mut self.swipe else {
            // A gesture that began elsewhere.
            if self.scroll.scroll(event) {
                cx.notify();
            }
            return;
        };

        // Momentum after the fingers lift belongs to scrolling only; a
        // swipe's release carries its own speed.
        if swipe.lifted {
            if swipe.axis == Axis::Along && self.scroll.scroll(event) {
                cx.notify();
            }
            return;
        }

        if let Axis::Undecided { x, y } = swipe.axis {
            let (x, y) = (x + dx, y + dy);
            swipe.axis = if x.hypot(y) < AXIS_SLOP {
                Axis::Undecided { x, y }
            } else if x.abs() > y.abs() * AXIS_BIAS && self.drag.is_none() {
                Axis::Across
            } else {
                Axis::Along
            };
            match swipe.axis {
                Axis::Across => {
                    // Let go of the tab list, untouched.
                    if swipe.over_list {
                        self.scroll.scroll(&ScrollWheelEvent {
                            delta: ScrollDelta::Pixels(point(px(0.), px(0.))),
                            touch_phase: TouchPhase::Ended,
                            ..event.clone()
                        });
                    }
                    // The travel so far counts, so it starts under the fingers.
                    self.swipe_by(x, now, cx);
                }
                Axis::Undecided { .. } | Axis::Along => {
                    if swipe.over_list && self.scroll.scroll(event) {
                        cx.notify();
                    }
                }
            }
        } else {
            match swipe.axis {
                Axis::Across => self.swipe_by(dx, now, cx),
                _ => {
                    if swipe.over_list && self.scroll.scroll(event) {
                        cx.notify();
                    }
                }
            }
        }

        if matches!(event.touch_phase, TouchPhase::Ended | TouchPhase::Cancelled) {
            let Some(swipe) = &mut self.swipe else { return };
            swipe.lifted = true;
            if swipe.axis == Axis::Across {
                self.release_swipe(now, cx);
            } else {
                swipe.axis = Axis::Along;
            }
        }
    }

    /// The fingers moved the strip by `dx` points (right shows the space
    /// before).
    fn swipe_by(&mut self, dx: f32, now: Instant, cx: &mut Context<Self>) {
        let width = self.sidebar_width;
        let Some(swipe) = &mut self.swipe else { return };
        if dx == 0. {
            return;
        }
        let step = -dx / width;
        swipe.raw += step;
        swipe.samples.push_back((now, step));
        while swipe
            .samples
            .front()
            .is_some_and(|(t, _)| now.duration_since(*t).as_secs_f32() > 0.05)
        {
            swipe.samples.pop_front();
        }
        let (raw, range) = (swipe.raw, swipe.range);
        self.strip.snap(self.rubber(raw, range));
        cx.notify();
    }

    /// The fingers lifted mid-swipe: on to the space the release's speed
    /// carries it nearest within its turn's range. It glides there at the
    /// speed it left with, but never past it: a spring handed more speed
    /// than it can stop in time overshoots, and an overshoot past halfway
    /// would turn another space.
    fn release_swipe(&mut self, now: Instant, cx: &mut Context<Self>) {
        let Some(swipe) = &self.swipe else { return };
        let span = swipe.samples.front().map_or(1., |(t, _)| {
            now.duration_since(*t).as_secs_f32().max(1. / 120.)
        });
        let velocity = swipe.samples.iter().map(|(_, d)| d).sum::<f32>() / span;
        let (lo, hi) = swipe.range;
        let projected = self.strip.value + velocity * SWIPE_PROJECTION;
        let target = projected.round().clamp(lo, hi);
        // A critically damped spring at `x` from rest arrives without
        // overshooting while its speed towards rest is at most `omega·|x|`;
        // speed away from it would only carry it further out.
        let towards = target - self.strip.value;
        let velocity = if velocity * towards > 0. {
            velocity.signum() * velocity.abs().min(SWIPE_OMEGA * towards.abs())
        } else {
            0.
        };
        trace!(
            "  release: strip {:.3} target {target} v {velocity:.2}",
            self.strip.value
        );
        self.strip.set(target);
        self.strip.set_velocity(velocity);
        cx.notify();
    }

    /// `from` and the spaces either side of it.
    fn neighbours(&self, from: usize) -> (f32, f32) {
        let last = self.spaces.len() as f32 - 1.;
        let from = from as f32;
        ((from - 1.).max(0.), (from + 1.).min(last))
    }

    /// How far the strip may stretch past `edge` of a turn's range: a
    /// fully rubber band past the first or last space, a little give past
    /// a neighbour.
    fn give(&self, edge: f32) -> f32 {
        let last = self.spaces.len() as f32 - 1.;
        if edge <= 0. || edge >= last {
            1.
        } else {
            TURN_GIVE
        }
    }

    /// Fingers' place along the strip (spaces) to where it is drawn, for a
    /// turn's range: 1:1 within it, resisting past it.
    fn rubber(&self, raw: f32, (lo, hi): (f32, f32)) -> f32 {
        let width = self.sidebar_width;
        let stretch = |over: f32, edge: f32| {
            let size = width * self.give(edge);
            rubber_band_end(over * width, size) / width
        };
        if raw < lo {
            lo - stretch(lo - raw, lo)
        } else if raw > hi {
            hi + stretch(raw - hi, hi)
        } else {
            raw
        }
    }

    fn unrubber(&self, drawn: f32, (lo, hi): (f32, f32)) -> f32 {
        let width = self.sidebar_width;
        let unstretch = |r: f32, edge: f32| {
            let size = width * self.give(edge);
            unrubber_band_end(r * width, size) / width
        };
        if drawn < lo {
            lo - unstretch(lo - drawn, lo)
        } else if drawn > hi {
            hi + unstretch(drawn - hi, hi)
        } else {
            drawn
        }
    }

    /// How far the current space's tab list is drawn from its place (px).
    fn strip_shift(&self) -> f32 {
        (self.space as f32 - self.strip.value) * self.sidebar_width
    }

    fn on_key(&mut self, event: &KeyDownEvent, cx: &mut Context<Self>) {
        let keystroke = &event.keystroke;
        let m = keystroke.modifiers;
        let key = keystroke.key.as_str();
        // ⌘ on macOS, Ctrl elsewhere, alone.
        let cmd = m.secondary() && !m.alt && !(m.platform && m.control);
        // Spaces: ⌃1–8 on macOS; Alt+1–8 elsewhere, where Ctrl+1–9 are tabs.
        let space_key = if cfg!(target_os = "macos") {
            m.control && !m.platform && !m.alt
        } else {
            m.alt && !m.control && !m.platform
        };
        match key {
            "escape" if self.drag.is_some_and(|drag| drag.active) => self.finish_drag(true, cx),
            "t" if cmd && m.shift => self.reopen_tab(cx),
            "t" if cmd => self.new_tab(cx),
            "w" if cmd && !m.shift => self.close_selected(cx),
            "l" if cmd && self.hosted() => self.edit_address(),
            "s" | "\\" if cmd && !self.hosted() => self.toggle_sidebar(cx),
            "d" if cmd && !self.hosted() => self.toggle_pin(cx),
            "r" if cmd => self.reload(cx),
            "tab" if m.control => self.select_relative(if m.shift { -1 } else { 1 }, cx),
            "down" if m.secondary() && m.alt => self.select_relative(1, cx),
            "up" if m.secondary() && m.alt => self.select_relative(-1, cx),
            "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" if cmd => {
                let order = self.order();
                let n: usize = key.parse().unwrap_or(1);
                let pick = if n == 9 {
                    order.last()
                } else {
                    order.get(n - 1)
                };
                if let Some(&id) = pick {
                    self.select(id, cx);
                }
            }
            "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" if space_key => {
                let n: usize = key.parse().unwrap_or(1);
                self.switch_space(n - 1, cx);
            }
            _ => return,
        }
        cx.stop_propagation();
    }
}

// Dragging
//
// A press on a tab or tile arms a drag; past a few points of travel the item
// lifts off and follows the pointer, everything else making way for it with
// springs. Over the pinned grid a tab becomes a tile (and a tile dragged out
// becomes a tab), the grid growing or shrinking to fit. Near the list's top
// or bottom the list scrolls under it. On release it lands where its gap
// was, gliding in from where it was let go and settling from lifted to flat.
// Escape sends it home.

impl Browser {
    /// Where an item is drawn now, in window coordinates.
    fn item_rect(&self, zone: Zone, item: &Item, grid: Grid) -> Rect {
        match zone {
            Zone::Tabs => {
                let vb = self.viewport_bounds.get();
                Rect {
                    x: f32::from(vb.origin.x) + INSET + self.strip_shift(),
                    y: f32::from(vb.origin.y) - self.offset + row_top(item.y.value),
                    w: self.sidebar_width - INSET * 2.,
                    h: ROW_HEIGHT,
                }
            }
            Zone::Pinned => {
                let gb = self.grid_bounds.get();
                Rect {
                    x: f32::from(gb.origin.x) + item.x.value * grid.step_x(),
                    y: f32::from(gb.origin.y) + item.y.value * TILE_STEP,
                    w: grid.tile,
                    h: TILE_HEIGHT,
                }
            }
        }
    }

    /// Jumps an item's slot springs so it is drawn at `rect` in `zone`.
    fn place_item(&self, zone: Zone, item: &mut Item, rect: Rect, grid: Grid) {
        match zone {
            Zone::Tabs => {
                let vb = self.viewport_bounds.get();
                let top = rect.y + (rect.h - ROW_HEIGHT) / 2.;
                item.x.snap(0.);
                item.y
                    .snap((top - f32::from(vb.origin.y) + self.offset - LIST_TOP) / PITCH);
            }
            Zone::Pinned => {
                let gb = self.grid_bounds.get();
                let left = rect.x + (rect.w - grid.tile) / 2.;
                let top = rect.y + (rect.h - TILE_HEIGHT) / 2.;
                item.x.snap((left - f32::from(gb.origin.x)) / grid.step_x());
                item.y.snap((top - f32::from(gb.origin.y)) / TILE_STEP);
            }
        }
    }

    /// The lifted item: a row morphing into a tile, held at the grab point.
    /// A tile follows the pointer freely; a row keeps to the tab column,
    /// giving a little sideways as the pointer pulls on it.
    fn floating_rect(&self, drag: &Drag, grid: Grid) -> Rect {
        let m = drag.morph.value.clamp(0., 1.);
        let w = lerp(self.sidebar_width - INSET * 2., grid.tile, m);
        let h = lerp(ROW_HEIGHT, TILE_HEIGHT, m);
        let free_x = drag.pointer.0 - drag.grab.0 * w;
        let column = f32::from(self.viewport_bounds.get().origin.x) + INSET;
        let row_x = column + rubber_band(drag.pointer.0 - drag.press.0, ROW_GIVE);
        Rect {
            x: lerp(row_x, free_x, m),
            y: drag.pointer.1 - drag.grab.1 * h,
            w,
            h,
        }
    }

    /// Where the dragged item would land now. Above the divider under the
    /// pinned tiles it pins, at the cell nearest its centre; below, it is a
    /// tab, at the row nearest its centre.
    fn target_for(&self, drag: &Drag, grid: Grid) -> Target {
        let lifted = 1 + usize::from(drag.pair.is_some());
        let others =
            |zone: Zone| self.list(zone).len() - if drag.origin.zone == zone { lifted } else { 0 };
        let mut rect = self.floating_rect(drag, grid);
        if let Some((_, true)) = drag.pair {
            rect.y -= PITCH;
        }
        let (cx, cy) = (rect.x + rect.w / 2., rect.y + rect.h / 2.);
        let gb = self.grid_bounds.get();
        let divider = f32::from(gb.origin.y + gb.size.height) + GRID_BOTTOM / 2.;
        if drag.pointer.1 < divider && drag.pair.is_none() {
            // Cells as they will be with the dragged tile among them, not
            // as they are drawn mid-glide.
            let columns = pinned_columns(others(Zone::Pinned) + 1);
            let cells = Grid::new(self.sidebar_width, columns as f32);
            let col = ((cx - f32::from(gb.origin.x) - cells.tile / 2.) / cells.step_x())
                .round()
                .clamp(0., columns as f32 - 1.) as usize;
            let row = ((cy - f32::from(gb.origin.y) - TILE_HEIGHT / 2.) / TILE_STEP)
                .round()
                .max(0.) as usize;
            Target {
                zone: Zone::Pinned,
                index: (row * columns + col).min(others(Zone::Pinned)),
            }
        } else {
            let vb = self.viewport_bounds.get();
            let top = rect.y + (rect.h - ROW_HEIGHT) / 2.;
            let raw = (top - f32::from(vb.origin.y) + self.offset - LIST_TOP) / PITCH;
            let mut slot = raw.round().clamp(0., others(Zone::Tabs) as f32) as usize;
            // Never between a split's two rows, which would break it up:
            // before it or after, whichever is nearer.
            let rest: Vec<&Item> = self.tabs.iter().filter(|item| !drag.holds(item.id)).collect();
            if slot > 0
                && let (Some(above), Some(below)) = (rest.get(slot - 1), rest.get(slot))
                && above.site.split != 0
                && above.site.split == below.site.split
            {
                slot = if raw < slot as f32 { slot - 1 } else { slot + 1 };
            }
            Target {
                zone: Zone::Tabs,
                index: slot,
            }
        }
    }

    /// The list's scroll speed while a tab is held near its top or bottom.
    fn autoscroll_speed(&self, drag: &Drag) -> f32 {
        if drag.target.zone != Zone::Tabs {
            return 0.;
        }
        let vb = self.viewport_bounds.get();
        let top = f32::from(vb.origin.y);
        let bottom = top + f32::from(vb.size.height) - BAR_HEIGHT;
        let y = drag.pointer.1;
        let depth = if y < top + AUTOSCROLL_EDGE {
            -((top + AUTOSCROLL_EDGE - y) / AUTOSCROLL_EDGE).min(1.)
        } else if y > bottom - AUTOSCROLL_EDGE {
            ((y - bottom + AUTOSCROLL_EDGE) / AUTOSCROLL_EDGE).min(1.)
        } else {
            0.
        };
        // Eased in, so brushing the edge creeps and pressing into it runs.
        AUTOSCROLL_SPEED * depth * depth.abs()
    }

    /// Any pointer move in the window (or past its edge mid-drag): resizing,
    /// dragging, or the peek.
    fn mouse_moved(&mut self, event: &MouseMoveEvent, cx: &mut Context<Self>) {
        // Held, the window hears every move, in or out of it, and its
        // release; a buttonless move in between is noise, not a release.
        let held = event.pressed_button == Some(MouseButton::Left);
        let x = f32::from(event.position.x);
        if let Some((start_x, start_width)) = self.resize {
            if held {
                self.resize_sidebar(start_width + x - start_x, cx);
            }
            return;
        }
        if self.drag.is_some() {
            if held {
                self.drag_to(event.position, cx);
            }
            return;
        }
        if self.sidebar_open {
            return;
        }
        let peeking = if self.peeking {
            x <= self.sidebar_width + PEEK_SLACK
        } else {
            x <= PEEK_EDGE
        };
        if peeking != self.peeking {
            self.peeking = peeking;
            if peeking {
                cx.play_haptic_feedback(gpui::HapticFeedbackStyle::Alignment);
            }
            cx.notify();
        }
    }

    fn press(&mut self, zone: Zone, id: Id, event: &MouseDownEvent) {
        if self.resize.is_some() {
            return;
        }
        let Some(index) = self.list(zone).iter().position(|item| item.id == id) else {
            return;
        };
        let grid = self.grid();
        let rect = self.item_rect(zone, &self.list(zone)[index], grid);
        let p = (f32::from(event.position.x), f32::from(event.position.y));
        let list = self.list(zone);
        let split = list[index].site.split;
        let pair = [index.wrapping_sub(1), index + 1]
            .into_iter()
            .find(|&other| zone == Zone::Tabs && split != 0 && list.get(other).is_some_and(|item| item.site.split == split))
            .map(|other| (list[other].id, other < index));
        // A pair's place is its upper row's.
        let index = index - usize::from(pair.is_some_and(|(_, above)| above));
        let origin = Target { zone, index };
        self.drag = Some(Drag {
            pair,
            id,
            origin,
            target: origin,
            press: p,
            pointer: p,
            grab: (
                ((p.0 - rect.x) / rect.w).clamp(0., 1.),
                ((p.1 - rect.y) / rect.h).clamp(0., 1.),
            ),
            active: false,
            morph: Spring::new(if zone == Zone::Pinned { 1. } else { 0. }, MORPH_OMEGA),
            lift: Spring::new(0., 34.),
        });
    }

    fn drag_to(&mut self, position: Point<Pixels>, cx: &mut Context<Self>) {
        let Some(drag) = &mut self.drag else { return };
        drag.pointer = (f32::from(position.x), f32::from(position.y));
        if !drag.active {
            let (dx, dy) = (drag.pointer.0 - drag.press.0, drag.pointer.1 - drag.press.1);
            if dx.hypot(dy) < DRAG_THRESHOLD {
                return;
            }
            drag.active = true;
            self.hovered_row = None;
            // One tab moves; a run collapses to the shown one.
            if self.extent.take().is_some() {
                self.active_command("activate", "");
            }
            // Lifting off.
            cx.play_haptic_feedback(gpui::HapticFeedbackStyle::LevelChange);
        }
        cx.notify();
    }

    /// Lands the dragged item at its target (or home, when cancelled).
    fn finish_drag(&mut self, cancel: bool, cx: &mut Context<Self>) {
        let Some(mut drag) = self.drag.take() else {
            return;
        };
        if !drag.active {
            return;
        }
        self.just_dragged = true;
        // Let go over the page: the tab opens beside it, and its row goes
        // home.
        let split = self.split_drop.take().filter(|_| !cancel);
        if split.is_none() {
            self.end_split_preview(drag.id);
        }
        self.split_preview = false;
        let cancel = cancel || split.is_some();
        if let Some(left) = split {
            self.command("split", drag.id, if left { "drop-left" } else { "drop" });
        }
        let grid = self.grid();
        // Where the pointer is now: moves since the last frame count too.
        drag.target = if cancel {
            drag.origin
        } else {
            self.target_for(&drag, grid)
        };
        let rect = self.floating_rect(&drag, grid);
        let Some(ix) = self
            .list(drag.origin.zone)
            .iter()
            .position(|item| item.id == drag.id)
        else {
            return;
        };
        let mut item = self.list_mut(drag.origin.zone).remove(ix);
        self.place_item(drag.target.zone, &mut item, rect, grid);
        item.lift.snap(1.);
        item.lift.set(0.);
        // A split's other tab lands beside it, where it was carried.
        let mut items = vec![item];
        if let Some((partner, above)) = drag.pair
            && let Some(at) = self.tabs.iter().position(|item| item.id == partner)
        {
            let mut other = self.tabs.remove(at);
            let shift = if above { -PITCH } else { PITCH };
            self.place_item(Zone::Tabs, &mut other, Rect { y: rect.y + shift, ..rect }, grid);
            if above {
                items.insert(0, other);
            } else {
                items.push(other);
            }
        }
        // Setting down.
        cx.play_haptic_feedback(gpui::HapticFeedbackStyle::LevelChange);
        let list = self.list_mut(drag.target.zone);
        let index = drag.target.index.min(list.len());
        let count = items.len();
        list.splice(index..index, items);
        if self.hosted() && !cancel && drag.target != drag.origin {
            let pin = drag.target.zone == Zone::Pinned;
            if drag.origin.zone != drag.target.zone {
                self.command("pin", drag.id, if pin { "1" } else { "0" });
            }
            // The destination index counts the final pinned prefix, after
            // Chromium applies the pin change.
            let absolute = if pin {
                index
            } else {
                // Ignore the moved tab when locating its neighbours. Pinning
                // and unpinning may already have changed its native index.
                let before = |id| {
                    self.strip_order
                        .iter()
                        .copied()
                        .filter(|&other| other != drag.id)
                        .position(|other| other == id)
                };
                self.tabs
                    .get(index + count)
                    .and_then(|next| before(next.id))
                    .or_else(|| {
                        index
                            .checked_sub(1)
                            .and_then(|prev| before(self.tabs[prev].id))
                            .map(|pos| pos + 1)
                    })
                    .unwrap_or(self.pinned.len())
            };
            self.command("move", drag.id, &absolute.to_string());
        }
        cx.notify();
    }

    /// The pinned tiles' geometry as drawn now.
    fn grid(&self) -> Grid {
        Grid::new(self.sidebar_width, self.grid_columns.value)
    }

    /// A tab dragged out over the page can open beside the one shown: not a
    /// pinned tile, a split's, or the one shown, nor beside a pinned tile
    /// or a split, which already fill the page.
    fn can_split(&self, drag: &Drag) -> bool {
        if !self.hosted() || !self.sidebar_open || drag.origin.zone != Zone::Tabs || drag.pair.is_some()
        {
            return false;
        }
        let Some(shown) = self.selection.filter(|&id| id != drag.id) else {
            return false;
        };
        let unsplit = |id: Id| self.tabs.iter().any(|item| item.id == id && item.site.split == 0);
        unsplit(drag.id) && unsplit(shown)
    }

    fn end_split_preview(&mut self, id: Id) {
        self.split_drop = None;
        if std::mem::take(&mut self.split_preview) {
            self.command("split", id, "0");
        }
    }

    /// Over the page, the half a tab let go there would take.
    fn split_target(&self, window: &Window) -> Option<AnyElement> {
        let left = self.split_drop?;
        let size = window.viewport_size();
        let (width, height) = (f32::from(size.width), f32::from(size.height));
        let page = self.sidebar_width;
        let half = (width - page) / 2.;
        let x = if left { page } else { page + half };
        Some(
            div()
                .absolute()
                .left(px(x + 10.))
                .top(px(10.))
                .w(px(half - 20.))
                .h(px(height - 20.))
                .rounded(px(12.))
                .bg(hsla(0., 0., 0.55, 0.16))
                .border_2()
                .border_color(white(0.55))
                .flex()
                .items_center()
                .justify_center()
                .child(
                    div()
                        .px(px(14.))
                        .py(px(8.))
                        .rounded(px(10.))
                        .bg(hsla(0., 0., 0.1, 0.85))
                        .text_color(white(0.92))
                        .text_size(px(13.))
                        .font_weight(FontWeight::MEDIUM)
                        .child("Open in Split View"),
                )
                .into_any_element(),
        )
    }

    /// Gives every item its slot: the dragged item's gap opens at its
    /// target, and the lists close up behind it. The pinned tiles share
    /// their row by count, the gap included.
    fn layout_slots(&mut self) {
        let drag = self.drag.filter(|drag| drag.active);
        let gap = |zone: Zone| {
            drag.filter(|drag| drag.target.zone == zone)
                .map(|drag| drag.target.index)
        };
        let dragged = drag.map(|drag| drag.id);
        let lifted = drag.map_or(1, |drag| 1 + usize::from(drag.pair.is_some()));

        let tab_gap = gap(Zone::Tabs);
        let mut slot = 0;
        for item in self
            .tabs
            .iter_mut()
            .filter(|item| !drag.is_some_and(|drag| drag.holds(item.id)))
        {
            if tab_gap == Some(slot) {
                slot += lifted;
            }
            item.y.set(slot as f32);
            slot += 1;
        }
        if tab_gap.is_some_and(|gap| gap >= slot) {
            slot += lifted;
        }
        self.new_tab_y.set(slot as f32);

        let pinned_gap = gap(Zone::Pinned);
        let count = self
            .pinned
            .iter()
            .filter(|item| Some(item.id) != dragged)
            .count()
            + usize::from(pinned_gap.is_some());
        let columns = pinned_columns(count);
        let mut slot = 0;
        for item in self
            .pinned
            .iter_mut()
            .filter(|item| Some(item.id) != dragged)
        {
            if pinned_gap == Some(slot) {
                slot += 1;
            }
            let (x, y) = tile_slot(slot, columns);
            item.x.set(x);
            item.y.set(y);
            slot += 1;
        }
        if pinned_gap.is_some_and(|gap| gap >= slot) {
            slot += 1;
        }
        self.grid_columns.set(columns as f32);
        self.grid_rows.set(slot.div_ceil(columns) as f32);
    }
}

impl Render for Browser {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let hosted = self.hosted();
        let now = Instant::now();
        // A motion starting from rest takes one nominal frame, not the time
        // since the last (possibly long-ago) frame.
        let dt = if self.animating {
            let elapsed = now.duration_since(self.last_frame);
            crate::script::trace_frame(elapsed);
            elapsed.as_secs_f32().min(1. / 30.)
        } else {
            1. / 120.
        };
        self.last_frame = now;

        if !self.glass_installed {
            self.glass_installed = true;
            // The dedicated sidebar host supplies its own backing layer.
            // Never reskin the enclosing Chromium window or steal its focus.
            if !hosted {
                let g = f64::from(GROUND);
                glass::paint_ground(window, [g, g, g]);
            }
            // Sets GPUI's internal keyboard target only. Chromium retains
            // ownership of the NSWindow's first responder.
            window.focus(&self.focus, cx);
            self.tab_glass = Glass::new(window, f64::from(ROW_RADIUS)).map(Rc::new);
            self.tile_glass = Glass::new(window, f64::from(TILE_RADIUS)).map(Rc::new);
            self.peer_glass = Glass::new(window, f64::from(ROW_RADIUS)).map(Rc::new);
            // Above the others: made last, it sits nearest GPUI's view.
            self.bar_glass = Glass::new(window, f64::from(BAR_RADIUS)).map(Rc::new);
            self._activation = Some(cx.observe_window_activation(window, |this, window, cx| {
                if !window.is_window_active() {
                    this.resize = None;
                    this.resize_detent = None;
                    this.finish_drag(true, cx);
                }
            }));
        }
        // Each is shown again below if its selected item is laid out.
        for glass in self
            .tab_glass
            .iter()
            .chain(&self.tile_glass)
            .chain(&self.peer_glass)
            .chain(&self.bar_glass)
        {
            glass.hide();
        }

        // The spaces' strip: whichever space is mostly in view is the
        // current one, switching (with a tick) as it passes halfway.
        let mut animating = self.strip.step(dt);
        let mut in_view = self.strip.value.round().max(0.);
        if let Some(from) = self.turn_from {
            let (lo, hi) = self.neighbours(from);
            in_view = in_view.clamp(lo, hi);
        }
        let in_view = (in_view as usize).min(self.spaces.len() - 1);
        if in_view != self.space && self.drag.is_none() {
            trace!(
                "ENTER {} -> {in_view} (strip {:.3})",
                self.space, self.strip.value
            );
            self.enter_space(in_view);
            if self.hosted() {
                let space = self.spaces[self.space].id.clone();
                if !space.is_empty() {
                    // Resolve the remembered tab and its data together. A
                    // stale selection must never activate another space.
                    self.command("space", self.selection.unwrap_or_default(), &space);
                }
            }
            cx.play_haptic_feedback(gpui::HapticFeedbackStyle::Alignment);
        }

        let grid = self.grid();

        // The drag: where it would land, its shape, and the list scrolling
        // under it near an edge.
        if let Some(mut drag) = self.drag.filter(|drag| drag.active) {
            let splitting = self.can_split(&drag)
                && drag.pointer.0 > self.sidebar_width + SPLIT_EDGE;
            if splitting != self.split_preview {
                self.split_preview = splitting;
                self.command("split", drag.id, if splitting { "1" } else { "0" });
            }
            // Over the page (once Chromium has put the surface there), the
            // half nearer the pointer; the list stays as it is.
            let width = f32::from(window.viewport_size().width);
            self.split_drop = (splitting && width > self.sidebar_width + 200.)
                .then(|| drag.pointer.0 < (self.sidebar_width + width) / 2.);
            let target = if splitting {
                drag.origin
            } else {
                self.target_for(&drag, grid)
            };
            // A tick each time the gap moves to a new slot.
            if target != drag.target {
                cx.play_haptic_feedback(gpui::HapticFeedbackStyle::Alignment);
            }
            drag.target = target;
            drag.morph
                .set(if target.zone == Zone::Pinned { 1. } else { 0. });
            drag.lift.set(1.);
            animating |= drag.morph.step(dt) | drag.lift.step(dt);
            let speed = self.autoscroll_speed(&drag);
            if speed != 0. {
                self.scroll.scroll_by(speed * dt);
                // Keep going while held there, even when the pointer is still.
                animating = true;
            }
            self.drag = Some(drag);
        }

        self.scroll
            .set_extent(self.viewport.get(), self.content.get());
        // Wait for measured bounds when restoring a session. A background
        // tab opening later must not scroll the active row out of view.
        if self.reveal_active && self.viewport.get() > BAR_HEIGHT {
            self.reveal_active = false;
            if let Some((Zone::Tabs, index)) = self.selection.and_then(|id| self.find(id)) {
                let top = row_top(index as f32) - LIST_TOP;
                let min = (top + PITCH + LIST_TOP + BAR_HEIGHT - self.viewport.get()).min(top);
                let position = self.scroll.position();
                let target = position.clamp(min, top);
                if position != target {
                    self.scroll
                        .restore(target, list_height(self.tabs.len() as f32));
                }
            }
        }
        let (offset, scrolling) = self.scroll.offset(now);
        self.offset = offset;
        animating |= scrolling;

        self.layout_slots();
        self.room_t.set(if self.sidebar_open { 1. } else { 0. });
        self.shown_t.set(if self.sidebar_open || self.peeking {
            1.
        } else {
            0.
        });
        for item in self.pinned.iter_mut().chain(&mut self.tabs) {
            animating |= item.step(dt);
        }
        self.panel_t.set_omega(if self.editing {
            BAR_OPEN_OMEGA
        } else {
            BAR_CLOSE_OMEGA
        });
        self.panel_t.set(if self.editing { 1. } else { 0. });
        // Closing, the bar keeps its size and fades.
        if self.editing {
            self.panel_h.set(suggestions_height(self.suggestions.len()));
        }
        // The highlight glides to its row; appearing, it is simply there.
        match self.highlighted.filter(|&ix| ix < self.suggestions.len()) {
            Some(ix) => {
                if self.glide_alpha.value < 0.05 {
                    self.glide_y.snap(ix as f32);
                } else {
                    self.glide_y.set(ix as f32);
                }
                self.glide_alpha.set(1.);
            }
            None => self.glide_alpha.set(0.),
        }
        self.site_t.set(if self.site_on { 1. } else { 0. });
        self.hint_t.set(if self.tab_hint_on && self.editing { 1. } else { 0. });
        if self
            .site_stamp
            .is_some_and(|at| at.elapsed().as_secs_f32() < STAMP_SECS)
        {
            animating = true;
        }
        for spring in [
            &mut self.glide_y,
            &mut self.glide_alpha,
            &mut self.site_t,
            &mut self.hint_t,
            &mut self.grid_rows,
            &mut self.grid_columns,
            &mut self.new_tab_y,
            &mut self.room_t,
            &mut self.shown_t,
            &mut self.reload_turn,
            &mut self.panel_t,
            &mut self.panel_h,
        ] {
            animating |= spring.step(dt);
        }
        // Drawn with this frame's columns.
        let grid = self.grid();

        // The selected tabs' glass rides on them. Growing over more of
        // them or shrinking back to one, its edges spring there; a new
        // selection elsewhere has it simply there. Hidden while its tab is
        // lifted.
        let dragged = self.drag.filter(|drag| drag.active).map(|drag| drag.id);
        let lifted = self.drag.filter(|drag| drag.active);
        let run = self
            .selected_run()
            .filter(|_| self.selection != dragged)
            .filter(|&(first, last)| {
                !lifted.is_some_and(|drag| self.tabs[first..=last].iter().any(|item| drag.holds(item.id)))
            })
            .map(|(first, last)| {
                let rows = &self.tabs[first..=last];
                let top = rows.iter().map(|item| row_top(item.y.value));
                let top_y = top.clone().fold(f32::INFINITY, f32::min);
                let bottom_y = top.fold(f32::NEG_INFINITY, f32::max) + ROW_HEIGHT;
                ((rows[0].id, rows[rows.len() - 1].id), top_y, bottom_y)
            });
        let glass_y = match run {
            Some((key, top, bottom)) => {
                if self.glass_for != Some(key) {
                    match self.glass_at {
                        // Over tabs it covers already: it grows or shrinks.
                        Some((at_top, at_bottom)) if at_top < bottom && top < at_bottom => {
                            self.glass_top.snap(at_top - top);
                            self.glass_top.set(0.);
                            self.glass_bottom.snap(at_bottom - bottom);
                            self.glass_bottom.set(0.);
                        }
                        _ => {
                            self.glass_top.snap(0.);
                            self.glass_bottom.snap(0.);
                        }
                    }
                    trace!(
                        "glass {:?} -> {top}..{bottom}, springing from {:.1}/{:.1}",
                        key, self.glass_top.value, self.glass_bottom.value
                    );
                    self.glass_for = Some(key);
                }
                animating |= self.glass_top.step(dt);
                animating |= self.glass_bottom.step(dt);
                Some((top + self.glass_top.value, bottom + self.glass_bottom.value))
            }
            None => {
                // Lifted: it lands under its glass again; otherwise the
                // next tab selected gets its glass in place.
                if dragged.is_none() || dragged != self.selection {
                    self.glass_for = None;
                }
                None
            }
        };
        self.glass_at = glass_y;

        self.animating = animating;
        if animating {
            window.request_animation_frame();
        }

        // The sidebar's left edge: 0 in place, `-WIDTH` away. Docked, the
        // page leaves it room; peeking, it slides over the page, which keeps
        // its width; pinning a peek opens the room under it.
        let room = self.room_t.value;
        let shown = self.shown_t.value;
        let width = self.sidebar_width;
        let sidebar_x = -width * (1. - shown);

        // The traffic lights belong to the sidebar's top row and travel with it.
        if sidebar_x.abs() < 0.01 {
            // Settled in place: GPUI owns their position again.
            if let Some(lights) = self.traffic_lights.take() {
                lights.offset(0.);
            }
        } else if !hosted {
            if self.traffic_lights.is_none() {
                self.traffic_lights = glass::TrafficLights::capture(window);
            }
            if let Some(lights) = &self.traffic_lights {
                lights.offset(f64::from(sidebar_x));
            }
        }

        // The command bar: centred on the window (the surface reaches left of
        // it under a hidden sidebar), a fifth of the way down, its list
        // growing downward. Chromium learns where it is, where its text goes
        // and how far it has faded in, for its field to sit in it.
        let viewport = window.viewport_size();
        let (surface_w, surface_h) = (f32::from(viewport.width), f32::from(viewport.height));
        let window_w = (surface_w - self.bar_inset).max(0.);
        let open = self.panel_t.value.clamp(0., 1.);
        let bar_w = BAR_WIDTH.min(window_w - 48.).max(240.).round();
        let bar_x = (self.bar_inset + (window_w - bar_w) / 2.).round();
        let bar_y = (surface_h * 0.2).clamp(56., 180.).round();
        let bar_h = BAR_FIELD + self.panel_h.value.max(0.);
        // The field starts past the site badge and stops short of the Tab
        // hint.
        let badge_w = self
            .site
            .as_ref()
            .filter(|_| self.site_on)
            .map(|site| site.width(window));
        let hint_w = self
            .tab_hint
            .as_ref()
            .filter(|_| self.tab_hint_on)
            .map(|hint| hint.hint_width(window));
        let text_left = BAR_TEXT_LEFT + badge_w.map_or(0., |w| w + 8.);
        let text_right = 18. + hint_w.map_or(0., |w| w + 12.);
        let sent = if self.editing || open > 0.001 {
            format!(
                "{},{},{},{},{},{},{},{},{:.3}",
                bar_x,
                bar_y,
                bar_w,
                bar_h.round(),
                bar_x + text_left,
                bar_y + ((BAR_FIELD - BAR_TEXT_HEIGHT) / 2.).round(),
                (bar_w - text_left - text_right).max(40.),
                BAR_TEXT_HEIGHT,
                if self.editing { open } else { 0. },
            )
        } else {
            String::new()
        };
        if sent != self.panel_sent {
            self.command("omnibox-panel", 0, &sent);
            self.panel_sent = sent;
        }
        if !self.editing && open < 0.001 {
            self.suggestions.clear();
            self.highlighted = None;
        }
        let panel = (self.editing || open > 0.001).then(|| {
            self.command_bar(
                Bounds::new(point(px(bar_x), px(bar_y)), gpui::size(px(bar_w), px(bar_h))),
                open,
                window,
                cx,
            )
        });

        let sidebar = (shown > 0.001).then(|| {
            div()
                .absolute()
                .top_0()
                .bottom_0()
                .left(px(sidebar_x))
                .w(px(width))
                .child(self.sidebar(offset, glass_y, grid, cx))
        });
        // Where the sidebar comes out over the page, the page's left edge
        // steps aside to exactly where it sits when docked (rounded corners,
        // gap and all) while its content stays put. The sidebar stays clear
        // over the window's own ground, so its glass shows as when docked.
        let rest_left = INSET * (1. - room);
        let card_left = rest_left.max(width * (shown - room));
        let content_shift = card_left - rest_left;
        let floating = self
            .drag
            .filter(|drag| drag.active)
            .map(|drag| self.floating(&drag, grid))
            .unwrap_or_default();
        let dragging = !floating.is_empty();

        // On macOS no background: the window paints the ground, and the
        // glass shows through where GPUI leaves the sidebar clear. Elsewhere
        // GPUI paints it.
        div()
            .id("root")
            .track_focus(&self.focus)
            .when(!glass::WINDOW_PAINTS_GROUND, |s| s.bg(ground(1.)))
            .size_full()
            .relative()
            .flex()
            .text_color(white(0.9))
            .text_size(px(13.))
            .on_key_down(cx.listener(|this, event: &KeyDownEvent, _, cx| this.on_key(event, cx)))
            .capture_any_mouse_down(cx.listener(|this, event: &MouseDownEvent, _, _| {
                trace!("mouse down at {:?}", event.position);
                this.just_dragged = false;
            }))
            // Moves anywhere, even past the window's edge mid-drag.
            .on_mouse_move_all({
                let view = cx.entity().downgrade();
                move |event: &MouseMoveEvent, phase, _, _, cx| {
                    if phase != DispatchPhase::Bubble {
                        return;
                    }
                    view.update(cx, |this, cx| this.mouse_moved(event, cx)).ok();
                }
            })
            // In the capture phase, so a drop lands before the release's
            // click reaches the item (which then ignores it).
            .on_mouse_up_all({
                let view = cx.entity().downgrade();
                move |event: &MouseUpEvent, phase, _, _, cx| {
                    if phase != DispatchPhase::Capture || event.button != MouseButton::Left {
                        return;
                    }
                    view.update(cx, |this, cx| {
                        this.resize = None;
                        this.resize_detent = None;
                        if this.drag.is_some() {
                            this.finish_drag(false, cx);
                        }
                    })
                    .ok();
                }
            })
            // Drawn before the page: its edge blurs sample only what is
            // behind them, and the page never overlaps it.
            .children(sidebar)
            // In a real window Chromium owns everything beside this view.
            .when(!hosted, |root| {
                root.child(div().w(px(width * room)).h_full().flex_none())
                    .child(
                        div()
                            .flex_1()
                            .min_w_0()
                            .h_full()
                            .py(px(INSET))
                            .pr(px(INSET))
                            .pl(px(card_left))
                            .child(self.page(content_shift)),
                    )
            })
            // The sidebar's edge, dragged to resize it (docked only);
            // double-click returns it to the default width.
            .when(self.sidebar_open && room > 0.99 && !dragging, |root| {
                root.child(
                    div()
                        .id("sidebar-resize")
                        .absolute()
                        .top_0()
                        .bottom_0()
                        .left(px(width
                            - if hosted {
                                RESIZE_HANDLE
                            } else {
                                RESIZE_HANDLE / 2.
                            }))
                        .w(px(RESIZE_HANDLE))
                        .cursor_col_resize()
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(|this, event: &MouseDownEvent, _, cx| {
                                cx.stop_propagation();
                                if event.click_count == 2 {
                                    this.resize_sidebar(SIDEBAR_DEFAULT, cx);
                                    return;
                                }
                                this.resize =
                                    Some((f32::from(event.position.x), this.sidebar_width));
                                this.resize_detent = None;
                            }),
                        ),
                )
            })
            // Where the platform leaves the frame to GPUI: the band above
            // the page is title bar too, and its window buttons sit where
            // the traffic lights do, travelling with the sidebar.
            .when(!glass::NATIVE_FRAME && !hosted && crate::frame::drawn(window), |root| {
                let origin = crate::frame::origin(TOOLBAR_HEIGHT);
                root.child(crate::frame::title_bar(
                    div()
                        .id("title-band")
                        .absolute()
                        .top_0()
                        .left(px(width * room))
                        .right_0()
                        .h(px(INSET)),
                ))
                .child(crate::frame::controls(
                    point(origin.x + px(sidebar_x), origin.y),
                    window,
                    cx,
                ))
            })
            // Above everything: the lifted item, free of the sidebar's clip.
            .children(self.split_target(window))
            .children(floating)
            // ...and the address field's suggestions, over the page.
            .children(panel)
            .when(!glass::NATIVE_FRAME && !hosted, |root| {
                root.children(crate::frame::resize_edges(window))
            })
    }
}

// Sidebar

impl Browser {
    fn sidebar(
        &self,
        offset: f32,
        glass_y: Option<(f32, f32)>,
        grid: Grid,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        div()
            .id("sidebar")
            .w(px(self.sidebar_width))
            .h_full()
            .flex_none()
            .flex()
            .flex_col()
            // Across swipes between spaces; along scrolls the tabs.
            .on_scroll_wheel(
                cx.listener(|this, event: &ScrollWheelEvent, _, cx| this.on_scroll(event, cx)),
            )
            .child(
                div()
                    .flex_none()
                    .px(px(INSET))
                    .child(self.toolbar(TOOLBAR_HEIGHT, cx))
                    .child(self.address_field(cx))
                    .child(self.pinned_grid(grid, cx))
                    .child(
                        div()
                            .h(px(1.))
                            .mx(px(6.))
                            .mt(px(GRID_BOTTOM))
                            .bg(white(0.07)),
                    ),
            )
            // Full width, so the edge blurs end at the window and the page.
            .child(self.tab_scroller(offset, glass_y, cx))
            .into_any_element()
    }

    /// The tabs, scrolled elastically. The bottom bar floats over the end of
    /// the list; tabs dissolve under it, and under the top edge, through a
    /// progressive blur and a fade into the sidebar's ground.
    fn tab_scroller(
        &self,
        offset: f32,
        glass_y: Option<(f32, f32)>,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let viewport = self.viewport.clone();
        let viewport_bounds = self.viewport_bounds.clone();
        let content = self.content.clone();
        // Each edge's effect grows in as content scrolls under it.
        let (above, below) = self.scroll.hidden(offset);
        let top = (above / TOP_FADE).clamp(0., 1.);
        let bottom = (below / BOTTOM_FADE).clamp(0., 1.);
        let shift = self.strip_shift();
        let width = self.sidebar_width;
        // The spaces beside it, as far as they are in view.
        let strip = self.strip.value;
        let peers = [strip.floor(), strip.ceil()]
            .into_iter()
            .filter(|&ix| ix >= 0. && (ix as usize) < self.spaces.len())
            .map(|ix| ix as usize)
            .filter(|&ix| ix != self.space)
            .take(1)
            .map(|ix| self.peer_list(ix, (ix as f32 - strip) * width));
        div()
            .id("tab-scroller")
            .flex_1()
            .min_h_0()
            .relative()
            .overflow_hidden()
            .child(measure(viewport, cx.entity_id()))
            .child(record_bounds(viewport_bounds))
            .child(edge_ground(Edge::Top, TOP_FADE, top))
            .child(edge_ground(Edge::Bottom, BAR_HEIGHT + BOTTOM_FADE, bottom))
            .child(
                div()
                    .absolute()
                    .left(px(shift))
                    .w(px(width))
                    .top(px(-offset))
                    .child(measure(content, cx.entity_id()))
                    .child(self.tab_list(top, bottom, glass_y, cx)),
            )
            .children(peers)
            .child(edge_fade(Edge::Top, TOP_FADE, top, false))
            .child(edge_fade(
                Edge::Bottom,
                BAR_HEIGHT + BOTTOM_FADE,
                bottom,
                true,
            ))
            .child(
                div()
                    .absolute()
                    .left_0()
                    .right_0()
                    .bottom_0()
                    .child(self.space_bar(cx)),
            )
    }

    fn toolbar(&self, height: f32, cx: &mut Context<Self>) -> impl IntoElement {
        let turn = self.reload_turn.value;
        let loading = self.current().is_some_and(|site| site.loading);
        let hosted = self.hosted();
        let history =
            |name, glyph, enabled| {
                let glyph = icon(glyph, 16.);
                if enabled {
                    icon_button(name, glyph)
                        .on_click(cx.listener(move |this, _: &ClickEvent, _, _| {
                            this.active_command(name, "")
                        }))
                        .into_any_element()
                } else {
                    disabled_button(name, glyph).into_any_element()
                }
            };
        div()
            .id("toolbar")
            .h(px(height))
            .flex_none()
            .flex()
            .items_center()
            .justify_end()
            .gap_0p5()
            .when(!hosted, crate::frame::title_bar)
            .child(
                icon_button("sidebar", icon("sidebar", 16.)).on_click(cx.listener(
                    |this, _: &ClickEvent, _, cx| {
                        if !this.command("collapse", 0, "") {
                            this.toggle_sidebar(cx);
                        }
                    },
                )),
            )
            .child(history("back", "chevron-left", self.can_go_back))
            .child(history("forward", "chevron-right", self.can_go_forward))
            .child(
                icon_button(
                    "reload",
                    if loading {
                        icon("x", 16.)
                    } else {
                        icon("reload", 16.)
                            .with_transformation(Transformation::rotate(radians(turn * TAU)))
                    },
                )
                .on_click(cx.listener(|this, _: &ClickEvent, _, cx| this.reload(cx))),
            )
    }

    fn address_field(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let host = self
            .current()
            .map(|site| site.host.clone())
            .filter(|host| !host.is_empty());
        // A private window says so: before its page's host, or, with none,
        // in the field's prompt.
        let empty = host.is_none() && self.query.is_none();
        div()
            .id("address")
            .h(px(36.))
            .flex_none()
            .flex()
            .items_center()
            .pr(px(6.))
            .rounded(px(TILE_RADIUS))
            .bg(white(0.07))
            .hover_style(|s| s.bg(white(0.095)))
            .child(
                div()
                    .id("address-editor")
                    .flex_1()
                    .min_w_0()
                    .h_full()
                    .flex()
                    .items_center()
                    .gap_2()
                    .pl(px(12.))
                    .pr(px(4.))
                    .cursor_text()
                    .when(self.hosted(), |field| {
                        field.on_click(cx.listener(|this, _: &ClickEvent, _, _| {
                            this.edit_address();
                        }))
                    })
                    .when(self.private && !empty, |field| {
                        field.child(
                            div()
                                .flex_none()
                                .text_color(rgb(0xb7a6ff))
                                .font_weight(FontWeight::MEDIUM)
                                .child("Private"),
                        )
                    })
                    .when(self.insecure, |field| {
                        field.child(
                            div()
                                .text_color(rgb(0xff978f))
                                .font_weight(FontWeight::MEDIUM)
                                .child("Not secure"),
                        )
                    })
                    .child(
                        div()
                            .flex_1()
                            .min_w_0()
                            .overflow_hidden()
                            .whitespace_nowrap()
                            .overflow_fade(gpui::Edges {
                                right: px(TITLE_FADE).into(),
                                ..Default::default()
                            })
                            .font_weight(FontWeight::MEDIUM)
                            .text_color(if !empty {
                                white(0.92)
                            } else if self.private {
                                hsla(0.699, 1., 0.826, 0.65)
                            } else {
                                white(0.4)
                            })
                            .child(match &self.query {
                                // A search shows as the engine and the query.
                                Some((engine, terms)) => div()
                                    .flex()
                                    .items_center()
                                    .gap(px(6.))
                                    .child(engine.clone())
                                    .child(div().text_color(white(0.28)).child("/"))
                                    .child(div().text_color(white(0.55)).child(terms.clone()))
                                    .into_any_element(),
                                None => host
                                    .unwrap_or_else(|| {
                                        if self.private {
                                            "Search privately".into()
                                        } else {
                                            "Search or enter URL".into()
                                        }
                                    })
                                    .into_any_element(),
                            }),
                    ),
            )
            .child(self.extensions_button(cx))
            .child(
                div()
                    .id("page-info")
                    .cursor_default()
                    .size(px(23.))
                    .flex_none()
                    .rounded(px(6.))
                    .flex()
                    .items_center()
                    .justify_center()
                    .child(icon("sliders", 15.).text_color(white(0.5)))
                    .when(self.hosted(), |button| {
                        button
                            .hover_style(|s| s.bg(white(0.08)))
                            .on_click(cx.listener(|this, _: &ClickEvent, _, cx| {
                                cx.stop_propagation();
                                this.active_command("page-info", "");
                            }))
                    }),
            )
    }

    /// The address row's extensions button: Chromium's extensions menu, and
    /// extension popups, hang from it, as the toolbar is hidden.
    fn extensions_button(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let bounds = self.extensions_bounds.clone();
        div()
            .id("extensions")
            .relative()
            .cursor_default()
            .size(px(23.))
            .flex_none()
            .rounded(px(6.))
            .flex()
            .items_center()
            .justify_center()
            .when(self.extensions_menu, |button| button.bg(white(0.08)))
            .child(
                icon("puzzle", 15.).text_color(white(if self.extensions_menu { 0.8 } else { 0.5 })),
            )
            .child(record_bounds(bounds.clone()))
            .when(self.hosted(), |button| {
                button
                    .hover_style(|s| s.bg(white(0.08)))
                    // The open menu closes as the press reaches the window;
                    // a press while it was open only closes it.
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(|this, _: &MouseDownEvent, _, _| {
                            this.extensions_dismiss = this.extensions_menu;
                        }),
                    )
                    .on_click(cx.listener(move |this, _: &ClickEvent, _, cx| {
                        cx.stop_propagation();
                        if std::mem::take(&mut this.extensions_dismiss) {
                            return;
                        }
                        let b = bounds.get();
                        let rect = format!(
                            "{},{},{},{}",
                            f32::from(b.origin.x),
                            f32::from(b.origin.y),
                            f32::from(b.size.width),
                            f32::from(b.size.height)
                        );
                        this.command("extensions", this.selection.unwrap_or(0), &rect);
                    }))
            })
    }

    /// The command bar over a faint scrim, `open` of the way in. The pane
    /// grows into place from a touch smaller while its contents fade in a
    /// beat behind, so the glass leads and the text follows; closing, it all
    /// goes quicker. Chromium's text field sits over the top row while
    /// editing; fading out, the shell draws the text in its place.
    fn command_bar(
        &self,
        bar: Bounds<Pixels>,
        open: f32,
        window: &Window,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        // Tabbing into a site, its chip fades in and a glow in the site's
        // colour swells behind the bar, then settles to a faint one.
        let flare = self
            .site_stamp
            .filter(|_| self.site_on)
            .map_or(0., |at| pulse(at.elapsed().as_secs_f32(), 0.14));
        let site_t = self.site_t.value.clamp(0., 1.);
        let site = self.site.as_ref().filter(|_| site_t > 0.001);

        let scale = lerp(0.96, 1., open);
        let (x, y) = (f32::from(bar.origin.x), f32::from(bar.origin.y));
        let (w, h) = (f32::from(bar.size.width), f32::from(bar.size.height));
        // Scaled about the text row's middle, where the eye already is.
        let pivot = (x + w / 2., y + BAR_FIELD / 2.);
        let shell = Bounds::new(
            point(
                px(pivot.0 - (pivot.0 - x) * scale),
                px(pivot.1 - (pivot.1 - y) * scale),
            ),
            gpui::size(px(w * scale), px(h * scale)),
        );
        if let Some(glass) = &self.bar_glass {
            glass.place(shell, shell, open);
        }
        let content = ((open - 0.2) / 0.8).clamp(0., 1.);
        let editing = self.editing;
        let has_rows = !self.suggestions.is_empty();

        // The glow behind the pane takes the site's colour while it is searched.
        let coloured = site.is_some_and(|site| site.accent.is_some());
        let mut shadows = vec![
            BoxShadow::new(px(0.), px(24.), black(0.34)).blur_radius(px(64.)),
            BoxShadow::new(px(0.), px(4.), black(0.16)).blur_radius(px(12.)),
        ];
        if let Some(site) = site {
            let strength = if coloured { 1. } else { 0.4 };
            shadows.push(
                BoxShadow::new(
                    px(0.),
                    px(0.),
                    site.tint(0.5, (0.12 * site_t + 0.3 * flare) * strength),
                )
                .blur_radius(px(44. + 24. * flare)),
            );
        }

        // The chip sits where the text began; the text moves past it.
        let badge_w = site.map_or(0., |site| site.width(window));
        let badge = site.map(|site| {
            let size = lerp(0.9, 1., site_t);
            let (bw, bh) = (badge_w * size, BADGE_HEIGHT * size);
            div()
                .absolute()
                .left(px(BAR_TEXT_LEFT - 2. + (badge_w - bw) / 2.))
                .top(px((BAR_FIELD - bh) / 2.))
                .w(px(bw))
                .h(px(bh))
                .rounded(px(8. * size))
                .opacity(site_t)
                .bg(site.fill())
                .flex()
                .items_center()
                .justify_center()
                .whitespace_nowrap()
                .text_size(px(13. * size))
                .font_weight(FontWeight::SEMIBOLD)
                .text_color(white(1.))
                .child(site.name.clone())
        });
        // "Search YouTube [tab]" on the right while Tab would search a site.
        let hint_t = self.hint_t.value.clamp(0., 1.);
        let hint = self.tab_hint.as_ref().filter(|_| hint_t > 0.001).map(|hint| {
            div()
                .absolute()
                .right(px(16. - 4. * (1. - hint_t)))
                .top_0()
                .h(px(BAR_FIELD))
                .flex()
                .items_center()
                .gap(px(8.))
                .opacity(hint_t)
                .whitespace_nowrap()
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(6.))
                        .text_size(px(13.))
                        .text_color(white(0.45))
                        .child(hint.hint_text()),
                )
                .child(
                    div()
                        .h(px(20.))
                        .px(px(6.))
                        .flex()
                        .items_center()
                        .rounded(px(5.))
                        .bg(white(0.1))
                        .text_size(px(11.))
                        .font_weight(FontWeight::MEDIUM)
                        .text_color(white(0.7))
                        .child("tab"),
                )
        });
        // One pane under the rows: it glides to the highlighted one, carrying
        // what Enter does there.
        let glide = self.glide_alpha.value.clamp(0., 1.);
        let enter = self
            .highlighted
            .and_then(|ix| self.suggestions.get(ix))
            .map(|row| row.hint.clone())
            .filter(|hint| !hint.is_empty());
        let glider = div()
            .absolute()
            .left(px(BAR_PAD))
            .right(px(BAR_PAD))
            .top(px(BAR_PAD + self.glide_y.value * (SUGGESTION_HEIGHT + SUGGESTION_GAP)))
            .h(px(SUGGESTION_HEIGHT))
            // Concentric with the bar's corners.
            .rounded(px(BAR_RADIUS - BAR_PAD))
            .bg(white(0.12 * glide))
            .flex()
            .items_center()
            .justify_end()
            .pr(px(12.))
            .when_some(enter, |pane, hint| {
                pane.child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(8.))
                        .opacity(glide)
                        .text_size(px(12.))
                        .text_color(white(0.5))
                        .child(hint)
                        .child(
                            div()
                                .size(px(20.))
                                .flex()
                                .items_center()
                                .justify_center()
                                .rounded(px(5.))
                                .bg(white(0.1))
                                .child(icon("return", 12.).text_color(white(0.7))),
                        ),
                )
            });

        div()
            .absolute()
            .inset_0()
            .child(
                // The scrim: the page recedes a little. While editing it takes
                // every click, and a click on it only closes the bar.
                div()
                    .id("bar-scrim")
                    .absolute()
                    .inset_0()
                    .bg(black(0.16 * open))
                    .when(editing, |scrim| {
                        scrim
                            .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
                            .on_mouse_down(MouseButton::Right, |_, _, cx| cx.stop_propagation())
                    }),
            )
            .child(
                // The pane: glass under (AppKit's, placed above), a dark veil
                // over it for white text on any page, a hairline of light at
                // its edge and a long soft shadow.
                div()
                    .absolute()
                    .left(shell.origin.x)
                    .top(shell.origin.y)
                    .w(shell.size.width)
                    .h(shell.size.height)
                    .rounded(px(BAR_RADIUS * scale))
                    .opacity(open)
                    .bg(if self.bar_glass.is_some() {
                        hsla(0., 0., 0.07, 0.5)
                    } else {
                        hsla(0., 0., 0.12, 0.97)
                    })
                    .border_1()
                    .border_color(white(0.1))
                    .shadow(shadows),
            )
            .child(
                div()
                    .id("bar")
                    .absolute()
                    .left(bar.origin.x)
                    .top(bar.origin.y)
                    .w(bar.size.width)
                    .h(bar.size.height)
                    .rounded(px(BAR_RADIUS))
                    .overflow_hidden()
                    .opacity(content)
                    .flex()
                    .flex_col()
                    .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
                    .child(
                        div()
                            .flex_none()
                            .h(px(BAR_FIELD))
                            .relative()
                            .child(
                                div()
                                    .absolute()
                                    .left(px(20.))
                                    .top(px((BAR_FIELD - 18.) / 2.))
                                    .child(icon("search", 18.).text_color(white(0.5))),
                            )
                            .children(badge)
                            .children(hint)
                            // Fading out, the text Chromium's field showed.
                            .when(!editing, |row| {
                                row.child(
                                    div()
                                        .absolute()
                                        .left(px(BAR_TEXT_LEFT + 2. + site_t * (badge_w + 8.)))
                                        .right(px(18.))
                                        .top(px(((BAR_FIELD - BAR_TEXT_HEIGHT) / 2.).round()))
                                        .h(px(BAR_TEXT_HEIGHT))
                                        .flex()
                                        .items_center()
                                        .overflow_hidden()
                                        .whitespace_nowrap()
                                        .text_size(px(18.))
                                        .text_color(white(0.95))
                                        .child(self.bar_text.clone()),
                                )
                            }),
                    )
                    .when(has_rows, |bar| {
                        bar.child(div().flex_none().h(px(1.)).bg(white(0.08)))
                            .child(
                                div()
                                    .relative()
                                    .flex()
                                    .flex_col()
                                    .gap(px(SUGGESTION_GAP))
                                    .p(px(BAR_PAD))
                                    .child(glider)
                                    .children(self.suggestions.iter().enumerate().map(
                                        |(ix, row)| self.suggestion(ix, row, cx),
                                    )),
                            )
                    }),
            )
            .into_any_element()
    }

    fn suggestion(&self, ix: usize, row: &SuggestionRow, cx: &mut Context<Self>) -> AnyElement {
        let highlighted = self.highlighted == Some(ix);
        let glyph = match row.kind.as_ref() {
            "search" => "search",
            "history" => "clock",
            "tab" => "tab",
            "setting" => "sliders",
            _ => "globe",
        };
        let leading = match &row.icon {
            Some(favicon) => favicon
                .image()
                .size(px(18.))
                .flex_none()
                .rounded(px(4.))
                .into_any_element(),
            None => icon(glyph, 18.)
                .text_color(white(if highlighted { 0.8 } else { 0.5 }))
                .into_any_element(),
        };
        div()
            .id(("suggestion", ix))
            .flex_none()
            .h(px(SUGGESTION_HEIGHT))
            .flex()
            .items_center()
            .gap(px(12.))
            .px(px(12.))
            // The pointer moves the highlight (the glider), as the arrow keys
            // do, without changing what is typed. Only a real move counts:
            // rows changing under a resting pointer don't take it.
            .on_mouse_move(cx.listener(move |this, _: &MouseMoveEvent, _, cx| {
                if this.editing && this.highlighted != Some(ix) {
                    this.highlighted = Some(ix);
                    this.command("suggestion-point", 0, &ix.to_string());
                    cx.notify();
                }
            }))
            .on_mouse_down(
                MouseButton::Left,
                cx.listener(move |this, _: &MouseDownEvent, _, cx| {
                    cx.stop_propagation();
                    this.command("suggestion", 0, &ix.to_string());
                }),
            )
            .child(leading)
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .flex()
                    .items_baseline()
                    .gap(px(8.))
                    .overflow_hidden()
                    .whitespace_nowrap()
                    .child(
                        div()
                            .flex_shrink(1.)
                            .min_w_0()
                            .truncate()
                            .text_size(px(14.))
                            .font_weight(FontWeight::MEDIUM)
                            .text_color(white(0.94))
                            .child(row.title.clone()),
                    )
                    .when(!row.detail.is_empty(), |text| {
                        text.child(
                            div()
                                .flex_shrink(1.)
                                .min_w(px(40.))
                                .truncate()
                                .text_size(px(13.))
                                .text_color(white(0.45))
                                .child(row.detail.clone()),
                        )
                    }),
            )
            // The highlight carries the hint; the row leaves it room.
            .when(highlighted && !row.hint.is_empty(), |item| item.pr(px(150.)))
            .into_any_element()
    }

    fn pinned_grid(&self, grid: Grid, cx: &mut Context<Self>) -> impl IntoElement {
        let dragged = self.drag.filter(|drag| drag.active).map(|drag| drag.id);
        let dragging = dragged.is_some();
        div()
            .relative()
            .mt(px(8.))
            .h(px(grid_height(self.grid_rows.value)))
            .child(record_bounds(self.grid_bounds.clone()))
            .children(
                self.pinned
                    .iter()
                    .filter(|item| Some(item.id) != dragged)
                    .map(|item| {
                        let id = item.id;
                        let site = &item.site;
                        let selected = self.selection == Some(id);
                        let glass = self.tile_glass.clone().filter(|_| selected);
                        let plain = self.tile_glass.is_none();
                        let lift = item.lift.value;
                        // Whole-pixel edges, so a row of tiles fills the
                        // width exactly at any count.
                        let left = (item.x.value * grid.step_x()).round();
                        let right = (item.x.value * grid.step_x() + grid.tile).round();
                        div()
                            .id(("pinned", id as usize))
                            .absolute()
                            .left(px(left))
                            .top(px(item.y.value * TILE_STEP))
                            .w(px(right - left))
                            .h(px(TILE_HEIGHT))
                            .flex()
                            .items_center()
                            .justify_center()
                            .rounded(px(TILE_RADIUS))
                            .when(!selected, |s| {
                                s.border_1()
                                    .border_color(white(0.05))
                                    .bg(white(0.06))
                                    .when(!dragging, |s| s.hover_style(|s| s.bg(white(0.09))))
                            })
                            .when(selected, |s| {
                                s.shadow(edge_glow(site.color)).child(favicon_bloom(site))
                            })
                            // Without liquid glass, a plain raised tile.
                            .when(selected && plain, |s| s.bg(white(0.14)))
                            .when_some(glass, |s, glass| {
                                s.child(on_layout(move |bounds, window| {
                                    let everywhere =
                                        Bounds::new(point(px(0.), px(0.)), window.viewport_size());
                                    glass.place(everywhere, bounds, 1.)
                                }))
                            })
                            // Just dropped: still lifted, settling flat.
                            .when(lift > 0.01, |s| {
                                s.bg(hsla(0., 0., lifted_lightness(selected), lift))
                                    .shadow(lifted(lift))
                            })
                            .child(favicon(site, 18.))
                            .when(site.audible || site.muted, |s| {
                                s.child(
                                    self.speaker(id, site.muted, 20., 12., cx)
                                        .absolute()
                                        .top(px(2.))
                                        .right(px(2.)),
                                )
                            })
                            .on_mouse_down(
                                MouseButton::Left,
                                cx.listener(move |this, event: &MouseDownEvent, _, _| {
                                    this.press(Zone::Pinned, id, event)
                                }),
                            )
                            .when(self.hosted(), |tile| {
                                tile.on_mouse_down(
                                    MouseButton::Middle,
                                    cx.listener(move |this, _: &MouseDownEvent, _, cx| {
                                        this.close_tab(id, cx)
                                    }),
                                )
                            })
                            .on_mouse_down(
                                MouseButton::Right,
                                cx.listener(move |this, event: &MouseDownEvent, _, cx| {
                                    cx.stop_propagation();
                                    this.tab_menu(id, event);
                                }),
                            )
                            .on_click(cx.listener(move |this, _: &ClickEvent, _, cx| {
                                if !this.just_dragged {
                                    this.select(id, cx)
                                }
                            }))
                    }),
            )
    }

    fn tab_list(
        &self,
        top: f32,
        bottom: f32,
        glass_y: Option<(f32, f32)>,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let dragged = self.drag.filter(|drag| drag.active).map(|drag| drag.id);
        let dragging = dragged.is_some();
        let new_tab_y = row_top(self.new_tab_y.value);
        let height = list_height(self.new_tab_y.target().max(self.new_tab_y.value));
        let selected = self.selected_run();
        let viewport = self.viewport.get();
        // A restored window can have hundreds of live tabs. Cull using the
        // current spring positions, so a reordered row stays visible in flight.
        let cull = self.hosted() && viewport > 0.;
        div()
            .relative()
            .h(px(height))
            .children(glass_y.map(|span| self.selection_pill(top, bottom, span)))
            .children(self.split_backdrops(selected, self.drag.filter(|drag| drag.active)))
            .children(
                self.tabs
                    .iter()
                    .enumerate()
                    .filter(|(_, item)| {
                        let y = row_top(item.y.value) - self.offset;
                        !self.drag.is_some_and(|drag| drag.active && drag.holds(item.id))
                            && (!cull || (-2. * PITCH..=viewport + PITCH).contains(&y))
                    })
                    .map(|(index, item)| {
                        let selected = selected.is_some_and(|(a, b)| (a..=b).contains(&index));
                        self.tab_row(item, selected, glass_y, dragging, cx)
                    }),
            )
            .child(
                div()
                    .id("new-tab")
                    .group("new-tab")
                    .absolute()
                    .left(px(INSET))
                    .right(px(INSET))
                    .top(px(new_tab_y))
                    .h(px(ROW_HEIGHT))
                    .flex()
                    .items_center()
                    .gap(px(10.))
                    .px(px(10.))
                    .rounded(px(ROW_RADIUS))
                    .text_color(white(0.5))
                    .when(!dragging, |s| {
                        s.hover_style(|s| s.bg(white(0.05)).text_color(white(0.8)))
                    })
                    .on_hover(cx.listener(move |this, hovered: &bool, _, cx| {
                        this.hover_row(Row::NewTab, *hovered, cx)
                    }))
                    .child(
                        icon("plus", 16.)
                            .text_color(white(0.5))
                            .group_hover_style("new-tab", |s| s.text_color(white(0.8))),
                    )
                    .child("New Tab")
                    .on_click(cx.listener(|this, _: &ClickEvent, _, cx| this.new_tab(cx))),
            )
    }

    /// Under each split view's tabs, the pair a split shows side by side:
    /// one faint pane joining their rows. The selected split has the glass
    /// instead; a dragged tab leaves its pair's pane.
    fn split_backdrops(
        &self,
        selected: Option<(usize, usize)>,
        drag: Option<Drag>,
    ) -> Vec<AnyElement> {
        split_backdrops(&self.tabs, |first, end, run| {
            selected.is_some_and(|(a, b)| first <= b && a < end)
                || run.iter().any(|item| drag.is_some_and(|drag| drag.holds(item.id)))
        })
    }

    /// Under the selected tabs, from the top of the first to the bottom of
    /// the last: the glass's anchor (or, without glass, a plain raised pill
    /// that grows the same way).
    fn selection_pill(&self, top: f32, bottom: f32, (y, end): (f32, f32)) -> AnyElement {
        let fades = (top, bottom);
        let viewport = self.viewport_bounds.clone();
        let glass = self.tab_glass.clone();
        let plain = glass.is_none();
        div()
            .absolute()
            .left(px(INSET))
            .right(px(INSET))
            .top(px(y))
            .h(px(end - y))
            .rounded(px(ROW_RADIUS))
            .when(plain, |s| s.bg(white(0.11)).shadow(raised()))
            .when_some(glass, |s, glass| {
                s.child(on_layout(move |bounds, _| {
                    let viewport = viewport.get();
                    glass.place(viewport, bounds, pill_alpha(viewport, bounds, fades))
                }))
            })
            .into_any_element()
    }

    /// Chromium's menu for a tab, where it was right-clicked: reload,
    /// duplicate, pin, mute, copy its link, move it to another space, close.
    fn tab_menu(&self, id: Id, event: &MouseDownEvent) {
        if self.hosted() {
            let (x, y) = (f32::from(event.position.x), f32::from(event.position.y));
            self.command("tab-menu", id, &format!("{x},{y}"));
        }
    }

    /// A tab's speaker: shown while it plays sound or is muted; a click
    /// mutes or unmutes it.
    fn speaker(
        &self,
        id: Id,
        muted: bool,
        size: f32,
        glyph: f32,
        cx: &mut Context<Self>,
    ) -> gpui::Stateful<gpui::Div> {
        div()
            .id(("speaker", id as usize))
            .group("speaker")
            .size(px(size))
            .flex()
            .items_center()
            .justify_center()
            .rounded(px(size * 0.3))
            .hover_style(|s| s.bg(white(0.1)))
            .child(
                icon(if muted { "speaker-off" } else { "speaker" }, glyph)
                    .text_color(white(if muted { 0.4 } else { 0.62 }))
                    .group_hover_style("speaker", |s| s.text_color(white(0.95))),
            )
            // Not a press on the tab: no drag from here.
            .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
            .on_click(cx.listener(move |this, _: &ClickEvent, _, cx| {
                cx.stop_propagation();
                this.command("mute", id, if muted { "0" } else { "1" });
            }))
    }

    fn tab_row(
        &self,
        item: &Item,
        selected: bool,
        glass_y: Option<(f32, f32)>,
        dragging: bool,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let id = item.id;
        let site = &item.site;
        let y = row_top(item.y.value);
        let hovered = !dragging && self.hovered_row == Some(Row::Tab(id));
        // How much of this row the selected tabs' glass covers (0..1).
        let covered = glass_y.map_or(0., |(top, bottom)| {
            ((bottom.min(y + ROW_HEIGHT) - top.max(y)) / ROW_HEIGHT).clamp(0., 1.)
        });
        let lift = item.lift.value;
        let audio = site.audible || site.muted;
        // The title makes way for the close button on hover. A speaker sits
        // beside the close button's place, hover or not: were it to step
        // aside as the close button came, a click meant for it would close
        // the tab.
        let room = if audio {
            CLOSE_ROOM + AUDIO_ROOM
        } else if hovered {
            CLOSE_ROOM
        } else {
            0.
        };

        div()
            .id(("tab", id as usize))
            .absolute()
            .left(px(INSET))
            .right(px(INSET))
            .top(px(y))
            .h(px(ROW_HEIGHT))
            .flex()
            .items_center()
            .gap(px(10.))
            .pl(px(10.))
            .pr(px(10.))
            .rounded(px(ROW_RADIUS))
            .opacity(item.appear.value)
            .on_hover(cx.listener(move |this, hovered: &bool, _, cx| {
                this.hover_row(Row::Tab(id), *hovered, cx)
            }))
            // The hover highlight, fading only as the gliding glass covers it.
            .when(hovered, |s| s.bg(white(0.05 * (1. - covered))))
            // Just dropped: still lifted, settling flat onto its glass.
            .when(lift > 0.01, |s| {
                s.bg(hsla(0., 0., lifted_lightness(selected), lift))
                    .shadow(lifted(lift))
            })
            .child(favicon(site, 16.))
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .overflow_hidden()
                    .whitespace_nowrap()
                    .overflow_fade(gpui::Edges {
                        right: px(TITLE_FADE).into(),
                        ..Default::default()
                    })
                    // Full width; the title only makes way while the close
                    // button shows, on hover.
                    .mr(px(room))
                    // A split shown: its other pane, not the one typing
                    // goes to, a step back.
                    .text_color(white(if !selected {
                        0.74
                    } else if site.split != 0 && self.selection != Some(id) {
                        0.8
                    } else {
                        0.96
                    }))
                    .child(site.title.clone()),
            )
            .when(audio, |s| {
                s.child(
                    self.speaker(id, site.muted, 24., 14., cx)
                        .absolute()
                        .right(px(6. + 24.))
                        .top(px((ROW_HEIGHT - 24.) / 2.)),
                )
            })
            .when(hovered, |s| {
                s.child(
                    div()
                        .id(("close", id as usize))
                        .group("close")
                        .absolute()
                        .right(px(6.))
                        .top(px((ROW_HEIGHT - 24.) / 2.))
                        .size(px(24.))
                        .flex()
                        .items_center()
                        .justify_center()
                        .rounded(px(7.))
                        .hover_style(|s| s.bg(white(0.1)))
                        .child(
                            icon("x", 14.)
                                .text_color(white(0.55))
                                .group_hover_style("close", |s| s.text_color(white(0.95))),
                        )
                        // Not a press on the tab: no drag from here.
                        .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
                        .on_click(cx.listener(move |this, _: &ClickEvent, _, cx| {
                            cx.stop_propagation();
                            this.close_tab(id, cx);
                        })),
                )
            })
            .on_mouse_down(
                MouseButton::Left,
                cx.listener(move |this, event: &MouseDownEvent, _, _| {
                    this.press(Zone::Tabs, id, event)
                }),
            )
            // Middle-click closes, as in every browser.
            .on_mouse_down(
                MouseButton::Middle,
                cx.listener(move |this, _: &MouseDownEvent, _, cx| this.close_tab(id, cx)),
            )
            .on_mouse_down(
                MouseButton::Right,
                cx.listener(move |this, event: &MouseDownEvent, _, cx| {
                    cx.stop_propagation();
                    this.tab_menu(id, event);
                }),
            )
            .on_click(cx.listener(move |this, event: &ClickEvent, _, cx| {
                if event.standard_click() && !this.just_dragged {
                    if event.modifiers().shift {
                        this.select_to(id, cx)
                    } else {
                        this.select(id, cx)
                    }
                }
            }))
            .into_any_element()
    }

    /// The lifted item, following the pointer: a tab's row over the list,
    /// a tile over the pinned grid, morphing between the two.
    fn floating(&self, drag: &Drag, grid: Grid) -> Vec<AnyElement> {
        let list = self.list(drag.origin.zone);
        let Some(item) = list.iter().find(|item| item.id == drag.id) else {
            return Vec::new();
        };
        let rect = self.floating_rect(drag, grid);
        // A split's other tab, carried beside it on one card.
        if let Some((partner, above)) = drag.pair
            && let Some(other) = list.iter().find(|item| item.id == partner)
        {
            let y = rect.y + if above { -PITCH } else { PITCH };
            let pane = Rect { y: rect.y.min(y), h: PITCH + ROW_HEIGHT, ..rect };
            let lift = drag.lift.value.clamp(0., 1.);
            let chosen = self.selection == Some(item.id) || self.selection == Some(partner);
            let lightness = if chosen { LIFTED_SELECTED } else { lerp(GROUND, LIFTED, lift) };
            return vec![
                div()
                    .absolute()
                    .left(px(pane.x))
                    .top(px(pane.y))
                    .w(px(pane.w))
                    .h(px(pane.h))
                    .rounded(px(ROW_RADIUS))
                    .bg(hsla(0., 0., lightness, 1.))
                    .shadow(lifted(lift))
                    .into_any_element(),
                self.floating_card(drag, item, rect, "floating", false),
                self.floating_card(drag, other, Rect { y, ..rect }, "floating-pair", false),
            ];
        }
        vec![self.floating_card(drag, item, rect, "floating", true)]
    }

    /// One lifted row; `backed`, on its own card, else on its pair's.
    fn floating_card(
        &self,
        drag: &Drag,
        item: &Item,
        rect: Rect,
        key: &'static str,
        backed: bool,
    ) -> AnyElement {
        let m = drag.morph.value.clamp(0., 1.);
        let selected = self.selection == Some(item.id);
        let lift = drag.lift.value.clamp(0., 1.);
        // From the row's own look (the ground, or its glass when selected)
        // up to lifted. Opaque throughout: it passes over other rows.
        let lightness = if selected {
            LIFTED_SELECTED
        } else {
            lerp(GROUND, LIFTED, lift)
        };
        let icon_size = lerp(16., 18., m);
        let icon_left = lerp(10., (rect.w - icon_size) / 2., m);
        let title_left = 10. + 16. + 10.;
        div()
            .id(key)
            .absolute()
            .left(px(rect.x))
            .top(px(rect.y))
            .w(px(rect.w))
            .h(px(rect.h))
            .rounded(px(lerp(ROW_RADIUS, TILE_RADIUS, m)))
            .when(backed, |s| s.bg(hsla(0., 0., lightness, 1.)).shadow(lifted(lift)))
            .cursor(CursorStyle::ClosedHand)
            .child(
                div()
                    .absolute()
                    .left(px(icon_left))
                    .top(px((rect.h - icon_size) / 2.))
                    .child(favicon(&item.site, icon_size)),
            )
            .child(
                div()
                    .absolute()
                    .top_0()
                    .bottom_0()
                    .left(px(title_left))
                    .right(px(10.))
                    .flex()
                    .items_center()
                    .overflow_hidden()
                    .whitespace_nowrap()
                    .overflow_fade(gpui::Edges {
                        right: px(TITLE_FADE).into(),
                        ..Default::default()
                    })
                    .opacity((1. - m * 2.5).max(0.))
                    .text_color(white(if selected { 0.96 } else { 0.8 }))
                    .child(item.site.title.clone()),
            )
            .into_any_element()
    }

    /// A space beside the current one, sliding in during a swipe: its tabs
    /// as they stand at its own scroll position, its selection on glass.
    fn peer_list(&self, ix: usize, left: f32) -> AnyElement {
        let space = &self.spaces[ix];
        let viewport = self.viewport_bounds.clone();
        // The selected tab, or its split view's two: the glass spans what
        // it will when the space lands.
        let run = space.selection.and_then(|id| split_run(&space.tabs, id));
        let selected = run.map(run_span);
        let chosen: Vec<Id> = run.into_iter().flatten().map(|item| item.id).collect();
        let glass = self.peer_glass.clone();
        let plain = glass.is_none();
        div()
            .absolute()
            .left(px(left))
            .w(px(self.sidebar_width))
            .top(px(-space.scroll))
            .h(px(list_height(space.tabs.len() as f32)))
            .children(split_backdrops(&space.tabs, |_, _, run| {
                run.iter().any(|item| chosen.contains(&item.id))
            }))
            .children(selected.map(|(y, bottom)| {
                div()
                    .absolute()
                    .left(px(INSET))
                    .right(px(INSET))
                    .top(px(y))
                    .h(px(bottom - y))
                    .rounded(px(ROW_RADIUS))
                    .when(plain, |s| s.bg(white(0.11)).shadow(raised()))
                    .when_some(glass, |s, glass| {
                        s.child(on_layout(move |bounds, _| {
                            glass.place(viewport.get(), bounds, 1.)
                        }))
                    })
            }))
            .children(space.tabs.iter().map(|item| {
                let selected = chosen.contains(&item.id);
                div()
                    .absolute()
                    .left(px(INSET))
                    .right(px(INSET))
                    .top(px(row_top(item.y.value)))
                    .h(px(ROW_HEIGHT))
                    .flex()
                    .items_center()
                    .gap(px(10.))
                    .px(px(10.))
                    .child(favicon(&item.site, 16.))
                    .child(
                        div()
                            .flex_1()
                            .min_w_0()
                            .overflow_hidden()
                            .whitespace_nowrap()
                            .overflow_fade(gpui::Edges {
                                right: px(TITLE_FADE).into(),
                                ..Default::default()
                            })
                            .text_color(white(if selected { 0.96 } else { 0.74 }))
                            .child(item.site.title.clone()),
                    )
            }))
            .child(
                div()
                    .absolute()
                    .left(px(INSET))
                    .right(px(INSET))
                    .top(px(row_top(space.tabs.len() as f32)))
                    .h(px(ROW_HEIGHT))
                    .flex()
                    .items_center()
                    .gap(px(10.))
                    .px(px(10.))
                    .text_color(white(0.5))
                    .child(icon("plus", 16.).text_color(white(0.5)))
                    .child("New Tab"),
            )
            .into_any_element()
    }

    fn space_bar(&self, cx: &mut Context<Self>) -> impl IntoElement {
        div()
            .h(px(BAR_HEIGHT))
            .px(px(INSET))
            .pb(px(INSET))
            .flex_none()
            .flex()
            .items_center()
            .justify_between()
            .child(glyph_button("library", "⋯").when(self.hosted(), |button| {
                button.on_click(cx.listener(|this, _: &ClickEvent, _, _| {
                    this.active_command("navigate", "chrome://history/");
                }))
            }))
            .child(div().flex().children((0..self.spaces.len()).map(|ix| {
                // Lit by how much of its space is in view, so the
                // light slides along under the fingers.
                let lit = (1. - (self.strip.value - ix as f32).abs()).clamp(0., 1.);
                let name = self.spaces[ix].name.clone();
                let id = self.spaces[ix].id.clone();
                // Lit, a space's dot is its color; unlit, a dimmer one.
                let fill = match space_color(&self.spaces[ix].color) {
                    Some(color) => {
                        let channel = |shift: u32| ((color >> shift) & 0xff) as f32 / 255.;
                        let (h, s, l) = hsl([channel(16), channel(8), channel(0)]);
                        hsla(h, s, l, lerp(0.45, 1., lit))
                    }
                    None => white(lerp(0.25, 0.8, lit)),
                };
                div()
                    .id(("space", ix))
                    .when(!name.is_empty(), |dot| {
                        dot.tooltip(move |_, cx| cx.new(|_| Tip(name.clone())).into())
                    })
                    // Chromium's menu for it: rename, move, delete.
                    .on_mouse_down(
                        MouseButton::Right,
                        cx.listener(move |this, event: &MouseDownEvent, _, cx| {
                            cx.stop_propagation();
                            if this.hosted() && !id.is_empty() {
                                let (x, y) = (f32::from(event.position.x), f32::from(event.position.y));
                                this.command("space-menu", 0, &format!("{id},{x},{y}"));
                            }
                        }),
                    )
                    .group("space-dot")
                    .size(px(18.))
                    .flex()
                    .items_center()
                    .justify_center()
                    .rounded_full()
                    .hover_style(|s| s.bg(white(0.07)))
                    .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
                    .on_click(
                        cx.listener(move |this, _: &ClickEvent, _, cx| this.switch_space(ix, cx)),
                    )
                    .child(
                        div()
                            .size(px(lerp(6., 7., lit)))
                            .rounded_full()
                            .bg(fill),
                    )
            })))
            .child(
                glyph_button("new-space", "+")
                    .on_click(cx.listener(|this, event: &ClickEvent, _, cx| {
                        this.new_space(event.position(), cx)
                    })),
            )
    }
}

// Page

impl Browser {
    /// The inset web content. A placeholder page until there is an engine.
    /// `shift` keeps the content in place while the card's left edge moves
    /// right by that much (for a peeking sidebar).
    fn page(&self, shift: f32) -> impl IntoElement {
        let content = div()
            .absolute()
            .top_0()
            .bottom_0()
            .right_0()
            .left(px(-shift));
        let card = div()
            .size_full()
            .relative()
            .overflow_hidden()
            .rounded(px(CARD_RADIUS))
            .bg(rgb(0xfbfbfc))
            .text_color(rgb(0x1f2328))
            .shadow(vec![
                BoxShadow::new(px(0.), px(0.), black(0.5)).spread_radius(px(0.5)),
                BoxShadow::new(px(0.), px(1.), black(0.2)).blur_radius(px(3.)),
                BoxShadow::new(px(0.), px(8.), black(0.18)).blur_radius(px(24.)),
            ]);
        match self.current() {
            Some(site) if !site.host.is_empty() => {
                card.child(content.child(placeholder_page(site)))
            }
            _ => card.bg(rgb(0xf3f4f6)).child(
                content
                    .flex()
                    .items_center()
                    .justify_center()
                    .text_color(rgb(0x9ca3af))
                    .child("New Tab"),
            ),
        }
    }
}

fn placeholder_page(site: &Site) -> impl IntoElement {
    let bar = |w: f32, alpha: f32| div().h(px(10.)).w(px(w)).rounded_full().bg(black(alpha));
    div()
        .size_full()
        .flex()
        .flex_col()
        .child(
            div()
                .h(px(56.))
                .flex_none()
                .flex()
                .items_center()
                .gap_3()
                .px_6()
                .border_b_1()
                .border_color(black(0.06))
                .child(favicon(site, 22.))
                .child(
                    div()
                        .font_weight(FontWeight::SEMIBOLD)
                        .child(site.host.clone()),
                )
                .child(div().flex_1())
                .child(bar(56., 0.08))
                .child(bar(56., 0.08))
                .child(bar(72., 0.08)),
        )
        .child(
            div()
                .flex()
                .flex_col()
                .gap_4()
                .px(px(64.))
                .pt(px(72.))
                .child(
                    div()
                        .text_size(px(34.))
                        .font_weight(FontWeight::BOLD)
                        .child(site.title.clone()),
                )
                .child(bar(520., 0.07))
                .child(bar(460., 0.07))
                .child(bar(380., 0.07))
                .child(div().mt_6().flex().gap_4().children((0..3).map(|_| {
                    div()
                        .h(px(140.))
                        .w(px(200.))
                        .rounded(px(12.))
                        .bg(black(0.04))
                        .border_1()
                        .border_color(black(0.05))
                }))),
        )
}

// Pieces

/// A lifted item's lightness: opaque, so it reads above what it passes over.
fn lifted_lightness(selected: bool) -> f32 {
    if selected { LIFTED_SELECTED } else { LIFTED }
}

/// A lifted item's shadows, at `amount` (1 held, easing to 0 once dropped):
/// a soft drop shadow, a tight contact shadow and a hairline of light.
fn lifted(amount: f32) -> Vec<BoxShadow> {
    vec![
        BoxShadow::new(px(0.), px(10. * amount), black(0.42 * amount)).blur_radius(px(24.)),
        BoxShadow::new(px(0.), px(2. * amount), black(0.3 * amount)).blur_radius(px(6.)),
        BoxShadow::new(px(0.), px(0.), white(0.09 * amount))
            .spread_radius(px(0.5))
            .inset(),
    ]
}

fn raised() -> Vec<BoxShadow> {
    vec![BoxShadow::new(px(0.), px(1.), black(0.25)).blur_radius(px(2.))]
}

/// The runs of `tabs` that make a split view, each joined on one faint
/// pane, but those `skip` (given the run's range and items) passes over.
fn split_backdrops(
    tabs: &[Item],
    skip: impl Fn(usize, usize, &[Item]) -> bool,
) -> Vec<AnyElement> {
    let mut panes = Vec::new();
    let mut index = 0;
    while index < tabs.len() {
        let split = tabs[index].site.split;
        let mut end = index + 1;
        while split != 0 && end < tabs.len() && tabs[end].site.split == split {
            end += 1;
        }
        let run = &tabs[index..end];
        if run.len() > 1 && !skip(index, end, run) {
            let (top, bottom) = run_span(run);
            // Drawn a little inside the rows, so two splits in a row read
            // as two panes.
            let (top, bottom) = (top + 1.5, bottom - 1.5);
            panes.push(
                div()
                    .absolute()
                    .left(px(INSET))
                    .right(px(INSET))
                    .top(px(top))
                    .h(px(bottom - top))
                    .rounded(px(ROW_RADIUS))
                    .bg(white(0.045))
                    .border_1()
                    .border_color(white(0.05))
                    .into_any_element(),
            );
        }
        index = end;
    }
    panes
}

/// From the top of a run of rows' first to the bottom of its last, as
/// their springs have them now.
fn run_span(run: &[Item]) -> (f32, f32) {
    let ys = run.iter().map(|item| row_top(item.y.value));
    let top = ys.clone().fold(f32::MAX, f32::min);
    (top, ys.fold(f32::MIN, f32::max) + ROW_HEIGHT)
}

/// The split view `id`'s tab belongs to in `tabs`, both its rows; else just
/// its own.
fn split_run(tabs: &[Item], id: Id) -> Option<&[Item]> {
    let at = tabs.iter().position(|item| item.id == id)?;
    let split = tabs[at].site.split;
    if split == 0 {
        return Some(&tabs[at..=at]);
    }
    let first = tabs[..at].iter().rposition(|item| item.site.split != split).map_or(0, |i| i + 1);
    let end = tabs[at..].iter().position(|item| item.site.split != split).map_or(tabs.len(), |i| at + i);
    Some(&tabs[first..end])
}

fn favicon(site: &Site, size: f32) -> AnyElement {
    let image = site_icon(site, size);
    if !site.loading {
        return image;
    }
    // Loading a page shouldn't keep a sidebar display link running.
    div()
        .relative()
        .flex_none()
        .size(px(size))
        .child(image)
        .child(
            div()
                .absolute()
                .right(px(-2.))
                .bottom(px(-2.))
                .size(px(8.))
                .rounded_full()
                .border_1()
                .border_color(ground(1.))
                .bg(rgb(0x6caaff)),
        )
        .into_any_element()
}

fn site_icon(site: &Site, size: f32) -> AnyElement {
    let radius = px((size * 0.22).round());
    if let Some(glyph) = site.glyph {
        return div()
            .size(px(size))
            .flex_none()
            .flex()
            .items_center()
            .justify_center()
            .child(icon(glyph, size).text_color(white(0.6)))
            .into_any_element();
    }
    if let Some(icon) = &site.icon {
        return if site.needs_backing() {
            div()
                .size(px(size))
                .flex_none()
                .p(px(size * 0.1))
                .rounded(radius)
                .bg(white(0.92))
                .child(icon.image().size_full())
                .into_any_element()
        } else {
            icon.image()
                .size(px(size))
                .flex_none()
                .rounded(radius)
                .into_any_element()
        };
    }
    let letter: SharedString = monogram(site).into();
    div()
        .size(px(size))
        .flex_none()
        .flex()
        .items_center()
        .justify_center()
        .rounded(radius)
        .bg(rgb(site.color))
        .text_color(white(0.95))
        .text_size(px(size * 0.6))
        .font_weight(FontWeight::BOLD)
        .child(letter)
        .into_any_element()
}

/// A site without a favicon is marked by its domain's first letter, so an
/// error page ("Privacy error") still reads as the site it stands for; other
/// pages use their title's.
fn monogram(site: &Site) -> String {
    let from_host = !site.host.is_empty() && !site.host.contains("://") && !site.host.ends_with(':');
    let source = if from_host { &site.host } else { &site.title };
    source
        .chars()
        .find(|c| c.is_alphanumeric())
        .map(|c| c.to_uppercase().to_string())
        .unwrap_or_default()
}

fn icon_button(id: &'static str, icon: gpui::Svg) -> gpui::Stateful<gpui::Div> {
    div()
        .id(id)
        .group(id)
        .size(px(28.))
        .flex()
        .items_center()
        .justify_center()
        .rounded(px(8.))
        .hover_style(|s| s.bg(white(0.08)))
        .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
        .child(
            icon.text_color(white(0.55))
                .group_hover_style(id, |s| s.text_color(white(0.92))),
        )
}

/// Back and forward, with no history to go to.
fn disabled_button(id: &'static str, icon: gpui::Svg) -> impl IntoElement {
    div()
        .id(id)
        .size(px(28.))
        .flex()
        .items_center()
        .justify_center()
        .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
        .child(icon.text_color(white(0.22)))
}

/// A space's name over its dot.
struct Tip(SharedString);

impl Render for Tip {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        div()
            .px(px(8.))
            .py(px(4.))
            .rounded(px(6.))
            .bg(rgb(0x2b2b2d))
            .border_1()
            .border_color(white(0.1))
            .text_size(px(12.))
            .text_color(white(0.9))
            .child(self.0.clone())
    }
}

fn glyph_button(id: &'static str, glyph: impl IntoElement) -> gpui::Stateful<gpui::Div> {
    div()
        .id(id)
        .size(px(28.))
        .flex()
        .items_center()
        .justify_center()
        .rounded(px(7.))
        .text_size(px(14.))
        .text_color(white(0.55))
        .hover_style(|s| s.bg(white(0.08)).text_color(white(0.9)))
        .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
        .child(glyph)
}

/// The glass pill's opacity as its tab scrolls into an edge fade, matching
/// how far the fade over it has darkened the tab (`fades` are the top and
/// bottom fade strengths).
fn pill_alpha(viewport: Bounds<Pixels>, pill: Bounds<Pixels>, fades: (f32, f32)) -> f32 {
    let centre = f32::from(pill.origin.y + pill.size.height / 2.);
    let top = f32::from(viewport.origin.y);
    let bottom = f32::from(viewport.origin.y + viewport.size.height) - BAR_HEIGHT;
    let into_top = ((centre - top) / TOP_FADE).clamp(0., 1.);
    let into_bottom = ((bottom - centre) / BOTTOM_FADE).clamp(0., 1.);
    let lerp = |strength: f32, visible: f32| 1. - strength * (1. - visible);
    lerp(fades.0, into_top) * lerp(fades.1, into_bottom)
}

/// Light in a site's brand colour along the inside edges of its selected
/// pinned tile, as if the glass caught it, with a breath of it outside.
fn edge_glow(color: u32) -> Vec<BoxShadow> {
    let brand = |alpha: f32| rgba(color << 8 | (alpha * 255.) as u32);
    vec![
        BoxShadow::new(px(0.), px(0.), brand(0.03)).blur_radius(px(8.)),
        BoxShadow::new(px(0.), px(0.), brand(0.10))
            .blur_radius(px(8.))
            .inset(),
        BoxShadow::new(px(0.), px(0.), brand(0.10))
            .spread_radius(px(0.5))
            .inset(),
    ]
}

/// A large, blurred copy of the favicon behind it: its own colours glow up
/// through the glass, as a shadow cast by light rather than darkness.
fn favicon_bloom(site: &Site) -> impl IntoElement {
    const SIZE: f32 = 20.;
    const BLOOM_BLUR: f32 = 10.;
    const BLOOM_OPACITY: f32 = 0.45;
    let source = match &site.icon {
        Some(icon) => icon
            .image()
            .size(px(SIZE))
            .blur(px(BLOOM_BLUR))
            .opacity(BLOOM_OPACITY)
            .into_any_element(),
        None => div()
            .size(px(SIZE))
            .rounded_full()
            .bg(rgb(site.color))
            .blur(px(BLOOM_BLUR))
            .opacity(BLOOM_OPACITY)
            .into_any_element(),
    };
    div()
        .absolute()
        .top_0()
        .left_0()
        .size_full()
        .flex()
        .items_center()
        .justify_center()
        .child(source)
}

/// Runs `f` with its parent's window bounds during layout.
fn on_layout(f: impl Fn(Bounds<Pixels>, &mut Window) + 'static) -> impl IntoElement {
    canvas(move |bounds, window, _| f(bounds, window), |_, _, _, _| {})
        .absolute()
        .top_0()
        .left_0()
        .size_full()
}

/// Records its parent's window bounds during layout.
fn record_bounds(target: Rc<Cell<Bounds<Pixels>>>) -> impl IntoElement {
    canvas(move |bounds, _, _| target.set(bounds), |_, _, _, _| {})
        .absolute()
        .top_0()
        .left_0()
        .size_full()
}

/// A Lucide icon from `assets/icons`, tinted with the text colour.
fn icon(name: &str, size: f32) -> gpui::Svg {
    svg()
        .path(SharedString::from(format!("icons/{name}.svg")))
        .size(px(size))
        .flex_none()
}

/// Records its parent's height during layout, and renders `view` again when
/// it changed, since the frame being drawn used the old one. Absolutely
/// positioned so it never affects the layout it measures.
fn measure(height: Rc<Cell<f32>>, view: EntityId) -> impl IntoElement {
    canvas(
        move |bounds, _, cx| {
            let h = f32::from(bounds.size.height);
            if height.replace(h) != h {
                cx.notify(view);
            }
        },
        |_, _, _, _| {},
    )
    .absolute()
    .top_0()
    .left_0()
    .size_full()
}

#[derive(Clone, Copy, PartialEq)]
enum Edge {
    Top,
    Bottom,
}

/// The opaque ground under the tabs inside an edge band, `height` deep.
///
/// The sidebar is otherwise clear (the window paints its ground, so glass
/// can show through), and GPUI's backdrop blur composites its result over
/// what it sampled: blurring text on a clear ground left the sharp text
/// showing through the soft copy. Under the band it samples solid ground
/// instead. It ramps in over the first quarter, where the blur is still
/// under a pixel, so selected glass dissolves into it rather than cutting off.
fn edge_ground(edge: Edge, height: f32, strength: f32) -> impl IntoElement {
    let ramp = (height * 0.25).round();
    let angle = if edge == Edge::Bottom { 180. } else { 0. };
    let band = div().absolute().left_0().right_0().h(px(height)).flex();
    match edge {
        Edge::Bottom => band.bottom_0().flex_col(),
        Edge::Top => band.top_0().flex_col_reverse(),
    }
    .child(div().flex_none().h(px(ramp)).bg(linear_gradient(
        angle,
        linear_color_stop(ground(0.), 0.),
        linear_color_stop(ground(strength), 1.),
    )))
    .child(div().flex_1().bg(ground(strength)))
}

/// A progressive blur with a fade into the ground over it, `height` deep at
/// one edge, as a masked `UIVisualEffectView` does on iOS.
///
/// Layers of GPUI's masked backdrop blur (our patch, vendor/gpui-ce/BLUE.md),
/// each fading in along the band through a smooth GPU mask and each stronger
/// than the last, so the radius rises continuously from nothing at the band's
/// inner side: no strips, steps or seams. The fade is a smoothstep, drawn as
/// end-to-end gradient segments. `strength` (0..1) scales both, so the
/// effect appears only while content is under it. Without `blur`, only the
/// fade, all the way to the ground (the top edge, under the divider).
fn edge_fade(edge: Edge, height: f32, strength: f32, blur: bool) -> impl IntoElement {
    /// Each layer: full-strength radius, and where (0 inner side, 1 edge) it
    /// starts and finishes fading in. Stacked, they compound.
    const LAYERS: [(f32, f32, f32); 4] = [
        (2., 0.0, 0.45),
        (3., 0.2, 0.65),
        (4.5, 0.4, 0.85),
        (6., 0.6, 1.0),
    ];
    const FADE_SEGMENTS: usize = 8;
    // Without the blur, the fade alone must hide what reaches the edge.
    let max_fade = if blur { 0.92 } else { 1. };

    // Measured from the band's inner side (0) towards the edge (`height`).
    let place = |from: f32, to: f32| {
        let d = div().absolute().left_0().right_0().h(px(to - from));
        match edge {
            Edge::Bottom => d.top(px(from)),
            Edge::Top => d.bottom(px(from)),
        }
    };
    // Mask fractions run top to bottom; the inner side is the top only for
    // the bottom edge.
    let along = |t: f32| if edge == Edge::Bottom { t } else { 1. - t };
    // 180° runs top to bottom: each gradient starts on the inner side.
    let angle = if edge == Edge::Bottom { 180. } else { 0. };
    let fade = |t: f32| max_fade * strength * t * t * (3. - 2. * t);
    let segment_edge = |k: usize| (height * k as f32 / FADE_SEGMENTS as f32).round();

    let band = div()
        .absolute()
        .left_0()
        .right_0()
        .h(px(height))
        .overflow_hidden();
    match edge {
        Edge::Bottom => band.bottom_0(),
        Edge::Top => band.top_0(),
    }
    .when(blur && strength > 0.01, |band| {
        band.children(LAYERS.map(|(radius, start, end)| {
            place(0., height).backdrop_blur_masked(px(radius * strength), along(start), along(end))
        }))
    })
    .children((0..FADE_SEGMENTS).map(|k| {
        let (from, to) = (segment_edge(k), segment_edge(k + 1));
        place(from, to).bg(linear_gradient(
            angle,
            linear_color_stop(ground(fade(from / height)), 0.),
            linear_color_stop(ground(fade(to / height)), 1.),
        ))
    }))
}

#[cfg(all(test, target_os = "macos"))]
mod live_tests {
    use super::*;
    use crate::engine::Tab;
    use std::sync::Arc;

    fn tab(id: Id) -> Tab {
        Tab {
            id,
            url: "https://example.com/".into(),
            title: "Example".into(),
            pinned: false,
            loading: false,
            audible: false,
            muted: false,
            space: String::new(),
            split: 0,
            favicon: None,
        }
    }

    #[test]
    fn chromium_selection_follows_the_active_endpoint_in_either_direction() {
        let tabs = [9, 2, 18, 4].map(|id| Item::new(id, Site::live(tab(id))));
        assert_eq!(live_extent(&tabs, 2, &[2, 18, 4]), Some(4));
        assert_eq!(live_extent(&tabs, 4, &[2, 18, 4]), Some(2));
        assert_eq!(live_extent(&tabs, 4, &[18, 4]), Some(18));
        assert_eq!(live_extent(&tabs, 4, &[]), None);
        assert_eq!(live_extent(&tabs, 4, &[4]), None);
        assert_eq!(live_extent(&tabs, 2, &[2, 4]), None);
        assert_eq!(live_extent(&tabs, 2, &[2, 14, 18]), None);
    }

    #[test]
    fn spaces_partition_real_tabs_and_share_promoted_pins() {
        let item = |id| Item::new(id, Site::live(tab(id)));
        let spaces = [
            Space::new(vec![item(3), item(4), item(7)]),
            Space::new(vec![]),
        ];
        let mut promoted = tab(3);
        promoted.pinned = true;
        let (visible, peers) = partition_tabs(&spaces, 1, vec![promoted, tab(4), tab(5)]);
        assert_eq!(visible.iter().map(|t| t.id).collect::<Vec<_>>(), [3, 5]);
        assert_eq!(peers[0].iter().map(|t| t.id).collect::<Vec<_>>(), [4]);
        assert!(peers[1].is_empty());
    }

    #[test]
    fn chromium_spaces_place_tabs_by_their_space_and_keep_pins_shown() {
        let spaces = [Space::with_id("a".into()), Space::with_id("b".into())];
        let in_space = |id, space: &str| Tab {
            space: space.into(),
            ..tab(id)
        };
        let mut pin = in_space(1, "b");
        pin.pinned = true;
        let (visible, peers) = partition_by_space(
            &spaces,
            0,
            vec![pin, in_space(2, "a"), in_space(3, "b"), in_space(4, "gone")],
        );
        assert_eq!(visible.iter().map(|t| t.id).collect::<Vec<_>>(), [1, 2, 4]);
        assert!(peers[0].is_empty());
        assert_eq!(peers[1].iter().map(|t| t.id).collect::<Vec<_>>(), [3]);
    }

    #[test]
    fn address_omits_credentials_and_path_but_preserves_port() {
        let mut input = tab(1);
        input.url = "https://name:password@[::1]:8443/path?q=value".into();
        input.title = input.url.clone();
        let site = Site::live(input);
        assert_eq!(site.host.as_ref(), "[::1]:8443");
        assert_eq!(site.title, site.host);
        let mut new_tab = tab(2);
        new_tab.url = "chrome://newtab/".into();
        assert!(Site::live(new_tab).host.is_empty());
    }

    #[test]
    fn a_page_titled_with_its_address_reads_as_its_host() {
        let mut input = tab(1);
        input.url = "http://localhost:18766/perm.html".into();
        input.title = "localhost:18766/perm.html".into();
        assert_eq!(Site::live(input).title.as_ref(), "localhost:18766");
        let mut titled = tab(2);
        titled.url = "https://example.com/".into();
        titled.title = "Example Domain".into();
        assert_eq!(Site::live(titled).title.as_ref(), "Example Domain");
    }

    #[test]
    fn local_files_read_as_their_names() {
        let mut input = tab(1);
        input.url = "file:///Users/someone/Documents/Read%20Me.pdf".into();
        input.title = input.url.clone();
        assert_eq!(Site::live(input).host.as_ref(), "Read Me.pdf");
        let mut folder = tab(2);
        folder.url = "file:///".into();
        assert_eq!(Site::live(folder).host.as_ref(), "file:");
    }

    #[test]
    fn monograms_come_from_the_domain_when_there_is_one() {
        let mut error = tab(1);
        error.url = "https://expired.badssl.com/".into();
        error.title = "Privacy error".into();
        assert_eq!(monogram(&Site::live(error)), "E");
        let mut page = tab(2);
        page.url = "chrome://settings/".into();
        page.title = "settings".into();
        assert_eq!(monogram(&Site::live(page)), "S");
    }

    #[test]
    fn pinned_tiles_share_the_row_by_count() {
        let inner = SIDEBAR_DEFAULT - INSET * 2.;
        let widths: Vec<f32> = (1..=5)
            .map(|count| Grid::new(SIDEBAR_DEFAULT, pinned_columns(count) as f32).tile)
            .collect();
        assert_eq!(widths[0], inner);
        assert_eq!(widths[1], (inner - PINNED_GAP) / 2.);
        assert_eq!(widths[2], (inner - PINNED_GAP * 2.) / 3.);
        // Past three, they wrap in thirds.
        assert_eq!(widths[3], widths[2]);
        assert_eq!(widths[4], widths[2]);
        assert_eq!(tile_slot(3, 3), (0., 1.));
    }

    #[test]
    fn metadata_updates_in_place_and_duplicate_snapshots_stay_idle() {
        let (mut pins, mut tabs) = (vec![], vec![]);
        assert!(reconcile_tabs(&mut pins, &mut tabs, vec![tab(4)]));
        tabs[0].y.set_velocity(2.5);
        assert!(!reconcile_tabs(&mut pins, &mut tabs, vec![tab(4)]));
        let mut update = tab(4);
        update.title = "Reading".into();
        update.url = "https://example.org/article".into();
        update.loading = true;
        assert!(reconcile_tabs(&mut pins, &mut tabs, vec![update]));
        let row = &tabs[0];
        assert_eq!(row.site.title.as_ref(), "Reading");
        assert_eq!(row.site.host.as_ref(), "example.org");
        assert!(row.site.icon.is_none());
        assert!(row.site.loading);
        assert_eq!(row.y.velocity(), 2.5);
    }

    #[test]
    fn favicon_changes_repaint_without_losing_the_title_fallback() {
        let (mut pins, mut tabs) = (vec![], vec![]);
        let bitmap = || {
            Arc::new(gpui::RenderImage::new([image::Frame::new(
                image::RgbaImage::new(32, 32),
            )]))
        };
        let with_icon = |favicon| {
            let mut update = tab(7);
            update.title.clear();
            update.favicon = favicon;
            vec![update]
        };
        let icon = bitmap();
        assert!(reconcile_tabs(
            &mut pins,
            &mut tabs,
            with_icon(Some(icon.clone()))
        ));
        assert!(matches!(
            &tabs[0].site.icon,
            Some(Favicon::Live(image)) if Arc::ptr_eq(image, &icon)
        ));
        assert!(!reconcile_tabs(
            &mut pins,
            &mut tabs,
            with_icon(Some(icon))
        ));
        assert!(reconcile_tabs(
            &mut pins,
            &mut tabs,
            with_icon(Some(bitmap()))
        ));
        assert!(reconcile_tabs(&mut pins, &mut tabs, with_icon(None)));
        assert!(tabs[0].site.icon.is_none());
        assert_eq!(tabs[0].site.title.as_ref(), "example.com");
    }

    #[test]
    fn strip_changes_keep_animation_by_identity_even_with_duplicate_urls() {
        let (mut pins, mut tabs) = (vec![], vec![]);
        reconcile_tabs(&mut pins, &mut tabs, vec![tab(1), tab(2), tab(3)]);
        tabs[2].y.set_velocity(-4.);
        let mut pin = tab(1);
        pin.pinned = true;
        reconcile_tabs(&mut pins, &mut tabs, vec![pin, tab(3), tab(4)]);
        assert_eq!(pins.len(), 1);
        assert_eq!(pins[0].id, 1);
        assert_eq!(tabs.len(), 2);
        assert_eq!(tabs[0].id, 3);
        assert_eq!(tabs[0].y.velocity(), -4.);
        assert_eq!(tabs[1].id, 4);
        assert_eq!(tabs[1].appear.value, 0.);
        reconcile_tabs(&mut pins, &mut tabs, vec![]);
        assert!(tabs.is_empty() && pins.is_empty());
    }
}
