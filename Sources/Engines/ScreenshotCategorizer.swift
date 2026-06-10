import Foundation

/// Pure OCR-text categorizer extracted from ScreenshotEngine.
/// No Photos import — fully testable without simulator.
enum ScreenshotCategorizer {
    enum Category: String {
        case receipts = "Receipts"
        case junk = "Junk"
        case uncategorized = "Uncategorized"
    }

    static func categorize(text: String) -> Category {
        let lowered = text.lowercased()
        let wordCount = text.split(separator: " ").count

        // Receipt / Document signals
        let receiptPatterns = [
            "$", "total", "subtotal", "tax", "order #", "order number",
            "confirmation", "receipt", "invoice", "payment", "shipping",
            "billing", "amount due", "card ending", "transaction",
            "purchase", "qty", "quantity", "item total"
        ]
        let receiptMatches = receiptPatterns.filter { lowered.contains($0) }.count

        // High confidence: multiple receipt signals or dollar amount + any receipt word
        if receiptMatches >= 2 || (lowered.contains("$") && receiptMatches >= 1) {
            return .receipts
        }

        // Document signals (not receipts but still worth keeping)
        let documentPatterns = [
            "address", "phone", "email", "date:", "name:",
            "appointment", "prescription", "doctor", "hospital",
            "flight", "booking", "reservation", "itinerary",
            "password", "username", "account", "reference"
        ]
        let documentMatches = documentPatterns.filter { lowered.contains($0) }.count
        if documentMatches >= 2 || (wordCount > 50 && documentMatches >= 1) {
            return .receipts  // Documents go in the "keep" bucket
        }

        // Junk / Meme signals: very little text content
        if wordCount <= 5 {
            return .junk
        }

        // Social media UI clutter
        let socialPatterns = [
            "retweet", "like", "follow", "share", "comment",
            "views", "subscribers", "❤️", "👍", "😂",
            "tiktok", "instagram", "snapchat", "facebook"
        ]
        let socialMatches = socialPatterns.filter { lowered.contains($0) }.count
        if socialMatches >= 2 {
            return .junk
        }

        return .uncategorized
    }
}
