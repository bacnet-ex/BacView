# BacView

BACnet explorer built in Elixir with Phoenix LiveView and [bacstack](https://github.com/bacnet-ex/bacstack).

Discover devices, browse Structured View hierarchies or create your own based upon object names,
read and write properties, subscribe to COV updates, and monitor alarms - all in real time from the browser.

This project has been built with Grok Build (formerly with the Composer 2.5 Fast model).

![Application Scan Page screenshot](docs/assets/application_scan_page.png)

## Features

- **Network discovery** - Who-Is / I-Am scan with live device list, filters, and optional limited instance / vendor ranges; optional one-shot scan when the stack becomes ready (`BACVIEW_SCAN_ON_START`)
- **BBMD / Foreign Device** - register with a remote BBMD so Who-Is is distributed via Distribute-Broadcast-To-Network; automatic re-registration
- **Stack settings** - transport (BACnet/IP or MS/TP), network interface / serial port, local device instance, APDU/timeout options; persisted to `runtime_settings.json` and restartable from the UI
- **Device load & scan** - full device object list scan with progress banner; scan recovery for validation failures (relaxed value/type skip modes)
- **Hierarchies** - Structured View tree with search and “reveal in flat list”; optional **name-based hierarchy** built from object-name separators when no Structured View exists
- **Object explorer** - property table with RPM (ReadPropertyMultiple) first, individual ReadProperty fallback, live load progress, status-flag icons, and COV badges
- **Explicit property read** - header modal for one-shot ReadProperty by device instance or transport address, with BACnet URI field fill and optional array index
- **Property writes** - Present_Value (with priority where applicable), generic property write, and weekly schedule editor
- **Bulk property writes** - write one scalar property to selected objects of a device, with per-object parsing and results
- **COV subscriptions** - per-property or bulk Present_Value subscribe, auto-renewal, active-subscription overview, notification log, and COV history charts (CSV/JSON export)
- **Alarms & events** - GetAlarmSummary polling, live Confirmed/UnconfirmedEventNotification handling, active-alarm popups, notification-class recipient enrollment, JSON/CSV event export
- **Trend logs** - chart viewer for log buffer data, time-range navigation, CSV/JSON export
- **File objects** - AtomicReadFile / AtomicWriteFile transfer UI
- **Property export** - CSV/JSON for selected properties and objects across loaded devices, using cached scanned data
- **EDE export** - generate BACnet Engineering Data Exchange files from one or several scanned devices (`bacnet_ede`)
- **Device services** - time synchronization, DeviceCommunicationControl, and ReinitializeDevice
- **i18n** - German (default) and English via Gettext; locale switcher persisted in `localStorage` (desktop: OS locale on first launch)
- **Keyboard shortcuts** - press `?` for help (`/`, `r`, `1`–`4`, `0` / Escape on device pages)

## Requirements

- Elixir ~> 1.18
- Erlang/OTP 27+
- Node.js (asset bundling in dev)
- UDP port **47808** available for BACnet/IP (others choosable)

## Quick start (development)

```bash
mix setup
mix phx.server
```

I recommend running `mix deps.update --all` before to get the newest versions and latest bacstack patches/improvements.

Open [http://localhost:4000](http://localhost:4000), click **Scan network**, then select a device.

To discover devices on a **remote BACnet/IP network**, register BacView as a Foreign Device with your BBMD (dashboard sidebar). Who-Is scans are then distributed through the BBMD.

To **specify an NPCI source for a unicast scan**, enter the receiving device's transport address as the scan target and the remote station's network and MAC address in **Device NPCI source**, for example `77/42`. The same field is available when reading a property by address. See [address formats](docs/property_operations.md#one-shot-readproperty).

**Stack settings** (transport, network interface, device instance, COV options, BBMD) are configured in the dashboard sidebar and persisted to `priv/runtime_settings.json`.

For the read/write and export behavior, see [docs/property_operations.md](docs/property_operations.md).

## Desktop app -experimental- (optional)

BacView can also run as a native desktop app via [ElixirKit](https://hex.pm/packages/elixirkit) and [Tauri](https://v2.tauri.app/).

Desktop mode is selected at **compile time** with `BACVIEW_DESKTOP=1`. Run `mix clean` when switching between web and desktop builds.
The environment variable ensures that we only pull desktop dependencies when we need them and otherwise keep it clean.

**Requirements:** A Rust toolchain (`rustc` / `cargo`) and Tauri system packages.

For recent Debian-based installations:
```bash
sudo apt update
sudo apt install libwebkit2gtk-4.1-dev \
  build-essential \
  curl \
  wget \
  file \
  libxdo-dev \
  libssl-dev \
  libayatana-appindicator3-dev \
  librsvg2-dev \
  inotify-tools
```

Starting the desktop application:

```bash
BACVIEW_DESKTOP=1 mix desktop.setup
BACVIEW_DESKTOP=1 mix desktop.server
```

or

```bash
./scripts/desktop_dev.sh
```

Windows also has a batch with ending `.bat`.

Package a distributable installer (`.{AppImage,deb,rpm}` on Linux, `.exe` on Windows):

```bash
BACVIEW_DESKTOP=1 mix desktop.installer
```

or

```bash
./scripts/desktop_release.sh
```

Windows also has a batch with ending `.bat`.

### Automated desktop builds

GitHub Actions uses the shared `Desktop Build` workflow to package Linux amd64/arm64
and Windows amd64 installers:

- **Latest Release** runs on pushes to `master` or manually on `master`. After all
  platforms succeed, it creates or updates the rolling `latest` prerelease, moves the
  tag to the built commit, and replaces its assets. Builds use the checked-in
  `mix.lock`. Superseded runs skip publishing if `master` has advanced during the build.
- **Nightly Deploy/Build** is triggered externally via `workflow_dispatch` and
  resolves fresh Mix dependencies before building. It publishes the `nightly`
  prerelease, including available installers when only some platforms succeed.
- **Desktop Release Build** runs manually or on `v*` tags and uploads installers
  as workflow artifacts using the checked-in `mix.lock`.

Rolling release installer filenames include the channel after the version, e.g.
`bacview_0.1.0-latest_amd64.deb` and `bacview_0.1.0-nightly_amd64.deb`.
This filename suffix applies to all installer formats; package versions are unchanged.

Release publishing uses the workflow's `GITHUB_TOKEN` with `contents: write`;
no additional release secret is required.

Desktop notes:

- Settings persist under `~/.config/bacview/runtime_settings.json`
- OS locale is detected on launch and applied; DE/EN can still be switched in the app
- MS/TP will be included if the dependency `circuits_uart` is present or non-Windows OS - typically it will be omitted on Windows (due to NIF)

Verify desktop dependencies: `BACVIEW_DESKTOP=1 mix bacview.desktop.check`

## Android app -experimental-

Android uses the same Tauri shell and boots the BEAM **as a process** using a
cross-compiled Android OTP ERTS (`erts-{abi}.zip` under
`priv/runtimes/android/otp{N}/`). The Mix release is bundled as Tauri resources,
extracted into app data on first launch, merged with the Android ERTS, then
started via `bin/bacview start` (through `/system/bin/sh`; helpers live in
jniLibs for W^X).

**Requirements**

- Android Studio SDK + NDK, `ANDROID_HOME` (or `ANDROID_SDK_ROOT`) set
- Rust Android targets, e.g.  
  `rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android`
- `cargo tauri android init` once (generates `src-tauri/gen/android`) if not present
- Host Elixir/OTP major matching the ERTS tree (e.g. OTP **27.x** with `otp27/` zips)
- Compile with `BACVIEW_DESKTOP=1` (same as desktop)

**Dev / package**

```bash
BACVIEW_DESKTOP=1 mix mobile.android.dev    # emulator or device
BACVIEW_DESKTOP=1 mix mobile.android.build  # APK/AAB
```

or

```bash
./scripts/mobile_android_dev.sh
./scripts/mobile_android_build.sh
```

**Android OTP ERTS (host major)**

The Mix release host and the packaged Android ERTS must share the same OTP
**major** (`27`, `28`, or `29`). Exact patch equality is not required;
on device the runtime rewrites `start_erl.data` and `ERTS_BIN` to
the Android `erts-*` tree.
Cross-compile Android trees for the major you develop on:

```bash
# Detect host major automatically via wrappers, or pass major explicitly:
./scripts/build_android_otp.sh 27 x86_64       # emulator first
./scripts/build_android_otp27.sh               # all ABIs for OTP 27
./scripts/build_android_otp28.sh x86_64
./scripts/build_android_otp29.sh
```

Output: `priv/runtimes/android/otp{N}/erts-{abi}.zip`. Requires Android NDK
(`ANDROID_HOME`), host OTP of major **N** on `PATH` (bootstrap), and several
minutes per ABI (OpenSSL + OTP).

`mix mobile.prepare_release` **fails** if those zips are missing or the zip’s
OTP major does not match the host major - run the matching build script first.

**CI**

See [docs/android_ci.md](docs/android_ci.md) for GitLab jobs (static checks,
Android Rust targets, prepare/APK on Android-related path changes; emulator
smoke on tags with those changes, or explicit force/schedule settings).

**Release signing**

Release APKs must be signed (unsigned installs fail with `INSTALL_PARSE_FAILED_NO_CERTIFICATES`).

1. Create a keystore + `keystore.properties` (gitignored):

   ```bash
   ./scripts/android_create_keystore.sh
   ```

   Or copy `src-tauri/gen/android/keystore.properties.example` to
   `src-tauri/gen/android/keystore.properties` and point `storeFile` at your `.jks`.

2. Rebuild: `BACVIEW_DESKTOP=1 mix mobile.android.build`

3. Install the signed APK (name no longer ends in `-unsigned`):

   ```bash
   adb install -r src-tauri/gen/android/app/build/outputs/apk/universal/release/app-universal-release.apk
   ```

CI / non-interactive: set `BACVIEW_ANDROID_STORE_FILE`, `BACVIEW_ANDROID_STORE_PASSWORD`,
`BACVIEW_ANDROID_KEY_ALIAS`, and `BACVIEW_ANDROID_KEY_PASSWORD` instead of a properties file.

Without a keystore, the Gradle release build **falls back to the Android debug key** so local
sideloading still works; do not use that for Play Store uploads.

**Notes**

- Process-based BEAM: Android `beam.smp` / helpers from `erts-{abi}.zip` (not liberlang)
- Host OTP major must match `priv/runtimes/android/otp{N}/` (see build scripts above)
- Mix release keeps portable app beams; host `erts-*/bin` and host OTP system apps are stripped and replaced on device from the ERTS zip
- First launch copies the release from APK assets into app data (marker file skips re-extract until app version changes)
- Host-built NIFs (e.g. MS/TP `circuits_uart`) will not load on Android until rebuilt for the ABI
- Grant network permissions in the generated Android manifest for BACnet UDP and local HTTP

## Configuration

| Variable | Default | Description |
|----------|---------|-------------|
| `PHX_SERVER` | - | Set `true` to start HTTP in releases |
| `PHX_HOST` | `localhost` | Production URL host. The HTTP listener still binds to `127.0.0.1` |
| `PORT` | `4000` | HTTP port |
| `SECRET_KEY_BASE` | - | Required in production (see `mix phx.gen.secret`) |
| `BACVIEW_BACSTACK_DEBUG` | - | Enable verbose bacstack debug logs (`1` / `true`) |
| `BACVIEW_ENABLE_MSTP` | - | Enable MS/TP transport regardless of platform (`1` / `true`) |
| `BACVIEW_DESKTOP` | - | Set to `1` at compile time to build the desktop app (see above) |
| `BACVIEW_DESKTOP_LOCALE` | - | The locale to use on startup (automatically set by the desktop app) |
| `BACVIEW_LOG_PATH` | `~/.config/bacview/bacview.log` on desktop, `tmp/bacview.log` otherwise | Location of the Logger logfile |
| `BACVIEW_PROPERTY_READ_CONCURRENCY` | `8` | Max parallel individual `ReadProperty` requests when loading object properties / scan fallback - lower (e.g. `1`) if old devices are overwhelmed |
| `BACVIEW_READ_CONCUR_ENABLE_SHARED_RED` | - | Cap property-read concurrency to 1 when multiple devices share a transport address (e.g. router) (`1` / `true`) |
| `BACVIEW_SETTINGS_PATH` | `priv/runtime_settings.json` in web mode | Settings path override when `:runtime_settings_path` is unset; desktop/mobile configure that application key and take precedence |
| `BACVIEW_TIMEZONE` | `Europe/Zurich` | IANA timezone for BACnet wall-clock timestamps, bacstack, and UI display |
| `BACVIEW_SCAN_ON_START` | - | After the stack starts successfully, send one Who-Is once `Stack.status/0` reports ready (`1` / `true` / `yes`). Skipped if the stack is not ready within 60 seconds. A later restart from the UI does not scan again |
| `BACVIEW_SCAN_TIMEOUT_MS` | `5000` | Who-Is response window in milliseconds (minimum 500) |
| `BACVIEW_SCAN_DEVICE_ID_START` | - | Optional Who-Is device instance low limit (0–4194303) |
| `BACVIEW_SCAN_DEVICE_ID_END` | - | Optional Who-Is device instance high limit (0–4194303) |
| `BACVIEW_SCAN_VENDOR_ID` | - | Optional I-Am vendor ID filter (0–65535) |
| `BACVIEW_SCAN_NPCI_SOURCE` | - | Optional remote station as `network/address` (for example `77/42` or `77/00:2A`). Requires `BACVIEW_SCAN_TARGET` |
| `BACVIEW_SCAN_TARGET` | - | Optional unicast Who-Is target (IP, `IP:port`, octet range, MS/TP MAC, or SC VMAC). Empty broadcasts on the local network or through the configured BBMD. Required with `BACVIEW_SCAN_NPCI_SOURCE` |

## Production release

```bash
export SECRET_KEY_BASE="$(mix phx.gen.secret)"
MIX_ENV=prod mix assets.deploy
MIX_ENV=prod mix release
```

Start the release:

```bash
PHX_SERVER=true PORT=4000 ./_build/prod/rel/bacview/bin/server
```

Or use the release binary directly:

```bash
PHX_SERVER=true ./_build/prod/rel/bacview/bin/bacview start
```

Keep the same `SECRET_KEY_BASE` available at runtime. The release startup script
loads `$RELEASE_ROOT/.env` only when `SECRET_KEY_BASE` is unset (see
`rel/env.sh.eex`); development commands do not load `.env` automatically.
The production HTTP listener binds to `127.0.0.1`; `PHX_HOST` changes the URL host,
not the bind address (see `config/runtime.exs`).

## Architecture

### Supervision tree

```
BacView.Application                          # strategy: :one_for_one
├── BacViewWeb.Telemetry
├── BacView.PubSub
├── BacView.Settings                         # runtime_settings.json
├── BacView.LogStore                         # in-app log ring buffer (+ optional file)
│
│  # when config :bacview, start_bacnet: true (default; tests set false):
├── BacView.BACnet.Cache                     # named ETS tables
├── BacView.BACnet.Stack                     # supervisor (see below)
├── BacView.BACnet.ForeignRegistration       # BBMD foreign device re-registration
├── BacView.BACnet.Discovery                 # Who-Is / I-Am
├── BacView.BACnet.SubscriptionManager       # COV subscribe / renew / notification log
├── BacView.BACnet.NotificationClassRecipient
├── BacView.BACnet.AlarmEvent                # GetAlarmSummary + event notifications
├── BacView.BACnet.NetworkNumber             # What-Is / Network-Number-Is (NPDU)
│
│  # always started (also when start_bacnet: false):
├── BacView.BACnet.DeviceRegistry            # Registry :unique → DeviceSession
├── BacView.BACnet.DeviceSessionSupervisor   # DynamicSupervisor → DeviceSession
│
├── BacViewWeb.Endpoint
└── # desktop only (BACVIEW_DESKTOP=1 compile):
    ├── ElixirKit.PubSub
    └── Task (broadcasts ready:http://… to the desktop shell)
```

**`BacView.BACnet.Stack`** (child supervisor):

```
Stack
├── Stack.Boot                               # GenServer: start/restart/monitor runtime
└── Stack.Runtime                            # started later via Boot.start_runtime/0
    ├── Transport.*                          # IPv4, MS/TP, or SC (named TransportLayer)
    ├── Segmentator                          # bacstack segmentation
    ├── SegmentsStore
    └── Client                               # bacstack client (named ClientStack)
```

Notes:

- **BACnet domain processes** (Cache through NetworkNumber) start only when
  `config :bacview, start_bacnet: true`. Tests set `start_bacnet: false` to avoid UDP.
- **DeviceRegistry + DeviceSessionSupervisor** always start so session APIs stay available
  even with BACnet offline.
- The stack **Runtime** (transport + client) is **not** started inside `init/1`. After the
  root supervisor is up, `Application` calls `Stack.Boot.start_runtime/0`. Invalid settings
  leave the app running with BACnet offline; settings can be fixed and the stack restarted
  from the UI (`Stack.restart/0`).
- `Stack.Runtime` uses `:one_for_all` and is registered as a **temporary** child of `Stack`
  so a crash does not loop forever; Boot monitors it and exposes `status/last_error`.
- After the root supervisor starts, `LogStore.attach/0` installs a `:logger` handler for the in-app viewer.
- When `BACVIEW_SCAN_ON_START` is set, `StartupScan` sends one Who-Is after
  `Stack.Boot.start_runtime/0` returns `:ok` and the stack reports ready. It does
  not run when startup fails, and it does not run again on a settings restart.

### Layers

| Layer | Modules | Role |
|-------|---------|------|
| Settings / platform | `Settings`, `LogStore`, `Platform`, `Timezone` | Persisted stack config, log buffer, desktop vs web |
| Stack / transport | `Stack`, `Stack.Boot` / `Runtime`, `Transport.*`, `Client`, `TransportResolver` | bacstack client, IPv4/MS/TP/SC, APDU segmentation |
| BBMD / foreign device | `ForeignRegistration` | Register with remote BBMD; TTL re-registration |
| Network layer | `NetworkNumber` | Local network number, What-Is-Network-Number / Network-Number-Is |
| Discovery | `Discovery`, `IAmCollector` | Who-Is / I-Am, device list + share ETS |
| Per-device session | `DeviceSession`, `DeviceSessionSupervisor`, `DeviceRegistry` | Load/scan device, object cache, property read/write, scan recovery |
| Property IO | `PropertyLoad`, `Protocol.PropertyReader` / `PropertyWriter`, `ObjectScanRead`, `SinglePropertyRead`, `BulkPropertyWrite` | RPM first, individual fallback, one-shot reads, single/bulk writes |
| Validation recovery | `ValidationSkipStore` | Persist skip modes after scan recovery |
| Subscriptions / COV | `SubscriptionManager`, `Subscription` | COV subscribe, auto-renew, notification log |
| Alarms / events | `AlarmEvent`, `ActiveAlarms`, `NotificationClassRecipient` | Poll + live events, active lists, NC recipient enrollment |
| Hierarchy | `HierarchyBuilder`, `NameHierarchyBuilder`, `NameHierarchyCache`, `HierarchySplit` | Structured View + name-split trees |
| Device services / files | `DeviceServices`, `FileTransfer`, `EdeExport` | Time sync, DCC, reinit, AtomicRead/WriteFile, EDE |
| Property export | `PropertyExport` | Selected cached object properties as CSV/JSON |
| Protocol helpers | `Protocol.*` (formatters, charts, trend log, schedules, …) | Display, export, chart payloads |
| Web | `BacViewWeb.*Live`, components, hooks, helpers | LiveViews, tables, popups, charts; primary LiveViews under `lib/bac_view_web/live/` |

Primary UI routes:

| Path | LiveView |
|------|----------|
| `/` | `DashboardLive` |
| `/devices/:device_id` | `DeviceLive` |
| `/devices/:device_id/objects/:type/:instance` | `ObjectLive` |

Domain logic lives under `lib/bac_view/bacnet/`; UI under `lib/bac_view_web/`. Runtime BACnet state uses **ETS** (`BacView.BACnet.Cache` and a few owner-created tables) and JSON settings (`BacView.Settings`) - no Ecto for domain data.

### Device load vs object property load

**Full device scan** (`DeviceSession` load/reload): device object → object list → per-object scan → hierarchy. Progress on PubSub `"device:#{id}:load_progress"`.

**Single-object properties** (`DeviceSession.read_properties` → `PropertyLoad` → `PropertyReader`):

1. Prefer RPM (`read_object` / ReadPropertyMultiple with `read_level: :all`).
2. On segmentation/buffer-style failures → individual concurrent `ReadProperty` (default concurrency **8**, `BACVIEW_PROPERTY_READ_CONCURRENCY`).
3. Validation skip mode (from scan recovery) is applied via bacstack `object_opts` on the normal path - it does not force the scan path alone.
4. On certain hard failures → `ObjectScanRead` fallback (same individual-read style as step 2).

Individual property progress is broadcast on `"device:#{id}:properties_progress"` and shown in the object detail UI.

#### Heavy properties (RPM vs fallback)

Some properties are treated as **heavy**: large or expensive lists that can stall the UI for a long time if each element (or the whole list) is fetched with individual `ReadProperty` calls. The behaviour depends on the load path:

| Path | Heavy properties |
|------|------------------|
| **RPM success** (`read_object` / `:all`) | **Included** in the object property table. Values were already returned in the RPM response, so they are kept for display and debugging (e.g. `object_list`, bindings, COV subscription lists). |
| **Any individual / fallback path** | **Not read at all** - removed from the candidate list *before* `ReadProperty` is issued. They do not appear in the UI and are not requested from the device. |

This applies to:

- Object property view when RPM fails and BacView falls back to per-property reads
- Schema / `property_list` fallback when the device has no usable property list
- `ObjectScanRead` / scan-style map loads used during device scan and hard-error recovery

Examples of heavy identifiers (see `PropertyReader.heavy_properties_for/1` for the full list):

- **Device objects:** `object_list`, `structured_object_list`, `device_address_binding`, `active_cov_subscriptions`, slave/manual slave bindings, time-sync / restart notification recipient lists, `configuration_files`, and `property_list` itself
- **Trend Log / Trend Log Multiple:** `log_buffer` (and `property_list`)
- **All other object types:** `property_list` only (used only to discover which properties exist; not shown as a row)

**Practical effect:** if a device supports RPM well, open the Device object (or any object loaded via RPM) and heavy lists show up like any other property. If the device forces the individual path, those rows are simply missing - BacView is not hiding a value it already has; it never asked for them, so discovery and object loads stay usable on limited devices.

### ETS tables

Owned by `BacView.BACnet.Cache` at startup:

`:bacview_devices`, `:bacview_device_share`, `:bacview_objects`, `:bacview_properties`,
`:bacview_subscriptions`, `:bacview_hierarchy`, `:bacview_name_hierarchy`, `:bacview_events`,
`:bacview_validation_skip_modes`

Created by other processes (still cleared with device data via `Cache.clear_all_device_data/0`):

| Table | Owner |
|-------|--------|
| `:bacview_cov_notification_log` / `:bacview_cov_notification_seq` | `SubscriptionManager` |
| `:bacview_notification_log` / `:bacview_notification_seq` | `AlarmEvent` |
| `:bacview_nc_recipients` | `NotificationClassRecipient` |

Web code must not open subscription ETS directly - use `SubscriptionManager` APIs.
For a full clear, use `Discovery.clear_devices/0`: it stops device sessions before
clearing tables and broadcasts the changes, preventing in-flight loads from
repopulating cleared caches.

### Transports

| Module | Status |
|--------|--------|
| `BacView.BACnet.Transport.IPv4` | Production-ready (BACnet/IP UDP) |
| `BacView.BACnet.Transport.MSTP` | Available when `circuits_uart` / MS/TP stack is present; experimental |
| `BacView.BACnet.Transport.BACnetSC` | Experimental BACnet/SC node using an existing hub |

Transport selection and network interface are configured in the dashboard sidebar (persisted settings).

#### Connect to a BACnet/SC hub

1. Obtain the hub's `wss://` URL, the node's operational certificate and matching
   unencrypted private key, and one or two site issuer certificates. Supply each as
   a separate PEM file.
2. Select **BACnet/SC** in the dashboard's Stack Settings. Import the PEM files,
   enter the primary hub and optional failover hub, then save and confirm the
   stack restart. The status shows the active hub once the BACnet/SC handshake
   completes.
3. Leave the scan target empty to broadcast through the hub, or enter a VMAC
   such as `02:00:00:00:00:42`. The ReadProperty dialog also accepts VMACs.

To rotate credentials, import the complete replacement set and restart the BACnet
stack. BacView keeps its node UUID and VMAC across imports and restarts. The
credential bundle lives under `bacview/secure-connect` in the running user's OS
configuration directory, separate from the runtime settings and release. Use the
local dashboard or an HTTPS connection on a trusted deployment when uploading
the private key. BacView's dashboard has no application login.

The session uses mutual TLS 1.3 and verifies the hub's operational certificate
against the imported site issuers. Enable **Verify the hub hostname against the
certificate** when the site's hub certificates support hostname verification.
This integration uses bacstack's default revocation settings. BacView does not
manage certificate revocation lists or issue certificates. See the
[bacstack BACnet/SC guide](https://bacnet-ex.github.io/bacstack/bacnet_sc.html)
for the trust model.


## Tests

```bash
mix precommit
```

BACnet is disabled in test (`config/test.exs`: `start_bacnet: false`) to avoid UDP port conflicts.
Settings use a temporary file per test run. Tests sharing named BACnet ETS tables
use `BacView.Test.BacnetEtsLock` and the suite-lifetime `BacnetEtsOwner`.

`mix precommit` runs in the test environment: unlock unused dependencies, compile
with warnings as errors, check formatting, strict Credo, Dialyzer, and ExUnit,
then `cargo fmt --check`, `cargo clippy --all-targets`, and `cargo test --all-targets`
in `src-tauri`. It requires Rust/Cargo and the platform's Tauri system dependencies
listed in the desktop section, including for a web checkout. Android target and
emulator checks are separate; see [docs/android_ci.md](docs/android_ci.md).

## License

See project license.
