// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MarionetteKit
import SwiftUI

struct PerformanceOverlay: View {
    let session: SessionModel
    let barEdge: HorizontalEdge?
    @State private var panelSize = CGSize.zero
    @Environment(\.foldContext) private var fold
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    private var history: PerformanceHistory { session.performanceHistory }
    @State private var translation = CGSize.zero
    @GestureState private var dragging = false

    private var animation: Animation? { reduceMotion ? nil : .snappy }

    var body: some View {
        GeometryReader { proxy in
            let position = session.performancePosition
            let area = proxy.size
            let drag = translation
            ViewThatFits(in: .vertical) {
                if expanded {
                    panel(expanded: true, short: false, width: area.width)
                    panel(expanded: true, short: true, width: area.width)
                }
                panel(expanded: false, short: false, width: area.width)
                Color.clear.frame(width: 0, height: 0).allowsHitTesting(false)
            }
            .environment(\.layoutDirection, direction)
            .highPriorityGesture(
                DragGesture(coordinateSpace: .named("performance-area"))
                    .updating($dragging) { _, state, _ in state = true }
                    .onChanged { translation = $0.translation }
                    .onEnded { value in
                        let destination = position.released(in: area, panel: panelSize, translation: value.translation)
                        withAnimation(animation) {
                            translation = .zero
                            session.movePerformanceOverlay(to: destination)
                        }
                    }
            )
            .onChange(of: dragging) { _, active in
                // Cancellation (for example, a system gesture) skips onEnded.
                if !active, translation != .zero { withAnimation(animation) { translation = .zero } }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { panelSize = $0 }
            .alignmentGuide(.leading) { dimensions in
                -position.origin(in: area, panel: CGSize(width: dimensions.width, height: dimensions.height), translation: drag).x
            }
            .alignmentGuide(.top) { dimensions in
                -position.origin(in: area, panel: CGSize(width: dimensions.width, height: dimensions.height), translation: drag).y
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The saved position and the drag both measure from the physical left edge.
            .environment(\.layoutDirection, .leftToRight)
        }
        .coordinateSpace(name: "performance-area")
        .padding(10)
        // Use the same pane as the control strip when the fold divides the picture.
        .padding(direction == .leftToRight ? .leading : .trailing, fold.pose == .book ? fold.division?.maxX ?? 0 : 0)
        .padding(.top, session.uiState.isWindowed ? 44 : 0)
        // Keep the same bounds when the controls fade, including the glass around the glyphs.
        .padding(.bottom, session.uiState.bottomObstruction + (verticalStrip ? 0 : 82))
        .padding(.leading, verticalStrip && barEdge == .leading ? 60 : 0)
        .padding(.trailing, verticalStrip && barEdge == .trailing ? 60 : 0)
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
    }

    private func panel(expanded: Bool, short: Bool, width: CGFloat) -> some View {
        Button {
            withAnimation(animation) { self.expanded.toggle() }
        } label: {
            VStack(spacing: short ? 6 : 10) {
                HStack(spacing: 6) {
                    Text(verbatim: fps)
                    if expanded {
                        Spacer()
                    } else {
                        curve.frame(height: 18)
                    }
                    Text(verbatim: bitrate)
                }
                .font(expanded ? .headline : .caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                if expanded {
                    curve.frame(height: short ? 24 : 42)
                    details(compact: short)
                }
            }
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, expanded ? 16 : 12)
            .padding(.vertical, expanded ? (short ? 9 : 14) : 7)
            .frame(width: min(width, expanded ? 268 : 218))
            .clipShape(.rect(cornerRadius: expanded ? 24 : 18))
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: expanded ? 24 : 18))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("performance-overlay")
        .accessibilityLabel("Performance Overlay")
        .accessibilityValue(accessibilitySummary(expanded: expanded))
    }

    private var verticalStrip: Bool {
        barEdge != nil && session.uiState.bottomObstruction == 0
    }

    private func accessibilitySummary(expanded: Bool) -> Text {
        guard expanded else { return Text("Compact, \(fps), \(bitrate)") }
        let value = history.latest
        var summary = Text("Expanded, \(fps), \(bitrate)")
        if let gap = value.longestFrameGap { summary = Text("\(summary), Longest Frame Gap \(milliseconds(gap))") }
        if let time = value.decodeTime { summary = Text("\(summary), Decode Time \(milliseconds(time))") }
        if let jitter = value.jitter { summary = Text("\(summary), Jitter \(milliseconds(jitter))") }
        if let loss = value.packetLoss { summary = Text("\(summary), Packet Loss \(loss, format: .percent)") }
        if let rtt = value.roundTripTime { summary = Text("\(summary), Round Trip \(milliseconds(rtt))") }
        if let size = session.selectedDisplay?.pixelSize {
            summary = Text("\(summary), Resolution \(size.width) × \(size.height)")
        }
        if let codec = value.videoCodec { summary = Text("\(summary), Codec \(codec)") }
        return summary
    }

    private var fps: String {
        guard let rate = history.latest.framesPerSecond else { return "– FPS" }
        return "\(Int(rate.rounded())) FPS"
    }

    private var bitrate: String {
        guard let bits = history.latest.bitrate else { return "– Mbps" }
        if bits < 1_000_000 { return "\(Int((bits / 1000).rounded())) Kbps" }
        return (bits / 1_000_000).formatted(.number.precision(.fractionLength(1))) + " Mbps"
    }

    private func details(compact: Bool) -> some View {
        let value = history.latest
        return Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: compact ? 4 : 9) {
            GridRow {
                metric(Text("Longest Frame Gap"), value.longestFrameGap.map(milliseconds))
                metric(Text("Decode Time"), value.decodeTime.map(milliseconds))
            }
            if value.jitter != nil || value.packetLoss != nil {
                GridRow {
                    metric(Text("Jitter"), value.jitter.map(milliseconds))
                    metric(Text("Packet Loss"), value.packetLoss?.formatted(.percent.precision(.fractionLength(0...2))))
                }
            }
            GridRow {
                metric(Text("Resolution"), session.selectedDisplay.map { "\($0.pixelSize.width) × \($0.pixelSize.height)" })
                metric(Text("Codec"), value.videoCodec)
            }
            if let rtt = value.roundTripTime {
                GridRow {
                    metric(Text("Round Trip"), milliseconds(rtt))
                }
            }
        }
    }

    private func metric(_ title: Text, _ reading: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: reading ?? "–")
                .font(.subheadline.weight(.medium))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func milliseconds(_ time: Duration) -> String {
        (time / .milliseconds(1)).formatted(.number.precision(.fractionLength(0...1))) + " ms"
    }

    private var curve: some View {
        let samples = history.samples
        return Canvas { context, size in
            guard let last = samples.last else { return }
            let peak = max(60, samples.compactMap(\.fps).max() ?? 0)
            for segment in samples.split(whereSeparator: { $0.fps == nil }) {
                let points = segment.compactMap { sample -> CGPoint? in
                    guard let fps = sample.fps else { return nil }
                    let age = (last.time - sample.time) / .seconds(PerformanceHistory.window)
                    return CGPoint(x: (size.width - 4) * (1 - age) + 2, y: (size.height - 4) * (1 - fps / peak) + 2)
                }
                guard let first = points.first, let end = points.last else { continue }
                var line = Path()
                line.addLines(points)
                context.stroke(line, with: .color(.mint), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                line.addLine(to: CGPoint(x: end.x, y: size.height))
                line.addLine(to: CGPoint(x: first.x, y: size.height))
                line.closeSubpath()
                context.fill(line, with: .linearGradient(Gradient(colors: [.mint.opacity(0.38), .clear]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                if segment.last?.time == last.time || points.count == 1 {
                    context.fill(Path(ellipseIn: CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)), with: .color(.mint))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
