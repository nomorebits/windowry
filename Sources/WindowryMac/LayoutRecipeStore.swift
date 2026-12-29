// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 nomorebits
//
// Windowry is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later version.
// See LICENSE for the full license text.

import Foundation
import OSLog
import WindowryKit

enum LayoutRecipeStoreError: LocalizedError {
    case invalidName
    case duplicateName(String)
    case notFound(String)
    case emptyLayout
    case ioFailure(String)

    var errorDescription: String? {
        switch self {
        case .invalidName:
            return "A layout name must be 1–\(LayoutRecipeName.maximumLength) characters and cannot contain “/”, “:” or control characters."
        case let .duplicateName(name):
            return "A layout named “\(name)” already exists. Use --replace or choose another name."
        case let .notFound(name):
            return "No layout named “\(name)” was found."
        case .emptyLayout:
            return "There are no visible windows to save in a layout."
        case let .ioFailure(message):
            return "Could not access the layouts folder: \(message)"
        }
    }
}

/// Plain-file recipe storage under ~/Library/Application Support/Windowry/Layouts.
/// One pretty-printed, versioned JSON file per recipe; users can back up, inspect or share them.
final class LayoutRecipeStore {
    struct LoadOutcome {
        var recipes: [LayoutRecipe]
        var warnings: [String]
        var files: [UUID: URL] = [:]
    }

    let directory: URL
    private let log = Logger(subsystem: "io.github.nomorebits.windowry", category: "recipes")

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.directory = base.appendingPathComponent("Windowry", isDirectory: true)
                .appendingPathComponent("Layouts", isDirectory: true)
        }
    }

    func ensureDirectory() throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            throw LayoutRecipeStoreError.ioFailure(error.localizedDescription)
        }
    }

    func load() -> LoadOutcome {
        try? ensureDirectory()
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension.lowercased() == "json" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            return LoadOutcome(recipes: [], warnings: ["Could not read layouts folder: \(error.localizedDescription)"])
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var recipes: [LayoutRecipe] = []
        var warnings: [String] = []
        var files: [UUID: URL] = [:]
        for url in urls {
            do {
                let data = try Data(contentsOf: url)
                let recipe = try decoder.decode(LayoutRecipe.self, from: data)
                guard recipe.schemaVersion >= 1, recipe.schemaVersion <= LayoutRecipe.currentSchemaVersion else {
                    warnings.append("\(url.lastPathComponent): unsupported layout schema version \(recipe.schemaVersion)")
                    continue
                }
                guard let normalizedName = LayoutRecipeName.normalized(recipe.name) else {
                    warnings.append("\(url.lastPathComponent): invalid layout name")
                    continue
                }
                guard files[recipe.id] == nil else {
                    warnings.append("\(url.lastPathComponent): duplicate layout ID")
                    continue
                }
                guard Set(recipe.placements.map(\.id)).count == recipe.placements.count else {
                    warnings.append("\(url.lastPathComponent): duplicate placement ID")
                    continue
                }
                guard !recipes.contains(where: { LayoutRecipeName.matches($0.name, normalizedName) }) else {
                    warnings.append("\(url.lastPathComponent): duplicate layout name “\(normalizedName)”")
                    continue
                }
                files[recipe.id] = url
                var cleaned = recipe
                cleaned.name = normalizedName
                recipes.append(cleaned)
            } catch {
                warnings.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        recipes.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return LoadOutcome(recipes: recipes, warnings: warnings, files: files)
    }

    func recipe(named rawName: String) throws -> LayoutRecipe {
        guard let name = LayoutRecipeName.normalized(rawName) else { throw LayoutRecipeStoreError.invalidName }
        let outcome = load()
        guard let match = outcome.recipes.first(where: { LayoutRecipeName.matches($0.name, name) }) else {
            throw LayoutRecipeStoreError.notFound(name)
        }
        return match
    }

    @discardableResult
    func save(name rawName: String, placements: [Placement], replace: Bool, launchMissingApps: Bool = false,
              now: Date = Date()) throws -> LayoutRecipe
    {
        guard let name = LayoutRecipeName.normalized(rawName) else { throw LayoutRecipeStoreError.invalidName }
        guard !placements.isEmpty else { throw LayoutRecipeStoreError.emptyLayout }
        try ensureDirectory()
        let outcome = load()
        let existing = outcome.recipes.first { LayoutRecipeName.matches($0.name, name) }
        if existing != nil, !replace {
            throw LayoutRecipeStoreError.duplicateName(existing?.name ?? name)
        }
        let recipe = if let existing {
            LayoutRecipe(id: existing.id, name: existing.name, createdAt: existing.createdAt, updatedAt: now,
                         launchMissingApps: launchMissingApps, placements: placements)
        } else {
            LayoutRecipe(name: name, createdAt: now, updatedAt: now, launchMissingApps: launchMissingApps, placements: placements)
        }
        if let file = outcome.files[recipe.id] {
            try write(recipe, to: file)
        } else {
            let base = LayoutRecipeName.slug(for: recipe.name)
            var target = directory.appendingPathComponent("\(base).json")
            if FileManager.default.fileExists(atPath: target.path) {
                target = directory.appendingPathComponent("\(base)-\(recipe.id.uuidString.lowercased()).json")
            }
            try write(recipe, to: target, create: true)
        }
        log.notice("Saved layout recipe “\(recipe.name, privacy: .private)” with \(placements.count) placements")
        return recipe
    }

    @discardableResult
    func rename(id: UUID, to rawName: String, now: Date = Date()) throws -> LayoutRecipe {
        guard let name = LayoutRecipeName.normalized(rawName) else { throw LayoutRecipeStoreError.invalidName }
        let outcome = load()
        guard let existing = outcome.recipes.first(where: { $0.id == id }), let url = outcome.files[id] else {
            throw LayoutRecipeStoreError.notFound(id.uuidString)
        }
        if let clash = outcome.recipes.first(where: { $0.id != id && LayoutRecipeName.matches($0.name, name) }) {
            throw LayoutRecipeStoreError.duplicateName(clash.name)
        }
        var updated = existing
        updated.name = name
        updated.updatedAt = now
        try write(updated, to: url)
        log.notice("Renamed layout recipe to “\(updated.name, privacy: .private)”")
        return updated
    }

    func delete(id: UUID) throws {
        let outcome = load()
        guard let existing = outcome.recipes.first(where: { $0.id == id }), let url = outcome.files[id] else {
            throw LayoutRecipeStoreError.notFound(id.uuidString)
        }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw LayoutRecipeStoreError.ioFailure(error.localizedDescription)
        }
        log.notice("Deleted layout recipe “\(existing.name, privacy: .private)”")
    }

    // MARK: - Files

    private func write(_ recipe: LayoutRecipe, to url: URL, create: Bool = false) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(recipe)
            try data.write(to: url, options: create ? .withoutOverwriting : .atomic)
        } catch {
            throw LayoutRecipeStoreError.ioFailure(error.localizedDescription)
        }
    }
}
