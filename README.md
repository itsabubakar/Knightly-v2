# Lichess Mobile

Second iteration of the [Lichess mobile app](https://lichess.org/mobile).

## How to contribute

Contributions to this project are welcome!

If you want to contribute, please read the [contributing guide](./CONTRIBUTING.md).

If you are new to this project, you can [read the documentation](./docs) to get
started. The [AGENTS.md](./AGENTS.md) is also a good resource to understand the
codebase.

## Setup

tl;dr: Install Flutter, clone the repo, run in order:
- `flutter pub get`
- `dart run build_runner watch`
- `flutter analyze --watch`

and you're ready to code!

See [the dev environment docs](./docs/setting_dev_env.md) for detailed instructions.

## Running the app

To run the app, you can use the following command:

```bash
# if not already done, run the code generation
dart run build_runner build

# run the app on all available devices
flutter run -d all
```

### Previewing the platform designs

To check the iOS and Android designs on any device, run the app in device preview:

```bash
flutter run -t lib/device_preview_main.dart
```

See [Device preview](./docs/setting_dev_env.md#device-preview) for how to use it and its
limitations.

## Running tests

To run the tests, you can use the following command:

```bash
# if not already done, run the code generation
dart run build_runner build

flutter test
```

## Internationalisation

Do not edit the files in `translation/` folder (except `translation/source/mobile.xml`), nor the `app_en.arb` file: these files are generated.
For more information, see [Internationalisation](./docs/internationalisation.md).

## Knightly's version

Knightly has its own version, from 1.0.0 (2026-11-23), shown on the Profile tab under the Knightly
line. Bump it in `pubspec.yaml` with each build installed, by how big the change is:

- **Patch** (1.0.0 → 1.0.1): fixes and small changes.
- **Minor** (1.0.1 → 1.1.0): a new feature or a batch of them.
- **Major** (1.1.0 → 2.0.0): a big change of the app.

The number after `+` is the Android version code: `MMmmpp`, e.g. 1.2.3 is `+010203`. It must only
go up, or Android refuses to install over the app.

Releasing, with `release.ps1` (needs `shorebird` and `gh`, signed in):

- `.\release.ps1 patch`: a Shorebird patch (Dart code only) for the version in `pubspec.yaml`, on
  the stable track. Phones get it in the background, on their next restart.
- `.\release.ps1 major -Notes "What's new"`: bump the version first. A Shorebird release (APK,
  arm64), then a GitHub release in `itsabubakar/knightly-releases` tagged `v<version>` with the
  APK: installed apps offer to update to it. `-Device <adb id>` also installs it with adb.
  `-NoPublish` keeps it off GitHub (the APK is kept in `%LOCALAPPDATA%\Knightly\releases`).
- `.\release.ps1 publish -Notes "What's new"`: publishes the release built with `-NoPublish`,
  without rebuilding it. Patches made in between apply to it too.

## Releasing

Only for members of lichess team.

1. Bump the pubspec.yaml version number. This can be in a PR making a change or a separate PR. Use semantic versioning to determine which part to increment. The version number after the + should also be incremented. For example 0.3.3+000303 with a patch should become 0.3.4+000304.
2. Run workflow [Deploy to Play Store](https://github.com/lichess-org/mobile/actions/workflows/deploy_play_store.yml)
3. [Publish on F-Droid](./docs/publish_fdroid.md)
