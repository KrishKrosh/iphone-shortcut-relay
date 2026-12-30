import SwiftUI

/// The relay itself, drawn as a switch between your computer and what it controls.
/// Off: the arm is up. On: it is closed. Trouble: the wire is cut on the side that failed.
struct Circuit: View {
    enum Cut { case none, computer, phone }
    var closed: Bool
    var cut = Cut.none
    var line: CGFloat = 5
    var labels = true

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Wires(cut: cut, line: line).stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
                Arm(angle: closed ? 0 : 27).stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
                Joints(line: line).fill()
            }
            .aspectRatio(3.4, contentMode: .fit)
            if labels {
                HStack { Text("Computer"); Spacer(); Text(Product.destination) }.font(.subheadline.weight(.semibold))
            }
        }
        .accessibilityHidden(true)
    }

    /// The arm swings from `pivot` and lands on `contact`.
    nonisolated static func pivot(_ r: CGRect) -> CGPoint { CGPoint(x: r.minX + r.width * 0.32, y: r.maxY - r.height * 0.14) }
    nonisolated static func contact(_ r: CGRect) -> CGPoint { CGPoint(x: r.minX + r.width * 0.68, y: r.maxY - r.height * 0.14) }
}

private struct Wires: Shape {
    let cut: Circuit.Cut
    let line: CGFloat

    func path(in r: CGRect) -> Path {
        let pivot = Circuit.pivot(r), contact = Circuit.contact(r), inset = line * 1.8
        var p = Path()
        func wire(_ a: CGFloat, _ b: CGFloat, broken: Bool) {
            guard broken else { p.move(to: CGPoint(x: a, y: pivot.y)); p.addLine(to: CGPoint(x: b, y: pivot.y)); return }
            let middle = (a + b) / 2, gap = line * 2.4, tick = line * 2
            p.move(to: CGPoint(x: a, y: pivot.y)); p.addLine(to: CGPoint(x: middle - gap, y: pivot.y))
            p.move(to: CGPoint(x: middle + gap, y: pivot.y)); p.addLine(to: CGPoint(x: b, y: pivot.y))
            for x in [middle - gap, middle + gap] { p.move(to: CGPoint(x: x - tick / 2, y: pivot.y + tick)); p.addLine(to: CGPoint(x: x + tick / 2, y: pivot.y - tick)) }
        }
        wire(r.minX + inset, pivot.x, broken: cut == .computer)
        wire(contact.x, r.maxX - inset, broken: cut == .phone)
        return p
    }
}

private struct Arm: Shape {
    var angle: Double
    var animatableData: Double { get { angle } set { angle = newValue } }

    func path(in r: CGRect) -> Path {
        let pivot = Circuit.pivot(r), length = Circuit.contact(r).x - pivot.x, a = angle * .pi / 180
        return Path { $0.move(to: pivot); $0.addLine(to: CGPoint(x: pivot.x + cos(a) * length, y: pivot.y - sin(a) * length)) }
    }
}

private struct Joints: Shape {
    let line: CGFloat

    func path(in r: CGRect) -> Path {
        let y = Circuit.pivot(r).y, size = line * 1.8
        return Path { p in
            for x in [r.minX + size, Circuit.pivot(r).x, Circuit.contact(r).x, r.maxX - size] { p.addEllipse(in: CGRect(x: x - size, y: y - size, width: size * 2, height: size * 2)) }
        }
    }
}
