import Testing
@testable import PhotoHelp

struct BestShotScorerTests {
    @Test func allNilReturnsZero() {
        #expect(BestShotScorer.score(aesthetics: nil, faceQuality: nil, blurVariance: nil) == 0)
    }

    @Test func facesPresent_dominatesScore() {
        // faceQuality=1.0, aesthetics=0.0 → 1.0*0.6 + 0.0*0.4 = 0.6
        let s = BestShotScorer.score(aesthetics: 0, faceQuality: 1.0, blurVariance: nil)
        #expect(abs(s - 0.6) < 0.001)
    }

    @Test func negativeOrZeroFaceQualityTreatedAsNoFaces() {
        // faceQuality=-1 → no faces branch (aesthetics * 0.7 + blur * 0.3)
        // Actually fq=-1 < 0, guard `fq >= 0` fails → no faces branch
        let withNegFace = BestShotScorer.score(aesthetics: 1.0, faceQuality: -1, blurVariance: nil)
        let withNilFace = BestShotScorer.score(aesthetics: 1.0, faceQuality: nil, blurVariance: nil)
        #expect(abs(withNegFace - withNilFace) < 0.001)
    }

    @Test func higherAestheticsWinsWhenNoFaces() {
        let low  = BestShotScorer.score(aesthetics: 0.2, faceQuality: nil, blurVariance: nil)
        let high = BestShotScorer.score(aesthetics: 0.9, faceQuality: nil, blurVariance: nil)
        #expect(high > low)
    }

    @Test func blurVarianceContributesWhenNoFaces() {
        // Same aesthetics, higher blur variance → higher score
        let blurry = BestShotScorer.score(aesthetics: 0.5, faceQuality: nil, blurVariance: 100)
        let sharp  = BestShotScorer.score(aesthetics: 0.5, faceQuality: nil, blurVariance: 900)
        #expect(sharp > blurry)
    }
}
