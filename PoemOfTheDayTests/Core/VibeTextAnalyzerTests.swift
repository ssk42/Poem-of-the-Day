import Foundation
import XCTest
@testable import Poem_of_the_Day

final class VibeTextAnalyzerTests: XCTestCase {
    private func article(_ title: String, description: String? = nil, content: String? = nil) -> NewsArticle {
        NewsArticle(title: title, description: description, content: content, publishedAt: .distantPast,
                    source: NewsSource(name: "Synthetic fixture", id: nil), url: nil)
    }

    private func engine(_ json: String? = nil) -> VibeTextAnalyzer {
        VibeTextAnalyzer(keywordData: json.map { Data($0.utf8) })
    }

    func testMissingMalformedAndPartialKeywordConfigurationKeepEveryMoodAvailable() throws {
        for json in [nil, "invalid-json", "{}", #"{"hopeful":["  FRESH  "],"peaceful":[],"not-a-mood":["word"]}"#] as [String?] {
            let analyzer = engine(json)
            XCTAssertEqual(Set(analyzer.vibeKeywords.keys), Set(DailyVibe.allCases))
            XCTAssertTrue(analyzer.vibeKeywords.values.allSatisfy { !$0.isEmpty })
        }
        let overridden = engine(#"{"hopeful":["  FRESH  "],"peaceful":[]}"#)
        XCTAssertEqual(overridden.vibeKeywords[.hopeful], ["fresh"])
        XCTAssertTrue(overridden.vibeKeywords[.peaceful]?.contains("tranquil") == true)
    }

    func testNewMoodStillReachableWhenResourceContainsOnlyOriginalCategories() {
        let analyzer = engine(#"{"hopeful":["hope"],"contemplative":["thought"],"energetic":["fast"],"peaceful":["calm"],"melancholic":["sad"],"inspiring":["inspire"],"uncertain":["doubt"],"celebratory":["celebrate"],"reflective":["reflect"],"determined":["resolve"]}"#)
        for (word, mood) in [("whimsy", DailyVibe.whimsical), ("expedition", .adventurous),
                             ("vintage", .nostalgic), ("urgent", .urgent), ("reverent", .solemn),
                             ("frolic", .playful), ("enigma", .mysterious), ("defiant", .rebellious),
                             ("empathy", .compassionate), ("conquest", .triumphant)] {
            let result = analyzer.analyze(from: [article(word)])
            XCTAssertEqual(result.vibe, mood, "Keyword: \(word)")
            XCTAssertEqual(result.confidence, 1.0)
        }
    }

    func testNegationWordsAreNotRemovedBeforeScoring() {
        let analyzer = engine()
        for text in ["not good", "NOT good", "no hope", "never good", "without progress"] {
            XCTAssertEqual(analyzer.analyze(from: [article(text)]).sentiment.positivity, 0.0, text)
        }
        for text in ["no loss", "not bad", "never terrible"] {
            XCTAssertEqual(analyzer.analyze(from: [article(text)]).sentiment.positivity, 1.0, text)
        }
        XCTAssertEqual(analyzer.analyze(from: [article("good")]).sentiment.positivity, 1.0)
        XCTAssertEqual(analyzer.analyze(from: [article("loss")]).sentiment.positivity, 0.0)
    }

    func testNegatedContractionsRecognizeStraightAndCurlyApostrophes() {
        let analyzer = engine()
        for text in ["isn't good", "isn’t good", "can't celebrate", "can’t celebrate", "weren't successful", "weren’t successful"] {
            XCTAssertEqual(analyzer.analyze(from: [article(text)]).sentiment.positivity, 0.0, text)
        }
        XCTAssertEqual(analyzer.analyze(from: [article("wasn't bad")]).sentiment.positivity, 1.0)
    }

    func testNegationDoesNotCrossSentenceFieldOrArticleBoundaries() {
        let analyzer = engine()
        let cases: [[NewsArticle]] = [
            [article("never"), article("good")],
            [article("never", description: "good")],
            [article("neutral", description: "never", content: "good")],
            [article("never. Good")],
            [article("never; good")],
            [article("never\ngood")]
        ]
        for articles in cases {
            XCTAssertEqual(analyzer.analyze(from: articles).sentiment.positivity, 1.0)
        }
        for text in ["not good. Great", "not good — great", "not good but great", "not good, however great"] {
            XCTAssertEqual(analyzer.analyze(from: [article(text)]).sentiment.positivity, 0.5, text)
        }
        XCTAssertEqual(analyzer.analyze(from: [article("not only good but great")]).sentiment.positivity, 1.0)
    }

    func testMarkupAttributesAndCommentsDoNotBecomeNewsSentiment() {
        let analyzer = engine()
        let mixedMarkup = article("Report", description: """
        <!-- wonderful excellent --><a href="https://example.test/good" title="great > happy">bad</a>
        """)
        let result = analyzer.analyze(from: [mixedMarkup])
        XCTAssertEqual(result.sentiment.positivity, 0.0)
        XCTAssertEqual(VibeTextAnalyzer.plainText("Five < seven &amp; nine > six"), "Five < seven & nine > six")
    }

    func testEncodedApostropheAndWhitespaceStillAllowNegation() {
        let analyzer = engine()
        for value in ["not&nbsp;good", "isn&rsquo;t good", "isn&#8217;t good", "isn&#x2019;t good"] {
            XCTAssertEqual(analyzer.analyze(from: [article(value)]).sentiment.positivity, 0.0, value)
        }
        XCTAssertEqual(VibeTextAnalyzer.plainText("A &unknown; B"), "A &unknown; B")
    }

    func testSameMoodScoreUsesStableDeclarationOrderAndKeywordTiesAreStable() {
        let analyzer = engine(#"{"hopeful":["zebra","alpha"],"contemplative":["alpha","zebra"]}"#)
        let articles = [article("zebra alpha")]
        for _ in 0..<40 {
            let result = analyzer.analyze(from: articles)
            XCTAssertEqual(result.vibe, .hopeful)
            XCTAssertEqual(result.keywords, ["alpha", "zebra"])
            XCTAssertEqual(result.confidence, 1)
        }
    }

    func testZeroMatchDoesNotInventThemes() {
        let result = engine().analyze(from: [article("quartz")])
        XCTAssertEqual(result.vibe, .contemplative)
        XCTAssertEqual(result.confidence, 0)
        XCTAssertTrue(result.keywords.isEmpty)
        XCTAssertTrue(result.reasoning.contains("No tracked news themes were detected"))
        XCTAssertFalse(result.reasoning.contains("Key themes include:"))
    }

    func testThemeTiesUseStableOrderAndOnlyIncludeActualMatches() {
        let result = engine().analyze(from: [article("AI health economy")])
        XCTAssertTrue(result.reasoning.contains("Key themes include: economy, health, technology."))
        let lone = engine().analyze(from: [article("AI")])
        XCTAssertTrue(lone.reasoning.contains("Key themes include: technology."))
        XCTAssertFalse(lone.reasoning.contains("health"))
    }

    func testShortAIKeywordCanBeRecognizedWithoutSubstringMatching() {
        let analyzer = engine(#"{"hopeful":["ai"]}"#)
        XCTAssertEqual(analyzer.analyze(from: [article("AI")]).vibe, .hopeful)
        XCTAssertEqual(analyzer.analyze(from: [article("chair")]).confidence, 0)
    }

    func testTitleRetainsThreeTimesTheWeightOfOtherFields() {
        let analyzer = engine(#"{"hopeful":["alpha"],"contemplative":["omega"]}"#)
        let result = analyzer.analyze(from: [article("alpha", description: "omega", content: "omega")])
        XCTAssertEqual(result.vibe, .hopeful)
        XCTAssertEqual(result.confidence, 0.6, accuracy: 0.00001)
    }

    func testSemanticContributionPreservesEstablishedThirtySeventyWeights() {
        let analyzer = engine(#"{"hopeful":["alpha"]}"#)
        let articles = [article("alpha")]
        let keywordOnly = analyzer.analyze(from: articles)
        let hybrid = analyzer.analyze(from: articles, semanticScores: [.peaceful: 0.3])
        XCTAssertEqual(keywordOnly.vibe, .hopeful)
        XCTAssertEqual(keywordOnly.confidence, 1.0)
        XCTAssertEqual(hybrid.vibe, .peaceful)
        XCTAssertEqual(hybrid.confidence, 0.7, accuracy: 0.00001)
    }

    func testMissingOrNonfiniteSemanticScoresUseKeywordConfidence() {
        let analyzer = engine(#"{"hopeful":["alpha"]}"#)
        let articles = [article("alpha")]
        for scores in [nil, [:], [.peaceful: .nan], [.urgent: .infinity]] as [[DailyVibe: Double]?] {
            let result = analyzer.analyze(from: articles, semanticScores: scores)
            XCTAssertEqual(result.vibe, .hopeful)
            XCTAssertEqual(result.confidence, 1.0)
            XCTAssertTrue(result.backgroundColorInfo.intensity.isFinite)
        }
    }

    func testModelConfidenceIsNotMistakenForPositiveNewsSentiment() throws {
        let result = try XCTUnwrap(engine().analysisForModel(vibe: .urgent, confidence: 0.95,
            reasoning: "  Negative news  ", keywords: [" Alert ", "alert", "", "Response", "Risk", "Care", "City", "Extra"],
            articles: [article("bad crisis")]))
        XCTAssertEqual(result.vibe, .urgent)
        XCTAssertEqual(result.confidence, 0.95)
        XCTAssertEqual(result.sentiment.positivity, 0.0)
        XCTAssertEqual(result.reasoning, "Negative news")
        XCTAssertEqual(result.keywords, ["Alert", "Response", "Risk", "Care", "City"])
        XCTAssertGreaterThanOrEqual(result.backgroundColorInfo.intensity, 0.3)
        XCTAssertLessThanOrEqual(result.backgroundColorInfo.intensity, 1.0)
    }

    func testModelRejectsInvalidConfidenceOrMissingEvidence() {
        let analyzer = engine()
        for confidence in [-0.1, 1.01, .nan, .infinity] {
            XCTAssertNil(analyzer.analysisForModel(vibe: .hopeful, confidence: confidence, reasoning: "Evidence", keywords: [],
                                                   articles: [article("good")]))
        }
        XCTAssertNil(analyzer.analysisForModel(vibe: .hopeful, confidence: 0.5, reasoning: "  ", keywords: [],
                                               articles: [article("good")]))
        XCTAssertNil(analyzer.analysisForModel(vibe: .hopeful, confidence: 0.5, reasoning: "Evidence", keywords: [], articles: []))
    }

    func testEmptyInputStaysNeutral() {
        let result = engine().analyze(from: [])
        XCTAssertEqual(result.vibe, .contemplative)
        XCTAssertEqual(result.confidence, 0.0)
        XCTAssertEqual(result.sentiment.positivity, 0.5)
        XCTAssertEqual(result.sentiment.energy, 0.5)
        XCTAssertEqual(result.backgroundColorInfo.intensity, 0.0)
        XCTAssertTrue(result.keywords.isEmpty)
    }

    func testMovedNewsModelsKeepCodableAndTextContracts() throws {
        let original = article("Headline", description: "Description", content: "Details")
        let decoded = try JSONDecoder().decode(NewsArticle.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.publishedAt, original.publishedAt)
        XCTAssertEqual(decoded.source.name, original.source.name)
        XCTAssertEqual(decoded.fullText, "Headline Description Details")
        XCTAssertEqual(article("Headline", description: "", content: nil).fullText, "Headline")
    }

    #if SWIFT_PACKAGE
    func testActualRepositoryKeywordJSONAndRepresentativeOriginalMoods() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "VibeKeywords", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let analyzer = VibeTextAnalyzer(keywordData: data)
        XCTAssertEqual(Set(analyzer.vibeKeywords.keys), Set(DailyVibe.allCases))
        XCTAssertEqual(analyzer.analyze(from: [article("whimsy fancy")]).vibe, .whimsical)
        let hopeful = analyzer.analyze(from: [article("Scientists discover breakthrough treatment for rare disease",
            description: "New research brings hope to thousands of patients worldwide",
            content: "This amazing discovery represents a major step forward in medical science, offering new hope and optimism for the future")])
        XCTAssertTrue([DailyVibe.hopeful, .inspiring].contains(hopeful.vibe))
        XCTAssertGreaterThan(hopeful.sentiment.positivity, 0.5)
        let peaceful = analyzer.analyze(from: [article("New nature preserve opens to public",
            description: "Tranquil sanctuary offers peaceful retreat from city life",
            content: "Visitors can enjoy calm walks through serene landscapes, finding harmony and balance in this soothing natural environment")])
        XCTAssertEqual(peaceful.vibe, .peaceful)
        XCTAssertLessThan(peaceful.sentiment.energy, 0.7)
        let energetic = analyzer.analyze(from: [article("City marathon breaks attendance records",
            description: "Thousands of runners participate in high-energy event",
            content: "The atmosphere was electric with excitement as participants pushed their limits in this dynamic, action-packed competition")])
        XCTAssertTrue([DailyVibe.energetic, .celebratory].contains(energetic.vibe))
        XCTAssertGreaterThan(energetic.sentiment.energy, 0.5)
        let melancholic = analyzer.analyze(from: [article("Farewell to beloved community leader",
            description: "Remembering a life of service and dedication",
            content: "The community mourns the loss while celebrating memories of kindness, wisdom, and gentle leadership that touched so many lives")])
        XCTAssertTrue([DailyVibe.melancholic, .reflective].contains(melancholic.vibe))
        XCTAssertLessThan(melancholic.sentiment.positivity, 0.7)
        let contemplative = analyzer.analyze(from: [article("Philosophers gather to discuss meaning of progress",
            description: "Deep questions about society's direction spark thoughtful debate",
            content: "Scholars engaged in profound discussions about wisdom, understanding, and the deeper meanings of human advancement")])
        XCTAssertTrue([DailyVibe.contemplative, .reflective].contains(contemplative.vibe))
        XCTAssertGreaterThan(contemplative.sentiment.complexity, 0.5)

    }
    #endif
}
