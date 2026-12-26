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
- **CI**: `.github/workflows/ci.yml` builds and tests every pull request. The tests run in two halves (`.github/ui-tests.py`), then the Release and Mac builds, as GitHub rarely has more than two of these Macs free. UI tests start the app through `quietApp()`, which keeps its log out of the test output
- **Demo mode**: launch with `-demoMode YES` (Debug builds); `-demoScenario empty|error|offline|untrusted|readonly|old`; `-demoFailing <method>,<method>` makes only those fail. The Watch app takes `-demoMode YES` too
- **Stay off the actor**: `TrueNASNetworkManager` is an actor, so parsing and decoding large answers happens outside it (`_parseMessage`, `call<T>()`, `series(from:)`)
- **Watch**: `WatchPayload` is declared in both the app and the Watch app; keep the two the same, and new fields optional

---

### Layout and units
- Use `InlineLabel` for small icon-and-text inside a list row; `Label` there leaves a wide gap and shortens the divider.
- Use `WrappingRow` rather than `HStack` for badges and figures under a row's title, so large text moves them to a new line instead of splitting them.
- Add `.tightTop()` to a list or form whose first section has no header.
- `reporting.get_data` units: interface kilobits/s, disk KiB/s, memory (available, not used) and ARC bytes. Show network speeds with `NetworkInterface.rate`, which takes bytes/s.

### Errors and confirmations
- `.confirmation($pending)` runs its action after the sheet has closed; iOS drops an alert raised while a sheet is closing.
- Every page that starts an action needs `.errorAlert(Bindable(vm).errorMessage)`, including pushed ones. Only the page on screen shows it.
- Never drop an error with `try?` when something is then missing from the screen. A form loads what it can do without through `optional("the datasets") { … }`, which notes the failure on the form. A page uses `failures.extra` with `.loadFailures(failures)`. Both ignore methods that the server's version lacks
- A form that replaces a whole value must not open with an empty one because loading it failed
- `errorMessage` is for actions. Loading problems go in `failures`, and a refresh must not clear `errorMessage`.

## JSON-RPC 2.0 Method Map

All calls go to `ws(s)://<host>/api/current` as `{"jsonrpc":"2.0","id":"<uuid>","method":"...","params":[...]}`.
Params are a JSON array — `[]` when a method takes no arguments.

| Domain | Method | Params | Notes |
|--------|--------|--------|-------|
| Auth | `auth.login_with_api_key` / `auth.login_ex` | `[apiKey]` / `[{mechanism, …}]` | once per connection, by `SignIn` |
| System | `system.info` | `[]` | version, hostname, uptime_seconds, physmem, loadavg |
| System | `alert.list` | `[]` | active alerts |
| System | `alert.dismiss` | `[uuid]` | dismiss one alert |
| System | `boot.environment.query` | `[]` | boot environments; `id` is the display name (version string) |
| System | `boot.environment.activate` | `[{"id": name}]` | used after the next restart |
| System | `user.query` | `[]` | user list |
| System | `group.query` | `[]` | group list |
| System | `certificate.query` | `[]` | certificates |
| System | `audit.query` | `[{"query-options":{"limit":N,"order_by":["-message_timestamp"]}}]` | audit log entries |
| Storage | `pool.query` | `[]` | pools with topology + scan info |
| Storage | `disk.query` | `[]` | all disks |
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
| DataProt | `cloudsync.sync` / `cloudsync.abort` | `[id]` | run now (job), stop |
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
| Services | `service.control` | `["START"\|"STOP"\|"RESTART", name, {"silent": false}]` | job |
| VMs | `vm.query` | `[]` | VMs; `memory` is already MB — do not divide |
| VMs | `vm.start` | `[id]` | start VM |
| VMs | `vm.stop` | `[id, {…}]` | stop VM; job |
| VMs | `vm.restart` | `[id]` | restart VM; job |
| Apps | `app.query` | `[]` | installed apps; icon URL in `metadata.icon` |
| Apps | `app.start` / `app.stop` | `[id]` | jobs; there is no restart, the app uses `app.redeploy` |
| Reporting | `reporting.get_data` | `[[{"name":"cpu"}], {"unit":"HOUR"}]` | the first parameter is an array of graphs, NOT `{"graphs":[…]}` |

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

## Forms and pages

Attach `.sheet` to the page, not to a `Section` or row: a sheet on a section often does not open.

### Editing settings
- `Draft` holds a server object under the server's own key names (`JSONValue`), so unknown settings survive. Send `draft.changes(from: original)`
- `ConfigForm` edits `<service>.config`; `ServerForm` shows the server's complaints beside a `ValidatedField`; `DraftFields.swift` has the rows
- `ObjectType` describes a kind of object with query/create/update/delete; `ObjectPage` lists and edits it, `ObjectForm` is its form alone
- Secrets the server tells only once (keys, two-factor codes) go through `ObjectType.secrets` or `IssuedSecretsView`
- `LockoutGuard` refuses changes that would cut off the signed-in account. Any new way to change accounts, groups, privileges or keys must ask it
- `runJob` starts a job and waits for it; `directoryservices.update/leave` are jobs
- `JobCenter.launch` is for forms that start long work: it returns after a few seconds, so the form can close while the job goes on
- Passwords of other systems use `SecretField`, or iOS covers the page with its own "Save Password?" sheet. The app's own sign-in does not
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

## Navigation Structure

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
