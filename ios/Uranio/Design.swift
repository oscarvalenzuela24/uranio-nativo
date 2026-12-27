import SwiftUI

/// Fondo de tinta con un resplandor quieto del color de lo que está pasando.
struct Backdrop: View {
    var tint: Color?

    var body: some View {
        ZStack {
            Theme.ink
            if let tint {
                RadialGradient(colors: [tint.opacity(0.42), tint.opacity(0.12), .clear],
                               center: UnitPoint(x: 0.2, y: -0.05), startRadius: 0, endRadius: 620)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.8), value: tint)
        .ignoresSafeArea()
    }
}

extension View {
    /// Superficie lisa, como la de la PC. El color se reserva para la franja de cada elemento.
    func card() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.055), in: .rect(cornerRadius: 18))
    }

    /// Para listas y formularios sobre el fondo.
    func backdropList() -> some View {
        scrollContentBackground(.hidden).background(Backdrop())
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

    /// Desliza a la derecha para completar.
    func swipeToFinish(_ action: @escaping () -> Void) -> some View { modifier(SwipeToFinish(action: action)) }
}

private struct Appear: ViewModifier {
    let delay: Double
    @State var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .onAppear {
                withAnimation(.spring(duration: 0.65, bounce: 0).delay(delay)) { shown = true }
            }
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
            .font(.title3.weight(.semibold))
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
            Circle().stroke(color.opacity(0.18), lineWidth: size / 14)
            Circle()
                .trim(from: 0, to: amount)
                .stroke(color, style: StrokeStyle(lineWidth: size / 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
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
            .background(color.opacity(0.16), in: Capsule())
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
