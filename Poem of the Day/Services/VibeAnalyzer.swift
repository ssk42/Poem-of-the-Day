//
//  VibeAnalyzer.swift
//  Poem of the Day
//
//  Created by Claude Code on 2025-06-19.
//

import Foundation
import NaturalLanguage

actor VibeAnalyzer: VibeAnalyzerProtocol {
    private let textAnalyzer: VibeTextAnalyzer
    private let embedding: NLEmbedding?
    private let vibeVectors: [DailyVibe: [Double]]
    private let aiAnalyzer: Any? // Holds AIVibeAnalyzer on supported devices

    init(useDeviceModels: Bool = true) {
        let data = Bundle.main.url(forResource: "VibeKeywords", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
        let textAnalyzer = VibeTextAnalyzer(keywordData: data)
        self.textAnalyzer = textAnalyzer
        let embedding = useDeviceModels ? NLEmbedding.sentenceEmbedding(for: .english) : nil
        self.embedding = embedding

        if useDeviceModels {
            if embedding == nil {
                AppLogger.shared.warning("NLEmbedding is NIL. Semantic analysis will be disabled.", category: .vibe)
            } else {
                AppLogger.shared.info("NLEmbedding loaded successfully.", category: .vibe)
            }
        }

        var vectors: [DailyVibe: [Double]] = [:]
        if let embedding {
            for vibe in DailyVibe.allCases {
                let keywords = textAnalyzer.vibeKeywords[vibe]?.prefix(5).joined(separator: " ") ?? ""
                let definition = "\(vibe.displayName). \(vibe.description). \(keywords)"
                if let vector = embedding.vector(for: definition) {
                    vectors[vibe] = vector
                }
            }
        }
        self.vibeVectors = vectors

        if useDeviceModels, #available(iOS 26, *) {
            self.aiAnalyzer = AIVibeAnalyzer()
        } else {
            self.aiAnalyzer = nil
        }
    }

    func analyzeVibe(from articles: [NewsArticle]) async -> VibeAnalysis {
        guard !articles.isEmpty else { return textAnalyzer.analyze(from: articles) }

        if #available(iOS 26, *),
           let analyzer = aiAnalyzer as? AIVibeAnalyzer, await analyzer.isAvailable,
           let aiResult = try? await analyzer.analyzeVibe(from: articles, textAnalyzer: textAnalyzer) {
            AppLogger.shared.info("AI Analysis successful: \(aiResult.vibe.displayName)", category: .vibe)
            return aiResult
        }

        AppLogger.shared.info("Using standard analysis (Keyword/Semantic)", category: .vibe)
        let semanticScores = averagedSemanticScores(from: articles)
        if semanticScores == nil {
            AppLogger.shared.warning("Using fallback keyword logic (No embedding or usable vectors).", category: .vibe)
        }
        return textAnalyzer.analyze(from: articles, semanticScores: semanticScores)
    }

    private func averagedSemanticScores(from articles: [NewsArticle]) -> [DailyVibe: Double]? {
        guard let embedding, !vibeVectors.isEmpty else { return nil }
        var scores: [DailyVibe: Double] = [:]
        var articleCount = 0
        for article in articles {
            let text = "\(VibeTextAnalyzer.plainText(article.title)) \(VibeTextAnalyzer.plainText(article.description ?? ""))"
            guard let vector = embedding.vector(for: text), !vector.isEmpty else { continue }
            var usedVector = false
            for vibe in DailyVibe.allCases {
                guard let vibeVector = vibeVectors[vibe], vibeVector.count == vector.count else { continue }
                let similarity = cosineSimilarity(vector, vibeVector)
                guard similarity.isFinite else { continue }
                usedVector = true
                scores[vibe, default: 0.0] += max(0.0, similarity)
            }
            if usedVector { articleCount += 1 }
        }
        guard articleCount > 0, !scores.isEmpty else { return nil }
        AppLogger.shared.debug("Analyzed \(articleCount) articles.", category: .vibe)
        return scores.mapValues { $0 / Double(articleCount) }
    }

    /// Calculates cosine similarity between two vectors
    private func cosineSimilarity(_ vectorA: [Double], _ vectorB: [Double]) -> Double {
        guard vectorA.count == vectorB.count else { return 0.0 }

        var dotProduct = 0.0
        var magnitudeA = 0.0
        var magnitudeB = 0.0

        for i in 0..<vectorA.count {
            dotProduct += vectorA[i] * vectorB[i]
            magnitudeA += vectorA[i] * vectorA[i]
            magnitudeB += vectorB[i] * vectorB[i]
        }

        magnitudeA = sqrt(magnitudeA)
        magnitudeB = sqrt(magnitudeB)

        if magnitudeA == 0 || magnitudeB == 0 { return 0.0 }

        return dotProduct / (magnitudeA * magnitudeB)
    }

}
