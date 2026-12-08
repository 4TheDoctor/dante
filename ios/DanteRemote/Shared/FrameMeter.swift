#if DEBUG
import Foundation
import QuartzCore
import UIKit

/// Debug builds only, and only when launched with `DANTE_FRAMES=1`: watches the screen's frames and prints each one
/// that came late (a hitch), how late, and what the person did just before, so a stutter can be read from the console
/// while the app runs on the phone:
/// `xcrun devicectl device process launch --console --terminate-existing --environment-variables '{"DANTE_FRAMES":"1"}' --device <UDID> com.4thedoctor.dante.remote`
@MainActor
final class FrameMeter: NSObject {
    static let shared = FrameMeter()

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var lastEvent: (name: String, at: CFTimeInterval)?

    /// Whether the launch asked the home to press its answers by itself (`DANTE_AUTOTAP=1`).
    nonisolated static var autoTaps: Bool { ProcessInfo.processInfo.environment["DANTE_AUTOTAP"] != nil }

    /// Starts watching, if the launch asked for it.
    func startIfAsked() {
        guard ProcessInfo.processInfo.environment["DANTE_FRAMES"] != nil, link == nil else { return }
        // The console is a pipe: print each line as it comes, not in blocks.
        setvbuf(stdout, nil, _IOLBF, 0)
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        print("FRAMES: watching")
        // Once the window is up, every finger down and up is noted too, without taking any touch from the app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
            window?.addGestureRecognizer(TouchNoter())
        }
    }

    /// Notes something the person did (or the app did for them), so a late frame after it names it.
    func mark(_ name: String) {
        guard link != nil else { return }
        lastEvent = (name, CACurrentMediaTime())
        print(String(format: "FRAMES: %.3f %@", CACurrentMediaTime(), name))
    }

    /// Prints a measure (a size, say) without counting it as a step.
    func measure(_ text: String) {
        guard link != nil else { return }
        print("SIZE: \(text)")
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { last = now }
        guard last > 0 else { return }
        let gap = now - last
        let frame = link.targetTimestamp - link.timestamp
        guard frame > 0, gap > frame * 1.5 else { return }
        let after = lastEvent.map { String(format: ", %.0f ms after \"%@\"", (now - $0.at) * 1000, $0.name) } ?? ""
        print(String(format: "FRAMES: %.3f late frame %.1f ms (%d dropped)%@", now, gap * 1000, Int((gap / frame).rounded()) - 1, after))
    }
}

/// Notes each finger down and up for the frame meter, and lets every touch through to the app as if it were not there.
private final class TouchNoter: UIGestureRecognizer, UIGestureRecognizerDelegate {
    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        FrameMeter.shared.mark("finger down")
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        FrameMeter.shared.mark("finger up")
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
#endif

import SwiftUI

extension View {
    /// Debug builds watching frames: prints this view's size each time it changes, named, to read a layout from the
    /// console. Nothing in other builds.
    @ViewBuilder
    func measured(_ name: String) -> some View {
        #if DEBUG
        onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            FrameMeter.shared.measure("\(name) \(Int(size.width.rounded())) x \(Int(size.height.rounded()))")
        }
        #else
        self
        #endif
    }
}
