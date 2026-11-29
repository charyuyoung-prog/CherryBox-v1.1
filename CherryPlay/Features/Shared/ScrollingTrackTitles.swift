import SwiftUI

/// 标题超出宽度时缓慢往返；可选的第二行共享周期，在端点等候。
struct ScrollingTrackTitles: View {
    let title: String
    var subtitle: String? = nil
    @State private var titleWidth = 0.0
    @State private var subtitleWidth = 0.0
    @State private var availableWidth = 0.0
    @State private var startedAt = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appTheme) private var theme

    private var longestDistance: Double { max(0, max(titleWidth, subtitleWidth) - availableWidth) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || longestDistance <= 0)) { time in
            VStack(alignment: .leading, spacing: 5) {
                line(title, font: .subheadline.weight(.medium), color: theme.palette.primaryText,
                     width: titleWidth, date: time.date) { titleWidth = $0; startedAt = Date() }
                if let subtitle, !subtitle.isEmpty {
                    line(subtitle, font: .caption, color: theme.palette.secondaryText,
                         width: subtitleWidth, date: time.date) { subtitleWidth = $0; startedAt = Date() }
                }
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear.onAppear { availableWidth = geometry.size.width; startedAt = Date() }
                    .onChange(of: geometry.size.width) { availableWidth = geometry.size.width; startedAt = Date() }
            }
        }
        .onChange(of: title) { startedAt = Date() }
        .onChange(of: subtitle) { subtitleWidth = 0; startedAt = Date() }
    }

    private func line(_ text: String, font: Font, color: Color, width: Double, date: Date,
                      measured: @escaping (Double) -> Void) -> some View {
        Text(text).font(font).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).hidden()
            .overlay(alignment: .leading) {
                Text(text).font(font).lineLimit(1).fixedSize()
                    .background {
                        GeometryReader { geometry in
                            Color.clear.onAppear { measured(geometry.size.width) }
                                .onChange(of: geometry.size.width) { measured(geometry.size.width) }
                        }
                    }
                    .offset(x: reduceMotion ? 0 : offset(distance: max(0, width - availableWidth), date: date))
            }.foregroundStyle(color).clipped().accessibilityLabel(text)
    }

    private func offset(distance: Double, date: Date) -> Double {
        guard distance > 0, longestDistance > 0 else { return 0 }
        let travel = longestDistance / 25
        let phase = max(0, date.timeIntervalSince(startedAt)).truncatingRemainder(dividingBy: travel * 2 + 4)
        if phase < 2 { return 0 }
        if phase < travel + 2 { return -min(distance, (phase - 2) * 25) }
        if phase < travel + 4 { return -distance }
        return -max(0, distance - (phase - travel - 4) * 25)
    }
}
