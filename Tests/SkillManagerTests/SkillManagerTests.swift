// Created by a

import XCTest
@testable import SkillManager

/// 骨架阶段冒烟测试：确认测试目标能链接到 App 目标。
/// Milestone 1 的模型测试由 Grok 按 ARCHITECTURE.md 6.3 节写入 ModelsTests.swift。
final class SkillManagerTests: XCTestCase {
    func testAppTargetLinks() {
        XCTAssertNotNil(SkillManagerApp.self)
    }
}
