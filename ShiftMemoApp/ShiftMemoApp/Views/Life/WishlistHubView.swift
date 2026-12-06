import SwiftUI

/// 心愿与生活备忘中心：整合【影游备忘】【想买清单】【想去的地方】
struct WishlistHubView: View {
    enum SubSection: String, CaseIterable, Identifiable {
        case media = "影游备忘"
        case shopping = "想买清单"
        case places = "想去的地方"

        var id: String { rawValue }
    }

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
            .safeAreaInset(edge: .top, spacing: 0) {
                let segmentedPicker = Picker("生活备忘模块", selection: $selectedSection) {
                    ForEach(SubSection.allCases) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
                .pickerStyle(.segmented)

                // Apple HIG：iOS 26 原生分段控件已内置 Liquid Glass，严禁外层再套玻璃（玻璃叠玻璃）
                #if compiler(>=6.2)
                if #available(iOS 26.0, *) {
                    segmentedPicker
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                } else {
                    segmentedPicker
                        .padding(4)
                        .liquidGlassControl(cornerRadius: AppTheme.innerCardRadius, interactive: false)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                #else
                segmentedPicker
                    .padding(4)
                    .liquidGlassControl(cornerRadius: AppTheme.innerCardRadius, interactive: false)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                #endif
            }
            .navigationTitle(selectedSection.rawValue)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
