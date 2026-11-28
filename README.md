<p align="center">
  <img src="docs/icon.png" width="128" alt="CaMirror icon">
</p>

<h1 align="center">CaMirror</h1>

<p align="center">
  A menu bar virtual camera for macOS — freeze, loop, hide, replace with a picture or mirror your video in any app.<br>
  Works with Zoom, Google Meet, Microsoft Teams, FaceTime, Slack and anything else that uses a camera.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black">
  <img alt="Swift 5" src="https://img.shields.io/badge/Swift-5-orange">
  <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-blue">
  <a href="https://github.com/rmazann/homebrew-tap"><img alt="Homebrew" src="https://img.shields.io/badge/Homebrew-rmazann%2Ftap-FBB040?logo=homebrew&logoColor=white"></a>
  <a href="https://github.com/rmazann/CaMirror/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/rmazann/CaMirror"></a>
</p>

<p align="center"><b>Install with Homebrew</b></p>

```bash
brew install --cask rmazann/tap/camirror
```

<p align="center">
  Signed with Developer ID and notarized by Apple · <a href="#install">other install options</a>
</p>

---

## Features

| | |
|---|---|
| **Live** | Your real camera, passed straight through. |
| **Freeze** | Holds the current frame. |
| **Loop** | Repeats a clip of you. Either the last 2 seconds, or a clip you **record** (up to 15 s). |
| **Image** | Shows a picture you choose instead of your video, e.g. a "be right back" screen. |
| **Hide** | Sends a black frame instead of your video. |
| **Mirror image** | Flips the video horizontally for everyone who sees it. |
| **Mute microphone** | Mutes your Mac's default input device from the menu bar or a shortcut. |
| **Open at login** | Starts CaMirror when you log in. |

CaMirror lives only in the menu bar — no Dock icon, no windows in your way. The panel shows a live preview of exactly what others see.

### Keyboard shortcuts

These work system-wide, even while you're in a call:

| Shortcut | Action |
|---|---|
| <kbd>⌥</kbd><kbd>⌘</kbd><kbd>G</kbd> | Live |
| <kbd>⌥</kbd><kbd>⌘</kbd><kbd>F</kbd> | Freeze |
| <kbd>⌥</kbd><kbd>⌘</kbd><kbd>L</kbd> | Loop |
| <kbd>⌥</kbd><kbd>⌘</kbd><kbd>E</kbd> | Record a loop clip / stop recording |
| <kbd>⌥</kbd><kbd>⌘</kbd><kbd>I</kbd> | Image |
| <kbd>⌥</kbd><kbd>⌘</kbd><kbd>H</kbd> | Hide |
| <kbd>⌥</kbd><kbd>⌘</kbd><kbd>R</kbd> | Mirror image |
| <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd> | Mute / unmute microphone |

Pressing Freeze, Loop, Image or Hide again returns to Live.

## How it works

CaMirror has two parts:

- **`CaMirrorCamera`** — a [CoreMediaIO camera extension](https://developer.apple.com/documentation/coremediaio/creating-a-camera-extension-with-core-media-i-o) (system extension). It captures your real camera with AVFoundation, applies the selected effect with Core Image and publishes the result as a virtual camera named **CaMirror Camera**. Recorded loop clips are kept in memory as JPEG frames (~25 MB for 15 s). The Image mode picture is fitted to 1280×720 by the app and sent as a JPEG through a second custom property (`4cc_cimg_glob_0000`); it is not mirrored, so text on it stays readable.
- **`CaMirror`** — the SwiftUI menu bar app. It installs the extension, shows the panel and preview, registers the global shortcuts (Carbon hot keys, no Accessibility permission needed), mutes the microphone through Core Audio and manages the login item with `SMAppService`.

The app sends its settings to the extension as JSON through a custom CMIO stream property (`4cc_cmst_glob_0000`).

```
CaMirror/            Menu bar app (SwiftUI): panel, settings window, shortcuts, mic mute, app icon
CaMirrorCamera/      Camera system extension: capture + effects (FrameEngine.swift)
Shared/              Settings model shared by the app and the extension
Config/              Info.plist and entitlement files
```

## Install

With [Homebrew](https://brew.sh):

```bash
brew install --cask rmazann/tap/camirror
```

Or download `CaMirror-x.y.zip` from [Releases](https://github.com/rmazann/CaMirror/releases), unzip it and move **CaMirror.app** to `/Applications`. Builds are signed with Developer ID and notarized by Apple.

On first launch, approve **CaMirror Camera** in **System Settings › General › Login Items & Extensions › Camera Extensions**, then choose **CaMirror Camera** in your video app.

## Building from source

### Requirements

- macOS 14 Sonoma or later
- Xcode 26 or later (the app icon uses the Icon Composer `.icon` format)
- An Apple Developer account — camera system extensions must be signed with a team that has the System Extension capability

### Steps

1. Clone the repository and open `CaMirror.xcodeproj`.
2. In **Signing & Capabilities**, select your own team for both the `CaMirror` and `CaMirrorCamera` targets, and change the bundle identifiers (`com.ramazantutar.camirror`, `com.ramazantutar.camirror.Camera`) to your own.
3. Keep the extension's identifier equal to `CaMirrorShared.extensionBundleID` in [`Shared/CaMirrorShared.swift`](Shared/CaMirrorShared.swift).
4. Build the `CaMirror` scheme, or from the command line:

   ```bash
   xcodebuild -project CaMirror.xcodeproj -scheme CaMirror -configuration Release \
     -derivedDataPath build -allowProvisioningUpdates build
   ```

5. Copy the app to `/Applications` — macOS only installs system extensions from there:

   ```bash
   ditto build/Build/Products/Release/CaMirror.app /Applications/CaMirror.app
   open /Applications/CaMirror.app
   ```

6. On first launch, approve **CaMirror Camera** in **System Settings › General › Login Items & Extensions › Camera Extensions**.
7. In your video app, choose **CaMirror Camera** as the camera.

### Updating the camera extension

When you change code in `CaMirrorCamera/`, bump `CURRENT_PROJECT_VERSION`. On launch the app asks macOS to replace the older extension and then restarts itself once, so the new camera shows up in the preview.

## Notes

- Recording a loop clip needs the camera to be running — keep the panel open (its preview uses the camera) or have a video app using CaMirror Camera.
- Some microphones don't expose a mute control. CaMirror then sets the input volume to zero and restores it when you unmute.
- If you use a menu bar organizer (Hidden Bar, Bartender, …), it may hide CaMirror's icon after updates.

## License

[MIT](LICENSE) © 2026 Ramazan Tutar
