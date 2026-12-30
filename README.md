# 光伏终端 iOS 版（PVTerminal）

原生 WebView 壳 App：全屏加载网关页面 `http://172.16.0.54:8899/`（外网可切 `gw.tb506.com:56873`）。
关键点：WebView 钉满整屏、不读安全区，页面的 `window.innerHeight` 就是整屏高度，
所以底栏能真正贴到屏幕最底，不再受 Safari 那 41pt 的限制。

## 目录

```
PVTerminal/
├── PVTerminal.xcodeproj/          直接可打开的 Xcode 工程（含共享 Scheme）
├── PVTerminal/
│   ├── AppDelegate.swift
│   ├── SceneDelegate.swift
│   ├── WebViewController.swift    全屏 WKWebView + 两指长按进设置
│   ├── SettingsViewController.swift 内网/外网地址、令牌、清缓存
│   ├── GwConfig.swift             地址与令牌存取
│   ├── Info.plist                 ATS 放行 http、本地网络权限说明
│   └── Assets.xcassets/AppIcon.appiconset/AppIcon.png（1024）
├── build_ipa.sh                   macOS 上一键编译未签名 ipa
└── .github/workflows/build-ios.yml 免费云端 macOS 编译（Actions）
```

## 三种编译路线

### 路线一：免费云端编译（推荐，20 分钟左右，不用装虚拟机）

1. 把 `PVTerminal` 整个目录推到一个 GitHub 仓库（public 或 private 都行）。
2. 仓库 Actions 页面手动跑 `build-ios-ipa`，或直接 push 到 main 触发。
3. 跑完在 Artifacts 里下载 `PVTerminal-unsigned`（里面是 `PVTerminal-unsigned.ipa`）。
4. 用爱思助手（i4Tools）或 Sideloadly 在 Windows 上拿免费 Apple ID 签名安装：
   - 爱思助手 → 工具箱 → IPA 签名 → 选 ipa → 登录 Apple ID → 签名 → 安装到设备；
   - 免费账号签的 App 有效期 7 天，到期重新签一次即可。
5. 首次打开若提示“不受信任的开发者”，去 设置 → 通用 → VPN与设备管理 里信任证书。

### 路线二：云端 Mac 租用

MacinCloud / MacStadium / 国内云 Mac 实例，装 Xcode 后 `bash build_ipa.sh`，
再把 `build/PVTerminal-unsigned.ipa` 拿回 Windows 签名安装（同路线一第 4 步）。

### 路线三：本机 Windows 跑 macOS 虚拟机

需要：管理员权限（装 VMware/VirtualBox + 虚拟化补丁）、关掉 Hyper-V/VBS 才能拿到硬件虚拟化、
下载 macOS 安装镜像 10~15GB、Xcode 6~8GB、虚拟机磁盘 60GB 以上。
权限上本机现在是非管理员的沙箱会话，装虚拟化软件会弹 UAC，需要人工点“是”，
并且 VirtualBox/VMware 这条路还得再解决“在 Windows 上制作 macOS 启动镜像”的问题
（Apple 只提供 .pkg/.dmg，通常得在 Mac 上转换）。因此本路线耗时数小时、成功率不稳定。

## App 内怎么用

- 首次启动默认连内网 `http://172.16.0.54:8899/`，页面自己会弹登录遮罩；勾“记住密码”后下次自动填。
- **两指长按屏幕任意位置** 打开“服务器设置”：改内网/外网地址、访问令牌、清缓存、切换线路。
- 页面版本号仍是网关 `page.html` 的版本号，App 版本号在设置页底部显示（1.1 / build 11）。
- **版本号规矩：App 每改一次就改一次版本号** —— 编译前先跑 `bash bump_version.sh`（小版本 +0.1、CFBundleVersion +1），不要在多次改动里复用同一个号，否则手机上分不清装的是哪一版。
- 改界面依然只改网关 `/opt/gw/page.html`，App 不用重新打包。
