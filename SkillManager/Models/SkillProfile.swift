// Created by a

import Foundation

struct SkillProfile: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    var targetID: String
    var skillIDs: [String]

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case targetID = "target_id"
        case skillIDs = "skill_ids"
    }
}
