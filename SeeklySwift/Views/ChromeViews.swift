import SwiftUI

// MARK: - Scroll chrome (top category bar hide + bottom tab bar shrink)
//
// Root cause of the 1.0 bug: the offset probe was a GeometryReader inside
// the LazyVStack. Once it scrolled offscreen the lazy stack destroyed it,
// the preference value reset to the default 0, and handleScroll treated
// that as "back at top" and re-expanded — before the 70pt accumulation
// threshold could ever be reached. Chrome never hid.
//
// Fix: state lives in one controller owned by RootView; each tab's main
// list reports its offset via onScrollGeometryChange (iOS 18+), with a
// preference probe overlaid on the whole content stack (never lazy-
// destroyed) as the iOS 17 fallback.

@MainActor
final class ScrollChromeController: ObservableObject {
    @Published var hidden = false
    var keyboardUp = false

    private var lastOffset: [String: CGFloat] = [:]
    private var accum: [String: CGFloat] = [:]
    private var suppressUntil = Date.distantPast

    /// offsetY: 0 at top, grows as the user scrolls down (content moves up).
    func handle(id: String, offsetY: CGFloat) {
        let last = lastOffset[id] ?? offsetY
        lastOffset[id] = offsetY
        if keyboardUp { accum[id] = 0; return }
        if offsetY < 40 {            // top / pull-refresh zone: stay expanded
            accum[id] = 0
            setHidden(false)
            return
        }
        if Date() < suppressUntil { accum[id] = 0; return }
        let delta = offsetY - last
        var acc = accum[id] ?? 0
        if (delta > 0 && acc < 0) || (delta < 0 && acc > 0) { acc = 0 }
        acc += delta
        if acc > 24 && offsetY > 80 {          // scrolled down ~24pt
            setHidden(true)
            acc = 0
        } else if acc < -12 {                   // scrolled up ~12pt
            setHidden(false)
            acc = 0
        }
        accum[id] = acc
    }

    func expand(suppressShrink: Bool = false) {
        if suppressShrink { suppressUntil = Date().addingTimeInterval(1.2) }
        accum.removeAll()
        setHidden(false)
    }

    func reset() {
        lastOffset.removeAll()
        accum.removeAll()
        setHidden(false)
    }

    private func setHidden(_ value: Bool) {
        guard hidden != value else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
            hidden = value
        }
    }
}

struct ScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct ScrollChromeModifier: ViewModifier {
    @ObservedObject var chrome: ScrollChromeController
    let id: String

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, newOffset in
                chrome.handle(id: id, offsetY: newOffset)
            }
        } else {
            content
                .coordinateSpace(name: "chromeScroll-\(id)")
                .onPreferenceChange(ScrollOffsetPreferenceKey.self) { values in
                    if let minY = values[id] {
                        chrome.handle(id: id, offsetY: -minY)
                    }
                }
        }
    }
}

extension View {
    /// Apply to a tab's main ScrollView.
    func scrollChrome(_ chrome: ScrollChromeController, id: String) -> some View {
        modifier(ScrollChromeModifier(chrome: chrome, id: id))
    }

    /// iOS 17 fallback probe: overlay on the scroll content stack itself
    /// (not inside the lazy rows, so it is never destroyed while scrolling).
    func scrollChromeTracker(id: String) -> some View {
        overlay(alignment: .top) {
            Color.clear.frame(height: 1)
                .background(GeometryReader { g in
                    Color.clear.preference(
                        key: ScrollOffsetPreferenceKey.self,
                        value: [id: g.frame(in: .named("chromeScroll-\(id)")).minY])
                })
                .allowsHitTesting(false)
        }
    }
}
