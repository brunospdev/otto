import SwiftUI

enum StatsTheme {
    // Pure neutral macOS dark surfaces matching Stats
    static let windowBackground = Color(red: 0x28 / 255.0, green: 0x28 / 255.0, blue: 0x29 / 255.0)
    static let windowBorder = Color(red: 0x48 / 255.0, green: 0x48 / 255.0, blue: 0x4A / 255.0)
    static let divider = Color(red: 0x36 / 255.0, green: 0x36 / 255.0, blue: 0x38 / 255.0)
    static let insetBackground = Color(red: 0x1F / 255.0, green: 0x1F / 255.0, blue: 0x20 / 255.0)
    static let insetBorder = Color(red: 0x33 / 255.0, green: 0x33 / 255.0, blue: 0x35 / 255.0)
    static let buttonBackground = Color(red: 0x2F / 255.0, green: 0x2F / 255.0, blue: 0x32 / 255.0)
    static let buttonBorder = Color(red: 0x45 / 255.0, green: 0x45 / 255.0, blue: 0x49 / 255.0)
    static let ringTrack = Color(red: 0x52 / 255.0, green: 0x52 / 255.0, blue: 0x55 / 255.0)

    // Typography
    static let textPrimary = Color.white
    static let textSecondary = Color(red: 0xA0 / 255.0, green: 0xA0 / 255.0, blue: 0xA6 / 255.0)
    static let textMuted = Color(red: 0x8E / 255.0, green: 0x8E / 255.0, blue: 0x93 / 255.0)

    // Stats telemetry accents
    static let cyan = Color(red: 0x0F / 255.0, green: 0xB8 / 255.0, blue: 0xCE / 255.0)
    static let orange = Color(red: 0xF5 / 255.0, green: 0x7E / 255.0, blue: 0x14 / 255.0)
    static let red = Color(red: 0xF2 / 255.0, green: 0x3F / 255.0, blue: 0x3A / 255.0)
    static let cyanButtonText = Color(red: 0x11 / 255.0, green: 0x13 / 255.0, blue: 0x14 / 255.0)
}

struct StatsColorSquare: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 2.2, style: .continuous)
            .fill(color)
            .frame(width: 8, height: 8)
    }
}

struct StatsRingGauge: View {
    let hiddenShare: Double   // 0...100
    let openShare: Double     // 0...100
    let centerPercent: Int

    var body: some View {
        let hiddenFrac = max(0.0, min(1.0, hiddenShare / 100.0))
        let openFrac = max(0.0, min(1.0 - hiddenFrac, openShare / 100.0))

        ZStack {
            Circle()
                .stroke(StatsTheme.ringTrack, lineWidth: 6.5)

            if hiddenFrac > 0 {
                Circle()
                    .trim(from: 0, to: CGFloat(hiddenFrac))
                    .stroke(StatsTheme.red, style: StrokeStyle(lineWidth: 6.5, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }

            if openFrac > 0 {
                Circle()
                    .trim(from: CGFloat(hiddenFrac), to: CGFloat(hiddenFrac + openFrac))
                    .stroke(StatsTheme.cyan, style: StrokeStyle(lineWidth: 6.5, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }

            Text("\(centerPercent)%")
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(StatsTheme.textPrimary)
        }
        .frame(width: 68, height: 68)
    }
}

struct StatsCompactButtonStyle: ButtonStyle {
    var primaryCyan: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let bg: Color = primaryCyan
            ? StatsTheme.cyan.opacity(configuration.isPressed ? 0.82 : 1.0)
            : StatsTheme.buttonBackground.opacity(configuration.isPressed ? 0.72 : 1.0)
        let fg: Color = primaryCyan ? StatsTheme.cyanButtonText : StatsTheme.textPrimary

        return configuration.label
            .font(.system(size: primaryCyan ? 12 : 11, weight: primaryCyan ? .bold : .medium))
            .foregroundStyle(fg)
            .padding(.horizontal, primaryCyan ? 12 : 9)
            .padding(.vertical, primaryCyan ? 7 : 4)
            .background(
                RoundedRectangle(cornerRadius: primaryCyan ? 8 : 6, style: .continuous)
                    .fill(bg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: primaryCyan ? 8 : 6, style: .continuous)
                    .strokeBorder(primaryCyan ? Color.clear : StatsTheme.buttonBorder, lineWidth: 1)
            )
    }
}
