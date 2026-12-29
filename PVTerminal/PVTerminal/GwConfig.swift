import Foundation

/// 网关地址与令牌配置（全部存在 UserDefaults，改地址/端口/证书都不用重新打包 App）
enum GwConfig {
    static let keyLan = "gw.lan"
    static let keyWan = "gw.wan"
    static let keyWanAlt = "gw.wanAlt"
    static let keyDoorPort = "gw.doorPort"
    static let keyToken = "gw.tk"
    static let keyUseWan = "gw.useWan"
    static let keyTrustPin = "gw.trustPin"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            keyLan: "http://172.16.0.54:8899/",
            keyWan: "https://tb506.com:8443/",
            keyWanAlt: "https://gw.tb506.com:8443/",
            keyDoorPort: "56873",
            keyToken: "",
            keyUseWan: false,
            keyTrustPin: false
        ])
    }

    static func setUseWan(_ v: Bool) {
        UserDefaults.standard.set(v, forKey: keyUseWan)
    }

    static func isWan() -> Bool { UserDefaults.standard.bool(forKey: keyUseWan) }

    /// 固定内置门铃证书（旧版自签证书阶段用；现在门铃走 Let's Encrypt 真证书，默认系统信任）
    static func pinServerTrust() -> Bool { UserDefaults.standard.bool(forKey: keyTrustPin) }

    static func str(_ key: String) -> String {
        (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 另一个地址（内网↔外网）
    static func altURL() -> URL? { buildURL(wan: !isWan()) }

    /// 外网首段：先用 IPv4（tb506.com 只有 A 记录）
    static func buildURL(wan: Bool? = nil) -> URL? {
        let useWan = wan ?? isWan()
        var base = useWan ? str(keyWan) : str(keyLan)
        if base.isEmpty {
            base = useWan ? str(keyWanAlt) : "http://172.16.0.54:8899/"
        }
        if base.isEmpty { return nil }
        if !base.hasSuffix("/") { base += "/" }
        return tokenized(base)
    }

    /// 外网兜底：IPv4 打不开时换备用地址（默认 gw.tb506.com，带 AAAA 走 IPv6）
    static func wanV6URL() -> URL? {
        var base = str(keyWanAlt)
        if base.isEmpty { return nil }
        if !base.hasSuffix("/") { base += "/" }
        return tokenized(base)
    }

    static func doorPort() -> String {
        let p = str(keyDoorPort)
        return p.isEmpty ? "56873" : p
    }

    /// 敲门地址：首段用主外网地址的域名，兜底段用备用地址的域名；端口可在 App 里改
    static func doorURL(useV6: Bool) -> URL? {
        let s = useV6 ? str(keyWanAlt) : str(keyWan)
        guard let host = URL(string: s)?.host, !host.isEmpty else { return nil }
        return URL(string: "https://" + host + ":" + doorPort() + "/")
    }

    private static func tokenized(_ base: String) -> URL? {
        let tk = str(keyToken)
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
