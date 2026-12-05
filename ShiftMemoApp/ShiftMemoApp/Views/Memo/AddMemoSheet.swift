import SwiftUI
import SwiftData

/// 极速录入 / 编辑电影与游戏灵感弹窗
struct AddMemoSheet: View {
    var editingItem: MediaMemoItem? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var title: String = ""
    @State private var kind: MediaKind = .movie
    @State private var status: MemoStatus = .wishlist
    @State private var platform: String = ""
    @State private var reasonNote: String = ""
    @State private var tagsText: String = ""
    @State private var isPinned: Bool = false

    @FocusState private var isTitleFocused: Bool

    private var suggestedPlatforms: [String] {
        switch kind {
        case .movie:
            return ["影院", "Apple TV", "Netflix", "B站", "投影仪"]
        case .game:
            return ["PS5", "Switch", "Steam", "Steam Deck", "手机"]
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("我想看 / 想玩") {
                    Picker("类型", selection: $kind) {
                        ForEach(MediaKind.allCases) { mediaKind in
                            Label(mediaKind.rawValue, systemImage: mediaKind.systemImage)
                                .tag(mediaKind)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField(kind == .movie ? "电影或剧集名称（如：奥本海默）" : "游戏名称（如：塞尔达传说）", text: $title)
                        .focused($isTitleFocused)
                        .submitLabel(.next)

                    if editingItem != nil {
                        Picker("状态", selection: $status) {
                            ForEach(MemoStatus.allCases) { itemStatus in
                                Text(itemStatus.rawValue).tag(itemStatus)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Section("心动原因（防遗忘备注）") {
                    TextField("例如：朋友推荐 / 预告片配乐出色 / 周末解压", text: $reasonNote, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section("平台 / 渠道") {
                    TextField("输入或点选常用平台", text: $platform)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(suggestedPlatforms, id: \.self) { option in
                                let selected = platform == option
                                Button(option) {
                                    platform = option
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                                        .fill(selected ? AppTheme.accentFill : AppTheme.raised)
                                )
                                .foregroundStyle(selected ? AppTheme.onAccent : AppTheme.textPrimary)
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("标签与置顶") {
                    TextField("标签（空格或逗号分隔，如：科幻 必看）", text: $tagsText)
                    Toggle("置顶提醒", isOn: $isPinned)
                }
            }
            .navigationTitle(editingItem == nil ? "记一条备忘" : "编辑影游备忘")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveItem()
                    }
                    .fontWeight(.semibold)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let editingItem {
                    title = editingItem.title
                    kind = editingItem.kind
                    status = editingItem.status
                    platform = editingItem.platform
                    reasonNote = editingItem.reasonNote
                    tagsText = editingItem.tags.joined(separator: " ")
                    isPinned = editingItem.isPinned
                } else {
                    isTitleFocused = true
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func saveItem() {
        let parsedTags = tagsText
            .components(separatedBy: CharacterSet(charactersIn: ",， "))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPlatform = platform.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReason = reasonNote.trimmingCharacters(in: .whitespacesAndNewlines)

        if let editingItem {
            editingItem.title = trimmedTitle
            editingItem.kind = kind
            editingItem.status = status
            editingItem.completedAt = status == .completed ? (editingItem.completedAt ?? .now) : nil
            editingItem.platform = trimmedPlatform
            editingItem.reasonNote = trimmedReason
            editingItem.tags = parsedTags
            editingItem.isPinned = isPinned
        } else {
            let item = MediaMemoItem(
                title: trimmedTitle,
                kind: kind,
                status: .wishlist,
                platform: trimmedPlatform,
                reasonNote: trimmedReason,
                tags: parsedTags,
                isPinned: isPinned
            )
            modelContext.insert(item)
        }
        dismiss()
    }
}
