# TrueNAS Remote — iOS App

## Architecture
- **Pattern**: MVVM — `@Observable` ViewModels, SwiftUI Views, async/await Networking
- **Transport**: JSON-RPC 2.0 over WebSocket at `ws(s)://<host>/api/current` — **no REST**
- **Auth**: `SignIn` runs on every new WebSocket connection: `auth.login_with_api_key`, or `auth.login_ex` with a password, 2FA code and single-use reconnect tokens. Keys and passwords are stored in the iOS Keychain, tokens only in memory. A refused sign-in is not retried until the credentials change or `verifyConnection` runs
- **NetworkManager**: Swift `actor` (`TrueNASNetworkManager`) + per-domain extension files; single persistent WebSocket connection reused across all calls
- **Navigation**: iOS 26 adaptive `TabView` over `AppSection` (sidebar on iPad, tab bar plus Browse on iPhone); all `NavigationStack` wrappers live in `MainTabView` only
- **Charts**: Swift Charts (`import Charts`) for all time-series graphs
- **Design target**: Native Apple look — SF Symbols, Materials, insetGrouped Lists,
  `.inline` NavBar titles, `ContentUnavailableView`, swipe actions, context menus
- **Build**: Xcode 26.5 or later, Swift 6 language mode, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`
- **Mac**: built through Mac Catalyst, so UIKit is available everywhere; there is no native macOS build
- **Widgets**: `TrueNAS Widgets` shows the `ServerSnapshot` that the app saves in the app group. It never contacts the server. `BackgroundCheck` refreshes it while the app is closed and posts new alerts
- **Forms**: put `.task` on the first `Section`. A `Form` creates later sections only when they are scrolled to, so their tasks start late
- **Lists**: use `ItemList` (flat, with search and sort) or `ListState` (sectioned); both tell loading, failed and empty apart from the view model's `LoadFailures`
- **CI**: `.github/workflows/ci.yml` builds and tests every pull request
- **Demo mode**: launch with `-demoMode YES` (Debug builds); `-demoScenario empty|error|offline|untrusted|readonly|old`

---

### Layout and units
- Use `InlineLabel` for small icon-and-text inside a list row; `Label` there leaves a wide gap and shortens the divider.
- Use `WrappingRow` rather than `HStack` for badges and figures under a row's title, so large text moves them to a new line instead of splitting them.
- Add `.tightTop()` to a list or form whose first section has no header.
- `reporting.get_data` units: interface kilobits/s, disk KiB/s, memory (available, not used) and ARC bytes. Show network speeds with `NetworkInterface.rate`, which takes bytes/s.

### Errors and confirmations
- `.confirmation($pending)` runs its action after the sheet has closed; iOS drops an alert raised while a sheet is closing.
- Every page that starts an action needs `.errorAlert(Bindable(vm).errorMessage)`, including pushed ones. Only the page on screen shows it.
- `errorMessage` is for actions. Loading problems go in `failures`, and a refresh must not clear `errorMessage`.

## JSON-RPC 2.0 Method Map

All calls go to `ws(s)://<host>/api/current` as `{"jsonrpc":"2.0","id":"<uuid>","method":"...","params":[...]}`.
Params are a JSON array — `[]` when a method takes no arguments.

| Domain | Method | Params | Notes |
|--------|--------|--------|-------|
| Auth | `auth.login_with_api_key` | `[apiKey]` | Called once per connection; result `true` = success |
| System | `system.info` | `[]` | version, hostname, uptime_seconds, physmem, loadavg |
| System | `alert.list` | `[]` | active alerts |
| System | `alert.dismiss` | `[uuid]` | dismiss one alert |
| System | `boot.environment.query` | `[]` | boot environments; `id` is the display name (version string) |
| System | `boot.environment.activate` | `[id]` | activate a boot environment |
| System | `user.query` | `[]` | user list |
| System | `group.query` | `[]` | group list |
| System | `certificate.query` | `[]` | certificates |
| System | `audit.query` | `[{"query-options":{"limit":N,"order_by":["-message_timestamp"]}}]` | audit log entries |
| Storage | `pool.query` | `[]` | pools with topology + scan info |
| Storage | `pool.scrub` | `[id, {"action":"START"}]` | start a scrub |
| Storage | `disk.query` | `[]` | all disks |
| Storage | `smart.test.manual_test` | `[{"disks":[name],"type":"SHORT"}]` | run S.M.A.R.T. test |
| Dataset | `pool.dataset.query` | `[[["pool","=","name"]]]` | datasets; omit filter for all |
| Dataset | `pool.snapshot.query` | see 27.0 notes | snapshots for a dataset, newest first |
| Dataset | `pool.snapshot.create` | `[{"dataset":"...","name":"...","recursive":false}]` | create snapshot |
| Dataset | `pool.snapshot.delete` | `[id]` | delete snapshot |
| Dataset | `pool.snapshot.rollback` | `[id, {"recursive": destroysNewer}]` | fails if newer snapshots exist and `recursive` is false |
| Dataset | `pool.snapshot.clone` | `[{"snapshot":"ds@name","dataset_dst":"..."}]` | new dataset from a snapshot |
| Dataset | `pool.snapshot.rename` | `[id, {"new_name":"ds@new","force":true}]` | needs the full name and `force` |
| Dataset | `pool.snapshot.hold` / `release` | `[id]` | stop or allow deletion |
| Dataset | `pool.dataset.create` / `update` / `delete` | see `DatasetDraft` | not jobs |
| Dataset | `pool.dataset.attachments` | `[id]` | shares and tasks that depend on it |
| Dataset | `pool.dataset.get_quota` / `set_quota` | see `+Dataset` | user and group quotas |
| Network | `interface.query` | `[]` | interfaces; IPs are in `state.aliases` |
| Network | `network.configuration.config` | `[]` | hostname, gateways, DNS (was `network.configuration`) |
| Network | `staticroute.query` | `[]` | static routes |
| Shares | `sharing.smb.query` | `[]` | SMB shares; `guestok` under `options.guestok` in 25.x |
| Shares | `sharing.smb.update` | `[id, {"enabled":bool}]` | enable/disable SMB share |
| Shares | `sharing.smb.create/update` | `[{…}]` / `[id, {…}]` | `options` is replaced as a whole and depends on `purpose`; `SMBShare.changes` handles it |
| Shares | `sharing.smb.getacl/setacl` | `[{share_name, share_acl}]` | `CUSTOM` is reported but refused |
| Shares | `smb.status` | `["ALL"]` | sessions with their `share_connections` |
| Shares | `sharing.nfs.query` | `[]` | NFS exports |
| Shares | `iscsi.target.query` | `[]` | iSCSI targets |
| Shares | `iscsi.targetextent.query` | `[]` | which target offers which extent, by `lunid` |
| Shares | `nvmet.subsys/namespace/port/host.query` | `[]` | joined by `nvmet.port_subsys` and `nvmet.host_subsys`; an enabled namespace or port cannot be moved |
| Shares | `sharing.webshare.*`, `sharing.s3.*`, `s3.accesskey.*` | | 27.0 only |
| Shares | `truesearch.query` | `[{path, recursive, "query-filters", "query-options"}]` | 27.0 only; refuses `/mnt` itself, ask per pool |
| Accounts | `user.update`, `group.update` | `[id, {…}]` | `id`, `group`, `groups` and `users` are record numbers, not UIDs or GIDs |
| Accounts | `privilege.update` | `[id, {…}]` | `local_groups` are GIDs but reported as objects |
| Accounts | `user.renew_2fa_secret` | `[username, {otp_digits, interval}]` | replaces the old secret at once |
| Shares | `iscsi.extent.query` | `[]` | iSCSI extents |
| DataProt | `pool.snapshottask.query` | `[]` | periodic snapshot tasks |
| DataProt | `pool.snapshottask.run` | `[id]` | run snapshot task now |
| DataProt | `replication.query` | `[]` | replication tasks; `state.datetime` is BSON `{"$date":ms}` |
| DataProt | `replication.run` | `[id]` | run replication now |
| DataProt | `cloudsync.query` | `[]` | cloud sync tasks |
| DataProt | `cloudsync.run` | `[id]` | run cloud sync now |
| DataProt | `rsynctask.query` | `[]` | rsync tasks |
| DataProt | `rsynctask.run` | `[id]` | run rsync now |
| DataProt | `pool.scrub.query` | `[]` | scrub schedules; `pool` field is Int (ID) in 25.x |
| DataProt | `pool.scrub.create/update/delete` | `[{…}]` / `[id, {…}]` / `[id]` | one schedule per pool; edit times with `CronSchedule` and `ScheduleEditor` |
| DataProt | `pool.resilver.config/update` | `[]` / `[{enabled, begin, end, weekday}]` | times are `"HH:MM"` |
| Storage | `pool.scrub.scrub` | `[name, "START"\|"PAUSE"\|"STOP"]` | job; START also resumes, and its job ends when paused or stopped |
| Storage | `disk.update` | `[identifier, {…}]` | takes `identifier`, not the device name |
| Storage | `disk.wipe` | `[name, "QUICK"\|"FULL"\|"FULL_RANDOM"]` | job; check `disk.details` first, as the server does not refuse a disk of an exported pool |
| Storage | `pool.create` | `[{name, topology, encryption, encryption_options}]` | job; `PoolLayout.parameters` builds `topology` |
| Storage | `pool.update` | `[id, {topology}]` | job; adds VDEVs. `data` must be present even when empty |
| Storage | `pool.replace` | `[id, {label, disk, force}]` | job; `label` is the ZFS GUID, `disk` the disk's `identifier` |
| Storage | `pool.attach` | `[id, {target_vdev, new_disk}]` | job; `new_disk` is the device name. On RAIDZ it lasts until the expansion is done |
| Storage | `pool.offline/online/detach/upgrade` | | not jobs, unlike `pool.remove/expand/export/import_pool` |
| Services | `service.query` | `[]` | system services |
| Services | `service.start` | `[name]` | start service by name |
| Services | `service.stop` | `[name]` | stop service by name |
| Services | `service.restart` | `[name]` | restart service by name |
| VMs | `vm.query` | `[]` | VMs; `memory` is already MB — do not divide |
| VMs | `vm.start` | `[id]` | start VM |
| VMs | `vm.stop` | `[id]` | stop VM |
| VMs | `vm.restart` | `[id]` | restart VM |
| Apps | `app.query` | `[]` | installed apps; icon URL in `metadata.icon` |
| Apps | `app.start` | `[id]` | start app |
| Apps | `app.stop` | `[id]` | stop app |
| Reporting | `reporting.get_data` | `[[{"name":"cpu"}]]` | params[0] is array of graph objects — NOT `{"graphs":[…]}` |

### Valid reporting.get_data graph names (verified against 25.10.3)
`cpu`, `cputemp`, `disk`†, `interface`†, `load`, `processes`, `memory`, `uptime`,
`arcsize`, `arcresult`‡, `arcrate`‡, `arcactualrate`‡,
`disktemp`†, `upscharge`, `upsruntime`, `upsvoltage`†, `upscurrent`, `upsfrequency`, `upsload`, `upstemperature`

† requires `"identifier"` key (disk: full string like `"sdc | Type: HDD | Model: … | Serial: …"`, interface: `"enxc8a362406da3"`, upsvoltage: `"battery"/"input"/"output"`)
‡ valid name but returns "Method call error" if ARC rate collection not enabled on the server

### Known 25.x Quirks (verified against 25.10.3)
- `bootenv.query` → renamed to `boot.environment.query`; `id` field is the version string used as display name
- `network.configuration` → renamed to `network.configuration.config`
- `audit.query` params → `[{"query-options":{…}}]` NOT `[[], {…}]`
- `reporting.get_data` params → `[[{…}]]` NOT `[{"graphs":[{…}]}]`
- `state.aliases` — interface IPs live here, not top-level `aliases`
- `link_state` — value contains "UP" substring (e.g. `"LINK_STATE_UP"`); use `.contains("UP")`
- `reporting` rows — `row[0]` is Unix timestamp; `legend[0]` is always `"time"` (skip it)
- `compressratio.parsed` — String `"1.88x"` in 25.x, not Double; `ZFSDouble` handles both
- Memory reporting — only `available` bytes returned; compute `used = physmem − available`
- BSON dates — timestamps come as `{"$date": ms}` objects; decoded by `TaskBSONDate` / `BSONDate` helpers
- WSS required — TrueNAS revokes API keys used over plain `ws://`; app always connects via `wss://`
- Self-signed cert — `CertificateTrust` asks the user once, then pins its SHA-256 fingerprint
- `disk.query` always returns `pool: null` — DO NOT use for pool membership
- `disk.details` is the ONLY correct way to get pool membership (including boot-pool for OS drives)
  - params: `[{"type":"BOTH","join_partitions":false}]`
  - returns `{"used":[…],"unused":[…]}` each entry has `imported_zpool` and `exported_zpool`
  - boot drives (sda/sdf) → `imported_zpool: "boot-pool"` (not in pool.query)
- `disk.temperatures` params must be `[[]]` (outer = params array, inner = empty list of names = all disks)
  - **NOT** `[{}]` which causes EINVAL "Input should be a valid list"
- `disk.smart_test` — method exists but is NOT in core.get_methods (internal)
  - correct params: `[[diskName], "SHORT"]` (two positional args: list of names, type string)
  - **NOT** `[{"disks":[…],"type":"…"}]`
  - Old method `smart.test.manual_test` does NOT exist in 25.x
- No public API to READ S.M.A.R.T. results or attributes in 25.x; display status as "Unknown"

---

### TrueNAS 27.0 (checked against middleware tag TS-27.0.1)
This section overrides the 25.x table and quirks above where they differ.
- `service.start/stop/restart` are gone → `service.control(verb, name, {"silent": false})`; it is a job, so wait with `core.get_jobs`
- `disk.smart_test` is private; clients cannot run S.M.A.R.T. tests
- `boot.environment.activate` takes `[{"id": name}]`
- `pool.dataset.query` defaults to `flat: true` (children repeat at top level); pass `extra: {flat: false, snapshots_count: true}`
- `pool.snapshot.query` returns no properties or holds unless requested in `extra`; holds are `{"truenas": timestamp}`
- `reporting.get_data` units are `HOUR`/`DAY`/`WEEK`; the `arcresult` graph was removed
- `interface.query` has no rx/tx byte counters
- `network.configuration.config`: values learned by DHCP are only under `state`
- SMB shares use `readonly`; users and groups have `sudo_commands`, not `sudo`
- Only 27.0 has `disk.setup_sed/unlock_sed/reset_sed`, `pool.reimport`, `pool.prefetch` and `zfs.tier.*`. Show drive encryption when `sed_status` is reported (`extra: {sed_status: true}`), tiers when a dataset has `tier`, and the rest with `AccountAccess.isAtLeast(27)`
- `disk.reset_sed` and `disk.wipe` do not refuse a disk that a pool uses; check `disk.details` first
- Cron `dow` is 1 = Monday … 7 = Sunday
- To check a method: `src/middlewared/middlewared/api/v27_0_0/` in truenas/middleware

---

## Navigation Structure

Attach `.sheet` to the page, not to a `Section` or row: a sheet on a section often does not open.

### Editing settings
- `Draft` holds a server object under the server's own key names (`JSONValue`), so unknown settings survive. Send `draft.changes(from: original)`
- `ConfigForm` edits `<service>.config`; `ServerForm` shows the server's complaints beside a `ValidatedField`; `DraftFields.swift` has the rows
- `ObjectType` describes a kind of object with query/create/update/delete; `ObjectPage` lists and edits it, `ObjectForm` is its form alone
- Secrets the server tells only once (keys, two-factor codes) go through `ObjectType.secrets` or `IssuedSecretsView`
- `LockoutGuard` refuses changes that would cut off the signed-in account. Any new way to change accounts, groups, privileges or keys must ask it
- `runJob` starts a job and waits for it; `directoryservices.update/leave` are jobs
- `JobCenter.launch` is for forms that start long work: it returns after a few seconds, so the form can close while the job goes on
- Passwords of other systems use `.notSavedByiOS()`, or iOS covers the page with its own "Save Password?" sheet. The app's own sign-in does not
- `TrueNASNetworkManager.download` fetches a file that a method writes (`core.download`)
- `ServerEvents.follow` receives a stream such as `app.stats` or `container.metrics` for as long as a view shows it

### Tasks and credentials
- Forms for snapshot, rsync, replication, cloud sync and TrueCloud tasks use the server's own names through `Draft`; `Draft.schedule` holds the cron part
- `TaskForms`: `SnapshotTaskForm` warns which snapshots lose their retention. `ReplicationForm`: PUSH needs snapshot tasks or a naming schema; PULL needs a naming schema, and a schedule if automatic
- `CloudViews`: providers come from `cloudsync.providers`. Those with web sign-in need a pasted token
- `SSHViews`: connections and key pairs, with the host key's fingerprint shown before it is trusted

### Apps, virtual machines and containers
- An app's install form is built from its catalog schema (`AppQuestion`): `show_if` decides what is asked and sent, and hidden settings keep their value
- `app.update` replaces whole top-level values, so changed ones are sent complete. Custom apps are edited as YAML, which loses comments
- `DeviceSection` and `DeviceFields` serve both `vm.device.*` and `container.device.*`. A device can only be removed while its owner is stopped
- `VMWizard` makes the VM first, then its devices. If one fails, trying again adds only what is missing
- `container.*` needs 27.0. On 25.10 the app lists `virt.instance.query` and offers no changes
- `vm.stop/restart` and `container.create/delete/stop` are jobs; `vm.start/poweroff/suspend/resume` and `container.start` are not
- Use `DestructiveRow` for destructive actions in lists, not `Button(role: .destructive)`, whose icon stays blue
- Do not put a `Toggle` inside a `NavigationLink`: tapping it opens the link

`AppSection` lists every section with its title, icon and screen. Names follow the web UI.

- **iPhone**: Dashboard, Storage, Shares, Apps and Browse tabs. Browse lists every section, so each is at most two taps away. Do not add a sixth tab: the system "More" screen it brings adds a second back button and a gap
- **iPad**: a sidebar grouped as Data, Workloads, System and This App
- Several sections share a view: `StorageRootView`, `ServicesView` and `SystemView` take `shown`, the tabs to offer
- Open a section from anywhere with `Navigator.shared.open(.shares)`
- `SearchEntry.all` is what global search finds. Add an entry for every new screen or tab
- `.files` and `.shell` are the file browser and the server's terminal (`Terminal/` holds the emulator)
- Every pushed screen gets `.activityButton()`, which opens the jobs and alerts (`ActivityView`)

### Dashboard
- `HealthSummary` comes first and is fixed; failed loads count as unknown, never as healthy
- The other cards are `DashboardCard` cases; their order and visibility are saved in `SettingsViewModel`
- Live CPU, memory and network come from the `reporting.realtime` event while the dashboard is open; charts come from `reporting.get_data`

---

## EXHAUSTIVE FEATURE LIST (All Planned for Implementation)

### TAB 1 — Dashboard
- [ ] System hostname + version + software edition badge
- [ ] Live uptime counter (animated, formatted d/h/m/s)
- [ ] CPU circular progress ring (animated, color changes with load)
- [ ] CPU mini sparkline chart (last 30 data points)
- [ ] RAM circular progress ring with color tiers
- [ ] RAM breakdown: free / ZFS ARC cache / services / used
- [ ] Network I/O live bar chart (in Mbps / out Mbps, per active interface)
- [ ] Storage pool health summary cards (mini, one per pool)
- [ ] Active alerts count badge + top 3 alert preview
- [ ] Backup task status strip (last replication/cloud sync result)
- [ ] Update available banner (when update is pending)
- [ ] Pull-to-refresh + auto-refresh per configured interval

### TAB 2 — Storage
**Pools**
- [ ] Pool list: name, status badge (color-coded), capacity bar, disk count
- [ ] Pool health: Online / Degraded / Faulted / Unavailable
- [ ] Per-pool: total capacity, used/free in GiB/TiB, % used
- [ ] Per-pool: VDEV count, last scrub date + result
- [ ] Per-pool: error counts (read/write/checksum)
- [ ] Pool actions: Scrub Now, Export Pool (confirmation dialog)
- [ ] VDEV topology view (data/cache/log/dedup/spare tree)
- [ ] Per-VDEV status and capacity
**Disks**
- [ ] Disk list: device name, model, serial, size, pool assignment
- [ ] Per-disk: temperature, power-on hours, S.M.A.R.T. status (pass/fail/unknown)
- [ ] Per-disk: read/write errors
- [ ] S.M.A.R.T. test action (short/long) with confirmation
- [ ] Last S.M.A.R.T. test result detail
**Datasets & Zvols**
- [ ] Dataset tree (hierarchical indented list)
- [ ] Per-dataset: path, type (filesystem/zvol), used/available
- [ ] Per-dataset: compression ratio, dedup ratio
- [ ] Per-dataset: encryption status (encrypted / locked / unencrypted)
- [ ] Per-dataset: snapshot count
- [ ] Dataset actions: Create child dataset, Create snapshot, Edit quotas, Delete
- [ ] Zvol list with size and sparse flag
- [ ] Snapshot list per dataset: name, creation date, referenced size, hold count
- [ ] Snapshot actions: Delete, Rollback (with confirmation), Clone

### TAB 3 — Network
**Interfaces**
- [ ] Interface list: name, type badge (Physical/VLAN/Bridge/LAG), link status
- [ ] Per-interface: IP address, speed, MTU
- [ ] Per-interface: live in/out traffic (Mbps), total bytes sent/received
- [ ] Per-interface: link state indicator (Up = green, Down = red)
- [ ] Interface detail: traffic history chart (last hour)
- [ ] DHCP vs static indicator
- [ ] MAC address display
**Global Config**
- [ ] Hostname, domain, IPv4 default gateway
- [ ] DNS servers (primary, secondary, search domain)
- [ ] IPv6 status
- [ ] Outbound network interface
**Static Routes**
- [ ] Route list: destination, gateway, description
**IPMI** (if available)
- [ ] IPMI status + channel IP (read-only view)

### TAB 4 — Shares
**SMB (Windows)**
- [ ] SMB service status (running / stopped) with toggle
- [ ] Share list: name, path, enabled toggle, comment
- [ ] Per-share: enabled/disabled state
- [ ] Quick enable/disable toggle per share
**NFS**
- [ ] NFS service status with toggle
- [ ] Export list: path, network/hosts, permission summary
- [ ] maproot/mapall display
**iSCSI**
- [ ] iSCSI service status
- [ ] Target list: name, IQN, auth type
- [ ] Extent list: name, path/device, size
- [ ] Initiator groups list

### TAB 5 — Data Protection
**Snapshot Tasks**
- [ ] Task list: dataset, lifetime, schedule (cron expression → human readable)
- [ ] Last run time + status
- [ ] Enable/disable toggle
- [ ] Run now action
**Replication Tasks**
- [ ] Task list: source → destination, transport (SSH/local/netcat)
- [ ] Last run: time + status (success/failed/in-progress)
- [ ] Run now action + live progress indicator
- [ ] Enabled/disabled toggle
**Cloud Sync Tasks**
- [ ] Task list: description, provider, direction (push/pull), schedule
- [ ] Last run: time + status + bytes transferred
- [ ] Run now action
- [ ] Enabled/disabled toggle
**Rsync Tasks**
- [ ] Task list: source path, remote host, schedule
- [ ] Last run status
- [ ] Run now action
**Scrub Tasks**
- [ ] Per-pool scrub schedule
- [ ] Last scrub: date, duration, errors
- [ ] Run scrub now action (confirmation)
- [ ] Live scrub progress (% complete) when running
**S.M.A.R.T. Tests**
- [ ] Scheduled test list: disk, test type, schedule
- [ ] Run test now (short / long / conveyance)

### TAB 6 — Services & VMs
**Services** (segmented: Services / VMs)
- [ ] All TrueNAS system services: SMB, NFS, SSH, FTP, S.M.A.R.T., SNMP, iSCSI, UPS, NTPd, Rsyncd
- [ ] Per-service: status dot, running/stopped label, "Start on Boot" indicator
- [ ] Actions: Start, Stop, Restart (swipe + context menu + inline buttons)
- [ ] Quick status toggle (tap to start/stop)
**Virtual Machines**
- [ ] VM list: name, status, CPU count, RAM allocation
- [ ] Per-VM: uptime when running, description
- [ ] Actions: Start, Stop, Restart, Force Stop (with confirmation)
- [ ] VM status: Running / Stopped / Error

### TAB 7 — Apps
**Installed Apps**
- [ ] App list: name, version, status badge (Running/Stopped/Deploying/Error)
- [ ] Per-app: icon (SF Symbol fallback), description
- [ ] Actions: Start, Stop, Upgrade (if update available)
- [ ] Update available badge
- [ ] App log viewer (last N lines) — read-only

### TAB 8 — Reporting
**Charts (all with time range selector: 1h / 6h / 24h / 7d)**
- [ ] CPU Usage: line chart with average + per-core overlay option
- [ ] System Load: 1-min, 5-min, 15-min load averages
- [ ] Memory: stacked area chart (used / ZFS cache / services / free)
- [ ] Network: per-interface in/out area chart (switchable interface)
- [ ] Disk I/O: read/write throughput per disk (switchable)
- [ ] ZFS ARC: size + hit rate line chart
- [ ] CPU Temperature: line chart per sensor
- [ ] UPS (if configured): input/output voltage, load %

### TAB 9 — System
**Alerts**
- [ ] Active alert list: level badge (Critical/Warning/Info), message, timestamp
- [ ] One-tap dismiss
- [ ] Dismissed alerts view
- [ ] Alert level color coding (red/orange/blue)
**Update**
- [ ] Current version display
- [ ] Available update info (version, changelog summary)
- [ ] Update in progress: live job progress bar
**Boot Environments**
- [ ] Boot env list: name, created date, size, active status (star)
- [ ] Actions: Activate (confirmation), Clone, Delete (swipe)
**Users & Groups**
- [ ] User list: username, UID, full name, shell, groups
- [ ] Group list: name, GID, member count
**Certificates**
- [ ] Certificate list: name, CN, issuer, expiry date + color (green/orange/red)
- [ ] CA list: name, CN, expiry
- [ ] Days-until-expiry badge
**Audit Log**
- [ ] Log entries: timestamp, username, service, event, status
- [ ] Filter bar (by service, by user)
- [ ] Expandable detail per entry
**General Info** (read-only)
- [ ] Hostname, domain, timezone, language
- [ ] NTP servers
- [ ] GUI protocol/port

---

## File Structure

```
TrueNAS Remote/            (app target; .swift files are picked up automatically)
  ./: TrueNAS_RemoteApp
  Demo/: DemoServer
  Jobs/: JobCenter
  Models/: AppSchema, BootEnvironment, Certificate, Container, CronSchedule, DataProtection, Dataset, Disk, Draft, FileACL, HealthSummary, InstalledApp, LiveStats, NetworkInterface, PoolLayout, SMBPurpose, ServerJob, Service, Share, StoragePool, SystemInfo, TrueNASAlert, User, VirtualMachine
  Networking/: AccountAccess, BackgroundCheck, CertificateTrust, ConnectionMonitor, KeychainManager, ServerEvents, SignIn, TrueNASNetworkManager, TrueNASNetworkManager+DataProtection, TrueNASNetworkManager+Dataset, TrueNASNetworkManager+Jobs, TrueNASNetworkManager+Network, TrueNASNetworkManager+Permissions, TrueNASNetworkManager+Pools, TrueNASNetworkManager+Reporting, TrueNASNetworkManager+Services, TrueNASNetworkManager+Shares, TrueNASNetworkManager+Storage, TrueNASNetworkManager+System
  Terminal/: ShellSession, Terminal
  ViewModels/: DashboardViewModel, DataProtectionViewModel, Feedback, NetworkViewModel, ReportingViewModel, ServicesViewModel, SettingsViewModel, SharesViewModel, StorageViewModel, SystemViewModel, WatchSyncManager
  Views/: AppSection, MainTabView, SearchIndex
  Views/Activity/: ActivityView
  Views/Apps/: AppCatalogView, AppForms, AppRuntimeViews
  Views/Components/: AppImageCache, CertificatePrompt, ChartPointTooltip, CompactMode, DestructiveConfirmation, DraftFields, FeedbackViews, Haptics, InlineLabel, IssuedSecrets, ItemList, JobsBar, ObjectPage, OfflineBanner, ScheduleEditor, SegmentBar, ServerForm, SizeField, StatusDot, WrappingRow
  Views/Dashboard/: CircularProgressRing, DashboardCardsEditor, DashboardView, TemperatureChartView
  Views/DataProtection/: CloudViews, DataProtectionView, ReplicationForm, ScrubForms, TaskForms
  Views/Network/: InterfaceViews, NetworkView
  Views/Reporting/: AllGraphsView, ReportingView
  Views/Services/: ServiceSettings, ServicesView
  Views/Settings/: SettingsView, SetupWizardView
  Views/Shares/: ISCSIViews, NFSViews, NVMeViews, S3Views, SMBViews, SharesView, WebShareViews
  Views/Storage/: DatasetForm, EncryptionView, PermissionsView, PoolActions, PoolDetailView, PoolWizard, QuotasView, SnapshotsView, StorageRootView
  Views/System/: AccountViews, AdvancedSettings, AuditViews, BootViews, CertificateViews, ConnectViews, DirectoryViews, NotificationViews, SSHViews, SystemSettingsView, SystemView, UpdateViews
  Views/Tools/: FilesView, ShellView
  Views/VMs/: ContainerViews, DeviceViews, VMViews
TrueNAS Widgets/           (Home and Lock Screen widgets)
Shared/                    (compiled into both the app and the widgets)
Config/                    (Info.plist additions and entitlements)
TrueNAS Remote Watch App/  (watchOS app)
TrueNAS RemoteTests/       (decoding and logic tests, against demo data)
TrueNAS RemoteUITests/     (screen tour and behaviour tests in demo mode)
```

---

## Build Checklist

### Phase 1 — Architecture & Navigation
- [x] Old 4-tab structure
- [x] Migrate to 9-tab adaptive navigation
- [x] Create all model files (16 model files)
- [x] Split NetworkManager into domain extensions (9 networking files)

### Phase 2 — Dashboard & Reporting
- [x] Dashboard v2 (full metrics — system card, CPU/RAM rings, network chart, pool health, temperature)
- [x] Reporting charts (7 chart types: CPU, Load, Memory, Network, ARC, Temperature, Disk I/O)
- [x] Time range selector (1h / 24h / 7d) with live refresh

### Phase 3 — Storage & Datasets
- [x] StorageRootView (Pools / Disks / Datasets segmented with lazy loading)
- [x] Pool list with health badge + capacity bar; pool detail with VDEV tree
- [x] Disk list + disk detail with S.M.A.R.T. test runner
- [x] Dataset tree (hierarchical) + dataset detail with snapshot create/delete/rollback
- [x] Snapshot list per dataset with swipe actions

### Phase 4 — Network & Shares
- [x] Network interfaces list with live traffic sparklines + interface detail chart
- [x] Global config view (hostname, gateways, DNS, proxy)
- [x] Static routes list
- [x] SMB / NFS / iSCSI shares views with enable/disable toggle

### Phase 5 — Data Protection
- [x] Snapshot tasks, replication, cloud sync, rsync, scrub (all 5 types)
- [x] Run now buttons + status badges + progress for scrub

### Phase 6 — Services, VMs, Apps
- [x] Services (grouped Running/Stopped with search), VMs, Apps (all 3 in ServicesView)
- [x] Swipe actions + context menus for start/stop/restart
- [x] Searchable services list

### Phase 7 — System
- [x] Alerts (active + dismissed) with swipe-to-dismiss
- [x] Boot Environments with activate button
- [x] Users & Groups list
- [x] Certificates with days-to-expiry color coding
- [x] Audit Log with search + service filter
- [x] Update tab with version info and update available banner

### All Builds — iPhone 17 Simulator
- [x] Build clean after Phase 1
- [x] Build clean after Phase 2
- [x] Build clean after Phase 3
- [x] Build clean after Phase 4
- [x] Build clean after Phase 5
- [x] Build clean after Phase 6
- [x] Build clean after Phase 7
- [x] Final clean build — BUILD SUCCEEDED (2026-05-23)
- [x] Build clean after Session 2 API fixes — BUILD SUCCEEDED (2026-05-24)
- [x] Build clean after Session 3 nav + loading fixes — BUILD SUCCEEDED (2026-05-24)
- [x] Build clean after Session 4 WebSocket migration — BUILD SUCCEEDED (2026-05-26)
- [x] Build clean after Session 7 polish & 20-item mega-list — BUILD SUCCEEDED (2026-05-28)
- [x] Build clean after Session 8 performance / lag fixes — BUILD SUCCEEDED (2026-05-30)
- [x] Build clean after Session 9 connection bugs + Settings redesign — BUILD SUCCEEDED (2026-05-31)

---

## Performance & Lag Fixes (2026-05-30 — Session 8)

### Root causes identified and fixed

**1. Actor held during JSON parsing in `_receiveLoop` (CRITICAL)**
`TrueNASNetworkManager._receiveLoop` parsed every WebSocket message synchronously on
the actor using `JSONSerialization.jsonObject()` + `JSONSerialization.data()` (double
serialization). For large responses (reporting data, audit log, datasets), this held the
actor exclusively for 10–100 ms, queuing every other concurrent API call behind it.
- **Fix**: moved all parsing into `nonisolated static func _parseMessage(_:)` called via
  `Task.detached { ... }`. The actor is free during the await; only the fast dict lookup
  + continuation resume happens on the actor.

**2. Actor held during JSON decoding in `call<T>()`**
The typed `call<T: Decodable>()` decoded the response while holding the actor.
- **Fix**: marked it `nonisolated`; creates an inline `JSONDecoder` and decodes on the
  cooperative thread pool after the actor returns the raw `Data`. Also eliminates the
  existing `@MainActor`-isolated `JSONDecoder.truenas` warning at that call site.

**3. Reporting response decode on actor (CRITICAL — largest payloads)**
`fetchReporting()` used the raw `call()` (returns `Data`) and then decoded + processed
rows synchronously on the actor. Reporting responses are the largest in the app (all
time-series data points).
- **Fix**: wrapped the entire `JSONDecoder.decode + row processing` loop in
  `Task.detached { ... }.value` inside `fetchReporting()`. Actor is free during all chart
  data processing.

**4. Datasets re-fetched on every Datasets tab visit**
`StorageRootView` has `.task(id: segment) { if segment == 2 { await vm.refreshDatasets() } }`
that fires on every switch to the Datasets tab — no staleness guard.
- **Fix**: added `@ObservationIgnored private var datasetsLastLoaded: Date?` to
  `StorageViewModel`; `refreshDatasets(force:)` skips the network call if data was loaded
  within 30 seconds. Pull-to-refresh passes `force: true` to bypass the check.

**5. Extra interface round-trip on every Dashboard poll**
`DashboardViewModel.refreshCharts()` called `network.fetchInterfaces()` on every refresh
cycle just to discover the primary interface name.
- **Fix**: added `@ObservationIgnored private var cachedPrimaryInterface: String?`; only
  fetches interfaces on first call; subsequent polls reuse the cached name. `resetCaches()`
  clears it on server switch.

**6. `@Observable` tracking overhead on private constants**
All 9 ViewModels had `private let network = TrueNASNetworkManager.shared` tracked by the
`@Observable` macro, generating unnecessary getter/setter observation wrappers.
- **Fix**: added `@ObservationIgnored` to `private let network` (all 9 ViewModels),
  `private var previousInterfaceBytes` and `private var lastFetchTime` (NetworkViewModel),
  and `private let defaults` (SettingsViewModel).

**7. O(n²) interface history lookup**
`NetworkViewModel.refresh()` used `interfaces.first(where: { $0.id == iface.id })` inside
a `.map`, making it O(n²) for n interfaces.
- **Fix**: builds a `[String: [TrafficSample]]` dictionary once before the map; O(1) lookup.

### Files changed
- `Networking/TrueNASNetworkManager.swift` — `ParsedMessage` struct, `_parseMessage()` off-actor helper, `_receiveLoop` refactored with `Task.detached`, `call<T>()` made `nonisolated`
- `Networking/TrueNASNetworkManager+Reporting.swift` — `fetchReporting()` decodes in `Task.detached`
- `ViewModels/NetworkViewModel.swift` — `@ObservationIgnored` on tracking vars + O(1) history dict
- `ViewModels/DashboardViewModel.swift` — `@ObservationIgnored` + `cachedPrimaryInterface` + `resetCaches()`
- `ViewModels/StorageViewModel.swift` — `@ObservationIgnored` + `refreshDatasets(force:)` staleness guard
- `ViewModels/ServicesViewModel.swift` — `@ObservationIgnored` on network
- `ViewModels/SharesViewModel.swift` — `@ObservationIgnored` on network
- `ViewModels/DataProtectionViewModel.swift` — `@ObservationIgnored` on network
- `ViewModels/ReportingViewModel.swift` — `@ObservationIgnored` on network
- `ViewModels/SystemViewModel.swift` — `@ObservationIgnored` on network
- `ViewModels/SettingsViewModel.swift` — `@ObservationIgnored` on network + defaults
- `Views/Dashboard/DashboardView.swift` — calls `vm.resetCaches()` on server switch
- `Views/Storage/StorageRootView.swift` — pull-to-refresh passes `force: true`

---

## 20-Item Polish Mega-List (2026-05-27–28 — Sessions 6 & 7)

### Status of all 20 items

| # | Item | Status | Notes |
|---|------|--------|-------|
| 1 | Home screen shows "no pools found" incorrectly | ✅ Fixed | `refreshPoolsOnly()` called from `DashboardView.startPolling()` |
| 2 | RAM indicator should NOT change color | ✅ Fixed | RAM ring hardcoded `.purple`; CPU still changes color with load |
| 3 | Move graphs below rings to detail views | ✅ Fixed | Sparklines removed from Dashboard cards; live in `CPUDetailView`/`MemoryDetailView` |
| 4 | Polish graphs | ✅ Done | `ReportingChartCard` redesigned: current-value headline, endpoint dot, avg reference line, chart background tint, thinner grid lines, richer gradient fill, line stroke 1.5pt, improved legend style |
| 5 | UI freezes on refresh | ✅ Fixed | 15-s per-call timeout; fast/slow path split in DashboardViewModel; preconnect on launch |
| 6 | Search bar causes tabs to jump | ✅ Fixed | `.searchable()` replaced with custom inline search bar in `safeAreaInset` VStack |
| 7 | Disk info too cramped | ✅ Improved | DiskListRow redesigned with pool badge, status dot, error count, temperature inline |
| 8 | Collapse/expand for datasets/pools | ✅ Fixed | `@State collapsedDatasets: Set<String>` + chevron button in `DatasetTreeRow` |
| 9 | Tab flicker when switching | ✅ Fixed | `.animation(.none, value: segment)` on `tabContent` in all 6 tabbed views |
| 10 | Network traffic shows 0 | ✅ Fixed | Delta-based rates with `previousInterfaceBytes` dict + timestamps in `NetworkViewModel` |
| 11 | Time range picker on every graph | ✅ Done | Reporting tab: global segmented picker; CPUDetailView & MemoryDetailView: local time-range picker that re-fetches on change |
| 12 | "Are you sure" confirmations | ✅ Done | `confirmationDialog` on Stop/Restart in `ServiceRow`, `VMRow`, `AppDetailView` |
| 13 | Multiple server support + quick switch | ✅ Done | `ServerProfile` model in `SettingsViewModel`; server list in Settings with add/edit/delete; server switcher chip in Dashboard toolbar; `ServerSwitcherSheet`; legacy credential migration on first launch |
| 14 | Widgets (WidgetKit) | ⏭ Skipped | Requires new Xcode extension target; deferred |
| 15 | Title/back arrow in wrong section | ✅ Fixed | `.toolbarTitleDisplayMode(.inline)` applied to all 9 tab root views and NavigationStack wrappers in `MainTabView` |
| 16 | Replication/Cloud Sync too cluttered | ✅ Fixed | `ReplicationDetailView` + `CloudSyncDetailView` pushed via `NavigationLink` from list rows |
| 17 | Apps tab appears first in Services | ✅ Fixed | Tab order in `ServicesView`: Apps (0), Services (1), VMs (2) |
| 18 | Click into individual app | ✅ Fixed | `AppDetailView` with Start/Stop/Restart controls + `confirmationDialog` |
| 19 | Tab scrolling resets to front | ✅ Fixed | `ScrollViewReader` + `.onChange(of: segment) { proxy.scrollTo(new, anchor: .center) }` in all 6 tabbed views |
| 20 | More customization | ✅ Done | Haptic feedback toggle + compact mode toggle in Settings; `Haptics.swift` static helper reads UserDefaults; compact mode injected via `EnvironmentKey` from app root; `compactListRow()` view modifier applied to Services/VMs/Apps rows |

### Key files changed this session (7)

- **`ViewModels/SettingsViewModel.swift`** — Complete rewrite: `ServerProfile` struct (Codable, Identifiable), `servers: [ServerProfile]`, `activeServerID`, `serverSwitchToken`, `addServer/updateServer/deleteServer/switchToServer` methods, legacy credential migration, `hapticsEnabled` + `compactMode` toggles
- **`Views/Settings/SettingsView.swift`** — Complete rewrite: Servers section (list + swipe actions + Add/Edit sheets), server switcher picker, Customisation section (haptics + compact mode toggles); `ServerEditSheet` modal
- **`Views/Dashboard/DashboardView.swift`** — Server switcher chip in `.topBarLeading` toolbar; `ServerSwitcherSheet`; `Haptics.selection()` on switch; `rangeXAxis(for:)` View extension; `CPUDetailView` + `MemoryDetailView` both gained `@State timeRange` + range picker segmented control + `.task(id: timeRange)` refetch; `fetchCPUHistory`, `fetchMemoryHistory`, `fetchARCHistory`, `fetchTemperatureHistory` called for non-hourly ranges
- **`ViewModels/DashboardViewModel.swift`** — Added `fetchCPUHistory`, `fetchMemoryHistory`, `fetchARCHistory`, `fetchTemperatureHistory` methods (range-aware, called from detail views)
- **`Views/Reporting/ReportingView.swift`** — `ReportingChartCard` redesigned: current-value header, endpoint `PointMark`, average `RuleMark`, gradient `AreaMark`, 1.5pt `lineStyle`, chart plot background tint, finer axis lines with `StrokeStyle`, improved legend with rect swatches, `formatValue()` helper
- **`Views/Components/Haptics.swift`** — NEW: static `Haptics` enum with `.impact()`, `.success()`, `.warning()`, `.error()`, `.selection()` — reads `hapticsEnabled` from `UserDefaults`
- **`Views/Components/CompactMode.swift`** — NEW: `isCompactMode: Bool` environment key + `compactListRow(_ compact: Bool)` view modifier
- **`TrueNAS_RemoteApp.swift`** — Added `.environment(\.isCompactMode, settings.compactMode)` injection
- **`Views/Shares/SharesView.swift`** — `Haptics.impact(.light)` on SMB toggle
- **`Views/Services/ServicesView.swift`** — `@Environment(\.isCompactMode)`; `Haptics.impact()` on all service/VM/app actions; `compactListRow()` on all rows; `Haptics.warning()` on Stop/Restart confirm
- **`Views/DataProtection/DataProtectionView.swift`** — `Haptics.impact()` on all Run Now buttons

---

## Real-Data Audit (2026-05-24)

Goal: eliminate all hardcoded placeholder / mock data so the app shows only real server data when connected.

### ViewModels — Remove `loadMockData()` from `init()`
- [x] `DashboardViewModel` — removed; `refresh()` now fetches real data via reporting API
- [x] `StorageViewModel`   — removed; pools/disks/datasets load from API on first refresh
- [x] `NetworkViewModel`   — removed; interfaces and config load from API on first refresh
- [x] `SharesViewModel`    — removed; SMB/NFS/iSCSI data loads from API on first refresh
- [x] `DataProtectionViewModel` — removed; all task lists load from API on first refresh
- [x] `ServicesViewModel`  — removed; services/VMs/apps load from API on first refresh
- [x] `SystemViewModel`    — removed; alerts/boot-envs/users/certs load from API on first refresh
- [x] `ReportingViewModel` — removed `loadMockData()` and `mockSeries()` helper

### DashboardViewModel — Real-data `refresh()`
- [x] Parallel `async let` for `fetchSystemInfo()` + CPU/memory/temp reporting graphs
- [x] `cpuHistory` and `systemInfo.cpuUsage` populated from `cpu` reporting series
- [x] `systemInfo.memoryUsed` and `memoryZFSCache` derived from memory reporting series
- [x] `temperatures` populated from first `cputemp` reporting series
- [x] `networkSeries` — best-effort: discovers primary interface via `fetchInterfaces()`, then fetches reporting; falls back to empty on error

### Network Layer — Fix incomplete API decoders
- [x] `fetchDatasets()` — added `ZFSInt/ZFSDouble/ZFSCount/ZFSString` prop helpers; `usedBytes`, `availableBytes`, `referencedBytes`, `compressionRatio`, `deduplicationRatio`, `snapshotCount`, `comments` all decoded from top-level ZFS property containers
- [x] `fetchSnapshots()` — added `properties.creation.rawvalue` (Unix seconds string → `Date`), `properties.referenced/used.parsed` for byte sizes, `holds.count` for hold count
- [x] `fetchPools()` — replaced `AnyCodable?` scan.endTime with `BSONDate` struct that decodes `{"$date": ms}` format; `lastScrub` now populated
- [x] `fetchDisks()` — added `temperature: Int?` to Raw struct (populated when drive firmware reports it)

### Reporting API — Format correction (TrueNAS 25.x)
- [x] Fixed request body: removed `reporting_query` wrapper — correct format is `{"graphs":[{"name":"cpu"}]}`
- [x] Fixed response parser: `step` is `null` in 25.x; timestamp is now read from `row[0]` instead of `start + rowIdx * step`
- [x] Fixed legend: `legend[0]` is always `"time"` (skipped); series names are `legend[1…]`; values are `row[1…]`
- [x] Fixed memory: 25.x reports only `available` bytes (no `used`); app now computes `memoryUsed = physmem − available`
- [x] Fixed CPU series: aggregate `"cpu"` is `legend[1]` (first series after skipping "time")
- [x] Fixed compressratio decoder: `parsed` field is a String `"1.88"`, not a Double — `ZFSDouble` now handles both
- [x] `ReportingViewModel` network chart: auto-discovers interface name via `fetchInterfaces()` on first load; isolated to its own do-catch so a bad interface name can't fail the whole refresh

### SettingsView — API key instructions
- [x] Added "API Key Setup" section with 4-step instructions (Credentials → API Keys)
- [x] Added `Link` button that opens `<hostURL>/ui/apikeys` in Safari when a host URL is configured

---

## Live API Audit & Fixes (2026-05-24 — Session 2)

All changes verified against TrueNAS SCALE 25.10.3 at http://192.168.1.99.

### `TrueNASNetworkManager+System.swift`
- [x] **Boot environments**: `/api/v2.0/bootenv` returns 404 on 25.x — `fetchBootEnvironments()` now wraps the GET in a do-catch and returns `[]` silently instead of throwing
- [x] **Users `home` field**: API returns `"home"` not `"home_directory"` — Raw struct renamed `homeDirectory` → `home`; initializer updated
- [x] **Certificates `common` field**: API returns `"common"` not `"common_name"` — Raw struct renamed `commonName` → `common`; initializer updated
- [x] **Audit log endpoint**: `GET /api/v2.0/audit` returns config object not entries — changed to `POST /api/v2.0/audit/query` with `{"query-options":{"limit":100,"order_by":["-message_timestamp"]}}` body; `timestamp` field decoded as BSON `{"$date": ms}` date; whole function wrapped in do-catch returning `[]` on any failure

### `SystemViewModel.swift`
- [x] **Resilient refresh**: Restructured so alerts/users/groups/certs are fetched in primary do-catch, while bootenv and audit use `try?` independently — a 404 on bootenv no longer prevents the other data from loading

### `TrueNASNetworkManager+Network.swift`
- [x] **Interface IP addresses**: IPs were decoded from top-level `aliases` (always empty in 25.x) — moved to `state.aliases`; added `aliases: [AliasRaw]?` to `StateRaw`; top-level `aliases` field removed from `Raw`
- [x] **Link state check**: Made lenient — now matches any string containing "UP" (handles both "LINK_STATE_UP" and "UP" variants)
- [x] **Network "labeled as Down" bug**: Fixed — was caused by empty IP list making the Down path show even for connected interfaces; now resolved via state.aliases fix

### `TrueNASNetworkManager+Services.swift`
- [x] **VM memory already in MB**: API `memory` field is already MB (e.g. 5120 = 5 GB) — removed erroneous `/ (1024 * 1024)` divide
- [x] **App icon URLs**: Added `icon: String?` to `MetaRaw`; `InstalledApp.iconURL` now populated from `metadata.icon` URL (e.g. `https://media.sys.truenas.net/apps/…`)

### `InstalledApp.swift`
- [x] Added `iconURL: String?` field to the model

### `TrueNASNetworkManager+DataProtection.swift`
- [x] **BSON dates**: Added `TaskBSONDate` struct (handles `{"$date": ms}` format) for all task state timestamps
- [x] **Replication datetime**: `StateRaw.datetime` changed from `Double?` to `TaskBSONDate?`; `lastRun` now correctly populated
- [x] **Cloud sync job time**: `JobRaw.timeStarted` changed from `Double?` to `TaskBSONDate?`
- [x] **Rsync job time**: `JobRaw.timeStarted` changed from `Double?` to `TaskBSONDate?`
- [x] **Cloud sync credentials.provider**: Was `String?` but API returns an object in 25.x — removed the `provider` field from `CredsRaw`, keep only `name`
- [x] **Scrub task pool**: `pool` field is Int (pool ID) not String in 25.x — now decoded via `AnyCodable?`; display shows "Pool N" for numeric IDs; also added `poolName: String?` field as fallback for future API versions

### `TrueNASNetworkManager+Shares.swift`
- [x] **SMB `guestok` nesting**: In 25.x `guestok` is under `options.guestok` not top-level — added `Options` nested struct; decoder uses `options?.guestok ?? guestok` (fallback for older API)

### UI — Navigation Bar & Spacing
- [x] **All main tab views now use `.navigationBarTitleDisplayMode(.inline)`**: Dashboard, Storage, Network, Shares, DataProtection, Services, Reporting, System — eliminates "spaced out at top" large-title gap and puts reload button in same compact nav bar row as the title/back button area

### UI — Disk Status Indicators (`StorageRootView.swift`)
- [x] **`DiskListRow` redesigned**: Now shows:
  - Colored status dot (blue = in a pool, orange = has errors, red = SMART failed, grey = unallocated)
  - Pool membership badge (pill: pool name in blue, or "Unallocated" in grey)
  - Error count label (orange, shown only when `totalErrors > 0`)
  - Temperature label (moved inline, shown only when available)
  - SMART status label on trailing side
  - Drive size on trailing side

### UI — App Icons (`ServicesView.swift`)
- [x] **`AppRow` now shows real app icons via `AsyncImage`**: Loads icon from `app.iconURL` URL; falls back to generic `app.fill` SF Symbol icon with accent color background if URL is nil or load fails

### Endpoint Map Updates
- `GET /api/v2.0/bootenv` → 404 on 25.x (not available)
- `GET /api/v2.0/audit` → returns config (not entries)
- `POST /api/v2.0/audit/query` → correct audit entries endpoint for 25.x

---

## UI Polish & Navigation Fixes (2026-05-24 — Session 3)

### iOS 26 NavigationStack Architecture Fix

**Root cause**: iOS 26's new `Tab` API creates its own navigation layer. Wrapping individual view bodies in a second `NavigationStack` caused double-nesting, which iOS 26 injected as a spurious `<` back button on every root tab view, plus extra blank space below the status bar.

**Fix**: All `NavigationStack` wrappers moved to `MainTabView` (one per `Tab`). Individual views use `.navigationTitle()`, `.navigationBarTitleDisplayMode(.inline)`, and `.toolbar {}` as modifiers that propagate up to the owning stack.

**Rule going forward**: Never wrap a tab root view's `body` in `NavigationStack`. Only `MainTabView` owns stacks. Detail views pushed via `NavigationLink` (e.g. `PoolDetailView`, `DiskDetailView`, `InterfaceDetailView`) do not need their own stack either — they inherit the tab's stack.

Files updated (NavigationStack removed from `body`):
- [x] `DashboardView.swift`
- [x] `StorageRootView.swift`
- [x] `NetworkView.swift`
- [x] `SharesView.swift`
- [x] `DataProtectionView.swift`
- [x] `ServicesView.swift`
- [x] `ReportingView.swift`
- [x] `SystemView.swift`
- [x] `SettingsView.swift`

`MainTabView.swift` — added `NavigationStack { }` around every `Tab`'s content view (9 tabs total).

### Loading State — ProgressView Replaces Flash-of-Empty-State

**Problem**: All list views checked `if data.isEmpty` and showed `ContentUnavailableView` immediately on first render, before the first `refresh()` completed. This caused a brief flash of "No Pools", "No SMB Shares", etc. every time a tab was tapped.

**Fix**: Added a three-way guard at the top of every list view:
```swift
if vm.isLoading && data.isEmpty   → ProgressView (centered, full area)
else if data.isEmpty              → ContentUnavailableView (genuine empty)
else                              → the real list
```

This means the spinner shows only on first load (when data is empty AND a fetch is in progress). On subsequent refreshes the existing data stays visible while the toolbar spinner updates.

Views fixed:
- [x] `StorageRootView.swift` — Pools, Disks, Datasets
- [x] `SharesView.swift` — SMB, NFS, iSCSI
- [x] `NetworkView.swift` — Interfaces, Static Routes
- [x] `DataProtectionView.swift` — Snapshots, Replication, Cloud Sync, Rsync, Scrub (all 5)
- [x] `ServicesView.swift` — VMs, Apps (also added proper `ContentUnavailableView` empty states that were missing)
- [x] `SystemView.swift` — Alerts

Note: Services list (system services) is not guarded because an empty Running+Stopped list renders as blank rather than a misleading error message, and the toolbar spinner is sufficient feedback there.

---

## WebSocket JSON-RPC 2.0 Migration (2026-05-26 — Session 4)

### Background

TrueNAS SCALE issued a deprecation warning that the REST API will be **removed in version 26.04**. The app was generating ~2,275 REST calls per day. All networking code was migrated to JSON-RPC 2.0 over WebSocket (`ws(s)://<host>/api/current`).

### Architecture Change: `class` → `actor`

`TrueNASNetworkManager` was rewritten from a plain `class` to a Swift `actor`. This provides automatic thread-safety for mutable WebSocket state without locks.

Key design decisions:
- **Single persistent WebSocket connection** — authenticated on connect via `auth.login_with_api_key`, reused for all calls; reconnects transparently on next call after drop
- **`nonisolated func configure()`** — allows `SettingsViewModel` to call `configure()` synchronously without `await`; dispatches actor state update via `Task { await self._apply(...) }`
- **`params: Data?`** — pre-serialised JSON array as `Data` is `Sendable`; avoids Swift 6 `[Any]` Sendability violations across actor boundaries
- **Auth stored in `pending["__auth__"]`** — ensures `_drop()` always resumes auth continuation; prevents orphaned-continuation crashes if connection drops during auth
- **`connecting: Task<Void, Error>?`** — serialises concurrent first-call connection attempts (prevents multiple simultaneous `_connect()` runs)
- **`_drop()` clears `pending` before resuming** — `let p = pending; pending = [:]; p.values.forEach { ... }` — makes drop idempotent; prevents double-resume

### Files Rewritten (all 9 networking extensions)

| File | Methods converted |
|------|-------------------|
| `TrueNASNetworkManager.swift` | Full rewrite: REST engine → WebSocket actor |
| `TrueNASNetworkManager+System.swift` | `system.info`, `alert.list/dismiss`, `bootenv.query/activate`, `user.query`, `group.query`, `certificate.query`, `audit.query` |
| `TrueNASNetworkManager+Storage.swift` | `pool.query`, `pool.scrub`, `disk.query`, `smart.test.manual_test` |
| `TrueNASNetworkManager+Dataset.swift` | `pool.dataset.query`, `pool.snapshot.query/create/delete/rollback` |
| `TrueNASNetworkManager+Network.swift` | `interface.query`, `network.configuration`, `staticroute.query` |
| `TrueNASNetworkManager+Shares.swift` | `sharing.smb.query/update`, `sharing.nfs.query`, `iscsi.target.query`, `iscsi.extent.query` |
| `TrueNASNetworkManager+DataProtection.swift` | `pool.snapshottask.query/run`, `replication.query/run`, `cloudsync.query/run`, `rsynctask.query/run`, `pool.scrub.query` |
| `TrueNASNetworkManager+Services.swift` | `service.query`, `service.<action>` (start/stop/restart), `vm.query`, `vm.<action>`, `app.query`, `app.<action>` |
| `TrueNASNetworkManager+Reporting.swift` | `reporting.get_data` with `{"graphs":[{"name":"cpu"}]}` params |

### Build Fix — `nonisolated` on global helpers

With `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, global free functions and extension methods are implicitly `@MainActor`. Two helpers in `TrueNASNetworkManager+System.swift` needed explicit `nonisolated`:
- `private nonisolated func decodeBSONDate(from:)` — called from inside `Decodable.init(from:)` (synchronous, nonisolated context)
- `nonisolated subscript(safe index: Int)` on `Array` — called from actor context; without `nonisolated` triggers "expression is async but not marked with await" error

### Build Verification
- [x] Build clean after Session 4 WebSocket migration — **BUILD SUCCEEDED** (2026-05-26)
- [x] Build clean after Session 5 endpoint audit — **BUILD SUCCEEDED** (2026-05-26)
- [x] Build clean after Session 6 performance + nav fixes — **BUILD SUCCEEDED** (2026-05-27)

---

## Performance & Navigation Fixes (2026-05-27 — Session 6)

### Root-cause: 30-second startup

Three compounding causes identified and fixed:

1. **No per-call timeout** — any `reporting.get_data` call that received no server response
   blocked the `withCheckedThrowingContinuation` forever (or until `timeoutIntervalForResource = 300`).
   A single hung call was enough to freeze the whole `DashboardViewModel.refresh()` cycle.

2. **All reporting data waited before showing anything** — `isLoading` stayed `true` until all
   5 concurrent `reporting.get_data` calls completed (~5–15 s). Rings and cards showed 0 / blank
   the entire time even though `system.info` returned in <1 s.

3. **WebSocket connected on first API call** — the TLS handshake + auth cost (~1–2 s) hit every
   cold launch because the socket was lazy-connected only when a view first appeared.

### Fixes applied

**`TrueNASNetworkManager.swift`**
- Added 15-second per-call timeout inside `call()`: a background `Task` sleeps for 15 s then
  calls `_fail(id:err:)`. If the real response arrives first, `_fail` is a no-op (continuation
  already removed from `pending`). Prevents any single hung call from blocking indefinitely.
- Added `nonisolated func preconnect()` — fires `_ensureConnected()` as a detached best-effort
  task; called from `SettingsViewModel.init()` on app launch.

**`ViewModels/DashboardViewModel.swift`** — split into fast + slow paths
- `refresh()` — **fast path**: fetches only `system.info` (~0.5 s); sets `isLoading = false`
  immediately after; triggers background chart load if one isn't already running.
- `refreshCharts()` — **slow path**: fetches 4 reporting graphs + network sparkline concurrently;
  guarded by `isLoadingCharts`; updates ring values (`cpuUsage`, `memoryUsed`, `memoryZFSCache`)
  and history arrays when data arrives.
- `isLoadingCharts` — new flag; `DashboardView` toolbar spinner shows while EITHER `isLoading`
  OR `isLoadingCharts` is true.

**`ViewModels/SettingsViewModel.swift`**
- `init()` now calls `network.preconnect()` when credentials are already stored — starts the
  WebSocket handshake in the background while the app's first view is still rendering.

**`Views/Dashboard/DashboardView.swift`**
- `.refreshable` now awaits both `vm.refresh()` AND `vm.refreshCharts()` so pull-to-refresh
  updates charts immediately.
- Toolbar spinner condition: `vm.isLoading || vm.isLoadingCharts`.

### Navigation bar gap fix (back-button on separate row)

**Root cause**: `.navigationBarTitleDisplayMode(.inline)` (iOS 14 API) is not fully respected by
iOS 26's new `Tab` + `NavigationStack` navigation renderer, causing the back button to render in
its own "back bar" row above the view title.

**Fix**: replaced every `.navigationBarTitleDisplayMode(.inline)` with `.toolbarTitleDisplayMode(.inline)`
(iOS 17+ API, designed for the new navigation system) in all 18 call-sites across:
`DashboardView`, `StorageRootView`, `StorageView`, `PoolDetailView`, `NetworkView`,
`InterfaceDetailView`, `SharesView`, `DataProtectionView`, `ServicesView`, `ReportingView`,
`SystemView`, `SettingsView`, `SetupWizardView`.

Additionally, `.toolbarTitleDisplayMode(.inline)` is now applied to the `NavigationStack`
wrapper in each of the 9 tabs in `MainTabView.swift`. This sets the inline mode as the
**default for all pushed detail views** in the stack, so any view that doesn't explicitly set it
still behaves correctly.

**`StorageView.swift`** (legacy file, superseded by `StorageRootView.swift`): removed the
embedded `NavigationStack` to prevent double-stacking if the view is ever instantiated.
`.toolbarTitleDisplayMode(.inline)` added for consistency.
