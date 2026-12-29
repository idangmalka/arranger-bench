import SwiftUI

private struct SheetRoom: EnvironmentKey { static let defaultValue: CGFloat = 680 }
extension EnvironmentValues {
    /// The height of the window a sheet belongs to. A sheet grows with its content up to this.
    var sheetRoom: CGFloat { get { self[SheetRoom.self] } set { self[SheetRoom.self] = newValue } }
}

private extension View {
    func measured(_ height: Binding<CGFloat>) -> some View {
        background(GeometryReader { g in Color.clear.onAppear { height.wrappedValue = g.size.height }.onChange(of: g.size.height) { height.wrappedValue = g.size.height } })
    }
}

/// A sheet as high as its content, up to the height of the window. Past that the middle scrolls, and the choices and buttons stay in view.
struct FitSheet<Top: View, Content: View, Bottom: View>: View {
    /// What the middle shows. Another page begins at its top.
    var page = 0
    @ViewBuilder var top: Top
    @ViewBuilder var content: Content
    @ViewBuilder var bottom: Bottom
    @Environment(\.sheetRoom) private var room
    @State private var above: CGFloat = 0
    @State private var below: CGFloat = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) { top }.measured($above)
            FitScroll(most: max(90, room - above - below - 68), page: page) { content }
            HStack { Spacer(); bottom }.measured($below)
        }.padding(20).frame(width: 600)
    }
}

/// As high as its content, up to `most`. After that it scrolls, and says so for as long as something is left below.
struct FitScroll<Content: View>: View {
    let most: CGFloat
    var page = 0
    @ViewBuilder var content: Content
    @State private var inside = CGRect.zero
    private var height: CGFloat { max(1, min(inside.height, most)) }
    private var isMore: Bool { inside.maxY > height + 6 }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { content }.frame(maxWidth: .infinity, alignment: .leading).id("all")
                    .background(GeometryReader { g in
                        let f = g.frame(in: .named("fit"))
                        Color.clear.onAppear { inside = f }.onChange(of: f) { inside = f }
                    })
            }
            .coordinateSpace(name: "fit").frame(height: height).onChange(of: page) { reader.scrollTo("all", anchor: .top) }
            .mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .black.opacity(isMore ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: min(44, height / 2)) } }
            .overlay(alignment: .bottom) {
                if isMore {
                    Button { withAnimation { reader.scrollTo("all", anchor: .bottom) } } label: { Label("More below", systemImage: "chevron.down") }
                        .controlSize(.small).help("Scroll to the end")
                }
            }
        }
    }
}

/// Warnings that say the same about many samples, put together. The first is shown in full and the others by name.
struct WarningGroup: Equatable {
    var text: String, all: [String]

    static func together(_ notes: [String]) -> [WarningGroup] {
        func split(_ s: String) -> (name: String, rest: String)? {
            guard let a = s.firstIndex(of: "“"), let b = s[a...].firstIndex(of: "”") else { return nil }
            return (String(s[a...b]), s[..<a] + "“”" + s[s.index(after: b)...])
        }
        /// Keys and numbers may differ within a group.
        func shape(_ s: String) -> String { split(s).map { $0.rest.replacingOccurrences(of: #"\b[A-G]#?-?\d+|\d[\d,.]*"#, with: "#", options: .regularExpression) } ?? s }
        var order: [String] = [], groups: [String: [String]] = [:]
        for n in notes { let k = shape(n); if groups[k] == nil { order.append(k) }; groups[k, default: []].append(n) }
        return order.flatMap { k -> [WarningGroup] in
            let all = groups[k]!
            guard all.count > 2 else { return all.map { .init(text: $0, all: [$0]) } }
            let parts = all.compactMap(split), names = parts.dropFirst().map(\.name), left = names.count - 3
            return [.init(text: "\(all[0]) \(Set(parts.map(\.rest)).count == 1 ? "The same goes for" : "With other keys or numbers, this also goes for") \(names.count) more: \(names.prefix(3).joined(separator: ", "))\(left > 0 ? " and \(left) others" : "").", all: all)]
        }
    }
}

/// One warning, with the rest of its group behind a click.
struct WarningLine: View {
    let group: WarningGroup
    @State private var open = false
    init(_ text: String) { group = .init(text: text, all: [text]) }
    init(_ group: WarningGroup) { self.group = group }
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(group.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if group.all.count > 1 {
                    DisclosureGroup("Show all \(group.all.count) in full", isExpanded: $open) { SheetLines(group.all) }.font(.callout)
                }
            }
        } icon: { Image(systemName: "exclamationmark.triangle").symbolRenderingMode(.multicolor) }
    }
}

struct SheetLines: View {
    let text: [String]
    init(_ text: [String]) { self.text = text }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(text.enumerated()), id: \.offset) { Text($0.element).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
    }
}
