import SwiftUI
import UIKit

struct StorageCoachView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Header
                VStack(spacing: 12) {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 60))
                        .foregroundColor(.yellow)
                    
                    Text("Free Up Space the Apple Way")
                        .font(.title)
                        .fontWeight(.bold)
                        .multilineTextAlignment(.center)
                    
                    Text("Apple has a built-in feature that automatically shrinks photos on your phone while keeping the originals safe in iCloud. Here's how to turn it on:")
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 8)
                
                // Steps
                StorageCoachStep(
                    number: 1,
                    icon: "gearshape.fill",
                    title: "Open Settings",
                    description: "Tap the gray gear icon on your Home Screen to open the Settings app."
                )
                
                StorageCoachStep(
                    number: 2,
                    icon: "person.crop.circle",
                    title: "Tap Your Name",
                    description: "At the very top of Settings, tap your name (your Apple Account)."
                )
                
                StorageCoachStep(
                    number: 3,
                    icon: "icloud.fill",
                    title: "Tap iCloud",
                    description: "In your Apple Account settings, tap on \"iCloud.\""
                )
                
                StorageCoachStep(
                    number: 4,
                    icon: "photo.fill",
                    title: "Tap Photos",
                    description: "Under the \"Apps Using iCloud\" section, tap on \"Photos.\""
                )
                
                StorageCoachStep(
                    number: 5,
                    icon: "checkmark.circle.fill",
                    title: "Turn on \"Optimize iPhone Storage\"",
                    description: "Select this option. Your phone will automatically keep smaller versions of photos on your device and store the full-quality originals in iCloud. You won't notice any difference when viewing them!"
                )
                
                // Reassurance
                VStack(spacing: 12) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 30))
                        .foregroundColor(.green)
                    
                    Text("Your photos are safe!")
                        .font(.headline)
                    
                    Text("The originals are always stored safely in iCloud. Your phone just keeps smaller versions to save space. When you open a photo, it automatically downloads the full version.")
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.green.opacity(0.08))
                .cornerRadius(16)
                
                // Open Settings button
                Button(action: {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }) {
                    HStack {
                        Image(systemName: "gearshape")
                        Text("Open Settings")
                    }
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Color.blue)
                    .cornerRadius(12)
                }
            }
            .padding()
        }
        .navigationTitle("Storage Tips")
    }
}

struct StorageCoachStep: View {
    let number: Int
    let icon: String
    let title: String
    let description: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            // Step number badge
            ZStack {
                Circle()
                    .fill(Color.blue)
                    .frame(width: 36, height: 36)
                
                Text("\(number)")
                    .font(.headline)
                    .foregroundColor(.white)
            }
            
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .foregroundColor(.blue)
                    Text(title)
                        .font(.headline)
                }
                
                Text(description)
                    .font(.body)
                    .foregroundColor(.secondary)
            }
        }
    }
}

#Preview {
    NavigationStack {
        StorageCoachView()
    }
}
