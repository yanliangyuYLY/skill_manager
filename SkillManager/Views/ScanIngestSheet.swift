// Created by a

import SwiftUI

struct ScanIngestSheet: View {
    @Bindable var state: AppState
    @State private var renameNames: [UUID: String] = [:]
    @State private var closeWhenResolved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("扫描与纳管")
                        .font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("全选", isOn: selectAllBinding)
                    .toggleStyle(.checkbox)
                    .disabled(state.discoveries.isEmpty || state.isAdopting)
            }
            .padding(16)

            Divider()

            if state.discoveries.isEmpty {
                ContentUnavailableView(
                    "没有待纳管的 Skill",
                    systemImage: "tray",
                    description: Text("扫描结果会列在这里。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(state.discoveries) {
                    TableColumn("选用") { discovery in
                        Toggle("", isOn: selectedBinding(discovery.id))
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                    }
                    .width(min: 36, ideal: 44, max: 56)

                    TableColumn("名称") { discovery in
                        Text(discovery.folderName)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                    }

                    TableColumn("发现路径") { discovery in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(discovery.discoveredPath)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let externalTarget = discovery.externalSymlinkTargetPath {
                                Text("外部软链 → \(externalTarget)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                                    .help("纳管时仅复制进中心库并改指软链，不删除原外部目录")
                            }
                        }
                    }

                    TableColumn("冲突状态") { discovery in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(conflictTitle(discovery.conflict))
                                .foregroundStyle(conflictStyle(discovery.conflict))
                            if case .contentDiffers = discovery.conflict {
                                Button {
                                    state.openConflictDiff(for: discovery.id)
                                } label: {
                                    Label("查看差异", systemImage: "doc.text.magnifyingglass")
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                                .disabled(state.isAdopting)
                            }
                        }
                    }

                    TableColumn("处理策略") { discovery in
                        strategyCell(discovery)
                    }
                    .width(min: 160, ideal: 210)
                }
                .transaction { $0.animation = nil }
                .id(state.discoveries.map(\.id))
            }

            Divider()

            HStack(spacing: 12) {
                if state.isAdopting {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在纳管并刷新...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("已选 \(state.discoveries.filter(\.isSelected).count) / \(state.discoveries.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") {
                    state.isPresentingScanSheet = false
                }
                .keyboardShortcut(.cancelAction)
                .disabled(state.isAdopting)
                Button("纳管所选") {
                    commitRenameResolutions()
                    closeWhenResolved = true
                    state.applySelectedDiscoveries()
                    closeIfResolved()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(state.discoveries.isEmpty || state.isAdopting)
            }
            .padding(16)
        }
        .frame(width: 720, height: 500)
        .sheet(isPresented: conflictDiffPresented) {
            ConflictDiffSheet(state: state)
        }
        .onAppear(perform: seedRenameNames)
        .onChange(of: state.discoveries.count) { _, _ in
            closeIfResolved()
        }
        .onChange(of: state.isScanning) { _, _ in
            closeIfResolved()
        }
    }

    private var conflictDiffPresented: Binding<Bool> {
        Binding(
            get: { state.activeConflictDiffDiscoveryID != nil },
            set: { isPresented in
                if !isPresented {
                    state.closeConflictDiff()
                }
            }
        )
    }

    private var subtitle: String {
        if state.isLiveMode {
            return "确认处理策略后纳入中心库。纳管会移动目录并写回清单。"
        }
        return "确认处理策略后纳入中心库。这一步只改内存。"
    }

    
    private func closeIfResolved() {
        guard closeWhenResolved, !state.isScanning, state.discoveries.isEmpty else { return }
        state.isPresentingScanSheet = false
    }

    private var selectAllBinding: Binding<Bool> {
        Binding(
            get: {
                !state.discoveries.isEmpty && state.discoveries.allSatisfy(\.isSelected)
            },
            set: { isOn in
                for index in state.discoveries.indices {
                    state.discoveries[index].isSelected = isOn
                }
            }
        )
    }

    private func selectedBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { state.discoveries.first { $0.id == id }?.isSelected ?? false },
            set: { isOn in
                guard let index = state.discoveries.firstIndex(where: { $0.id == id }) else { return }
                state.discoveries[index].isSelected = isOn
            }
        )
    }

    private func strategyCell(_ discovery: DiscoveredSkill) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("处理策略", selection: resolutionBinding(discovery)) {
                ForEach(ResolutionChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

            if case .renameCoexist = discovery.resolution {
                TextField("新文件夹名", text: renameBinding(discovery))
                    .textFieldStyle(.roundedBorder)
            }
        }
        .padding(.vertical, 4)
    }

    private func resolutionBinding(_ discovery: DiscoveredSkill) -> Binding<ResolutionChoice> {
        Binding(
            get: { ResolutionChoice(discovery.resolution) },
            set: { choice in
                guard let index = state.discoveries.firstIndex(where: { $0.id == discovery.id }) else { return }
                let name = renameNames[discovery.id] ?? "\(discovery.folderName)-v2"
                state.discoveries[index].resolution = choice.resolution(newName: name)
            }
        )
    }

    
    private func renameBinding(_ discovery: DiscoveredSkill) -> Binding<String> {
        Binding(
            get: { renameNames[discovery.id] ?? "\(discovery.folderName)-v2" },
            set: { renameNames[discovery.id] = $0 }
        )
    }

    private func seedRenameNames() {
        for discovery in state.discoveries where renameNames[discovery.id] == nil {
            if case .renameCoexist(let newName) = discovery.resolution {
                renameNames[discovery.id] = newName
            } else {
                renameNames[discovery.id] = "\(discovery.folderName)-v2"
            }
        }
    }

    private func commitRenameResolutions() {
        for index in state.discoveries.indices {
            guard case .renameCoexist = state.discoveries[index].resolution else { continue }
            let discovery = state.discoveries[index]
            let name = renameNames[discovery.id] ?? "\(discovery.folderName)-v2"
            state.discoveries[index].resolution = .renameCoexist(newName: name)
        }
    }

    private func conflictTitle(_ conflict: ConflictKind) -> String {
        switch conflict {
        case .none:
            return "无冲突"
        case .identicalDuplicate:
            return "内容相同"
        case .contentDiffers:
            return "内容不同"
        case .targetOccupiedByDirectory:
            return "目录占用"
        }
    }

    private func conflictStyle(_ conflict: ConflictKind) -> AnyShapeStyle {
        switch conflict {
        case .none:
            return AnyShapeStyle(.secondary)
        case .identicalDuplicate:
            return AnyShapeStyle(.orange)
        case .contentDiffers, .targetOccupiedByDirectory:
            return AnyShapeStyle(.red)
        }
    }
}

private enum ResolutionChoice: String, CaseIterable, Identifiable, Hashable {
    case adopt
    case mergeDeduplicate
    case renameCoexist
    case overwriteVault
    case skip

    var id: String { rawValue }

    var title: String {
        switch self {
        case .adopt:
            return "纳管"
        case .mergeDeduplicate:
            return "合并去重"
        case .renameCoexist:
            return "重命名共存"
        case .overwriteVault:
            return "覆盖中心库"
        case .skip:
            return "跳过"
        }
    }

    init(_ resolution: ConflictResolution) {
        switch resolution {
        case .adopt:
            self = .adopt
        case .mergeDeduplicate:
            self = .mergeDeduplicate
        case .renameCoexist:
            self = .renameCoexist
        case .overwriteVault:
            self = .overwriteVault
        case .skip:
            self = .skip
        }
    }

    func resolution(newName: String) -> ConflictResolution {
        switch self {
        case .adopt:
            return .adopt
        case .mergeDeduplicate:
            return .mergeDeduplicate
        case .renameCoexist:
            return .renameCoexist(newName: newName)
        case .overwriteVault:
            return .overwriteVault
        case .skip:
            return .skip
        }
    }
}

#Preview("正常") {
    ScanIngestSheet(state: scanPreview(discoveries: [MockData.sampleDiscoveries[0]]))
}

#Preview("空") {
    ScanIngestSheet(state: AppState.empty())
}

#Preview("冲突") {
    ScanIngestSheet(state: scanPreview(discoveries: [MockData.sampleDiscoveries[2]]))
}

@MainActor
private func scanPreview(discoveries: [DiscoveredSkill]) -> AppState {
    let state = AppState.mock()
    state.discoveries = discoveries
    return state
}
