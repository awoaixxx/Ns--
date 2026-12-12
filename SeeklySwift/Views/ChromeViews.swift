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
    /// 0 = fully expanded, 1 = top bar hidden + bottom bar shrunk to the
    /// small capsule. One shared progress drives BOTH bars so they move
    /// together, frame by frame, following the scroll (the linked effect
    /// in zhihu-minus-minus: the same scroll delta accumulates into the
    /// top and bottom offsets, clamped, and reversing direction starts
    /// bringing them back on the very first frame — no threshold to
    /// re-cross, no extra accumulated distance while fully hidden).
    /// Only the interaction idea is borrowed; no code (that project is
    /// GPL-3.0, see NOTICE.md).
    @Published var progress: CGFloat = 0
    var hidden: Bool { progress > 0.98 }
    var keyboardUp = false

    /// Scroll distance (pt) for a full collapse / expand cycle.
    private let distance: CGFloat = 84
    private var lastOffset: [String: CGFloat] = [:]
    private var suppressUntil = Date.distantPast

    /// offsetY: 0 at top, grows as the user scrolls down (content moves up).
    func handle(id: String, offsetY: CGFloat) {
        let last = lastOffset[id] ?? offsetY
        lastOffset[id] = offsetY
        if keyboardUp { return }
        if offsetY <= 0 {            // top / pull-refresh: fully expanded
            if progress != 0 { progress = 0 }
            return
        }
        if Date() < suppressUntil { return }
        let delta = offsetY - last
        guard delta != 0 else { return }
        // Same delta for top and bottom via the shared progress; clamped
        // so scrolling further while collapsed stores no extra distance —
        // scrolling up expands immediately, tap is not required.
        let next = min(1, max(0, progress + delta / distance))
        if next != progress { progress = next }
    }

    func expand(suppressShrink: Bool = false) {
        if suppressShrink { suppressUntil = Date().addingTimeInterval(1.2) }
        guard progress != 0 else { return }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
            progress = 0
        }
    }

    func reset() {
        lastOffset.removeAll()
        if progress != 0 {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
                progress = 0
            }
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

// MARK: - Swipe-back (interactive pop) for every pushed page
//
// SwiftUI disables the edge swipe-back gesture when the navigation bar is
// hidden (home does hide it). This bridge scans the window for navigation
// controllers and re-enables interactivePopGestureRecognizer with a
// delegate that only lets it begin when there is a page to pop to, so the
// root page never triggers it and list/category horizontal scrolling is
// untouched (edge pan only, no simultaneous recognition).

import UIKit

final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = SwipeBackDelegate()
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let nav = gestureRecognizer.view as? UINavigationController
                ?? (gestureRecognizer.view?.superview as? UINavigationController) else {
            // The gesture's view is the navigation controller's view; walk up
            // via the responder chain to find its controller.
            var responder: UIResponder? = gestureRecognizer.view
            while let r = responder {
                if let nav = r as? UINavigationController {
                    return nav.viewControllers.count > 1
                }
                responder = r.next
            }
            return false
        }
        return nav.viewControllers.count > 1
    }
}

struct SwipeBackEnabler: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        DispatchQueue.main.async { Self.enable(in: view.window) }
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async { Self.enable(in: uiView.window) }
    }
    private static func enable(in window: UIWindow?) {
        guard let window else { return }
        var stack: [UIViewController] = [window.rootViewController].compactMap { $0 }
        while let vc = stack.popLast() {
            if let nav = vc as? UINavigationController,
               let gesture = nav.interactivePopGestureRecognizer {
                gesture.isEnabled = true
                gesture.delegate = SwipeBackDelegate.shared
            }
            stack.append(contentsOf: vc.children)
            if let presented = vc.presentedViewController { stack.append(presented) }
        }
    }
}
