// Created by a

import SwiftUI

struct MountMatrixSection: View {
    @Bindable var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("挂载")
                    .font(.headline)
                Spacer(minLength: 8)
                if state.legacySymlinkConflictCount > 0 {
                    Button {
                        state.convertAllLegacySymlinksToRealDirectories()
                    } label: {
                        if state.isConvertingLegacySymlinks {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("正在转换…")
                            }
                        } else {
                            Text("一键转换全部遗留软链（\(state.legacySymlinkConflictCount)）")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(state.isConvertingLegacySymlinks)
                    .help("将所有目标中的历史遗留软链移入废纸篓，并用中心库真实目录替换")
                }
            }

            targetGroup(title: "全局工具", emptyText: "没有全局工具", targets: state.globalTargets)
            targetGroup(title: "本地项目", emptyText: "没有本地项目", targets: state.projectTargets)
        }
        .padding(.horizontal, 20)
    }

    private func targetGroup(title: String, emptyText: String, targets: [MountTarget]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                if targets.isEmpty {
                    Text(emptyText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                        if index > 0 {
                            Divider()
                                .padding(.leading, 12)
                        }
                        mountRow(target)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.separator)
            )
        }
    }

    private func mountRow(_ target: MountTarget) -> some View {
        let health = state.selectedSkill?.mountHealthByTargetID[target.id]
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(target.name)
                    .lineLimit(1)
                Text(target.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                healthLabel(health)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let skillID = state.selectedSkill?.id {
                rowActionButton(health: health, skillID: skillID, targetID: target.id)
                    .fixedSize()
            }

            Toggle("", isOn: mountBinding(for: target))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel("部署到 \(target.name)")
        }
    }

    @ViewBuilder
    private func rowActionButton(health: MountHealth?, skillID: String, targetID: String) -> some View {
        if health == .drifted {
            Button("对比差异") {
                state.openMountedDriftDiff(skillID: skillID, targetID: targetID)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        } else if case .conflict(let reason) = health {
            let isLegacySymlink = reason.contains("软链")
            Button(isLegacySymlink ? "转为真实目录" : "用中心库覆盖") {
                state.pushVaultToTarget(skillID: skillID, targetID: targetID)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(state.isConvertingLegacySymlinks)
            .help("将原占用条目安全移入废纸篓，并用中心库真实目录替换")
        }
    }

    private func mountBinding(for target: MountTarget) -> Binding<Bool> {
        Binding(
            get: {
                state.selectedSkill?.mountedTargets.contains(target.id) ?? false
            },
            set: { isOn in
                guard let skillID = state.selectedSkill?.id else { return }
                let current = state.selectedSkill?.mountedTargets.contains(target.id) ?? false
                guard isOn != current else { return }
                state.toggleMount(skillID: skillID, targetID: target.id)
            }
        )
    }

    @ViewBuilder
    private func healthLabel(_ health: MountHealth?) -> some View {
        switch health {
        case .synced:
            Label("已同步", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        case .drifted:
            Label("已漂移（与中心库不同）", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
        case .conflict(let reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.caption)
                .lineLimit(2)
                .help(reason)
        case .unmounted, .none:
            Label("未部署", systemImage: "circle")
                .foregroundStyle(.secondary)
                .font(.caption)
        }
    }
}

#Preview("正常") {
    MountMatrixSection(state: matrixPreview(skillID: "pdf-form-filler"))
        .frame(width: 520, height: 720)
}

#Preview("空") {
    MountMatrixSection(state: AppState.empty())
        .frame(width: 520, height: 420)
}

#Preview("过期") {
    MountMatrixSection(state: matrixPreview(skillID: "swiftui-hig-auditor"))
        .frame(width: 520, height: 720)
}

#Preview("冲突") {
    MountMatrixSection(state: matrixPreview(skillID: "figma-token-sync"))
        .frame(width: 520, height: 720)
}

@MainActor
private func matrixPreview(skillID: String) -> AppState {
    let state = AppState.mock()
    state.selectedSkillID = skillID
    return state
}
