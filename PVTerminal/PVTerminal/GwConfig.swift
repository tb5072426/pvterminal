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

    static func buildURL() -> URL? {
        let d = UserDefaults.standard
        let useWan = d.bool(forKey: keyUseWan)
        var base = (useWan ? d.string(forKey: keyWan) : d.string(forKey: keyLan)) ?? ""
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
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
