import SwiftUI
import WebKit
import ClaudeUsageCore

/// Shows the given provider's WKWebView at its login page so cookies land in the store.
struct LoginWebView: UIViewRepresentable {
    let webView: WKWebView
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        webView.load(URLRequest(url: url))
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Sheet chrome with a Done button the user taps after logging in.
struct LoginSheet: View {
    let webView: WKWebView
    let url: URL
    let title: String
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            LoginWebView(webView: webView, url: url)
                .ignoresSafeArea()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onDone)
                    }
                }
        }
    }
}
