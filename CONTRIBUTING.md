# Contributing to SwissKit

Thanks for your interest! Bug reports, ideas and pull requests are all welcome.

## Ground rules

SwissKit has a few principles that every change should respect:

- **Local only.** Tools must not make network requests. If a feature truly needs one, it must be opt-in and off by default.
- **Native first.** Prefer Apple frameworks (Vision, Core Image, ImageIO, PDFKit…) over new dependencies. New third-party packages need a strong reason and must be pinned to an exact version.
- **Never touch originals.** Results are always written as new files.
- **Small and fast.** Keep the app lean, and avoid work on the main thread for anything that scales with image size.
- **Minimal UI.** Follow the existing patterns (`EditorScaffold`, `BatchScaffold`, inspector options) so every tool looks and behaves the same.

## Getting started

You need macOS 14+ and the Command Line Tools (`xcode-select --install`). Xcode is optional.

```sh
scripts/build-app.sh --open   # build and launch
scripts/test.sh -c release    # run the tests
```

## Pull requests

1. Open an issue first for larger changes, so we can agree on the approach.
2. Keep each PR focused on one thing.
3. Add or update tests in `Tests/SwissKitTests` when you change processing code.
4. Write UI strings in English and add their Spanish translation to `Localization/es.lproj/Localizable.strings`.
5. Make sure `scripts/test.sh -c release` passes.

## Reporting bugs

Please include your macOS version, the tool you were using, and, if you can, a sample file that reproduces the problem. Remove any personal data from the file first.
