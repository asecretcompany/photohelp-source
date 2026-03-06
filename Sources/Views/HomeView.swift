import SwiftUI
import GoogleSignIn
import UIKit

struct HomeView: View {
    @StateObject private var permissionsManager = PermissionsManager()
    @State private var isGoogleSignedIn = GIDSignIn.sharedInstance.currentUser != nil
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Header
                HStack {
                    Spacer()
                    VStack(spacing: 8) {
                        Image("HeroIllustration")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        Text("PhotoHelp")
                            .font(.largeTitle)
                            .fontWeight(.bold)
                    }
                    Spacer()
                }
                .overlay(alignment: .topTrailing) {
                    NavigationLink(destination: SettingsView(permissionsManager: permissionsManager)) {
                        Image(systemName: "gearshape")
                            .font(.title2)
                            .foregroundColor(.secondary)
                            .frame(width: 44, height: 44)
                    }
                }
                .padding(.top, 20)
                
                // Feature Cards
                VStack(spacing: 16) {
                    // Find Duplicates
                    NavigationLink(destination: DuplicateScannerView()) {
                        FeatureCard(
                            icon: "doc.on.doc",
                            iconColor: .blue,
                            title: "Find Duplicates",
                            description: "Scan your Apple Photo library for exact and near-duplicate photos."
                        )
                    }
                    
                    // Shared Albums
                    NavigationLink(destination: SharedAlbumsView()) {
                        FeatureCard(
                            icon: "person.2.fill",
                            iconColor: .teal,
                            title: "Shared Albums",
                            description: "Browse shared albums, select photos to share or copy."
                        )
                    }
                    
                    // Move Photos (two-way transfer, only if signed in)
                    if isGoogleSignedIn {
                        NavigationLink(destination: TransferHubView()) {
                            FeatureCard(
                                icon: "arrow.left.arrow.right",
                                iconColor: .green,
                                title: "Move Photos",
                                description: "Copy photos between your iPhone and Google Photos."
                            )
                        }
                    }
                    
                    // Space Hogs
                    NavigationLink(destination: SpaceHogsView()) {
                        FeatureCard(
                            icon: "chart.bar.doc.horizontal",
                            iconColor: .orange,
                            title: "Space Hogs",
                            description: "Find the biggest videos eating up your storage."
                        )
                    }
                    
                    // Storage Coach
                    NavigationLink(destination: StorageCoachView()) {
                        FeatureCard(
                            icon: "lightbulb",
                            iconColor: .purple,
                            title: "Storage Tips",
                            description: "Learn how to free up space using Apple's built-in tools."
                        )
                    }
                    
                    // Settings
                    NavigationLink(destination: SettingsView(permissionsManager: permissionsManager)) {
                        FeatureCard(
                            icon: "gearshape",
                            iconColor: .gray,
                            title: "Settings",
                            description: "Photo access, Google Photos, and appearance."
                        )
                    }
                }
                .padding(.horizontal)
                
                Spacer(minLength: 20)
            }
        }
        .navigationBarHidden(true)
        .onAppear {
            refreshGoogleStatus()
        }
        .onChange(of: scenePhase) { _ in
            refreshGoogleStatus()
        }
    }
    
    private func refreshGoogleStatus() {
        isGoogleSignedIn = GIDSignIn.sharedInstance.currentUser != nil
    }
}

/// A large, tap-friendly card for each feature — no mystery meat navigation
struct FeatureCard: View {
    let icon: String
    let iconColor: Color
    let title: String
    let description: String
    
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 32))
                .foregroundColor(iconColor)
                .frame(width: 60, height: 60) // 60pt minimum hit target
            
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundColor(.primary)
                
                Text(description)
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.leading)
            }
            
            Spacer()
            
            Image(systemName: "chevron.right")
                .foregroundColor(.secondary)
        }
        .padding()
        .frame(minHeight: 80)
        .background(Color(.systemBackground))
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 2)
    }
}

#Preview {
    NavigationView {
        HomeView()
    }
}
