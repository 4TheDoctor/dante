#if os(macOS)
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import DanteRemoteKit

/// Draws the dust of each answer's colour at several moments, side by side, into a PNG to look at: only when
/// `DANTE_SPARK_FRAMES` names the file (`DANTE_SPARK_FRAMES=/tmp/sparks.png swift test --filter SparkFrames`).
@Suite("The dust, drawn to look at")
@MainActor
struct SparkFramesTests {
    static let times: [Double] = [0.04, 0.1, 0.18, 0.28, 0.4, 0.55, 0.7]
    /// Flame, gold and the green of "Ya la vi", as the app has them.
    static let colours: [Color] = [Color(red: 0.85, green: 0.27, blue: 0.17), Color(red: 0.83, green: 0.64, blue: 0.30),
                                   Color(red: 0.50, green: 0.64, blue: 0.42)]

    @Test("a contact sheet of the three answers' dust", .enabled(if: ProcessInfo.processInfo.environment["DANTE_SPARK_FRAMES"] != nil))
    func contactSheet() throws {
        let path = try #require(ProcessInfo.processInfo.environment["DANTE_SPARK_FRAMES"])
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let size: CGFloat = 92
        let sheet = VStack(spacing: 0) {
            ForEach(Self.colours.indices, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(Self.times, id: \.self) { time in
                        ZStack {
                            Circle().stroke(.white.opacity(0.2), lineWidth: 1).frame(width: size, height: size)
                            SparkCloud(burst: SparkBurst(start: start, seed: 7), colour: Self.colours[row], size: size,
                                       date: start.addingTimeInterval(time))
                            Text(String(format: "%.2f s", time)).font(.caption).foregroundStyle(.white.opacity(0.5))
                                .frame(maxHeight: .infinity, alignment: .bottom).padding(4)
                        }
                        .frame(width: size * 2.4, height: size * 2.4)
                    }
                }
            }
        }
        .background(Color(red: 0.06, green: 0.03, blue: 0.024))
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let destination = try #require(CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }
}
#endif
