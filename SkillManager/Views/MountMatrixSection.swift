// Created by a

import SwiftUI

struct MountMatrixSection: View {
    @Bindable var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("挂载")
                .font(.headline)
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
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(target.name)
                    .lineLimit(1)
                Text(target.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                healthLabel(state.selectedSkill?.mountHealthByTargetID[target.id])
            }
            Spacer(minLength: 8)
            Toggle("", isOn: mountBinding(for: target))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel("挂载到 \(target.name)")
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
        case .healthy:
            Label("已挂载", systemImage: "link")
                .foregroundStyle(.green)
                .font(.caption)
        case .copySynced:
            Label("副本已同步", systemImage: "link")
                .foregroundStyle(.green)
                .font(.caption)
        case .dangling:
            Label("悬空链接", systemImage: "link.badge.plus")
                .foregroundStyle(.red)
                .font(.caption)
        case .conflict(let reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.caption)
                .lineLimit(2)
                .help(reason)
        case .unmounted, .none:
            Label("未挂载", systemImage: "circle")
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
