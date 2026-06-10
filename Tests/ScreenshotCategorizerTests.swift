import Testing
@testable import PhotoHelp

struct ScreenshotCategorizerTests {
    @Test func receiptByDollarAndTotal() {
        let text = "Total: $42.50 — thank you for your purchase"
        #expect(ScreenshotCategorizer.categorize(text: text) == .receipts)
    }

    @Test func receiptByMultipleSignals() {
        let text = "subtotal tax shipping amount due"
        #expect(ScreenshotCategorizer.categorize(text: text) == .receipts)
    }

    @Test func documentGoesToReceipts() {
        let text = "appointment doctor address phone email booking reservation"
        #expect(ScreenshotCategorizer.categorize(text: text) == .receipts)
    }

    @Test func junkByLowWordCount() {
        #expect(ScreenshotCategorizer.categorize(text: "lol") == .junk)
        #expect(ScreenshotCategorizer.categorize(text: "this is five words ok") == .junk)
    }

    @Test func junkBySocialPatterns() {
        let text = "retweet like follow share comment views subscribers"
        #expect(ScreenshotCategorizer.categorize(text: text) == .junk)
    }

    @Test func uncategorizedForGenericText() {
        let text = "Just a normal conversation message without any special keywords here at all"
        #expect(ScreenshotCategorizer.categorize(text: text) == .uncategorized)
    }

    @Test func emptyStringIsJunk() {
        #expect(ScreenshotCategorizer.categorize(text: "") == .junk)
    }
}
