export interface Feature {
  id: string;
  title: string;
  kicker: string;
  blurb: string;
  kbHref: string;
}

export const features: Feature[] = [
  {
    id: 'niri',
    title: 'Niri layout',
    kicker: 'Scrolling columns',
    blurb:
      'A scrolling strip of columns or rows, depending on your monitor’s orientation setting. Focus glides the camera along the strip. Swap windows inside a container, cycle its size through presets, or resize both axes with the mouse — the whole strip re-flows live under your hand.',
    kbHref: '/guides/layouts/',
  },
  {
    id: 'dwindle',
    title: 'Hyprland layout',
    kicker: 'Dwindle BSP',
    blurb:
      'Hyprland-style Dwindle fits new windows into a tree of splits. Tune split ratios, preselect where the next window lands, group tiles into tabs, and take any tile fullscreen and back with one key.',
    kbHref: '/guides/layouts/',
  },
  {
    id: 'overview',
    title: 'Overview',
    kicker: 'Every workspace at once',
    blurb:
      'Every window from every workspace flies into one searchable, zoomable view. Arrow around, send windows to other workspaces, merge them into columns, drag or close them — your whole layout is editable from above, then everything flies back to exactly where it belongs.',
    kbHref: '/features/overview/',
  },
  {
    id: 'palette',
    title: 'Command palette',
    kicker: 'Windows · menus · apps · files',
    blurb:
      'Search windows, accessible menu items, clipboard history, OmniWM commands, applications, and files behind one hotkey. Browse apps and recent files, narrow files by type, or type to search. In Windows mode, Enter focuses; Shift+Enter summons the window right next to you.',
    kbHref: '/features/command-palette/',
  },
  {
    id: 'quake',
    title: 'Quake terminal',
    kicker: 'Ghostty built in',
    blurb:
      'Summon a terminal with tabs, splits, and an optional glass background, powered by Ghostty’s libghostty. It fades in at the center by default or slides in from a screen edge. Switch workspaces and retile windows while the terminal stays in place.',
    kbHref: '/features/quake-terminal/',
  },
  {
    id: 'gestures',
    title: 'Trackpad gestures',
    kicker: 'Scroll, switch, move, resize',
    blurb:
      'Scroll the Niri strip with three or four fingers. Snap to Columns settles on the nearest column, and Momentum glides with rubber-band edges. Opt in to separate gestures for switching workspaces, opening Overview, or moving and resizing tiled windows.',
    kbHref: '/guides/tips/#trackpad-gestures',
  },
  {
    id: 'workspacebar',
    title: 'Workspace bar',
    kicker: 'A per-display island',
    blurb:
      'A floating island on each display that fits the MacBook notch perfectly — the active workspace docks beside the notch while the rest line up across it. Emoji-friendly chips, live app icons with focus glow, hidden-app badges, scratchpad pills, and per-monitor everything.',
    kbHref: '/features/workspace-bar/',
  },
  {
    id: 'scratchpads',
    title: 'Scratchpads',
    kicker: 'A sticky widget layer',
    blurb:
      'A floating layer above your tiles for the tools you keep reaching for — calculator, notes, music. Ten slots, each holding any number of windows, toggled with one key, restored exactly where they were — and the visible slot follows you across every workspace.',
    kbHref: '/features/scratchpads/',
  },
  {
    id: 'menuanywhere',
    title: 'Menu Anywhere',
    kicker: 'Menus at your cursor',
    blurb:
      'One hotkey brings the frontmost app’s menus to your pointer. Menu Anywhere builds a native floating menu from the menus, submenus, and keyboard shortcuts the app exposes through Accessibility, so you can use them without traveling to the top of the screen.',
    kbHref: '/features/command-palette/#menu-anywhere',
  },
  {
    id: 'hiddenbar',
    title: 'Hidden Bar',
    kicker: 'Ice-style, built in',
    blurb:
      'Grant Full Disk Access and choose which menu-bar icons to hide. Right-click or Option-click the OmniWM icon to reveal them in a floating panel. Click an icon to use its menu, then the icons hide again automatically.',
    kbHref: '/features/hidden-bar/',
  },
  {
    id: 'stats',
    title: 'System stats',
    kicker: 'CPU · GPU · memory · disk',
    blurb:
      'A gauge on the workspace bar opens a live readout — CPU, GPU, memory, and disk each with its own meter, plus uptime, chip, and display info in one glass popup. Drive it from the bar, a hotkey, or omniwmctl on the command line — all three toggle the same popup.',
    kbHref: '/features/workspace-bar/#system-stats',
  },
  {
    id: 'moveedge',
    title: 'Move edge',
    kicker: 'Across displays',
    blurb:
      'Enable Move Window Across Monitor at Edge and your monitors become one big canvas. At the edge of a layout, the same Move keystroke carries the window onto the next display — layouts on both sides adapt, and focus travels with it.',
    kbHref: '/guides/multi-monitor/#per-monitor-behavior',
  },
];

export interface ToggleTile {
  name: string;
  detail: string;
  defaultOn: boolean;
}

export const toggleTiles: ToggleTile[] = [
  { name: 'Bar', detail: 'Show or hide the workspace bar on all displays', defaultOn: true },
  { name: 'Borders', detail: 'Outline the focused window', defaultOn: true },
  { name: 'Dim Others', detail: 'Dim other windows so the focused one stands out', defaultOn: false },
  { name: 'Keep Awake', detail: 'Keep the display awake while the Mac is idle', defaultOn: false },
  { name: 'Focus Follows Mouse', detail: 'Focus the window under the pointer without clicking', defaultOn: false },
  { name: 'Mouse Follows Focus', detail: 'Move the pointer into the window you focus with a shortcut', defaultOn: false },
  { name: 'Mouse Crosses Displays', detail: 'Move the pointer between displays according to your map', defaultOn: true },
  { name: 'Focus Crosses Displays', detail: 'Continue to the next display when focus reaches an edge', defaultOn: false },
  { name: 'Windows Cross Displays', detail: 'Send a window to the next display when it reaches an edge', defaultOn: false },
  { name: 'Follow Sent Windows', detail: 'Switch to the workspace you send a window to', defaultOn: false },
  { name: 'Hide Menu Icons', detail: 'Hide selected icons in the macOS menu bar', defaultOn: true },
];

export interface ExtraFeature {
  name: string;
  detail: string;
  href?: string;
}

export const extraFeatures: ExtraFeature[] = [
  { name: 'Live settings reload', detail: 'settings.luau re-applies the moment you save it', href: '/config/configuration/' },
  { name: 'Hyper key', detail: 'One held key or mouse button becomes ⌃⌥⇧⌘', href: '/guides/keyboard-shortcuts/' },
  { name: 'Clipboard history', detail: 'Local, deduplicated history inside the palette', href: '/features/command-palette/' },
  { name: 'App rules', detail: 'Route apps to workspaces, float them, size them', href: '/features/app-rules/' },
  { name: 'Native tabs', detail: 'macOS window tabs, fully managed' },
  { name: 'OmniShell', detail: 'Build bars, widgets and apps in Luau', href: '/features/luau-shell/' },
  { name: 'OmniFlex', detail: 'Define shortcuts, commands and event handlers', href: '/config/init-luau/' },
  { name: 'IPC & CLI', detail: 'Control windows and workspaces with omniwmctl', href: '/reference/cli/overview/' },
];
