import SwiftUI
import WebKit

struct OriginalWebReaderView: UIViewRepresentable {
    let chapterURL: URL
    let readAccessURL: URL
    let palette: ThemePalette
    let onTapCenter: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTapCenter: onTapCenter)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = palette.uiBackground
        webView.scrollView.backgroundColor = palette.uiBackground

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        webView.addGestureRecognizer(tap)

        webView.loadFileURL(chapterURL, allowingReadAccessTo: readAccessURL)
        context.coordinator.loadedURL = chapterURL
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onTapCenter = onTapCenter
        webView.backgroundColor = palette.uiBackground
        webView.scrollView.backgroundColor = palette.uiBackground
        if context.coordinator.loadedURL != chapterURL {
            context.coordinator.loadedURL = chapterURL
            webView.loadFileURL(chapterURL, allowingReadAccessTo: readAccessURL)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTapCenter: () -> Void
        var loadedURL: URL?

        init(onTapCenter: @escaping () -> Void) {
            self.onTapCenter = onTapCenter
        }

        @objc func handleTap() {
            onTapCenter()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
