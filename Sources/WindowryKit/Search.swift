// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Foundation

/// A window candidate for the switcher's searchable vertical list.
public struct SearchCandidate: Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let appName: String

    public init(id: UUID, title: String, appName: String) {
        self.id = id
        self.title = title
        self.appName = appName
    }
}

/// Pure title / app-name search used by the Window Switcher's vertical mode.
/// Matches case-insensitively, by fuzzy subsequence, and by Pinyin (full syllables
/// and initials) for Chinese titles and app names.
public enum WindowSearch {
    /// Latin transliteration of `text`, both as joined lowercase syllables (`beiwanglu`)
    /// and as initials (`bwl`). Non-Chinese text simply lowercases.
    public static func pinyinForms(of text: String) -> (joined: String, initials: String) {
        if text.utf8.allSatisfy({ $0 < 128 }) { return forms(from: text.lowercased()) }
        let mutable = NSMutableString(string: text)
        CFStringTransform(mutable as CFMutableString, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable as CFMutableString, nil, kCFStringTransformStripCombiningMarks, false)
        return forms(from: (mutable as String).lowercased())
    }

    private static func forms(from latin: String) -> (joined: String, initials: String) {
        let syllables = latin.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let joined = syllables.joined()
        let initials = String(syllables.compactMap(\.first))
        return (joined, initials)
    }

    /// Returns a relevance score for `query` against a window, or nil when it does not match.
    /// Higher is better. Real title/app text ranks slightly above Pinyin transliterations.
    public static func score(query: String, title: String, appName: String) -> Int? {
        let tokens = tokens(for: query)
        guard !tokens.isEmpty else { return 0 }
        return score(tokens: tokens, fields: fields(title: title, appName: appName))
    }

    private static func tokens(for query: String) -> [String] {
        query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    private static func fields(title: String, appName: String) -> [(text: String, bonus: Int)] {
        let titlePinyin = pinyinForms(of: title)
        let appPinyin = pinyinForms(of: appName)
        var fields: [(text: String, bonus: Int)] = [
            (title.lowercased(), 0),
            (appName.lowercased(), -10),
            (titlePinyin.joined, -25),
            (titlePinyin.initials, -25),
            (appPinyin.joined, -35),
            (appPinyin.initials, -35)
        ]
        fields.removeAll { $0.text.isEmpty }

        return fields
    }

    private static func score(tokens: [String], fields: [(text: String, bonus: Int)]) -> Int? {
        var total = 0
        for token in tokens {
            var best: Int?
            for field in fields {
                guard let value = score(token: token, in: field.text) else { continue }
                let adjusted = value + field.bonus
                if adjusted > (best ?? Int.min) { best = adjusted }
            }
            guard let tokenBest = best else { return nil }
            total += tokenBest
        }
        return total
    }

    /// Ranks candidates for a query, preserving the caller's order for equal scores and
    /// for an empty query.
    public static func rank(query: String, candidates: [SearchCandidate]) -> [SearchCandidate] {
        guard !tokens(for: query).isEmpty else { return candidates }
        return Index(candidates).rank(query: query)
    }

    /// Reuse transliterations for the lifetime of one search session.
    public struct Index: Sendable {
        private let candidates: [SearchCandidate]
        private let fields: [[(text: String, bonus: Int)]]

        public init(_ candidates: [SearchCandidate]) {
            self.candidates = candidates
            fields = candidates.map { WindowSearch.fields(title: $0.title, appName: $0.appName) }
        }

        public func rank(query: String) -> [SearchCandidate] {
            let tokens = WindowSearch.tokens(for: query)
            guard !tokens.isEmpty else { return candidates }
            return candidates.indices.compactMap { index -> (item: SearchCandidate, score: Int)? in
                guard let value = WindowSearch.score(tokens: tokens, fields: fields[index]) else { return nil }
                return (candidates[index], value)
            }
            .sorted { $0.score > $1.score }
            .map(\.item)
        }
    }

    // MARK: - Single-token match

    private static func score(token: String, in field: String) -> Int? {
        guard !field.isEmpty else { return nil }
        if field == token { return 1000 }
        if field.hasPrefix(token) { return 850 }
        if let range = field.range(of: token) {
            let position = field.distance(from: field.startIndex, to: range.lowerBound)
            return 650 - min(position, 40) * 5
        }
        return subsequenceScore(token: token, in: field)
    }

    /// Fuzzy match: every character of `token` must appear in order in `field`.
    /// Scores compact matches and matches at word boundaries higher.
    private static func subsequenceScore(token: String, in field: String) -> Int? {
        let needle = Array(token)
        let haystack = Array(field)
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        var matchedPositions: [Int] = []
        var cursor = 0
        for character in needle {
            var found: Int?
            while cursor < haystack.count {
                if haystack[cursor] == character {
                    found = cursor
                    cursor += 1
                    break
                }
                cursor += 1
            }
            guard let position = found else { return nil }
            matchedPositions.append(position)
        }
        guard let first = matchedPositions.first, let last = matchedPositions.last else { return nil }
        let span = last - first + 1
        let gaps = span - needle.count
        var score = 320 - gaps * 8
        // Bonus for characters that begin a word in the haystack.
        for position in matchedPositions where position == 0 || !haystack[position - 1].isLetter {
            score += 18
        }
        return max(1, score)
    }
}
