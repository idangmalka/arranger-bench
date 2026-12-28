import BenchCore
import SwiftUI

/// A number or key name that can be typed or stepped. Text is applied on Return or when focus leaves.
struct ValueField: View {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    var isKey = false
    var width: CGFloat = 56
    let set: (Int) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    private func show(_ v: Int) -> String { isKey ? noteName(v) : String(v) }
    private func apply() {
        if let v = isKey ? noteNumber(text) : Int(text.trimmingCharacters(in: .whitespaces)) {
            let c = min(max(v, range.lowerBound), range.upperBound)
            if c != value { set(c) }
            text = show(c)
        } else { text = show(value) }
    }
    var body: some View {
        HStack(spacing: 2) {
            TextField(label, text: $text).labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit().frame(width: width)
                .focused($focused).onSubmit(apply)
                .accessibilityLabel(label)
            Stepper(label, value: Binding(get: { value }, set: { v in set(min(max(v, range.lowerBound), range.upperBound)) }), in: range).labelsHidden()
        }
        .onAppear { text = show(value) }
        .onChange(of: value) { text = show(value) }
        .onChange(of: focused) { if !focused { apply() } }
    }
}

/// Text that commits on Return or when focus leaves, so each keystroke is not an edit.
struct NameField: View {
    let label: String
    let value: String
    let set: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    private func apply() {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { text = value } else if t != value { set(t) }
    }
    var body: some View {
        TextField(label, text: $text).textFieldStyle(.roundedBorder).focused($focused).onSubmit(apply)
            .accessibilityLabel(label)
            .onAppear { text = value }
            .onChange(of: value) { text = value }
            .onChange(of: focused) { if !focused { apply() } }
    }
}

/// A square on/off button that tells VoiceOver its state.
struct TogglePad: View {
    let text: String, label: String, on: Bool, color: Color, action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text).font(.caption.bold()).frame(width: 20, height: 18)
                .background(on ? color : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(on ? Color.black : Color.primary)
        }.buttonStyle(.plain).help(label).accessibilityLabel(label).accessibilityValue(on ? "On" : "Off").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The part of a long horizontal axis that is visible, in the axis's own units.
struct Viewport: Equatable {
    var start = 0.0
    var span = 1.0
    mutating func clampTo(_ total: Double, minSpan: Double) {
        span = min(max(span, min(minSpan, total)), max(total, 1))
        start = min(max(start, 0), max(0, total - span))
    }
    mutating func zoom(_ factor: Double, around x: Double? = nil, total: Double, minSpan: Double) {
        let c = x ?? start + span / 2, f = (c - start) / span
        span *= factor
        clampTo(total, minSpan: minSpan)
        start = c - f * span
        clampTo(total, minSpan: minSpan)
    }
}

struct AxisScroller: View {
    @Binding var view: Viewport
    let total: Double
    @State private var origin: Double?
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, k = w / max(total, 1), knob = max(24, view.span * k), free = max(1, total - view.span)
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.12))
                Capsule().fill(.secondary.opacity(0.5)).frame(width: min(w, knob)).offset(x: (w - min(w, knob)) * view.start / free)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if origin == nil { origin = view.start }
                view.start = min(max(0, origin! + v.translation.width / max(1, w - knob) * free), free)
            }.onEnded { _ in origin = nil })
        }
        .frame(height: 9).opacity(view.span >= total ? 0.25 : 1)
        .accessibilityHidden(true)
    }
}

private struct HorizontalScroll: ViewModifier {
    let act: (CGFloat) -> Void
    @State private var inside = false
    @State private var monitor: Any?
    func body(content: Content) -> some View {
        content.onHover { inside = $0 }
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
                    let sideways = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY)
                    guard inside, sideways else { return e }
                    act(-e.scrollingDeltaX * (e.hasPreciseScrollingDeltas ? 1 : 12))
                    return nil
                }
            }
            .onDisappear { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }
    }
}
extension View {
    /// Reports sideways scrolling in points, leaving vertical scrolling alone.
    func onHorizontalScroll(_ act: @escaping (CGFloat) -> Void) -> some View { modifier(HorizontalScroll(act: act)) }
}
