import Foundation

/// The deterministic keyword/sentiment path shared by the device-model adapter and portable tests.
struct VibeTextAnalyzer: Sendable {
    let vibeKeywords: [DailyVibe: [String]]
    private let keywordSets: [DailyVibe: Set<String>]

    init(keywordData: Data? = nil) {
        var keywords = Self.defaultKeywords
        if let keywordData, let configured = try? JSONDecoder().decode([String: [String]].self, from: keywordData) {
            for (key, words) in configured {
                guard let vibe = DailyVibe(rawValue: key) else { continue }
                let cleaned = words.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !cleaned.isEmpty { keywords[vibe] = cleaned }
            }
        }
        // The existing resource describes only ten of the twenty moods. Keep the built-in words
        // for the other moods and for any empty/malformed override.
        self.vibeKeywords = keywords
        self.keywordSets = keywords.mapValues(Set.init)
    }

    private static let defaultKeywords: [DailyVibe: [String]] = [
        .hopeful: ["hope", "progress", "growth", "recovery", "optimistic", "peace", "breakthrough", "treatment", "new", "optimism", "discovery"],
        .contemplative: ["philosophy", "thought", "reflect", "ponder", "debate", "meaning", "questions", "society", "scholars", "discussion"],
        .energetic: ["surge", "rally", "boom", "race", "soar", "marathon", "runners", "competition", "electric", "excitement", "dynamic", "action"],
        .peaceful: ["calm", "tranquil", "serene", "nature", "green", "preserve", "sanctuary", "retreat", "soothing", "harmony"],
        .melancholic: ["farewell", "loss", "mourning", "rain", "autumn", "memorial", "remembering", "grief", "sadness"],
        .inspiring: ["inspire", "courage", "dream", "achieve", "triumph", "amazing", "major", "step", "forward"],
        .uncertain: ["uncertain", "doubt", "crossroads", "risk", "unknown"],
        .celebratory: ["celebrate", "victory", "win", "award", "festival"],
        .reflective: ["reflect", "memory", "lesson", "learned", "wisdom"],
        .determined: ["resolve", "commit", "focus", "persevere", "persist"],
        .nostalgic: ["memory", "remember", "past", "vintage", "heritage", "tradition", "childhood", "history"],
        .adventurous: ["explore", "journey", "discover", "venture", "quest", "frontier", "expedition", "voyage"],
        .whimsical: ["playful", "imaginative", "creative", "whimsy", "fancy", "peculiar", "quirky", "magic"],
        .urgent: ["immediate", "crisis", "pressing", "crucial", "critical", "urgent", "emergency", "deadline"],
        .triumphant: ["victory", "champion", "conquest", "prevail", "winning", "triumph", "success", "achieve"],
        .solemn: ["reverent", "serious", "dignified", "sacred", "honor", "memorial", "respect", "grave"],
        .playful: ["fun", "lighthearted", "joy", "game", "dance", "jest", "merry", "frolic"],
        .mysterious: ["enigma", "puzzle", "secret", "unknown", "hidden", "mystery", "riddle", "obscure"],
        .rebellious: ["defiant", "resist", "challenge", "rebel", "revolution", "uprising", "protest", "revolt"],
        .compassionate: ["kindness", "empathy", "care", "love", "tender", "compassion", "gentle", "caring"]
    ]


    // Expanded sentiment and tone lexicons - 50-100 words per category
    private let positiveWords: Set<String> = [
        "good", "great", "excellent", "amazing", "wonderful", "fantastic", "positive", "successful", "beneficial", "helpful",
        "beautiful", "love", "joy", "happy", "pleased", "excited", "thrilled", "delighted", "proud", "grateful",
        "hope", "hopeful", "optimistic", "uplifting", "progress", "improve", "improved", "improving", "win", "wins",
        "victory", "growth", "strong", "strength", "resilient", "resilience", "bright", "promising", "breakthrough",
        "innovative", "innovation", "remarkable", "inspiring", "inspiration", "encouraging", "encourage", "cheer", "cheerful",
        "celebrate", "celebration", "advance", "advances", "achieve", "achievement", "achievements", "gain", "gains",
        "boost", "booming", "surge", "surging", "record", "records", "milestone", "relief", "recover", "recovery",
        "stability", "stable", "stabilize", "thriving", "thrive", "prosper", "prosperity", "peace", "peaceful",
        "calm", "serene", "tranquil", "brilliant", "outstanding", "superb", "marvelous", "magnificent", "splendid",
        "glorious", "triumphant", "victorious", "winning", "champion", "heroic", "admirable", "praiseworthy", "commendable",
        "favorable", "advantageous", "profitable", "rewarding", "satisfying", "fulfilling", "enjoyable", "pleasurable",
        "blissful", "ecstatic", "euphoric", "jubilant", "elated", "overjoyed", "content", "satisfied", "fulfilled",
        "blessed", "fortunate", "lucky", "privileged", "cherished", "treasured", "valued", "appreciated", "esteemed",
        "respected", "honored", "revered", "beloved", "adored", "cherished", "precious", "treasured", "prized"
    ]

    private let negativeWords: Set<String> = [
        "bad", "terrible", "awful", "horrible", "negative", "failed", "disaster", "crisis", "problem", "issue",
        "concern", "worry", "fear", "angry", "sad", "disappointed", "frustrated", "upset", "troubled", "disturbed",
        "alarmed", "decline", "declined", "declining", "fall", "fallen", "falling", "drop", "dropped", "drops",
        "slump", "slumped", "slumping", "collapse", "collapsed", "collapsing", "loss", "losses", "lose", "losing",
        "risk", "risks", "warning", "warnings", "threat", "threats", "threaten", "threatened", "violence", "violent",
        "conflict", "war", "wars", "deadly", "death", "deaths", "shooting", "shootings", "fraud", "scandal",
        "corruption", "lawsuit", "lawsuits", "shortage", "shortages", "scarcity", "recession", "inflation", "layoff",
        "layoffs", "unemployment", "bankrupt", "bankruptcy", "pollution", "contamination", "outbreak", "pandemic",
        "crash", "accident", "disruption", "disruptions", "strike", "strikes", "devastating", "catastrophic", "tragic",
        "tragedy", "mourning", "grief", "sorrow", "despair", "hopeless", "bleak", "grim", "dismal", "gloomy",
        "depressing", "depressed", "melancholy", "miserable", "wretched", "pitiful", "pathetic", "deplorable",
        "dreadful", "atrocious", "appalling", "shocking", "disturbing", "alarming", "frightening", "terrifying",
        "horrifying", "nightmarish", "chaotic", "turbulent", "unstable", "volatile", "dangerous", "hazardous",
        "risky", "perilous", "precarious", "vulnerable", "fragile", "weak", "failing", "struggling", "suffering",
        "hardship", "adversity", "misfortune", "calamity", "catastrophe", "ruin", "destruction", "devastation",
        "breakdown", "failure", "defeat", "setback", "obstacle", "barrier", "hindrance", "impediment", "difficulty"
    ]

    private let energyWords: Set<String> = [
        "fast", "quick", "rapid", "speed", "rush", "burst", "explosive", "dynamic", "intense", "powerful",
        "strong", "force", "drive", "push", "action", "move", "active", "energetic", "vibrant", "lively",
        "exciting", "thrilling", "surge", "rally", "spike", "spiking", "accelerate", "accelerating", "momentum",
        "charge", "charged", "ignite", "ignites", "ignited", "frenzy", "boom", "booming", "race", "racing",
        "storm", "storming", "rocket", "rocketing", "skyrocket", "soar", "soaring", "leap", "leaping", "jump",
        "jumping", "sprint", "sprinting", "breakneck", "feverish", "bustling", "bustle", "swift", "speedy",
        "hasty", "hurried", "urgent", "immediate", "instant", "sudden", "abrupt", "sharp", "fierce", "aggressive",
        "vigorous", "robust", "mighty", "potent", "forceful", "vigorous", "strenuous", "arduous", "intensive",
        "hectic", "frantic", "frenetic", "wild", "furious", "fierce", "savage", "ferocious", "intense", "extreme",
        "overwhelming", "overpowering", "dominating", "commanding", "authoritative", "decisive", "bold", "daring",
        "audacious", "courageous", "brave", "fearless", "valiant", "heroic", "gallant", "spirited", "animated",
        "enthusiastic", "passionate", "zealous", "ardent", "fervent", "fiery", "burning", "blazing", "scorching",
        "sizzling", "electric", "electrifying", "sparkling", "dazzling", "brilliant", "radiant", "glowing", "shining"
    ]

    private let calmWords: Set<String> = [
        "slow", "gentle", "soft", "quiet", "calm", "peaceful", "serene", "tranquil", "still", "steady", "stable",
        "balanced", "harmonious", "soothing", "relaxing", "comfortable", "easy", "smooth", "gradual", "patient",
        "mindful", "rest", "restful", "ease", "easeful", "light", "breeze", "breezy", "mellow", "lull",
        "hush", "gentleness", "unwind", "quietude", "placid", "composed", "collected", "leisurely", "unhurried",
        "cool", "cooling", "temperate", "moderate", "equilibrium", "peace", "tranquility", "serenity", "stillness",
        "silence", "hush", "quietness", "calmness", "composure", "poise", "dignity", "grace", "elegance", "refinement",
        "delicate", "subtle", "tender", "mild", "modest", "humble", "unassuming", "unpretentious", "simple", "plain",
        "unadorned", "minimal", "sparse", "bare", "stark", "austere", "spartan", "frugal", "restrained", "reserved",
        "controlled", "disciplined", "measured", "careful", "cautious", "prudent", "wise", "thoughtful", "contemplative",
        "meditative", "reflective", "introspective", "pensive", "dreamy", "melancholic", "nostalgic", "wistful", "yearning",
        "longing", "yearning", "craving", "desire", "aspiration", "hope", "optimism", "faith", "trust", "confidence",
        "assurance", "certainty", "security", "safety", "protection", "shelter", "refuge", "sanctuary", "haven", "retreat"
    ]

    // Common English stop words to filter from analysis
    private let stopWords: Set<String> = [
        "the","a","an","and","or","but","if","then","else","when","while","at","by","for","from","in",
        "into","of","on","onto","to","up","with","as","is","am","are","was","were","be","been","being",
        "it","its","itself","this","that","these","those","i","you","he","she","they","we","me","him",
        "her","them","my","your","his","their","our","ours","yours","hers","theirs","not","no","do","does",
        "did","doing","done","have","has","had","having","will","would","can","could","should","shall",
        "may","might","must","about","over","under","again","once","here","there","why","how","all","any",
        "both","each","few","more","most","other","some","such","only","own","same","so","than","too",
        "very"
    ]

    private let negations: Set<String> = ["not", "no", "never", "none", "nobody", "nothing", "neither", "nowhere", "hardly", "barely", "scarcely", "without", "lacking", "lack", "lacks", "cannot", "cant", "wont", "dont", "doesnt", "didnt", "isnt", "arent", "wasnt", "werent", "shouldnt", "wouldnt", "couldnt", "mustnt"]

    private let contrastWords: Set<String> = ["but", "however", "yet"]

    /// Scores articles on the same 0...1 scale as the original implementation.
    /// Semantic scores are optional averaged cosine similarities from the device adapter.
    func analyze(from articles: [NewsArticle], semanticScores: [DailyVibe: Double]? = nil) -> VibeAnalysis {
        guard !articles.isEmpty else {
            return VibeAnalysis(vibe: .contemplative, confidence: 0.0, reasoning: "No articles provided for analysis.",
                                keywords: [], sentiment: .neutral, backgroundColorIntensity: 0.0)
        }
        let fields = articles.map(TextFields.init)
        let weightedWords = extractWeightedWords(from: fields)
        let sentiment = calculateSentiment(from: sentimentSegments(from: fields))
        let useSemantic = semanticScores?.values.contains(where: { $0.isFinite }) == true

        // Preserve the declaration order on equal scores rather than relying on Dictionary order.
        var topVibe = DailyVibe.contemplative
        var confidence = 0.0
        for vibe in DailyVibe.allCases {
            let keywordScore = calculateVibeScore(for: vibe, in: weightedWords)
            let rawSemantic = semanticScores?[vibe] ?? 0.0
            let normalized = rawSemantic.isFinite ? max(0.0, min(1.0, (rawSemantic - 0.05) * 4.0)) : 0.0
            let score = useSemantic ? keywordScore * 0.3 + normalized * 0.7 : keywordScore
            if score > confidence {
                topVibe = vibe
                confidence = score
            }
        }

        let reasoning = generateReasoning(for: topVibe, from: weightedWords, sentiment: sentiment)
        let keywords = extractKeywords(for: topVibe, from: weightedWords)
        return VibeAnalysis(vibe: topVibe, confidence: min(1.0, confidence), reasoning: reasoning,
                            keywords: keywords, sentiment: sentiment,
                            backgroundColorIntensity: calculateBackgroundColorIntensity(confidence: confidence, sentiment: sentiment))
    }

    /// Retain the device model's selected mood and confidence, but derive sentiment from
    /// the news text instead of treating confidence as positivity.
    func analysisForModel(vibe: DailyVibe, confidence: Double, reasoning: String, keywords: [String],
                          articles: [NewsArticle]) -> VibeAnalysis? {
        guard !articles.isEmpty, confidence.isFinite, (0...1).contains(confidence) else { return nil }
        let trimmedReasoning = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedReasoning.isEmpty else { return nil }
        var seen = Set<String>()
        let themes = keywords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        let sentiment = calculateSentiment(from: sentimentSegments(from: articles.map(TextFields.init)))
        return VibeAnalysis(vibe: vibe, confidence: confidence, reasoning: trimmedReasoning,
                            keywords: Array(themes.prefix(5)), sentiment: sentiment,
                            backgroundColorIntensity: calculateBackgroundColorIntensity(confidence: confidence, sentiment: sentiment))
    }

    private static let markupRegex = try? NSRegularExpression(
        pattern: #"(?s)<!--.*?-->|</?[A-Za-z][A-Za-z0-9:_-]*(?=[\s/>])(?:[^<>"']|"[^"]*"|'[^']*')*>"#
    )
    private static let entityRegex = try? NSRegularExpression(pattern: #"&(?:[A-Za-z]+|#[0-9]+|#[xX][0-9a-fA-F]+);"#)
    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ensp": " ", "emsp": " ", "ndash": "–", "mdash": "—", "rsquo": "’", "lsquo": "‘",
        "rdquo": "”", "ldquo": "“", "hellip": "…"
    ]

    /// RSS CDATA often contains HTML fragments. Keep the visible text without treating
    /// tag names, hrefs, attributes and common encoded entities as news words.
    /// This is text normalization for scoring, not an HTML renderer.
    static func plainText(_ raw: String) -> String {
        let noTags: String
        if raw.contains("<"), let regex = markupRegex {
            noTags = regex.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..<raw.endIndex, in: raw), withTemplate: " ")
        } else {
            noTags = raw
        }
        guard noTags.contains("&"), let regex = entityRegex else { return noTags }
        let original = noTags as NSString
        let result = NSMutableString(string: noTags)
        let matches = regex.matches(in: noTags, range: NSRange(location: 0, length: original.length))
        for match in matches.reversed() {
            let entity = original.substring(with: match.range).dropFirst().dropLast()
            var replacement = namedEntities[String(entity).lowercased()]
            if entity.hasPrefix("#") {
                let number = entity.dropFirst()
                let value = number.hasPrefix("x") || number.hasPrefix("X")
                    ? UInt32(number.dropFirst(), radix: 16) : UInt32(number, radix: 10)
                if let value, let scalar = UnicodeScalar(value), value != 0 {
                    replacement = String(scalar)
                }
            }
            if let replacement { result.replaceCharacters(in: match.range, with: replacement) }
        }
        return result as String
    }

    private struct TextFields {
        let title: String
        let description: String
        let content: String

        init(_ article: NewsArticle) {
            title = VibeTextAnalyzer.plainText(article.title)
            description = VibeTextAnalyzer.plainText(article.description ?? "")
            content = VibeTextAnalyzer.plainText(article.content ?? "")
        }
    }

    private func extractWeightedWords(from articles: [TextFields], titleWeight: Int = 3, descriptionWeight: Int = 1, contentWeight: Int = 1) -> [String] {
        guard !articles.isEmpty else { return [] }
        var words: [String] = []
        for article in articles {
            let titleWords = extractWords(from: article.title)
            let descriptionWords = extractWords(from: article.description)
            let contentWords = extractWords(from: article.content)

            if titleWeight > 1 {
                for _ in 0..<titleWeight { words.append(contentsOf: titleWords) }
            } else {
                words.append(contentsOf: titleWords)
            }
            if descriptionWeight > 1 {
                for _ in 0..<descriptionWeight { words.append(contentsOf: descriptionWords) }
            } else {
                words.append(contentsOf: descriptionWords)
            }
            if contentWeight > 1 {
                for _ in 0..<contentWeight { words.append(contentsOf: contentWords) }
            } else {
                words.append(contentsOf: contentWords)
            }
        }
        return words
    }

    private func extractWords(from text: String) -> [String] {
        let cleanedText = text.lowercased()
            .replacingOccurrences(of: "[^a-zA-Z\\s]", with: " ", options: .regularExpression)

        return cleanedText
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && ($0.count > 2 || $0 == "ai") }
            .filter { !stopWords.contains($0) }
    }

    private func sentimentSegments(from articles: [TextFields]) -> [[String]] {
        let boundaries = CharacterSet(charactersIn: ".!?;:,—–…\n\r")
        return articles.flatMap { article in
            [article.title, article.description, article.content].flatMap { field in
                field.components(separatedBy: boundaries).map { segment in
                    // Keep apostrophe contractions as negation markers; normal keyword tokenization
                    // still splits punctuation as before.
                    let normalized = segment.lowercased()
                        .replacingOccurrences(of: #"\b([a-z]+)n['’]t\b"#, with: "$1nt", options: .regularExpression)
                        .replacingOccurrences(of: #"\bnot\s+(?:only|just)\b"#, with: " ", options: .regularExpression)
                        .replacingOccurrences(of: #"[^a-zA-Z\s]"#, with: " ", options: .regularExpression)
                    return normalized.components(separatedBy: .whitespacesAndNewlines)
                        .filter { !$0.isEmpty && (negations.contains($0) || contrastWords.contains($0) || (($0.count > 2 || $0 == "ai") && !stopWords.contains($0))) }
                }
            }
        }
    }

    private func calculateSentiment(from segments: [[String]]) -> SentimentScore {
        var posHits = 0
        var negHits = 0
        var energyHits = 0
        var calmHits = 0

        let windowSize = 2

        // Do not carry negation across sentence, field or article boundaries.
        for words in segments {
            var negationWindow = 0
            for word in words {
                // Contrast conjunctions separate the scope of a preceding negation.
                if contrastWords.contains(word) {
                    negationWindow = 0
                    continue
                }
                if negations.contains(word) {
                    negationWindow = windowSize
                    continue
                }

                let invert = negationWindow > 0

                if positiveWords.contains(word) {
                    if invert { negHits += 1 } else { posHits += 1 }
                } else if negativeWords.contains(word) {
                    if invert { posHits += 1 } else { negHits += 1 }
                }

                // Energy/calm are not strongly affected by negation in headlines; treat normally
                if energyWords.contains(word) { energyHits += 1 }
                if calmWords.contains(word) { calmHits += 1 }

                // Decay negation window
                if negationWindow > 0 { negationWindow -= 1 }
            }
        }

        let sentimentTotal = max(1, posHits + negHits)
        let energyTotal = max(1, energyHits + calmHits)

        // Map difference ratio to 0..1 with 0.5 neutral
        let positivity = 0.5 + 0.5 * Double(posHits - negHits) / Double(sentimentTotal)
        let energy = 0.5 + 0.5 * Double(energyHits - calmHits) / Double(energyTotal)

        // Complexity uses the content vocabulary, excluding standalone negation markers.
        let words = segments.flatMap { $0 }.filter { !negations.contains($0) && !contrastWords.contains($0) }
        guard !words.isEmpty else {
            return SentimentScore(positivity: 0.5, energy: 0.5, complexity: 0.5)
        }
        let averageWordLength = Double(words.reduce(0) { $0 + $1.count }) / Double(words.count)
        let uniqueWords = Set(words).count
        let vocabularyDiversity = Double(uniqueWords) / Double(words.count)
        let complexity = (averageWordLength / 10.0 + vocabularyDiversity) / 2.0

        return SentimentScore(
            positivity: max(0.0, min(1.0, positivity)),
            energy: max(0.0, min(1.0, energy)),
            complexity: max(0.0, min(1.0, complexity))
        )
    }

    /// Calculates vibe score using exact word boundary matching (no substring matching)
    /// Returns a simple density score (0.0 to 1.0) based on keyword matches, treating all vibes equally
    private func calculateVibeScore(for vibe: DailyVibe, in words: [String]) -> Double {
        guard let keywordSet = keywordSets[vibe], !words.isEmpty else { return 0.0 }
        let matchCount = words.reduce(0) { $0 + (keywordSet.contains($1) ? 1 : 0) }
        // Simple density-based score - treats all vibes equally regardless of keyword count
        let density = Double(matchCount) / Double(words.count) // 0..1
        return density
    }

    private func generateReasoning(for vibe: DailyVibe, from weightedWords: [String], sentiment: SentimentScore) -> String {
        let keyThemes = identifyKeyThemes(from: weightedWords)

        let sentimentDescription: String
        switch sentiment.positivity {
        case 0.0..<0.3:
            sentimentDescription = "challenging news"
        case 0.3..<0.7:
            sentimentDescription = "mixed developments"
        default:
            sentimentDescription = "positive developments"
        }

        let energyDescription: String
        switch sentiment.energy {
        case 0.0..<0.3:
            energyDescription = "calm, steady news"
        case 0.3..<0.7:
            energyDescription = "moderate activity"
        default:
            energyDescription = "high-energy events"
        }

        let themesDescription = keyThemes.isEmpty
            ? "No tracked news themes were detected."
            : "Key themes include: \(keyThemes.joined(separator: ", "))."
        return "Today's news reflects a \(vibe.displayName.lowercased()) mood based on \(sentimentDescription) and \(energyDescription). \(themesDescription) Headlines suggest \(vibe.description.lowercased())."
    }

    /// Identifies key themes using exact word matching (no substring matching)
    /// Uses weighted words so titles have 3x influence on theme detection
    private func identifyKeyThemes(from words: [String]) -> [String] {
        // Common news themes to look for
        let themes: [String: [String]] = [
            "politics": ["government", "president", "congress", "election", "policy", "law", "senate", "parliament", "minister", "vote", "voting"],
            "health": ["health", "medical", "doctor", "hospital", "treatment", "vaccine", "disease", "virus", "wellness", "care"],
            "technology": ["technology", "digital", "app", "internet", "computer", "innovation", "software", "hardware", "ai", "robot"],
            "environment": ["climate", "environment", "green", "renewable", "pollution", "nature", "emissions", "wildlife", "forest", "ocean"],
            "economy": ["economy", "business", "market", "financial", "money", "economic", "stocks", "jobs", "trade", "inflation"],
            "social": ["community", "social", "people", "family", "education", "culture", "society", "schools", "youth", "arts"]
        ]

        var themeScores: [String: Int] = [:]
        let wordCounts = words.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }

        // Use exact word matching (Set.contains) - no substring matching
        for (theme, keywords) in themes {
            let keySet = Set(keywords.map { $0.lowercased() })
            let matches = keySet.reduce(0) { acc, key in acc + (wordCounts[key] ?? 0) }
            themeScores[theme] = matches
        }

        return themeScores
            .filter { $0.value > 0 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(3)
            .map { $0.key }
    }

    private func extractKeywords(for vibe: DailyVibe, from words: [String]) -> [String] {
        guard let keySet = keywordSets[vibe], !words.isEmpty else { return [] }
        let freq = words.reduce(into: [String: Int]()) { dict, w in
            if keySet.contains(w) { dict[w, default: 0] += 1 }
        }
        return freq
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(5)
            .map { $0.key }
    }

    private func calculateBackgroundColorIntensity(confidence: Double, sentiment: SentimentScore) -> Double {
        // Base intensity from confidence (higher confidence = stronger color)
        let confidenceContribution = confidence * 0.6

        // Sentiment contribution to intensity
        // Higher energy and more extreme positivity/negativity contribute to stronger colors
        let energyContribution = sentiment.energy * 0.3
        let emotionalIntensity = abs(sentiment.positivity - 0.5) * 2.0 // 0.5 is neutral, extreme values are stronger
        let emotionalContribution = emotionalIntensity * 0.1

        // Combine all factors
        let totalIntensity = confidenceContribution + energyContribution + emotionalContribution

        // Ensure intensity is between 0.3 (minimum visibility) and 1.0 (maximum intensity)
        return max(0.3, min(1.0, totalIntensity))
    }
}
