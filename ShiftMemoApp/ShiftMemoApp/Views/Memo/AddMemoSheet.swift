import SwiftUI
import SwiftData
import PhotosUI
#if canImport(UIKit)
import UIKit
#endif

/// 录入 / 编辑电影与游戏灵感弹窗（支持免费公开库与可选 DeepSeek API 自动匹配封面、年份、导演/开发商与简介）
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

    @State private var coverImageURL: String = ""
    @State private var customCoverData: Data? = nil
    @State private var releaseYear: String = ""
    @State private var ratingText: String = ""
    @State private var creatorCredit: String = ""
    @State private var summaryText: String = ""
    @State private var selectedPhotoItem: PhotosPickerItem?

    @State private var isMatchingMetadata: Bool = false
    @State private var matchStatusText: String?
    @State private var matchedCandidates: [MatchedMediaMetadata] = []
    @State private var selectedCandidateIndex: Int = 0

    @FocusState private var isTitleFocused: Bool

    private var suggestedPlatforms: [String] {
        switch kind {
        case .movie: return ["影院", "Apple TV", "Netflix", "B站", "投影仪"]
        case .game: return ["PS5", "Switch", "Steam", "Steam Deck", "手机"]
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("我想看 / 想玩") {
                    Picker("类型", selection: $kind) {
                        ForEach(MediaKind.allCases) { mediaKind in
                            Label(mediaKind.rawValue, systemImage: mediaKind.systemImage).tag(mediaKind)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField(kind == .movie ? "电影或剧集名称（如：奥本海默）" : "游戏名称（如：黑神话悟空）", text: $title)
                        .focused($isTitleFocused)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await runAutoMatch() }
                        }

                    Button {
                        Task { await runAutoMatch() }
                    } label: {
                        HStack(spacing: 8) {
                            if isMatchingMetadata {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "photo.badge.plus")
                            }
                            Text(isMatchingMetadata ? "正在联查豆瓣 / Bangumi / Steam…" : "自动匹配封面与资料")
                            Spacer()
                            Text(DeepSeekKeychainStore.hasAPIKey ? "多源+DeepSeek" : "中文多源")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textMuted)
                        }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isMatchingMetadata)

                    if let matchStatusText {
                        Text(matchStatusText)
                            .font(.caption)
                            .foregroundStyle(AppTheme.positive)
                    }

                    if editingItem != nil {
                        Picker("状态", selection: $status) {
                            ForEach(MemoStatus.allCases) { itemStatus in
                                Text(itemStatus.rawValue).tag(itemStatus)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }

                if matchedCandidates.count > 1 {
                    Section("候选封面（点击一键切换）") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array(matchedCandidates.enumerated()), id: \.element.id) { idx, cand in
                                    let isPicked = idx == selectedCandidateIndex
                                    Button {
                                        selectedCandidateIndex = idx
                                        applyCandidate(cand)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            ZStack(alignment: .topTrailing) {
                                                Color.clear
                                                    .frame(width: 72, height: 98)
                                                    .background(AppTheme.raised)
                                                    .overlay {
                                                        #if canImport(UIKit)
                                                        if let data = cand.coverImageData, let img = UIImage(data: data) {
                                                            Image(uiImage: img)
                                                                .resizable()
                                                                .scaledToFill()
                                                        } else {
                                                            Image(systemName: kind.systemImage)
                                                                .foregroundStyle(AppTheme.textMuted)
                                                        }
                                                        #endif
                                                    }
                                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                            .strokeBorder(isPicked ? AppTheme.accent : AppTheme.hairline, lineWidth: isPicked ? 2.5 : 0.8)
                                                    )

                                                if isPicked {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .font(.caption)
                                                        .foregroundStyle(AppTheme.accent)
                                                        .background(Circle().fill(Color.white).padding(2))
                                                        .padding(3)
                                                }
                                            }

                                            Text(cand.canonicalTitle)
                                                .font(.system(size: 10, weight: isPicked ? .bold : .medium))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            Text([cand.releaseYear, cand.sourceNote].filter { !$0.isEmpty }.joined(separator: "·"))
                                                .font(.system(size: 9))
                                                .foregroundStyle(AppTheme.textMuted)
                                                .lineLimit(1)
                                        }
                                        .frame(width: 72)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("封面与资料预览") {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AppTheme.raised)
                            #if canImport(UIKit)
                            if let customCoverData, let uiImg = UIImage(data: customCoverData) {
                                Image(uiImage: uiImg).resizable().scaledToFill()
                            } else if !coverImageURL.isEmpty, let url = URL(string: coverImageURL) {
                                AsyncImage(url: url) { phase in
                                    if case .success(let img) = phase {
                                        img.resizable().scaledToFill()
                                    } else {
                                        Image(systemName: kind.systemImage).foregroundStyle(AppTheme.textMuted)
                                    }
                                }
                            } else {
                                Image(systemName: kind.systemImage).foregroundStyle(AppTheme.textMuted)
                            }
                            #endif
                        }
                        .frame(width: 64, height: 90)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 6) {
                            if !releaseYear.isEmpty || !ratingText.isEmpty || !creatorCredit.isEmpty {
                                Text([releaseYear, ratingText, creatorCredit].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            if !summaryText.isEmpty {
                                Text(summaryText)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(3)
                            }
                            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                Label("手动更换封面图片", systemImage: "photo")
                                    .font(.caption)
                            }
                        }
                    }

                    TextField("年份（如：2024）", text: $releaseYear)
                    TextField(kind == .movie ? "导演 / 主创" : "开发商 / 发行商", text: $creatorCredit)
                    TextField("评分（如：豆瓣 8.5 / BGM 8.8）", text: $ratingText)
                    TextField("简介（可选）", text: $summaryText, axis: .vertical).lineLimit(2...4)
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
                                Button(option) { platform = option }
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous).fill(selected ? AppTheme.accentFill : AppTheme.raised))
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
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { saveItem() }
                        .fontWeight(.semibold)
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        #if canImport(UIKit)
                        customCoverData = UIImage(data: data)?.jpegData(compressionQuality: 0.78) ?? data
                        #else
                        customCoverData = data
                        #endif
                    }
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
                    coverImageURL = editingItem.coverImageURL
                    customCoverData = editingItem.customCoverData
                    releaseYear = editingItem.releaseYear
                    ratingText = editingItem.ratingText
                    creatorCredit = editingItem.creatorCredit
                    summaryText = editingItem.summaryText
                } else {
                    isTitleFocused = true
                }
            }
        }
        .presentationDetents([.large])
    }

    private func runAutoMatch() async {
        let query = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isMatchingMetadata = true
        matchStatusText = nil
        defer { isMatchingMetadata = false }

        let results = await MediaMetadataService.autoMatchCandidates(title: query, kind: kind, limit: 5)
        guard !results.isEmpty else {
            matchedCandidates = []
            matchStatusText = "暂未找到公开匹配条目，可手动填写或选封面图"
            return
        }

        matchedCandidates = results
        selectedCandidateIndex = 0
        applyCandidate(results[0])
        matchStatusText = "已匹配 \(results.count) 个候选（默认选中：\(results[0].canonicalTitle) · \(results[0].sourceNote)）"
    }

    private func applyCandidate(_ matched: MatchedMediaMetadata) {
        if !matched.coverImageURL.isEmpty { coverImageURL = matched.coverImageURL }
        if let data = matched.coverImageData { customCoverData = data }
        if !matched.releaseYear.isEmpty { releaseYear = matched.releaseYear }
        if !matched.ratingText.isEmpty { ratingText = matched.ratingText }
        if !matched.creatorCredit.isEmpty { creatorCredit = matched.creatorCredit }
        if !matched.summaryText.isEmpty { summaryText = matched.summaryText }
        if platform.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matched.suggestedPlatform.isEmpty {
            platform = matched.suggestedPlatform
        }
        if tagsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matched.suggestedTags.isEmpty {
            tagsText = matched.suggestedTags.joined(separator: " ")
        }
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
            editingItem.coverImageURL = coverImageURL
            editingItem.customCoverData = customCoverData
            editingItem.releaseYear = releaseYear
            editingItem.ratingText = ratingText
            editingItem.creatorCredit = creatorCredit
            editingItem.summaryText = summaryText
        } else {
            modelContext.insert(MediaMemoItem(
                title: trimmedTitle,
                kind: kind,
                status: .wishlist,
                platform: trimmedPlatform,
                reasonNote: trimmedReason,
                tags: parsedTags,
                isPinned: isPinned,
                coverImageURL: coverImageURL,
                customCoverData: customCoverData,
                releaseYear: releaseYear,
                ratingText: ratingText,
                creatorCredit: creatorCredit,
                summaryText: summaryText
            ))
        }
        dismiss()
    }
}
