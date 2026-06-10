import SwiftUI
import GoogleSignIn
import UIKit

struct SettingsView: View {
    @ObservedObject var permissionsManager: PermissionsManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var engine = GoogleBackupEngine()
    @AppStorage("appearanceMode") private var appearanceMode: Int = 0 // 0=system, 1=light, 2=dark
    @State private var googleUser: GIDGoogleUser? = GIDSignIn.sharedInstance.currentUser

    var body: some View {
        List {
            // MARK: - Photo Library Access
            Section {
                HStack(spacing: 12) {
                    photoStatusIcon
                    VStack(alignment: .leading, spacing: 2) {
                        Text(permissionsManager.statusLabel)
                            .font(.body)
                            .fontWeight(.medium)
                        Text(permissionsManager.statusDetail)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 4)

                Button(action: openAppSettings) {
                    Label("Manage Photo Access", systemImage: "arrow.up.forward.app")
                }
            } header: {
                Text("Photo Library")
            } footer: {
                Text("PhotoHelp works best with full access to your photo library. Tap above to change permissions in iOS Settings.")
            }

            // MARK: - Google Photos
            Section {
                if let user = googleUser {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connected")
                                .font(.body)
                                .fontWeight(.medium)
                            Text(user.profile?.email ?? "Google account")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    Button(role: .destructive, action: signOutGoogle) {
                        Label("Sign Out of Google", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "circle")
                            .foregroundColor(.secondary)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Not Connected")
                                .font(.body)
                                .fontWeight(.medium)
                            Text("Sign in to upload photos to Google Photos")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    Button(action: signInGoogle) {
                        Label("Sign in to Google", systemImage: "person.badge.plus")
                    }
                }
            } header: {
                Text("Google Photos")
            } footer: {
                Text("Google Sign-In is only needed to upload photos to Google Photos. Importing photos from Google Photos works without sign-in via the built-in photo picker.")
            }

            // MARK: - Appearance
            Section {
                Picker("Appearance", selection: $appearanceMode) {
                    Text("Same as Device").tag(0)
                    Text("Light").tag(1)
                    Text("Dark").tag(2)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Appearance")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button(action: { dismiss() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                        Text("Back")
                    }
                }
            }
        }
        .onAppear {
            permissionsManager.refreshStatus()
            googleUser = GIDSignIn.sharedInstance.currentUser
        }
    }

    // MARK: - Photo status icon

    @ViewBuilder
    private var photoStatusIcon: some View {
        switch permissionsManager.photoLibraryAuthorizationStatus {
        case .authorized:
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.green)
                .font(.title3)
        case .limited:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
                .font(.title3)
        default:
            Image(systemName: "xmark.circle.fill")
                .foregroundColor(.red)
                .font(.title3)
        }
    }

    // MARK: - Actions

    private func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func signInGoogle() {
        Task {
            let success = await engine.ensureGoogleSignIn()
            if success {
                googleUser = GIDSignIn.sharedInstance.currentUser
            }
        }
    }

    private func signOutGoogle() {
        GIDSignIn.sharedInstance.disconnect { error in
            if let error = error {
                print("Google disconnect error: \(error.localizedDescription)")
            }
        }
        engine.signOutGoogle()
        googleUser = nil
    }
}

#Preview {
    NavigationStack {
        SettingsView(permissionsManager: PermissionsManager())
    }
}
