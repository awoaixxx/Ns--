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
        controller.textView = tv
        // 中文输入法组合态（markedText）期间不回写文本，
        // 否则会打断拼音组合、丢字。
        guard tv.markedTextRange == nil else { return }
        if tv.text != text { tv.text = text }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MarkdownTextView
        init(_ p: MarkdownTextView) { parent = p }
        func textViewDidChange(_ tv: UITextView) {
            // 组合态不回写 binding；组合结束会再触发一次 didChange 同步。
            guard tv.markedTextRange == nil else { return }
            parent.text = tv.text
        }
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
            let preLen = (prefix as NSString).length
            let new = ns.replacingCharacters(in: NSRange(location: lineRange.location, length: preLen), with: "")
            tv.text = new; binding.wrappedValue = new
            // 取消前缀后恢复选区（整体左移前缀长度，不越过行首）。
            tv.selectedRange = NSRange(
                location: max(lineRange.location, range.location - preLen),
                length: range.length)
        } else if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // 空行在行首插入，不替换（可能跨多行的）当前选区。
            let ins = prefix + placeholder
            let new = ns.replacingCharacters(
                in: NSRange(location: lineRange.location, length: 0), with: ins)
            tv.text = new; binding.wrappedValue = new
            tv.selectedRange = NSRange(location: lineRange.location + (prefix as NSString).length,
                                       length: (placeholder as NSString).length)
        } else {
            let new = ns.replacingCharacters(in: NSRange(location: lineRange.location, length: 0), with: prefix)
            tv.text = new; binding.wrappedValue = new
            tv.selectedRange = NSRange(location: range.location + (prefix as NSString).length, length: range.length)
        }
        tv.becomeFirstResponder()
    }
    /// 多级行首前缀递增（标题 `#` 1–6 级、嵌套引用 `>` 1–3 级）：
    /// 每次点击增加一级，达到上限后再点一次清除前缀回到普通正文。
    /// 旧 linePrefix 第二次点击就整段删掉，标题/引用没法递增嵌套。
    func cycleLinePrefix(symbol: Character, maxLevel: Int, placeholder: String,
                         binding: Binding<String>) {
        let symStr = String(symbol)
        guard let tv = textView else {
            binding.wrappedValue += "\n\(symStr) \(placeholder)"
            return
        }
        let ns = tv.text as NSString
        var range = tv.selectedRange
        if range.location == NSNotFound { range = NSRange(location: ns.length, length: 0) }
        let lineRange = ns.lineRange(for: NSRange(location: min(range.location, ns.length), length: 0))
        let line = ns.substring(with: lineRange)

        // 统计当前行首连续 symbol 数量及紧随的单个空格
        var level = 0
        var idx = line.startIndex
        while idx < line.endIndex && line[idx] == symbol {
            level += 1
            idx = line.index(after: idx)
        }
        var existingPrefixLen = level
        if level > 0, idx < line.endIndex, line[idx] == " " {
            existingPrefixLen += 1
        }

        if level == 0 {
            let newPrefix = "\(symStr) "
            let newPrefixLen = (newPrefix as NSString).length
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let ins = newPrefix + placeholder
                let new = ns.replacingCharacters(
                    in: NSRange(location: lineRange.location, length: 0), with: ins)
                tv.text = new
                binding.wrappedValue = new
                tv.selectedRange = NSRange(
                    location: lineRange.location + newPrefixLen,
                    length: (placeholder as NSString).length)
            } else {
                let new = ns.replacingCharacters(
                    in: NSRange(location: lineRange.location, length: 0), with: newPrefix)
                tv.text = new
                binding.wrappedValue = new
                tv.selectedRange = NSRange(
                    location: range.location + newPrefixLen,
                    length: range.length)
            }
        } else if level < maxLevel {
            let newPrefix = String(repeating: symStr, count: level + 1) + " "
            let newPrefixLen = (newPrefix as NSString).length
            let new = ns.replacingCharacters(
                in: NSRange(location: lineRange.location, length: existingPrefixLen),
                with: newPrefix)
            tv.text = new
            binding.wrappedValue = new
            let delta = newPrefixLen - existingPrefixLen
            tv.selectedRange = NSRange(
                location: max(lineRange.location, range.location + delta),
                length: range.length)
        } else {
            // 达到最大层级后再次点击：清除前缀
            let new = ns.replacingCharacters(
                in: NSRange(location: lineRange.location, length: existingPrefixLen),
                with: "")
            tv.text = new
            binding.wrappedValue = new
            tv.selectedRange = NSRange(
                location: max(lineRange.location, range.location - existingPrefixLen),
                length: range.length)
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
    @Binding var showStickers: Bool
    @ObservedObject var controller: EditorController
    var showPreviewButton: Bool = true
    var onPreview: () -> Void
    var onPickImage: () -> Void
    var onDismissKeyboard: () -> Void
    /// 图片上传中禁用选图，防并发上传互相覆盖插入位置。
    var pickImageDisabled: Bool = false
    @EnvironmentObject var settings: AppSettings
    @State private var expanded: Bool

    init(text: Binding<String>,
         showStickers: Binding<Bool>,
         controller: EditorController,
         showPreviewButton: Bool = true,
         onPreview: @escaping () -> Void,
         onPickImage: @escaping () -> Void,
         onDismissKeyboard: @escaping () -> Void,
         startExpanded: Bool = false,
         pickImageDisabled: Bool = false) {
        _text = text
        _showStickers = showStickers
        self.controller = controller
        self.showPreviewButton = showPreviewButton
        self.onPreview = onPreview
        self.onPickImage = onPickImage
        self.onDismissKeyboard = onDismissKeyboard
        self.pickImageDisabled = pickImageDisabled
        _expanded = State(initialValue: startExpanded)
    }

    var body: some View {
        VStack(spacing: 0) {
            if expanded {
                // 全宽 4 列 × 3 行网格：仅保留 NodeSeek 实测支持的进阶排版语法
                // （对应 post-28029 / post-661603 / post-563925 / post-289509）
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                    spacing: 8
                ) {
                    gridTool("textformat.size", "标题") {
                        controller.cycleLinePrefix(symbol: "#", maxLevel: 6, placeholder: "标题", binding: $text)
                    }
                    gridTool("text.quote", "引用") {
                        controller.cycleLinePrefix(symbol: ">", maxLevel: 3, placeholder: "引用文字", binding: $text)
                    }
                    gridTool("curlybraces", "代码块") {
                        controller.insert("\n```\n代码\n```\n", binding: $text,
                                          selectRange: NSRange(location: 5, length: 2))
                    }
                    gridTool("list.bullet", "无序列表") {
                        controller.linePrefix("- ", placeholder: "列表项", binding: $text)
                    }
                    gridTool("list.number", "有序列表") {
                        controller.linePrefix("1. ", placeholder: "列表项", binding: $text)
                    }
                    gridTool("checklist", "任务清单") {
                        controller.linePrefix("- [ ] ", placeholder: "待办事项", binding: $text)
                    }
                    gridTool("tablecells", "表格") {
                        controller.insert(
                            "\n| 列1 | 列2 |\n| :---: | :---: |\n| 内容 | 内容 |\n",
                            binding: $text
                        )
                    }
                    gridTool("photo.on.rectangle.angled", "并排图") {
                        controller.insert(
                            "\n| 图1 | 图2 |\n| :---: | :---: |\n| ![图1](https://) | ![图2](https://) |\n",
                            binding: $text,
                            selectRange: NSRange(location: 39, length: 8)
                        )
                    }
                    gridTool("rectangle.compress.vertical", "折叠") {
                        // NodeSeek 必须带空格 ::: details，去空格服务端
                        // 不识别成 <details>（本版文档覆盖 1.1.31 模板）。
                        controller.insert(
                            "\n::: details 点击展开详细内容\n这里是被隐藏的内容\n:::\n",
                            binding: $text,
                            selectRange: NSRange(location: 22, length: 9)
                        )
                    }
                    gridTool("rectangle.split.2x1", "Tabs") {
                        controller.insert(
                            "\n:::: tabs\n::: tab-item 标签1\n内容1\n:::\n\n::: tab-item 标签2\n内容2\n:::\n::::\n",
                            binding: $text,
                            selectRange: NSRange(location: 24, length: 3)
                        )
                    }
                    // Callout 提示框（post-255160 实测 5 种 + +/- 折叠）：
                    // 1.1.31 按当时文档移除提示，本版文档补齐菜单与渲染。
                    Menu {
                        Button("NOTE（注意 · 蓝）") {
                            controller.insert("\n> [!NOTE]\n> 注意内容\n", binding: $text,
                                              selectRange: NSRange(location: 13, length: 4))
                        }
                        Button("TIP（提示 · 绿）") {
                            controller.insert("\n> [!TIP]\n> 提示内容\n", binding: $text,
                                              selectRange: NSRange(location: 12, length: 4))
                        }
                        Button("IMPORTANT（重要 · 紫）") {
                            controller.insert("\n> [!IMPORTANT]\n> 重要内容\n", binding: $text,
                                              selectRange: NSRange(location: 18, length: 4))
                        }
                        Button("WARNING（警告 · 黄）") {
                            controller.insert("\n> [!WARNING]\n> 警告内容\n", binding: $text,
                                              selectRange: NSRange(location: 16, length: 4))
                        }
                        Button("CAUTION（警示 · 红）") {
                            controller.insert("\n> [!CAUTION] 自定义标题\n> 警示内容\n", binding: $text,
                                              selectRange: NSRange(location: 22, length: 4))
                        }
                        Divider()
                        Button("默认收起（-）") {
                            controller.insert("\n> [!NOTE]-\n> 默认折叠内容\n", binding: $text,
                                              selectRange: NSRange(location: 14, length: 6))
                        }
                        Button("默认展开可折叠（+）") {
                            controller.insert("\n> [!WARNING]+\n> 默认展开可折叠内容\n", binding: $text,
                                              selectRange: NSRange(location: 17, length: 9))
                        }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: "exclamationmark.bubble")
                                .font(.system(size: 16, weight: .medium))
                            Text("提示框")
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .foregroundColor(.primary)
                        .background(Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    gridTool("minus", "分割线") {
                        controller.insert("\n---\n", binding: $text)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))

                Divider()
            }

            // 常驻底栏：左侧横向可滚高频行内格式 + 右侧固定（表情 / 更多格式 / 收起键盘）
            HStack(spacing: 4) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        quickTool("photo", label: "图片", disabled: pickImageDisabled) { onPickImage() }
                        quickTool("bold", label: "粗体") {
                            controller.wrap("**", "**", placeholder: "粗体文字", binding: $text)
                        }
                        quickTool("italic", label: "斜体") {
                            controller.wrap("*", "*", placeholder: "斜体文字", binding: $text)
                        }
                        quickTool("strikethrough", label: "删除线") {
                            controller.wrap("~~", "~~", placeholder: "删除文字", binding: $text)
                        }
                        quickTool("link", label: "链接") {
                            controller.wrap("[", "](https://)", placeholder: "链接文字", binding: $text)
                        }
                        quickTool("chevron.left.forwardslash.chevron.right", label: "代码") {
                            controller.wrap("`", "`", placeholder: "code", binding: $text)
                        }
                        // 预览（回复模式）/粗斜体（发帖模式）移常驻栏末尾，
                        // 展开网格加提示框后仍整齐 4×3 共 12 项。
                        if showPreviewButton {
                            quickTool("eye", label: "预览") { onPreview() }
                        } else {
                            quickTool("bold.italic.underline", label: "粗斜体") {
                                controller.wrap("***", "***", placeholder: "重点文字", binding: $text)
                            }
                        }
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 4)
                }

                Divider()
                    .frame(height: 22)
                    .padding(.horizontal, 2)

                HStack(spacing: 2) {
                    actionIconButton(
                        "face.smiling",
                        active: showStickers,
                        accessibility: showStickers ? "关闭表情" : "打开表情"
                    ) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            if !showStickers { expanded = false }
                            showStickers.toggle()
                        }
                    }

                    actionIconButton(
                        expanded ? "chevron.down.circle.fill" : "plus.circle",
                        active: expanded,
                        accessibility: expanded ? "收起更多格式" : "展开更多格式"
                    ) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            if !expanded { showStickers = false }
                            expanded.toggle()
                        }
                    }

                    actionIconButton(
                        "keyboard.chevron.compact.down",
                        active: false,
                        accessibility: "收起键盘"
                    ) {
                        onDismissKeyboard()
                    }
                }
                .padding(.trailing, 8)
            }
            .frame(height: 48)
        }
        .background(.ultraThinMaterial)
    }

    private func quickTool(_ icon: String, label: String, disabled: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 38, height: 36)
                .foregroundColor(disabled ? .secondary : .primary)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    private func gridTool(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .foregroundColor(.primary)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func actionIconButton(_ icon: String, active: Bool, accessibility: String,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 36, height: 36)
                .foregroundColor(active ? settings.accent : .primary)
        }
        .accessibilityLabel(accessibility)
    }
}

struct EditorSheet: View {
    enum Mode {
        case reply(postID: Int, initial: String, expandFormats: Bool)
        case edit(commentID: String, initial: String)
        case newPost
        /// 编辑自己的主题帖：回填标题/正文/分类/可见等级
        case editPost(postID: Int, title: String, content: String, category: Category, rank: Int)
    }
    var mode: Mode
    var onDone: () -> Void
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var local: LocalStore
    @State private var title = ""
    @State private var text: String
    @State private var category: Category = .daily
    /// 阅读限制 rank：0 公开 / 1–6 / 255 私密
    @State private var rank: Int = 0
    @State private var showPreviewTab = false
    @State private var sending = false
    @State private var error: String?
    @State private var showPreview = false
    @State private var showStickers = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showNodeImageAuth = false
    @State private var uploading = false
    @State private var uploadProgress: Double = 0
    @State private var confirmFee: String?
    @State private var showDiscardConfirm = false
    @StateObject private var controller = EditorController()
    /// 打开时的初始内容：放弃确认只在真正改过时才弹，
    /// 编辑已有评论/帖子未改动直接取消不打扰。
    private let initialText: String
    private let initialTitle: String
    private let initialCategory: Category
    private let initialRank: Int

    init(mode: Mode, onDone: @escaping () -> Void) {
        self.mode = mode; self.onDone = onDone
        switch mode {
        case .reply(_, let initial, _):
            _text = State(initialValue: initial)
            initialText = initial; initialTitle = ""
            initialCategory = .daily; initialRank = 0
        case .edit(_, let initial):
            _text = State(initialValue: initial)
            initialText = initial; initialTitle = ""
            initialCategory = .daily; initialRank = 0
        case .editPost(_, let t, let c, let cat, let r):
            _text = State(initialValue: c)
            _title = State(initialValue: t)
            _category = State(initialValue: cat)
            _rank = State(initialValue: r)
            initialText = c; initialTitle = t
            initialCategory = cat; initialRank = r
        case .newPost:
            _text = State(initialValue: "")
            initialText = ""; initialTitle = ""
            initialCategory = .daily; initialRank = 0
        }
    }
    private var expandFormats: Bool {
        if case .reply(_, _, let expand) = mode { return expand }
        return false
    }
    private var isPostMode: Bool {
        switch mode { case .newPost, .editPost: return true; default: return false }
    }
    private var navTitle: String {
        switch mode {
        case .reply: return "回复"
        case .edit: return "重新编辑"
        case .newPost: return "发新帖"
        case .editPost: return "编辑帖子"
        }
    }
    private var canSend: Bool {
        // 上传中不许发布：图片 Markdown 还没插入正文，提前发会丢图。
        !sending && !uploading
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!isPostMode || !title.trimmingCharacters(in: .whitespaces).isEmpty)
    }
    private var isPreviewing: Bool { isPostMode && showPreviewTab }
    private var hasUnsavedChanges: Bool {
        text != initialText || title != initialTitle
            || (isPostMode && (category != initialCategory || rank != initialRank))
    }
    private func requestDismiss() {
        if hasUnsavedChanges { showDiscardConfirm = true } else { dismiss() }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isPostMode { postHeader; categoryChips; visibilityChips }
                if isPostMode {
                    TextField("标题", text: $title).font(settings.font(17, weight: .semibold))
                        .padding(.horizontal, 16).padding(.vertical, 12)
                    Divider()
                    HStack(spacing: 22) {
                        tabLabel("编辑", active: !showPreviewTab) { showPreviewTab = false }
                        tabLabel("预览", active: showPreviewTab) { showPreviewTab = true }
                        Spacer()
                    }
                    .padding(.horizontal, 16).padding(.top, 8)
                    Divider()
                }
                if isPostMode && showPreviewTab {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if !title.isEmpty { Text(title).font(settings.font(22, weight: .bold)) }
                            BlocksView(blocks: MarkdownRender.blocks(text))
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    ZStack(alignment: .topLeading) {
                        MarkdownTextView(text: $text, controller: controller)
                            .padding(.horizontal, 10)
                        if text.isEmpty {
                            Text(isPostMode ? "说点什么，支持 Markdown" : "写下你的回复，支持 Markdown")
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 16).padding(.top, 10)
                                .allowsHitTesting(false)
                        }
                    }
                }
                if showStickers && !isPreviewing {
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
                        Text(verbatim: "上传到 NodeImage 图床… \(Int(uploadProgress * 100))%")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                }
                // 预览 Tab 隐藏编辑工具栏：预览态插语法看不见效果还改文。
                if !isPreviewing {
                    Divider()
                    MarkdownToolbar(
                        text: $text,
                        showStickers: $showStickers,
                        controller: controller,
                        showPreviewButton: !isPostMode,
                        onPreview: {
                            if isPostMode { showPreviewTab = true } else { showPreview = true }
                        },
                        onPickImage: {
                            guard !uploading else { return }
                            if NodeImageKey.isAuthorized { showPhotoPicker = true }
                            else { showNodeImageAuth = true }
                        },
                        onDismissKeyboard: {
                            UIApplication.shared.sendAction(
                                #selector(UIResponder.resignFirstResponder),
                                to: nil, from: nil, for: nil)
                        },
                        startExpanded: expandFormats,
                        pickImageDisabled: uploading
                    )
                }
            }
            .navigationBarHidden(isPostMode)
            .navigationTitle(navTitle).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isPostMode {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(settings.t("取消")) { requestDismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button(sending ? "发送中…" : settings.t("发送")) { Task { await send() } }
                            .disabled(!canSend)
                    }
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
                guard !uploading else { photoItem = nil; return }
                Task {
                    uploading = true; uploadProgress = 0
                    defer { uploading = false; photoItem = nil }
                    let data: Data
                    do {
                        guard let loaded = try await item.loadTransferable(type: Data.self) else {
                            self.error = "读取所选图片失败，请重新选择"
                            return
                        }
                        data = loaded
                    } catch {
                        self.error = "读取所选图片失败：\(error.localizedDescription)"
                        return
                    }
                    do {
                        let url = try await ActionRepository().uploadImage(data: data, filename: "image.jpg") { p in
                            Task { @MainActor in uploadProgress = p }
                        }
                        controller.insert("\n![图片](\(url))\n", binding: $text)
                    } catch { self.error = "图片上传失败：\(error.localizedDescription)" }
                }
            }
            .alert("提示", isPresented: .constant(error != nil)) {
                Button("好") { error = nil }
            } message: { Text(error ?? "") }
            .alert("确认", isPresented: .constant(confirmFee != nil)) {
                Button("取消", role: .cancel) { confirmFee = nil }
                Button("继续") { confirmFee = nil; Task { await send() } }
            } message: { Text(confirmFee ?? "") }
            // 有未发送改动时禁止下滑误关，取消走放弃确认。
            .interactiveDismissDisabled(hasUnsavedChanges || uploading || sending)
            .confirmationDialog("放弃编辑？", isPresented: $showDiscardConfirm,
                                titleVisibility: .visible) {
                Button("放弃", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            } message: {
                Text("未发送的内容将丢失")
            }
        }
    }

    // 图3顶栏：取消胶囊 / 发新帖 / 发布胶囊
    private var postHeader: some View {
        HStack {
            Button { requestDismiss() } label: {
                Text("取消").font(settings.font(16))
                    .padding(.horizontal, 22).padding(.vertical, 10)
                    .overlay(Capsule().stroke(Color.secondary.opacity(0.35)))
            }
            Spacer()
            Text(navTitle).font(settings.font(17, weight: .semibold))
            Spacer()
            Button { attemptSend() } label: {
                Text(sending ? "发布中…" : "发布").font(settings.font(16))
                    .foregroundColor(canSend ? .primary : .secondary)
                    .padding(.horizontal, 22).padding(.vertical, 10)
                    .overlay(Capsule().stroke(Color.secondary.opacity(0.35)))
            }
            .disabled(!canSend)
        }
        .foregroundColor(.primary)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
    private func chip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(settings.font(13))
                .padding(.horizontal, 14).padding(.vertical, 5)
                .background(selected ? Color.primary : Color.secondary.opacity(0.12))
                .foregroundColor(selected ? Color(.systemBackground) : .secondary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
    private var categoryChips: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Category.allCases.filter { $0.slug != nil }) { c in
                        chip(c.rawValue, selected: category == c) { category = c }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
            }
        }
    }
    private var visibilityChips: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Text("可见").font(settings.font(13)).foregroundColor(.secondary)
                    chip("公开", selected: rank == 0) { rank = 0 }
                    ForEach(1...6, id: \.self) { lv in
                        chip("Lv\(lv)", selected: rank == lv) { rank = lv }
                    }
                    chip("私密", selected: rank == 255) { rank = 255 }
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
            }
            Divider()
        }
    }
    private func tabLabel(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Text(label).font(settings.font(16, weight: active ? .semibold : .regular))
                    .foregroundColor(active ? .primary : .secondary)
                Rectangle().fill(active ? Color.orange : Color.clear)
                    .frame(width: 28, height: 3).cornerRadius(1.5)
            }
        }
        .buttonStyle(.plain)
    }
    private func attemptSend() {
        guard canSend else { return }
        // 收费确认：内版发帖 5 鸡腿；已有主题改私有 10 鸡腿
        if case .newPost = mode, category == .inside {
            confirmFee = "内版发帖收取 5 鸡腿手续费，继续发布？"
        } else if case .editPost(_, _, _, _, let oldRank) = mode, rank == 255, oldRank != 255 {
            confirmFee = "把已有帖子改为私密收取 10 鸡腿，继续？"
        } else {
            Task { await send() }
        }
    }
    private func send() async {
        guard !uploading, !sending else { return }
        sending = true; defer { sending = false }
        do {
            switch mode {
            case .reply(let pid, _, _): try await ActionRepository().reply(postID: pid, content: text)
            case .edit(let cid, _): try await ActionRepository().editComment(commentID: cid, content: text)
            case .newPost:
                _ = try await ActionRepository().newPost(title: title, content: text,
                                                         category: category, rank: rank)
            case .editPost(let pid, _, _, _, _):
                try await ActionRepository().editDiscussion(postID: pid, title: title,
                                                            content: text, category: category, rank: rank)
            }
            onDone(); dismiss()
        } catch {
            self.error = "发送失败：\(error.localizedDescription)\n（站点写入可能需要动态签名/CF 验证，内容已保留，可复制后到网页发送）"
        }
    }
}

// MARK: - NodeImage 图床授权（照 NS Connect NodeImageAuthViewController 移植）
// 打开 nodeimage.com（与 NodeSeek 账号互通，WebView 共用登录 Cookie），
// 自动点授权入口；授权完成靠页面 postMessage 桥 + 焦点/可见事件触发提取：
// 登录后点一次页面「API」按钮（apiBtn）才会填充 apiKeyInput，再轮询读框，
// 另拉同源 /api/user/status 兜底。提取成功自动存 Keychain 并提示已自动添加；
// 超时未提取到显示真实原因，保留手动填 Key。
struct NodeImageAuthSheet: View {
    var onAuthorized: () -> Void
    @Environment(\.dismiss) var dismiss
    @State private var manualKey = ""
    @State private var showManual = false
    @State private var addedText: String?
    @State private var failure: String?
    var body: some View {
        NavigationStack {
            ZStack {
                NodeImageAuthWebView(onKey: { finish("已自动添加") },
                                     onFailure: { failure = $0 })
                if let addedText {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 44)).foregroundColor(.green)
                        Text(addedText).font(.headline)
                        Text("NodeImage 已授权，可直接传图")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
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
                Text(failure.map { "自动提取失败：\($0)。可点右上角手动填 Key" }
                     ?? "NodeImage 是 NodeSeek 自己的图床，用 NodeSeek 账号授权后自动保存 Key；自动读取失败可点右上角手动填")
                    .font(.footnote)
                    .foregroundColor(failure == nil ? .secondary : .red)
                    .frame(maxWidth: .infinity).padding(10).background(.ultraThinMaterial)
            }
            .alert("填入 NodeImage API Key", isPresented: $showManual) {
                TextField("API Key", text: $manualKey)
                Button("保存") {
                    NodeImageKey.save(manualKey)
                    if NodeImageKey.isAuthorized { finish("已保存") }
                    else { failure = "填入的 Key 为空" }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("在 nodeimage.com 登录后，个人中心 / API 设置里可查看")
            }
        }
    }
    private func finish(_ text: String) {
        guard addedText == nil else { return }
        failure = nil
        addedText = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            onAuthorized(); dismiss()
        }
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) { self.delegate = delegate }
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

struct NodeImageAuthWebView: UIViewRepresentable {
    var onKey: () -> Void
    var onFailure: (String) -> Void
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        // 授权按钮走 window.open 新窗口：不处理就会被弹窗拦截
        // （真机红条「无法打开授权窗口」）。对照 NS Connect
        // NodeImageAuthViewController：允许 JS 开窗 + WKUIDelegate
        // createWebViewWith 把弹窗 WebView 叠在同一视图打开。
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        // 页面 postMessage 桥：授权完成消息、焦点/可见都触发重新提取
        // （NS Connect bridge 脚本原样移植，handler 名相同）。
        cfg.userContentController.add(
            WeakScriptMessageHandler(delegate: context.coordinator),
            name: "nodeImageAuthorization")
        cfg.userContentController.addUserScript(WKUserScript(
            source: NodeImageAuthScripts.bridge,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = NSConfig.userAgent
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        context.coordinator.webView = wv
        context.coordinator.onKey = onKey
        context.coordinator.onFailure = onFailure
        Task { @MainActor in
            await WebCookieSync.pushToWebView(SessionStore.shared.currentCookies)
            wv.load(URLRequest(url: URL(string: "https://www.nodeimage.com/")!))
        }
        context.coordinator.startPolling()
        return wv
    }
    func updateUIView(_ wv: WKWebView, context: Context) {}
    func dismantleUIView(_ wv: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        wv.configuration.userContentController
            .removeScriptMessageHandler(forName: "nodeImageAuthorization")
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate,
                             WKScriptMessageHandler {
        weak var webView: WKWebView?
        private var popupWebView: WKWebView?
        var onKey: (() -> Void)?
        var onFailure: ((String) -> Void)?
        private var timer: Timer?
        private var done = false
        private var didRequestAuth = false
        private var reloadedAfterAuth = false
        private var startedAt = Date()
        private var failureReported = false
        private var lastDiag = ""

        // window.open 新窗口：在同一视图叠一层弹窗 WebView 打开
        // NodeSeek 授权页，授权完成回跳 nodeimage.com 后关掉弹窗、
        // 继续提取 Key（对照 NS Connect 同名委托实现）。
        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard navigationAction.targetFrame == nil else { return nil }
            let popup = WKWebView(frame: .zero, configuration: configuration)
            popup.customUserAgent = NSConfig.userAgent
            popup.navigationDelegate = self
            popup.uiDelegate = self
            popup.translatesAutoresizingMaskIntoConstraints = false
            popupWebView?.removeFromSuperview()
            popupWebView = popup
            if let host = webView.superview ?? Optional(webView) {
                host.addSubview(popup)
                NSLayoutConstraint.activate([
                    popup.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                    popup.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                    popup.topAnchor.constraint(equalTo: host.topAnchor),
                    popup.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                ])
            }
            return popup
        }
        func webViewDidClose(_ webView: WKWebView) {
            guard webView === popupWebView else { return }
            popupWebView?.removeFromSuperview()
            popupWebView = nil
            extract()
            scheduleFollowUps()
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if webView === self.webView {
                startAuthIfNeeded()
                extract()
            } else if webView === popupWebView,
                      webView.url?.host?.lowercased().contains("nodeimage.com") == true {
                // 弹窗授权完成回跳 nodeimage.com：关弹窗，回主页面取 Key
                popupWebView?.removeFromSuperview()
                popupWebView = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.extract()
                    self?.scheduleFollowUps()
                }
            }
        }

        // 页面桥消息：api-key 直接完成；auth-message 是授权进展，
        // 分几次再提取（登录状态切换要一两秒）；user-status 只存诊断，
        // 据此再提取会形成循环（NS Connect 同样处理）。
        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == "nodeImageAuthorization", !done else { return }
            if let key = Self.apiKey(from: message.body) {
                complete(with: key)
                return
            }
            let body = message.body as? [String: Any]
            switch body?["type"] as? String {
            case "diag":
                lastDiag = (body?["reason"] as? String) ?? lastDiag
            case "auth-message":
                scheduleExtract(after: 0.25)
                scheduleFollowUps()
            case "request-api-key":
                scheduleExtract(after: 0.25)
            default:
                break
            }
        }

        private func startAuthIfNeeded() {
            guard !didRequestAuth, !done,
                  webView?.url?.host?.lowercased().contains("nodeimage.com") == true
            else { return }
            didRequestAuth = true
            webView?.evaluateJavaScript(NodeImageAuthScripts.startAuthorization)
            scheduleExtract(after: 0.8)
            scheduleFollowUps()
        }
        /// 授权/加载完成后登录状态切换要一两秒，分几次再读
        /// （NS Connect scheduleFollowUpExtractions 的 1/2.5/5/8 秒）。
        private func scheduleFollowUps() {
            for delay in [1.0, 2.5, 5.0, 8.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.extract()
                }
            }
        }
        private func scheduleExtract(after delay: TimeInterval) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.extract()
            }
        }
        func startPolling() {
            startedAt = Date()
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                guard let self, !self.done else { return }
                self.extract()
                // 30 秒还没提取到：显示真实原因（继续轮询，用户完成授权后仍可自动添加）
                if !self.failureReported,
                   Date().timeIntervalSince(self.startedAt) > 30 {
                    self.failureReported = true
                    self.onFailure?(self.lastDiag.isEmpty
                        ? "页面未返回 Key（可能还没完成授权）" : self.lastDiag)
                }
            }
        }
        func stop() {
            // 关闭后置 done，定时器/延时提取/桥消息全部失效（P1-7）
            done = true
            timer?.invalidate(); timer = nil
            popupWebView?.removeFromSuperview(); popupWebView = nil
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            reportNavigationFailure(webView, error)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            reportNavigationFailure(webView, error)
        }
        private func reportNavigationFailure(_ webView: WKWebView, _ error: Error) {
            guard !done, webView === self.webView else { return }
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return }
            if !failureReported {
                failureReported = true
                onFailure?("授权页面加载失败：\(error.localizedDescription)")
            }
        }

        private func extract() {
            guard !done, let wv = webView,
                  wv.url?.host?.lowercased().contains("nodeimage.com") == true
            else { return }
            wv.evaluateJavaScript(NodeImageAuthScripts.extractAPIKey) { [weak self] result, _ in
                if let key = result as? String, !key.isEmpty {
                    self?.complete(with: key)
                }
            }
        }
        private func complete(with raw: String) {
            guard !done else { return }
            let key = NodeImageKey.normalized(raw)
            guard key.count > 8 else { return }
            done = true; stop()
            NodeImageKey.save(key)
            // 写入后回读确认，真存进去才报已自动添加
            if NodeImageKey.isAuthorized {
                onKey?()
            } else {
                done = false
                onFailure?("Key 已提取但保存到钥匙串失败")
                startPolling()
            }
        }

        /// 从桥消息里递归找 api_key（NS Connect
        /// NodeImageAuthorizationMessage.apiKey 的等价实现）。
        private static func apiKey(from body: Any) -> String? {
            func first(in value: Any) -> String? {
                if let dict = value as? [String: Any] {
                    for k in ["api_key", "apiKey", "apikey", "x-api-key", "X-API-Key"] {
                        if let s = dict[k] as? String, !s.isEmpty { return s }
                    }
                    for (k, v) in dict where k.lowercased()
                        .replacingOccurrences(of: "-", with: "_").contains("api_key") {
                        if let s = v as? String, !s.isEmpty { return s }
                    }
                    for v in dict.values { if let s = first(in: v) { return s } }
                    return nil
                }
                if let arr = value as? [Any] {
                    for v in arr { if let s = first(in: v) { return s } }
                    return nil
                }
                if let s = value as? String,
                   let data = s.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) {
                    return first(in: obj)
                }
                return nil
            }
            guard let raw = first(in: body) else { return nil }
            let key = NodeImageKey.normalized(raw)
            return key.count > 8 ? key : nil
        }
    }
}

private enum NodeImageAuthScripts {
    // NS Connect bridge 原样：转发页面 postMessage，焦点/可见触发重提取。
    static let bridge = """
    (() => {
      if (window.__nodeSeekNodeImageBridgeInstalled) return;
      window.__nodeSeekNodeImageBridgeInstalled = true;
      const post = (payload) => {
        try {
          window.webkit?.messageHandlers?.nodeImageAuthorization?.postMessage(payload);
        } catch (_) {}
      };
      const requestAPIKey = (reason) => post({ type: 'request-api-key', reason });
      window.addEventListener('message', (event) => {
        post({ type: 'auth-message', origin: event.origin, data: event.data });
        setTimeout(() => requestAPIKey('message'), 250);
        setTimeout(() => requestAPIKey('message-delayed'), 1200);
      });
      window.addEventListener('focus', () => requestAPIKey('focus'));
      document.addEventListener('visibilitychange', () => {
        if (!document.hidden) requestAPIKey('visible');
      });
    })();
    """

    // NS Connect startAuthorization 原样：点授权入口，找不到走 connect 直达。
    static let startAuthorization = """
    (() => {
      const startButton = document.getElementById('startAuthBtn');
      if (startButton) {
        startButton.click();
        return 'clicked-startAuthBtn';
      }
      window.location.href = 'https://www.nodeseek.com/connect?target=NodeImage';
      return 'fallback-location';
    })();
    """

    // NS Connect extractAPIKey：登录后只点一次「API」按钮（apiBtn）
    // 填充 apiKeyInput，再 250ms 轮询读框；同源 /api/user/status 兜底。
    // 另加 diag 回传失败原因（未登录/无 API 按钮/Key 框为空）。
    static let extractAPIKey = """
    (() => {
      const post = (payload) => {
        try {
          window.webkit?.messageHandlers?.nodeImageAuthorization?.postMessage(payload);
        } catch (_) {}
      };
      const emitAPIKey = (apiKey) => {
        if (apiKey) post({ type: 'api-key', api_key: apiKey });
        return apiKey || '';
      };
      const isSignedIn = () => {
        const userControls = document.getElementById('userControls');
        return !userControls || getComputedStyle(userControls).display !== 'none';
      };
      const showAPIOnce = () => {
        if (window.__nodeSeekAPIButtonClicked || !isSignedIn()) return;
        const apiButton = document.getElementById('apiBtn');
        if (!apiButton) return;
        window.__nodeSeekAPIButtonClicked = true;
        apiButton.click();
      };
      const readInput = () => {
        const input = document.getElementById('apiKeyInput');
        return input && input.value ? input.value : '';
      };

      showAPIOnce();
      const immediate = emitAPIKey(readInput());
      if (immediate) return immediate;

      if (!isSignedIn()) {
        post({ type: 'diag', reason: '页面还没进入登录状态（授权未完成或登录态没同步）' });
      } else if (!document.getElementById('apiBtn')) {
        post({ type: 'diag', reason: '已登录但页面上没有 API 按钮（页面结构可能变了）' });
      } else {
        post({ type: 'diag', reason: '已登录但 Key 输入框为空（API 密钥还没加载出来）' });
      }

      clearInterval(window.__nodeSeekAPIKeyPolling);
      let attempts = 0;
      window.__nodeSeekAPIKeyPolling = setInterval(() => {
        attempts += 1;
        const apiKey = emitAPIKey(readInput());
        if (apiKey || attempts >= 20) clearInterval(window.__nodeSeekAPIKeyPolling);
      }, 250);

      fetch('/api/user/status', { credentials: 'include' })
        .then((response) => response.ok ? response.json() : null)
        .then((data) => post({ type: 'user-status', data }))
        .catch(() => {});

      return '';
    })();
    """
}
