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

/// 方案 A 浮岛分组格式抽屉：基础排版 / 进阶模块两组卡片。
/// 插入动作与模板沿用 1.1.31/1.1.32 实测修正版（标题/引用点击
/// 递增、Callout 5 种菜单 + +/-、折叠 ::: details 带空格、Tabs
/// 分页间空行、表格/并排图居中模板），只换分组与视觉。
struct FloatingFormatDrawer: View {
    @Binding var text: String
    @ObservedObject var controller: EditorController
    @EnvironmentObject var settings: AppSettings

    /// 表格/并排图悬浮数量选择气泡状态与上次选择（抽屉存活期间记忆）
    @State private var showTablePopover = false
    @State private var showSideImageComposer = false
    @State private var tableRows = 2
    @State private var tableCols = 3
    @State private var sideImageCount = 2

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8),
                                count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            section(title: "基础排版") {
                formatCell("textformat.size", "标题", .blue) {
                    controller.cycleLinePrefix(symbol: "#", maxLevel: 6,
                                               placeholder: "标题", binding: $text)
                }
                formatCell("text.quote", "引用", .indigo) {
                    controller.cycleLinePrefix(symbol: ">", maxLevel: 3,
                                               placeholder: "引用文字", binding: $text)
                }
                formatCell("list.bullet", "无序列表", .teal) {
                    controller.linePrefix("- ", placeholder: "列表项", binding: $text)
                }
                formatCell("list.number", "有序列表", .cyan) {
                    controller.linePrefix("1. ", placeholder: "列表项", binding: $text)
                }
                formatCell("checklist", "任务清单", .green) {
                    controller.linePrefix("- [ ] ", placeholder: "待办事项",
                                          binding: $text)
                }
                formatCell("minus", "分割线", .gray) {
                    controller.insert("\n---\n", binding: $text)
                }
            }
            section(title: "进阶模块") {
                formatCell("curlybraces", "代码块", .orange) {
                    controller.insert("\n```\n代码\n```\n", binding: $text,
                                      selectRange: NSRange(location: 5, length: 2))
                }
                formatCell("tablecells", "表格", .purple) {
                    showTablePopover = true
                }
                .popover(isPresented: $showTablePopover,
                         attachmentAnchor: .rect(.bounds),
                         arrowEdge: .bottom) {
                    TableInsertPopover(
                        rows: $tableRows,
                        cols: $tableCols,
                        accent: settings.accent
                    ) { rows, cols in
                        showTablePopover = false
                        insertTable(rows: rows, cols: cols)
                    }
                    .presentationCompactAdaptation(.popover)
                }
                formatCell("photo.on.rectangle.angled", "并排图", .pink) {
                    showSideImageComposer = true
                }
                .sheet(isPresented: $showSideImageComposer) {
                    SideBySideImageComposerSheet(
                        initialCount: sideImageCount,
                        accent: settings.accent,
                        onInsertMarkdown: { count, markdown in
                            sideImageCount = count
                            showSideImageComposer = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                controller.insert(markdown, binding: $text)
                            }
                        },
                        onInsertTemplateOnly: { count in
                            sideImageCount = count
                            showSideImageComposer = false
                            insertSideBySideImages(count: count)
                        }
                    )
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                }
                formatCell("rectangle.compress.vertical", "折叠", .mint) {
                    // NodeSeek 必须带空格 ::: details
                    controller.insert(
                        "\n::: details 点击展开详细内容\n这里是被隐藏的内容\n:::\n",
                        binding: $text,
                        selectRange: NSRange(location: 22, length: 9))
                }
                formatCell("rectangle.split.2x1", "Tabs", .brown) {
                    controller.insert(
                        "\n:::: tabs\n::: tab-item 标签1\n内容1\n:::\n\n::: tab-item 标签2\n内容2\n:::\n::::\n",
                        binding: $text,
                        selectRange: NSRange(location: 24, length: 3))
                }
                calloutMenuCell
            }
        }
        .padding(12)
        .background(.ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(Color.primary.opacity(0.08), lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.08), radius: 14, y: 4)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func section<Content: View>(title: String,
                                        @ViewBuilder content: () -> Content)
        -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(settings.font(11, weight: .semibold))
                .foregroundColor(.secondary)
                .padding(.leading, 4)
            LazyVGrid(columns: columns, spacing: 8) { content() }
        }
    }

    private func cellLabel(_ icon: String, _ label: String,
                           _ tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 8,
                                                 style: .continuous))
            Text(label)
                .font(settings.font(12, weight: .medium))
                .foregroundColor(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func formatCell(_ icon: String, _ label: String, _ tint: Color,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) { cellLabel(icon, label, tint) }
            .buttonStyle(.plain)
    }

    /// Callout 提示框（post-255160 实测 5 种 + +/- 折叠）
    private var calloutMenuCell: some View {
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
                controller.insert("\n> [!CAUTION] 自定义标题\n> 警示内容\n",
                                  binding: $text,
                                  selectRange: NSRange(location: 22, length: 4))
            }
            Divider()
            Button("默认收起（-）") {
                controller.insert("\n> [!NOTE]-\n> 默认折叠内容\n", binding: $text,
                                  selectRange: NSRange(location: 14, length: 6))
            }
            Button("默认展开可折叠（+）") {
                controller.insert("\n> [!WARNING]+\n> 默认展开可折叠内容\n",
                                  binding: $text,
                                  selectRange: NSRange(location: 17, length: 9))
            }
        } label: {
            cellLabel("exclamationmark.bubble", "提示框", .yellow)
        }
    }

    /// 按气泡选定的行列生成居中对齐表格，插入后选中第一个表头。
    /// 延迟 0.12 秒等 Popover 退场，避免 dismiss 吞掉 becomeFirstResponder；
    /// 选区用 NSString.range 动态计算，不硬编码偏移。
    private func insertTable(rows: Int, cols: Int) {
        let r = max(1, min(rows, 10))
        let c = max(1, min(cols, 6))
        let header = "| " + (1...c).map { "列\($0)" }.joined(separator: " | ") + " |"
        let divider = "| " + Array(repeating: ":---:", count: c).joined(separator: " | ") + " |"
        let rowLine = "| " + Array(repeating: "内容", count: c).joined(separator: " | ") + " |"
        let bodyRows = Array(repeating: rowLine, count: r)
        let markdown = "\n" + ([header, divider] + bodyRows).joined(separator: "\n") + "\n"
        let range = (markdown as NSString).range(of: "列1")
        let selectRange = range.location != NSNotFound ? range : nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            controller.insert(markdown, binding: $text, selectRange: selectRange)
        }
    }

    /// 按气泡选定的数量生成并排图（居中对齐表格），插入后选中首图占位链接。
    private func insertSideBySideImages(count: Int) {
        let n = max(2, min(count, 6))
        let header = "| " + (1...n).map { "图\($0)" }.joined(separator: " | ") + " |"
        let divider = "| " + Array(repeating: ":---:", count: n).joined(separator: " | ") + " |"
        let images = "| " + (1...n).map { "![图\($0)](https://)" }.joined(separator: " | ") + " |"
        let markdown = "\n\(header)\n\(divider)\n\(images)\n"
        let range = (markdown as NSString).range(of: "https://")
        let selectRange = range.location != NSNotFound ? range : nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            controller.insert(markdown, binding: $text, selectRange: selectRange)
        }
    }
}

/// 悬浮气泡通用步进器行：标签 + 减号 / 等宽数字 / 加号
private struct PopoverStepperRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                stepButton("minus", disabled: value <= range.lowerBound) {
                    value = max(range.lowerBound, value - 1)
                }
                Text("\(value)")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .frame(minWidth: 24)
                    .multilineTextAlignment(.center)
                stepButton("plus", disabled: value >= range.upperBound) {
                    value = min(range.upperBound, value + 1)
                }
            }
        }
    }

    private func stepButton(_ icon: String, disabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(disabled ? Color.secondary.opacity(0.4) : Color.primary)
                .frame(width: 28, height: 28)
                .background(Color(.tertiarySystemFill), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

/// 表格行列悬浮选择气泡
private struct TableInsertPopover: View {
    @Binding var rows: Int
    @Binding var cols: Int
    let accent: Color
    let onConfirm: (Int, Int) -> Void

    private let presets: [(rows: Int, cols: Int)] = [(2, 2), (3, 3), (4, 3)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("插入表格", systemImage: "tablecells")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.purple)
                Spacer()
                Text("\(rows) 行 × \(cols) 列")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
            }

            VStack(spacing: 10) {
                PopoverStepperRow(title: "行", subtitle: "数据行（不含表头）",
                                  value: $rows, range: 1...10)
                PopoverStepperRow(title: "列", value: $cols, range: 1...6)
            }

            HStack(spacing: 6) {
                ForEach(presets, id: \.rows) { preset in
                    let active = rows == preset.rows && cols == preset.cols
                    Button {
                        rows = preset.rows
                        cols = preset.cols
                    } label: {
                        Text("\(preset.rows)×\(preset.cols)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundColor(active ? Color.white : Color.primary)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(active ? accent : Color(.tertiarySystemFill),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            Button {
                onConfirm(rows, cols)
            } label: {
                Text("插入表格")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 236)
    }
}

/// 并排图单个槽位状态
private struct SideBySideImageSlot: Identifiable {
    enum UploadState: Equatable {
        case empty
        case uploading(Double)
        case uploaded(String)
        case failed(String)
    }

    let id = UUID()
    var title: String = ""
    var previewImage: UIImage? = nil
    var localData: Data? = nil
    var state: UploadState = .empty

    var uploadedURL: String? {
        if case .uploaded(let url) = state { return url }
        return nil
    }

    var isUploading: Bool {
        if case .uploading = state { return true }
        return false
    }
}

/// 并排图可视化上传与自定义标题弹窗：选数量 → 逐格上传 → 填标题 → 生成 Markdown 表格代码
private struct SideBySideImageComposerSheet: View {
    let initialCount: Int
    let accent: Color
    let onInsertMarkdown: (Int, String) -> Void
    let onInsertTemplateOnly: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var count: Int
    @State private var slots: [SideBySideImageSlot]
    @State private var showHeaderTitles = true
    @State private var showNodeImageAuth = false
    @State private var isAuthorized = NodeImageKey.isAuthorized

    private let presets = [2, 3, 4]
    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    init(
        initialCount: Int,
        accent: Color,
        onInsertMarkdown: @escaping (Int, String) -> Void,
        onInsertTemplateOnly: @escaping (Int) -> Void
    ) {
        let clamped = max(2, min(initialCount, 6))
        self.initialCount = clamped
        self.accent = accent
        self.onInsertMarkdown = onInsertMarkdown
        self.onInsertTemplateOnly = onInsertTemplateOnly
        _count = State(initialValue: clamped)
        _slots = State(initialValue: (0..<clamped).map { _ in SideBySideImageSlot() })
    }

    private var uploadedCount: Int {
        slots.filter { $0.uploadedURL != nil }.count
    }

    private var anyUploading: Bool {
        slots.contains { $0.isUploading }
    }

    private var allUploaded: Bool {
        !slots.isEmpty && uploadedCount == slots.count
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        countSelectorCard

                        if !isAuthorized {
                            authPromptBanner
                        }

                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                                SideBySideSlotCard(
                                    index: index,
                                    slot: $slots[index],
                                    accent: accent,
                                    isAuthorized: isAuthorized,
                                    onRequireAuth: { showNodeImageAuth = true },
                                    onPickedData: { data in
                                        startUpload(slotID: slot.id, index: index, data: data)
                                    },
                                    onRetry: {
                                        if let data = slots[index].localData {
                                            startUpload(slotID: slot.id, index: index, data: data)
                                        }
                                    },
                                    onClear: {
                                        clearSlot(at: index)
                                    }
                                )
                            }
                        }

                        if uploadedCount > 0 {
                            markdownPreviewCard
                        }
                    }
                    .padding(16)
                }

                bottomActionBar
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("插入并排图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("仅插模板") {
                        onInsertTemplateOnly(count)
                    }
                    .font(.system(size: 14))
                }
            }
            .onChange(of: count) { _, newValue in
                syncSlotCount(to: newValue)
            }
            .sheet(isPresented: $showNodeImageAuth) {
                NodeImageAuthSheet {
                    isAuthorized = NodeImageKey.isAuthorized
                }
            }
        }
    }

    /// 顶部数量选择与表头开关卡片
    private var countSelectorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            PopoverStepperRow(
                title: "并排数量",
                subtitle: "横向并排展示的图片数（2~6 张）",
                value: $count,
                range: 2...6
            )

            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { n in
                    let active = count == n
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { count = n }
                    } label: {
                        Text("\(n) 张")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundColor(active ? Color.white : Color.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(active ? accent : Color(.tertiarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Toggle("显示标题", isOn: $showHeaderTitles)
                    .labelsHidden()
                    .tint(accent)
                Text("显示标题")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 未授权 NodeImage 提示条
    private var authPromptBanner: some View {
        Button {
            showNodeImageAuth = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "key.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("尚未授权 NodeImage 图床")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.primary)
                    Text("点击完成授权后即可在下方直接选图上传")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Text("去授权")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.orange, in: Capsule())
            }
            .padding(12)
            .background(Color.orange.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 生成代码实时预览
    private var markdownPreviewCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("将插入的 Markdown 代码")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(buildMarkdown().trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    /// 底部确认栏
    private var bottomActionBar: some View {
        VStack(spacing: 8) {
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已上传 \(uploadedCount)/\(slots.count) 张")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundColor(.primary)
                    Text(anyUploading ? "正在上传图片到 NodeImage…"
                         : (allUploaded ? "点击确定直接写入代码" : "请先上传完所有图片位置"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    onInsertMarkdown(count, buildMarkdown())
                } label: {
                    Text("确定插入")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                        .background(
                            (allUploaded && !anyUploading) ? accent : Color.gray.opacity(0.35),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .disabled(!allUploaded || anyUploading)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
        .background(Color(.systemBackground))
    }

    /// 数量变更时保留已有槽位数据，只追加或截断末尾
    private func syncSlotCount(to target: Int) {
        let clamped = max(2, min(target, 6))
        if slots.count < clamped {
            slots.append(contentsOf: (0..<(clamped - slots.count)).map { _ in SideBySideImageSlot() })
        } else if slots.count > clamped {
            slots.removeLast(slots.count - clamped)
        }
    }

    private func clearSlot(at index: Int) {
        guard slots.indices.contains(index) else { return }
        slots[index].previewImage = nil
        slots[index].localData = nil
        slots[index].state = .empty
    }

    /// 单格上传到 NodeImage，按 UUID 定位回写，防止切换数量或替换图片后错位
    private func startUpload(slotID: UUID, index: Int, data: Data) {
        guard let idx = slots.firstIndex(where: { $0.id == slotID }) else { return }
        slots[idx].localData = data
        slots[idx].previewImage = UIImage(data: data)
        slots[idx].state = .uploading(0)

        Task {
            do {
                let url = try await ActionRepository().uploadImage(
                    data: data,
                    filename: "side_\(index + 1).jpg"
                ) { progress in
                    Task { @MainActor in
                        guard let currentIdx = slots.firstIndex(where: { $0.id == slotID }),
                              slots[currentIdx].isUploading else { return }
                        slots[currentIdx].state = .uploading(progress)
                    }
                }
                await MainActor.run {
                    guard let currentIdx = slots.firstIndex(where: { $0.id == slotID }) else { return }
                    slots[currentIdx].state = .uploaded(url)
                }
            } catch {
                await MainActor.run {
                    guard let currentIdx = slots.firstIndex(where: { $0.id == slotID }) else { return }
                    slots[currentIdx].state = .failed(error.localizedDescription)
                }
            }
        }
    }

    /// 生成 NodeSeek 居中并排图 Markdown 表格代码
    private func buildMarkdown() -> String {
        let headers = slots.enumerated().map { index, slot -> String in
            let custom = sanitizeCell(slot.title)
            if showHeaderTitles {
                return custom.isEmpty ? "图\(index + 1)" : custom
            } else {
                return " "
            }
        }
        let dividers = Array(repeating: ":---:", count: slots.count)
        let images = slots.enumerated().map { index, slot -> String in
            let custom = sanitizeCell(slot.title)
            let alt = custom.isEmpty ? "图\(index + 1)" : custom
            let url = slot.uploadedURL ?? "https://"
            return "![\(alt)](\(url))"
        }
        let headerRow = "| " + headers.joined(separator: " | ") + " |"
        let dividerRow = "| " + dividers.joined(separator: " | ") + " |"
        let imageRow = "| " + images.joined(separator: " | ") + " |"
        return "\n\(headerRow)\n\(dividerRow)\n\(imageRow)\n"
    }

    /// 转义 Markdown 表格敏感字符，防止用户输入 `|` 或换行符破坏表格结构
    private func sanitizeCell(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "|", with: "｜")
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
            .replacingOccurrences(of: "\n", with: " ")
    }
}

/// 单个并排图上传槽位卡片：图片上传/缩略图/进度/重试 + 自定义标题输入框
private struct SideBySideSlotCard: View {
    let index: Int
    @Binding var slot: SideBySideImageSlot
    let accent: Color
    let isAuthorized: Bool
    let onRequireAuth: () -> Void
    let onPickedData: (Data) -> Void
    let onRetry: () -> Void
    let onClear: () -> Void

    @State private var pickerItem: PhotosPickerItem? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                uploadArea
            }
            .frame(height: 132)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        borderColor,
                        style: StrokeStyle(
                            lineWidth: 1.2,
                            dash: slot.state == .empty ? [5, 4] : []
                        )
                    )
            )

            TextField("标题（选填，默认 图\(index + 1)）", text: $slot.title)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(.tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .submitLabel(.done)
        }
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onChange(of: pickerItem) { _, newItem in
            guard let item = newItem else { return }
            pickerItem = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        onPickedData(data)
                    }
                }
            }
        }
    }

    private var borderColor: Color {
        switch slot.state {
        case .empty: return Color.secondary.opacity(0.35)
        case .uploading: return accent.opacity(0.6)
        case .uploaded: return Color.green.opacity(0.45)
        case .failed: return Color.red.opacity(0.6)
        }
    }

    @ViewBuilder
    private var uploadArea: some View {
        switch slot.state {
        case .empty:
            if isAuthorized {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    emptyPlaceholder
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onRequireAuth) {
                    emptyPlaceholder
                }
                .buttonStyle(.plain)
            }

        case .uploading(let progress):
            ZStack {
                if let img = slot.previewImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                }
                Color.black.opacity(0.48)
                VStack(spacing: 6) {
                    ProgressView()
                        .tint(.white)
                    Text("上传中 \(Int(progress * 100))%")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundColor(Color.white)
                }
            }

        case .uploaded:
            ZStack {
                if let img = slot.previewImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    Color(.tertiarySystemFill)
                }

                VStack {
                    HStack {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.green)
                            .background(Color.white, in: Circle())
                        Spacer()
                        HStack(spacing: 6) {
                            PhotosPicker(selection: $pickerItem, matching: .images) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(Color.white)
                                    .frame(width: 24, height: 24)
                                    .background(Color.black.opacity(0.58), in: Circle())
                            }
                            .buttonStyle(.plain)

                            Button(action: onClear) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(Color.white)
                                    .frame(width: 24, height: 24)
                                    .background(Color.black.opacity(0.58), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                    Spacer()
                }
            }

        case .failed(let message):
            ZStack {
                if let img = slot.previewImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                }
                Color.black.opacity(0.62)
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.yellow)
                        .font(.system(size: 18))
                    Text(message)
                        .font(.system(size: 10))
                        .foregroundColor(Color.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                    HStack(spacing: 8) {
                        Button("重试", action: onRetry)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(accent, in: Capsule())
                        Button("清除", action: onClear)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Color.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.22), in: Capsule())
                    }
                }
            }
        }
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 6) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 24))
                .foregroundColor(accent)
            Text("选择图片 \(index + 1)")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.tertiarySystemFill).opacity(0.45))
    }
}

/// 方案 A 底部悬浮常驻条 + 浮岛分组抽屉：左侧横向滚动高频行内
/// 格式（图片只上传），右侧固定表情 / 展开收起格式 / 收起键盘，
/// 表情面板与格式抽屉互斥。预览改由顶部「编辑/预览」胶囊控制。
struct MarkdownToolbar: View {
    @Binding var text: String
    @Binding var showStickers: Bool
    @Binding var showFormatDrawer: Bool
    /// 系统键盘可见时不渲染抽屉：键盘与抽屉严格互斥，
    /// 杜绝两者叠加挤压正文（1.1.35 遮挡修复）。
    var keyboardVisible: Bool = false
    @ObservedObject var controller: EditorController
    var onPickImage: () -> Void
    var onDismissKeyboard: () -> Void
    /// 图片上传中禁用选图，防并发上传互相覆盖插入位置。
    var pickImageDisabled: Bool = false
    /// 悬浮回复页内嵌模式：外层已包液态玻璃胶囊，底栏不再
    /// 自带背景/外边距，避免双层毛玻璃（1.1）。
    var embedded: Bool = false
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(spacing: 0) {
            // embedded（悬浮回复页）时抽屉由外层独立悬浮卡片
            // 展示，不再嵌在胶囊内被裁剪/折叠（1.1 修复）。
            if !embedded && showFormatDrawer && !keyboardVisible {
                ScrollView(.vertical, showsIndicators: false) {
                    FloatingFormatDrawer(text: $text, controller: controller)
                }
                .frame(maxHeight: 210)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            floatingBottomBar
        }
    }

    private var barRow: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    quickIcon("photo", label: "图片",
                              disabled: pickImageDisabled) { onPickImage() }
                    quickIcon("bold", label: "粗体") {
                        controller.wrap("**", "**", placeholder: "粗体文字",
                                        binding: $text)
                    }
                    quickIcon("italic", label: "斜体") {
                        controller.wrap("*", "*", placeholder: "斜体文字",
                                        binding: $text)
                    }
                    quickIcon("strikethrough", label: "删除线") {
                        controller.wrap("~~", "~~", placeholder: "删除文字",
                                        binding: $text)
                    }
                    quickIcon("link", label: "链接") {
                        controller.wrap("[", "](https://)",
                                        placeholder: "链接文字", binding: $text)
                    }
                    quickIcon("chevron.left.forwardslash.chevron.right",
                              label: "代码") {
                        controller.wrap("`", "`", placeholder: "code",
                                        binding: $text)
                    }
                    quickIcon("bold.italic.underline", label: "粗斜体") {
                        controller.wrap("***", "***", placeholder: "重点文字",
                                        binding: $text)
                    }
                }
            }
            Divider().frame(height: 20).padding(.horizontal, 2)
            Button {
                let next = !showStickers
                if next { onDismissKeyboard() }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    showStickers = next
                    if next { showFormatDrawer = false }
                }
            } label: {
                Image(systemName: "face.smiling")
                    .font(.system(size: 17))
                    .foregroundColor(showStickers ? settings.accent : .primary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showStickers ? "关闭表情" : "打开表情")

            Button {
                let next = !showFormatDrawer
                if next { onDismissKeyboard() }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    showFormatDrawer = next
                    if next { showStickers = false }
                }
            } label: {
                Image(systemName: showFormatDrawer
                      ? "chevron.down.circle.fill" : "plus.circle.fill")
                    .font(.system(size: 18))
                    .foregroundColor(showFormatDrawer ? settings.accent : .primary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showFormatDrawer ? "收起格式面板" : "展开格式面板")

            Button { onDismissKeyboard() } label: {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.system(size: 16))
                    .foregroundColor(.secondary)
                    .frame(width: 34, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起键盘")
        }
    }

    @ViewBuilder
    private var floatingBottomBar: some View {
        if embedded {
            barRow
                .padding(.horizontal, 10).padding(.vertical, 6)
        } else {
            barRow
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.8))
                .shadow(color: Color.black.opacity(0.07), radius: 10, y: 3)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
        }
    }

    private func quickIcon(_ name: String, label: String,
                           disabled: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(disabled ? .secondary : .primary)
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
    }
}

struct EditorSheet: View {
    enum Mode {
        case reply(postID: Int, initial: String, expandFormats: Bool,
                   replyTarget: String? = nil, hiddenPrefix: String = "")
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
    @State private var showFormatDrawer = false
    /// 键盘显隐（1.1.35 遮挡修复）：与抽屉/表情严格互斥，
    /// 键盘态发帖元信息折叠为单行胶囊摘要。
    @State private var keyboardVisible = false
    @State private var expandPostMetaWhenTyping = false
    @State private var sending = false
    @State private var error: String?
    @State private var showStickers = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showNodeImageAuth = false
    @State private var uploading = false
    @State private var uploadProgress: Double = 0
    /// 多选上传进度文案「上传中 i/N」（1.2）。
    @State private var uploadStatusText: String = ""
    @State private var confirmFee: String?
    @State private var showDiscardConfirm = false
    @State private var showVoteCreator = false
    private var hasVoteInContent: Bool { text.contains("nsapp://vote?id=") }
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
        case .reply(_, let initial, let expand, _, _):
            _text = State(initialValue: initial)
            _showFormatDrawer = State(initialValue: expand)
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
    private var replyTargetLabel: String? {
        if case .reply(_, _, _, let target, _) = mode { return target }
        return nil
    }
    /// 回复某楼的楼层引用前缀：输入框不显示，预览/发送时拼接，
    /// 楼中楼关联不丢（1.1）。
    private var hiddenPrefix: String {
        if case .reply(_, _, _, _, let prefix) = mode { return prefix }
        return ""
    }
    /// 实际预览与提交的完整 Markdown。
    private var effectiveContent: String {
        guard !hiddenPrefix.isEmpty else { return text }
        return hiddenPrefix + text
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
    /// 顶部「编辑 / 预览」胶囊统一控制，回复与发帖原地切换预览。
    private var isPreviewing: Bool { showPreviewTab }
    private var hasUnsavedChanges: Bool {
        text != initialText || title != initialTitle
            || (isPostMode && (category != initialCategory || rank != initialRank))
    }
    private func requestDismiss() {
        if hasUnsavedChanges { showDiscardConfirm = true } else { dismiss() }
    }

    /// 多选传图（最多 9 张，1.2）：按选择顺序逐张上传，
    /// 进度文案「上传中 i/N」，单张失败不丢已成功图片。
    /// 独立方法而非 body 内闭包，避免 body 类型推断超时。
    private func handlePickedPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        guard !uploading else { photoItems = []; return }
        // 同步置 uploading 防重复提交/重复选图。
        uploading = true
        uploadProgress = 0
        uploadStatusText = "上传中 1/\(items.count)"
        Task {
            defer {
                uploading = false
                uploadStatusText = ""
                photoItems = []
            }
            let result = await MultiImageUploader.upload(items: items) { current, total, overall in
                Task { @MainActor in
                    uploadProgress = overall
                    uploadStatusText = "上传中 \(current)/\(total)"
                }
            }
            if !result.urls.isEmpty {
                let markdown = result.urls.map { "![图片](\($0))" }.joined(separator: "\n")
                controller.insert("\n\(markdown)\n", binding: $text)
            }
            if result.failedCount > 0 {
                let detail = result.lastError.map { "：\($0)" } ?? ""
                self.error = result.urls.isEmpty
                    ? "图片上传失败\(detail)"
                    : "已插入 \(result.urls.count) 张，\(result.failedCount) 张上传失败\(detail)"
            }
        }
    }
    private func dismissKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil)
    }
    var body: some View {
        Group {
            if isPostMode { postBody } else { floatingReplyBody }
        }
            // 键盘与抽屉/表情严格互斥：点标题/正文唤起键盘
            // 时自动关闭抽屉与表情，绝不叠加抢高度。
            .onReceive(NotificationCenter.default.publisher(
                for: UIResponder.keyboardWillShowNotification)) { _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    keyboardVisible = true
                    showFormatDrawer = false
                    showStickers = false
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    keyboardVisible = false
                    expandPostMetaWhenTyping = false
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.85),
                       value: showStickers)
            .animation(.spring(response: 0.3, dampingFraction: 0.85),
                       value: showFormatDrawer)
            .sheet(isPresented: $showNodeImageAuth) {
                NodeImageAuthSheet { showPhotoPicker = true }
            }
            // 发起投票方案 A：居中液态毛玻璃浮窗（替代 Form
            // sheet，1.1.37），创建逻辑不变。
            .overlay {
                if showVoteCreator {
                    VoteCreateModalView(
                        onCancel: {
                            withAnimation(.easeOut(duration: 0.2)) {
                                showVoteCreator = false
                            }
                        },
                        onInsert: { voteID in
                            controller.insert(
                                "\nnsapp://vote?id=\(voteID)\n",
                                binding: $text)
                            withAnimation(.easeOut(duration: 0.2)) {
                                showVoteCreator = false
                            }
                        }
                    )
                    .zIndex(60)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.86),
                       value: showVoteCreator)
            .photosPicker(
                isPresented: $showPhotoPicker,
                selection: $photoItems,
                maxSelectionCount: 9,
                matching: .images
            )
            .onChange(of: photoItems) { _, items in
                handlePickedPhotos(items)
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

    private var postBody: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isPostMode {
                    if keyboardVisible && !expandPostMetaWhenTyping {
                        // 键盘弹起时分类/可见两行折叠为单行胶囊
                        // 摘要，为正文腾出高度；点一下展开切换。
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                expandPostMetaWhenTyping = true
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(category.rawValue)
                                    .font(settings.font(12, weight: .semibold))
                                    .padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                                Text(rank == 0 ? "公开"
                                     : (rank == 255 ? "私密" : "Lv\(rank)"))
                                    .font(settings.font(12, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.05), in: Capsule())
                                Spacer()
                                Label("修改板块/权限", systemImage: "chevron.down")
                                    .font(settings.font(11))
                                    .foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    } else {
                        categoryChips; visibilityChips
                    }
                    TextField("标题", text: $title)
                        .font(settings.font(17, weight: .semibold))
                        .padding(.horizontal, 16).padding(.vertical, 12)
                    Divider()
                    HStack(spacing: 22) {
                        tabLabel("编辑", active: !showPreviewTab) {
                            showPreviewTab = false
                        }
                        tabLabel("预览", active: showPreviewTab) {
                            dismissKeyboard()
                            showPreviewTab = true
                            showFormatDrawer = false
                            showStickers = false
                        }
                        Spacer()
                        // 发起投票：创建官方投票对象后把
                        // nsapp://vote?id= 插入正文（1.1.36）
                        Button {
                            dismissKeyboard()
                            showFormatDrawer = false
                            showStickers = false
                            showVoteCreator = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chart.bar.xaxis")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(hasVoteInContent ? "已附投票" : "发起投票")
                                    .font(settings.font(12, weight: .semibold))
                            }
                            .foregroundColor(hasVoteInContent ? settings.accent : .primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                (hasVoteInContent ? settings.accent.opacity(0.14)
                                                  : Color.primary.opacity(0.07)),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 4)
                    }
                    .padding(.horizontal, 16).padding(.top, 8)
                    Divider()
                } else if let target = replyTargetLabel, !target.isEmpty {
                    // 回复上下文轻胶囊（顶栏已钉在 safeAreaInset）
                    replyContextCapsule(target)
                        .padding(.top, 6)
                }
                if showPreviewTab {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if isPostMode && !title.isEmpty {
                                Text(title).font(settings.font(22, weight: .bold))
                            }
                            BlocksView(blocks: MarkdownRender.blocks(text))
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ZStack(alignment: .topLeading) {
                        MarkdownTextView(text: $text, controller: controller)
                            .padding(.horizontal, 10)
                        if text.isEmpty {
                            Text(isPostMode ? "说点什么，支持 Markdown"
                                            : "写下你的回复，支持 Markdown")
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 16).padding(.top, 10)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(minHeight: 110, maxHeight: .infinity)
                    .layoutPriority(1)
                }
            }
            .background(Color(.systemBackground))
            // 顶栏钉死顶部安全区：键盘升起压缩高度时绝不被
            // 顶出屏幕裁切（1.1.35 遮挡修复）。弹窗挂载层级
            // 不变，不破坏 1.1.32 重新编辑键盘修复。
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if isPostMode { postHeader } else { replyTopBar }
                    Divider()
                }
                .background(Color(.systemBackground))
            }
            // 底栏 + 互斥抽屉/表情钉死底部安全区，自动紧贴
            // 键盘上沿完整显示，绝不半截遮挡。预览态隐藏
            // 编辑工具栏：预览时插语法看不见效果还改文。
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isPreviewing {
                    VStack(spacing: 0) {
                        if uploading {
                            HStack(spacing: 10) {
                                ProgressView(value: uploadProgress)
                                Text(verbatim: uploadStatusText.isEmpty
                                     ? "上传到 NodeImage 图床… \(Int(uploadProgress * 100))%"
                                     : "\(uploadStatusText) · \(Int(uploadProgress * 100))%")
                                    .font(.footnote).foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(.ultraThinMaterial)
                        }
                        // 仅键盘收起时展示表情面板，与键盘互斥；
                        // 官方表情包 + 常用 Emoji 共享面板。
                        if showStickers && !keyboardVisible {
                            StickerPickerPanel { token in
                                controller.insert(token, binding: $text)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 20,
                                                        style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 20,
                                                      style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.8))
                            .shadow(color: Color.black.opacity(0.08), radius: 14, y: 4)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 6)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        MarkdownToolbar(
                            text: $text,
                            showStickers: $showStickers,
                            showFormatDrawer: $showFormatDrawer,
                            keyboardVisible: keyboardVisible,
                            controller: controller,
                            onPickImage: {
                                guard !uploading else { return }
                                if NodeImageKey.isAuthorized { showPhotoPicker = true }
                                else { showNodeImageAuth = true }
                            },
                            onDismissKeyboard: { dismissKeyboard() },
                            pickImageDisabled: uploading
                        )
                    }
                    .background(Color(.systemBackground))
                }
            }
            .navigationBarHidden(true)
        }
    }

    /// 悬浮精致回复 / 编辑评论容器（1.1）：底层帖子半透明透出，
    /// 上层悬浮毛玻璃卡片 + 下层独立悬浮液态玻璃工具栏。
    /// 发帖/编辑主题帖保持全屏 postBody 不变。
    private var floatingReplyBody: some View {
        ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissKeyboard()
                    requestDismiss()
                }

            VStack(spacing: 10) {
                VStack(spacing: 0) {
                    replyTopBar

                    if let target = replyTargetLabel, !target.isEmpty {
                        replyContextCapsule(target)
                    }

                    if showPreviewTab {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                BlocksView(blocks: MarkdownRender.blocks(effectiveContent))
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(
                            Color(.systemBackground).opacity(0.92),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Color.primary.opacity(0.06), lineWidth: 0.6)
                        )
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                    } else {
                        // 输入框不叠加占位文字，保持干净（1.1）。
                        MarkdownTextView(text: $text, controller: controller)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .frame(minHeight: 140, maxHeight: .infinity)
                            .background(
                                Color(.systemBackground).opacity(0.96),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(Color.primary.opacity(0.06), lineWidth: 0.6)
                            )
                            .padding(.horizontal, 12)
                            .padding(.bottom, 12)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 260, maxHeight: floatingCardMaxHeight)
                .background {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(.regularMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .fill(Color(.systemBackground).opacity(0.35))
                        )
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [Color.white.opacity(0.75),
                                         Color.white.opacity(0.18)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: Color.black.opacity(0.14), radius: 24, y: 10)
                .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .padding(.horizontal, 14)

                if !isPreviewing {
                    floatingBottomToolbarArea
                }
            }
            .padding(.top, keyboardVisible ? 12 : 44)
            .padding(.bottom, keyboardVisible ? 8 : 20)
            .frame(maxHeight: .infinity,
                   alignment: keyboardVisible ? .bottom : .center)
            .animation(.spring(response: 0.32, dampingFraction: 0.86),
                       value: keyboardVisible)
        }
    }

    /// 键盘态卡片收矮给键盘让位；抽屉/表情展开时同样收矮，
    /// 防卡片+面板总高溢出屏幕上下裁切。
    private var floatingCardMaxHeight: CGFloat {
        if keyboardVisible { return 320 }
        if showFormatDrawer || showStickers { return 300 }
        return 390
    }

    private var floatingBottomToolbarArea: some View {
        VStack(spacing: 8) {
            if uploading {
                HStack(spacing: 10) {
                    ProgressView(value: uploadProgress)
                    Text(verbatim: uploadStatusText.isEmpty
                         ? "上传到 NodeImage 图床… \(Int(uploadProgress * 100))%"
                         : "\(uploadStatusText) · \(Int(uploadProgress * 100))%")
                        .font(.footnote).foregroundColor(.secondary)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .glassCapsule(radius: 18)
                .padding(.horizontal, 14)
            }

            if showStickers && !keyboardVisible {
                StickerPickerPanel { token in
                    controller.insert(token, binding: $text)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.45), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.1), radius: 14, y: 4)
                .padding(.horizontal, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // 格式抽屉独立悬浮卡片（1.1）：固定高度防
            // ScrollView 在悬浮布局下折叠为 0，与表情互斥。
            if showFormatDrawer && !keyboardVisible {
                ScrollView(.vertical, showsIndicators: false) {
                    FloatingFormatDrawer(text: $text, controller: controller)
                }
                .frame(height: 210)
                .background(.regularMaterial,
                            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.5), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.12), radius: 14, y: 4)
                .padding(.horizontal, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            MarkdownToolbar(
                text: $text,
                showStickers: $showStickers,
                showFormatDrawer: $showFormatDrawer,
                keyboardVisible: keyboardVisible,
                controller: controller,
                onPickImage: {
                    guard !uploading else { return }
                    if NodeImageKey.isAuthorized { showPhotoPicker = true }
                    else { showNodeImageAuth = true }
                },
                onDismissKeyboard: { dismissKeyboard() },
                pickImageDisabled: uploading,
                embedded: true
            )
            .glassCapsule(radius: 26)
            .shadow(color: Color.black.opacity(0.1), radius: 16, y: 6)
            .padding(.horizontal, 14)
        }
        // 点击拦截：工具栏空白缝隙/按钮边缘的点击不再穿透到
        // 底层暗幕触发 requestDismiss（点 + / 表情误关闭修复）。
        .contentShape(Rectangle())
        .onTapGesture { /* 阻止点击穿透到背景关闭层 */ }
    }


    // 回复 / 重新编辑顶栏：✕ 关闭（放弃确认）/ 编辑·预览液态
    // 分段胶囊 / 发送。弹窗挂载层级不变（详情根 sheet），不破坏
    // 1.1.32 重新编辑键盘闪退修复。
    private var replyTopBar: some View {
        HStack(spacing: 12) {
            Button { requestDismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.primary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .glassCapsule(radius: 17)
            .accessibilityLabel("关闭")

            Spacer()

            HStack(spacing: 2) {
                segmentPill("编辑", active: !showPreviewTab) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showPreviewTab = false
                    }
                }
                segmentPill("预览", active: showPreviewTab) {
                    dismissKeyboard()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showPreviewTab = true
                        showFormatDrawer = false
                        showStickers = false
                    }
                }
            }
            .padding(3)
            .background(Color.primary.opacity(0.11), in: Capsule())

            Spacer()

            Button { attemptSend() } label: {
                Text(sending ? "发送中…" : settings.t("发送"))
                    .font(settings.font(14, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .background(canSend ? settings.accent
                                        : settings.accent.opacity(0.38),
                                in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func segmentPill(_ title: String, active: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(settings.font(13, weight: active ? .semibold : .medium))
                .foregroundColor(active ? Color.primary : Color.primary.opacity(0.75))
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background(active ? Color(.systemBackground) : Color.clear,
                            in: Capsule())
                .shadow(color: active ? Color.black.opacity(0.08) : .clear,
                        radius: 4, y: 1)
        }
        .buttonStyle(.plain)
    }

    /// 回复上下文轻胶囊：展开全屏后仍知道回复的是主楼/哪一楼。
    private func replyContextCapsule(_ target: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrowshape.turn.up.left.fill")
                .font(.system(size: 10))
            Text(target)
                .font(settings.font(12, weight: .medium))
                .lineLimit(1)
            Spacer()
            Text(verbatim: "\(text.count) 字")
                .font(settings.font(11))
        }
        .foregroundColor(Color.primary.opacity(0.68))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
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
            case .reply(let pid, _, _, _, _): try await ActionRepository().reply(postID: pid, content: effectiveContent)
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
    static func dismantleUIView(_ wv: WKWebView, coordinator: Coordinator) {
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

/// 方案 A：屏幕居中液态毛玻璃「发起投票」浮窗（与发起抽奖
/// 浮窗同源，替代 1.1.36 的 Form sheet）。配置标题/2–10 个
/// 选项/多选/公开，创建成功回调投票 ID 由编辑器插入
/// nsapp://vote?id=；失败在浮窗内显示真实错误，不插入
/// 无效链接；提交中不可关闭。
struct VoteCreateModalView: View {
    var onCancel: () -> Void
    var onInsert: (_ voteID: Int) -> Void

    @EnvironmentObject var settings: AppSettings
    @State private var title = ""
    @State private var options: [String] = ["", ""]
    @State private var multiple = false
    @State private var isPublic = true
    @State private var submitting = false
    @State private var error: String?

    private var cardFill: Color { Color.primary.opacity(0.05) }

    private var validOptions: [String] {
        options
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var canSubmit: Bool {
        !submitting
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && validOptions.count >= 2
    }

    var body: some View {
        ZStack {
            // 暗色背景遮罩（点击空白区域可关闭，提交中不可关）
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .onTapGesture {
                    if !submitting { onCancel() }
                }

            // 可滚动居中：键盘弹出缩小安全区后浮窗上移，
            // 内容超出可滚，输入与「创建并插入」不被键盘遮挡
            // （与抽奖浮窗同处理）。
            GeometryReader { geo in
                ScrollView(.vertical, showsIndicators: false) {
                    card
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: geo.size.height)
                        .contentShape(Rectangle())
                        .onTapGesture { if !submitting { onCancel() } }
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .transition(.opacity)
    }

    private var card: some View {
        VStack(spacing: 14) {
            header
            contentScroll
            bottomButtons
        }
            .padding(18)
            .frame(maxWidth: 344)
            .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial) }
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(Color.white.opacity(0.28), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.22), radius: 28, y: 12)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
            // 卡片本体点击不穿透到遮罩关闭
            .onTapGesture {}
    }

    // 拆分子视图避免类型检查超时（1.1.37 编译修复）
    private var header: some View {
                // 顶栏：渐变徽标 + 标题/副标题 + 圆形关闭按钮
                HStack(spacing: 10) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .background(
                            LinearGradient(colors: [settings.accent, .red],
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text("发起投票")
                            .font(settings.font(17, weight: .bold))
                        Text("创建后不可修改，自动插入正文")
                            .font(settings.font(11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        if !submitting { onCancel() }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 30, height: 30)
                            .background { Circle().fill(Color.primary.opacity(0.08)) }
                    }
                    .buttonStyle(.plain)
                    .disabled(submitting)
                    .accessibilityLabel("关闭")
                }

    }

    private var contentScroll: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                themeCard
                optionsCard
                rulesRow
                        if let error {
                            Text(error)
                                .font(settings.font(12))
                                .foregroundColor(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }
                    }
                }
                .frame(maxHeight: 420)

    }

    private var bottomButtons: some View {
                // 底部双按钮
                HStack(spacing: 10) {
                    Button {
                        if !submitting { onCancel() }
                    } label: {
                        Text("取消")
                            .font(settings.font(15, weight: .semibold))
                            .foregroundColor(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.08)) }
                    }
                    .buttonStyle(.plain)
                    .disabled(submitting)

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack(spacing: 6) {
                            if submitting {
                                ProgressView().tint(.white).scaleEffect(0.85)
                            }
                            Text(submitting ? "创建中…" : "创建并插入")
                                .font(settings.font(15, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            canSubmit ? settings.accent : settings.accent.opacity(0.42),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit)
                }
    }
    private var themeCard: some View {
                        // 1. 投票主题卡
                        VStack(alignment: .leading, spacing: 6) {
                            Text("投票主题")
                                .font(settings.font(11, weight: .semibold))
                                .foregroundColor(.secondary)
                                .padding(.leading, 4)
                            TextField("例如：大家目前主力用哪家 VPS？", text: $title)
                                .font(settings.font(14, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.systemBackground).opacity(0.9)) }
                        }
                        .padding(10)
                        .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill) }

    }

    private var optionsCard: some View {
                        // 2. 投票选项卡
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("投票选项")
                                    .font(settings.font(11, weight: .semibold))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text(verbatim: "\(options.count) / 10")
                                    .font(settings.font(11))
                                    .foregroundColor(.secondary)
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 4)

                            ForEach(options.indices, id: \.self) { idx in
                                optionRow(idx)
                            }

                            if options.count < 10 {
                                addOptionButton
                            }
                        }
                        .padding(10)
                        .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill) }

    }

    private var rulesRow: some View {
                        // 3. 双列规则开关卡
                        HStack(spacing: 8) {
                            ruleToggleCard(
                                title: "允许多选",
                                subtitle: multiple ? "可投多项" : "仅限单选",
                                isOn: $multiple
                            )
                            ruleToggleCard(
                                title: "公开投票人",
                                subtitle: isPublic ? "可见名单" : "匿名投票",
                                isOn: $isPublic
                            )
                        }

    }
    private func optionRow(_ idx: Int) -> some View {
                                HStack(spacing: 8) {
                                    Text(verbatim: "\(idx + 1)")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(settings.accent)
                                        .frame(width: 22, height: 22)
                                        .background { Circle().fill(settings.accent.opacity(0.16)) }

                                    TextField("选项 \(idx + 1)", text: $options[idx])
                                        .font(settings.font(13.5))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(.systemBackground).opacity(0.9)) }

                                    if options.count > 2 {
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.18)) {
                                                _ = options.remove(at: idx)
                                            }
                                        } label: {
                                            Image(systemName: "minus")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundColor(.red)
                                                .frame(width: 24, height: 24)
                                                .background { Circle().fill(Color.red.opacity(0.12)) }
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("删除选项 \(idx + 1)")
                                    }
                                }
    }

    private var addOptionButton: some View {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        options.append("")
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "plus")
                                            .font(.system(size: 11, weight: .bold))
                                        Text("添加选项")
                                            .font(settings.font(12, weight: .semibold))
                                    }
                                    .foregroundColor(settings.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                            .foregroundColor(settings.accent.opacity(0.5))
                                    )
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 2)
    }
    private func ruleToggleCard(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(settings.font(12, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(settings.font(10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(settings.accent)
                .scaleEffect(0.82, anchor: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background { RoundedRectangle(cornerRadius: 15, style: .continuous).fill(cardFill) }
    }

    private func submit() async {
        submitting = true
        error = nil
        defer { submitting = false }
        do {
            let voteID = try await ActionRepository().createVote(
                title: title,
                items: validOptions,
                multiple: multiple,
                isPublic: isPublic
            )
            onInsert(voteID)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// 官方表情包 + 常用 Emoji 共享面板：底部停靠回复栏、悬浮
/// 回复页、发帖页共用。官方贴纸为内置精确清单（AC娘 54 /
/// 洋葱头 22 / 小黄鸡 32），8 列紧凑网格 + 底部橙色分组
/// 切换栏；点选插入 ![name](url)，常用 Emoji 插入字符本身。
/// 与键盘互斥由各调用方控制（showStickers && !keyboardVisible）。
struct StickerPickerPanel: View {
    var onSelect: (String) -> Void
    @EnvironmentObject var local: LocalStore
    @EnvironmentObject var settings: AppSettings

    private enum Tab: Hashable {
        case pack(OfficialStickerPack)
        case emoji
    }

    @State private var selectedTab: Tab = .pack(.ac)

    private let stickerCols =
        Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)
    private let emojiCols =
        Array(repeating: GridItem(.flexible(), spacing: 8), count: 8)

    var body: some View {
        VStack(spacing: 0) {
            gridContent
            Divider()
            packBar
        }
        .background(Color(.systemBackground))
    }

    private var gridContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            switch selectedTab {
            case .pack(let pack):
                packGrid(pack)
            case .emoji:
                emojiGrid
            }
        }
        .frame(height: 236)
    }

    private func packGrid(_ pack: OfficialStickerPack) -> some View {
        LazyVGrid(columns: stickerCols, spacing: 10) {
            ForEach(pack.items) { item in
                Button {
                    onSelect("![\(item.name)](\(item.url))")
                } label: {
                    RemoteImageView(url: item.url, maxHeight: 38,
                                    sticker: true,
                                    allowLongImageFold: false)
                        // 关图片自身点按预览，点选归外层 Button
                        .allowsHitTesting(false)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }

    private var emojiGrid: some View {
        LazyVGrid(columns: emojiCols, spacing: 10) {
            ForEach(local.stickers, id: \.self) { s in
                Button(s) { onSelect(s) }
                    .font(.system(size: 26))
                    .frame(height: 38)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }

    private var packBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(OfficialStickerPack.allCases) { pack in
                    packTabPill(
                        title: pack.rawValue,
                        active: selectedTab == .pack(pack)
                    ) {
                        selectedTab = .pack(pack)
                    }
                }
                packTabPill(
                    title: "Emoji",
                    active: selectedTab == .emoji
                ) {
                    selectedTab = .emoji
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(.systemBackground).opacity(0.6))
    }

    private func packTabPill(title: String, active: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "face.smiling")
                    .font(.system(size: 13, weight: .medium))
                Text(title)
                    .font(settings.font(13,
                                        weight: active ? .semibold : .regular))
            }
            .foregroundColor(active ? Color.orange : Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                active ? Color.orange.opacity(0.12) : Color.clear,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(active ? Color.orange.opacity(0.45)
                                   : Color.clear,
                            lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }
}
