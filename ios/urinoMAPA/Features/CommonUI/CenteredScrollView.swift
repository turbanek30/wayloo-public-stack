import SwiftUI

/// A page that sits centred while it fits and scrolls when it does not, so a larger text size
/// cannot push content or a button off the screen. `.scrollBounceBehavior(.basedOnSize)` keeps it
/// still at the default size. The content is as tall as the scroll view at least, which is what
/// keeps it centred. Pin buttons with `.safeAreaInset(edge: .bottom)` on this view: the reader sees
/// the space left above the inset, so the page does not scroll for the inset's height.
struct CenteredScrollView<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content.frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
