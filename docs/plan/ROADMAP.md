# Roadmap

Thin foundation first, then vertical slices (ADR-0021). A public beta every 2–3 weeks (ADR-0010).
1.0 contains the whole specification (ADR-0009). Milestones map 1:1 to the steps below.

## Step 1 — Foundation (first public beta)

Engine library, command layer, config folder, input thread, recognizer framework, touch recording,
"When … do …" rule editor with trigger recording, HUD, Sparkle, crash reports by consent.
The first beta already does "4-finger tap → quit the front app". Detailed issues: `step-1.md`.

## Step 2 — Trackpad, complete

All trackpad and Magic Mouse triggers from the spec: taps and clicks 1–5 fingers, Force Click, corner and
edge taps, tip-taps, swipes incl. from edges and diagonals, pinch and rotate, hold, continuous gestures,
drawn shapes ($1/$P recognizer), touch visualizer, system-gesture conflict detector, device hot-plug,
fine settings (middle click, three-finger drag toggle, palm rejection, haptic feedback).
Detailed issues: `step-2.md`.

## Step 3 — Keyboard

Global and per-app shortcuts, simple remaps via hidutil, complex rules, Hyper and Super keys, tap-hold,
double-press, simultaneous keys, layers, leader sequences, snippets and text triggers, layout switching,
per-device rules, function keys per app, ⌘Q/⌘W protection, key debounce, cleaning lock, turning off the built-in
keyboard, shortcut cheat sheet, a list of all shortcuts with conflicts, mouse keys, macro recorder.
Detailed issues: `step-3.md`.

## Step 4 — Windows and mouse

Window snapping with zones and custom grids, modifier-drag move/resize, displays and Spaces, saved
layouts, Alt-Tab with previews, Dock previews and clicks, green-button maximize, quit on last window.
Mouse: buttons 3+, button gestures, smooth/linear scrolling, scroll modifiers, acceleration curves,
per-device settings, screen corners and edges.

## Step 5 — Automation

`dex` CLI over a user-only Unix socket, `dexterity://` URL scheme, MCP server with confirmations,
optional localhost HTTP with token, App Intents for Shortcuts, other triggers (app launch, time, power,
USB/Bluetooth, Wi-Fi, clipboard), importers for BetterTouchTool, Karabiner-Elements and Rectangle.
Optional Karabiner-DriverKit mode through a privileged helper (ADR-0008).

## Step 6 — Utilities, one module at a time

Keep awake, system monitor and menu bar readouts, fan control (privileged helper), per-app volume and
output (process taps), microphone tools, clipboard history, Shelf, Finder shortcuts, clean URLs,
screenshots/recording/OCR/color picker, app uninstaller, cleaner, Homebrew manager, port manager,
display brightness (DDC), Command Bar, radial menu, scratchpad. Hard parts adapted from Vorssaint with
attribution (ADR-0019).

## Step 7 — 1.0

Polish, website, Homebrew cask, trademark check, stable release by the owner. Languages came early: six translations (de, fr, uk, pl, es, ru) and a picker in Settings since the beta (ADR-0013 amendments, #41, #51).
