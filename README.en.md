<img src="docs/images/logo.png" width="96" alt="PAVL">

# PAVL · Play All Videos in Lan

English | [简体中文](README.md)

Watch your own video library around the house: a server runs on one Windows machine and shares your
video folders; clients on the same network connect and play. The server never decodes or transcodes
anything — it just serves files over HTTP Range — and all decoding happens on the client. That is why
MKV, HEVC, AV1, ASS subtitles and PGS image subtitles all play as they are.

![Connect to a server](docs/images/client-connect.png)

## What it solves

The usual setup at home is "one machine stores the videos, other devices watch them". Every common
option has its own friction: DLNA stalls when you seek because something has to transcode, SMB support
is uneven on mobile, and cloud-drive style players ignore embedded subtitles.

PAVL splits the problem in two:

* **The server only serves bytes** — it indexes the folders, answers HTTP Range requests, and stores
  playback progress. It never touches the video content, so it fits in a single small executable and
  stays cheap while idle.
* **The client only decodes** — it bundles libmpv, so MKV, HEVC, AV1, rich ASS subtitles and PGS image
  subtitles play directly. The server does no remuxing of any kind.

With that split, the only remaining bottleneck is the network itself: on a gigabit LAN seeking responds
in milliseconds and the server's CPU stays nearly idle.

What it does not do: no transcoding, no download cache, no internet exposure. Scraping is optional and
off by default; when enabled, the server is the one that fetches posters and synopses — see the Scraping
section.
Which formats play is a property of the client, not of the server.

## Features

| | |
|-|-|
| **Discovery** | UDP broadcast discovery on the LAN; remembers the last address and connects directly first; manual IP entry as a fallback |
| **Pairing** | One-time 6-digit PIN, exchanged for a 32-byte token; later connections are automatic. The server's tray menu lists paired devices (name, platform, last activity) and can revoke one or all of them, effective immediately |
| **Home** | Opens on one flat list of the folders and videos shared by every source, with no grouping and no source headers. The order is: folders then videos from online servers (servers by last opened), then stream connections by last opened (no online state shown), then each offline server's last cached listing, dimmed and marked with its source and “Offline”, where tapping an entry tries to reconnect |
| **Browsing** | Drill down folder by folder with item counts and file sizes; breadcrumbs jump back to any level; folders with no media are hidden |
| **Sorting** | Sorted on the server: folders first, numbers by value (`Episode 2` before `Episode 10`), letters case-insensitive, Chinese characters by pinyin. Size and modified time are also available |
| **Library** | Grouped by folder: a folder row shows up to two levels of directory names plus its episode count, and expands in place; a folder holding one video shows that video directly. Ordered by name, searchable by keyword, paged as you scroll, with recently played on top (items watched to 90% are left out) |
| **Scraping** | Optional. When on, the server looks titles up on Douban, IMDb and Bilibili for a poster, year, rating and synopsis, and the library's folder rows show the poster; a show is fetched once and its episodes share the result |
| **Playback** | Play-pause, ±10 s, scrubbing, 0.5x–2.0x speed, volume, fullscreen; previous / next buttons when the folder holds several videos, and the next one starts automatically when a video ends (the last one returns to the list); the display is kept awake while playing and released on pause or exit |
| **HDR** | On Windows: HDR10, HLG and Dolby Vision (Profile 5 and 8.1 verified); when Windows HDR is enabled for the display, the picture goes straight to an HDR10 native D3D11 swapchain (bypassing Flutter's 8-bit texture), otherwise it is tone-mapped to SDR with bt.2390, perceptual gamut mapping and BT.709 / sRGB / 203 nit. SDR sources are left as they were. The bundled macOS core is older and only recognizes HDR10 / HLG; see Known limitations |
| **Network streams / local files** | Add a stream URL or a local file / folder path (e.g. `D:\Videos\sample.mp4`; a folder plays its videos in filename order) under Settings → Sources and it is listed on Home; the link buttons on Browse and Library still paste a one-off address or local path to play directly (HTTP(S) HLS / DASH / FLV / MP4 / MKV / WebM, plus RTMP(S) and RTSP(S)). It bypasses the PAVL server, needs no pairing and is not written to library progress; HTTPS verifies against the bundled CA roots. Verified on both Windows and macOS |
| **Track selection** | Audio and subtitle tracks listed separately; the choice is remembered per file and restored on reopen. When a track id changes (another episode, a remux, a re-encode) it falls back to the same language or title |
| **Subtitles** | Embedded tracks plus sidecar files in the same folder, matched by base name and episode number first and by similarity as a fallback; ASS styling renders as authored |
| **Progress** | Two modes: this device only, or synced across devices so you can continue on another machine; the list shows progress and percentage |
| **Resume** | Reopening a file offers the previous position: start over or continue; from 90% on a file counts as watched, so no prompt and no entry in recently played |
| **Settings** | A dedicated page with three sections down the left: playback, sources, about. The rail moves to the top when the window narrows; servers and stream connections are added and removed directly in Sources, and the scraping switches sit in the lower half of Playback |
| **Portable** | Both the server and the Windows client keep data, logs and temporary files in a `PAVL-data/` folder next to the executable, so copying the folder is enough. If the server ends up in a read-only location it falls back to `%APPDATA%\PAVL` |
| **Tray** | The server lives in the notification area; right-click to add or change shared folders, stop sharing one of them, read the address and PIN, toggle auto-start at Windows login (written to the current user's registry Run key, no admin rights; removing it on disable, path refreshed on next start after moving the exe), or change the HTTP port (default 8765, 1–65535; the new port is test-bound first and the switch updates the UDP discovery beacon and config, keeping the old port if binding fails). Folder changes take effect immediately without a restart; a port change rebinds the listener right away |
| **Updates** | The client version row in Settings → About and the version entry in the server tray menu can both be clicked to check the latest GitHub release; the download is applied in place and a restart picks it up, keeping pairing, progress and the library index |
| **Diagnostics** | Playback failures report a reason and the log location; sensitive fields such as tokens are redacted |

## Screens

| Library | Series and files |
|-|-|
| ![Browse](docs/images/client-browse.png) | ![Series](docs/images/client-episodes.png) |

| Playing | Resume prompt |
|-|-|
| ![Player](docs/images/client-player.png) | ![Resume](docs/images/client-resume.png) |

## Quick start

**Server** (Windows, the machine holding the files)

1. Run `server/pavl.exe`. It moves to the notification area (under the `^` in the taskbar).
2. On first run it asks for a folder to share; you can also pass one:
   `pavl.exe --root "D:\Videos"`.
3. If Windows shows a firewall prompt, allow access.
4. Right-click the tray icon to see the server address and the current PIN, to review paired devices and revoke one (with a confirmation dialog) or all of them, to toggle auto-start at Windows login (stored in the current user's registry Run key, no admin rights; removed on disable and re-pointed to the current exe on the next start if the folder moved), and to change the HTTP port via 「修改端口…」 (default 8765; `pavl.exe --port <port>` works too). Clients discover the new port automatically; devices that added this server manually need their port updated.

**Client** (the machine watching)

1. Run `client/pavl_client.exe`.
2. Servers on the LAN appear in the list automatically; otherwise enter the address and port.
3. The first connection asks for the 6-digit PIN shown in the server's tray menu. After pairing it is
   not requested again.

Keyboard controls while playing: `Space` play/pause, `←` `→` seek back/forward 10 seconds,
`↑` `↓` volume ±5, `F` fullscreen, `Esc` leaves fullscreen; previous / next video in the same
folder is `PageUp` / `PageDown` on Windows and Linux, and `Fn+↑` / `Fn+↓` on Mac keyboards without
dedicated Page keys (full-size keyboards accept `PageUp` / `PageDown` as well). The toolbar button
tooltips show the keys for the current platform.

Volume is remembered per device (stored as `volume`, 0-100, in `PAVL-data/client.json`): a newly opened video, the previous / next buttons, auto-play of the next episode and a client restart all keep the last level instead of returning to 100.

Volume balance is on by default (local setting `audioBalance`, which can be turned off under
Settings → Playback): a compressor and limiter bring sudden loud effects and music down and lift
quiet passages, so that switching films or scenes no longer jumps in level. It only narrows the
dynamic range — it is not an exact per-title LUFS normalisation and it does not change the volume
readout you set. Disable it to hear the original dynamics; the change applies the next time a video is opened.

**Client** (macOS)

1. Drag `PAVL.app` into the Applications folder and open it.
2. The first launch asks whether PAVL may find and connect to devices on your local network.
   **This must be allowed.** Otherwise discovery finds nothing and streaming is blocked. If it was
   denied, re-enable it under System Settings → Privacy & Security → Local Network.
3. After that it behaves exactly like the Windows client.
4. The red close button only hides the window into the Dock; the app keeps running. Quit with `⌘Q`,
   and click the Dock icon to bring the window back.

## How it works

The server depends only on the Dart standard library (`dart:io` / `dart:convert` / `dart:async` /
`dart:math`), plus `lpinyin` for collation, and compiles to a single executable of about 7.5 MB. It
does three things:

* scans the configured media roots and builds a browsable tree plus a library index (results are
  cached and invalidated when the disk changes);
* serves files over HTTP Range, handling first-segment, last-segment, out-of-range, cross-tail and
  no-Range requests correctly;
* stores playback progress and metadata write-backs (duration and codec are probed by the client and
  reported back; the server never parses video).

The client is a Flutter application whose playback core is media_kit wrapping libmpv. Because decoding
is local, whether H.265 or AV1 plays depends on the client's hardware decoding support rather than on
the server; conversely, the server has no notion of "supported formats".

HDR sources have two output paths. On Windows Flutter's video texture is 8-bit SDR and cannot carry
PQ/HLG signals, so once mpv identifies HDR content the client moves the picture from the texture to
libmpv's own gpu-next/D3D11 swapchain in a native host window behind the Flutter window, and lets
`target-colorspace-hint` make the target colorspace follow the display: when Windows HDR is enabled
for that display the swapchain is R10G10B10A2 + HDR10 (PQ / BT.2020) and no longer passes through
Flutter's 8-bit compositor; when HDR is off or the switch fails, mpv outputs SDR and the client keeps
the `bt.2390` tone mapping, `perceptual` gamut mapping and BT.709 / sRGB / 203 nit target white. On
this path the player page makes its background transparent, drops the Flutter video texture and keeps
only the Flutter-drawn title and controls, so mouse input, seeking and shortcuts are unchanged; leaving
the page, switching videos or hitting an error restores the texture path. SDR sources never take this
path. macOS and environments without native output keep the texture + HDR→SDR tone mapping (`bt.2390`,
target BT.709 / sRGB / 203 nit; the old core does not support `perceptual`). The implementation lives in
`client/lib/player/hdr_pipeline.dart`, `hdr_native_surface.dart` and `PlaybackController`.

Internet streams play directly on the client: the URL is validated against an allowlist
(HTTP(S), RTMP(S) and RTSP(S) only; the scheme must be written out) and handed to libmpv, never
through the server, and PAVL's auth headers are not sent to third-party hosts. Progress, metadata
and track preferences are not recorded. Only protocols required for playback are allowed, so a
remote playlist cannot steer the player into local protocols. HTTPS roots come from the bundled
Mozilla CA bundle (curl.se `cacert.pem`), extracted to app data on first use and passed to mpv's
`tls-ca-file`. Live streams with unknown duration count as started once buffering or position
advances, or video parameters appear, instead of waiting for a duration. Verified on both
Windows and macOS; on macOS HTTPS uses the system trust store and the bundled CA is available
as well.

Web video pages (Bilibili video/live, Huya, Douyin, etc.) can be resolved through the optional
yt-dlp integration: enable it under Settings → Sources → Web video parsing, and PAVL can download
yt-dlp automatically (about 20–30 MB from GitHub Releases or a mirror, verified by SHA-256) or you
can point PAVL at a manually downloaded binary. The resolved URL and headers are handed to libmpv;
separate video/audio formats (DASH) load an external audio track. yt-dlp is a third-party tool
(Unlicense) and does not break DRM: membership/DRM content, login-gated content (may work after
configuring cookies) and unsupported sites produce a clear error. Without yt-dlp enabled, web page
URLs are still tried as direct links.
Login cookies can be imported or pasted on the same settings page (Netscape cookies.txt, stored in
the client data directory, local only, never uploaded to the server or logged); resolution passes
`--cookies` to yt-dlp and writes updated cookies back. You can also choose a browser login state:
each resolution uses `--cookies-from-browser` to read that browser's current cookies without
storing a copy, falling back to cookies.txt with a reason if that fails. Resolution requires
network access; offline web pages cannot be resolved.

Saved connections also accept local paths: Windows drive paths (`D:\Videos\sample.mp4`), UNC
paths, POSIX absolute paths, `~/...` and `file://` URIs. The path is handed to libmpv to read
directly, without the server. A folder plays its videos sorted by filename (previous / next and
auto-advance within that folder work as usual); subdirectories are not scanned recursively.

A few deliberate trade-offs:

* **No SMB.** HTTP from the server is enough; the client does not mount a network drive, and FFmpeg's
  SMB backend never enters the dependency tree.
* **No transcoding.** Transcoding is the one part of this design that would burn CPU and make the
  interface slow. Leaving it out is what allows the server to be this small.
* **The PIN is unrelated to system accounts.** A home setup does not need an account system; a one-time
  PIN exchanged for a token is sufficient. Paired devices can be reviewed and revoked (one or all) from
  the server's tray menu; a revoked device has to pair again with the PIN.
* **The server does not parse video.** Duration and codec information is written back by a client when
  it opens a file, so files that were never played show their size only.

### Scraping

Scraping runs on the server: every outbound request comes from there, and the client never talks to an
external site directly. It is off by default; turn it on under Settings → Playback → Library.

Three sources, each independently selectable:

| Source | Search | Details | Notes |
|-|-|-|-|
| Douban | `m.douban.com/rexxar/api/v2/search/subjects` | `m.douban.com/rexxar/api/v2` | The most complete Chinese metadata, poster and synopsis included; the web pages sit behind a verification wall, only the API works. `subject_suggest` and `search_suggest` serve as fallbacks |
| IMDb | `v2.sg.media-imdb.com/suggestion/x` | `v3-cinemeta.strem.io` | English titles, rating and synopsis; imdb.com itself returns nothing to scripted requests |
| Bilibili | `api.bilibili.com/x/web-interface/search/all/v2` | same endpoint, looked up by id | Best for Chinese productions and anything uploaded there; entries are videos rather than films |

1905.com was in the original plan but answers 403 to every non-browser request, so it was dropped.

**Matching.** The file name goes through `parseFileName`, which strips release-group, resolution and codec
noise, and the result is used as the query. Candidates are scored on title similarity — an exact title
scores 100, with bonuses for a matching year and kind. Only “strong” matches (above 100) are taken by
automatic matching. Several candidates with the same score but different years (Murder on the Orient
Express has 1974, 2010, 2015 and 2017 versions) are demoted to weak matches and left for the user:
picking the wrong version automatically is worse than picking none. Different seasons of the same show
do not count as ambiguous.

**Where it is stored.** Records go into `scrape.json` on the server and posters into `posters/` beside it;
the client only reads and displays them. A show is scraped once and shared with every episode under that
folder, so marking episodes does not trigger another round. The client's “Show scraped info” switch is a
display-only toggle: turning it off hides posters and ratings on that device while the server records
stay untouched.

**Rate limits.** One request per 2000 ms for Douban, 400 ms for Bilibili and 250 ms for IMDb, serialised
per source within a run. Automatic matching happens in the background and does not block browsing.

Douban throttles by IP: a burst of requests gets blocked, and while blocked the search endpoints return
nothing or 403 even though the details endpoint keeps working. Douban search therefore tries three
endpoints in order (the rexxar search above first, then `subject_suggest` and `search_suggest`) and takes
the first non-empty answer. Only when all three come back empty is the first error reported, so the UI can
say which source failed and why instead of pretending nothing was found.

### Updates

The client version row in Settings → About and the version entry in the server tray menu can be
clicked, which fetches the latest release from GitHub and compares it with the running version. A
newer release can be downloaded and applied in place; after a restart it is the running version,
with pairing, playback progress and the library index left where they were.

Packages are chosen per platform: `PAVL_windows_client_portable_<version>.zip` for the Windows
client, `PAVL_windows_server_portable_<version>.zip` for the Windows server and
`PAVL_macos_client_<version>.zip` for macOS. Downloads use concurrent Range chunks, retry the chunks
that fail, and resume from what already reached disk when the connection drops entirely.

The replacement step has to be done by the copy of the program that is **currently running**. The
freshly downloaded executable may not understand `--apply-update` (everything up to 0.2.2 does not),
so starting it just boots an ordinary server that cannot bind the port and exits without copying a
single file. The program therefore copies itself into the data directory as a stand-in, which waits
for the old process to exit and only then lays down the files and starts the new build. On macOS
Flutter does not pass command-line arguments to `main`, so the same path is taken through an
environment variable instead.

Windows refuses to overwrite a running executable, so the old one is renamed to `.old` before the
new one is written and the leftovers are cleaned on the next start; macOS swaps the whole `.app`,
moving the previous one aside as `<App>.app.old`.

Which `.app` to swap is derived from the location of the running executable, never by looking for the
first `.app` in the installation directory — on macOS that directory is usually `/Applications`, where
other people's apps live, and picking the wrong one renames and overwrites a neighbour. An integration
test guards this: `client/integration_test/macos_update_test.dart` drops a decoy `.app` that sorts
first into the installation directory and requires it to survive the whole update. The test really
downloads, really replaces and really exits, so it is skipped by default and turned on with
`--dart-define=PAVL_TEST_UPDATE=1` (arguments are documented at the top of the file).

### Where the data lives

Both sides ask whether the program folder is writable, not whether an installer was used — the server
has only ever been a single executable, so "installed" just means it was put somewhere read-only such
as `Program Files`.

| Form | Criterion | Server data | Client data |
| --- | --- | --- | --- |
| Portable | program folder writable | `<program folder>/PAVL-data/` | `<program folder>/PAVL-data/` |
| Installed | program folder read-only | `%APPDATA%\PAVL` (macOS and Linux fall back to `~/Library/Application Support/PAVL` and `$XDG_CONFIG_HOME/pavl`) | same |

The first time the server starts in portable form it copies `config.json`, `devices.json`,
`progress.json`, `prefs.json` and `meta.json` from `%APPDATA%\PAVL`. Only files that do not exist at
the destination are copied, and the originals are left in place.

A process started by the interpreter (`dart run bin/pavl.dart`) is always treated as installed,
otherwise the configuration would land inside the Dart SDK's `bin/` directory. Set the `PAVL_DATA_DIR`
environment variable to point the data elsewhere for a single run.

### Where track choices are stored

Because a portable bundle is often handed to someone else, the track choice is kept on the client in
`client.json` when the server is portable — storing it on the server would mean choosing subtitles on
the next person's behalf. When the server is installed, the choice goes into `prefs.json` on the server
and is keyed by device id, so several machines can share one server and still keep their own choices.
It is not synced across devices; that is a separate feature.

```json
{
  "<relative path>": {
    "devices": {
      "<device id>": {
        "audio": "2", "audioLang": "zho", "audioTitle": "Mandarin",
        "subtitle": "1", "subtitlePath": null,
        "updatedAt": 1794217636835
      }
    }
  }
}
```

Which of the two applies is decided by the `storage` field of `/api/v1/info` (`portable` or
`installed`). An older server that lacks the field is treated as portable, which matches its previous
behaviour. Settings → Playback holds the “remember track choices” switch; the “Where the config lives”
line under it states which side keeps them, as “Follows this client's folder” for a portable server or
“Follows the <server name> folder” for an installed one.

## Layout

```
PAVL/
├─ server/                     Server (Dart console application)
│  ├─ bin/pavl.dart            Command-line entry point
│  └─ lib/
│     ├─ config.dart           Config storage, media roots
│     ├─ media.dart            Extension kinds, filename parsing
│     ├─ sort_key.dart         The single collation rule (pinyin, numbers, case)
│     ├─ library.dart          Directory tree, library index, cache, progress, metadata, prefs
│     ├─ library_groups.dart   Folder grouping and paging units for the library
│     ├─ scrape/               Scraping: source adapters, matching, record and poster storage, background jobs
│     ├─ auth.dart             PIN pairing, tokens, device management
│     ├─ autostart.dart        Windows auto-start at login (current user Run key)
│     ├─ discovery.dart        UDP broadcast discovery
│     ├─ streaming.dart        HTTP Range file serving
│     ├─ subtitle_match.dart   Sidecar subtitle matching
│     ├─ update.dart           Release check, download, extraction and in-place replacement
│     ├─ native_dialogs.dart   Native folder picker and message boxes
│     ├─ tray.dart             Tray icon and menu
│     ├─ tray_icon.dart        Embedded tray icon asset
│     └─ pavl_server.dart      Routing and authentication
├─ client/                     Flutter client (Windows / macOS)
│  ├─ lib/api/                 HTTP client and LAN discovery
│  ├─ lib/core/                Update checking, download and in-place replacement
│  ├─ lib/store/               Local settings and data directory
│  ├─ lib/player/              Playback controller wrapper
│  ├─ lib/ui/                  Home, browse, player, settings (including sources), pairing
│  ├─ lib/util/                Logging, natural ordering, platform differences
│  ├─ assets/LICENSE.txt       Full license text, bundled so Settings → About → License can show it
│  ├─ assets/fonts/            UI font and its license
│  ├─ windows/                 Windows platform project
│  └─ macos/                   macOS platform project
├─ scripts/                    Branding, build, packaging and UI verification scripts
└─ docs/images/                Documentation screenshots
```

## Building

**Server**

```
cd server
dart pub get
dart compile exe bin/pavl.dart -o ../build/pavl.exe
cd .. && python scripts/embed_icon.py     # attach the application icon
```

`dart compile exe` has no icon option, so the exe it produces carries no icon resources and Explorer
and the taskbar fall back to the generic blank program icon. The tray icon is unaffected, since that
one is drawn at runtime. `embed_icon.py` writes `client/windows/runner/resources/app_icon.ico` into
the exe as `RT_ICON` and `RT_GROUP_ICON` through pywin32 and leaves every existing resource alone. An
exe that already has an icon is skipped, so the script is safe to run repeatedly.
`scripts/package.py --server` calls it automatically before packaging, so packaging scripts do not
need the extra step.

**Client** (Windows)

```
python scripts/setup_media_kit_deps.py    # pre-fetch libmpv and ANGLE
cd client
flutter pub get
flutter build windows --release --dart-define=PAVL_VERSION=0.2.8
```

`setup_media_kit_deps.py` downloads the libmpv and ANGLE prebuilt packages PAVL uses into the
expected location, so that the CMake build does not have to fetch them itself. Behind a proxy or on a
slow connection this step is what prevents the build from failing with an integrity error. libmpv is
the zhongfly LGPL build pinned in `client/third_party/media_kit_libs_windows_video` (with
`acompressor` / `alimiter` filters), not the older archive from the upstream media_kit package; do not
overwrite that directory with the stock dependency.

The version lives in `pubspec.yaml`, but Flutter does not compile it into the binary, so the "about"
section of the settings page gets it through `--dart-define=PAVL_VERSION=x.y.z` at build time. Omitting
the flag does not break the build; the page just falls back to the default value in
`client/lib/util/build_info.dart`.

**Client** (macOS, run on the Mac)

```
cd client
flutter pub get
flutter build macos --release --dart-define=PAVL_VERSION=0.2.8
```

On macOS the libmpv frameworks are fetched from kuraku-libmpv during `pod install` by the modified
`client/third_party/media_kit_libs_macos_video` (also with the compressor and limiter filters), so no
extra script is needed. If GitHub is slow, pre-place the archive under that package's
`macos/.cache/xcframeworks/` directory; the file name is in its `macos/Makefile`. Recent Xcode
releases only accept deployment targets of 12.0 or later (27.2
supports 12.0 through 27.2.x) while the dependency podspecs still declare 10.9, so the `post_install`
hook in `macos/Podfile` raises every pod to 12.0. Do not remove it: without it each `pod install`
writes the old values back and the build fails.

**Packaging**

The server and the clients ship as separate packages.

```
python scripts/package.py --server --zip     # server
python scripts/package.py --portable --zip   # Windows client (portable)
python scripts/package.py --macos --zip      # macOS client
python scripts/package.py --all --zip        # everything buildable on this host
```

Package naming rule:

```
<app>_<platform>_<client|server>[_portable]_<version>
```

* The `portable` segment appears only for portable builds and is omitted for installers. Both the
  Windows server and the Windows client are portable here (unzip and run, delete the folder to
  uninstall), so both carry it; the macOS build is a `.app` you drag into Applications, so it does not.
* Platform is one of `windows`, `macos`, `linux`.

The three packages currently produced:

| Package | Contents |
| --- | --- |
| `PAVL_windows_server_portable_<version>` | `pavl.exe`, a short readme and `LICENSE.txt` |
| `PAVL_windows_client_portable_<version>` | `pavl_client.exe`, runtime DLLs, `data/`, notes and `LICENSE.txt` |
| `PAVL_macos_client_<version>` | `PAVL.app`, installation notes and `LICENSE.txt` |

All three packages carry a copy of `LICENSE.txt`: lpinyin (BSD 2-Clause), the Dart runtime and Flutter
(BSD-3-Clause) and MiSans (Apache 2.0) all require the copyright notice to travel with any
redistribution, and what users receive is the extracted folder, so keeping the file only in the source
repository is not enough.

The `.app` archive has to be produced by `ditto` on macOS; a plain zip loses the symlinks and
executable bits and will not launch after extraction.

## Conventions

* Scripts are Python and UTF-8; build, packaging and UI screenshot helpers all live in `scripts/`.
* Do not batch-edit Dart sources with regular expressions; use exact literal replacements.
* Generated files stay out of the repository: `build/`, `client/build/`, `dist/`, `.dart_tool/`,
  temporary directories.
* Documentation and screenshots never contain a real environment: addresses use examples such as
  `192.168.1.10`, devices are named by platform only, and local paths, accounts and ports appear only
  where the build truly requires them.

## Platform status

| Platform | Status |
|-|-|
| Windows server | ✅ Complete |
| Windows client | ✅ Complete |
| macOS client | ✅ Complete |
| Linux server | Builds; tray and native dialogs missing |
| Android / iOS / Android TV | Not started |
| Apple TV | Out of scope |

The protocol and routes do not depend on Windows; porting the server mainly means replacing the tray
icon and the native dialogs.

## Known limitations

* The server ships for Windows only; on other platforms it builds and runs but has no tray menu.
* The firewall port must be allowed manually; there is no self-check yet.
* The macOS client needs the Local Network permission on first launch. After a denial the system stops
  asking; if a manual broadcast then finds no server, the client falls back to probing the servers it
  has already paired with, and only then points the user to
  System Settings → Privacy & Security → Local Network.
* Douban throttles by IP, so a large library may leave some entries unmatched in a single pass; run it again later.
* Automatic updates arrived in 0.2.4; 0.2.3 and earlier have no entry point, so upgrading once by hand is required.
* The 0.2.5-and-later client accepts the library response of servers 0.2.2 and earlier: those servers do not group
  videos into folders, so the library lists every video as a flat row; folder grouping, in-place expansion
  and episode counts require a server at 0.2.3 or later.
* Updating restarts the server, which drops any client that is currently playing. There is no "later" scheduling
  and no delta update — every update downloads the full package.
* The macOS client still bundles an older libmpv core (mpv 0.36, legacy gpu renderer) without
  gpu-next / libplacebo. HDR10 / HLG are recognized and get the `bt.2390` tone mapping and target
  colorspace that core supports, but perceptual gamut mapping is not supported (the core logs
  `Gamut mapping mode unsupported by vo_gpu, falling back.`). Dolby Vision Profile 5 is decoded as
  bt.709 and shows wrong colors, while Profile 8.1 is handled as HDR10 (the RPU is ignored). HDR is
  fully verified on Windows; network streams and HDR10 / HLG recognition have been verified on
  macOS, and Dolby Vision needs a newer core.
* Web video page URLs among network streams rely on the optional yt-dlp integration (enable it
  in settings and download or point to a binary): it does not break DRM, so paid/DRM content on
  iQiyi/Tencent/Youku etc. generally will not play; sites yt-dlp does not support (e.g. Douyin
  live, Kuaishou) produce a clear error; login-gated content needs cookies.txt or a browser login
  state (membership/DRM content still cannot be resolved). With yt-dlp disabled, web pages are
  still tried as direct links. Both resolution and online playback need network access.
* Windows HDR passthrough requires HDR to be enabled for that display in Windows
  (Settings → System → Display → Use HDR) and the player window to sit on the HDR display. With
  HDR off it falls back to SDR tone mapping without error. On this path the picture comes from a
  native D3D11 swapchain and Flutter only draws the control overlay over a transparent background.

## License

The code is original work released under the **MIT + NO CLAUDE License (MITNC-1.0)**; see [LICENSE](LICENSE). The SPDX identifier is `LicenseRef-MITNC-1.0`. The terms build on MIT and exclude Anthropic, PBC, its affiliates, personnel acting on its behalf and automated systems operated for its benefit (including Claude and Claude Code) from every license and text-and-data-mining right; everyone else may use, modify, redistribute and sell the work freely. As stated upstream, this is a source-available license, not an OSI-approved open-source license, and GitHub reports it as `Other`.

The same text is bundled inside the client as `client/assets/LICENSE.txt`, which is what
Settings → About → License reads and displays, so it does not depend on `LICENSE.txt` still
sitting next to the installed program. `scripts/package.py` verifies the two copies are
byte-identical before packaging.

Third-party components bundled with the client:

* **libmpv** (mpv itself under LGPL-2.1-or-later. The Windows build is zhongfly's LGPL build with FFmpeg
  statically linked under LGPLv3, so that combined library is distributed under LGPL-3.0-or-later. The
  macOS build uses kuraku-libmpv's rebuilt Avfilter; its mpv and FFmpeg components are under
  LGPL-2.1-or-later). The shipped builds have their GPL components disabled
  and link libmpv dynamically. Versions, sources and upstream links are listed in the third-party section
  of [LICENSE](LICENSE), together with the full GPL-3.0 / LGPL-3.0 / LGPL-2.1 texts.
* **UI font MiSans**, distributed under the Apache License 2.0. The full variable font `MiSansVF.ttf` is
  bundled without subsetting or modification; the license requires keeping the license and notice files
  with any redistribution, and both are in the repository:
  * `client/assets/fonts/MiSans-LICENSE.txt` — the full Apache License 2.0 text
  * `client/assets/fonts/NOTICE.txt` — font origin, usage and no-modification statement
* **lpinyin** (BSD 2-Clause), used by the server to convert Chinese characters to pinyin for sorting. The
  dictionary is compiled into `pavl.exe` and no external file is loaded at runtime, but redistributing the
  binary still requires including its copyright notice; the full text is in [LICENSE](LICENSE).
* **Dart runtime** (BSD-3-Clause), embedded in the output of `dart compile exe`.
