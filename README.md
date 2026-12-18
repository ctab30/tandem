# Tandem

Tandem is a menu-bar voice agent for your Mac. Say **"Tandem"**, then tell it what to do, and it looks at the screen you are using and drives it for you: clicking, typing, opening apps and sites, and so on. It works on your real screen (there is no virtual display) and lives in the menu bar, with no Dock icon.

- **Wake word:** `tandem` by default (you can change it from the menu).
- **Brain:** OpenRouter, using `openai/gpt-5.6-luna` with reasoning effort `high` by default. You can pick another model from the menu.
- **Voice:** a local wake-word model (bundled), plus Parakeet Ultra and Smart Turn, which download once on first run.
- **Cost:** you pay OpenRouter for what you use. The default model is inexpensive (Tandem estimates about $0.10 per million input tokens and $0.50 per million output tokens), so a typical command costs a small fraction of a cent, though long tasks with many screenshots cost more. Tandem shows its running cost in the menu.

## Requirements

- A Mac with **Apple Silicon** (M1 or newer)
- **macOS 26** or later
- To build from source: **Xcode 26 Command Line Tools** (Swift 6.2 toolchain). Install them with `xcode-select --install`.
- An **OpenRouter API key** with some credit (see below)

## Install

### Option A: download the app (easiest)

1. Open the [Releases](../../releases) page and download `Tandem.zip` from the latest release.
2. Unzip it and move `Tandem.app` to your `/Applications` folder.
3. The app is not notarized by Apple, so the first time, **right-click Tandem in Applications and choose Open**, then confirm. If macOS still refuses, run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Tandem.app
   ```
   and open it again.

### Option B: build from source

```bash
git clone https://github.com/ctab30/tandem.git
cd tandem
scripts/build-app.sh
cp -R build/Tandem.app /Applications/
open /Applications/Tandem.app
```

The script builds a release binary for arm64 and signs it with your Developer ID certificate if you have one, otherwise your Apple Development certificate, otherwise ad-hoc. The bundle identifier is `com.ctab.tandem`.

## Get an OpenRouter key

1. Sign in at [openrouter.ai](https://openrouter.ai), open **Keys**, and create a key. Add a few dollars of credit.
2. On first launch Tandem opens its **Set up Tandem** window. Under **OpenRouter key**, paste the key (it starts with `sk-or-`) and click **Save key**.
3. Tandem stores the key in your macOS **Keychain** (service `com.ctab.tandem`). You can replace or remove it later from the Tandem menu-bar panel under **API key**.

## First-run permissions

The setup window lists the permissions Tandem needs. Click each one and approve it:

- **Microphone**: to hear the wake word and your commands.
- **Accessibility**: to click, type, and read the interface.
- **Screen Recording**: so Tandem can see the screen. macOS usually asks you to quit and reopen the app after you grant this; quit Tandem from its menu and open it again.
- **Audio Capture** (optional): used only for speaker echo cancellation, so video or music playing nearby does not trip the wake word. Setup works without it.
- **Input Monitoring**: approve it if macOS asks.

When the checks are green, click **Start Listening**. The on-device speech models keep downloading in the background; the first download of Parakeet Ultra is about 630 MB.

Then say **"Tandem, open Safari"** or whatever you want done.

## Notch Command Bar

To type a command instead of speaking it, open the **Notch Command Bar**. It drops down from the top center of the screen (from the notch on MacBooks that have one):

- Press **Option + Space**. This works even before Accessibility or Input Monitoring is granted.
- Or press at the very top center of the screen and **drag downward**.
- Or click the Tandem icon in the menu bar and choose **Command bar**, or right-click it and choose **Notch Command Bar**.

Type your command and press Return. Press Esc to close the bar.

## Notes

- The downloadable app is ad-hoc signed. If you replace it with a newer ad-hoc build, macOS may treat it as a new app and keep showing Accessibility or Screen Recording as off even though the switch is on. If that happens, run `tccutil reset Accessibility com.ctab.tandem` and `tccutil reset ScreenCapture com.ctab.tandem`, then allow them again.
- Builds from source are signed with your Apple Development certificate when you have one, which keeps permissions across rebuilds.
- If Tandem says no OpenRouter key is saved, open it from the menu bar and add one.
