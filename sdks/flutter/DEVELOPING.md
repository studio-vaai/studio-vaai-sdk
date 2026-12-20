# Developing studio_vaai

How to build, test and release the Flutter package from the SDK repository. This file is not
part of the published package; the [README](README.md) is for apps that use it.

## Build and test

In a checkout of the SDK repository, the build hook builds the core from source instead of
downloading it (`../core-rs`, with the Rust toolchain that `core-rs/rust-toolchain.toml` pins), for Android
with the NDK's clang that Flutter passes to the hook. `cargo_profile: debug` builds faster while
developing; `prebuilt: true` downloads instead, as from pub.dev.

The generated bindings are not committed. Generate them, then test:

```sh
(cd ../core-rs && just dart)   # into lib/src/generated
flutter pub get
tool/check.sh                  # the analyzer and the format check, as CI runs them
flutter test                   # the real core against ScriptedApi: journey, widgets, goldens
(cd example && flutter test)   # the example's try-on and headless session
```

`test/widgets_test.dart` taps through every screen state, `test/parity_test.dart` the web
try-on's flow and state behaviours (fit score opt-in, fit gate, tried marks, relaunch); `test/goldens_test.dart` compares every
state in English/light and German/dark, and the main screens in the other two, with
`test/goldens/` (regenerate with
`flutter test --update-goldens test/goldens_test.dart`; the goldens are rendered on macOS).
`test/live_test.dart` runs the widgets against a real API when given a client key and a photo
(see its header). The example's `integration_test/try_on_test.dart` runs the whole try-on on a
device.

`just dart` builds the pinned generator first (see `../core-rs/patches/uniffi-dart`). After a
change to the core's dependencies, `tool/notices.py` rewrites [NOTICES](NOTICES) (`just ci` in
`../core-rs` checks it).

## Releases

The SDK repository's `Flutter` workflow (`.github/workflows/flutter.yml`) builds the package on
every change and, for a tag `studio_vaai-v<version>`, releases it:

1. `tool/build_core.sh` builds the core for each target: Android on Linux with the NDK, Apple on
   macOS with Xcode.
2. `just dart` generates the bindings; `tool/prebuilt_manifest.dart` writes
   `lib/src/native/prebuilt.json` (file names, sizes and SHA-256 of exactly these libraries, and
   the tag's download URL). pub.dev accepts no file under `hook/` but its entry points
   (`build.dart`, `link.dart`), so the hook's own code and the manifest live in
   `lib/src/native/`, which no public library imports.
3. `flutter pub publish --dry-run` validates the package, and `--to-archive` packs it (the
   workflow checks that `hook/` in the archive holds only those entry points). The packed
   package runs its tests on macOS with no core sources, so its hook downloads the library, from
   the workflow's files.
4. On the tag only: a GitHub release with the libraries, the manifest, their SBOMs and the
   package archive, with build provenance attestations; then the archive is published to pub.dev.

Bump `version` in `pubspec.yaml` and add its `CHANGELOG.md` entry first.

pub.dev publishes from GitHub Actions only for a package that exists, so the first version goes
up by hand, from the tag's release: unpack its `studio_vaai-<version>.tar.gz` into an empty
folder and, in that folder (pub needs a `pubspec.yaml` where it runs),
`flutter pub publish --from-archive=path/to/studio_vaai-<version>.tar.gz` (the archive the
workflow tested; `--from-archive` publishes it unchanged). Then, in the
package's admin page on pub.dev, move it to the `studio-vaai.com` verified publisher and enable
automated publishing from this repository with the tag pattern `studio_vaai-v{{version}}` and the
environment `pub.dev`; set the repository variable `PUB_DEV_AUTOMATED_PUBLISHING` to `true`, and
later tags publish themselves.

## Analytics

The visits are the SDK core's, as on the web: the `analytics` crate (`sdks/core-rs/analytics`)
decides them and has their tests; this package passes the experience's facts and the shop's
events, and sends the requests the core returns.
