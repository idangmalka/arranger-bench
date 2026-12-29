import BenchCore
import SwiftUI

/// Text being typed, and where it belongs. It keeps the action from the moment typing began,
/// so choosing another sample cannot send the value to the wrong one.
@MainActor private final class Draft {
    var commit: (() -> Void)?
    var target: ((String) -> Void)?
    @discardableResult func finish() -> Bool { let c = commit; commit = nil; c?(); return c != nil }
}

/// The text field behind every editable value. It applies on Return, when focus leaves, and before the app saves,
/// exports, undoes or quits.
struct EntryField: View {
    @EnvironmentObject var model: AppModel
    let label: String
    let shown: String
    var placeholder = ""
    /// Applies the text, or ignores it if it makes no sense.
    let apply: (String) -> Void
    @State private var text = ""
    @State private var draft = Draft()
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: Binding(get: { text }, set: { t in
            guard t != text else { return }
            text = t
            guard focused else { return }
            let apply = apply, before = shown
            // Later keystrokes replace the text but keep the first action.
            if draft.commit == nil { draft.target = { if $0 != before { apply($0) } } }
            let target = draft.target
            draft.commit = { target?(t) }
            model.pendingEdit = { [draft] in draft.finish() }
        }), prompt: placeholder.isEmpty ? nil : Text(placeholder))
            .labelsHidden().textFieldStyle(.roundedBorder).focused($focused)
            .onSubmit { draft.finish(); text = shown }
            .accessibilityLabel(label)
            .onAppear { text = shown }
            .onDisappear { draft.finish() }
            .onChange(of: shown) { text = shown }
            .onChange(of: model.fieldReset) { text = shown }
            .onChange(of: focused) { if !focused { draft.finish(); text = shown } }
    }
}

/// A whole number or key name that can be typed or stepped.
struct ValueField: View {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    var isKey = false
    /// The chosen items do not share one value.
    var mixed = false
    var width: CGFloat = 56
    /// Steps each item from its own value, after anything still being typed has been applied.
    let step: (Int) -> Void
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            EntryField(label: label, shown: mixed ? "" : isKey ? noteName(value) : String(value), placeholder: mixed ? "Mixed" : "") { t in
                guard let v = isKey ? noteNumber(t) : Int(t.trimmingCharacters(in: .whitespaces)) else { return }
                set(min(max(v, range.lowerBound), range.upperBound))
            }.monospacedDigit().frame(width: width)
            Stepper(label) { step(1) } onDecrement: { step(-1) }.labelsHidden()
                .accessibilityValue(mixed ? "Mixed" : isKey ? noteName(value) : String(value))
        }
    }
}

struct NameField: View {
    let label: String
    let value: String
    let set: (String) -> Void
    var body: some View {
        EntryField(label: label, shown: value) { let t = $0.trimmingCharacters(in: .whitespaces); if !t.isEmpty { set(t) } }
    }
}

/// A square on/off button that tells VoiceOver its state.
struct TogglePad: View {
    let text: String, label: String, on: Bool, color: Color, action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text).font(.caption.bold()).frame(width: 20, height: 18)
                .background(on ? color : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(!on ? Color.primary : color == .accentColor ? .white : .black)
        }.buttonStyle(.plain).help(label).accessibilityLabel(label).accessibilityValue(on ? "On" : "Off").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Marks something that needs a look. The colour is only an addition: the shape says it too, and the text beside it stays readable.
struct WarningMark: View {
    var body: some View { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).imageScale(.small).accessibilityHidden(true) }
}

/// Shows which pointer belongs here, for places that react differently to a drag. Give nil for the plain arrow.
extension View {
    func pointer(_ at: @escaping (CGPoint) -> NSCursor?) -> some View {
        onContinuousHover { phase in
            switch phase {
            case .active(let p): (at(p) ?? .arrow).set()
            case .ended: NSCursor.arrow.set()
            }
        }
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

/// Pinch zoom measured from where the pinch began, so closing the fingers zooms back out.
private struct PinchZoom: ViewModifier {
    @Binding var view: Viewport
    let total: Double, minSpan: Double
    @State private var origin: Viewport?
    func body(content: Content) -> some View {
        content.simultaneousGesture(MagnifyGesture().onChanged { v in
            if origin == nil { origin = view }
            var next = origin!
            next.zoom(1 / max(0.01, v.magnification), around: next.start + next.span * v.startAnchor.x, total: total, minSpan: minSpan)
            view = next
        }.onEnded { _ in origin = nil })
    }
}

private struct HorizontalScroll: ViewModifier {
    /// The monitor outlives many redraws, so it always asks for the newest action.
    @MainActor final class Latest { var act: (CGFloat) -> Void = { _ in } }
    let act: (CGFloat) -> Void
    @State private var latest = Latest()
    @State private var inside = false
    @State private var monitor: Any?
    func body(content: Content) -> some View {
        latest.act = act
        return content.onHover { inside = $0 }
            .onAppear {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
                    let sideways = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY)
                    guard inside, sideways else { return e }
                    latest.act(-e.scrollingDeltaX * (e.hasPreciseScrollingDeltas ? 1 : 12))
                    return nil
                }
            }
            .onDisappear { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }
    }
}
extension View {
    func pinchZoom(_ view: Binding<Viewport>, total: Double, minSpan: Double) -> some View { modifier(PinchZoom(view: view, total: total, minSpan: minSpan)) }
    /// Reports sideways scrolling in points, leaving vertical scrolling alone.
    func onHorizontalScroll(_ act: @escaping (CGFloat) -> Void) -> some View { modifier(HorizontalScroll(act: act)) }
}
