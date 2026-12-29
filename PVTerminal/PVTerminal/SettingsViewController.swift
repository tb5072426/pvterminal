import UIKit
import WebKit

/// 服务器设置页：内网/外网地址、访问令牌、切网、清缓存
final class SettingsViewController: UIViewController {

    var onSave: (() -> Void)?

    private let lanField = UITextField()
    private let wanField = UITextField()
    private let tokenField = UITextField()
    private let netSegment = UISegmentedControl(items: ["内网", "外网"])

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
        tip.text = "改完点右上角「保存并用它加载」。手机上两指长按屏幕任意位置可再次打开本页。"
        tip.font = .preferredFont(forTextStyle: .footnote)
        tip.textColor = .secondaryLabel
        tip.numberOfLines = 0
        stack.addArrangedSubview(tip)

        stack.addArrangedSubview(caption("优先使用哪条线路"))
        netSegment.selectedSegmentIndex = UserDefaults.standard.bool(forKey: GwConfig.keyUseWan) ? 1 : 0
        stack.addArrangedSubview(netSegment)
        stack.addArrangedSubview(space(8))

        lanField.placeholder = "http://172.16.0.54:8899/"
        lanField.borderStyle = .roundedRect
        lanField.keyboardType = .URL
        lanField.autocapitalizationType = .none
        lanField.autocorrectionType = .no
        lanField.returnKeyType = .done
        lanField.delegate = self
        stack.addArrangedSubview(caption("内网地址（家里局域网）"))
        stack.addArrangedSubview(lanField)
        stack.addArrangedSubview(space(8))

        wanField.placeholder = "https://gw.tb506.com:56873/"
        wanField.borderStyle = .roundedRect
        wanField.keyboardType = .URL
        wanField.autocapitalizationType = .none
        wanField.autocorrectionType = .no
        wanField.returnKeyType = .done
        wanField.delegate = self
        stack.addArrangedSubview(caption("外网地址（远程）"))
        stack.addArrangedSubview(wanField)
        stack.addArrangedSubview(space(8))

        tokenField.placeholder = "可留空，页面会自己弹登录"
        tokenField.borderStyle = .roundedRect
        tokenField.autocapitalizationType = .none
        tokenField.autocorrectionType = .no
        tokenField.returnKeyType = .done
        tokenField.delegate = self
        stack.addArrangedSubview(caption("访问令牌（拼在地址后 ?token=）"))
        stack.addArrangedSubview(tokenField)
        stack.addArrangedSubview(space(16))

        let clearBtn = UIButton(type: .system)
        clearBtn.setTitle("清除网页缓存（解决页面旧版本）", for: .normal)
        clearBtn.addTarget(self, action: #selector(clearCache), for: .touchUpInside)
        stack.addArrangedSubview(clearBtn)

        let ver = UILabel()
        ver.text = "终端版本号 " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
        ver.font = .preferredFont(forTextStyle: .caption2)
        ver.textColor = .tertiaryLabel
        stack.addArrangedSubview(ver)
    }

    private func caption(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = .preferredFont(forTextStyle: .footnote)
        l.textColor = .secondaryLabel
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
        tokenField.text = d.string(forKey: GwConfig.keyToken)
    }

    @objc private func close() {
        dismiss(animated: true)
    }

    @objc private func save() {
        let d = UserDefaults.standard
        d.set(lanField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", forKey: GwConfig.keyLan)
        d.set(wanField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", forKey: GwConfig.keyWan)
        d.set(tokenField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", forKey: GwConfig.keyToken)
        d.set(netSegment.selectedSegmentIndex == 1, forKey: GwConfig.keyUseWan)
        d.synchronize()
        let cb = onSave
        dismiss(animated: true) { cb?() }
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

    private func showToast(_ text: String) {
        let a = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        present(a, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { a.dismiss(animated: true) }
    }
}

extension SettingsViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}
