<p align="center">
  <img src="icon.png" alt="RLMLauncher icon" width="180">
</p>

<p align="center">
  <sub><i><span style="color: grey;">Our “iconic” copper anvil icon, made by the absolute GOAT of pixel art and Python, Bluman</span></i></sub>
</p>

# RLMLauncher

**Rust Lightweight Minecraft Launcher** is an experimental Horizon launcher and client for iOS.

RLMLauncher brings together the Amethyst iOS launcher and Horizon PE, a Minecraft rewrite in Rust. This repository contains the iOS app and launcher integration; Horizon-RLM is maintained separately and provides the game runtime.

> **Work in progress:** RLMLauncher is still under active development. There is no public beta release yet, and features or compatibility may change. I honestly just made it public so I could get unlimited CI runners.

## Contents, currently

Right now we got:

- An iOS launcher built on Amethyst's application and interface foundations.
- Integration with Horizon-RLM, built as a native iOS library.
- Launcher profile and game-directory configuration.
- Touch-control layouts, plus input paths for keyboards, game controllers, and device motion.

Compatibility is still being tested against the current Horizon-RLM integration. Not everything is complete, but it’s playable

## How the projects fit together

| Project | What it does |
| --- | --- |
| **RLMLauncher** | The iOS application, launcher interface, and integration between the app and game runtime. |
| **Amethyst** | The original iOS launcher project whose application structure and interface RLMLauncher builds on. |
| **Horizon-RLM** | The separately maintained engine used by RLMLauncher for the game runtime. |
| **Horizon PE** | The upstream Minecraft client codebase that Horizon-RLM was originally based on. |

RLMLauncher and Horizon-RLM are separate repositories. Changes to one do not automatically update the other.

## Compatibility and current limitations

The current integration exposes one engine version; creation of additional Java version, loader, and modpack profiles is not exposed in the launcher UI.

Horizon mod support sucks, I know, I won’t fix it, it ain’t my issue to fix. However I am watching the upstream Horizon PE and Starling repos for any additional mod support. Features available in Amethyst or upstream Horizon PE are not automatically available in RLMLauncher.

Minecraft game and resource archives are not bundled in the application package. They are supplied by the user at runtime.

## Downloads

There are no published GitHub releases at this time. When a public beta is ready, its download and installation instructions will be published on the [Releases page](https://github.com/shipitandrei/RLMLauncher/releases).

The [development workflow](https://github.com/shipitandrei/RLMLauncher/actions/workflows/development.yml) can upload IPA build artifacts from CI runs. These are development builds for testing, not stable releases. Good chance they don’t work, but if you’re that desperate, try it anyway

## Building from source

The documented local build path uses macOS and the iOS SDK. The CI workflow currently builds on macOS 15.

### Requirements

- macOS with Xcode and the iOS SDK installed.
- Git.
- Homebrew.
- GNU Make, CMake, and `ldid`.

The Horizon-RLM build helper installs the required Rust toolchain and iOS target during the build.

### Clone the repositories

Clone RLMLauncher and its submodules:

```sh
git clone --recurse-submodules https://github.com/shipitandrei/RLMLauncher.git
cd RLMLauncher
```

The current development workflow uses the `integration/amethyst-hosted-ios` branch of Horizon-RLM. Clone it into the `HorizonPE-iOS` directory inside the RLMLauncher checkout:

```sh
git clone --branch integration/amethyst-hosted-ios \
  https://github.com/shipitandrei/Horizon-RLM.git HorizonPE-iOS
```

### Install build dependencies

```sh
brew install make cmake ldid
```

### Build the iOS package

```sh
gmake -j"$(sysctl -n hw.ncpu)" dsym package \
  PLATFORM=2 \
  HORIZON_DIR="$PWD/HorizonPE-iOS"
```

`PLATFORM=2` selects the iOS target. The generated IPA and debug symbols are placed in the `artifacts/` directory.

## Reporting a problem

Use the repository's [bug report template](https://github.com/shipitandrei/RLMLauncher/issues/new?template=bug_report.yml) for bugs, or the [feature request template](https://github.com/shipitandrei/RLMLauncher/issues/new?template=feature_request.yml) for suggestions.

A useful bug report includes:

- The device model and iOS version.
- The RLMLauncher version or build you tested.
- Steps to reproduce the problem and what you expected to happen.
- The `latestlog.txt` file from **Files → RLMLauncher**, when the issue involves a runtime or launch failure.

Please remove personal information from logs before attaching them.

## Credits and licences

RLMLauncher builds on work from other open-source projects. Thanks to the people who maintain them.

- [Amethyst](https://github.com/AngelAuraMC/Amethyst-iOS) provides the original iOS launcher foundations and interface.
- [Horizon PE](https://github.com/shopifygav222/horizon-pocket-edition-ios) is the upstream Minecraft client project on which Horizon-RLM was originally based.
- [BlumanGoesRouge786](https://github.com/BlumanGoesRouge786), our icon designer and the guy that can’t live down the fact he misspelled his GitHub username (twice)

The RLMLauncher code in this repository is licensed under **GPL-3.0-only (GNU General Public License, version 3)**. See [LICENSE](LICENSE). Horizon-RLM has its own MIT license. Third-party components keep their own licences and notices; check the relevant files in their respective repositories before redistributing them.

App icon by @BlumanGoesRouge786, licensed under CC-BY-4.0.
Converted to an Apple .icon bundle from icon.png (scaled and framed).

Minecraft is a trademark of its respective owner. RLMLauncher is an independent project and is not affiliated with or endorsed by Mojang or Microsoft. Mojang don’t sue me please
