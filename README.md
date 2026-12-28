# nervedeck-remote

[![CI](https://github.com/NerveDeck/nervedeck-remote/actions/workflows/ci.yml/badge.svg)](https://github.com/NerveDeck/nervedeck-remote/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/NerveDeck/nervedeck-remote?display_name=tag)](https://github.com/NerveDeck/nervedeck-remote/releases)
[![Downloads](https://img.shields.io/github/downloads/NerveDeck/nervedeck-remote/total)](https://github.com/NerveDeck/nervedeck-remote/releases)
[![License](https://img.shields.io/badge/license-AGPL--3.0-blue)](LICENSE)
[![Stars](https://img.shields.io/github/stars/NerveDeck/nervedeck-remote?style=flat)](https://github.com/NerveDeck/nervedeck-remote/stargazers)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-buy_me_a_coffee-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/codewrath)
[![GitHub Sponsors](https://img.shields.io/badge/GitHub_Sponsors-sponsor-EA4AAA?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/HarshalKudale)

The phone deck for NerveDeck, in Flutter. The computer decides and draws what is on every
key; the phone shows it and sends touches back.

- `lib/app` settings, connections, themes, discovery and Wake-on-LAN, the demo

It finds a computer on any network it shares with it: an mDNS browse for `_nervedeck._tcp`
(any network that carries multicast), a sweep of the Wi-Fi /24, the computer's saved addresses
(the pairing QR and each connect give all of them: LAN, Tailscale, ZeroTier, Hamachi, …), and
**Add by address**. A computer is known by its id, so one on two networks is one computer, and
connecting tries every saved address at once (the first in the computer's list wins when several
answer).
- `lib/ui` screens and widgets
- `rust/` the encrypted link (`nervedeck-link-client`) over flutter_rust_bridge

Build (Android):

    flutter build apk --release --target-platform android-arm64 --split-per-abi

After changing `rust/src/api`: `flutter_rust_bridge_codegen generate`.
The link crate (`nervedeck-link-client`) is a git dependency on
[nervedeck-link](https://github.com/NerveDeck/nervedeck-link). iOS is not set up yet.

Release builds are signed with the debug key (`android/app/build.gradle.kts`): fine to side-load. Pushing a
`vX.Y.Z` tag (the `pubspec.yaml` version) builds the APKs into a draft GitHub release
(`.github/workflows/release.yml`). Each release has a new debug key, so uninstall the old version first. A store
build is signed with its publisher's own key, which is never in this repository.

## License

GNU AGPL 3.0 or later, see [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md). Every build, including one from an
app store, offers its source: Settings → About → Source code points here. Contributions go under the
[CLA](https://github.com/NerveDeck/.github/blob/master/CLA.md). "NerveDeck" is a trademark, see
[TRADEMARKS](https://github.com/NerveDeck/.github/blob/master/TRADEMARKS.md): a fork published in a store needs
its own name and icon.
