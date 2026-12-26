//
//  WebcastPlayer.swift
//  Rocketry
//

import SwiftUI
import WebKit

/// Plays a YouTube video in place. YouTube does not allow anything to be drawn over it.
struct WebcastPlayer: UIViewRepresentable {
    let youTubeID: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // The player only appears after a tap on Watch, so it may start by itself.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.youTubeID != youTubeID else { return }
        context.coordinator.youTubeID = youTubeID
        view.loadHTMLString(Self.page(youTubeID: youTubeID), baseURL: Self.origin)
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    /// YouTube refuses to play unless the app identifies itself with its bundle identifier as the referring site.
    static let origin = URL(string: "https://\((Bundle.main.bundleIdentifier ?? "com.dhawley.Rocketry").lowercased())")

    static func page(youTubeID: String) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html, body { margin: 0; height: 100%; background: #000 } iframe { width: 100%; height: 100%; border: 0; display: block }</style>
        </head>
        <body>
        <iframe src="https://www.youtube-nocookie.com/embed/\(youTubeID)?autoplay=1&playsinline=1&rel=0"
            title="Webcast" allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen
            referrerpolicy="strict-origin-when-cross-origin"></iframe>
        </body>
        </html>
        """
    }

    /// Opens links in the player, such as the one to YouTube, outside the app.
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var youTubeID: String?

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, action.targetFrame?.isMainFrame == true,
                  let url = action.request.url else { return .allow }
            await UIApplication.shared.open(url)
            return .cancel
        }

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = action.request.url { UIApplication.shared.open(url) }
            return nil
        }
    }
}
