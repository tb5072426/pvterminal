import UIKit
import WebKit
import UniformTypeIdentifiers

/// 服务器设置页：地址、门铃端口、令牌、证书、信任方式、切网、清缓存。
/// 这里的每一项都存在本机，改地址或换证书都不用重新打包 App。
final class SettingsViewController: UIViewController {

    var onSave: (() -> Void)?

    private let lanField = UITextField()
    private let wanField = UITextField()
    private let wanAltField = UITextField()
    private let doorPortField = UITextField()
    private let tokenField = UITextField()
    private let netSegment = UISegmentedControl(items: ["内网", "外网"])
    private let trustSegment = UISegmentedControl(items: ["系统信任", "固定内置"])
    private let certStatus = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "服务器设置"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "关闭", style: .plain,
                                                           target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "保存并用它加载", style: .done,
                                                            target: self, action: #selector(save))
        buildUI()
        fillFromDefaults()
    }

    private func buildUI() {
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -16)
        ])

        let tip = UILabel()
        tip.text = "改完点右上角「保存并用它加载」。手机上两指长按屏幕任意位置可再次打开本页；地址、端口、证书都能在这里改，不用重新装 App。"
        tip.font = .preferredFont(forTextStyle: .footnote)
        tip.textColor = .secondaryLabel
        tip.numberOfLines = 0
        stack.addArrangedSubview(tip)

        // 版本号放在最上面，一眼能看到：直接读包内 Info.plist，每次改动都跑 bump_version.sh
        let vShort = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0"
        let vBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        let verBox = UILabel()
        verBox.text = "终端版本号 " + vShort + "（build " + vBuild + "）"
        verBox.font = .preferredFont(forTextStyle: .subheadline)
        verBox.textColor = .label
        verBox.textAlignment = .center
        verBox.numberOfLines = 0
        verBox.backgroundColor = .secondarySystemGroupedBackground
        verBox.layer.cornerRadius = 8
        verBox.layer.masksToBounds = true
        verBox.heightAnchor.constraint(equalToConstant: 40).isActive = true
        stack.addArrangedSubview(verBox)
        stack.addArrangedSubview(space(4))

        stack.addArrangedSubview(caption("优先使用哪条线路"))
        netSegment.selectedSegmentIndex = UserDefaults.standard.bool(forKey: GwConfig.keyUseWan) ? 1 : 0
        stack.addArrangedSubview(netSegment)
        stack.addArrangedSubview(space(8))

        stack.addArrangedSubview(caption("内网地址（家里局域网，8899 直连）"))
        stack.addArrangedSubview(field(lanField, "http://172.16.0.54:8899/", .URL))
        stack.addArrangedSubview(space(8))

        stack.addArrangedSubview(caption("外网主地址（先用这条，IPv4）"))
        stack.addArrangedSubview(field(wanField, "https://tb506.com:8443/", .URL))
        stack.addArrangedSubview(space(8))

        stack.addArrangedSubview(caption("外网备用地址（主地址打不开再用，走 IPv6）"))
        stack.addArrangedSubview(field(wanAltField, "https://gw.tb506.com:8443/", .URL))
        stack.addArrangedSubview(space(8))

        stack.addArrangedSubview(caption("门铃端口（敲门时才连，不属于网页端口）"))
        stack.addArrangedSubview(field(doorPortField, "56873", .numberPad))
        stack.addArrangedSubview(space(8))

        stack.addArrangedSubview(caption("访问令牌（可留空，页面会自己弹登录）"))
        stack.addArrangedSubview(field(tokenField, "可留空", .default))
        stack.addArrangedSubview(space(12))

        stack.addArrangedSubview(caption("服务器证书信任方式"))
        trustSegment.selectedSegmentIndex = UserDefaults.standard.bool(forKey: GwConfig.keyTrustPin) ? 1 : 0
        stack.addArrangedSubview(trustSegment)
        let trustTip = UILabel()
        trustTip.text = "系统信任：和外网 8443 一样用 Let's Encrypt 真证书，推荐。固定内置：只认 App 里那张旧门铃自签证书。"
        trustTip.font = .preferredFont(forTextStyle: .caption2)
        trustTip.textColor = .tertiaryLabel
        trustTip.numberOfLines = 0
        stack.addArrangedSubview(trustTip)
        stack.addArrangedSubview(space(12))

        stack.addArrangedSubview(caption("客户端证书（敲门用，换了证书直接在这里导入）"))
        certStatus.font = .preferredFont(forTextStyle: .footnote)
        certStatus.textColor = .secondaryLabel
        certStatus.numberOfLines = 0
        stack.addArrangedSubview(certStatus)

        let importBtn = UIButton(type: .system)
        importBtn.setTitle("导入 .p12 客户端证书", for: .normal)
        importBtn.addTarget(self, action: #selector(pickCert), for: .touchUpInside)
        stack.addArrangedSubview(importBtn)

        let clearCertBtn = UIButton(type: .system)
        clearCertBtn.setTitle("删除已导入证书（回到内置证书）", for: .normal)
        clearCertBtn.addTarget(self, action: #selector(clearCert), for: .touchUpInside)
        stack.addArrangedSubview(clearCertBtn)
        stack.addArrangedSubview(space(16))

        let clearBtn = UIButton(type: .system)
        clearBtn.setTitle("清除网页缓存（解决页面旧版本）", for: .normal)
        clearBtn.addTarget(self, action: #selector(clearCache), for: .touchUpInside)
        stack.addArrangedSubview(clearBtn)
    }

    private func field(_ f: UITextField, _ ph: String, _ kb: UIKeyboardType) -> UITextField {
        f.placeholder = ph
        f.borderStyle = .roundedRect
        f.keyboardType = kb
        f.autocapitalizationType = .none
        f.autocorrectionType = .no
        f.returnKeyType = .done
        f.delegate = self
        return f
    }

    private func caption(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = .preferredFont(forTextStyle: .footnote)
        l.textColor = .secondaryLabel
        l.numberOfLines = 0
        return l
    }

    private func space(_ h: CGFloat) -> UIView {
        let v = UIView()
        v.heightAnchor.constraint(equalToConstant: h).isActive = true
        return v
    }

    private func fillFromDefaults() {
        let d = UserDefaults.standard
        lanField.text = d.string(forKey: GwConfig.keyLan)
        wanField.text = d.string(forKey: GwConfig.keyWan)
        wanAltField.text = d.string(forKey: GwConfig.keyWanAlt)
        doorPortField.text = d.string(forKey: GwConfig.keyDoorPort)
        tokenField.text = d.string(forKey: GwConfig.keyToken)
        refreshCertStatus()
    }

    private func refreshCertStatus() {
        if GwClientCert.importedExists() {
            certStatus.text = "当前使用：App 内导入的证书（优先）"
        } else {
            certStatus.text = "当前使用：App 内置证书（PVTApp）"
        }
    }

    @objc private func close() {
        dismiss(animated: true)
    }

    @objc private func save() {
        let d = UserDefaults.standard
        d.set((lanField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), forKey: GwConfig.keyLan)
        d.set((wanField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), forKey: GwConfig.keyWan)
        d.set((wanAltField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), forKey: GwConfig.keyWanAlt)
        d.set((doorPortField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), forKey: GwConfig.keyDoorPort)
        d.set((tokenField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), forKey: GwConfig.keyToken)
        d.set(netSegment.selectedSegmentIndex == 1, forKey: GwConfig.keyUseWan)
        d.set(trustSegment.selectedSegmentIndex == 1, forKey: GwConfig.keyTrustPin)
        d.synchronize()
        let cb = onSave
        dismiss(animated: true) { cb?() }
    }

    @objc private func pickCert() {
        let types: [UTType] = [UTType(filenameExtension: "p12") ?? .data,
                               UTType(filenameExtension: "pfx") ?? .data]
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        vc.delegate = self
        vc.allowsMultipleSelection = false
        present(vc, animated: true)
    }

    @objc private func clearCert() {
        GwClientCert.clearImported()
        refreshCertStatus()
        showToast("已导入的证书已删除")
    }

    @objc private func clearCache() {
        let types: Set<String> = [WKWebsiteDataTypeDiskCache,
                                  WKWebsiteDataTypeMemoryCache,
                                  WKWebsiteDataTypeCookies,
                                  WKWebsiteDataTypeLocalStorage,
                                  WKWebsiteDataTypeSessionStorage]
        WKWebsiteDataStore.default().removeData(ofTypes: types,
                                               modifiedSince: Date(timeIntervalSince1970: 0)) { [weak self] in
            DispatchQueue.main.async {
                self?.showToast("缓存已清除，返回后重新加载即可")
            }
        }
    }

    private func askPassphrase(_ data: Data) {
        let a = UIAlertController(title: "证书口令",
                                  message: "输入 .p12 文件的口令（PVGW 默认 pvgwapp2026）",
                                  preferredStyle: .alert)
        a.addTextField { $0.placeholder = "口令" }
        a.addAction(UIAlertAction(title: "取消", style: .cancel))
        a.addAction(UIAlertAction(title: "导入", style: .default) { [weak self] _ in
            let p = a.textFields?.first?.text ?? ""
            if GwClientCert.importP12(data, passphrase: p) {
                self?.refreshCertStatus()
                self?.showToast("证书已导入，返回后重新加载即可")
            } else {
                self?.showToast("导入失败：口令不对或不是有效 .p12")
            }
        })
        present(a, animated: true)
    }

    private func showToast(_ text: String) {
        let a = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        present(a, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { a.dismiss(animated: true) }
    }
}

extension SettingsViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}

extension SettingsViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            showToast("读不到这个文件")
            return
        }
        askPassphrase(data)
    }
}
