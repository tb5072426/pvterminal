import Foundation

/// 网关地址与令牌配置（存在 UserDefaults，重装才丢）
enum GwConfig {
    static let keyLan = "gw.lan"
    static let keyWan = "gw.wan"
    static let keyToken = "gw.tk"
    static let keyUseWan = "gw.useWan"

    /// 外网首段（域名只有 A 记录，必走 IPv4；证书 SAN 里带这个域名）
    static let host4 = "tb506.com"
    /// 外网兜底（A + AAAA，实际走 IPv6）
    static let host6 = "gw.tb506.com"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            keyLan: "http://172.16.0.54:8899/",
            keyWan: "https://tb506.com:8443/",
            keyToken: "",
            keyUseWan: false
        ])
    }

    static func setUseWan(_ v: Bool) {
        UserDefaults.standard.set(v, forKey: keyUseWan)
    }

    static func isWan() -> Bool { UserDefaults.standard.bool(forKey: keyUseWan) }

    /// 另一个地址（内网↔外网）
    static func altURL() -> URL? { buildURL(wan: !isWan()) }

    /// 外网首段：先用 IPv4
    static func buildURL(wan: Bool? = nil) -> URL? {
        let d = UserDefaults.standard
        let useWan = wan ?? d.bool(forKey: keyUseWan)
        var base = (useWan ? d.string(forKey: keyWan) : d.string(forKey: keyLan)) ?? ""
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if useWan, base.contains("tb506.com") {
            return tokenized("https://" + host4 + ":8443/")
        }
        if base.isEmpty {
            base = d.string(forKey: keyLan) ?? "http://172.16.0.54:8899/"
        }
        if !base.hasSuffix("/") { base += "/" }
        return tokenized(base)
    }

    /// 外网兜底：IPv4 打不开时换 gw.tb506.com
    static func wanV6URL() -> URL? {
        tokenized("https://" + host6 + ":8443/")
    }

    /// 敲门地址：IPv4 段走 tb506.com（只有 A），IPv6 段走 gw.tb506.com
    static func doorURL(useV6: Bool) -> URL? {
        URL(string: "https://" + (useV6 ? host6 : host4) + ":56873/")
    }

    private static func tokenized(_ base: String) -> URL? {
        let tk = (UserDefaults.standard.string(forKey: keyToken) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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
