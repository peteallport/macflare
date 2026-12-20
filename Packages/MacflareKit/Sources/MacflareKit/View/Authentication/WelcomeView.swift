//
//  WelcomeView.swift
//  macflare
//
//  Created by Peter C. Allport on 6/24/25.
//

import AppKit
import SwiftUI
#if DEBUG
import Inject
#endif

@MainActor
struct VisualEffectView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let effectView = NSVisualEffectView()
        effectView.material = .sidebar
        effectView.blendingMode = .behindWindow
        return effectView
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
    }
}

struct SignInPermissions: View {
    @Bindable var auth: CloudflareAuthManager

    var body: some View {
        Menu {
            Button("Full Access") { auth.signInAccess = .full }
            Button("Read Only") { auth.signInAccess = CloudflareWriteAccess() }
            Divider()
            Toggle("Manage Tunnels", isOn: $auth.signInAccess.tunnels)
            Toggle("Manage DNS", isOn: $auth.signInAccess.dns)
            Toggle("Manage Tags", isOn: $auth.signInAccess.tags)
        } label: {
            if auth.signInAccess == .full {
                Label("Full Access", systemImage: "key.fill")
            } else if auth.signInAccess.scopes.isEmpty {
                Label("Read Only", systemImage: "key")
            } else {
                Label("Custom Access", systemImage: "key.fill")
            }
        }
        .fixedSize()
        .disabled(!auth.hasRegistration || auth.state.isAuthenticating)
    }
}

@MainActor
struct WelcomeView: View {
    var exploreDemo: () -> Void = {}
    var retryRegistration: (() -> Void)?

#if DEBUG
    @Inject.ObserveInjection var inject
#endif
    @Environment(CloudflareAuthManager.self) private var authManager

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            // App Icon/Logo
            Image(systemName: "cloud.fill")
                .font(.system(size: 80, weight: .ultraLight))
                .foregroundStyle(.tint)

            // Welcome Text
            VStack(spacing: 16) {
                Text("Macflare")
                    .font(.largeTitle)
                    .fontWeight(.bold)
                    .accessibilityIdentifier("welcomeTitle")

                Text("Cloudflare for power users on macOS.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("welcomeSubtitle")
            }

            Spacer()

            // Action Buttons
            VStack(spacing: 16) {
                Button {
                    Task { await authManager.signIn() }
                } label: {
                    Text("Sign in with Cloudflare")
                        .foregroundStyle(.black)
                        .opacity(authManager.state.isAuthenticating ? 0 : 1)
                        .overlay {
                            if authManager.state.isAuthenticating { ProgressView().controlSize(.small) }
                        }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!authManager.hasRegistration || authManager.state.isAuthenticating)
                .accessibilityIdentifier("cloudflareSignInButton")

                if authManager.hasRegistration {
                    SignInPermissions(auth: authManager)
                        .menuStyle(.borderlessButton)
                }

                Button("Explore Demo", systemImage: "play.circle", action: exploreDemo)
                    .controlSize(.large)
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(authManager.state.isAuthenticating)
                    .accessibilityIdentifier("exploreDemo")

                if !authManager.hasRegistration {
                    if let retryRegistration {
                        Text("Cloudflare sign-in is unavailable.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Retry Sign-In", action: retryRegistration)
                    } else {
                        Text("Configure the Cloudflare OAuth client and reopen Macflare to sign in.")
                            .font(.callout).foregroundStyle(.secondary)
                            .accessibilityIdentifier("missingRegistration")
                    }
                }
                if authManager.state == .authenticating {
                    Button("Cancel") { Task { await authManager.signOut() } }
                        .accessibilityIdentifier("cancelSignInButton")
                }
                if authManager.canRetrySession {
                    Button("Retry Session") { Task { await authManager.retry() } }
                        .accessibilityIdentifier("retrySessionButton")
                    Button("Sign Out") { Task { await authManager.signOut() } }
                }

                if authManager.canRetrySignOut {
                    Button("Remove Saved Session") { Task { await authManager.signOut() } }
                        .accessibilityIdentifier("removeSavedSessionButton")
                }
                if let notice = authManager.sessionNotice {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if let message = authManager.state.failureMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 20)

            Spacer()
        }
        .padding()
        .workspaceMaterial()
        .frame(maxWidth: .infinity,
               maxHeight: .infinity)

#if DEBUG
        .enableInjection()
#endif

    }
}

#Preview {
    WelcomeView()
        .environment(CloudflareAuthManager())
}
