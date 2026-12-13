import SwiftUI

extension View {
    /// Accepts files and folders dragged from the Finder, with an accent frame while targeted
    /// (PLAN §12, drag and drop). Wallpapers dragged out of the sidebar are not taken back.
    func fileDrop(_ perform: @escaping ([URL]) -> Void) -> some View {
        modifier(FileDrop(perform: perform))
    }
}

private struct FileDrop: ViewModifier {
    let perform: ([URL]) -> Void
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, session in
                if session.localSession == nil { perform(urls) }
            }
            .dropConfiguration { session in
                DropConfiguration(operation: session.localSession == nil ? .copy : .forbidden)
            }
            .onDropSessionUpdated { session in
                switch session.phase {
                case .entering, .active: isTargeted = session.localSession == nil
                default: isTargeted = false
                }
            }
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
