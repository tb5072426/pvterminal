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
            keyWan: "https://gw.tb506.com:56873/",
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

    static func buildURL(wan: Bool? = nil) -> URL? {
        let d = UserDefaults.standard
        let useWan = wan ?? d.bool(forKey: keyUseWan)
        var base = (useWan ? d.string(forKey: keyWan) : d.string(forKey: keyLan)) ?? ""
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        // 8443 平时是关着的，外网只能走门铃 56873；旧设置里填了 8443 就自动纠正
        if useWan, base.contains("gw.tb506.com"), base.contains(":8443") {
            base = base.replacingOccurrences(of: ":8443", with: ":56873")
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
}
