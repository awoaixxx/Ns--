import SwiftUI
import UIKit
import PhotosUI
import WebKit

/// UITextView wrapper exposing selection for the Markdown toolbar.
struct MarkdownTextView: UIViewRepresentable {
    @Binding var text: String
    var controller: EditorController
    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.font = .systemFont(ofSize: 16)
        tv.backgroundColor = .clear
        tv.delegate = context.coordinator
        controller.textView = tv
        return tv
    }
    func updateUIView(_ tv: UITextView, context: Context) {
        if tv.text != text { tv.text = text }
        controller.textView = tv
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownTextView
        init(_ p: MarkdownTextView) { parent = p }
        func textViewDidChange(_ tv: UITextView) { parent.text = tv.text }
    }
}

@MainActor
final class EditorController: ObservableObject {
    weak var textView: UITextView?
    /// Wrap selection (or placeholder, selected) with prefix/suffix; toggle off if already wrapped.
    func wrap(_ prefix: String, _ suffix: String, placeholder: String, binding: Binding<String>) {
        guard let tv = textView else { binding.wrappedValue += prefix + placeholder + suffix; return }
        let ns = tv.text as NSString
        var range = tv.selectedRange
        if range.location == NSNotFound { range = NSRange(location: ns.length, length: 0) }
        let selected = range.length > 0 ? ns.substring(with: range) : placeholder
        // toggle: already wrapped?
        let preLen = (prefix as NSString).length, sufLen = (suffix as NSString).length
        if range.location >= preLen, range.location + range.length + sufLen <= ns.length,
           ns.substring(with: NSRange(location: range.location - preLen, length: preLen)) == prefix,
           ns.substring(with: NSRange(location: range.location + range.length, length: sufLen)) == suffix {
            let new = ns.replacingCharacters(in: NSRange(location: range.location - preLen,
                                                          length: preLen + range.length + sufLen), with: selected)
            tv.text = new; binding.wrappedValue = new
            tv.selectedRange = NSRange(location: range.location - preLen, length: (selected as NSString).length)
            return
        }
        let replacement = prefix + selected + suffix
        let new = ns.replacingCharacters(in: range, with: replacement)
        tv.text = new; binding.wrappedValue = new
        tv.selectedRange = NSRange(location: range.location + preLen, length: (selected as NSString).length)
        tv.becomeFirstResponder()
    }
    /// Line-start prefix (heading/quote/list); toggle off if present.
    func linePrefix(_ prefix: String, placeholder: String, binding: Binding<String>) {
        guard let tv = textView else { binding.wrappedValue += "\n" + prefix + placeholder; return }
        let ns = tv.text as NSString
        var range = tv.selectedRange
        if range.location == NSNotFound { range = NSRange(location: ns.length, length: 0) }
        let lineRange = ns.lineRange(for: NSRange(location: min(range.location, ns.length), length: 0))
        let line = ns.substring(with: lineRange)
        if line.hasPrefix(prefix) {
            let new = ns.replacingCharacters(in: NSRange(location: lineRange.location, length: (prefix as NSString).length), with: "")
            tv.text = new; binding.wrappedValue = new
        } else if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let ins = prefix + placeholder
            let new = ns.replacingCharacters(in: range, with: ins)
            tv.text = new; binding.wrappedValue = new
            tv.selectedRange = NSRange(location: range.location + (prefix as NSString).length,
                                       length: (placeholder as NSString).length)
        } else {
            let new = ns.replacingCharacters(in: NSRange(location: lineRange.location, length: 0), with: prefix)
            tv.text = new; binding.wrappedValue = new
            tv.selectedRange = NSRange(location: range.location + (prefix as NSString).length, length: range.length)
        }
        tv.becomeFirstResponder()
    }
    func insert(_ s: String, binding: Binding<String>, selectRange: NSRange? = nil) {
        guard let tv = textView else { binding.wrappedValue += s; return }
        let ns = tv.text as NSString
        var range = tv.selectedRange
        if range.location == NSNotFound { range = NSRange(location: ns.length, length: 0) }
        let new = ns.replacingCharacters(in: range, with: s)
        tv.text = new; binding.wrappedValue = new
        if let sr = selectRange {
            tv.selectedRange = NSRange(location: range.location + sr.location, length: sr.length)
        } else {
            tv.selectedRange = NSRange(location: range.location + (s as NSString).length, length: 0)
        }
        tv.becomeFirstResponder()
    }
}

struct MarkdownToolbar: View {
    @Binding var text: String
    @ObservedObject var controller: EditorController
    var onPreview: () -> Void
    var onPickImage: () -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                tool("eye", "预览") { onPreview() }
                tool("bold", "粗体") { controller.wrap("**", "**", placeholder: "粗体文字", binding: $text) }
                tool("italic", "斜体") { controller.wrap("*", "*", placeholder: "斜体文字", binding: $text) }
                tool("strikethrough", "删除线") { controller.wrap("~~", "~~", placeholder: "删除文字", binding: $text) }
                tool("textformat.size", "标题") { controller.linePrefix("## ", placeholder: "标题", binding: $text) }
                tool("link", "链接") {
                    controller.wrap("[", "](https://)", placeholder: "链接文字", binding: $text)
                }
                tool("photo", "图片") { onPickImage() }
                tool("chevron.left.forwardslash.chevron.right", "代码") {
                    controller.wrap("`", "`", placeholder: "code", binding: $text)
                }
                tool("curlybraces", "代码块") {
                    controller.insert("\n```\n代码\n```\n", binding: $text, selectRange: NSRange(location: 5, length: 2))
                }
                tool("text.quote", "引用") { controller.linePrefix("> ", placeholder: "引用文字", binding: $text) }
                tool("list.bullet", "无序列表") { controller.linePrefix("- ", placeholder: "列表项", binding: $text) }
                tool("list.number", "有序列表") { controller.linePrefix("1. ", placeholder: "列表项", binding: $text) }
                tool("minus", "分割线") { controller.insert("\n---\n", binding: $text) }
                tool("tablecells", "表格") {
                    controller.insert("\n| 列1 | 列2 |\n| --- | --- |\n| 内容 | 内容 |\n", binding: $text)
                }
                // 以下均为 NodeSeek 论坛实测支持的扩展写法（兼容性测试帖 post-255160、
                // tabs/details 教程 post-661603）；高亮==/上下标/剧透||/脚注未确认，不提供。
                tool("checklist", "任务") { controller.linePrefix("- [ ] ", placeholder: "待办事项", binding: $text) }
                tool("rectangle.compress.vertical", "折叠") {
                    controller.insert("\n::: details 点击展开\n折叠内容\n:::\n", binding: $text,
                                      selectRange: NSRange(location: 13, length: 4))
                }
                tool("rectangle.split.2x1", "Tabs") {
                    controller.insert("\n:::: tabs\n::: tab-item 标签1\n内容1\n:::\n::: tab-item 标签2\n内容2\n:::\n::::\n",
                                      binding: $text, selectRange: NSRange(location: 24, length: 3))
                }
                tool("exclamationmark.bubble", "提示") {
                    controller.insert("\n> [!NOTE]\n> 提示内容\n", binding: $text,
                                      selectRange: NSRange(location: 13, length: 4))
                }
                tool("function", "公式") { controller.wrap("$", "$", placeholder: "a^2+b^2=c^2", binding: $text) }
                tool("at", "提及") { controller.insert("@", binding: $text) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .background(.ultraThinMaterial)
    }
    private func tool(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 16))
                Text(label).font(.system(size: 9))
            }
            .frame(width: 46, height: 40)
            .foregroundColor(.primary)
        }
    }
}

struct EditorSheet: View {
    enum Mode { case reply(postID: Int), edit(commentID: String, initial: String), newPost }
    var mode: Mode
    var onDone: () -> Void
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var local: LocalStore
    @State private var title = ""
    @State private var text: String
    @State private var category: Category = .daily
    @State private var sending = false
    @State private var error: String?
    @State private var showPreview = false
    @State private var showStickers = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showNodeImageAuth = false
    @State private var uploading = false
    @State private var uploadProgress: Double = 0
    @StateObject private var controller = EditorController()

    init(mode: Mode, onDone: @escaping () -> Void) {
        self.mode = mode; self.onDone = onDone
        if case .edit(_, let initial) = mode { _text = State(initialValue: initial) }
        else { _text = State(initialValue: "") }
    }
    private var navTitle: String {
        switch mode { case .reply: return "回复"; case .edit: return "重新编辑"; case .newPost: return settings.t("发帖") }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if case .newPost = mode {
                    TextField("标题", text: $title).font(settings.font(17, weight: .semibold))
                        .padding(.horizontal, 16).padding(.vertical, 12)
                    Divider()
                    Picker("板块", selection: $category) {
                        ForEach(Category.allCases.filter { $0.slug != nil }) { c in Text(c.rawValue).tag(c) }
                    }
                    .pickerStyle(.menu).padding(.horizontal, 16)
                    Divider()
                }
                MarkdownTextView(text: $text, controller: controller)
                    .padding(.horizontal, 10)
                if showStickers {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 8) {
                        ForEach(local.stickers, id: \.self) { s in
                            Button(s) { controller.insert(s, binding: $text) }.font(.system(size: 26))
                        }
                    }
                    .padding(10).background(Color.secondary.opacity(0.06))
                }
                if uploading {
                    HStack(spacing: 10) {
                        ProgressView(value: uploadProgress)
                        Text("上传到 NodeImage 图床… \(Int(uploadProgress * 100))%")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                }
                MarkdownToolbar(text: $text, controller: controller,
                                onPreview: { showPreview = true },
                                onPickImage: {
                                    if NodeImageKey.isAuthorized { showPhotoPicker = true }
                                    else { showNodeImageAuth = true }
                                })
            }
            .navigationTitle(navTitle).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(settings.t("取消")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(sending ? "发送中…" : settings.t("发送")) { Task { await send() } }
                        .disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || (isNewPost && title.trimmingCharacters(in: .whitespaces).isEmpty))
                }
                ToolbarItem(placement: .bottomBar) {
                    Button { showStickers.toggle() } label: { Image(systemName: "face.smiling") }
                }
            }
            .sheet(isPresented: $showPreview) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if !title.isEmpty { Text(title).font(settings.font(22, weight: .bold)) }
                            BlocksView(blocks: MarkdownRender.blocks(text))
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .navigationTitle("预览").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) {
                        Button("关闭") { showPreview = false } } }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showNodeImageAuth) {
                NodeImageAuthSheet { showPhotoPicker = true }
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        uploading = true; uploadProgress = 0
                        do {
                            let url = try await ActionRepository().uploadImage(data: data, filename: "image.jpg") { p in
                                Task { @MainActor in uploadProgress = p }
                            }
                            controller.insert("\n![图片](\(url))\n", binding: $text)
                        } catch { self.error = "图片上传失败：\(error.localizedDescription)" }
                        uploading = false
                    }
                    photoItem = nil
                }
            }
            .alert("提示", isPresented: .constant(error != nil)) {
                Button("好") { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    private var isNewPost: Bool { if case .newPost = mode { return true }; return false }
    private func send() async {
        sending = true; defer { sending = false }
        do {
            switch mode {
            case .reply(let pid): try await ActionRepository().reply(postID: pid, content: text)
            case .edit(let cid, _): try await ActionRepository().editComment(commentID: cid, content: text)
            case .newPost: _ = try await ActionRepository().newPost(title: title, content: text, category: category)
            }
            onDone(); dismiss()
        } catch {
            self.error = "发送失败：\(error.localizedDescription)\n（站点写入可能需要动态签名/CF 验证，内容已保留，可复制后到网页发送）"
        }
    }
}

// MARK: - NodeImage 图床授权（参考 NS Connect 流程）
// 打开 nodeimage.com（与 NodeSeek 账号互通，WebView 共用登录 Cookie），
// 自动点授权入口、自动读取页面里的 API Key；读不到可手动填 Key 兜底。
struct NodeImageAuthSheet: View {
    var onAuthorized: () -> Void
    @Environment(\.dismiss) var dismiss
    @State private var manualKey = ""
    @State private var showManual = false
    var body: some View {
        NavigationStack {
            NodeImageAuthWebView {
                onAuthorized(); dismiss()
            }
            .navigationTitle("授权 NodeImage").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("填 Key") { showManual = true }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("NodeImage 是 NodeSeek 自己的图床，用 NodeSeek 账号授权后自动保存 Key；自动读取失败可点右上角手动填")
                    .font(.footnote).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity).padding(10).background(.ultraThinMaterial)
            }
            .alert("填入 NodeImage API Key", isPresented: $showManual) {
                TextField("API Key", text: $manualKey)
                Button("保存") {
                    NodeImageKey.save(manualKey)
                    if NodeImageKey.isAuthorized { onAuthorized(); dismiss() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("在 nodeimage.com 登录后，个人中心 / API 设置里可查看")
            }
        }
    }
}

struct NodeImageAuthWebView: UIViewRepresentable {
    var onKey: () -> Void
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = NSConfig.userAgent
        context.coordinator.webView = wv
        context.coordinator.onKey = onKey
        wv.load(URLRequest(url: URL(string: "https://www.nodeimage.com/")!))
        context.coordinator.startPolling()
        return wv
    }
    func updateUIView(_ wv: WKWebView, context: Context) {}
    func dismantleUIView(_ wv: WKWebView, coordinator: Coordinator) { coordinator.stop() }
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject {
        weak var webView: WKWebView?
        var onKey: (() -> Void)?
        private var timer: Timer?
        private var done = false
        private var clickedAuth = false
        func startPolling() {
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                guard let self, !self.done, let wv = self.webView else { return }
                Task { @MainActor in await self.poll(wv) }
            }
        }
        func stop() { timer?.invalidate(); timer = nil }
        @MainActor private func poll(_ wv: WKWebView) async {
            guard !done else { return }
            // 1) 页面里已有 Key 输入框的值 / 已登录时接口返回的 api_key
            let js = """
            (async () => {
              const input = document.getElementById('apiKeyInput');
              if (input && input.value && input.value.length > 8) return input.value;
              try {
                const r = await fetch('https://api.nodeimage.com/api/user/api-key', {credentials: 'include'});
                if (r.ok) { const j = await r.json(); if (j && j.api_key) return j.api_key; }
              } catch (e) {}
              return '';
            })()
            """
            if let key = (try? await wv.evaluateJavaScript(js)) as? String,
               key.trimmingCharacters(in: .whitespacesAndNewlines).count > 8 {
                done = true; stop()
                NodeImageKey.save(key)
                onKey?()
                return
            }
            // 2) 还没授权：自动点页面里的授权入口（只点一次，之后等用户完成）
            if !clickedAuth {
                clickedAuth = true
                _ = try? await wv.evaluateJavaScript(
                    "document.getElementById('startAuthBtn')?.click()")
            }
        }
    }
}
