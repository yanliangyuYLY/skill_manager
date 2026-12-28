// Created by a

import Foundation

enum TargetType: String, Codable, CaseIterable, Hashable, Sendable {
    case global
    case project
}

enum MountHealth: Hashable, Sendable {
    case synced
    case unmounted
    case drifted
    case conflict(reason: String)

    var isIssue: Bool {
        switch self {
        case .drifted, .conflict:
            return true
        case .synced, .unmounted:
            return false
        }
    }
}

struct MountTarget: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var path: String
    var type: TargetType

    var expandedURL: URL {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case path
        case type
    }
}
