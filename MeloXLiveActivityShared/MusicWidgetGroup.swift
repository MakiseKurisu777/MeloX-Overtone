import Foundation

nonisolated enum MusicWidgetGroup {
    // Profiles only suggest candidates. iOS must still grant access to the container.
    static func groups(in profile: Data) -> Set<String>? {
        guard let begin = profile.range(of: Data("<plist".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: begin.lowerBound..<profile.endIndex),
              let root = try? PropertyListSerialization.propertyList(
                from: profile[begin.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let grants = root["Entitlements"] as? [String: Any] else { return nil }
        let groups = grants["com.apple.security.application-groups"] as? [String] ?? []
        return Set(groups.filter { $0.hasPrefix("group.") && !$0.contains("*") && !$0.contains("/") })
    }

    static func candidates(preferred: String, host: Data?, widget: Data?) -> [String] {
        let a = host.flatMap(groups(in:))
        let b = widget.flatMap(groups(in:))
        let common: Set<String>
        switch (a,b) {
        case let (.some(left), .some(right)): common = left.intersection(right)
        case let (.some(only), nil), let (nil, .some(only)): common = only
        default: return [preferred]
        }
        if common.isEmpty { return [preferred] }
        return (common.contains(preferred) ? [preferred] : []) + common.subtracting([preferred]).sorted()
    }

    #if os(iOS)
    static let selected: (name: String, root: URL)? = {
        let bundle = Bundle.main
        let own = bundle.bundleURL
        let ext = own.pathExtension == "appex"
        let host = ext ? own.deletingLastPathComponent().deletingLastPathComponent() : own
        let widget = ext ? own : host.appendingPathComponent("PlugIns/MeloXLyricsWidget.appex")
        func profile(_ url: URL) -> Data? {
            try? Data(contentsOf: url.appendingPathComponent("embedded.mobileprovision"))
        }
        let preferred = "group." + (Bundle(url: host)?.bundleIdentifier ?? "com.aritxonly.MeloX")
        for name in candidates(preferred: preferred, host: profile(host), widget: profile(widget)) {
            if let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name) {
                return (name, root)
            }
        }
        return nil
    }()

    #endif
}
