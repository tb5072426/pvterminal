import Foundation

/// 网关地址与令牌配置（存在 UserDefaults，重装才丢）
enum GwConfig {
    static let keyLan = "gw.lan"
    static let keyWan = "gw.wan"
    static let keyToken = "gw.tk"
    static let keyUseWan = "gw.useWan"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            keyLan: "http://172.16.0.54:8899/",
            keyWan: "https://gw.tb506.com:8443/",
            keyToken: "",
            keyUseWan: false
        ])
    }

    static func setUseWan(_ v: Bool) {
        UserDefaults.standard.set(v, forKey: keyUseWan)
    }

    static func isWan() -> Bool { UserDefaults.standard.bool(forKey: keyUseWan) }

    /// 另一个地址（内网↔外网）：一个连不上时自动换另一个再试
    static func altURL() -> URL? { buildURL(wan: !isWan()) }

    /// 页面地址。外网固定从 8443 出（证书是真的、系统信任，壳里能正常显示）
    static func buildURL(wan: Bool? = nil) -> URL? {
        let d = UserDefaults.standard
        let useWan = wan ?? d.bool(forKey: keyUseWan)
        var base = (useWan ? d.string(forKey: keyWan) : d.string(forKey: keyLan)) ?? ""
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if useWan, base.contains("gw.tb506.com") {
            base = "https://gw.tb506.com:8443/"
        }
        if base.isEmpty {
            base = d.string(forKey: keyLan) ?? "http://172.16.0.54:8899/"
        }
        if !base.hasSuffix("/") { base += "/" }
        let tk = (d.string(forKey: keyToken) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !tk.isEmpty, var comp = URLComponents(string: base) {
            var items = comp.queryItems ?? []
            if !items.contains(where: { $0.name == "token" }) {
                items.append(URLQueryItem(name: "token", value: tk))
            }
            comp.queryItems = items
            return comp.url
        }
        return URL(string: base)
    }

    /// 门铃地址：外网只敲门用，任何服务器证书都无所谓（敲门是让网关临时放开 8443）
    static func doorURL() -> URL? {
        var comp = URLComponents(string: "https://gw.tb506.com:56873/")
        let d = UserDefaults.standard
        if let wan = d.string(forKey: keyWan), let u = URLComponents(string: wan), let h = u.host, !h.isEmpty {
            comp?.host = h
            if h == "gw.tb506.com" { comp?.port = 56873 }
        }
        return comp?.url
    }
}
