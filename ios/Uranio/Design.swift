import SwiftUI

/// Fondo de aurora que respira; el movimiento se apaga con «Reducir movimiento».
struct Aurora: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var animated = false

    private static let colors: [Color] = [
        Color(red: 0.05, green: 0.05, blue: 0.13), Color(red: 0.10, green: 0.10, blue: 0.32), Color(red: 0.04, green: 0.04, blue: 0.09),
        Color(red: 0.06, green: 0.16, blue: 0.32), Color(red: 0.24, green: 0.12, blue: 0.42), Color(red: 0.26, green: 0.07, blue: 0.24),
        Color(red: 0.02, green: 0.03, blue: 0.06), Color(red: 0.02, green: 0.11, blue: 0.16), Color(red: 0.05, green: 0.03, blue: 0.09),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animated || reduceMotion)) { context in
            mesh(context.date.timeIntervalSinceReferenceDate)
        }
        .ignoresSafeArea()
    }

    private func mesh(_ time: Double) -> MeshGradient {
        let x = Float(0.5 + 0.22 * sin(time / 4))
        let y = Float(0.5 + 0.18 * cos(time / 5))
        let points: [SIMD2<Float>] = [
            SIMD2(0, 0), SIMD2(0.5, 0), SIMD2(1, 0),
            SIMD2(0, 0.5), SIMD2(x, y), SIMD2(1, 0.5),
            SIMD2(0, 1), SIMD2(0.5, 1), SIMD2(1, 1),
        ]
        return MeshGradient(width: 3, height: 3, points: points, colors: Self.colors)
    }
}

extension View {
    /// Tarjeta de cristal líquido.
    func card(_ tint: Color? = nil) -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(tint.map { Glass.regular.tint($0.opacity(0.28)) } ?? Glass.regular,
                         in: .rect(cornerRadius: 26))
    }

    /// Para listas y formularios sobre la aurora.
    func auroraList() -> some View {
        scrollContentBackground(.hidden).background(Aurora())
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.title3.bold())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }
}

struct Ring<Center: View>: View {
    let progress: Double
    let color: Color
    var size: CGFloat = 76
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: size / 9)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: size / 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring, value: progress)
            center
        }
        .frame(width: size, height: size)
    }
}

struct Pill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.25), in: Capsule())
            .foregroundStyle(color)
    }
}

/// «Atrasada», «en 3 horas», «mañana»…
struct DuePill: View {
    let due: Date
    var done = false

    var body: some View {
        let late = !done && due < .now
        let soon = !done && due.timeIntervalSinceNow < 86400
        Pill(text: late ? "Atrasada" : due.formatted(.relative(presentation: .named)),
             color: late ? .red : soon ? .orange : .cyan)
    }
}
