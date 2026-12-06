import SwiftUI

/// 心愿与生活备忘中心：整合【影游备忘】【想买清单】【想去的地方】
struct WishlistHubView: View {
    enum SubSection: String, CaseIterable, Identifiable {
        case media = "影游备忘"
        case shopping = "想买清单"
        case places = "想去的地方"

        var id: String { rawValue }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedSection: SubSection = .media

    var body: some View {
        NavigationStack {
            Group {
                switch selectedSection {
                case .media:
                    MediaMemoListView(embeddedInHub: true)
                case .shopping:
                    WishBuyListView()
                case .places:
                    PlacesWishlistView()
                }
            }
            .animation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion), value: selectedSection)
            .sensoryFeedback(.selection, trigger: selectedSection)
            .safeAreaInset(edge: .top, spacing: 0) {
                // Apple HIG：悬浮分段控制栏置于 Liquid Glass 控制层，内容在下方滚过
                Picker("生活备忘模块", selection: $selectedSection) {
                    ForEach(SubSection.allCases) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .padding(4)
                .liquidGlassControl(cornerRadius: AppTheme.innerCardRadius, interactive: false)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .navigationTitle(selectedSection.rawValue)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
