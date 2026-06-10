import SwiftUI
import GoogleSignIn
import Photos

@main
struct PhotoHelpApp: App {
    @AppStorage("appearanceMode") private var appearanceMode: Int = 0 // 0=system, 1=light, 2=dark
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding: Bool = false
    
    private var colorScheme: ColorScheme? {
        switch appearanceMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }
    
    var body: some Scene {
        WindowGroup {
            Group {
                if hasCompletedOnboarding {
                    NavigationStack {
                        HomeView()
                    }
                } else {
                    WelcomeView()
                }
            }
            .task {
                // Restore Google Sign-In session from keychain on launch
                GIDSignIn.sharedInstance.restorePreviousSignIn { user, error in
                    if let error = error as NSError?,
                       error.code != -4 { // -4 = no saved session, expected on first launch
                        print("Google restore sign-in: \(error.localizedDescription)")
                    }
                }
            }
            .onOpenURL { url in
                GIDSignIn.sharedInstance.handle(url)
            }
            .preferredColorScheme(colorScheme)
        }
    }
}
