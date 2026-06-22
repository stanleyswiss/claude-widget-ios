import SwiftUI
import WebKit
import ClaudeUsageCore

/// Holds a transient OAuth popup web view so the login sheet can present it.
@MainActor
final class PopupHost: ObservableObject {
    @Published var popup: WKWebView?
}

/// Wraps a provider's WKWebView, loading its login page once.
struct LoginWebView: UIViewRepresentable {
    let webView: WKWebView
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        webView.load(URLRequest(url: url))
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Wraps an already-loading WKWebView (an OAuth popup) without navigating it.
struct ExistingWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Sheet chrome with a Done button the user taps after logging in. Presents
/// OAuth popups (Sign in with Apple/Google) as a full-screen child.
struct LoginSheet: View {
    let service: UsageService
    let title: String
    let onDone: () -> Void
    @StateObject private var host = PopupHost()

    var body: some View {
        NavigationStack {
            LoginWebView(webView: service.webView, url: service.config.loginPageURL)
                .ignoresSafeArea()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone) }
                }
                .onAppear { service.popupHost = host }
                .onDisappear { service.popupHost = nil }
                .fullScreenCover(isPresented: Binding(
                    get: { host.popup != nil },
                    set: { if !$0 { host.popup = nil } }),
                    onDismiss: { service.reloadAfterAuth() }) {
                    if let popup = host.popup {
                        NavigationStack {
                            ExistingWebView(webView: popup)
                                .ignoresSafeArea()
                                .navigationTitle("Sign in")
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button("Close") { host.popup = nil }
                                    }
                                }
                        }
                    }
                }
        }
    }
}
