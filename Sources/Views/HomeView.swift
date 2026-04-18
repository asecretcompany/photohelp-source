import SwiftUI
import GoogleSignIn
import UIKit

struct HomeView: View {
    @StateObject private var permissionsManager = PermissionsManager()
    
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
                    
                    // Move Photos (two-way transfer)
                    NavigationLink(destination: TransferHubView()) {
                        FeatureCard(
                            icon: "arrow.left.arrow.right",
                            iconColor: .green,
                            title: "Move Photos",
                            description: "Copy photos between your iPhone and Google Photos."
                        )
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
                    
                    // Screenshot Purge
                    NavigationLink(destination: ScreenshotPurgeView()) {
                        FeatureCard(
                            icon: "camera.viewfinder",
                            iconColor: .indigo,
                            title: "Screenshot Purge",
                            description: "Find and sort your screenshots. Keep receipts, delete the junk."
                        )
                    }
                    
                    // Photo Quality
                    NavigationLink(destination: PhotoQualityView()) {
                        FeatureCard(
                            icon: "eye.trianglebadge.exclamationmark",
                            iconColor: .red,
                            title: "Photo Quality",
                            description: "Find blurry photos and shots where someone blinked."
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
