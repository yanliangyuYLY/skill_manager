// Created by a

import SwiftUI

struct TrashManagerSheet: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDeleteID: String?
    @State private var isConfirmingEmpty = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            itemList
            Divider()
            footer
        }
        .frame(width: 580, height: 440)
        .onAppear {
            if state.isLiveMode {
                state.refreshTrashItems()
            }
        }
        .confirmationDialog(
            "删除这项？",
            isPresented: deletePresented,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let id = pendingDeleteID {
                    state.deleteTrashItem(id: id)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("永久删除后无法从废纸篓还原。")
        }
        .confirmationDialog(
            "清空废纸篓？",
            isPresented: $isConfirmingEmpty,
            titleVisibility: .visible
        ) {
            Button("清空", role: .destructive) {
                state.emptyTrash()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将永久删除废纸篓中的 \(state.trashItems.count) 项。中心库里的 Skill 不会受影响。")
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("废纸篓")
                    .font(.headline)
                Text("\(state.trashItems.count) 项 · \(state.formattedTrashTotalSize)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("在 Finder 显示") {
                state.openTrashInFinder()
            }
            .controlSize(.small)
            Button("刷新") {
                state.refreshTrashItems()
            }
            .controlSize(.small)
            .disabled(state.isLoadingTrash)
        }
        .padding(16)
    }

    @ViewBuilder
    private var itemList: some View {
        if state.isLoadingTrash && state.trashItems.isEmpty {
            ProgressView("正在读取废纸篓")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.trashItems.isEmpty {
            ContentUnavailableView {
                Label("废纸篓是空的", systemImage: "trash")
            } description: {
                Text("纳管覆盖和合并去重时移走的目录会出现在这里。")
            }
        } else {
            List(state.trashItems) { item in
                trashRow(item)
            }
            .listStyle(.inset)
        }
    }

    private func trashRow(_ item: TrashItem) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.originalName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if item.isRestorableSkill {
                        Text("Skill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }
                Text("\(item.trashedAt.formatted(date: .abbreviated, time: .shortened)) · \(item.formattedByteSize)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if item.isRestorableSkill {
                Button("还原到中心库") {
                    state.restoreTrashItem(id: item.id)
                }
                .controlSize(.small)
            }
            Button("删除", role: .destructive) {
                pendingDeleteID = item.id
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("清空废纸篓", role: .destructive) {
                isConfirmingEmpty = true
            }
            .disabled(state.trashItems.isEmpty || state.isLoadingTrash)
            Spacer()
            Button("完成") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    private var deletePresented: Binding<Bool> {
        Binding(
            get: { pendingDeleteID != nil },
            set: { isPresented in
                if !isPresented {
                    pendingDeleteID = nil
                }
            }
        )
    }
}

#Preview("有项目") {
    TrashManagerSheet(state: trashItemsPreview())
}

#Preview("空废纸篓") {
    TrashManagerSheet(state: AppState.empty())
}

#Preview("加载中") {
    TrashManagerSheet(state: trashLoadingPreview())
}

@MainActor
private func trashItemsPreview() -> AppState {
    let state = AppState.mock()
    state.trashItems = [
        TrashItem(
            id: "20200102-030405-pdf-reader",
            originalName: "pdf-reader",
            url: URL(fileURLWithPath: "/tmp/.trash/20200102-030405-pdf-reader", isDirectory: true),
            trashedAt: trashPreviewDate(year: 2020, month: 1, day: 2, hour: 3, minute: 4, second: 5),
            byteSize: 4096,
            isDirectory: true,
            isRestorableSkill: true
        ),
        TrashItem(
            id: "20210101-000000-notes.txt",
            originalName: "notes.txt",
            url: URL(fileURLWithPath: "/tmp/.trash/20210101-000000-notes.txt", isDirectory: false),
            trashedAt: trashPreviewDate(year: 2021, month: 1, day: 1, hour: 0, minute: 0, second: 0),
            byteSize: 128,
            isDirectory: false,
            isRestorableSkill: false
        ),
    ]
    return state
}

@MainActor
private func trashLoadingPreview() -> AppState {
    let state = AppState.mock()
    state.isLoadingTrash = true
    return state
}

private func trashPreviewDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) -> Date {
    var components = DateComponents()
    components.calendar = Calendar(identifier: .gregorian)
    components.timeZone = TimeZone(secondsFromGMT: 0)
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    components.second = second
    return components.date ?? Date(timeIntervalSince1970: 0)
}
