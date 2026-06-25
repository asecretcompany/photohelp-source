# PhotoHelp

PhotoHelp is an iOS application designed to help you clean up duplicates, share photos, and seamlessly move media between Apple Photos and Google Photos.

## Features

- **Find Duplicates**: Scan your Apple Photo library for exact and near-duplicate photos.
- **Shared Albums**: Browse shared albums, select photos to share or copy.
- **Move Photos**: Copy photos between your iPhone and Google Photos.
- **Space Hogs**: Find videos and photos eating up your storage.
- **Screenshot Purge**: Find and sort your screenshots. Keep receipts, delete the junk.
- **Photo Quality**: Find blurry photos and shots where someone blinked.

## Getting Started

### Prerequisites
- Xcode 16.0 or later (for iOS 26.0+ deployment target)
- Swift 6.0
- A valid Apple Developer account (for running on device)
- Google Cloud Project with Photos Library API enabled

### Setup

1. Clone the repository:
   ```bash
   git clone https://github.com/asecretcompany/photohelp-source.git
   ```
2. Open `PhotoHelp.xcodeproj` in Xcode (or use `xcodegen` with `project.yml`).
3. Configure your Google OAuth Client ID:
   - Provide your own `GIDClientID` and reverse DNS URL scheme in `project.yml` or `Info.plist`.
4. Configure your Apple Development Team:
   - Provide your Apple Development Team ID to sign the app.
5. Build and run the `PhotoHelp` scheme.

## License

This project is licensed under the GNU General Public License v3.0 - see the [LICENSE](LICENSE) file for details.
