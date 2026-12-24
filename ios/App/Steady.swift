// A binding that only changes with its value.

import SwiftUI

/// Hands its content a binding kept in @State. One made from closures (`Binding(get:set:)`, `.constant`, @SceneStorage) counts as
/// changed each time SwiftUI looks at it: the project list then drew itself again without end, which showed as a white screen, a
/// busy processor and some 500 MB more every minute.
struct Steady<Value: Equatable, Content: View>: View {
    @Binding private var source: Value
    @State private var value: Value
    private let content: (Binding<Value>) -> Content

    init(_ source: Binding<Value>, @ViewBuilder content: @escaping (Binding<Value>) -> Content) {
        _source = source
        _value = State(initialValue: source.wrappedValue)
        self.content = content
    }

    var body: some View {
        content($value)
            .onChange(of: source) { _, new in if value != new { value = new } }
            .onChange(of: value) { _, new in if source != new { source = new } }
    }
}
