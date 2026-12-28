<p align="center">
  <img src="pictures/banner.svg" width="100%" alt="Dock Preview. A grumpy owl holds up a panel with three little windows and follows your cursor along the Dock. It has seen all your windows and it has opinions.">
</p>

<p align="center">
  <b>Point at an app in the Dock and see its windows. All of them, with real pictures.</b><br>
  Even the minimized ones. Even the fullscreen ones. Even the one you lost on another Space on Tuesday.
</p>

<p align="center">
  <a href="https://github.com/emir55-alt/Dock-Preview/releases/latest"><b>Download</b></a> ·
  <a href="#sound-familiar">Sound familiar?</a> ·
  <a href="#install">Install</a> ·
  <a href="#what-it-does">What it does</a> ·
  <a href="#good-to-know">Good to know</a> ·
  <a href="#build-it-yourself">Build it</a>
</p>

<p align="center">
  <img src="pictures/film.webp" width="100%" alt="The cursor moves along the Dock. A glass panel with four postcards opens above the icon, and resting on Tokyo shows that window in full size at its place on the screen.">
</p>

https://github.com/user-attachments/assets/5011fb72-6cef-42fd-9da2-e326f7571bcf

<p align="center">
  <sub>Turn the sound on. The Dock and the cursor in the film are drawn. The panels and previews are the app itself, running.</sub>
</p>

Windows has shown little window pictures above the taskbar since Vista. On the Mac, the Dock shows you a dot. The dot means: yes, this app is open. How many windows? Which ones? Where? The dot does not want to talk about it.

So I built the thing I missed, and tried to make it feel like it came with the Mac.

The owl was hired because it can turn its head and look at every Space. It is not angry. That is just its face.

## Sound familiar?

| You | The Dock | Dock Preview |
|---|---|---|
| "Which of my six Finder windows has the invoice?" | • | Shows you all six. |
| "I minimized it. It was here a minute ago." | • | Shows it, with a real picture. |
| "It's in fullscreen. Somewhere to the right. Or left." | • | Shows it, and one click takes you there. |
| "I only want a quick look, not to switch." | • | Rest on the picture. Look. Move away. Nothing changed. |
| "Close these three, keep that one." | • | Three clicks on three crosses. |
| ⌘Tab. "No, the *other* Safari window." | Shows you one Safari. | Shows you both. |

## Install

You need a Mac with **Apple Silicon** and **macOS 26** or newer.

1. **Download** `Dock-Preview.zip` from the [latest release](https://github.com/emir55-alt/Dock-Preview/releases/latest), unzip it and move **Dock Preview** into your Applications folder.
2. **Open it once.** macOS will refuse, because the app is not notarized by Apple. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.
3. **Give it two permissions** when it asks, then quit and open it again:
   - **Accessibility**, to know which Dock icon you point at, to bring windows to the front, and to notice when you press ⌘Tab
   - **Screen Recording**, to take the pictures of the windows

That is all. Point at the Dock, or press ⌘Tab.

If you'd rather not trust a stranger's zip, good instinct. [Build it yourself](#build-it-yourself), it is one command.

## What it does

### Point at an icon and see its windows

Every window of that app, with its title, right above the Dock. Minimized, fullscreen or on another Space, they are all there. Pictures keep the shape of their window, so a tall window gets a tall picture. Click one and that window comes to the front.

<img src="pictures/windows.webp" width="100%" alt="The cursor points at the Letters icon in the Dock. A glass panel above it shows three windows with their titles: Dear Landlord, Novel, Chapter 1 and Groceries. The narrow shopping list has a narrow picture.">

### Rest on a picture and see the real thing

The window appears in full size, exactly where it is on your screen, and everything else steps back. Move away and it is gone. You looked, and nothing was rearranged.

<img src="pictures/peek.webp" width="100%" alt="The cursor rests on the small picture of Tokyo. The Tokyo window appears in full size and the other windows are dimmed.">

### Minimized and fullscreen windows are windows too

Most of the work went into this part. macOS does not like to hand out pictures of windows that are not on the screen. Dock Preview gets them anyway, and they are fresh, not a screenshot from an hour ago.

| Minimized | Fullscreen |
|---|---|
| <img src="pictures/minimized.webp" alt="A minimized egg timer is shown in full size. It is still counting."> | <img src="pictures/fullscreen.webp" alt="Reykjavik fills the whole screen. The Tokyo window is previewed on top of it."> |
| The eggs were minimized. They kept boiling. | Look at Tokyo without leaving Reykjavik. |

### Close without opening

A cross appears when you point at a picture. Middle click works too. If the app wants to ask whether to save, it still gets to ask.

<img src="pictures/close.webp" width="100%" alt="The cursor is on the round close button in the corner of the Cappadocia picture.">

### ⌘Tab, but with windows

Apple's ⌘Tab shows you apps. Dock Preview puts its own bar there, made of the same clear glass, with a picture of every window from every app and every Space. The last one you used comes first, so a quick tap on ⌘Tab takes you back and forth between two windows, even if both belong to the same app.

<img src="pictures/cmdtab.webp" width="100%" alt="⌘Tab opens a glass bar with nine window pictures. Tab moves the selection from Lisbon to Groceries, Bread and Tokyo. When ⌘ is let go, the Tokyo window comes to the front.">

Apps without an open window sit at the end, as icons. You can also use the arrow keys or click a picture.

### Tidy up while you are there

Keep ⌘ down. W closes the selected window, Q quits its app, H hides it, and H again brings it back. The bar stays open and closes the gap.

<img src="pictures/cmdtab-keys.webp" width="100%" alt="In the open bar, W closes the shopping list, Q quits Postcards and its four windows disappear, H hides Letters until only its icon is left, and H again brings its windows back.">

<sub>The keys at the bottom are drawn, so you can see what is pressed. They are not part of the app.</sub>

### Your Dock can live wherever it wants

| Left | Right |
|---|---|
| <img src="pictures/left.webp" alt="The Dock is on the left edge, the panel opens to its right."> | <img src="pictures/right.webp" alt="The Dock is on the right edge, the panel opens to its left."> |

### Start with your Mac, or quit

Open Dock Preview a second time and this small dialog appears. That is all the settings there are.

<img src="pictures/dialog.webp" width="100%" alt="A small dialog says Dock Preview is running. It has a checkbox for Open at login and the buttons Done and Quit Dock Preview.">

### And the small things

- Made of the same Liquid Glass as the rest of macOS, with a small arrow that points at the icon.
- The panel waits a blink before it opens, so it does not jump at you when you only pass by. Once it is open, moving to the next icon is instant.
- Nothing is saved to disk. There is no network code in it. No account, no tracking, no update nagging.
- Written in Swift with nothing but what macOS ships. No Electron. No packages.

<details>
<summary><b>All the controls, on one small table</b></summary>

| Do this | Get that |
|---|---|
| Point at a Dock icon | All windows of that app |
| Rest on a picture | That window in full size, at its place |
| Click a picture | That window comes to the front, from wherever it was |
| Click the cross, or middle click | The window closes |
| Move away | Everything is as it was |
| ⌘Tab, quickly | Back to the window you used before |
| Hold ⌘, press Tab | The bar with all windows. Tab again for the next one, ⇧Tab or ` to go back, or use the arrow keys |
| Let go of ⌘, or click a picture | That window comes to the front |
| W, while the bar is open | The selected window closes, the bar stays |
| Q or H, while the bar is open | The app of the selected window quits or hides, the bar stays. H again brings it back |
| Esc, while the bar is open | Nothing happened |
| Open Dock Preview a second time | A small dialog with **Open at login** and **Quit** |

There is no menu bar icon. Your menu bar is full enough.

</details>

## Good to know

Things I would want to know before I install something like this:

- **It uses private macOS interfaces.** There is no public way to get a picture of a minimized window. So this can never be in the App Store, and a macOS update can break it. If that happens, please open an issue.
- **It is not notarized.** That needs a paid Apple developer account. This is why macOS complains the first time.
- **After an update, macOS may ask for the two permissions again.** If previews stop working after updating, remove Dock Preview from both lists in Privacy & Security and add it again.
- **Tested on macOS 27.2.** It is built to run on macOS 26, but I have not run it there. Neither have I tried it with a second physical monitor. If you have either, [I would love to hear how it went](https://github.com/emir55-alt/Dock-Preview/issues).
- **It replaces Apple's ⌘Tab.** To do that, it sees your key presses while it runs. It only looks for ⌘Tab and the keys of the open bar, and keeps nothing. There is no switch for it yet: quit Dock Preview and Apple's ⌘Tab is back at once.
- **In a password field you get Apple's ⌘Tab.** macOS hides the keyboard from other apps there, and that is a good thing.
- **A browser window on another Space can look empty in the ⌘Tab bar.** Browsers throw their page away while nobody can see it. Dock Preview shows the last good picture, if it has one.
- **It shows up to 12 windows per app above the Dock.** If you have more than 12, the owl is worried about you.
- **No Intel version.**

Found a bug, or miss something? [Open an issue](https://github.com/emir55-alt/Dock-Preview/issues/new/choose). One sentence is enough. If it made your day a bit easier, a star helps other people find it.

## Build it yourself

You need the Command Line Tools (`xcode-select --install`). A full Xcode is not necessary.

```sh
git clone https://github.com/emir55-alt/Dock-Preview.git
cd Dock-Preview
./build.sh
open "build/Dock Preview.app"
```

<details>
<summary><b>Where things are in the code</b></summary>

| File | What it does |
|---|---|
| `main.swift` | Start, permissions, the small dialog |
| `Controller.swift` | Watches the Dock and decides when to show, switch and hide |
| `Panel.swift` | The panel with its tiles and the close button |
| `Peek.swift` | The full-size preview |
| `Glass.swift` | The panel shape with its arrow, one piece of glass |
| `Layout.swift` | How big everything is |
| `CmdTab.swift` | Catches ⌘Tab before the Dock does |
| `Switcher.swift` | The order of the windows, switching and closing |
| `SwitcherPanel.swift` | The ⌘Tab bar itself |
| `SwitcherLayout.swift` | How big everything is in the ⌘Tab bar |
| `Windows.swift` | Lists the windows of an app and takes the pictures |
| `Space.swift` | The private part: minimized, fullscreen and other Spaces |
| `AX.swift` | Accessibility: finding, raising and closing windows |

`./test.sh` checks the layout maths: that the panel and the ⌘Tab bar fit on the screen, and that pictures keep their proportions.

To watch what it is doing:

```sh
log stream --level debug --predicate 'subsystem == "io.github.emir55-alt.DockPreview"'
```

</details>

Pull requests are welcome. Small ones are the nicest.

## License

[MIT](LICENSE). Do what you like with it.

Music in the film: ["Dance the Night Away"](https://freemusicarchive.org/music/beat-mekanik/single/dance-the-night-away) by Beat Mekanik, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), shortened.

<p align="center"><sub>The owl has a colleague: <a href="https://github.com/emir55-alt/Blatt">Blatt</a>, a PDF app with a zebra.</sub></p>
