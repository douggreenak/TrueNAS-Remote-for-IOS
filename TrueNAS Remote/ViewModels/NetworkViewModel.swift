import Foundation
import Observation

@Observable
class NetworkViewModel {
    var interfaces   : [NetworkInterface] = []
    var networkConfig = NetworkConfig(hostname: "—", domain: "—", ipv4Gateway: "—",
                                      ipv6Gateway: "—", nameservers: [], httpProxy: "",
                                      outboundInterface: "—")
    /// Whether the server has a management processor.
    private(set) var hasIPMI = false
    @ObservationIgnored private var hasAskedAboutIPMI = false
    var isLoading    = false
    var errorMessage : String?
    var failures = LoadFailures()

    // Internal tracking vars — not observed by any view
    @ObservationIgnored private var previousInterfaceBytes: [String: (rx: Int64, tx: Int64)] = [:]
    @ObservationIgnored private var lastFetchTime: Date?

    @ObservationIgnored private let network = TrueNASNetworkManager.shared
    /// Timestamp of last successful refresh — doubles as both the traffic-delta
    /// timer and the staleness guard (TTL = 30 s).
    /// Already declared above as `lastFetchTime`; reused here to avoid a
    /// separate Date property. `invalidateCache()` clears it for server switch.

    /// Full refresh: interfaces, network config, static routes.
    /// Skips the network fetch if data is fresh (< 30 s) unless `force` is `true`.
    /// Also resets the traffic-delta baseline so rates are recomputed correctly
    /// after any actual fetch.
    func refresh(force: Bool = false) async {
        if !force,
           let last = lastFetchTime,
           Date().timeIntervalSince(last) < 30 { return }
        guard !isLoading else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        async let i = attempt { try await network.fetchInterfaces() }
        async let c = attempt { try await network.fetchNetworkConfig() }
        if !hasAskedAboutIPMI, let found = failures.extra("whether there is IPMI", await attempt { try await network.call(method: "ipmi.is_loaded", as: Bool.self) }) {
            hasIPMI = found
            hasAskedAboutIPMI = true
        }
        if let value = failures.value("the configuration", await c) { networkConfig = value }

        if let rawIfaces = failures.value("interfaces", await i) {
            let now = Date()
            let dt  = lastFetchTime.map { now.timeIntervalSince($0) } ?? 0

            // Build O(1) lookup for existing traffic history before the map
            let historyByID: [String: [TrafficSample]] = Dictionary(uniqueKeysWithValues:
                interfaces.map { ($0.id, $0.trafficHistory) }
            )

            // Enrich each interface with computed per-second rates + rolling history
            interfaces = rawIfaces.map { iface in
                let prev = previousInterfaceBytes[iface.id]
                var inRate  : Double = 0
                var outRate : Double = 0
                var sampledThisRound = false

                if iface.hasCounters, let p = prev, dt > 0.5 {
                    // Counters start again from zero after a reboot.
                    let inDelta  = max(0, iface.inBytes  - p.rx)
                    let outDelta = max(0, iface.outBytes - p.tx)
                    inRate  = Double(inDelta)  / dt
                    outRate = Double(outDelta) / dt
                    sampledThisRound = true
                }

                // Rolling 60-sample history (one per refresh)
                let prevHistory = historyByID[iface.id] ?? []
                let newSample   = TrafficSample(time: now, inBytes: inRate, outBytes: outRate)
                let history     = iface.hasCounters ? Array((prevHistory + [newSample]).suffix(60)) : []

                return NetworkInterface(
                    id:             iface.id,
                    name:           iface.name,
                    type:           iface.type,
                    linkState:      iface.linkState,
                    ipv4Addresses:  iface.ipv4Addresses,
                    ipv6Addresses:  iface.ipv6Addresses,
                    macAddress:     iface.macAddress,
                    mtu:            iface.mtu,
                    speed:          iface.speed,
                    dhcp:           iface.dhcp,
                    hasCounters:    iface.hasCounters,
                    inBytes:        iface.inBytes,
                    outBytes:       iface.outBytes,
                    inBytesPerSec:  inRate,
                    outBytesPerSec: outRate,
                    hasRateSample:  sampledThisRound,
                    trafficHistory: history
                )
            }

            // Store current bytes for next delta
            previousInterfaceBytes = Dictionary(uniqueKeysWithValues:
                rawIfaces.map { ($0.id, (rx: $0.inBytes, tx: $0.outBytes)) }
            )
            lastFetchTime = now

        }
    }

    /// Clears the staleness timestamp and the delta baseline so the next tab
    /// visit forces a fresh fetch from the new server, and traffic rates start
    /// from zero rather than comparing the new server's byte counters to the
    /// previous server's.
    func invalidateCache() {
        lastFetchTime          = nil
        previousInterfaceBytes = [:]
        hasAskedAboutIPMI = false
        hasIPMI = false
    }

}
