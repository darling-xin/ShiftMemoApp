import SwiftUI
import SwiftData
#if canImport(WebKit)
import WebKit
#endif
#if canImport(UIKit)
import UIKit
#endif

/// 内置比价与历史低价曲线浏览器：支持历史低价曲线、值得买好价、京东/淘宝同款比价及原商品页，并可一键锁存最新价/史低价
struct PriceCompareBrowserSheet: View {
    enum CompareSource: String, CaseIterable, Identifiable {
        case historyCurve = "历史低价"
        case smzdm = "值得买好价"
        case jdSearch = "京东同款"
        case taobaoSearch = "淘宝同款"
        case original = "原商品页"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @Bindable var item: WishBuyItem

    @State private var selectedSource: CompareSource = .historyCurve
    @State private var isLoading: Bool = false
    @State private var pageProgress: Double = 0
    @State private var activeURL: URL?
    @State private var showPricePrompt: Bool = false
    @State private var isSettingHistoricalLow: Bool = false
    @State private var priceInputText: String = ""
    @State private var toastMessage: String?

    private var currentSourceURL: URL? {
        let query = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let rawLink = item.canonicalURL.isEmpty ? item.sourceURL : item.canonicalURL
        let encodedLink = rawLink.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""

        switch selectedSource {
        case .historyCurve:
            if !rawLink.isEmpty {
                return URL(string: "https://www.hisprice.com/his.php?hisurl=\(encodedLink)")
            }
            return URL(string: "https://m.smzdm.com/search/?s=\(encodedQuery)")
        case .smzdm:
            return URL(string: "https://m.smzdm.com/search/?s=\(encodedQuery)")
        case .jdSearch:
            return URL(string: "https://so.m.jd.com/ware/search.action?keyword=\(encodedQuery)")
        case .taobaoSearch:
            return URL(string: "https://s.m.taobao.com/h5?q=\(encodedQuery)")
        case .original:
            return item.preferredLinkURL ?? URL(string: "https://m.smzdm.com/search/?s=\(encodedQuery)")
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sourceSwitcherBar

                if isLoading {
                    ProgressView(value: max(pageProgress, 0.08), total: 1.0)
                        .tint(AppTheme.accent)
                        .scaleEffect(x: 1, y: 0.7, anchor: .center)
                }

                #if canImport(WebKit)
                if let url = currentSourceURL {
                    CompareWebViewContainer(
                        url: url,
                        isLoading: $isLoading,
                        progress: $pageProgress,
                        activeURL: $activeURL
                    )
                } else {
                    ContentUnavailableView("暂无可用比价链接", systemImage: "safari")
                }
                #else
                ContentUnavailableView("当前平台不支持内置浏览器", systemImage: "safari")
                #endif
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomPriceBar
            }
            .navigationTitle("比价与史低 · \(item.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            copyForManmanbuy()
                        } label: {
                            Label("复制链接去慢慢买查全历史", systemImage: "doc.on.doc")
                        }

                        if let openTarget = activeURL ?? item.preferredLinkURL ?? currentSourceURL {
                            Button {
                                openURL(openTarget)
                            } label: {
                                Label("在 Safari / 电商 App 打开", systemImage: "arrow.up.right.square")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .alert(isSettingHistoricalLow ? "设为历史低价" : "更新当前价格", isPresented: $showPricePrompt) {
                TextField("输入看到的金额（元）", text: $priceInputText)
                    .keyboardType(.decimalPad)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    applyManualPrice()
                }
            } message: {
                Text(isSettingHistoricalLow ? "记录后将在磁贴正面与价格曲线上标出该史低价位。" : "系统会自动追加今日价格点，若低于史低价则自动更新史低记录。")
            }
            .overlay(alignment: .top) {
                if let toastMessage {
                    Text(toastMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(AppTheme.accentFill))
                        .padding(.top, 52)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .onAppear {
                if item.preferredLinkURL == nil {
                    selectedSource = .smzdm
                }
            }
        }
    }

    private var sourceSwitcherBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CompareSource.allCases) { source in
                    let active = selectedSource == source
                    let disabled = source == .original && item.preferredLinkURL == nil
                    Button {
                        selectedSource = source
                    } label: {
                        Text(source.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active ? AppTheme.onAccent : (disabled ? AppTheme.textMuted : AppTheme.textPrimary))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .liquidGlassControl(
                                cornerRadius: 999,
                                tintColor: active ? AppTheme.accentFill : nil
                            )
                    }
                    .buttonStyle(.tactileControl)
                    .disabled(disabled)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(AppTheme.bg)
    }

    private var bottomPriceBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("当前记录")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textMuted)
                    Text("¥\(Int(item.estimatedPrice.rounded()))")
                        .font(.headline.weight(.bold).monospacedDigit())
                        .foregroundStyle(AppTheme.textPrimary)
                        .contentTransition(.numericText())
                }

                Divider()
                    .frame(height: 28)
                    .overlay(AppTheme.hairline)

                VStack(alignment: .leading, spacing: 2) {
                    Text("历史低价")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textMuted)
                    if let low = item.effectiveHistoricalLow, low > 0 {
                        Text("¥\(Int(low.rounded()))")
                            .font(.headline.weight(.bold).monospacedDigit())
                            .foregroundStyle(AppTheme.positive)
                            .contentTransition(.numericText())
                    } else {
                        Text("待录入")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.textMuted)
                    }
                }

                Spacer(minLength: 4)

                Button("更新当前价") {
                    isSettingHistoricalLow = false
                    priceInputText = item.estimatedPrice > 0 ? String(format: "%.0f", item.estimatedPrice) : ""
                    showPricePrompt = true
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .liquidGlassControl(cornerRadius: AppTheme.controlRadius)

                Button("设为史低") {
                    isSettingHistoricalLow = true
                    let seed = item.effectiveHistoricalLow ?? item.estimatedPrice
                    priceInputText = seed > 0 ? String(format: "%.0f", seed) : ""
                    showPricePrompt = true
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.onAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .liquidGlassControl(cornerRadius: AppTheme.controlRadius, tintColor: AppTheme.positive)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .liquidGlassControl(cornerRadius: AppTheme.cardRadius, interactive: false)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private func applyManualPrice() {
        let cleaned = priceInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value > 0 else { return }

        if isSettingHistoricalLow {
            item.historicalLowPrice = value
            item.historicalLowNote = "手动锁存史低"
            item.recordPriceSnapshot(value, tag: "史低", date: .now)
            showToast("已记录史低价 ¥\(Int(value.rounded()))")
        } else {
            item.estimatedPrice = value
            item.recordPriceSnapshot(value, tag: "实查价", date: .now)
            item.lastPriceCheckAt = .now
            showToast("已更新当前价 ¥\(Int(value.rounded()))")
        }
    }

    private func copyForManmanbuy() {
        let text = item.canonicalURL.isEmpty ? (item.sourceURL.isEmpty ? item.name : item.sourceURL) : item.canonicalURL
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
        showToast("已复制，可打开慢慢买 App 或网页查完整曲线")
        if let mmbURL = URL(string: "https://tool.manmanbuy.com/history.aspx") {
            openURL(mmbURL)
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.snappy) {
            toastMessage = text
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            await MainActor.run {
                withAnimation(.easeOut) {
                    if toastMessage == text { toastMessage = nil }
                }
            }
        }
    }
}

#if canImport(WebKit)
private struct CompareWebViewContainer: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool
    @Binding var progress: Double
    @Binding var activeURL: URL?

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading, progress: $progress, activeURL: $activeURL)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
        context.coordinator.observe(webView: webView)
        context.coordinator.lastLoadedURL = url
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastLoadedURL != url {
            context.coordinator.lastLoadedURL = url
            webView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var isLoading: Bool
        @Binding var progress: Double
        @Binding var activeURL: URL?

        var lastLoadedURL: URL?
        private var progressObservation: NSKeyValueObservation?
        private var loadingObservation: NSKeyValueObservation?

        init(
            isLoading: Binding<Bool>,
            progress: Binding<Double>,
            activeURL: Binding<URL?>
        ) {
            self._isLoading = isLoading
            self._progress = progress
            self._activeURL = activeURL
        }

        func observe(webView: WKWebView) {
            progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    self?.progress = wv.estimatedProgress
                }
            }
            loadingObservation = webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    self?.isLoading = wv.isLoading
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            activeURL = webView.url
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if let targetURL = navigationAction.request.url,
               let scheme = targetURL.scheme?.lowercased(),
               scheme != "http" && scheme != "https" && scheme != "about" {
                // 不强行拉起外部电商 App 弹窗打扰用户比价浏览
                decisionHandler(.cancel)
                return
            }
            if navigationAction.targetFrame == nil, let reqURL = navigationAction.request.url {
                webView.load(URLRequest(url: reqURL))
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
#endif
