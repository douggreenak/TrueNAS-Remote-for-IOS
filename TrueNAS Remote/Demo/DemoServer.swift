import Foundation
import SwiftUI

/// In-process stand-in for a TrueNAS server, for UI work and tests without a NAS.
///
/// Enable with the launch arguments `-demoMode YES`; add `-demoScenario empty`
/// or `error`, `offline`, `untrusted`, `readonly` or `old` to exercise those states. Debug builds only.
/// Responses are raw JSON in the server's shape, so they pass through the same
/// decoders as real data.
nonisolated enum DemoServer {
    /// `-demoAppearance dark` in demo mode, for screenshots. The simulator does not
    /// reliably honour the appearance a UI test asks for.
    @MainActor static var forcedColorScheme: ColorScheme? {
        isEnabled && UserDefaults.standard.string(forKey: "demoAppearance") == "dark" ? .dark : nil
    }

    static var isEnabled: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "demoMode")
        #else
        false
        #endif
    }

    /// Params of the last call to each method, so tests can check what was sent.
    nonisolated(unsafe) static var sentParams: [String: String] = [:]
    private static var nvmeSubsystem: [String: Any] { ["id": 1, "name": "fast-vms", "subnqn": "nqn.2011-06.com.truenas:fast-vms", "serial": "8f1d2c3b4a59",
                                                       "allow_any_host": false] }
    private static var nvmeHost: [String: Any] { ["id": 1, "hostnqn": "nqn.2014-08.org.nvmexpress:uuid:demo-host", "description": "Hypervisor", "dhchap_key": NSNull(),
                                                  "dhchap_ctrl_key": NSNull(), "dhchap_dhgroup": NSNull(), "dhchap_hash": "SHA-256"] }
    private static var s3Key: [String: Any] {
        ["id": 1, "name": "backup-job", "username": "alex", "local": true, "access_key": "DEMOKEY0000000000001", "enabled": true, "expires_at": NSNull(),
         "manage_buckets": false, "status": "ENABLED"]
    }
    private static var isInDirectory: Bool { (sentParams["directoryservices.update"] ?? "").contains("ACTIVEDIRECTORY") }
    private static var apiKey: [String: Any] {
        ["id": 7, "name": "home-automation", "username": "admin", "expires_at": NSNull(), "local": true, "revoked": false, "revoked_reason": NSNull()]
    }
    private static func nvmePort(_ id: Int, _ address: String) -> [String: Any] {
        ["id": id, "index": id, "addr_trtype": "TCP", "addr_trsvcid": 4420, "addr_traddr": address, "addr_adrfam": "IPV4", "enabled": true]
    }

    // MARK: - Jobs

    private struct DemoJob { let started = Date(); var duration: TimeInterval; var aborted = false; var result: Data? }
    nonisolated(unsafe) private static var scrubs: [String: (started: Date, paused: Date?, stopped: Bool)] = [:]
    nonisolated(unsafe) private static var scrubJobs: [String: Int] = [:]
    private enum InterfaceStage: Equatable { case none, waiting, testing(until: Date) }
    nonisolated(unsafe) private static var interfaceStage = InterfaceStage.none
    nonisolated(unsafe) private static var interfacesKept = false
    nonisolated(unsafe) private static var addedInterfaces: [[String: Any]] = []
    nonisolated(unsafe) private static var exportedPools: Set<String> = []
    nonisolated(unsafe) private static var offlineDisks: Set<String> = []
    nonisolated(unsafe) private static var lockedDatasets: Set<String> = []
    static let demoKey = String(repeating: "0123456789abcdef", count: 4)
    nonisolated(unsafe) private static var jobs: [Int: DemoJob] = [:]
    /// Lets tests finish jobs at once or make them fail.
    nonisolated(unsafe) static var jobDuration: TimeInterval?
    nonisolated(unsafe) static var jobError: String?
    private static let jobLock = NSLock()

    private static func startJob(seconds: TimeInterval, result: Any = NSNull()) -> Int {
        jobLock.withLock {
            let id = 101 + jobs.count
            jobs[id] = DemoJob(duration: jobDuration ?? seconds,
                               result: try? JSONSerialization.data(withJSONObject: result, options: .fragmentsAllowed))
            return id
        }
    }

    private static func jobStatus(_ id: Int) -> [[String: Any]] {
        guard let job = jobLock.withLock({ jobs[id] }) else { return [] }
        let done = job.duration <= 0 ? 1 : min(1, Date().timeIntervalSince(job.started) / job.duration)
        var state = done < 1 ? "RUNNING" : "SUCCESS"
        if done >= 1, jobError != nil { state = "FAILED" }
        if job.aborted { state = "ABORTED" }
        return [["id": id, "state": state, "abortable": true, "method": "demo.job", "description": "Demo task",
                 "time_started": ["$date": job.started.timeIntervalSince1970 * 1000],
                 "error": state == "FAILED" ? jobError! as Any : NSNull(),
                 "result": job.result.flatMap { try? JSONSerialization.jsonObject(with: $0, options: .fragmentsAllowed) } ?? NSNull(),
                 "progress": ["percent": Int(done * 100), "description": "Demo job"]]]
    }

    nonisolated(unsafe) private static var dismissedAlerts: Set<String> = []

    /// Jobs the server started by itself.
    private static func serverJobs() -> [[String: Any]] {
        [["id": 52, "method": "replication.run", "description": "Replication tank/media", "state": "RUNNING",
          "abortable": false, "progress": ["percent": 42, "description": "Sending snapshot 3 of 7"],
          "time_started": date(0.5), "time_finished": NSNull(), "error": NSNull()],
         ["id": 51, "method": "cloudsync.sync", "description": "Cloud sync Offsite photos", "state": "FAILED",
          "abortable": true, "progress": ["percent": 80, "description": ""], "error": "Access denied by the provider",
          "logs_excerpt": "ERROR : photos/2026: 403 Forbidden", "time_started": date(5), "time_finished": date(4)],
         ["id": 50, "method": "pool.scrub.scrub", "description": NSNull(), "state": "SUCCESS",
          "abortable": true, "progress": ["percent": 100, "description": "Scrub finished"], "error": NSNull(),
          "time_started": date(30), "time_finished": date(26)]]
    }

    /// One `reporting.realtime` notification.
    static func liveEvent() -> Data {
        let event: [String: Any] = [
            "msg": "added", "collection": #"reporting.realtime:{"interval":3}"#,
            "fields": ["cpu": ["cpu": ["usage": 23.5, "temp": 48], "cpu0": ["usage": 31, "temp": NSNull()]],
                       "memory": ["physical_memory_total": 64 * gib, "physical_memory_available": 24 * gib,
                                  "arc_size": 22 * gib, "arc_free_memory": 0, "arc_available_memory": 0],
                       "interfaces": ["eno1": ["link_state": "LINK_STATE_UP", "speed": 1000,
                                               "received_bytes_rate": 5_250_000, "sent_bytes_rate": 1_500_000],
                                      "eno2": ["link_state": "LINK_STATE_DOWN", "speed": 0,
                                               "received_bytes_rate": 0, "sent_bytes_rate": 0]]]]
        return (try? JSONSerialization.data(withJSONObject: event)) ?? Data()
    }

    private static func firstArgument(_ params: Data?) -> Any? {
        params.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] }?.first
    }

    /// Whether a query asks for a single object with {"get": true}.
    private static func wantsOne(_ params: Data?) -> Bool {
        let arguments = params.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] } ?? []
        return arguments.count > 1 && (arguments[1] as? [String: Any])?["get"] as? Bool == true
    }

    /// A made-up public key, in the form ssh uses.
    private static let demoHostKey = "ssh-ed25519 \(Data("demo host key".utf8).base64EncodedString())"

    static func respond(method: String, params: Data?) throws -> Data {
        sentParams[method] = params.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        if UserDefaults.standard.string(forKey: "demoScenario") == "offline" {
            throw NetworkError.connectionFailed("The demo server is switched off")
        }
        if UserDefaults.standard.string(forKey: "demoScenario") == "untrusted" {
            let rejection = CertificateTrust.Rejection(
                server: "demo-nas:443",
                fingerprint: CertificateTrust.fingerprint(of: Data("demo".utf8)), changed: false)
            Task { @MainActor in ConnectionMonitor.shared.askToTrust(rejection) }
            throw NetworkError.untrustedCertificate(rejection)
        }
        if method == "auth.login_ex" { return try signIn(params) }
        // As the server would reject a snapshot name ZFS cannot use.
        if method == "pool.snapshot.create", let text = sentParams[method],
           text.contains("@") {
            throw NetworkError.invalid([FieldError(field: "name", message: "Invalid snapshot name")])
        }
        if method == "sharing.smb.create", (firstArgument(params) as? [String: Any])?["name"] as? String == "media" {
            throw NetworkError.invalid([FieldError(field: "name", message: "Share with this name already exists.")])
        }
        if method == "disk.unlock_sed", (firstArgument(params) as? [String: Any])?["password"] == nil {
            throw NetworkError.invalid([FieldError(field: "password", message: "Please specify a password to be used for unlocking SED disk")])
        }
        if method == "pool.validate_name", let name = firstArgument(params) as? String, name.first?.isLetter != true {
            throw NetworkError.invalid([FieldError(field: "pool_name", message: "Invalid pool name")])
        }
        if method == "pool.snapshot.delete", let id = firstArgument(params) as? String, id.hasSuffix("auto-3") {
            throw NetworkError.rpcError(-32001, "Snapshot has dependent clones")
        }
        // Methods that 27.0 does not offer to clients.
        if ["service.start", "service.stop", "service.restart", "disk.smart_test"].contains(method) {
            throw NetworkError.rpcError(-32601, "Method does not exist: \(method)")
        }
        let scenario = UserDefaults.standard.string(forKey: "demoScenario") ?? "normal"
        if scenario == "error" && method != "system.info" {
            throw NetworkError.rpcError(-32001, "Demo error for \(method)")
        }
        // `-demoFailing system.advanced.config,pool.dataset.query` makes only those fail.
        if UserDefaults.standard.string(forKey: "demoFailing")?.split(separator: ",").contains(Substring(method)) == true {
            throw NetworkError.rpcError(-32001, "Demo error for \(method)")
        }
        if scenario == "empty" && method.hasSuffix(".query") {
            return Data("[]".utf8)
        }
        let result = try result(for: method, params: params)
        return try JSONSerialization.data(withJSONObject: result, options: .fragmentsAllowed)
    }

    /// The password "wrong" is refused, and the user "otp" needs the code 123456.
    private static func signIn(_ params: Data?) throws -> Data {
        let data = firstArgument(params) as? [String: Any] ?? [:]
        let accepted: [String: Any] = ["response_type": "SUCCESS", "user_info": NSNull(),
                                       "authenticator": "LEVEL_1", "reconnect_token": "demo-token"]
        let reply: [String: Any] = switch data["mechanism"] as? String {
        case "PASSWORD_PLAIN" where data["password"] as? String == "wrong": ["response_type": "AUTH_ERR"]
        case "PASSWORD_PLAIN" where data["username"] as? String == "otp":
            ["response_type": "OTP_REQUIRED", "username": "otp"]
        case "OTP_TOKEN" where data["otp_token"] as? String != "123456": ["response_type": "AUTH_ERR"]
        case "TOKEN_PLAIN" where data["token"] as? String != "demo-token": ["response_type": "AUTH_ERR"]
        default: accepted
        }
        return try JSONSerialization.data(withJSONObject: reply)
    }

    // MARK: - Fixtures

    private static let gib: Int64 = 1_073_741_824
    private static let tib: Int64 = 1_099_511_627_776

    private static func date(_ hoursAgo: Double) -> [String: Any] {
        ["$date": Int64((Date().timeIntervalSince1970 - hoursAgo * 3600) * 1000)]
    }

    private static func schedule(_ hour: String, _ minute: String, dow: String = "*") -> [String: Any] {
        ["hour": hour, "minute": minute, "dom": "*", "month": "*", "dow": dow]
    }

    private static func result(for method: String, params: Data?) throws -> Any {
        switch method {
        case "auth.login_with_api_key":
            return firstArgument(params) as? String != "wrong"
        case "system.info":
            return ["version": "27.0.0", "hostname": "demo-nas", "uptime_seconds": 1_234_567,
                    "physmem": 64 * gib, "system_serial": "DEMO-0001", "loadavg": [1.4, 1.1, 0.9]]

        case "update.status":
            return ["code": "NORMAL", "error": NSNull(), "update_download_progress": NSNull(),
                    "status": ["current_version": ["train": "TrueNAS-27", "profile": "GENERAL", "matches_profile": true],
                               "new_version": ["version": "27.0.1", "manifest": [String: Any](),
                                               "release_notes": NSNull(), "release_notes_url": ""]]]
        case "update.config": return ["id": 1, "autocheck": true, "profile": "GENERAL"] as [String: Any]
        case "update.update": return ["id": 1]
        case "update.profile_choices":
            return ["GENERAL": ["name": "General", "footnote": "", "description": "Field tested software with mature features.", "available": true] as [String: Any],
                    "EARLY_ADOPTER": ["name": "Early Adopter", "footnote": "", "description": "Released software with new features.", "available": true] as [String: Any]]
        case "update.available_versions":
            return [["train": "TrueNAS-27", "version": ["version": "27.0.1", "manifest": [String: Any](), "release_notes": "**Fixes** for replication and *faster* SMB browsing.",
                                                        "release_notes_url": "https://www.truenas.com/docs/"] as [String: Any]] as [String: Any]]
        case "update.run", "config.upload", "config.reset", "boot.scrub", "boot.attach", "boot.replace", "cronjob.run", "system.reboot", "system.shutdown",
             "tunable.create", "tunable.update", "tunable.delete", "systemdataset.update", "kmip.update":
            return startJob(seconds: 2)
        case "boot.environment.clone", "boot.environment.destroy", "boot.environment.keep", "boot.detach", "system.general.update", "system.general.checkin",
             "system.advanced.update", "system.advanced.update_gpu_pci_ids", "cronjob.create", "cronjob.update", "cronjob.delete", "initshutdownscript.create",
             "initshutdownscript.update", "initshutdownscript.delete", "system.ntpserver.create", "system.ntpserver.update", "system.ntpserver.delete":
            return ["id": 1]
        case "boot.set_scrub_interval": return firstArgument(params) ?? 7
        case "boot.get_state":
            return ["name": "boot-pool", "status": "ONLINE", "healthy": true, "size": 118 * gib, "allocated": 9 * gib, "scan": ["function": "SCRUB", "state": "FINISHED"],
                    "topology": ["data": [["type": "DISK", "name": "nvme0n1p3", "guid": "901", "status": "ONLINE", "disk": "nvme0n1", "children": [Any]()] as [String: Any]]]] as [String: Any]
        case "system.reboot.info": return ["boot_id": "demo", "reboot_required_reasons": [["code": "GPU", "reason": "Isolated GPUs were changed."]]] as [String: Any]
        case "system.general.config":
            return ["id": 1, "ui_certificate": 1, "ui_httpsport": 443, "ui_port": 80, "ui_httpsredirect": false, "ui_httpsprotocols": ["TLSv1.2", "TLSv1.3"], "ui_address": ["0.0.0.0"],
                    "ui_v6address": ["::"], "ui_allowlist": [String](), "ui_consolemsg": false, "kbdmap": "us", "timezone": "America/Los_Angeles", "usage_collection": true] as [String: Any]
        case "system.general.ui_certificate_choices": return ["1": "demo-cert"]
        case "system.general.ui_address_choices": return ["0.0.0.0": "0.0.0.0", "192.0.2.10": "192.0.2.10"]
        case "system.general.ui_v6address_choices": return ["::": "::"]
        case "system.general.timezone_choices": return ["America/Los_Angeles": "America/Los_Angeles", "Europe/Berlin": "Europe/Berlin", "UTC": "UTC"]
        case "system.general.kbdmap_choices": return ["us": "English (US)", "de": "German"]
        case "system.ntpserver.query":
            return (0...1).map { ["id": $0 + 1, "address": "\($0).pool.ntp.org", "burst": false, "iburst": true, "prefer": $0 == 0, "minpoll": 6, "maxpoll": 10] as [String: Any] }
        case "cronjob.query":
            return [["id": 1, "command": "/mnt/tank/scripts/cleanup.sh", "description": "Clean up downloads", "user": "root", "enabled": true, "stdout": true, "stderr": false,
                     "schedule": ["minute": "30", "hour": "3", "dom": "*", "month": "*", "dow": "*"]] as [String: Any]]
        case "initshutdownscript.query":
            return [["id": 1, "type": "COMMAND", "command": "echo ready", "script": "", "when": "POSTINIT", "enabled": true, "timeout": 10, "comment": "Say hello"] as [String: Any]]
        case "tunable.query":
            return [["id": 1, "type": "SYSCTL", "var": "net.core.somaxconn", "value": "4096", "orig_value": "128", "comment": "", "enabled": true] as [String: Any]]
        case "system.advanced.config":
            return ["id": 1, "autotune": false, "kdump_enabled": false, "boot_scrub": 7, "consolemenu": true, "debugkernel": false, "fqdn_syslog": false, "motd": "Welcome to TrueNAS",
                    "login_banner": "", "powerdaemon": false, "serialconsole": false, "serialport": "ttyS0", "serialspeed": "9600", "sed_user": "USER", "sysloglevel": "F_INFO",
                    "syslogservers": [["host": "log.example.com", "transport": "UDP", "tls_certificate": NSNull()] as [String: Any]], "syslog_audit": false,
                    "isolated_gpu_pci_ids": [String](), "kernel_extra_options": "", "nvidia": false] as [String: Any]
        case "system.advanced.serial_port_choices": return ["ttyS0": "ttyS0"]
        case "system.advanced.syslog_certificate_choices": return ["1": "demo-cert"]
        case "system.advanced.sed_global_password_is_set": return false
        case "system.advanced.get_gpu_pci_choices":
            return ["Demo Graphics [0000:01:00.0]": ["pci_slot": "0000:01:00.0", "uses_system_critical_devices": false, "critical_reason": NSNull()] as [String: Any],
                    "Built-in Graphics [0000:00:02.0]": ["pci_slot": "0000:00:02.0", "uses_system_critical_devices": true, "critical_reason": "The only display of the server."] as [String: Any]]
        case "systemdataset.config": return ["id": 1, "pool": "tank", "pool_set": true, "uuid": "demo", "basename": "tank/.system", "path": "/var/db/system"] as [String: Any]
        case "systemdataset.pool_choices": return ["tank": "tank", "boot-pool": "boot-pool"]
        case "service.update", "ftp.update", "ssh.update", "snmp.update", "ups.update", "mail.update", "alertservice.create", "alertservice.update", "alertservice.delete", "alertclasses.update": return ["id": 1]
        case "ssh.config":
            return ["id": 1, "bindiface": [String](), "tcpport": 22, "password_login_groups": [String](), "passwordauth": false, "kerberosauth": false, "tcpfwd": false, "compression": false,
                    "sftp_log_level": "", "sftp_log_facility": "", "weak_ciphers": [String](), "options": ""] as [String: Any]
        case "ssh.bindiface_choices": return ["enp1s0": "enp1s0", "enp2s0": "enp2s0"]
        case "ftp.config":
            return ["id": 1, "port": 21, "clients": 5, "ipconnections": 2, "loginattempt": 1, "timeout": 600, "timeout_notransfer": 300, "onlyanonymous": false, "anonpath": NSNull(), "onlylocal": true, "banner": "",
                    "filemask": "077", "dirmask": "022", "fxp": false, "resume": false, "defaultroot": true, "ident": false, "reversedns": false, "masqaddress": "", "passiveportsmin": 0, "passiveportsmax": 0,
                    "localuserbw": 0, "localuserdlbw": 0, "anonuserbw": 0, "anonuserdlbw": 0, "tls": false, "tls_policy": "on", "ssltls_certificate": NSNull(), "options": ""] as [String: Any]
        case "snmp.config":
            return ["id": 1, "location": "Office", "contact": "", "traps": false, "v3": false, "community": "public", "v3_username": "", "v3_authtype": "SHA", "v3_password": "", "v3_privproto": NSNull(),
                    "v3_privpassphrase": NSNull(), "loglevel": 3, "options": "", "zilstat": false] as [String: Any]
        case "ups.config":
            return ["id": 1, "powerdown": false, "rmonitor": false, "nocommwarntime": NSNull(), "remoteport": 3493, "shutdowntimer": 30, "hostsync": 15, "description": "", "driver": "", "extrausers": "", "identifier": "ups",
                    "mode": "MASTER", "monpwd": "", "monuser": "upsmon", "options": "", "optionsupsd": "", "port": "", "remotehost": "", "shutdown": "BATT", "shutdowncmd": NSNull(), "complete_identifier": "ups@localhost"] as [String: Any]
        case "ups.port_choices": return ["auto", "/dev/ttyS0"]
        case "ups.driver_choices": return ["usbhid-ups$APC Back-UPS": "APC ups 2 Back-UPS (USB)", "blazer_usb$Generic": "Generic ups 1 (USB)"]
        case "mail.config":
            return ["id": 1, "fromemail": "nas@example.com", "fromname": "Demo NAS", "outgoingserver": "smtp.example.com", "port": 587, "security": "TLS", "validate_certificate": true, "smtp": true, "user": "nas",
                    "pass": "demo", "oauth": [String: Any]()] as [String: Any]
        case "mail.send": return startJob(seconds: 1, result: true)
        case "alertservice.query":
            return [["id": 1, "name": "Family chat", "type__title": "Telegram", "level": "WARNING", "enabled": true, "attributes": ["type": "Telegram", "bot_token": "demo", "chat_ids": [1234567]] as [String: Any]] as [String: Any]]
        case "alertservice.test": return true
        case "alertclasses.config": return ["id": 1, "classes": ["CertificateExpired": ["level": "CRITICAL", "policy": "DAILY"]]] as [String: Any]
        case "alert.list_categories":
            return [["id": "CERTIFICATES", "title": "Certificates", "classes": [["id": "CertificateExpired", "title": "Certificate Has Expired", "level": "CRITICAL", "proactive_support": false] as [String: Any],
                                                                                ["id": "CertificateIsExpiring", "title": "Certificate Is Expiring", "level": "NOTICE", "proactive_support": false] as [String: Any]]] as [String: Any],
                    ["id": "STORAGE", "title": "Storage", "classes": [["id": "ZpoolCapacityWarning", "title": "Pool Space Usage Is Above 85%", "level": "WARNING", "proactive_support": true] as [String: Any]]] as [String: Any]]
        case "kmip.config":
            return ["id": 1, "enabled": false, "manage_sed_disks": false, "manage_zfs_keys": false, "certificate": NSNull(), "certificate_authority": NSNull(), "port": 5696, "server": NSNull(), "ssl_version": "PROTOCOL_TLSv1_2"] as [String: Any]

        case "alert.dismiss", "alert.restore":
            if let id = firstArgument(params) as? String {
                jobLock.withLock {
                    if method == "alert.dismiss" { dismissedAlerts.insert(id) } else { dismissedAlerts.remove(id) }
                }
            }
            return NSNull()
        case "alert.list":
            return [
                alert("a1", "CRITICAL", "Pool backup-pool is DEGRADED: one or more devices has been removed.", 2),
                alert("a2", "WARNING", "Certificate 'demo-cert' expires in 12 days.", 30),
                alert("a3", "INFO", "An update is available.", 72),
            ]

        case "system.version_short":
            return UserDefaults.standard.string(forKey: "demoScenario") == "old" ? "24.10.2" : "27.0.0"

        case "auth.me":
            let readOnly = UserDefaults.standard.string(forKey: "demoScenario") == "readonly"
            let roles = readOnly ? ["READONLY_ADMIN", "APPS_READ", "VM_READ"] : ["FULL_ADMIN"]
            return ["pw_name": readOnly ? "viewer" : "admin", "privilege": ["roles": roles]]

        case "boot.environment.query":
            return [["id": "27.0.0", "activated": true, "active": true, "created": date(300), "used_bytes": 3 * gib, "keep": true],
                    ["id": "25.10.3", "activated": false, "active": false, "created": date(4000), "used_bytes": 2 * gib]]

        case "pool.query":
            let pools = [pool(1, "tank", "ONLINE", size: 32 * tib, used: 19 * tib, disks: ["sda", "sdb", "sdc", "sdd"]),
                    pool(2, "backup-pool", "DEGRADED", size: 8 * tib, used: 7 * tib, disks: ["sde", "sdf"])]
            return pools.filter { pool in jobLock.withLock { !exportedPools.contains(pool["name"] as? String ?? "") } }

        case "disk.query":
            let locks = ["sdh": "LOCKED", "sdi": "UNINITIALIZED"]
            let names = ["sda", "sdb", "sdc", "sdd", "sde", "sdf", "sdg", "sdh", "sdi", "sdj"]
            let filter = (firstArgument(params) as? [[String]])?.first?.last
            return names.filter { filter == nil || $0 == filter }.map { name -> [String: Any] in
                let serial = "DEMO-\(name.uppercased())"
                var disk: [String: Any] = ["name": name, "serial": serial, "model": "Demo Disk 8TB", "size": 8 * tib]
                disk["identifier"] = "{serial}\(serial)"
                disk["description"] = ""
                disk["type"] = "HDD"
                disk["bus"] = "ATA"
                disk["rotationrate"] = 7200
                disk["hddstandby"] = "ALWAYS ON"
                disk["advpowermgmt"] = "DISABLED"
                disk["sed"] = locks[name] != nil
                disk["sed_status"] = locks[name]
                return disk
            }
        case "disk.details":
            let pools = ["sda": "tank", "sdb": "tank", "sdc": "tank", "sdd": "tank",
                         "sde": "backup-pool", "sdf": "backup-pool"]
            return ["used": pools.map { ["name": $0.key, "imported_zpool": $0.value] },
                    "unused": ["sdg", "sdh", "sdi", "sdj"].map {
                        ["name": $0, "identifier": "{serial}DEMO-\($0.uppercased())", "size": 8 * tib, "model": "Demo Disk 8TB",
                         "serial": "DEMO-\($0.uppercased())", "imported_zpool": NSNull(),
                         "exported_zpool": $0 == "sdj" ? "old-archive" as Any : NSNull()] as [String: Any]
                    }]
        case "disk.temperatures":
            return ["sda": 34, "sdb": 35, "sdc": 33, "sdd": 51, "sde": 38, "sdf": 37, "sdg": NSNull()] as [String: Any]

        case "pool.dataset.query":
            let media = dataset("tank/media", "tank", used: 12 * tib, children: [
                dataset("tank/media/a-very-long-dataset-name-used-to-check-truncation", "tank", used: 4 * tib)])
            return [dataset("tank", "tank", used: 19 * tib, children: [
                        media, dataset("tank/private", "tank", used: 800 * gib, encrypted: true, passphrase: true),
                        dataset("tank/work", "tank", used: 90 * gib, encrypted: true)]),
                    dataset("backup-pool", "backup-pool", used: 7 * tib)]

        case "pool.dataset.lock":
            if let id = firstArgument(params) as? String { jobLock.withLock { _ = lockedDatasets.insert(id) } }
            return startJob(seconds: 1, result: true)
        case "pool.dataset.unlock":
            guard let id = firstArgument(params) as? String else { return NSNull() }
            if (sentParams[method] ?? "").contains("wrong") {
                return startJob(seconds: 1, result: ["unlocked": [], "failed": [id: ["error": "Invalid Key", "skipped": []]]] as [String: Any])
            }
            jobLock.withLock { _ = lockedDatasets.remove(id) }
            return startJob(seconds: 1, result: ["unlocked": [id], "failed": [:]] as [String: Any])
        case "pool.dataset.change_key":
            return startJob(seconds: 1)
        case "pool.dataset.export_key":
            return startJob(seconds: 1, result: demoKey)

        case "pool.dataset.attachments":
            return [["type": "SMB Share", "service": "cifs", "attachments": ["media"]],
                    ["type": "Snapshot Task", "service": NSNull(), "attachments": ["tank/media"]]]
        case "pool.dataset.get_quota":
            return [["quota_type": "USER", "id": 0, "name": "root", "used_bytes": 4 * gib, "quota": 0, "obj_used": 120, "obj_quota": 0],
                    ["quota_type": "USER", "id": 3000, "name": "alex", "used_bytes": 420 * gib, "quota": 500 * gib,
                     "obj_used": 81_200, "obj_quota": 0],
                    ["quota_type": "USER", "id": 3071, "name": NSNull(), "used_bytes": 2 * gib, "quota": 0, "obj_used": 14, "obj_quota": 1000]]
        case "pool.snapshot.query":
            return (1...3).map { i in
                ["id": "tank/media@auto-\(i)", "dataset": "tank/media", "snapshot_name": "auto-\(i)",
                 "properties": ["creation": ["rawvalue": "\(Int(Date().timeIntervalSince1970) - i * 86_400)"],
                                "used": ["parsed": Int64(i) * gib], "referenced": ["parsed": 12 * tib]],
                 "holds": i == 1 ? ["truenas": Int(Date().timeIntervalSince1970)] : [:]] as [String: Any]
            }

        case "interface.query":
            // 27.0 does not report byte counters on interfaces.
            return [interface("enp1s0", up: true, address: "192.0.2.10"),
                    interface("enp2s0", up: false, address: nil)] + addedInterfaces.filter { _ in interfaceStage != .none || interfacesKept }
        case "interface.create", "interface.update", "interface.delete":
            if method == "interface.create", var new = firstArgument(params) as? [String: Any] {
                let name = new["name"] as? String ?? "br0"
                new.merge(interface(name, up: true, address: nil)) { mine, _ in mine }
                new["id"] = name
                new["name"] = name
                addedInterfaces = [new]
                interfacesKept = false
            }
            interfaceStage = .waiting
            return NSNull()
        case "interface.has_pending_changes":
            if case .testing(let until) = interfaceStage, until < Date() { interfaceStage = .none }
            return interfaceStage != .none
        case "interface.checkin_waiting":
            if case .testing(let until) = interfaceStage { return Int(until.timeIntervalSinceNow) }
            return NSNull()
        case "interface.network_config_to_be_removed":
            return sentParams["interface.save_network_config"] == nil ? ["ipv4gateway", "nameserver1"] : [String]()
        case "interface.save_network_config":
            return NSNull()
        case "interface.commit":
            interfaceStage = .testing(until: Date().addingTimeInterval(60))
            return NSNull()
        case "interface.checkin":
            interfaceStage = .none
            interfacesKept = true
            return NSNull()
        case "interface.rollback":
            interfaceStage = .none
            return NSNull()
        case "interface.bridge_members_choices", "interface.lag_ports_choices", "interface.vlan_parent_interface_choices":
            return ["enp1s0": "enp1s0", "enp2s0": "enp2s0"]
        case "network.configuration.activity_choices":
            return [["catalog", "TrueNAS Apps"], ["mail", "Mail"], ["update", "Update"]]
        case "network.configuration.update", "staticroute.create", "staticroute.update", "staticroute.delete":
            return ["id": 1]
        case "route.system_routes":
            return [["network": "0.0.0.0", "netmask": "0.0.0.0", "gateway": "192.0.2.1", "interface": "enp1s0", "flags": [String](), "table_id": 254, "scope": 0, "preferred_source": NSNull()] as [String: Any],
                    ["network": "192.0.2.0", "netmask": "255.255.255.0", "gateway": NSNull(), "interface": "enp1s0", "flags": [String](), "table_id": 254, "scope": 253, "preferred_source": "192.0.2.10"] as [String: Any]]
        case "ipmi.is_loaded":
            return true
        case "ipmi.lan.query":
            return [["channel": 1, "id": 1, "ip_address_source": "static", "ip_address": "192.0.2.9", "mac_address": "00:00:5e:00:53:09", "subnet_mask": "255.255.255.0",
                     "default_gateway_ip_address": "192.0.2.1", "vlan_id": NSNull(), "vlan_id_enable": false] as [String: Any]]
        case "ipmi.lan.update":
            return 1
        case "ipmi.chassis.info":
            return ["system_power": "on", "last_power_event": "ac-failed", "power_fault": "false", "drive_fault": "false", "chassis_identify_state": "off"]
        case "ipmi.chassis.identify":
            return NSNull()
        case "ipmi.sel.elist":
            return startJob(seconds: 1, result: [["id": "1", "date": "Dec-20-2026", "time": "04:12:09", "name": "PS2 Status", "type": "Power Supply",
                                                  "event_direction": "Assertion Event", "event": "Power Supply input lost"]])
        case "ipmi.sel.clear":
            return startJob(seconds: 1)
        case "network.configuration.config":
            // A DHCP server: nothing configured by hand, live values under `state`.
            return ["hostname": "demo-nas", "domain": "example.test", "ipv4gateway": "", "ipv6gateway": "",
                    "nameserver1": "", "nameserver2": "", "nameserver3": "", "httpproxy": "", "hosts": [String](), "domains": [String](),
                    "service_announcement": ["mdns": true, "wsd": true, "netbios": false], "activity": ["type": "DENY", "activities": [String]()] as [String: Any],
                    "state": ["ipv4gateway": "192.0.2.1", "ipv6gateway": "",
                              "nameserver1": "192.0.2.1", "nameserver2": "192.0.2.2", "nameserver3": ""]]
        case "staticroute.query":
            return [["id": 1, "destination": "198.51.100.0/24", "gateway": "192.0.2.254", "description": "Lab network"]]

        case "sharing.smb.query":
            return [smbShare(1, "media", comment: "Films and music", readOnly: true),
                    smbShare(2, "private", enabled: false)]
        case "sharing.smb.getacl":
            return ["share_name": "media", "share_acl": [
                ["ae_who_sid": "S-1-1-0", "ae_who_id": NSNull(), "ae_who_str": "everyone@", "ae_perm": "READ", "ae_type": "ALLOWED"] as [String: Any],
                ["ae_who_sid": "S-1-5-21-1-2-3-3000", "ae_who_id": ["id_type": "USER", "id": 3000] as [String: Any], "ae_who_str": "alex",
                 "ae_perm": "FULL", "ae_type": "ALLOWED"] as [String: Any]]] as [String: Any]
        case "smb.config":
            return ["id": 1, "netbiosname": "DEMO-NAS", "netbiosalias": [String](), "workgroup": "WORKGROUP", "description": "Demo server",
                    "minimum_protocol": "SMB2", "localmaster": true, "aapl_extensions": true, "admin_group": NSNull(), "guest": "nobody",
                    "ntlmv1_auth": false, "multichannel": false, "encryption": "DEFAULT", "bindip": [String]()] as [String: Any]
        case "smb.bindip_choices": return ["192.0.2.10": "192.0.2.10"]
        case "smb.status":
            let connection: [String: Any] = ["service": "media", "session_id": "1001"]
            return [["session_id": "1001", "username": "alex", "hostname": "192.0.2.50", "remote_machine": "192.0.2.50",
                     "session_dialect": "SMB3_11", "encryption": ["cipher": "", "degree": "none"], "share_connections": [connection]] as [String: Any]]
        case "filesystem.listdir":
            let folders = ["/mnt": ["backup-pool", "tank"], "/mnt/tank": ["media", "private"], "/mnt/tank/media": ["films", "music"]]
            if String(data: params ?? Data(), encoding: .utf8)?.contains("\"FILE\"") == true {
                return firstArgument(params) as? String == "/mnt/tank/media" ? [["name": "installer.iso", "type": "FILE"]] : []
            }
            let here = firstArgument(params) as? String ?? ""
            let files = here == "/mnt/tank/media" ? [["name": "installer.iso", "type": "FILE", "size": 734_003_200, "mode": 0o100644, "uid": 1000, "gid": 1000, "acl": false],
                                                     ["name": ".hidden", "type": "FILE", "size": 12, "mode": 0o100600, "uid": 0, "gid": 0, "acl": false]] as [[String: Any]] : []
            let isFiltered = String(data: params ?? Data(), encoding: .utf8)?.contains("DIRECTORY") == true
            return (folders[here] ?? []).map { ["name": $0, "type": "DIRECTORY", "size": 4096, "mode": 0o040755] as [String: Any] } + (isFiltered ? [] : files)
        case "filesystem.put": return startJob(seconds: 1)
        case "sharing.nfs.query":
            let export: [String: Any] = [
                "id": 1, "path": "/mnt/tank/media", "aliases": [String](), "comment": "", "networks": ["192.0.2.0/24"], "hosts": [String](),
                "ro": false, "maproot_user": NSNull(), "maproot_group": NSNull(), "mapall_user": "alex", "mapall_group": NSNull(),
                "security": [String](), "enabled": true, "locked": false, "expose_snapshots": false]
            return [export]
        case "nfs.config":
            let config: [String: Any] = [
                "id": 1, "servers": NSNull(), "allow_nonroot": false, "protocols": ["NFSV3", "NFSV4"], "v4_krb": false, "v4_domain": "",
                "bindip": [String](), "mountd_port": NSNull(), "rpcstatd_port": NSNull(), "rpclockd_port": NSNull(), "mountd_log": true,
                "statd_lockd_log": false, "userd_manage_gids": false, "rdma": false]
            return config
        case "nfs.bindip_choices": return ["192.0.2.10": "192.0.2.10"]
        case "nfs.get_nfs3_clients": return [["ip": "192.0.2.60", "export": "/mnt/tank/media"]]
        case "nfs.get_nfs4_clients":
            return [["id": "4", "info": ["address": "192.0.2.61:871", "name": "Linux NFSv4.2 player"], "states": [String]()] as [String: Any]]
        case "iscsi.target.query":
            let group: [String: Any] = ["portal": 1, "initiator": 1, "authmethod": "CHAP", "auth": 1]
            return [["id": 1, "name": "vmstore", "alias": "VM storage", "mode": "ISCSI", "groups": [group], "auth_networks": [String]()] as [String: Any]]
        case "iscsi.extent.query":
            func extent(_ id: Int, _ name: String) -> [String: Any] {
                ["id": id, "name": name, "type": "DISK", "disk": "zvol/tank/\(name)", "path": "zvol/tank/\(name)", "filesize": "0", "enabled": true,
                 "blocksize": 512, "rpm": "SSD", "ro": false, "comment": "", "serial": "10983c4500f\(id)", "locked": false]
            }
            return [extent(1, "vmstore"), extent(2, "spare-disk")]
        case "iscsi.targetextent.query": return [["id": 1, "target": 1, "extent": 1, "lunid": 0]]
        case "iscsi.portal.query":
            return [["id": 1, "tag": 1, "comment": "Main", "listen": [["ip": "0.0.0.0", "port": 3260] as [String: Any]]] as [String: Any]]
        case "iscsi.initiator.query":
            return [["id": 1, "comment": "Hypervisors", "initiators": ["iqn.1993-08.org.example:host1"]] as [String: Any]]
        case "iscsi.auth.query":
            return [["id": 1, "tag": 1, "user": "hypervisor", "secret": "demo-password", "peeruser": "", "peersecret": "", "discovery_auth": "NONE"] as [String: Any]]
        case "iscsi.global.config":
            return ["id": 1, "basename": "iqn.2005-10.org.freenas.ctl", "isns_servers": [String](), "listen_port": 3260,
                    "pool_avail_threshold": NSNull(), "alua": false, "iser": false] as [String: Any]
        case "sharing.webshare.query":
            return [["id": 1, "name": "documents", "path": "/mnt/tank/documents", "enabled": true, "is_home_base": false, "locked": false] as [String: Any]]
        case "webshare.config":
            return ["id": 1, "bindip": [String](), "search": true, "passkey": "ENABLED", "groups": [String](), "mcp_enabled": false,
                    "mcp_allowed_groups": [String](), "mcp_allow_write": false] as [String: Any]
        case "webshare.bindip_choices": return ["192.0.2.10": "192.0.2.10"]
        case "truesearch.query":
            return [["path": "/mnt/tank/documents/report.pdf", "name": "report.pdf", "type": "FILE", "size": 482_133] as [String: Any]]
        case "sharing.s3.query":
            let grant: [String: Any] = ["principal_type": "USER", "xid": 3000, "access": "READONLY", "name": "alex"]
            return [["id": 1, "name": "backups", "dataset": "tank/backups", "layout": "BUCKET", "enabled": true, "owner": "alex", "owner_uid": 3000,
                     "grants": [grant], "permissions_model": "S3", "versioning": "ENABLED", "object_lock": false, "object_lock_default_mode": NSNull(),
                     "object_lock_default_days": NSNull(), "locked": false] as [String: Any]]
        case "s3.accesskey.query": return [Self.s3Key]
        case "s3.accesskey.create", "s3.accesskey.update":
            return Self.s3Key.merging(["secret": "demo-secret-not-real"]) { $1 }
        case "s3.config":
            return ["id": 1, "listeners": [["address": "0.0.0.0", "port": 9000, "tls": true] as [String: Any]], "servers": 1, "certificate": NSNull(), "region": "",
                    "log_level": "NOTICE", "global_grants": [[String: Any]](), "managed_root_dataset": "tank/s3"] as [String: Any]
        case "s3.bindip_choices": return ["0.0.0.0": "0.0.0.0", "192.0.2.10": "192.0.2.10"]
        case "nvmet.subsys.query": return [Self.nvmeSubsystem]
        case "nvmet.namespace.query":
            return [["id": 1, "nsid": 1, "subsys": Self.nvmeSubsystem, "device_type": "ZVOL", "device_path": "zvol/tank/vm-disks", "filesize": NSNull(),
                     "enabled": true, "locked": false] as [String: Any]]
        case "nvmet.port.query": return [Self.nvmePort(1, "0.0.0.0"), Self.nvmePort(2, "192.0.2.10")]
        case "nvmet.port_subsys.query": return [["id": 1, "port": Self.nvmePort(1, "0.0.0.0"), "subsys": Self.nvmeSubsystem] as [String: Any]]
        case "nvmet.host.query": return [Self.nvmeHost]
        case "nvmet.host_subsys.query": return [["id": 1, "host": Self.nvmeHost, "subsys": Self.nvmeSubsystem] as [String: Any]]
        case "nvmet.host.generate_key": return "DHHC-1:01:ZGVtby1vbmx5LW5vdC1hLXJlYWwta2V5LTAwMDAwMDAwMDAwMA==:"
        case "nvmet.port.transport_address_choices": return ["0.0.0.0": "0.0.0.0", "192.0.2.10": "192.0.2.10"]
        case "nvmet.global.config":
            return ["id": 1, "basenqn": "nqn.2011-06.com.truenas", "kernel": true, "ana": false, "rdma": false, "xport_referral": true] as [String: Any]
        case "nvmet.global.sessions":
            return [["host_traddr": "192.0.2.80", "hostnqn": "nqn.2014-08.org.nvmexpress:uuid:demo-host", "subsys_id": 1, "port_id": 1, "ctrl": 1] as [String: Any]]
        case "iscsi.global.sessions":
            return [["initiator": "iqn.1993-08.org.example:host1", "initiator_addr": "192.0.2.70", "initiator_alias": "host1",
                     "target": "iqn.2005-10.org.freenas.ctl:vmstore"]]
        case "iscsi.portal.listen_ip_choices": return ["0.0.0.0": "0.0.0.0", "::": "::", "192.0.2.10": "192.0.2.10"]
        case "iscsi.extent.disk_choices": return ["zvol/tank/unused": "tank/unused (100G)"]
        case "iscsi.extent.create", "iscsi.portal.create", "iscsi.initiator.create", "iscsi.target.create": return ["id": 9]

        case "pool.snapshottask.query":
            let task: [String: Any] = [
                "id": 1, "dataset": "tank/media", "recursive": true, "exclude": [String](), "lifetime_value": 30, "lifetime_unit": "DAY",
                "naming_schema": "auto-%Y-%m-%d_%H-%M", "allow_empty": true, "enabled": true, "vmware_sync": false, "state": ["state": "PENDING"],
                "schedule": schedule("2", "0").merging(["begin": "00:00", "end": "23:59"]) { $1 }]
            return wantsOne(params) ? task : [task]
        case "pool.snapshottask.update_will_change_retention_for", "pool.snapshottask.delete_will_change_retention_for":
            return ["tank/media": ["auto-1", "auto-2"]]
        case "keychaincredential.query":
            return [["id": 1, "name": "Backup key", "type": "SSH_KEY_PAIR", "attributes": ["private_key": "demo", "public_key": demoHostKey] as [String: Any]] as [String: Any],
                    ["id": 2, "name": "Backup server", "type": "SSH_CREDENTIALS",
                     "attributes": ["host": "backup.example.test", "port": 22, "username": "root", "private_key": 1, "remote_host_key": demoHostKey,
                                    "connect_timeout": 10] as [String: Any]] as [String: Any]]
        case "keychaincredential.used_by": return [["title": "Replication task Offsite copy", "unbind_method": "disable"]]
        case "keychaincredential.remote_ssh_host_key_scan": return demoHostKey
        case "keychaincredential.generate_ssh_key_pair": return ["private_key": "demo", "public_key": demoHostKey]
        case "vmware.query":
            return [["id": 1, "hostname": "esxi.example.test", "username": "root", "password": "demo-only", "datastore": "vms", "filesystem": "tank/media",
                     "state": ["state": "SUCCESS"]] as [String: Any]]
        case "vmware.match_datastores_with_datasets":
            return ["datastores": [["name": "vms", "description": "", "filesystems": ["tank/media"]] as [String: Any]],
                    "filesystems": [["type": "FILESYSTEM", "name": "tank/media", "description": ""]]] as [String: Any]
        case "replication.query":
            let task: [String: Any] = [
                "id": 1, "name": "Offsite copy", "source_datasets": ["tank/media"], "target_dataset": "backup-pool/media", "direction": "PUSH", "transport": "SSH",
                "ssh_credentials": ["id": 2, "name": "Backup server"], "sudo": false, "recursive": true, "exclude": [String](), "properties": true, "replicate": false,
                "encryption": false, "periodic_snapshot_tasks": [["id": 1, "dataset": "tank/media"]], "naming_schema": [String](), "also_include_naming_schema": [String](),
                "auto": true, "schedule": NSNull(), "retention_policy": "SOURCE", "readonly": "SET", "allow_from_scratch": false, "enabled": true, "retries": 5,
                "has_encrypted_dataset_keys": false, "job": ["progress": ["percent": 42, "description": "Sending snapshot 3 of 7"]],
                "state": ["state": "RUNNING", "datetime": date(0.1)]]
            return wantsOne(params) ? task : [task]
        case "replication.list_datasets": return ["vault", "vault/backups"]
        case "cloudsync.query":
            let task: [String: Any] = [
                "id": 1, "description": "Photos to cloud", "direction": "PUSH", "transfer_mode": "COPY", "path": "/mnt/tank/media", "snapshot": false,
                "credentials": ["id": 1, "name": "Demo bucket", "provider": ["type": "S3"]], "attributes": ["bucket": "photos", "folder": "nas"], "exclude": [String](),
                "encryption": false, "filename_encryption": false, "encryption_password": "", "encryption_salt": "", "transfers": NSNull(), "enabled": true,
                "schedule": schedule("3", "30"), "locked": false, "job": ["state": "FAILED", "time_started": date(20)]]
            return wantsOne(params) ? task : [task]
        case "cloudsync.credentials.query":
            return [["id": 1, "name": "Demo bucket", "provider": ["type": "S3", "access_key_id": "demo", "secret_access_key": "demo", "endpoint": "", "region": ""]] as [String: Any],
                    ["id": 2, "name": "Storj", "provider": ["type": "STORJ_IX", "access_key_id": "demo", "secret_access_key": "demo"]] as [String: Any]]
        case "cloudsync.credentials.verify": return ["valid": true]
        case "cloudsync.providers":
            func provider(_ name: String, _ title: String, buckets: Bool, _ schema: [String] = []) -> [String: Any] {
                ["name": name, "title": title, "credentials_oauth": NSNull(), "buckets": buckets, "bucket_title": buckets ? "Bucket" : NSNull(),
                 "task_schema": schema.map { ["property": $0] }]
            }
            return [provider("S3", "Amazon S3", buckets: true, ["storage_class", "encryption"]), provider("STORJ_IX", "Storj", buckets: true),
                    provider("B2", "Backblaze B2", buckets: true), provider("DROPBOX", "Dropbox", buckets: false), provider("SFTP", "SFTP", buckets: false)]
        case "cloudsync.list_buckets": return [["Name": "photos", "Path": "photos", "IsDir": true, "Enabled": true] as [String: Any]]
        case "cloudsync.list_directory": return [["Name": "nas", "Path": "nas", "IsDir": true] as [String: Any], ["Name": "a.jpg", "Path": "a.jpg", "IsDir": false]]
        case "cloud_backup.query":
            let task: [String: Any] = [
                "id": 1, "description": "Documents", "path": "/mnt/tank/private", "credentials": ["id": 2, "name": "Storj"], "attributes": ["bucket": "backups", "folder": "nas"],
                "schedule": schedule("4", "0"), "snapshot": true, "exclude": [String](), "enabled": true, "password": "demo-only", "keep_last": 7,
                "transfer_setting": "DEFAULT", "absolute_paths": false, "locked": false, "job": ["state": "SUCCESS", "time_started": date(8)]]
            return wantsOne(params) ? task : [task]
        case "cloud_backup.list_snapshots":
            return [["id": "a1b2c3", "hostname": "demo-nas", "time": date(8), "paths": ["/"]] as [String: Any],
                    ["id": "d4e5f6", "hostname": "demo-nas", "time": date(32), "paths": ["/"]] as [String: Any]]
        case "cloud_backup.list_snapshot_directory":
            return [["name": "Letters", "path": "/Letters", "type": "dir", "size": NSNull()] as [String: Any], ["name": "taxes.pdf", "path": "/taxes.pdf", "type": "file", "size": 90_000]]
        case "cloud_backup.sync", "cloud_backup.restore", "cloud_backup.delete_snapshot": return startJob(seconds: 1)
        case "rsynctask.query":
            let task: [String: Any] = [
                "id": 1, "path": "/mnt/tank/private", "dataset": "tank/private", "relative_path": "", "user": "admin", "mode": "SSH", "desc": "",
                "remotehost": "backup.example.test", "remoteport": 22, "remotemodule": NSNull(), "ssh_credentials": NSNull(),
                "remotepath": "/srv/backup", "direction": "PUSH", "enabled": false, "recursive": true, "times": true, "compress": true, "archive": false,
                "delete": false, "quiet": false, "preserveperm": false, "preserveattr": false, "delayupdates": true, "extra": [String](), "locked": false,
                "schedule": schedule("1", "15", dow: "7"), "job": ["state": "SUCCESS", "time_started": date(100)]]
            return wantsOne(params) ? task : [task]
        case "pool.scrub.query":
            return [["id": 1, "pool": 1, "pool_name": "tank", "enabled": true, "threshold": 35, "schedule": schedule("00", "00", dow: "7")]]

        case "service.query":
            let services = [("cifs", true), ("nfs", true), ("ssh", true), ("ftp", false), ("snmp", false), ("ups", false)]
            return services.enumerated().map { i, s in
                ["id": i + 1, "service": s.0, "state": s.1 ? "RUNNING" : "STOPPED", "enable": s.1] as [String: Any]
            }
        case "vm.query":
            func machine(_ id: Int, _ name: String, _ about: String, cores: Int, memory: Int, state: String, devices: [[String: Any]]) -> [String: Any] {
                ["id": id, "name": name, "description": about, "vcpus": 1, "cores": cores, "threads": 1, "memory": memory, "min_memory": NSNull(), "cpu_mode": "HOST-MODEL", "cpu_model": NSNull(),
                 "bootloader": "UEFI", "autostart": id == 1, "time": "UTC", "shutdown_timeout": 90, "cpuset": NSNull(), "nodeset": NSNull(), "pin_vcpus": false, "suspend_on_snapshot": false,
                 "hide_from_msr": false, "ensure_display_device": true, "hyperv_enlightenments": false, "trusted_platform_module": false, "command_line_args": "", "display_available": true,
                 "devices": devices, "status": ["state": state, "pid": state == "RUNNING" ? 4242 : NSNull(), "domain_state": state] as [String: Any]]
            }
            func device(_ id: Int, _ vm: Int, _ attributes: [String: Any]) -> [String: Any] { ["id": id, "vm": vm, "order": 1000 + id, "attributes": attributes] }
            return [machine(1, "homeassistant", "Home automation", cores: 2, memory: 4096, state: "RUNNING", devices: [
                        device(1, 1, ["dtype": "DISK", "path": "/dev/zvol/tank/vms/homeassistant", "type": "VIRTIO", "iotype": "THREADS", "serial": "A1B2C3"]),
                        device(2, 1, ["dtype": "NIC", "type": "VIRTIO", "nic_attach": "br0", "mac": "00:a0:98:12:34:56", "trust_guest_rx_filters": false]),
                        device(3, 1, ["dtype": "DISPLAY", "type": "SPICE", "resolution": "1024x768", "bind": "0.0.0.0", "port": 5900, "web_port": 5901, "password": "demo", "web": true, "wait": false])]),
                    machine(2, "windows_test", "", cores: 4, memory: 8192, state: "STOPPED", devices: [
                        device(4, 2, ["dtype": "DISK", "path": "/dev/zvol/tank/vms/windows", "type": "AHCI", "iotype": "THREADS", "serial": NSNull()]),
                        device(5, 2, ["dtype": "CDROM", "path": "/mnt/tank/media/installer.iso"])])]
        case "vm.create": return ["id": 3]
        case "vm.device.disk_choices": return ["/dev/zvol/tank/vms/spare": "tank/vms/spare"]
        case "vm.device.nic_attach_choices", "container.device.nic_attach_choices": return ["BRIDGE": ["br0"], "MACVLAN": ["enp1s0"]]
        case "vm.device.bind_choices": return ["0.0.0.0": "0.0.0.0", "192.0.2.10": "192.0.2.10"]
        case "vm.device.passthrough_device_choices":
            return ["pci_0000_01_00_0": ["description": "0000:01:00.0 Demo network card", "available": true, "critical": false] as [String: Any],
                    "pci_0000_00_1f_0": ["description": "0000:00:1f.0 Chipset", "available": true, "critical": true] as [String: Any]]
        case "vm.device.usb_passthrough_choices", "container.device.usb_choices":
            return ["usb_1_2": ["capability": ["vendor": "Demo", "product": "Zigbee stick"], "available": true, "description": ""] as [String: Any]]
        case "container.device.gpu_choices": return ["0000:02:00.0": "INTEL"]
        case "vm.get_display_web_uri": return ["error": NSNull(), "uri": "https://demo-nas/vm/display/3/spice_auto.html"] as [String: Any]
        case "core.download": return [1, "/_download/1?auth_token=demo"] as [Any]
        case "container.query":
            func item(_ id: Int, _ name: String, _ about: String, memory: Any, running: Bool, devices: [[String: Any]]) -> [String: Any] {
                ["id": id, "name": name, "description": about, "memory": memory, "autostart": running, "cpuset": NSNull(), "time": "LOCAL", "shutdown_timeout": 90, "dataset": "tank/.truenas_containers/containers/\(name)",
                 "init": "/sbin/init", "initdir": NSNull(), "inituser": NSNull(), "initgroup": NSNull(), "idmap": ["type": "DEFAULT"], "capabilities_policy": "DEFAULT", "capabilities_state": [String: Bool](),
                 "devices": devices, "status": ["state": running ? "RUNNING" : "STOPPED", "pid": running ? 5150 : NSNull(), "domain_state": NSNull()] as [String: Any]]
            }
            return [item(1, "pihole", "DNS filter", memory: 512, running: true, devices: [
                        ["id": 1, "container": 1, "attributes": ["dtype": "NIC", "type": "VIRTIO", "nic_attach": "br0", "mac": "00:a0:98:65:43:21", "trust_guest_rx_filters": false] as [String: Any]],
                        ["id": 2, "container": 1, "attributes": ["dtype": "FILESYSTEM", "source": "/mnt/tank/media", "target": "/media"]]]),
                    item(2, "build-box", "", memory: NSNull(), running: false, devices: [])]
        case "container.create", "container.delete", "container.stop", "container.migrate": return startJob(seconds: 1)
        case "container.pool_choices": return ["tank": "tank", "backup-pool": "backup-pool"]
        case "container.image.query_registry":
            return ["alpine:3.22:amd64:default", "debian:trixie:amd64:default", "debian:trixie:arm64:default", "ubuntu:noble:amd64:cloud"].map { ["name": $0, "versions": [["version": "20261220_05:24"], ["version": "20261221_05:24"]]] as [String: Any] }
        case "lxc.config": return ["id": 1, "preferred_pool": "tank", "bridge": NSNull(), "v4_network": "172.200.0.0/24", "v6_network": "fd42::/64"] as [String: Any]
        case "lxc.bridge_choices": return ["[AUTO]": "Automatic", "br0": "br0"]
        case "app.query":
            if wantsOne(params) { return app("jellyfin", "RUNNING", update: true).merging(["version_details": ["schema": appSchema]]) { $1 } }
            return [app("jellyfin", "RUNNING", update: true), app("nextcloud", "STOPPED"), app("immich", "DEPLOYING"),
                    app("paperless", "CRASHED")]
        case "app.config":
            return ["TZ": "Etc/UTC", "player": ["title": "Living room", "password": "", "secret": "kept"], "network": ["mode": "published", "port": 30013],
                    "storage": [["path": "/mnt/tank/media", "read_only": true] as [String: Any]], "ix_context": ["app_name": "jellyfin"]] as [String: Any]
        case "app.available":
            func item(_ name: String, _ title: String, _ about: String, _ category: String, _ rank: Int, installed: Bool = false) -> [String: Any] {
                ["name": name, "title": title, "description": about, "train": "community", "icon_url": NSNull(), "categories": [category], "tags": [category], "latest_app_version": "1.5.0",
                 "installed": installed, "recommended": false, "popularity_rank": rank, "home": "https://example.test", "healthy": true]
            }
            return [item("jellyfin", "Jellyfin", "Streams your films and music.", "media", 1, installed: true), item("nextcloud", "Nextcloud", "Files, calendars and contacts.", "productivity", 2, installed: true),
                    item("home-assistant", "Home Assistant", "Runs a smart home.", "home-automation", 3), item("syncthing", "Syncthing", "Keeps folders in step between devices.", "storage", 4)]
        case "catalog.get_app_details":
            return ["versions": ["1.9.0": ["version": "1.9.0", "human_version": "1.4.0_1.9.0", "healthy": true, "supported": true, "schema": appSchema] as [String: Any],
                                 "1.10.0": ["version": "1.10.0", "human_version": "1.5.0_1.10.0", "healthy": true, "supported": true, "schema": appSchema] as [String: Any]]]
        case "app.upgrade_summary":
            return ["latest_version": "1.10.0", "latest_human_version": "1.5.0_1.10.0", "upgrade_version": "1.10.0", "upgrade_human_version": "1.5.0_1.10.0",
                    "changelog": "**1.5.0**\n- Faster scanning\n- Fixes for subtitles", "available_versions_for_upgrade": [["version": "1.10.0", "human_version": "1.5.0_1.10.0"]]] as [String: Any]
        case "app.rollback_versions": return ["1.9.0", "1.8.2"]
        case "app.create", "app.update", "app.upgrade", "app.rollback", "app.delete", "app.convert_to_custom", "app.image.pull", "catalog.sync", "docker.update": return startJob(seconds: 1)
        case "app.image.query":
            return [["id": "sha256:1", "repo_tags": ["jellyfin/jellyfin:1.4.2"], "size": 1_200_000_000, "dangling": false, "update_available": true] as [String: Any],
                    ["id": "sha256:2", "repo_tags": [String](), "size": 340_000_000, "dangling": true, "update_available": false] as [String: Any]]
        case "app.registry.query":
            return [["id": 1, "name": "Docker Hub", "description": NSNull(), "username": "demo", "password": "demo", "uri": "https://index.docker.io/v1/"] as [String: Any]]
        case "docker.config": return ["id": 1, "enable_image_updates": true, "pool": "tank", "dataset": "tank/ix-apps", "nvidia": false, "address_pools": [Any](), "cidr_v6": "fdd0::/64"] as [String: Any]
        case "docker.status": return ["status": "RUNNING", "description": "Application(s) are currently running"]

        case "user.query":
            func user(_ id: Int, _ uid: Int, _ name: String, _ full: String, group: Int, groups: [Int], roles: [String], more: [String: Any] = [:]) -> [String: Any] {
                ["id": id, "uid": uid, "username": name, "full_name": full, "email": NSNull(), "shell": "/usr/bin/zsh", "home": "/var/empty", "locked": false,
                 "group": ["id": group, "bsdgrp_group": name] as [String: Any], "groups": groups, "roles": roles, "builtin": false, "immutable": false, "local": true,
                 "smb": true, "password_disabled": false, "ssh_password_enabled": false, "sshpubkey": NSNull(), "sudo_commands": [String](),
                 "sudo_commands_nopasswd": [String](), "twofactor_auth_configured": false, "webshare": false].merging(more) { $1 }
            }
            return [user(1, 0, "root", "root", group: 1, groups: [], roles: ["FULL_ADMIN"], more: ["builtin": true, "immutable": true, "home": "/root", "smb": false]),
                    user(70, 950, "admin", "Administrator", group: 41, groups: [40], roles: ["FULL_ADMIN"]),
                    user(71, 3000, "alex", "Alex Example", group: 71, groups: [], roles: [],
                         more: ["email": "alex@example.test", "home": "/mnt/tank/home/alex", "shell": "/usr/bin/bash", "sudo_commands": ["ALL"], "twofactor_auth_configured": true])]
        case "group.query":
            func group(_ id: Int, _ gid: Int, _ name: String, users: [Int], roles: [String] = [], builtin: Bool = false) -> [String: Any] {
                ["id": id, "gid": gid, "group": name, "name": name, "users": users, "roles": roles, "builtin": builtin, "immutable": builtin, "local": true,
                 "smb": !builtin, "sudo_commands": [String](), "sudo_commands_nopasswd": [String]()]
            }
            return [group(1, 0, "root", users: [], builtin: true), group(40, 544, "builtin_administrators", users: [70], roles: ["FULL_ADMIN"], builtin: true),
                    group(41, 950, "admin", users: []), group(71, 3000, "family", users: [])]
        case "user.shell_choices":
            return ["/usr/bin/bash": "bash", "/usr/bin/zsh": "zsh", "/usr/sbin/nologin": "nologin"]
        case "user.renew_2fa_secret":
            return ["twofactor_config": ["provisioning_uri": "otpauth://totp/demo:alex?secret=DEMOSECRETONLY&issuer=Demo", "secret_configured": true,
                                         "interval": 30, "otp_digits": 6] as [String: Any]]
        case "directoryservices.config":
            // Joined once the join form has been sent.
            guard isInDirectory else {
                return ["id": 1, "service_type": NSNull(), "credential": NSNull(), "enable": false, "enable_account_cache": true, "enable_dns_updates": true,
                        "timeout": 10, "kerberos_realm": NSNull(), "configuration": NSNull()] as [String: Any]
            }
            return ["id": 1, "service_type": "ACTIVEDIRECTORY", "credential": ["credential_type": "KERBEROS_PRINCIPAL", "principal": "DEMO-NAS$@EXAMPLE.TEST"],
                    "enable": true, "enable_account_cache": true, "enable_dns_updates": true, "timeout": 10, "kerberos_realm": "EXAMPLE.TEST",
                    "configuration": ["service_type": "ACTIVEDIRECTORY", "domain": "example.test", "hostname": "demo-nas", "use_default_domain": false] as [String: Any]] as [String: Any]
        case "directoryservices.status":
            return ["type": isInDirectory ? "ACTIVEDIRECTORY" : NSNull(), "status": isInDirectory ? "HEALTHY" : "DISABLED", "status_msg": NSNull()] as [String: Any]
        case "directoryservices.certificate_choices": return ["demo-cert": "demo-cert"]
        case "directoryservices.update", "directoryservices.leave", "directoryservices.cache_refresh", "idmap.clear_idmap_cache":
            return startJob(seconds: 1)
        case "kerberos.realm.query":
            return [["id": 1, "realm": "EXAMPLE.TEST", "primary_kdc": NSNull(), "kdc": [String](), "admin_server": [String](), "kpasswd_server": [String]()] as [String: Any]]
        case "kerberos.keytab.query": return [Any]()
        case "kerberos.config": return ["id": 1, "appdefaults_aux": "", "libdefaults_aux": ""] as [String: Any]
        case "privilege.query":
            let admins: [String: Any] = ["gid": 544, "sid": NSNull(), "group": "builtin_administrators"]
            return [["id": 1, "builtin_name": "LOCAL_ADMINISTRATOR", "name": "Local Administrator", "local_groups": [admins], "ds_groups": [Any](),
                     "roles": ["FULL_ADMIN"], "web_shell": true] as [String: Any],
                    ["id": 4, "builtin_name": NSNull(), "name": "Share managers", "local_groups": [["gid": 3000, "sid": NSNull(), "group": "family"] as [String: Any]],
                     "ds_groups": [Any](), "roles": ["SHARING_ADMIN"], "web_shell": false] as [String: Any]]
        case "privilege.roles":
            return [("FULL_ADMIN", false), ("READONLY_ADMIN", false), ("SHARING_ADMIN", false), ("SHARING_SMB_WRITE", true)].map {
                ["name": $0.0, "title": $0.0, "includes": [String](), "builtin": $0.1] as [String: Any]
            }
        case "api_key.query": return [Self.apiKey]
        case "api_key.create", "api_key.update": return Self.apiKey.merging(["key": "7-demo-key-not-real"]) { $1 }
        case "certificate.query":
            let pem = "-----BEGIN DEMO-----\nnot a real one\n-----END DEMO-----\n"
            let certificate: [String: Any] = ["id": 1, "name": "demo-cert", "common": "demo-nas.example.test", "issuer": "Demo CA", "cert_type_CSR": false, "acme": NSNull(), "digest_algorithm": "SHA256",
                     "san": ["DNS:demo-nas.example.test"], "key_type": "RSA", "key_length": 2048, "certificate": pem, "privatekey": pem, "add_to_trusted_store": false, "fingerprint": "AA:BB:CC:DD",
                     "from": certificateDate(daysFromNow: -78), "until": certificateDate(daysFromNow: 12)]
            let request: [String: Any] = ["id": 2, "name": "demo-request", "common": "nas.example.test", "issuer": NSNull(), "cert_type_CSR": true, "acme": NSNull(), "digest_algorithm": "SHA256",
                     "san": ["files.example.test"], "key_type": "EC", "key_length": 384, "CSR": pem, "privatekey": pem, "add_to_trusted_store": false, "from": NSNull(), "until": NSNull()]
            return wantsOne(params) ? certificate : [certificate, request]
        case "certificate.create", "certificate.update", "certificate.delete": return startJob(seconds: 1)
        case "certificate.country_choices": return ["US": "United States", "DE": "Germany"]
        case "certificate.ec_curve_choices": return ["SECP256R1": "SECP256R1", "SECP384R1": "SECP384R1"]
        case "certificate.acme_server_choices":
            return ["https://acme-v02.api.letsencrypt.org/directory": "Let's Encrypt Production Directory", "https://acme-staging-v02.api.letsencrypt.org/directory": "Let's Encrypt Staging Directory"]
        case "acme.dns.authenticator.query": return [["id": 1, "name": "Our domains", "attributes": ["authenticator": "cloudflare", "api_token": "demo"]] as [String: Any]]
        case "audit.query":
            let options = (firstArgument(params) as? [String: Any])?["query-options"] as? [String: Any]
            let offset = options?["offset"] as? Int ?? 0, limit = options?["limit"] as? Int ?? 100
            guard offset < 120 else { return [Any]() }
            return (offset + 1...min(offset + limit, 120)).map { i in
                ["audit_id": "audit-\(i)", "timestamp": date(Double(i)), "username": "alex", "service": "MIDDLEWARE", "event_data": ["credentials": "LOGIN_PASSWORD", "error": NSNull()] as [String: Any],
                 "event": i % 4 == 0 ? "METHOD_CALL" : "AUTHENTICATION", "success": i != 3, "address": "192.0.2.50"] as [String: Any]
            }
        case "audit.config": return ["id": 1, "retention": 7, "reservation": 0, "quota": 0, "quota_fill_warning": 75, "quota_fill_critical": 95, "space": ["used": 40_000_000]] as [String: Any]
        case "audit.export": return startJob(seconds: 1, result: "/audit/reports/alex/demo.csv.tar.gz")
        case "reporting.graphs":
            return [["name": "cpu", "title": "CPU Usage", "vertical_label": "%CPU", "identifiers": NSNull()], ["name": "processes", "title": "System Active Processes", "vertical_label": "Processes", "identifiers": NSNull()],
                    ["name": "disk", "title": "Disk I/O ({identifier})", "vertical_label": "Kibibytes/s", "identifiers": ["sda | Type: HDD | Model: Demo", "sdb | Type: HDD | Model: Demo"]],
                    ["name": "upsvoltage", "title": "UPS Voltage", "vertical_label": "Volts", "identifiers": [String]()]] as [[String: Any]]
        case "reporting.exporters.query":
            return [["id": 1, "name": "Graphite", "enabled": true, "attributes": ["exporter_type": "GRAPHITE", "destination_ip": "192.0.2.20", "destination_port": 2003, "prefix": "scale", "namespace": "nas", "update_every": 1,
                     "buffer_on_failures": 10, "send_names_instead_of_ids": true, "matching_charts": "*"] as [String: Any]] as [String: Any]]
        case "tn_connect.config": return ["id": 1, "enabled": true, "status": "CLAIM_TOKEN_MISSING", "status_reason": "Claim token is missing", "tier": NSNull()] as [String: Any]
        case "truecommand.config": return ["id": 1, "enabled": false, "api_key": NSNull(), "status": "DISABLED", "status_reason": "TrueCommand service is disabled.", "remote_ip_address": NSNull()] as [String: Any]
        case "truenas.license.info": return NSNull()
        case "truenas.entitlements.info": return ["features": ["SUPPORT": ["entitled": true, "reason": "ENTITLED", "message": ""] as [String: Any]]]
        case "support.is_available": return true
        case "support.config": return ["id": 1, "enabled": false, "name": "", "title": "", "email": "", "phone": "", "secondary_name": "", "secondary_title": "", "secondary_email": "", "secondary_phone": ""] as [String: Any]
        case "support.new_ticket": return startJob(seconds: 1)

        case "cloudsync.sync":
            return startJob(seconds: 60)
        case "service.control", "replication.run", "rsynctask.run", "disk.wipe", "filesystem.setacl", "filesystem.setperm",
             "pool.replace", "pool.attach", "pool.remove", "pool.expand", "pool.update", "pool.create", "pool.reimport", "pool.prefetch",
             "vm.stop", "vm.restart", "app.start", "app.stop", "app.redeploy":
            return startJob(seconds: 3)
        case "pool.scrub.scrub":
            let arguments = params.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String] } ?? []
            guard let name = arguments.first else { return NSNull() }
            let action = arguments.count > 1 ? arguments[1] : "START"
            jobLock.withLock {
                switch action {
                case "PAUSE": scrubs[name]?.paused = Date()
                case "STOP":  scrubs[name]?.stopped = true
                default:
                    if let old = scrubs[name], let paused = old.paused, !old.stopped {
                        scrubs[name] = (old.started + Date().timeIntervalSince(paused), nil, false)
                    } else { scrubs[name] = (Date(), nil, false) }
                }
            }
            let id = startJob(seconds: action == "START" ? 20 : 0)
            // The job that started a scrub ends when it is paused or stopped.
            jobLock.withLock {
                if action == "START" { scrubJobs[name] = id } else if let running = scrubJobs[name] { jobs[running]?.duration = 0 }
            }
            return id
        case "pool.is_upgraded":
            return firstArgument(params) as? Int == 1
        case "pool.attachments":
            return [["type": "SMB Share", "service": "cifs", "attachments": ["media", "private"]],
                    ["type": "Snapshot Task", "service": NSNull(), "attachments": ["tank/media"]]]
        case "pool.processes":
            return [["pid": 4242, "name": "smbd", "service": "cifs", "cmdline": NSNull()]]
        case "pool.offline", "pool.online":
            let arguments = params.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] } ?? []
            if let guid = (arguments.last as? [String: Any])?["label"] as? String {
                jobLock.withLock { _ = method == "pool.offline" ? offlineDisks.insert(guid).inserted : offlineDisks.remove(guid) != nil }
            }
            return true
        case "pool.export":
            let name = firstArgument(params) as? Int == 1 ? "tank" : "backup-pool"
            jobLock.withLock { _ = exportedPools.insert(name) }
            return startJob(seconds: 1)
        case "pool.import_find":
            let exported = jobLock.withLock { exportedPools.sorted() }
            return startJob(seconds: 1, result: (exported + ["old-archive"]).map {
                ["name": $0, "guid": "guid-\($0)", "status": "ONLINE", "hostname": "demo-nas"]
            })
        case "pool.import_pool":
            let guid = (firstArgument(params) as? [String: Any])?["guid"] as? String ?? ""
            jobLock.withLock { _ = exportedPools.remove(String(guid.dropFirst(5))) }
            return startJob(seconds: 1)
        case "filesystem.stat":
            if (firstArgument(params) as? String)?.hasSuffix(".iso") == true {
                return ["mode": 0o100644, "size": 734_003_200, "mtime": 1_780_000_000.5, "uid": 1000, "gid": 1000, "user": "alex", "group": "family", "type": "FILE"] as [String: Any]
            }
            return ["mode": 0o40755, "uid": 0, "gid": 0, "type": "DIRECTORY"]
        case "filesystem.getacl":
            // tank/media has an NFSv4 list, tank/work a POSIX one and the rest plain permissions.
            let path = (params.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] })?.first as? String ?? ""
            var acl: [String: Any] = ["path": path, "uid": 0, "gid": 0, "user": "root", "group": "root"]
            if path.hasPrefix("/mnt/tank/media") {
                acl["acltype"] = "NFS4"; acl["trivial"] = false; acl["aclflags"] = ["autoinherit": false, "protected": false, "defaulted": false]
                acl["acl"] = nfs4Entries + [
                    ["tag": "GROUP", "id": 3000, "who": "family", "type": "ALLOW", "perms": ["BASIC": "MODIFY"], "flags": ["BASIC": "INHERIT"]],
                    ["tag": "USER", "id": 3001, "who": NSNull(), "type": "DENY",
                     "perms": ["READ_DATA": false, "WRITE_DATA": true, "APPEND_DATA": true, "EXECUTE": false, "DELETE": true],
                     "flags": ["FILE_INHERIT": true, "DIRECTORY_INHERIT": true, "NO_PROPAGATE_INHERIT": false, "INHERIT_ONLY": false, "INHERITED": false]]]
            } else if path.hasPrefix("/mnt/tank/work") {
                acl["acltype"] = "POSIX1E"; acl["trivial"] = false
                acl["acl"] = [false, true].flatMap { isDefault in
                    ["USER_OBJ", "GROUP_OBJ", "OTHER"].map { tag in
                        ["tag": tag, "id": -1, "who": NSNull(), "default": isDefault,
                         "perms": ["READ": true, "WRITE": tag == "USER_OBJ", "EXECUTE": true]] as [String: Any]
                    }
                }
            } else {
                acl["acltype"] = "NFS4"; acl["trivial"] = true; acl["acl"] = nfs4Entries
            }
            return acl
        case "filesystem.acltemplate.by_path":
            return [["id": 1, "builtin": true, "name": "NFS4_OPEN", "acltype": "NFS4", "comment": "", "acl": nfs4Entries],
                    ["id": 2, "builtin": true, "name": "NFS4_RESTRICTED", "acltype": "NFS4", "comment": "", "acl": Array(nfs4Entries.prefix(2))]]
        case "pool.resilver.config":
            return ["id": 1, "begin": "18:00", "end": "9:00", "enabled": true, "weekday": [1, 2, 3, 4, 5, 6, 7]] as [String: Any]
        case "core.get_jobs":
            guard let filter = (firstArgument(params) as? [[Any]])?.first else {
                return jobLock.withLock({ jobs.keys.sorted(by: >) }).flatMap(jobStatus) + serverJobs()
            }
            return jobStatus(filter.last as? Int ?? 0)
        case "core.job_abort":
            if let id = firstArgument(params) as? Int { jobLock.withLock { jobs[id]?.aborted = true } }
            return NSNull()

        case "reporting.get_data":
            return reporting(params)

        default:
            // Actions (start, stop, run, delete …) succeed; unknown reads fail loudly.
            if method.hasSuffix(".query") || method.hasSuffix(".config") {
                throw NetworkError.rpcError(-32601, "No demo data for \(method)")
            }
            return true
        }
    }

    // MARK: - Builders

    private static func certificateDate(daysFromNow days: Double) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return format.string(from: Date(timeIntervalSinceNow: days * 86_400 + 3600))
    }

    private static func alert(_ id: String, _ level: String, _ text: String, _ hoursAgo: Double) -> [String: Any] {
        ["uuid": id, "level": level, "formatted": text, "source": "Demo", "datetime": date(hoursAgo),
         "dismissed": jobLock.withLock { dismissedAlerts.contains(id) }]
    }

    private static var nfs4Entries: [[String: Any]] {
        [("owner@", "FULL_CONTROL"), ("group@", "MODIFY"), ("everyone@", "TRAVERSE")].map { tag, basic in
            ["tag": tag, "id": -1, "who": NSNull(), "type": "ALLOW", "perms": ["BASIC": basic],
             "flags": ["BASIC": tag == "everyone@" ? "NOINHERIT" : "INHERIT"]]
        }
    }

    /// A scrub started from the app takes 20 seconds.
    private static func scan(_ pool: String) -> [String: Any] {
        guard let scrub = jobLock.withLock({ scrubs[pool] }) else {
            return ["function": "SCRUB", "state": "FINISHED", "end_time": date(160), "percentage": 100, "errors": 0,
                    "pause": NSNull(), "total_secs_left": NSNull()]
        }
        let done = min(1, (scrub.paused ?? Date()).timeIntervalSince(scrub.started) / (jobDuration ?? 20))
        let state = scrub.stopped ? "CANCELED" : done < 1 ? "SCANNING" : "FINISHED"
        return ["function": "SCRUB", "state": state, "percentage": done * 100, "errors": 0,
                "end_time": state == "SCANNING" ? NSNull() as Any : date(0),
                "pause": scrub.paused == nil ? NSNull() as Any : date(0), "total_secs_left": Int((1 - done) * 20)]
    }

    private static func pool(_ id: Int, _ name: String, _ status: String,
                             size: Int64, used: Int64, disks: [String]) -> [String: Any] {
        let children = disks.enumerated().map { i, d in
            ["disk": d, "guid": "\(id)00\(i)", "type": "DISK",
             "status": jobLock.withLock { offlineDisks.contains("\(id)00\(i)") } ? "OFFLINE" : status == "DEGRADED" && i == 0 ? "REMOVED" : "ONLINE",
             "stats": ["read_errors": 0, "write_errors": 0, "checksum_errors": status == "DEGRADED" && i == 0 ? 3 : 0]] as [String: Any]
        }
        return ["id": id, "name": name, "status": status, "size": size, "allocated": used, "free": size - used,
                "scan": scan(name),
                "autotrim": ["value": "off"],
                "topology": ["data": [["guid": "\(id)99", "type": disks.count > 2 ? "RAIDZ1" : "MIRROR", "status": status, "children": children]]]]
    }

    private static func dataset(_ name: String, _ pool: String, used: Int64, encrypted: Bool = false, passphrase: Bool = false,
                                children: [[String: Any]] = []) -> [String: Any] {
        ["id": name, "name": name, "pool": pool, "type": "FILESYSTEM", "encrypted": encrypted,
         "locked": jobLock.withLock { lockedDatasets.contains(name) },
         "encryption_root": encrypted ? name as Any : NSNull(),
         "key_format": ["value": encrypted ? (passphrase ? "PASSPHRASE" : "HEX") as Any : NSNull()],
         "used": ["parsed": used], "available": ["parsed": 9 * tib], "referenced": ["parsed": used / 2],
         "compressratio": ["parsed": "1.32"],
         "compression": ["value": "LZ4", "parsed": "lz4", "source": "INHERITED"],
         "sync": ["value": "STANDARD", "parsed": "standard", "source": "DEFAULT"],
         "atime": ["value": "OFF", "parsed": false, "source": "LOCAL"],
         "recordsize": ["value": "1M", "parsed": 1_048_576, "source": "LOCAL"],
         "quota": ["value": NSNull(), "parsed": NSNull(), "source": "LOCAL"],
         "refquota": ["value": "20T", "parsed": 20 * tib, "source": "LOCAL"],
         "user_properties": ["comments": ["value": "Demo dataset"]],
         "tier": pool == "tank" ? ["tier_type": "REGULAR", "tier_job": NSNull()] as [String: Any] as Any : NSNull(),
         "snapshot_count": 3, "children": children]
    }

    private static func smbShare(_ id: Int, _ name: String, enabled: Bool = true, comment: String = "", readOnly: Bool = false) -> [String: Any] {
        let options: [String: Any] = ["purpose": "DEFAULT_SHARE", "aapl_name_mangling": false, "hostsallow": [String](), "hostsdeny": [String]()]
        let audit: [String: Any] = ["enable": false, "watch_list": [String](), "ignore_list": [String]()]
        return ["id": id, "purpose": "DEFAULT_SHARE", "name": name, "path": "/mnt/tank/\(name)", "enabled": enabled, "comment": comment,
                "readonly": readOnly, "browsable": true, "access_based_share_enumeration": false, "locked": false,
                "audit": audit, "options": options]
    }

    private static func interface(_ name: String, up: Bool, address: String?) -> [String: Any] {
        let aliases: [[String: Any]] = address.map { [["type": "INET", "address": $0, "netmask": 24]] } ?? []
        return ["id": name, "name": name, "type": "PHYSICAL", "ipv4_dhcp": false, "ipv6_auto": false, "description": "", "mtu": NSNull(), "aliases": aliases,
                "state": ["link_state": up ? "LINK_STATE_UP" : "LINK_STATE_DOWN", "link_address": "00:00:5e:00:53:01", "mtu": 1500,
                          "media_subtype": "2500Mb/s Twisted Pair", "aliases": aliases]]
    }

    private static func app(_ name: String, _ state: String, update: Bool = false, custom: Bool = false) -> [String: Any] {
        ["id": name, "name": name, "state": state, "human_version": "1.4.2", "upgrade_available": update, "custom_app": custom, "notes": "Open the **web page** to finish setting up.",
         "active_workloads": ["container_details": [["id": "\(name)-1", "service_name": name, "image": "\(name)/\(name):1.4.2", "state": state == "RUNNING" ? "running" : "exited"]]],
         "metadata": ["description": "Demo \(name) app", "train": "community"], "portals": [:]]
    }

    /// What a stream sends next, or nil for one the demo does not have.
    static func streamEvent(_ stream: String) -> Data? {
        let fields: Any
        switch stream {
        case "app.stats":
            fields = [["app_name": "jellyfin", "cpu_usage": 12, "memory": 420 * 1_048_576, "networks": [["interface_name": "eth0", "rx_bytes": 125_000, "tx_bytes": 2_400_000]],
                       "blkio": ["read": 0, "write": 0]] as [String: Any]]
        case "container.metrics":
            fields = ["1": ["cpu": ["cpu_user_percentage": 3.0, "cpu_system_percentage": 1.0], "mem_usage": ["mem_usage_ram_mib": 96.0]]]
        case "app.container_log_follow":
            fields = ["data": "[\(Date().formatted(date: .omitted, time: .standard))] Playback started for a demo film", "timestamp": NSNull()] as [String: Any]
        default: return nil
        }
        return try? JSONSerialization.data(withJSONObject: ["msg": "added", "collection": "\(stream):{}", "fields": fields] as [String: Any])
    }

    /// Questions of every kind the app draws.
    private static var appSchema: [String: Any] {
        func question(_ variable: String, _ label: String, _ group: String? = nil, _ schema: [String: Any]) -> [String: Any] {
            var q: [String: Any] = ["variable": variable, "label": label, "schema": schema]
            q["group"] = group
            return q
        }
        return ["groups": [["name": "Player", "description": "How the player works"], ["name": "Network", "description": ""], ["name": "Storage", "description": ""]],
                "questions": [
                    question("TZ", "Timezone", "Player", ["type": "string", "default": "Etc/UTC", "enum": [["value": "Etc/UTC", "description": "UTC"], ["value": "America/Anchorage", "description": "Anchorage"]]]),
                    question("player", "", "Player", ["type": "dict", "attrs": [
                        question("title", "Server name", nil, ["type": "string", "required": true]),
                        question("password", "Password", nil, ["type": "string", "private": true, "default": ""]),
                        question("secret", "Hidden", nil, ["type": "string", "hidden": true, "default": "kept"])]]),
                    question("network", "", "Network", ["type": "dict", "attrs": [
                        question("mode", "Port", nil, ["type": "string", "default": "published", "enum": [["value": "published", "description": "Open"], ["value": "none", "description": "Closed"]]]),
                        question("port", "Port number", nil, ["type": "int", "default": 30013, "min": 1, "max": 65535, "required": true, "show_if": [["mode", "=", "published"]]])]]),
                    question("storage", "Folders", "Storage", ["type": "list", "default": [Any](), "items": [
                        question("folder", "Folder", nil, ["type": "dict", "attrs": [
                            question("path", "Folder on the server", nil, ["type": "hostpath", "required": true]),
                            question("read_only", "Read-only", nil, ["type": "boolean", "default": false])]])]])]] as [String: Any]
    }

    private static func reporting(_ params: Data?) -> [[String: Any]] {
        let request = params.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [Any] }
        let graph = (request?.first as? [[String: Any]])?.first?["name"] as? String ?? "cpu"
        let series: [(String, Double)] = switch graph {
        case "memory":    [("available", Double(22 * gib))]
        case "arcsize":   [("arc_size", Double(18 * gib))]
        case "cputemp":   [("cpu", 48)]
        case "interface": [("received", 42_000), ("sent", 9_000)]
        case "load":      [("shortterm", 1.4), ("midterm", 1.1), ("longterm", 0.9)]
        default:          [(graph, 23)]
        }
        let now = Date().timeIntervalSince1970.rounded()
        var rows: [[Double]] = []
        for i in 0..<60 {
            let time: Double = now - Double(59 - i) * 60
            let wave: Double = 1 + 0.15 * sin(Double(i) / 6)
            let values: [Double] = series.map { $0.1 * wave }
            rows.append([time] + values)
        }
        let legend: [String] = ["time"] + series.map { $0.0 }
        return [["name": graph, "legend": legend, "data": rows]]
    }
}
