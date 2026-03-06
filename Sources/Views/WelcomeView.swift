import SwiftUI
import GoogleSignIn

// A simple wrapper view to handle Google SignIn button natively via SDK
struct GoogleSignInButtonView: UIViewRepresentable {
    func makeUIView(context: Context) -> GIDSignInButton {
        return GIDSignInButton()
    }
    
    func updateUIView(_ uiView: GIDSignInButton, context: Context) {}
}

struct WelcomeView: View {
    @StateObject private var permissionsManager = PermissionsManager()
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding: Bool = false
    @State private var showingHome = false
    
    var body: some View {
        NavigationView {
            VStack(spacing: 30) {
                Spacer()
                
                Image("HeroIllustration")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                
                Text("Welcome to PhotoHelp")
                    .font(.largeTitle)
                    .fontWeight(.bold)
                    .multilineTextAlignment(.center)
                
                Text("Clean up duplicates, share photos with the people you love, and move photos between Apple Photos and Google Photos — all in one place.")
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                
                Spacer()
                
                if permissionsManager.hasAnyPhotoAccess {
                    VStack(spacing: 20) {
                        // Limited access banner — guide to Settings
                        if permissionsManager.isLimitedAccess {
                            VStack(spacing: 8) {
                                HStack {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundColor(.orange)
                                    Text("Limited Access")
                                        .font(.headline)
                                        .foregroundColor(.orange)
                                }
                                
                                Text("You've given us access to only some of your photos. To find all duplicates, please grant full access in Settings.")
                                    .font(.body)
                                    .multilineTextAlignment(.center)
                                    .foregroundColor(.secondary)
                                
                                Button(action: {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        UIApplication.shared.open(url)
                                    }
                                }) {
                                    Text("Open Settings")
                                        .font(.body)
                                        .fontWeight(.medium)
                                        .foregroundColor(.blue)
                                        .padding()
                                        .frame(maxWidth: .infinity, minHeight: 60)
                                        .background(Color.blue.opacity(0.1))
                                        .cornerRadius(12)
                                }
                            }
                            .padding()
                            .background(Color.orange.opacity(0.08))
                            .cornerRadius(16)
                            .padding(.horizontal)
                        } else {
                            HStack {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.green)
                                    .font(.title)
                                Text("Apple Photos Connected")
                                    .font(.headline)
                            }
                        }
                        
                        // Primary action: Go to Home hub
                        NavigationLink(destination: HomeView(), isActive: $showingHome) {
                            Button(action: {
                                hasCompletedOnboarding = true
                                showingHome = true
                            }) {
                                Text("Get Started")
                                    .font(.title2)
                                    .fontWeight(.semibold)
                                    .foregroundColor(.white)
                                    .padding()
                                    .frame(maxWidth: .infinity, minHeight: 60) // 60pt minimum hit target
                                    .background(Color.blue)
                                    .cornerRadius(12)
                            }
                            .padding(.horizontal, 40)
                        }
                        
                        // Google Sign-In — clearly optional, secondary action
                        VStack(spacing: 8) {
                            Text("Want to back up to Google Photos too?")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            
                            GoogleSignInButtonView()
                                .frame(height: 50)
                                .padding(.horizontal, 40)
                                .onTapGesture {
                                    handleGoogleSignIn()
                                }
                            
                            Text("Optional — you can skip this")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.top, 10)
                    }
                } else {
                    VStack(spacing: 15) {
                        Text("To get started, we need permission to securely scan your Apple Photos library. You can remove this at any time from Settings. Please select full access for best performance.")
                            .font(.body)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        
                        Button(action: {
                            Task {
                                await permissionsManager.requestPhotoLibraryAccess()
                            }
                        }) {
                            Text("I Understand - Start Scan")
                                .font(.title3)
                                .fontWeight(.semibold)
                                .foregroundColor(.white)
                                .padding()
                                .frame(maxWidth: .infinity, minHeight: 60) // 60pt minimum hit target
                                .background(Color.blue)
                                .cornerRadius(12)
                        }
                        .padding(.horizontal, 40)
                    }
                }
                
                Spacer()
            }
            .navigationBarHidden(true)
        }
    }
    
    private func handleGoogleSignIn() {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootViewController = windowScene.windows.first?.rootViewController else {
            return
        }
        
        // Request Google Photos scopes so the token can access the Photos Library API
        let additionalScopes = [
            GoogleBackupEngine.photosReadOnlyScope,
            GoogleBackupEngine.photosAppendScope
        ]
        
        GIDSignIn.sharedInstance.signIn(withPresenting: rootViewController, hint: nil, additionalScopes: additionalScopes) { signInResult, error in
            if let error = error {
                print("Error signing in to Google: \(error.localizedDescription)")
                return
            }
            
            if let user = signInResult?.user {
                print("Successfully signed in as \(user.profile?.name ?? "Unknown")")
                print("Granted scopes: \(user.grantedScopes ?? [])")
            }
        }
    }
}

#Preview {
    WelcomeView()
}
