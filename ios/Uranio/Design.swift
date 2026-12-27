import CoreMotion
import SwiftUI

/// Fondo de aurora que respira y toma el color de lo que está pasando.
struct Aurora: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var animated = false
    var tint: Color?

    private static let colors: [Color] = [
        Color(red: 0.05, green: 0.05, blue: 0.13), Color(red: 0.11, green: 0.10, blue: 0.36), Color(red: 0.04, green: 0.04, blue: 0.09),
        Color(red: 0.05, green: 0.18, blue: 0.36), Color(red: 0.28, green: 0.12, blue: 0.48), Color(red: 0.30, green: 0.06, blue: 0.26),
        Color(red: 0.02, green: 0.03, blue: 0.06), Color(red: 0.01, green: 0.12, blue: 0.18), Color(red: 0.06, green: 0.03, blue: 0.10),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animated || reduceMotion)) { context in
            mesh(context.date.timeIntervalSinceReferenceDate)
        }
        .ignoresSafeArea()
    }

    private func mesh(_ time: Double) -> MeshGradient {
        let x = Float(0.5 + 0.28 * sin(time / 3.6))
        let y = Float(0.45 + 0.22 * cos(time / 4.7))
        let side = Float(0.5 + 0.20 * sin(time / 5.3))
        let points: [SIMD2<Float>] = [
            SIMD2(0, 0), SIMD2(0.5, 0), SIMD2(1, 0),
            SIMD2(0, side), SIMD2(x, y), SIMD2(1, 1 - side),
            SIMD2(0, 1), SIMD2(0.5, 1), SIMD2(1, 1),
        ]
        var colors = Self.colors
        if let tint {
            colors[1] = colors[1].mix(with: tint, by: 0.35)
            colors[4] = colors[4].mix(with: tint, by: 0.45)
        }
        return MeshGradient(width: 3, height: 3, points: points, colors: colors)
    }
}

extension View {
    /// Tarjeta de cristal líquido: el color va en el borde. Con `touch`, responde al dedo.
    func card(_ tint: Color? = nil, touch: Bool = false) -> some View {
        let base = tint.map { Glass.regular.tint($0.opacity(0.06)) } ?? Glass.regular
        let edge = LinearGradient(colors: [(tint ?? .clear).opacity(0.55), (tint ?? .clear).opacity(0.10)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        return padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(touch ? base.interactive() : base, in: .rect(cornerRadius: 26))
            .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(edge, lineWidth: 1).allowsHitTesting(false) }
    }

    /// Para listas y formularios sobre la aurora.
    func auroraList() -> some View {
        scrollContentBackground(.hidden).background(Aurora())
    }

    /// Las tarjetas se encogen y se apagan al salir de la pantalla.
    func scrollPop() -> some View {
        scrollTransition(.animated(.spring(duration: 0.4))) { content, phase in
            content
                .opacity(phase.isIdentity ? 1 : 0.35)
                .scaleEffect(phase.isIdentity ? 1 : 0.92)
        }
    }

    /// Entrada escalonada.
    func appear(_ delay: Double) -> some View { modifier(Appear(delay: delay)) }

    /// Se inclina y brilla según cómo sostienes el teléfono.
    func tilt() -> some View { modifier(Tilt()) }

    /// Desliza a la derecha para completar.
    func swipeToFinish(_ action: @escaping () -> Void) -> some View { modifier(SwipeToFinish(action: action)) }
}

private struct Appear: ViewModifier {
    let delay: Double
    @State var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 28)
            .onAppear {
                withAnimation(.spring(duration: 0.65, bounce: 0.25).delay(delay)) { shown = true }
            }
    }
}

@MainActor @Observable
private final class Motion {
    private(set) var roll = 0.0
    private(set) var pitch = 0.0
    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var base: (roll: Double, pitch: Double)?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        base = nil
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let attitude = motion?.attitude else { return }
            let roll = attitude.roll
            let pitch = attitude.pitch
            MainActor.assumeIsolated { self?.update(roll: roll, pitch: pitch) }
        }
    }

    func stop() { manager.stopDeviceMotionUpdates() }

    private func update(roll newRoll: Double, pitch newPitch: Double) {
        // Relativo a como lo tenías al abrir la pantalla.
        let origin = base ?? (newRoll, newPitch)
        base = origin
        roll = max(-0.5, min(0.5, newRoll - origin.roll))
        pitch = max(-0.5, min(0.5, newPitch - origin.pitch))
    }
}

private struct Tilt: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = Motion()

    func body(content: Content) -> some View {
        let shine = LinearGradient(colors: [.clear, .white.opacity(0.13), .clear],
                                   startPoint: UnitPoint(x: motion.roll * 2 - 0.1, y: 0),
                                   endPoint: UnitPoint(x: motion.roll * 2 + 0.9, y: 1))
        content
            .overlay { shine.clipShape(.rect(cornerRadius: 26)).allowsHitTesting(false) }
            .rotation3DEffect(.degrees(motion.roll * 11), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .rotation3DEffect(.degrees(motion.pitch * -11), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
            .onAppear { if !reduceMotion { motion.start() } }
            .onDisappear { motion.stop() }
    }
}

private struct SwipeToFinish: ViewModifier {
    let action: () -> Void
    @State var offset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .background(alignment: .leading) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(.green)
                    .opacity(min(1, Double(offset) / 90))
                    .scaleEffect(min(1.2, 0.5 + offset / 130))
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { value in
                        if abs(value.translation.width) > abs(value.translation.height) {
                            offset = max(0, value.translation.width)
                        }
                    }
                    .onEnded { _ in
                        let finished = offset > 90
                        withAnimation(.bouncy) { offset = 0 }
                        if finished { action() }
                    }
            )
            .sensoryFeedback(.impact, trigger: offset > 90)
    }
}

/// Estallido de papelitos al completar algo.
struct Confetti: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let burst: Int
    @State var started: Date?

    var body: some View {
        TimelineView(.animation(paused: started == nil)) { timeline in
            Canvas { context, size in
                guard let started else { return }
                let time = timeline.date.timeIntervalSince(started)
                guard time < 1.6 else { return }
                for index in 0..<80 {
                    let angle = Double(index) * 2.399963
                    let speed = Double(110 + (index * 37) % 210)
                    let x = Double(size.width) / 2 + cos(angle) * speed * time
                    let y = Double(size.height) * 0.42 + sin(angle) * speed * time + 340 * time * time
                    var piece = context
                    piece.opacity = max(0, 1 - time / 1.6)
                    piece.translateBy(x: x, y: y)
                    piece.rotate(by: .radians(angle + time * 8))
                    piece.fill(Path(CGRect(x: -4.5, y: -2.5, width: 9, height: 5)),
                               with: .color(Theme.palette[index % Theme.palette.count]))
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .onChange(of: burst) {
            guard !reduceMotion else { return }
            started = .now
            Task {
                try? await Task.sleep(for: .seconds(1.7))
                if let began = started, Date.now.timeIntervalSince(began) >= 1.6 { started = nil }
            }
        }
    }
}

extension EventItem {
    var color: Color { isWorkout ? .green : Theme.color(calendar) }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.title3.bold())
            .fontWidth(.expanded)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)
    }
}

struct Ring<Center: View>: View {
    let progress: Double
    let color: Color
    var size: CGFloat = 76
    @ViewBuilder var center: Center
    @State var drawn = false

    var body: some View {
        let amount = drawn ? max(0.001, min(1, progress)) : 0.001
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: size / 9)
            Circle()
                .trim(from: 0, to: amount)
                .stroke(AngularGradient(colors: [color.opacity(0.55), color], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360 * amount)),
                        style: StrokeStyle(lineWidth: size / 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.65), radius: size / 14)
            center
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(.spring(duration: 1.0, bounce: 0.2).delay(0.15)) { drawn = true }
        }
        .animation(.spring, value: progress)
    }
}

struct Pill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(color.opacity(0.22), in: Capsule())
            .overlay { Capsule().stroke(color.opacity(0.35), lineWidth: 0.5) }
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
