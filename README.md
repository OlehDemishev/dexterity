# Dexterity

Dexterity is a free, open-source menu bar app for the Mac. It lets you bind trackpad gestures and keyboard
shortcuts to actions: quit or hide an app, close, minimize or move a window, press keys, open an app or a
link, run a script. It is an early public beta: it does a few things, and the rest comes in later betas
(see [Not there yet](#not-there-yet)).

## What it does today

You make **rules**: "When *this happens* in *these apps*, do *these actions*". Open **Rules…** from the
menu bar icon to add, edit, duplicate or delete them. A rule can work everywhere, only in some apps, or
everywhere except some apps.

**Triggers**

- Trackpad taps with 1–5 fingers, and double taps. A tap can be limited to a part of the trackpad: the upper
  or lower part, one of four quarters, an edge or a corner. A tap with one or two fingers fires only when
  the fingers stayed still and the trackpad was not clicked, so pointing, scrolling and clicking never
  trigger it. While a double-tap rule is on, a single tap with as many fingers waits about a third of a
  second for the second one.
- Trackpad clicks with 1–5 fingers (press the trackpad until it clicks), with the same zones as taps, and
  Force Clicks on a trackpad with Force Touch. A click rule either lets the normal click happen and runs
  when the trackpad comes back up (not after a drag), or runs **instead of the normal click**. A one-finger
  click can replace the normal click only in a corner, and clicks in Dexterity's own windows always happen.
  Clicks need Accessibility; clicks are picked from the list, not recorded.
- Trackpad swipes up, down, left or right with 3–5 fingers, and diagonally towards a corner. While a
  diagonal rule is on, a swipe with as many fingers that is about halfway between straight and diagonal
  (18–20° off straight) does nothing, so one never turns into the other by a hair.
- Two-finger swipes in from an edge: both fingers land at the left, right, top or bottom edge and swipe into
  the trackpad. macOS still scrolls as it does for any two fingers that move; from the right edge it also
  opens Notification Center, and from the left or right edge apps like Safari may turn a page (the rule
  editor warns about both).
- Trackpad pinches in or out with 2–5 fingers.
- Rotations clockwise or counterclockwise with 2–5 fingers: the fingers turn at least 25° around their
  centre, in place. Scrolling, swiping and pinching are not rotations. With two fingers macOS also rotates
  photos and maps in apps that support it (the rule editor warns).
- Turns with 2–5 fingers: the fingers turn around their centre like a knob and the volume or the display
  brightness follows the turn while it goes on, clockwise is more; 120° change a level from 0 to 100 %. It
  begins where a rotation of those fingers would be recognized (so scrolling, swiping and pinching never start
  one), then only the fingers' angle counts; lifting a finger or putting another one down ends it. Pick
  "3-finger turn" from the list (in the Rotate section; "Adjust volume" is filled in). The pointer is not held. A
  turn and a rotation rule of the same fingers in the same apps: the turn wins, and both rules warn about it.
  With two fingers macOS also rotates photos and maps in apps that support it (the rule editor warns).
- Spreads with 2–5 fingers: the fingers move apart or together and the volume or the display brightness
  follows them while they go on, apart is more; a doubling of the distance changes a level from 0 to 100 %. It
  begins where a pinch of those fingers would be recognized (so scrolling, swiping and rotating never start one),
  then only the fingers' distance counts; lifting a finger or putting another one down ends it. Pick
  "3-finger spread" from the list (in the Pinch section; "Adjust volume" is filled in). The pointer is not held.
  A spread and a pinch rule of the same fingers in the same apps: the spread wins, and both rules warn about it.
  macOS also zooms with two fingers, and with four or five opens Apps or shows the desktop (the rule editor
  warns; switch those off in System Settings → Trackpad to use them).
- Drawn shapes: draw a circle, triangle, square, check mark, caret (^), zigzag, L or S with one finger while holding
  keys (Control and Option by default, or any of Control, Option, Shift, Command), or with 3, 4 or 5 fingers together,
  and a rule runs when you lift. Pick "Drawing: Circle" and the other shapes from the list (in the Shapes section)
  and choose how drawing begins. Size, speed, tilt (up to 20°) and direction do not matter, a caret upside down is
  not a caret, and a line is a swipe, not a shape. The Touch Visualizer shows the path and how well it fitted. With
  3 or 4 fingers macOS also swipes and pinches (the rule editor warns), and a swipe or pinch rule of the same fingers wins.
  Your own shapes: in the shape picker choose "New Shape…", draw it on the trackpad up to three times (one finger with Control, Option, Shift or
  Command held, or three to five fingers), name it and save. Up to 24 own shapes are used. Own shapes are compared with the ready-made ones, so one that looks
  like a known shape is named before you save it. Edit or delete one from the same place: the rules that use a
  deleted shape stay and say so. Own shapes live in `shapes.json` in the config folder.
- Holds with 2–5 fingers: the fingers land together and stay still for 0.6 s; the rule runs while they are
  still down. It also runs when you just rest your hand on the trackpad with that many fingers (the rule
  editor says so). Holds are picked from the list, not recorded.
- Taps beside resting fingers ("tip-tap"): one to three fingers rest on the trackpad, and another finger taps
  once to their left or right. With tap to click on, macOS also clicks for that tap (the rule editor warns).
- Edge sliders: one finger slides up or down along the very left or right edge of the trackpad and
  changes the display brightness or the volume while it moves (off until you switch it on, see below).
- Slides with three, four or five fingers: the fingers slide up and down or left and right on the trackpad
  and the volume or the display brightness follows them while they move (pick "3-finger slide up and down" and
  the like from the list; "Adjust volume" is filled in). The pointer is not held. A full slide of 60 mm
  changes the level from 0 to 100 %. macOS's own 3- and 4-finger swipes (Mission Control, between full-screen
  apps) act at the same time unless you turn them off in System Settings → Trackpad; the rule editor says so.
  In an app where the rule does not apply, the same fingers fire the plain swipe rule, if you have one. A slide
  and a swipe of the same fingers and axis in the same apps: the slide wins, and both rules warn about it.
- Switch windows: pick "Switch windows" under any gesture that follows the fingers (a slide, a turn, a spread, an edge
  slide). While the fingers move, a panel lists the open windows of the current Space, front to back; the
  selection moves one window per eighth of the range, and lifting brings the selected window to the front.
  The rule chooses how it ends: lifting picks at once, or only when the fingers rested for 0.3 s (otherwise
  it cancels). A finger landing, a pause or Escape cancels. It needs the Accessibility permission, not Screen
  Recording. The ready-made rule "Switch windows with a 5-finger slide left and right" is off until you add it.
  In the rule you can choose "Apps, with the macOS app switcher" instead of Dexterity's list: the gesture then
  drives macOS's own Command-Tab switcher (apps, not windows), one app per eighth of the range, and lifting
  picks. For that Dexterity holds the Command key for as long as the gesture lasts and lets go of it at every
  end; it needs the Keyboard module on and the Accessibility permission, and does not begin while you hold a
  modifier or Secure Input is on (a small panel says why). A key you type meanwhile cancels the switch and is
  swallowed. If Dexterity is killed by force in the middle of the gesture, Command can stay pressed until you press
  it or start Dexterity again (the next start lets go of it).
- Fine settings (the section **Trackpad** of the main window): five steps per kind of gesture (taps, swipes, pinches, rotations, holds, slides that
  follow your fingers, drawn shapes) from Less to More, with "Normal" as it always was; the longest pause of a double
  tap; palm rejection (off at first): a contact much bigger than a fingertip is left out of gestures, and the Touch
  Visualizer says so; haptic feedback (off at first): the trackpad taps back when a rule ran, and with "Rules and
  steps" also for each window while switching windows and when a volume or brightness slide reaches its end (macOS
  plays it only while a finger rests on a Force Touch trackpad). The raw numbers are under "Exact Values".
  Three-finger drag is shown as macOS has it; Dexterity never changes it.
- Keyboard shortcuts.

Instead of picking a trigger from the list, you can press **Record** and just make the gesture or press the
keys.

**Actions**

- Apps: quit, force quit (at once, unsaved work is lost) or hide the front app; open an app; open a link.
- Windows: close (presses ⌘W, so in an app with tabs it closes the tab), minimize, or move the front window to a half, a quarter, the center, or make it fill the screen.
- Keyboard: press a key combination; switch the keyboard layout (to a chosen one, the next one or the previous one).
- System: Mission Control, lock screen (presses ⌃⌘Q), sleep display.
- Scripts: run a shell command (in the background, the next action does not wait for it) or an AppleScript.
- Mouse: a middle click where the pointer is (opens a link in a new tab, closes a tab).
- Macros: play up to 200 steps of key presses, clicks and pauses (see [Macros](#macros)).
- Menus: show the keyboard shortcuts of the front app's menus (see [Menu shortcuts](#menu-shortcuts)).
- Other: show a short text on screen, wait up to 30 seconds before the next action (other rules wait too).

One rule can run several actions in a row. When a rule runs, its name appears briefly on screen.

**Rules on first launch.** Dexterity starts with these rules, so you have something to try. The
window shortcuts are on; switch the two gestures on in **Rules…** if you want them.

| Rule | Trigger | Action | On? |
| --- | --- | --- | --- |
| Quit app | 4-finger tap | Quit the front app (never Finder) | off |
| Close window | 4-finger swipe down | Close the front window | off |
| Window left half | ⌃⌥← | Move the front window to the left half | on |
| Window right half | ⌃⌥→ | Move the front window to the right half | on |
| Maximize window | ⌃⌥Return | Make the front window fill the screen | on |
| Center window | ⌃⌥C | Center the front window | on |
| Adjust brightness | Slide along the left edge | Display brightness follows the finger | off |
| Adjust volume | Slide along the right edge | Volume follows the finger | off |
| Adjust volume with a 3-finger turn | 3-finger turn | Volume follows the turn, clockwise is louder | off |
| Switch windows with a 5-finger slide left and right | 5-finger slide left and right | Select a window while sliding, lift to switch | off |
| Middle click with a 3-finger tap | 3-finger tap | Middle click | off |
| Middle click with a 3-finger click | 3-finger click, instead of the normal click | Middle click | off |

If your rules were made by an older version, the middle click rules are not in your list: add them with
the **Ready-made** menu above the list of rules. Dexterity never changes your rules file by itself.

**Edge sliders.** A slide counts only when it starts on its own: all fingers off the trackpad, then one
finger lands on the edge and moves along it. A finger that moves to the edge from elsewhere, a tap or a
click at the edge, and a finger that moves inwards at once stay what they were. While you slide, the
pointer stays where it is; a second finger or lifting the finger ends the slide. Brightness works on the
Mac's built-in display (a MacBook, an iMac) and on external displays whose brightness macOS can change.
On a Mac mini with a monitor over DisplayPort or HDMI, macOS has no brightness for the monitor: if
BetterDisplay runs, the slide presses the brightness keys for it (16 steps over the slide's full length;
Dexterity needs Accessibility for that, and BetterDisplay shows the level); otherwise the slider says so
instead of pretending. Volume works for
the sound output that macOS can set (not for some HDMI and DisplayPort outputs). **Trackpad → Edges and Check**
in the main window shows which edge works on your Mac.

**Slides with 3-5 fingers.** The slide begins where a swipe of those fingers would be recognized, then follows
the fingers' distance along its axis: up or right raises the level, down or left lowers it, and turning back
follows at once. Lifting a finger ends it, and so does a finger landing. The Touch Visualizer shows how far it
went and how it ended. Slides are picked from the list, never recorded with **Record**.

**Careful with "Quit app":** once it is on, four fingers tapped on the trackpad quit the app in front, even
without any permission. It is a normal quit, like ⌘Q: most apps ask about unsaved
changes, some just close. The quit actions never quit Finder or Dexterity itself.

Rules are also plain JSON files (**General → Open Config Folder** in the main window); changes you make there show
up in the app right away. The rule editor warns you when a rule clashes with another rule, with a macOS
trackpad gesture, or runs code.

**Do not use rule files from people you do not trust.** A rule can run any command as you, with the
permissions you gave Dexterity, and a file put into the folder works at once, without a warning.

## Install

1. Download the latest `Dexterity-v….zip` from the
   [Releases page](https://github.com/OlehDemishev/dexterity/releases). Betas are tagged like
   `v0.1.0-beta.N`. Each build is signed and notarized by Apple.
2. Unzip it and move **Dexterity** to your **Applications** folder.
3. Open it. A hand icon appears in the menu bar; there is no Dock icon.
   Its window has a strip of sections on the left: **Now** (pause, anything that needs you, the last thing
   recognized, Keep Awake, quick actions), **Keyboard**, **Touches** and, if you switch it on, **Mac**, with Settings
   (the section **General** of the main window, also **⌘,**) at the foot of the strip.
4. Allow Dexterity to see and press keys (see [Permissions](#permissions)).

Requirements: macOS 14 Sonoma or newer. The app is a universal build for Apple silicon and Intel Macs;
it is developed and tested on Apple silicon, and Intel has not been tested yet.

### Updates

Dexterity updates itself with [Sparkle](https://sparkle-project.org). Use **More → Check for Updates…** in the
menu, or **General → Updates** in the main window, where you can also turn automatic checks on or off and pick a
channel:

- **Stable**: finished releases only.
- **Beta**: betas and every newer stable release.

If you installed a beta, you are on the Beta channel until you switch. Switching never installs an older
version; you get the next newer release. Every update and the update feed itself are signed, and an update
is checked before it is unpacked. Dexterity asks on its second launch whether to check automatically.

## Permissions

| Permission | Why | Without it |
| --- | --- | --- |
| **Accessibility** | To see keyboard shortcuts and trackpad clicks, to press keys and click for you (also to close windows and lock the screen), and to move and minimize windows. | Keyboard shortcuts and click rules do nothing (every click happens as usual); "Press keys", "Middle click", "Close window", "Lock screen" and the window actions do not work. Trackpad gestures and the other actions still work. |
| **Input Monitoring** | Not used yet. It is listed in the section **Permissions** of the main window because a later version may need it. | Nothing changes today. |
| **Automation** (per app) | Only if one of your rules runs an AppleScript, or a command, that controls another app, or to switch Dark Mode (System Events) and empty the Trash (Finder). macOS asks the first time. | That script or action fails, and Dexterity says so. |

macOS 27 renamed this permission twice. In **System Settings → Privacy & Security** it is called
**Accessibility** before macOS 27, **Device Control and Data Access** on macOS 27.0–27.2 and
**System & App Protection Override** on macOS 27.3 and later. (macOS 27.3 also has a pane called
**Accessibility**; it is for assistive apps only and is not the one Dexterity needs.) Below and elsewhere in this
document, "Accessibility" means this permission.

On first launch Dexterity asks for it. Before macOS 27.3, turn **Dexterity** on in that list. On macOS 27.3 and
later Dexterity also opens a window with the steps:

1. In **System & App Protection Override**, click **+** and choose Dexterity (**Choose App…** or **Recently Requested**).
2. Click **Override System Protections**, not the highlighted **Choose Apps**: access to single apps is not enough.
3. Confirm each item with **OK**, then click **Allow System & App Protection Override**; enter your password if asked.

If Dexterity is in the list but does not work, select it, click **–** and add it again. The keyboard starts working
within a few seconds, no restart needed. The menu says **Keyboard: needs Accessibility** when the permission is missing, and
**Settings… → Permissions** shows the status with buttons that open the right place in System Settings.

To revoke a permission, turn Dexterity off (or remove it with **–**) in the same list in
**System Settings → Privacy & Security** (the macOS 27.3 list has no switches: remove it with **–**).

Trackpad gestures need no permission, except clicks (Accessibility).

**Open at login.** Once Accessibility is granted, Dexterity turns on **Open Dexterity at login**, once.
Turn it off in **Settings… → General** or in **System Settings → General → Login Items**; Dexterity
never turns it back on.

## Privacy

- **No analytics, no account, no server of our own.** Dexterity does not track how you use it.
- **Keys.** Dexterity sees every key press to find your shortcuts. A key press that matches no rule is
  never stored, logged or shown, not even in the menu's "Last recognized" card.
- **What it keeps on your Mac**, in `~/Library/Application Support/Dexterity/`:
  - `config.json` (settings), `modules/` (which features are on), `rules/` (your rules), `shapes.json` (the shapes
    you drew yourself; made only when you save the first one);
  - `backups/`: a copy of a file before each change, up to 20 per file;
  - `recordings/`: touch recordings, only when you make one (see below);
  - `state/`: a note that key remaps are on, so they can be switched off after a crash.

  A config or rules file larger than 10 MB is not read: it is moved to `backups/` like a broken one.

  The update channel and Sparkle's own settings are in the app's preferences (`app.dexterity`).
- **What it reads, without changing:** your trackpad and Mission Control settings, to warn about clashing
  gestures; your keyboard shortcut settings, for the section Keyboard Shortcuts; and its own crash logs in `~/Library/Logs/DiagnosticReports`, to offer a report after a crash.
- **What leaves your Mac:**
  - An update check downloads one small file from GitHub Pages
    (`olehdemishev.github.io/dexterity/appcast.xml`). GitHub sees your IP address and the Dexterity
    version. No system profile is sent. An update itself downloads from GitHub Releases.
  - A problem report leaves only when you press **Open GitHub Issue…** (next section).
  - Your own rules can open links or run scripts; that is up to you.

## Report a problem

Choose **More → Report a Problem…** in the menu. After a crash Dexterity opens the same window once by itself,
and the menu says **Dexterity quit unexpectedly last time. See the report…**.

The window shows the full text of the report before anything happens. It holds only the Dexterity version,
macOS version, Mac model, processor type, which features are on, and for a crash the technical crash
details. Names, paths, identifiers, your rules, apps and keys are never in it. Add what happened if you
like, but nothing personal: your own words are not checked. Then press **Open GitHub Issue…**: your browser
opens GitHub with the text filled in. The text is part of the link, so GitHub receives it at that moment, but
nothing is public until you press Submit there (you need a GitHub account), and you can still edit it. A
very long report is shortened to fit the link. **Don't Send** closes the window.

You can also [open an issue](https://github.com/OlehDemishev/dexterity/issues) directly.

### Why didn't my gesture work? The Touch Visualizer

Choose **Touch Visualizer…** in the Dexterity menu (or **Open Touch Visualizer…** under Trackpad → Edges and Check in the main window).
The window draws your trackpad at its real proportions with your fingers on it, the lines of the tap zones
(upper and lower part, quarters; edges and corners when a rule uses them) and the strips along the edges where an edge slide starts. After each
touch it says in plain words what Dexterity recognized and what came of it: the rule ran, no rule uses the
gesture, the rule is off or waits for your approval, it only works in other apps, the app in front is
excluded, or Dexterity is paused. If nothing was recognized, it says why: the fingers moved too far for a
tap, not far enough for a swipe, the last finger came too late, the finger started outside the edge strip,
and so on. It reads the trackpad only while the window is open and keeps nothing after you close it.

You can record touches there too: type a name (or pick one of the suggestions, such as `edge-left-up`),
press **Start recording**, repeat the gesture, press **Stop recording**. The file is named after it, and
**Show in Finder** shows it.

**Check Gestures…** in the same window goes through every gesture Dexterity knows, one at a time, in about
15 minutes. It says what to do and how many times, ticks each attempt it recognized, and says in the same
words why not when it did not; some steps you try yourself and answer **Works** or **Does Not Work**. While a
step asks for a gesture, your rules do not run (your Pause setting is left as it is), so a 4-finger tap that
closes apps closes nothing. Your touches and the results are saved in
`~/Library/Application Support/Dexterity/recordings/checks/<date and time>/`: finger positions and times,
what was recognized, your answers and notes, the kind and size of your trackpad and its macOS settings, never
its name and never any key. **Show in Finder** and **Copy Results** at the end help to send them.

### How to record a gesture for a bug report

If a gesture is not recognized, or fires when it should not, a touch recording shows exactly what the
trackpad reported.

1. Press the pause button in the Dexterity menu (**Now**), so the gesture does not run your rules while you record.
2. Choose **Record touches** in **Touches**. Use a mouse for the menu if you have one; if you click with the trackpad,
   the clicks on the menu (here and in step 4) are recorded too, which is fine: just say so in the report.
3. Repeat the gesture several times, the way you normally make it.
4. Choose **Stop recording**. The file is saved in
   `~/Library/Application Support/Dexterity/recordings/` as `<date and time>.dexterity-touches.jsonl`
   (with the name you gave, if you recorded from the Touch Visualizer).
5. Choose **More → Report a Problem…**, turn on **Attach a touch recording**, open the issue and drag the file
   into it (**Show in Finder** helps). If GitHub refuses the file, compress it in Finder and drag the zip.
   Press **Resume** again.

A recording holds only finger numbers, their positions on the trackpad (0 to 1) and timestamps. It holds
no keys, no text, no app names and nothing from your screen; open it in any text editor to see.

## Good to know

- **macOS gestures still happen.** Dexterity cannot block a macOS trackpad gesture. If a rule uses the
  same gesture (for example a 4-finger swipe that macOS uses for App Exposé or Mission Control), both
  happen. The rule editor warns you; pick another gesture or turn the macOS one off in System Settings.
- **Secure Input.** While a password field is focused, or Terminal's Secure Keyboard Entry is on, macOS
  hides keys from all apps like Dexterity, so keyboard shortcuts do not fire.
- **Private framework.** Dexterity reads the trackpad through MultitouchSupport, a part of macOS that
  Apple does not document. A macOS update can break gestures until Dexterity is updated. Keyboard
  shortcuts do not depend on it.
- **Connecting a Magic Trackpad.** A trackpad or Magic Mouse that connects, sleeps or reconnects while
  Dexterity runs is picked up within a second or two; the menu's **Touches** section shows how many
  are read. Each device has its own touches: two trackpads used at once never mix their fingers.
- **Gesture tuning.** If taps, swipes or pinches are missed or fire too easily, adjust them in the
  section **Trackpad** of the main window: **Sensitivity** and, under it, **Exact Values**. There is also an **Invert Y axis** switch in case up and down are swapped.
  The menu's **Last recognized** card shows what Dexterity recognized.
- **Languages.** Dexterity speaks English, German, French, Ukrainian, Polish, Spanish and Russian,
  following the Mac's language. To use another language for Dexterity only, choose it in
  **General → Language** in the main window and click **Restart Dexterity**; your rules and permissions stay as
  they are. It is the same setting as **System Settings → General → Language & Region → Applications**: a
  choice in either place shows in the other. A problem report stays in English (see
  [Report a problem](#report-a-problem)); what you write in it can be in any language.
- **Rules that run commands or press keys ask first.** A rule that runs a shell command, an AppleScript, a
  link that is not a web page, or presses keys runs only after you approve it, and so does every rule that
  typing an abbreviation runs. Rules you save in the Rules
  window are approved by saving. Rules added or changed any other way (by another app, a restored backup, a
  rules file from another Mac, or the first start after the update that brought this) wait: the menu says
  so, and **Rules…** lists them with the full text of what they would run, with **Approve** and **Delete**.
  Approve only rules you added yourself. Approvals are kept in the keychain of this Mac; if it cannot keep
  them, an approval lasts until Dexterity quits, and the Rules window says so.
- **Pause and quit.** The pause button in the menu stops all rules until you resume or Dexterity restarts;
  the icon changes while paused. **Quit Dexterity** is under **More** (or ⌘Q while the menu is open). Single features can be switched off in
  their tiles of the [Overview](#main-window).

### Uninstall

1. Turn off **Open Dexterity at login** in the section **General** of the main window, then choose **More → Quit Dexterity** in the menu.
2. Move **Dexterity** from Applications to the Trash.
3. Remove it from the **System Settings → Privacy & Security** list named under [Permissions](#permissions)
   (select it, press **–**), and from **Input Monitoring** and **Automation** if it is listed there.
4. Delete your rules and settings: the folder `~/Library/Application Support/Dexterity`, and the
   preferences file `~/Library/Preferences/app.dexterity.plist`. Sparkle may also have left
   `~/Library/Caches/app.dexterity`.

If Dexterity still shows up in **System Settings → General → Login Items**, remove it there.

## Main window

**More → Open Dexterity…** in the menu opens the main window: a sidebar and the **Overview**. The window shows the Overview the
first time after launch, later the section you left it on. The Overview lists what needs your attention (the same warnings as the
menu, Pause, an update that waits) and has a tile for every feature: its switch, what it does now, and a title that leads to it
(Protection from ⌘Q and ⌘W and the lock for cleaning have a tile of their own). The tiles read when the Overview is on screen;
the Mac's load is read only while you can see it.

**Rules…** opens the same window at its section **Rules**. The list has a search field (⌘F; name, what the rule says, apps; the down arrow goes on to the list)
and the chips **All**, **Trackpad**, **Keyboard** and **Others**; drag the line beside it to make it wider. The chosen rule is
shown as **When**, **In**, **While** and **Do**, with a drawn trackpad for a gesture, and a bar with **Save** that is always in
sight. **⌘,** (or the gear in the menu) opens it at **General**: startup, appearance,
language, updates and the rules files. **Permissions** shows what macOS allows. **System** has a page each for Keep Awake, Mac load
and quick actions.
**General → Appearance** makes Dexterity always light or always dark, or follow macOS (**Auto**).

## Trackpad section

**Trackpad** in the sidebar of the main window (also the Overview's trackpad tile) has three pages. **Edges and Check** draws the
trackpad's two edges and says what each one changes and whether that works on this Mac, how many multitouch devices are connected
and what the last gesture was; from there you open the Touch Visualizer, record touches, or go to the trackpad rules
(**Show Rules**). **Sensitivity** has the steps for each kind of gesture, the double tap pause and the exact values. **Palm and
Haptics** has palm rejection, haptic feedback and macOS's three-finger drag (shown, never changed).

## Keyboard section

**Keyboard** in the sidebar of the main window (also **Keyboard…** in the menu, and the keyboard tiles of the Overview) holds
everything about the keyboard on six pages: **Keys**, **Hyper and Super**, **Timing and Layers**, **Layouts**, **Menus** and **Protection**.

**Keys** shows a drawn Mac keyboard. Click a key and choose what it does: **As usual**, **Switches the language** (in turn, as the
globe key does; a modifier only when pressed on its own, so its shortcuts keep working), **Works as another key**, or **Runs an
action**. The first three are saved at once, an action with **Save**, all as ordinary rules and key remaps. A key that is already
set up in a way the drawing cannot show (a rule for some apps only, Hyper, a layer, and so on) says where it is set up. The Fn
(Globe) key cannot be changed, and F1 to F12 work while Fn is held if macOS uses them for brightness and volume.

## Key remaps

**One Keyboard Only…** on the page Keys makes one key act as another (Caps Lock becomes Escape), with ready-made
choices such as swapping Command and Option on a PC keyboard. A remap can be for every keyboard, the built-in one, or one
external keyboard; the list shows a USB keyboard's own product name ("MX Keys (USB)"), read only to draw the list and never kept,
logged or saved. Bluetooth and built-in keyboards show their kind and numbers only, because over Bluetooth macOS gives the
device's Bluetooth name, which you set and which often holds your first name (no such name, serial number or Bluetooth
address is read; a remap saves only vendor and product numbers). Remaps go through `hidutil`, so they work in password fields too, and they never
replace a key another app (BetterDisplay, for example) already maps: the menu says which key was left alone. They are
saved in the keyboard module's settings (`modules/keyboard.json`, option `keyRemaps`); the older option `hidRemaps` still
reads, as remaps for every keyboard.

## Hyper and Super keys

**Keyboard → Hyper and Super** has two keys that, held with another key, act as a set of modifiers. **Hyper** acts as ⌃⌥⇧⌘ together:
use it as the modifier of a shortcut rule (Hyper + W). Its key is Caps Lock by default, which Dexterity changes to a key nothing
else uses while Hyper is on (the same way as a key remap, so it never replaces a key another app maps, and the change is cleared when
Hyper is switched off or Dexterity quits). Pressed and let go alone, it gives Escape, nothing, or (for another key) itself. **Super**
acts as the combination you choose (any of ⌃⌥⇧⌘), can type a key of its own when tapped alone, and has a list of apps where it stays an
ordinary key. They need the Keyboard module and the Accessibility permission, and do nothing in Dexterity's own windows or
while a password field has Secure Input on. Held with the mouse, the modifiers are not on a click (only on keys). Both are saved in the
keyboard module's settings (`modules/keyboard.json`, options `hyper` and `super`). A key you have remapped yourself cannot also be Hyper
or Super: the setting says so and stays off.

## Tap-hold, double presses and keys pressed together

**Tap-hold keys** (Keyboard → Timing and Layers, "home row mods"): a key types itself when you tap it, and acts as the
modifiers you choose (any of ⌃⌥⇧⌘) when you hold it. By default a held key becomes its modifiers when another key is pressed **and
let go** while it is held, or when its hold time (0.2 s, one time for all keys or one per key) runs out; letters typed in a quick roll
stay letters. You can choose to decide as soon as another key is pressed instead (faster, but a fast roll can become a shortcut). Two
tap-hold keys held together combine. A tap-hold key is typed a moment late (when it is let go or the next key comes).

**Double press** and **keys together** are triggers of rules (rule editor → Keyboard). A double press of ⌘, ⇧, ⌥ or ⌃ (either key) or of
another key runs the rule; a modifier is never held back, so Command still works as Command, and the rule runs on the second let-go. A
double press of an ordinary key waits for the double-press time (0.3 s) before the single press is typed. **Two keys together** (for
example J and K) run the rule when both go down within the keys-together time (0.05 s); typed one after the other they stay letters,
in order. Both times are set in Keyboard → Timing and Layers. A key does not wait at all in an app where no rule would run, nor in Dexterity's
own windows, while paused or asleep, or while a password field has Secure Input on. The tap-hold settings are saved in the keyboard
module's settings (option `keyPresses`). A key you have remapped yourself, or that is Hyper or Super, cannot also be a tap-hold key.

## A modifier pressed alone

A rule can start with ⌘, ⌥, ⌃ or ⇧ pressed and let go on its own, the left and the right key told apart: for example Right Command
switches to one keyboard layout and Left Command to another. The key works as usual, nothing is delayed. It counts when the key comes
up within 0.3 s (Keyboard → Timing and Layers, 0.15 to 0.6 s) with no other key, modifier, click or scroll in between. A rule with a double
press of the same modifier runs too: the single one after the first press, the double one after the second.

**Switch keyboard layout** uses only the layouts switched on in System Settings and never adds or removes one. Input methods that
compose text (Chinese, Japanese, Korean) may finish the switch only after a click in the text. Nothing switches while Dexterity is
paused, during Secure Input or while a Dexterity window is in front.

## A keyboard layout per app, and a label

**Keyboard layouts** is a module of its own, off until you switch it on (its tile in the Overview, or Keyboard → Layouts). First turn
off macOS's own “Automatically switch to a document’s input source” (System Settings → Keyboard → Text Input → Edit).

- Give apps a layout in a list, choose one for all other apps (or leave the layout as it is), and, if you like, have Dexterity
  remember the last layout of each app. An app in the list always gets its own layout. It is set when the app comes to the front; a
  layout you then choose yourself stays until the app comes to the front again. What is remembered is kept in memory only.
- After every change a small label shows the layout's short name (“DE”, “UK”): at the text cursor, at the pointer, in the middle of
  the screen, or not at all, for 0.8 s (0.3 to 3 s). Where the text cursor is not known (macOS has not allowed Dexterity to control the Mac, a password field,
  some apps), the label is at the text field or at the pointer. Only the cursor's position is asked for, never the text.

## Layers

**Layers** (Keyboard → Timing and Layers): while a key is held, other keys turn into keys of your choice. For example, hold Caps Lock or
Space and H J K L become the arrow keys, or the number row becomes F1 to F12. Each remap can add modifiers (⇧ for selecting, ⌘…).
Held, the layer key is on once another key is pressed **and let go** (or after the hold time, 0.2 s, or at once on the next press if
you choose that); typed in a quick roll, a key like Space stays a letter. Tapped alone, the layer key does what you choose: nothing,
the key itself, or Escape. A key that is held keeps repeating as the key it became (an arrow keeps moving), and lets go with the
layer key's release or its own. Keys the layer does not change are typed as ever. A layer key waits a moment before it is typed, never
in Dexterity's own windows, while paused or asleep, or in a password field (Secure Input). A key you remapped yourself, Hyper, Super or
a tap-hold key cannot also be a layer key or be remapped by a layer: the setting says so and stays off. Saved in the keyboard module's
settings (option `layers`).

### Mouse keys

A layer's key can also work the mouse: move the pointer, scroll, click with the left, right or middle button, or move slower while
held. **Add Layer** has ready-made ones on I J K L (U and O click, H and N scroll, F is slower), on the arrow keys and on the number
pad; afterwards each is an ordinary layer. A short press moves one point; held, the pointer speeds up to the top speed you set.
A layer can also be **switched on and off by a tap** of its key: a small sign shows that it is on; its key or Escape switches it off,
and so does a time without any of its keys (30 s, 5 s to 5 min). A button held by a key goes up with the key, with the end of the
layer, whenever Dexterity lets go of the keyboard (pause, sleep, password fields, the cleaning lock, quit) and after 30 s at the
latest. Mouse keys, like layers, do nothing while a window of Dexterity is in front.

## Macros

The action **Play macro** presses keys, clicks and pauses, step by step: 1 to 200 steps, a pause of at most 30 s and 10 minutes
of pauses in all. You write the steps in the Rules window, or record them. A step is a key combination, a click (left, right or
middle, once to three times, at a place) or a pause, each key and click for any app or for one app that must be in front (the macro
waits up to 2 s for it). Places are counted from the top left corner of the front window, of the main screen, or from where the
pointer is when the macro starts. **Pauses** keeps them, leaves them out, or makes them the same everywhere.

**Record Macro** (under the steps) writes down what you do: switch to the app and do it there. While it records, a sign on every screen
shows the seconds and steps so far and has a **Stop** button, no rule runs, and your keys and clicks reach the app as always. It
ends by itself after 60 s or 200 steps, at a password field (nothing typed there is recorded; a password typed where macOS does
not hide it, for example in Terminal, is), on pause, sleep, the cleaning lock, when rules or settings change and when anything
else is recorded. The click that switches from Dexterity to the app is not a step. Drags, clicks with ⌘, ⌥, ⌃ or ⇧ held, other mouse buttons,
media and Fn keys and the repeats of a held key are left out, and the list that follows says how many. That list lets you remove
steps and change the pauses; only **Use These Steps** puts them into the rule, and only **Save** writes them. **Discard**, another
rule, closing the window or quitting forgets them.

A macro repeats places and does not look at the screen. It stops at any key or click of yours, when another app than the step's is
in front, on pause, sleep, in password fields, when rules or settings change, while you record a trigger, at the cleaning lock,
when a Dexterity window is in front and at quit; a small text says why, and the rule's later actions do not run. One macro plays at
a time. A macro always needs your approval, which shows every step. It is written in the rules file as plain text: put no password
into it.

## Menu shortcuts

**Menu shortcuts** is a module of its own, off until you switch it on (its tile in the Overview, or Keyboard → Menus). Hold ⌘ alone
for a second and a panel lists the keyboard shortcuts that are in the menus of the app in front, menu by menu; items that are off now
are paler. Let ⌘ go and it is gone. A key, another modifier, a click or scrolling before the panel appears stops it until you press ⌘
again. You choose the time (0.5 to 3 seconds), which ⌘ key counts, whether the Apple menu is listed (it is not at first) and apps
where holding does nothing.

The action **Show menu shortcuts** shows the same panel from any gesture or key. It then stays until Escape, a click, any key or the
same trigger again. The key you press still goes to the app as usual, so Escape may also close a dialog there.

The panel only shows: it takes no click or focus, and Dexterity holds back no key and presses nothing. What it reads of the menus is
forgotten when the panel closes. It cannot show shortcuts that are not in a menu, or menus that an app fills only when you open them.
An app that answers slowly gives a list that says it is not complete; whole menus that do not fit on the screen are counted at the foot.
It needs the keyboard module and the Accessibility permission.

## Quit and close protection

**Quit and close protection** (Keyboard → Protection) keeps ⌘Q and ⌘W from quitting an app or closing a window by accident. It is off
until you switch it on, for each of the two on its own:

- **Hold:** the shortcut must be held for 0.6 s (0.3 to 1.5); it is then sent once. Letting go earlier does nothing.
- **Press twice:** the second press within 1 s (0.5 to 2) goes to the app.

A small hint says what to do. Choose the apps: all but the listed, or only the listed. ⇧⌘Q, ⌥⌘W and the like are other shortcuts
and are left alone; the keys are those that type Q and W in your keyboard layout. Your own rule on ⌘Q or ⌘W comes first. Quitting
from a menu, from a rule or from another program is not held back, and it does not work in password fields, in Dexterity's own
windows, in apps Dexterity is switched off for, or while paused. Saved in the keyboard module's settings (option `quitProtection`).

## Lock for cleaning

**Lock Keyboard for Cleaning** (the menu bar menu, Keyboard → Protection, or a rule with the action "Lock for cleaning") makes keys
do nothing, so you can wipe the keyboard. No rule runs meanwhile, from the keyboard, the trackpad or the mouse. In Keyboard →
Protection you choose how long it lasts (2 minutes; 0.5 to 10), whether clicks and scrolling are blocked too (off), and
whether every screen turns black or a small sign shows.

It ends by itself after that time, earlier when you hold **both ⌘ keys** for 3 seconds, or with the Finish button (not there while
the mouse is locked). It also ends on Pause, sleep, the screens sleeping, a user switch, a password field, and when Dexterity quits.

It cannot block the power button, Touch ID, the volume, brightness and media keys, or the trackpad's system gestures, and the
pointer still moves. It does not start while a password field is active or Dexterity is paused.

## Keep Awake

**Keep Awake** (main window → **System → Keep Awake**) stops the Mac from going to sleep by itself. It is off until you switch it on. The menu then has
a card with 15 minutes, 1 hour, 2 hours and Always (until you switch it off) and a Turn Off button, and says what holds the Mac awake and how long still; the menu
bar icon gets a small dot. It can also keep awake by itself: while the Mac is on power (a Mac without a battery always is), while an
external display is connected, or while apps you choose are running. **Keep the display on too** is a separate choice, on the same page. A rule can do
it with the action "Keep awake".

A hold you set by hand survives a restart of Dexterity, but not its time. Dexterity's Pause does not end it. Closing the lid still
puts the Mac to sleep: Dexterity uses only macOS's own request against idle sleep and changes no setting. Quitting Dexterity or
switching the module off ends it. The logic is adapted from AI Hub Bar.

## Mac load

**Show how busy the Mac is** (**System → Mac load** in the main window) adds a **Mac** section to the menu. It is off until you switch it on, and needs no
permission. It shows the processor, memory (used and, if raised, its pressure), graphics (if macOS says), the free space on the
startup disk, network speed, the battery (if there is one) and the five busiest processes. By choice, the processor and memory
numbers stand beside the menu bar icon, and notifications tell you once when the processor has been over 90 % for 5 minutes,
memory is critically short, swap has grown past half of the memory (at least 4 GB), disk space is under your limit (10 GB unless
you change it) or the battery is under 15 %.

It reads macOS's own counters (and `ps` for the processes): every 2 seconds while the menu shows the section, every 30 seconds
only for numbers in the menu bar or notifications, and otherwise not at all; nothing while the Mac or its display sleeps.
Network speed counts the real interfaces (Wi-Fi, Ethernet, adapters), not VPN tunnels or bridges, which carry the same bytes
again. Readings and process names are shown and forgotten: they are never written to a file, a log or a problem report. The
logic is adapted from AI Hub Bar.

## Quick actions

Five things as buttons in the menu and as actions for any gesture or key: **Dark Mode** on or off, **Lock screen**, **Display
off**, **Eject disks** and **Empty Trash** (in a rule: System command). **Quick actions in the menu** (**System → Quick actions** in the main window) adds the
buttons to the menu's Now section; it is off until you switch it on, and you choose which buttons it shows. The actions work in
rules whether it is on or not. The buttons work also while Dexterity is paused; rules do not.

- **Eject disks** ejects every local disk that is ejectable, removable or external, as Finder does, never by force. It leaves the
  startup disk, its other volumes, network shares, and the disk that holds Dexterity or its settings. A disk that stays is named
  on screen; names of disks are never written to a file or a log.
- **Empty Trash** cannot be undone, so it always asks, also from a rule, and only Dexterity itself can start it: not a link, a
  script or an agent. A rule with it waits for your approval.
- **Dark Mode** and **Empty Trash** are done by System Events and Finder: macOS asks for its Automation permission at the first
  use.

The logic is adapted from AI Hub Bar.

## Leader sequences

A **leader sequence** (rule trigger "Key sequence") is a leader key followed by one to four more keys, for example Hyper+Space, then L.
The leader is a key with modifiers (Hyper is ⌃⌥⇧⌘, one button in the editor) or a key that types nothing, such as F13. After it the
next keys are not typed: a small panel shows what can follow with the name of each rule, and each key must come within 2 s of the
one before (0.5 to 5 s, Keyboard → Timing and Layers). Escape, a key that is in no sequence, or the time running out
leaves it and types nothing. The editor warns about a leader you type with, a leader that is also a shortcut, and a sequence that
hides a longer one. Keys are picked from lists, never recorded.

## Complex rules: several keys, conditions, variables

Three additions to rules (ADR-0053), for what Karabiner calls complex modifications:

- **Press several keys** (an action): up to 32 key combinations, pressed one after the other, each one down and up. Like Press keys, a
  rule with it waits for your approval when it was added or changed outside Dexterity.
- **Variables**: a named switch with a text value, `off` until something sets it. The actions **Set variable** (On, Off or a value of your
  own) and **Switch variable on or off** change one at the moment the rule runs, so the very next key already sees it. They run no code and
  press no key, so they need no approval.
- **While**: conditions of a rule, in the rule editor between In and Do. Each says a variable is, or is not, a value, and all must hold;
  they work for every trigger, gestures and clicks too. A rule whose conditions do not hold does not exist for that event: no key is
  taken, none waits, no click is kept back, and the next rule for the same trigger is tried. For one trigger, rules for particular apps come
  first, then rules with conditions, then the file's order. A slide looks at its conditions once, when it starts.

Names and values have 1 to 40 characters: letters of any script (with up to 2 marks on a letter), digits, single spaces inside, `- _ . : / +` and an apostrophe between two letters (`don't`, `п’ять`), nothing else (a name is shown in quotation marks when a rule waits for approval, so none may end the quotation or look like it). A name that mixes Latin, Cyrillic or Greek letters is marked there. The word `conditions` is read in one place only, `trigger.conditional.conditions`: anywhere else in a rule, at any depth, the rule is unreadable. A variable is set by your rules or by you, never from a link, script, the command line or an agent. `conditions` written beside the trigger instead of inside it make a rule unreadable (it would run without them).

A mode, for example H J K L as arrows while "navigation" is on: one rule on ⌃⌥N with **Switch variable on or off** "navigation", four
rules on H, J, K and L with the condition "navigation is on" that press the arrow keys. Variables live in memory only: they are all off
after a start and after your Pause (the gesture check and recording a drawing hold rules back but keep them). While one is on, the menu lists it with **Turn All Off**, so a mode you forgot always has a way out. A
reload of the rules keeps a variable that a rule still mentions. The editor warns about a plain key taken while its conditions hold, a
condition on a variable that no rule sets, and a variable that is set but never tested.

In the rules file a rule with conditions has its trigger written as `{"conditional": {"trigger": …, "conditions": [{"variable": "navigation",
"is": "on"}]}}` (or `"isNot"`), which versions before this one cannot read: they leave the rule off and keep it, instead of running it
without its conditions. A condition this version cannot read makes the rule unreadable too. Rules without conditions are written as before.
Not included: conditions by keyboard or input source, arithmetic, "or" between conditions (use two rules), a time limit on a variable.

## Typing an abbreviation

A rule's trigger can be **Typing an abbreviation** (rule editor → Keyboard): 2 to 32 characters without spaces, such as `;pause`. When
you finish typing it, the last character is held back, the ones before it are deleted and the rule runs. By default it counts only at
the start of a word and ignores capital letters. It needs the Keyboard module and the Accessibility permission.

## All shortcuts

The section **Keyboard Shortcuts** of the main window (**Keyboard Shortcuts…** in the menu, or the sidebar) lists every keyboard
shortcut in one place: your rules with a keyboard trigger (also switched-off ones and ones that wait for approval) and macOS's own
shortcuts. Search (⌘F) by name, key or app, and filter to
Dexterity's, macOS's or conflicts only. A shortcut is marked when macOS or another of your rules uses the same keys where both can
apply, also when a sequence, a double press or an abbreviation gets in the way of another, when a double press or keys pressed
together hold back the key of a one-key shortcut, or an abbreviation clashes with one
of your snippets (snippets themselves are not listed). A row shows five reasons at most and says how many more there are. A click on a rule shows it in **Rules**. The arrow keys move through the list and Return does what the
row's button does. macOS's settings are only read; its shortcuts are changed in System
Settings → Keyboard. A macOS shortcut Dexterity does not know is listed as "Another macOS shortcut".

## Snippets

Snippets are saved texts. Make them in the section **Snippets** of the main window (**Snippets…** in the menu, or the sidebar): a name,
the text, an abbreviation if typing it should insert the text, in which apps, and how (typed or pasted). The list at the left has a
search field (⌘F), **+** (⌘N) and a menu for import and export; the bar with **Save** (⌘S) under the editor is always in sight. `{date}`, `{time}`, `{clipboard}` and `{cursor}` are filled in as the
text is inserted. The action **Show snippets** (bind it to a gesture or a shortcut) opens a search panel: type, choose with the arrows,
press Return, and the text goes into the app you were in; Escape or a click elsewhere closes it. CSV and JSON files can be imported
(with a preview) and the list exported as JSON.

Snippets are plain text in Dexterity's folder, also in `backups/`: do not keep passwords in them. Snippets added or changed outside
Dexterity are not inserted until you have read and approved them.

What Dexterity keeps of your typing: how far the last characters match an abbreviation, never the characters (ADR-0054). It forgets
that when you switch apps, click, use the arrows, Tab, Return, Escape or a shortcut with ⌘ or ⌃, after 10 seconds, and while paused or
asleep. Nothing is read when no abbreviation exists, in excluded apps, in password fields (Secure Input) or while an input method
(Chinese, Japanese, …) is selected. It can go wrong where an app changes the text as you type (autocorrect), and in some remote
desktops and games.

A snippet of several lines or of more than 200 characters is pasted rather than typed (one set to be typed: of more than
2,000 characters), and the clipboard is put back a moment
later. Pasting is no protection in a terminal: some shells run every pasted line at once.

## Utilities

Small windows that open from General → Utilities, or by a rule's action. They leave the app you work in where it is.

- **Clipboard History** (off by default): the last texts you copied, in memory only; what password managers mark as secret is
  left out.
- **Shelf**: put files aside and drag them out again; the files stay where they are. **Scratchpad**: one sheet of notes.
- **Command Bar**: one field for your rules, these tools and your apps. **Radial Menu**: up to eight rules around the pointer.
- **Uninstaller** and **Cleaner**: an app with its files, or caches, logs and build files, to the Trash — never deleted.
- **Ports**: what your programs listen on. **Homebrew**: upgrade and uninstall packages.
- Actions for rules: screenshots, screen recording, text from the screen, a colour picker, cut and paste of files in Finder, a
  new text file, and the brightness of a monitor over DDC.

## Not there yet

These are planned (see the [roadmap](docs/plan/ROADMAP.md)), not in this beta:

- Magic Mouse gestures (they need recordings from a real mouse).
- F1 to F12 per app (ADR-0059), and switching off the built-in keyboard.
- Quitting chosen apps when their last window closes.
- Homebrew install.

---

## For developers

### Build from source

```bash
brew install xcodegen
export DEXTERITY_TEAM_ID=XXXXXXXXXX   # your Apple Developer team id, for code signing
make test                             # core tests
make run                              # build and launch
```

Local builds are signed with your Apple Development certificate, so permissions survive rebuilds. Debug
builds never check for updates. The Xcode project is generated from `project.yml` (`make project`); do not
edit or commit it.

Rules that run code or press keys need the user's approval, kept in the keychain group of the team that
signs the app (ADR-0034). That group needs a provisioning profile. With `DEXTERITY_TEAM_ID` set, `make run`
lets Xcode make a development profile for your team and, the first time, register this Mac in it. Without a
team id the project leaves the group out, in Xcode and in `make run` alike, and the app is signed to run
locally. If signing fails for your team, leave the group out by hand:
`make run DEXTERITY_ENTITLEMENTS=App/Resources/DexterityNoTeam.entitlements`. A build without the group runs,
but cannot keep approvals.

### Contributing

Issues and pull requests are welcome. Read [`CLAUDE.md`](CLAUDE.md) first: architecture, rules and
commands. Every pull request must pass `./scripts/check.sh`. New gestures come with touch recordings in
[`Kit/Tests/DexterityCoreTests/Fixtures/touches`](Kit/Tests/DexterityCoreTests/Fixtures/touches).
Decisions and their reasons: [`docs/adr`](docs/adr/README.md).

Every feature and fix ends with translations: a new or changed text is added in all supported languages
in the same pull request, or `./scripts/check.sh` fails.

### Fans and temperatures

Off by default. Switch it on in System → Fans to see how fast the fans turn and how warm the Mac is. Dexterity only reads: it
needs no permission and changes nothing.

### Translations

Texts live in three string catalogs, keyed by the English text, with a comment for translators on each:
[`Kit/Sources/DexterityCore/Resources/Localizable.xcstrings`](Kit/Sources/DexterityCore/Resources/Localizable.xcstrings)
(triggers, actions, rule sentences, warnings, errors), [`App/Resources/Localizable.xcstrings`](App/Resources/Localizable.xcstrings)
(windows, menu, settings) and [`App/Resources/InfoPlist.xcstrings`](App/Resources/InfoPlist.xcstrings)
(the permission prompt). Open them in Xcode, or edit the JSON. The Kit also has generated
`Kit/Sources/DexterityCore/Resources/<lang>.lproj` folders: never edit those, run `make strings` after a
change to the Kit's catalog and commit both (`./scripts/check.sh` tells you when you forgot).

- **Correct a translation:** change its `value` in the catalog, keep the placeholders (`%@`, `%1$@`,
  `%lld`) and the state `translated`; for the Kit's catalog, run `make strings`. Use the words macOS itself
  uses in that language (System Settings, Finder). Run `./scripts/check.sh`, and look at the window the
  text appears in: a longer text must still fit.
- **Add a language:** add its code to `Loc.languages` (`Kit/Sources/DexterityCore/Localization/Loc.swift`),
  to `CFBundleLocalizations` in `App/Resources/Info.plist` and to the language loops in
  `scripts/check.sh`, its plural categories to `LocalizationTests`, its own name to `AppLanguageTests`, and
  a translation for every key in all three catalogs, then `make strings`. The tests list every key that is
  missing. The language picker in the section General lists it by itself.
- **Add a text in code:** in the Kit, `Loc.string("English text", comment: "…")` or `Loc.format` with
  positional placeholders for whole sentences; in the app, SwiftUI's `Text("…")` or
  `String(localized: "…", comment: "…")`. Then add it to the catalog in every language. Text that must not
  be translated (file formats, logs, the problem report itself) stays out of `Loc` and uses
  `Text(verbatim:)`.

### Credits

- Ideas and, where noted in file headers, adapted code from [Vorssaint](https://github.com/vorssaint/vorssaint-utils) (GPL-3.0).
- The MultitouchSupport struct layout comes from the work of the MiddleClick and OpenMultitouchSupport projects.
- The reading of fans and temperatures is taken from [MacFanOverride](https://github.com/huntly-digital/MacFanOverride) (MIT, Copyright (c) 2026 Huntly Digital).
- Keep Awake, Mac load and Quick actions are adapted from AI Hub Bar (MIT, Copyright (c) 2026 Oleh Demishev).
- Updates by [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT); licence notices in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
- Inspired by BetterTouchTool, Karabiner-Elements and Rectangle.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).

## Links

`dexterity://run?rule=Name` runs a rule by its name. It works only for a rule you have allowed (in the rule's menu ⋯,
“Allow Links to Run This Rule”, then Save): any app or web page can open such a link.

The same from a terminal or a script: switch on **General → Command line and other programs**, add the alias shown there to your shell, then
`dex status`, `dex list`, `dex run "Name"`, `dex awake 1h`, `dex sleep`. `dex` can run only the rules that links can.

The same for AI agents and over HTTP, each off until switched on there (ADR-0073):

- **AI agents (MCP):** the section shows the `claude mcp add …` line. Dexterity asks you before an agent runs a rule or
  keeps the Mac awake; no answer in a minute is a no.
- **HTTP**, this Mac only: `POST http://127.0.0.1:47321/dex` with `Authorization: Bearer <token>` (**Copy Token**) and a body
  such as `["run","Name"]`. Rules that run code never run this way.
