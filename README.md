<div align="center">

<img src="Assets/AppIcon.png" width="160" alt="SwissKit app icon">

# SwissKit

**A Swiss Army knife for your Mac’s images and documents.**<br>
Optimize, annotate, redact, convert and export, all in one small app that never sends your files anywhere.

<p>
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white" alt="Swift and SwiftUI">
  <img src="https://img.shields.io/badge/app%20size-~3%20MB-5B4CF5" alt="App size about 3 MB">
  <img src="https://img.shields.io/badge/network-none-2EA44F" alt="No network access">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license">
</p>

<p>
  <a href="https://portfolio.neftalirj.com/projects/swisskit"><b>Project page and demo</b></a> ·
  <a href="#features">Features</a> ·
  <a href="#install">Install</a> ·
  <a href="#keyboard-shortcuts">Shortcuts</a> ·
  <a href="#privacy--security">Privacy</a> ·
  <a href="#development">Development</a>
</p>

<img src="docs/images/optimize.png" alt="SwissKit optimizing an image, with a before/after comparison slider" width="880">

</div>

## Why SwissKit?

Little image jobs usually mean a different website or app each time: one to shrink a photo, another to blur a face, another to turn a Markdown file into a PDF. Most of them want you to upload your files.

SwissKit puts those jobs in one native Mac app. It is built on Apple's own frameworks (Vision, Core Image, ImageIO, PDFKit, WebKit), so it is fast, it weighs about 3 MB, and **your files never leave your Mac**.

## Features

### Edit a single image

| Tool | What it does |
|---|---|
| **Optimize** | Squoosh-style compressor with a before/after slider. *Auto* tries AVIF, HEIC, JPEG and PNG and keeps the smallest file that still looks the same, measured with SSIM. You can also set a target file size, reduce PNG colors with the built-in quantizer, and apply the same settings to a batch. |
| **Beautify Screenshot** | Puts a screenshot on a gradient or solid backdrop with padding, rounded corners and a shadow. Comes with aspect ratio presets for social posts (1:1, 4:3, 16:9, 4:5, 9:16). |
| **Annotate** | Arrows, rectangles, ellipses, lines, pen, highlighter, pixelate, text and numbered steps, each on a single key. |
| **Redact** | Pixelate, blur or cover areas. Can find faces, personal data (emails, phone numbers, long numbers such as IBANs) or all text automatically with on-device OCR. |
| **Blur Faces** | Finds and blurs every face as soon as the image opens. |
| **Remove Background** | Cuts out the subject using the same on-device model as Photos' "Lift subject". Can crop to the subject or fill the background with a solid color. |
| **Color Picker** | Picks a color from anywhere on screen or from an image. Copies it as HEX, RGB, HSL, OKLCH, SwiftUI, NSColor, UIColor or Tailwind, shows the WCAG contrast rating, and pulls a palette from the image. |

### Batch processing

**Convert** · **Compress** · **Resize** · **Rotate & Flip** · **Strip Metadata**

Drop in files or whole folders and process them all at once. Rotating JPEG and HEIC files is lossless, and stripping metadata doesn't re-encode the image. You can remove everything or just the GPS location.

### Documents

**Markdown to PDF**: paste or type Markdown, or drop in `.md` files, and see a live preview. Supports GitHub-flavored Markdown (tables, task lists, strikethrough, autolinks), *Clean* and *GitHub* styles, and A4 or Letter paper. Drop several files to export them all at once.

<p align="center">
  <img src="docs/images/markdown.png" alt="Markdown to PDF editor with live preview" width="760">
</p>

### Built for speed

- **Quick launcher**: press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>Space</kbd> from any app (configurable) or <kbd>⌘</kbd><kbd>K</kbd> inside SwissKit to jump to a tool.
- **Favorites**: star the tools you use most with <kbd>⌘</kbd><kbd>D</kbd>. They come first everywhere and get <kbd>⌘</kbd><kbd>1</kbd>…<kbd>⌘</kbd><kbd>9</kbd>.
- **Menu bar icon**: every tool is a click away, even with the main window closed.
- **Hand-off between tools**: open an edited image in another tool, e.g. *Redact → Beautify → Optimize*.
- **Non-destructive**: originals are never modified, and results go to `~/Downloads/SwissKit/<date>/` (you can change this).
- **English and Spanish**: the app follows your macOS language.

<p align="center">
  <img src="docs/images/launcher.png" alt="Quick launcher listing favorite tools with keyboard shortcuts" width="520">
</p>

## Install

SwissKit is built from source. You only need Apple's **Command Line Tools**, not the full Xcode.

```sh
xcode-select --install                 # skip if the Command Line Tools are already installed
git clone https://github.com/NeftaliRJ/swisskit.git
cd swisskit
scripts/build-app.sh --open            # builds build/SwissKit.app and launches it
```

Then copy it to your Applications folder:

```sh
cp -R build/SwissKit.app /Applications/
```

> [!TIP]
> To keep the global launcher and menu bar icon always available, add SwissKit to **System Settings → General → Login Items**.

**Requirements:** macOS 14 Sonoma or later, Apple silicon or Intel. The build script targets your Mac's architecture; set `ARCH=x86_64` or `ARCH=arm64` to override it.

Apps you build yourself aren't quarantined, so macOS opens them without a Gatekeeper warning. SwissKit doesn't need any special permissions: the screen color picker uses the system color sampler, and files are read only when you open or drop them.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>Space</kbd> | Quick launcher, from any app |
| <kbd>⌘</kbd><kbd>K</kbd> | Quick launcher, inside SwissKit |
| <kbd>⌘</kbd><kbd>1</kbd> … <kbd>⌘</kbd><kbd>9</kbd> | Open a tool (favorites first) |
| <kbd>⌘</kbd><kbd>D</kbd> | Add or remove the current tool from favorites |
| <kbd>⌘</kbd><kbd>O</kbd> / <kbd>⌘</kbd><kbd>V</kbd> | Open a file / paste an image |
| <kbd>⌘</kbd><kbd>S</kbd> | Save the result to the output folder |
| <kbd>⇧</kbd><kbd>⌘</kbd><kbd>C</kbd> | Copy the result |
| <kbd>⌘</kbd><kbd>Z</kbd> | Undo |
| <kbd>⌘</kbd><kbd>↩</kbd> | Run a batch |
| <kbd>⇧</kbd><kbd>⌘</kbd><kbd>P</kbd> | Pick a color from the screen |
| <kbd>⌘</kbd><kbd>,</kbd> | Settings |

**Annotate:** <kbd>A</kbd> arrow · <kbd>R</kbd> rectangle · <kbd>O</kbd> ellipse · <kbd>L</kbd> line · <kbd>P</kbd> pen · <kbd>H</kbd> highlight · <kbd>B</kbd> pixelate · <kbd>T</kbd> text · <kbd>N</kbd> numbered step

## Privacy & security

SwissKit processes everything locally, and the code is written so that this stays true.

- **No network code.** There is no analytics, telemetry or update checking. The one exception is optional and off by default: *Load images from the internet* in Markdown to PDF.
- **Hardened runtime, no entitlements.** The app is signed with the hardened runtime, which blocks library injection (`DYLD_*`) and debugger attachment. It requests no extra capabilities.
- **Sandboxed Markdown rendering.** cmark runs in safe mode, which drops raw HTML and `javascript:` links. The preview's WebKit view runs without JavaScript, without persistent cookies or cache, with a `default-src 'none'` Content Security Policy, and with content rules that block every network request.
- **Image-bomb protection.** Images over 250 megapixels are rejected before any memory is allocated.
- **Your originals are safe.** Every result is written as a new file, and existing files are never overwritten.
- **One dependency.** [swift-cmark](https://github.com/swiftlang/swift-cmark) (Apple's cmark-gfm fork), pinned to exact version `0.9.0`. Everything else uses system frameworks.

## Development

```sh
scripts/build-app.sh --open                                   # release build of SwissKit.app
scripts/test.sh -c release                                    # run the test suite
SWISSKIT_BENCH_IMAGE=photo.png scripts/test.sh -c release --filter benchmark   # optimizer benchmark
SNAPSHOT_DIR=/tmp/shots scripts/test.sh -c release --filter snapshot          # render UI snapshots
```

<details>
<summary><b>Project layout</b></summary>

```
Sources/SwissKit/
├── App/          App entry, window, sidebar, quick launcher, menu bar, settings
├── Components/   Shared UI: drop zone, editor and batch scaffolds, compare view
├── Core/         Image I/O, optimizer, PNG encoder, color quantizer, Markdown renderer
└── Tools/        One file per tool
Localization/     en.lproj and es.lproj string tables
scripts/          Build, test and icon generation (the icon is drawn in code)
Tests/            Swift Testing suites
```

</details>

### Adding a tool

1. Add a case to `Tool` in `Sources/SwissKit/Core/Tool.swift` (title, SF Symbol, section, search keywords).
2. Create the view in `Sources/SwissKit/Tools/`, building on `EditorScaffold` (single image) or `BatchScaffold` (many files).
3. Register it in `ToolView` (`Sources/SwissKit/App/SwissKitApp.swift`).
4. Add the Spanish translations of any new strings to `Localization/es.lproj/Localizable.strings`.

New groups (video, audio…) go in `ToolCategory` and show up as a new sidebar tab.

### Translations

UI strings are written in English in the source code, and English is the development language. To add a language, create `Localization/<code>.lproj/Localizable.strings` using `es.lproj` as a template and add the code to `CFBundleLocalizations` in `scripts/build-app.sh`.

## Project page and related apps

See the [SwissKit project page](https://portfolio.neftalirj.com/projects/swisskit) for a video demo and an overview. Other open source Mac apps by the same author:

- [Nido](https://github.com/NeftaliRJ/Nido): run Windows 11 ARM64 in a native Mac window
- [Action123](https://github.com/NeftaliRJ/action123): screen recorder with automatic zooms and an MCP server
- [PaceBar](https://github.com/NeftaliRJ/PaceBar): AI coding usage in the Mac menu bar

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) © Neftali Ramos
