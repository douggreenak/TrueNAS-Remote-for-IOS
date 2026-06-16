import SwiftUI
import UIKit

/// In-memory + disk icon cache.
/// AsyncImage uses URLSession.shared with a 60-second timeout. On networks where
/// media.sys.truenas.net is unreachable, every icon stalls for ~20 seconds before
/// failing.  This actor cuts the timeout to 8 s and caches decoded images so they
/// never re-download within a session.
actor AppImageCache {
    static let shared = AppImageCache()
    private init() {}

    private var cache: [URL: UIImage] = [:]

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest  = 8
        cfg.timeoutIntervalForResource = 20
        cfg.urlCache = URLCache(memoryCapacity:  5_000_000,
                                diskCapacity:   100_000_000)
        return URLSession(configuration: cfg)
    }()

    func image(for url: URL) async -> UIImage? {
        if let img = cache[url] { return img }
        guard let (data, _) = try? await Self.session.data(from: url) else { return nil }
        guard let img = UIImage(data: data) else { return nil }
        cache[url] = img
        return img
    }
}

/// Drop-in replacement for AsyncImage backed by AppImageCache.
/// Shows placeholder while loading; no animated transition on load.
struct CachedAsyncImage<Placeholder: View>: View {
    let url: URL
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var image: UIImage? = nil

    var body: some View {
        ZStack {
            if let img = image {
                Image(uiImage: img).resizable()
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            image = await AppImageCache.shared.image(for: url)
        }
    }
}
