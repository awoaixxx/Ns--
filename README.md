# NSMJ（nodeseek-swiftui）

自己写的 SwiftUI NodeSeek iOS 客户端（非官方）。iOS 17+，仅 iPhone。
分层：Views / ViewModels / Repositories / Parsing / Networking / Models。
HTML 解析用 SwiftSoup；登录走 WKWebView 手动完成，Cookie 存 Keychain；
原生请求被 Cloudflare 拦时隐藏 WKWebView 提取 outerHTML 兜底。
