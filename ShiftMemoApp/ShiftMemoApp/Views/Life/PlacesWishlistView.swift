import SwiftUI
import SwiftData

/// 想去的地方 & 当地想玩/想看/想吃子清单
struct PlacesWishlistView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \PlaceToVisit.createdAt, order: .reverse) private var places: [PlaceToVisit]

    @State private var showingAddPlace = false
    @State private var targetPlaceForActivity: PlaceToVisit?
    @State private var toggleFeedbackTrigger: Int = 0

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if places.isEmpty {
                    ContentUnavailableView {
                        Label("还没有记录想去的地方", systemImage: "map")
                    } description: {
                        Text("记下目的地与当地想玩、想看、想吃的清单")
                    } actions: {
                        Button("添加目的地") { showingAddPlace = true }
                            .liquidGlassProminentAction()
                    }
                    .padding(.top, 40)
                } else {
                    ForEach(places) { place in
                        placeCard(place)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(AppTheme.bg)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAddPlace = true
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.medium))
                }
            }
        }
        .sheet(isPresented: $showingAddPlace) {
            AddPlaceSheet()
        }
        .sheet(item: $targetPlaceForActivity) { place in
            AddPlaceActivitySheet(place: place)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: toggleFeedbackTrigger)
    }

    private func placeCard(_ place: PlaceToVisit) -> some View {
        let total = place.activities.count
        let done = place.completedCount

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textSecondary)
                        Text(place.name)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        if !place.region.isEmpty {
                            Text(place.region)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                                        .fill(AppTheme.raised)
                                )
                        }
                    }

                    if !place.note.isEmpty {
                        Text(place.note)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                Spacer()

                Menu {
                    Button {
                        targetPlaceForActivity = place
                    } label: {
                        Label("添加想玩/想看", systemImage: "plus")
                    }
                    Button(role: .destructive) {
                        modelContext.delete(place)
                    } label: {
                        Label("删除目的地", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.textMuted)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
            }

            if total > 0 {
                HStack(spacing: 8) {
                    ProgressView(value: Double(done), total: Double(total))
                        .tint(AppTheme.accent)
                        .animation(AppMotion.responsive(AppMotion.layout, reduceMotion: reduceMotion), value: done)
                    Text("\(done)/\(total)")
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(AppTheme.textMuted)
                        .contentTransition(.numericText())
                }
            }

            if place.activities.isEmpty {
                Button {
                    targetPlaceForActivity = place
                } label: {
                    Label("记下这里想玩或想看的项目", systemImage: "plus")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(AppTheme.raised)
                        )
                }
                .buttonStyle(.tactileControl)
            } else {
                VStack(spacing: 0) {
                    let sorted = place.activities.sorted { !$0.isDone && $1.isDone }
                    ForEach(Array(sorted.enumerated()), id: \.element.id) { idx, act in
                        activityRow(act)
                        if idx < sorted.count - 1 {
                            Divider()
                                .overlay(AppTheme.hairline)
                                .padding(.leading, 32)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AppTheme.raised)
                )

                Button {
                    targetPlaceForActivity = place
                } label: {
                    Label("再加一条当地清单", systemImage: "plus")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.accent)
                }
                .buttonStyle(.tactileControl)
            }
        }
        .padding(16)
        .solidCardSurface(cornerRadius: AppTheme.cardRadius)
    }

    private func activityRow(_ act: PlaceActivity) -> some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
                    act.isDone.toggle()
                }
                toggleFeedbackTrigger += 1
            } label: {
                Image(systemName: act.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(act.isDone ? AppTheme.accent : AppTheme.textMuted)
                    .symbolEffect(.bounce, value: act.isDone)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactileControl)

            VStack(alignment: .leading, spacing: 2) {
                Text(act.title)
                    .font(.subheadline.weight(.medium))
                    .strikethrough(act.isDone, color: AppTheme.textMuted)
                    .foregroundStyle(act.isDone ? AppTheme.textMuted : AppTheme.textPrimary)
                if !act.note.isEmpty {
                    Text(act.note)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textMuted)
                }
            }

            Spacer()

            Text(act.kind.rawValue)
                .font(.caption2.weight(.medium))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: AppTheme.tagRadius, style: .continuous)
                        .fill(AppTheme.card)
                )
        }
        .padding(.vertical, 8)
        .contextMenu {
            Button(role: .destructive) {
                modelContext.delete(act)
            } label: {
                Label("删除该项", systemImage: "trash")
            }
        }
    }
}

private struct AddPlaceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var name = ""
    @State private var region = ""
    @State private var note = ""
    @State private var firstActivityTitle = ""
    @State private var firstActivityKind: PlaceActivityKind = .play

    var body: some View {
        NavigationStack {
            Form {
                Section("目的地") {
                    TextField("想去的地方（如：重庆 / 京都 / 阿那亚）", text: $name)
                    TextField("城市或区域（可选，如：川渝）", text: $region)
                    TextField("出发计划或备注（可选）", text: $note)
                }

                Section("顺手记一条当地想玩/想看（可选）") {
                    Picker("类型", selection: $firstActivityKind) {
                        ForEach(PlaceActivityKind.allCases) { k in
                            Label(k.rawValue, systemImage: k.systemImage).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("例如：洪崖洞夜景 / 长江索道", text: $firstActivityTitle)
                }
            }
            .navigationTitle("新增想去的地方")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let place = PlaceToVisit(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            region: region.trimmingCharacters(in: .whitespacesAndNewlines),
                            note: note.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                        modelContext.insert(place)
                        let trimmedAct = firstActivityTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedAct.isEmpty {
                            let activity = PlaceActivity(title: trimmedAct, kind: firstActivityKind, place: nil)
                            modelContext.insert(activity)
                            place.activities.append(activity)
                        }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct AddPlaceActivitySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let place: PlaceToVisit

    @State private var title = ""
    @State private var kind: PlaceActivityKind = .play
    @State private var note = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("在「\(place.name)」想做什么") {
                    Picker("类型", selection: $kind) {
                        ForEach(PlaceActivityKind.allCases) { k in
                            Label(k.rawValue, systemImage: k.systemImage).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("项目名称（如：博物馆看展 / 缆车）", text: $title)
                    TextField("备注或攻略提示（可选）", text: $note)
                }
            }
            .navigationTitle("添加当地清单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let act = PlaceActivity(
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            kind: kind,
                            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                            place: nil
                        )
                        modelContext.insert(act)
                        place.activities.append(act)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
