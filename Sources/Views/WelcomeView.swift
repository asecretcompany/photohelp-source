import SwiftUI

struct WelcomeView: View {
    @StateObject private var permissionsManager = PermissionsManager()
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding: Bool = false
    @State private var showingHome = false
    
    var body: some View {
        NavigationStack {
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
                                    .frame(maxWidth: .infinity, minHeight: 60)
                                    .background(Color.blue)
                                    .cornerRadius(12)
                            }
                            .padding(.horizontal, 40)
                        }
                        
                        // Reassuring note — Google is available later, no sign-in needed here
                        Text("Google Photos support is built in — no setup needed here.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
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
}

#Preview {
    WelcomeView()
}
