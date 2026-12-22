// Created by a

import Foundation

enum TargetType: String, Codable, CaseIterable, Hashable, Sendable {
    case global
    case project
}

enum MountMode: String, Codable, CaseIterable, Hashable, Sendable {
    case symlink
    case copy
}

enum MountHealth: Hashable, Sendable {
    case healthy
    case copySynced
    case unmounted
    case dangling
    case conflict(reason: String)

    var isIssue: Bool {
        switch self {
        case .dangling, .conflict:
            return true
        case .healthy, .copySynced, .unmounted:
            return false
        }
    }
}

struct MountTarget: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var path: String
    var type: TargetType
    var mountMode: MountMode

    var expandedURL: URL {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case path
        case type
        case mountMode = "mount_mode"
    }
}
