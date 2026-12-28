// Created by a

import SwiftUI

struct SkillListRow: View {
    let skill: SkillItem
    var onRevealInFinder: () -> Void
    var onEditSummary: () -> Void
    var onRefreshStatus: () -> Void
    var onMoveLinksToTrash: () -> Void
    var onDeleteSkill: (() -> Void)? = nil

    var body: some View {
        SkillListRowContent(skill: skill)
            .equatable()
            .contentShape(Rectangle())
            .contextMenu {
                Button("在 Finder 中显示", action: onRevealInFinder)
                Button("编辑简介", action: onEditSummary)
                Button("刷新状态", action: onRefreshStatus)
                Button("卸载所有目标副本", action: onMoveLinksToTrash)
                if let onDeleteSkill {
                    Divider()
                    Button("移入废纸篓（删除 Skill）…", role: .destructive, action: onDeleteSkill)
                }
            }
            .accessibilityElement(children: .combine)
    }
}

private struct SkillListRowContent: View, Equatable {
    let skill: SkillItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                statusSymbol
                Text(skill.folderName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if skill.mountedTargets.count > 0 {
                    Text("\(skill.mountedTargets.count) 处")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if skill.isUsingNativeFallback {
                    Text("原生")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(.separator)
                        )
                }
                Text(skill.effectiveSummary.isEmpty ? "没有简介" : skill.effectiveSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
                Spacer(minLength: 4)
                if skill.isSummaryStale {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.yellow)
                        .help("原 SKILL.md 已更新，简介可能已过时")
                }
            }

            HStack(spacing: 8) {
                ForEach(Array(skill.tags.prefix(2)), id: \.self) { tag in
                    Text(tag)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                }
                Spacer(minLength: 8)
                Text(skill.formattedTokenEstimate)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 6)
    }

    private var statusSymbol: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: 6))
            .foregroundStyle(skill.assetStatus == .active ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary.opacity(0.4)))
            .frame(width: 12, alignment: .center)
            .accessibilityLabel(skill.assetStatus == .active ? "已挂载" : "仅存底")
    }
}

struct DiscoveredSkillRow: View {
    let discovery: DiscoveredSkill

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.orange)
                Text(discovery.folderName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                conflictSymbol
            }

            Text(discovery.nativeDescription.isEmpty ? "没有简介" : discovery.nativeDescription)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(discovery.discoveredPath)
                .font(.caption.monospaced())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var conflictSymbol: some View {
        switch discovery.conflict {
        case .none:
            EmptyView()
        case .identicalDuplicate:
            Image(systemName: "equal.circle")
                .foregroundStyle(.secondary)
                .help("中心库已有内容相同的 Skill")
        case .contentDiffers:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .help("内容与中心库不同，需选择同步方向后处理")
        }
    }
}

#Preview("正常") {
    SkillListRow(
        skill: MockData.sampleSkills[0],
        onRevealInFinder: {},
        onEditSummary: {},
        onRefreshStatus: {},
        onMoveLinksToTrash: {}
    )
    .padding()
    .frame(width: 360)
}

#Preview("空") {
    let state = AppState.empty()
    List(state.filteredSkills) { skill in
        SkillListRow(
            skill: skill,
            onRevealInFinder: {},
            onEditSummary: {},
            onRefreshStatus: {},
            onMoveLinksToTrash: {}
        )
    }
    .listStyle(.inset)
    .frame(width: 360, height: 420)
}

#Preview("过期") {
    SkillListRow(
        skill: MockData.sampleSkills[1],
        onRevealInFinder: {},
        onEditSummary: {},
        onRefreshStatus: {},
        onMoveLinksToTrash: {}
    )
    .padding()
    .frame(width: 360)
}

#Preview("冲突") {
    SkillListRow(
        skill: MockData.sampleSkills[3],
        onRevealInFinder: {},
        onEditSummary: {},
        onRefreshStatus: {},
        onMoveLinksToTrash: {}
    )
    .padding()
    .frame(width: 360)
}

#Preview("仅存底") {
    SkillListRow(
        skill: MockData.sampleSkills[2],
        onRevealInFinder: {},
        onEditSummary: {},
        onRefreshStatus: {},
        onMoveLinksToTrash: {}
    )
    .padding()
    .frame(width: 360)
}

#Preview("待纳管") {
    DiscoveredSkillRow(discovery: MockData.sampleDiscoveries[0])
        .padding()
        .frame(width: 360)
}

#Preview("待纳管冲突") {
    DiscoveredSkillRow(discovery: MockData.sampleDiscoveries[2])
        .padding()
        .frame(width: 360)
}
