# Dexterity

Free, open-source gestures, keyboard power-ups and utilities for the Mac.
Everything BetterTouchTool does, plus the menu bar utilities you would otherwise buy one by one —
in one app, as modules you switch on and off.

**Status:** early development. Nothing to download yet; the first public beta comes with step 1 of the
[roadmap](docs/plan/ROADMAP.md).

## What it will do

- **Trackpad and Magic Mouse:** taps, clicks, swipes, pinches with 1–5 fingers, corners and edges,
  drawn shapes — each bound to any action, globally or per app.
- **Keyboard:** shortcuts, remaps, Hyper key, tap-hold, layers, snippets.
- **Windows and mouse:** snapping, layouts, Alt-Tab with previews, mouse buttons and scrolling.
- **Automation:** the `dex` command line, a URL scheme, and an MCP server so you can ask Claude to set up
  rules for you.
- **Utilities:** keep awake, system monitor, per-app volume, clipboard history, screenshots and OCR,
  uninstaller and more.
- **Import** your settings from BetterTouchTool, Karabiner-Elements and Rectangle.

## Privacy

Dexterity needs Accessibility access to see your keyboard and move windows. It never stores, logs or sends
key presses that are not part of your rules. It has no analytics and no server. Crash reports are only
sent if you say yes, after you have seen exactly what is in them: after a crash, or with **Report a
Problem…** in the menu, Dexterity shows the full text and can open a prefilled GitHub issue, which you
then submit yourself. Read the code: it is all here.

## How to record a gesture for a bug report

If a gesture is not recognized, or fires when it should not, a touch recording shows exactly what the
trackpad reported.

1. Turn **Pause** on in the Dexterity menu, so the gesture does not run your rules while you record.
2. Choose **Record touches**. Use a mouse for the menu if you have one; if you click with the trackpad,
   the clicks on the menu (here and in step 4) are recorded too, which is fine: just say so in the report.
3. Repeat the gesture several times, the way you normally make it.
4. Choose **Stop recording**. The file is saved in
   `~/Library/Application Support/Dexterity/recordings/` as `<date and time>.dexterity-touches.jsonl`.
5. Choose **Report a Problem…**, turn on **Attach a touch recording**, open the issue and drag the file
   into it (**Show in Finder** helps). Turn Pause off again.

A recording holds only finger numbers, their positions on the trackpad (0 to 1) and timestamps. It holds
no keys, no text, no app names and nothing from your screen; open it in any text editor to see.

## Updates

Dexterity updates itself with [Sparkle](https://sparkle-project.org). Choose the Stable or Beta channel in
Settings → General. Every update is signed, and so is the update feed. A check downloads one file from
GitHub Pages; no system profile or other data is sent.

## Requirements

macOS 14 Sonoma or newer. Apple Silicon (Intel builds are provided on a best-effort basis).

## Build from source

```bash
brew install xcodegen
export DEXTERITY_TEAM_ID=XXXXXXXXXX   # your Apple Developer team id, for code signing
make test                             # core tests
make run                              # build and launch
```

The Xcode project is generated from `project.yml` (`make project`). Architecture and contribution rules:
[`CLAUDE.md`](CLAUDE.md). Decisions and their reasons: [`docs/adr`](docs/adr/README.md).

## Contributing

Issues and pull requests are welcome. Please read `CLAUDE.md` first; every pull request must pass
`./scripts/check.sh`. New gestures come with touch recordings (see `Kit/Tests/DexterityCoreTests/Fixtures/touches`).

## Credits

- Ideas and, where noted in file headers, adapted code from [Vorssaint](https://github.com/vorssaint/vorssaint-utils) (GPL-3.0).
- The MultitouchSupport struct layout comes from the work of the MiddleClick and OpenMultitouchSupport projects.
- Updates by [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT); licence notices in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
- Inspired by BetterTouchTool, Karabiner-Elements and Rectangle.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
