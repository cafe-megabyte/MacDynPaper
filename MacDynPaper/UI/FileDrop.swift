import SwiftUI

extension View {
    /// Accepts files and folders dragged from the Finder, with an accent frame while targeted
    /// (PLAN §12, drag and drop).
    func fileDrop(_ perform: @escaping ([URL]) -> Void) -> some View {
        modifier(FileDrop(perform: perform))
    }
}

private struct FileDrop: ViewModifier {
    let perform: ([URL]) -> Void
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                perform(urls)
                return true
            } isTargeted: { isTargeted = $0 }
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.accentColor, lineWidth: 3)
                        .padding(4)
                        .allowsHitTesting(false)
                }
            }
    }
}
