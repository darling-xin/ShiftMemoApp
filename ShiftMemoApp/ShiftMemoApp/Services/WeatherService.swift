import Foundation
import CoreLocation
import Observation
import SwiftUI

// MARK: - Models

struct SavedWeatherLocation: Codable, Equatable, Sendable {
    var name: String
    var latitude: Double
    var longitude: Double
    var isFromGPS: Bool
}

struct WeatherPeriodSlot: Codable, Equatable, Sendable, Identifiable {
    var id: String { hourLabel }
    let label: String
    let hourLabel: String
    let temperature: Double
    let weatherCode: Int
    let precipitationProbability: Int
}

struct TomorrowWeatherReport: Codable, Equatable, Sendable {
    let dateString: String
    let locationName: String
    let weatherCode: Int
    let tempMin: Double
    let tempMax: Double
    let apparentMin: Double
    let apparentMax: Double
    let precipitationProbabilityMax: Int
    let precipitationSum: Double
    let windSpeedMax: Double
    let uvIndexMax: Double
    let periods: [WeatherPeriodSlot]
    let fetchedAt: Date
}

struct CitySearchResult: Decodable, Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    let admin1: String?
    let country: String?
    let latitude: Double
    let longitude: Double

    var displayName: String {
        var parts: [String] = [name]
        if let admin1, !admin1.isEmpty, admin1 != name {
            parts.append(admin1)
        }
        if let country, !country.isEmpty {
            parts.append(country)
        }
        return parts.joined(separator: " · ")
    }
}

struct DressingAdvice: Equatable, Sendable {
    let headline: String
    let summary: String
    let tags: [String]
    let iconName: String
    let outfitAssetName: String
    let needsUmbrella: Bool
}

// MARK: - WMO Weather Code Mapping

enum WMOWeatherDescriptor {
    struct Info {
        let title: String
        let symbol: String
        let assetName: String
        let tint: Color
        let isRainy: Bool
        let isSnowy: Bool
    }

    static func info(for code: Int) -> Info {
        switch code {
        case 0:
            return Info(title: "晴朗", symbol: "sun.max.fill", assetName: "weather_sun", tint: Color(red: 0.90, green: 0.56, blue: 0.08), isRainy: false, isSnowy: false)
        case 1, 2:
            return Info(title: "多云间晴", symbol: "cloud.sun.fill", assetName: "weather_partly_cloudy", tint: Color(red: 0.86, green: 0.52, blue: 0.14), isRainy: false, isSnowy: false)
        case 3:
            return Info(title: "阴天", symbol: "cloud.fill", assetName: "weather_cloudy", tint: Color(red: 0.42, green: 0.49, blue: 0.58), isRainy: false, isSnowy: false)
        case 45, 48:
            return Info(title: "有雾", symbol: "cloud.fog.fill", assetName: "weather_cloudy", tint: Color(red: 0.48, green: 0.54, blue: 0.60), isRainy: false, isSnowy: false)
        case 51, 53, 55, 56, 57:
            return Info(title: "毛毛雨", symbol: "cloud.drizzle.fill", assetName: "weather_rain", tint: Color(red: 0.12, green: 0.48, blue: 0.84), isRainy: true, isSnowy: false)
        case 61, 63, 65:
            return Info(title: "降雨", symbol: "cloud.rain.fill", assetName: "weather_rain", tint: Color(red: 0.09, green: 0.43, blue: 0.82), isRainy: true, isSnowy: false)
        case 66, 67:
            return Info(title: "冻雨/雨夹雪", symbol: "cloud.sleet.fill", assetName: "weather_snow", tint: Color(red: 0.18, green: 0.52, blue: 0.84), isRainy: true, isSnowy: true)
        case 71, 73, 75, 77, 85, 86:
            return Info(title: "降雪", symbol: "cloud.snow.fill", assetName: "weather_snow", tint: Color(red: 0.24, green: 0.58, blue: 0.88), isRainy: false, isSnowy: true)
        case 80, 81, 82:
            return Info(title: "阵雨", symbol: "cloud.heavyrain.fill", assetName: "weather_rain", tint: Color(red: 0.08, green: 0.40, blue: 0.80), isRainy: true, isSnowy: false)
        case 95, 96, 99:
            return Info(title: "雷阵雨", symbol: "cloud.bolt.rain.fill", assetName: "weather_storm", tint: Color(red: 0.34, green: 0.31, blue: 0.78), isRainy: true, isSnowy: false)
        default:
            return Info(title: "多云", symbol: "cloud.fill", assetName: "weather_cloudy", tint: Color(red: 0.42, green: 0.49, blue: 0.58), isRainy: false, isSnowy: false)
        }
    }
}

// MARK: - Dressing Advisor (结合次日体感温度与排班上下班时段)

enum DressingAdvisor {
    static func advise(for report: TomorrowWeatherReport, tomorrowShift: ShiftType?) -> DressingAdvice {
        let descriptor = WMOWeatherDescriptor.info(for: report.weatherCode)
        let refTemp = (report.apparentMax * 0.65) + (report.apparentMin * 0.35)
        let spread = report.tempMax - report.tempMin

        let headline: String
        let baseLayer: String
        let iconName: String
        let outfitAssetName: String

        switch refTemp {
        case ..<0:
            headline = "厚羽绒服 + 保暖内搭"
            baseLayer = "体感严寒（最低体感 \(Int(report.apparentMin.rounded()))°），建议加绒打底衫配厚羽绒服或长款大衣，注意护颈与手部防寒。"
            iconName = "snowflake"
            outfitAssetName = "outfit_puffer"
        case 0..<8:
            headline = "防风羽绒 / 毛呢大衣 + 针织衫"
            baseLayer = "天气较冷（体感 \(Int(report.apparentMin.rounded()))°～\(Int(report.apparentMax.rounded()))°），建议打底叠穿毛衣与厚外套，早晚通勤注意防风。"
            iconName = "tshirt.fill"
            outfitAssetName = "outfit_puffer"
        case 8..<15:
            headline = "风衣 / 夹克 + 长袖内搭"
            baseLayer = "微凉舒爽（\(Int(report.tempMin.rounded()))°～\(Int(report.tempMax.rounded()))°），长袖卫衣或衬衫配风衣/轻薄夹克最稳妥。"
            iconName = "tshirt.fill"
            outfitAssetName = "outfit_jacket"
        case 15..<23:
            headline = "针织卫衣 / 薄外套叠穿"
            baseLayer = "温度温和（\(Int(report.tempMin.rounded()))°～\(Int(report.tempMax.rounded()))°），单穿卫衣或短袖叠穿薄开衫即可，室内外温差好调节。"
            iconName = "tshirt.fill"
            outfitAssetName = "outfit_hoodie"
        case 23..<30:
            headline = "透气短袖 + 轻薄长裤/短装"
            baseLayer = "白天气温偏高（\(Int(report.tempMax.rounded()))°），建议穿棉麻或速干短袖，进出冷气房可随身备一件薄开衫。"
            iconName = "sun.max.fill"
            outfitAssetName = "outfit_tee"
        default:
            headline = "清凉夏装 + 遮阳防晒"
            baseLayer = "天气炎热（最高体感 \(Int(report.apparentMax.rounded()))°），优先穿透气短袖短裤并注意补水防晒。"
            iconName = "sun.max.fill"
            outfitAssetName = "outfit_tee"
        }

        let needsUmbrella = descriptor.isRainy || descriptor.isSnowy || report.precipitationProbabilityMax >= 45

        var tags: [String] = []
        if descriptor.isSnowy {
            tags.append("防滑防水鞋")
        } else if descriptor.isRainy || report.precipitationProbabilityMax >= 45 {
            tags.append("记得带伞 (\(report.precipitationProbabilityMax)%)")
        }
        if spread >= 10 {
            tags.append("温差大 \(Int(spread.rounded()))° · 洋葱穿法")
        }
        if report.windSpeedMax >= 25 {
            tags.append("风大防风")
        }
        if report.uvIndexMax >= 6 {
            tags.append("注意防晒")
        }

        let morningTemp = report.periods.first(where: { $0.hourLabel == "08:00" })?.temperature ?? report.tempMin
        let noonTemp = report.periods.first(where: { $0.hourLabel == "14:00" })?.temperature ?? report.tempMax
        let nightTemp = report.periods.first(where: { $0.hourLabel == "21:00" })?.temperature ?? report.tempMin

        let shiftTip: String
        switch tomorrowShift {
        case .morning:
            shiftTip = "明天早班：08:00 出门约 \(Int(morningTemp.rounded()))°，出门别忘加件好穿脱的外搭。"
        case .afternoon:
            shiftTip = "明天中班：午间 \(Int(noonTemp.rounded()))°、晚归 21:00 约 \(Int(nightTemp.rounded()))°，备一件夜风外套。"
        case .night:
            shiftTip = "明天夜班：夜间气温会降至 \(Int(report.tempMin.rounded()))° 左右，夜班通勤与值守注意保暖。"
        case .off:
            shiftTip = "明天休息：适合按白天 \(Int(noonTemp.rounded()))° 左右轻松出行穿搭。"
        case .custom, .none:
            shiftTip = "早晚温差约 \(Int(spread.rounded()))°，建议叠穿方便随时增减衣物。"
        }

        return DressingAdvice(
            headline: headline,
            summary: "\(baseLayer) \(shiftTip)",
            tags: tags,
            iconName: iconName,
            outfitAssetName: outfitAssetName,
            needsUmbrella: needsUmbrella
        )
    }
}

// MARK: - CoreLocation Helper (Concurrency-Safe)

enum WeatherError: LocalizedError {
    case locationDenied
    case locationUnavailable
    case networkFailed(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .locationDenied:
            return "未获得定位权限，请在“设置 → 隐私与安全性 → 定位服务”开启，或直接点城市名手动选择。"
        case .locationUnavailable:
            return "暂时无法获取当前位置，可点击城市标签手动搜索切换。"
        case .networkFailed(let msg):
            return "天气获取失败：\(msg)"
        case .invalidResponse:
            return "天气数据格式异常，请稍后重试。"
        }
    }
}

@MainActor
private final class WeatherLocationHelper: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?
    private var waitingForAuth = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func fetchOneLocation() async throws -> CLLocation {
        if let existing = continuation {
            continuation = nil
            existing.resume(throwing: CancellationError())
        }

        let status = manager.authorizationStatus
        switch status {
        case .denied, .restricted:
            throw WeatherError.locationDenied
        case .notDetermined:
            return try await withCheckedThrowingContinuation { cont in
                self.continuation = cont
                self.waitingForAuth = true
                self.manager.requestWhenInUseAuthorization()
            }
        case .authorizedWhenInUse, .authorizedAlways:
            return try await withCheckedThrowingContinuation { cont in
                self.continuation = cont
                self.waitingForAuth = false
                self.manager.requestLocation()
            }
        @unknown default:
            throw WeatherError.locationUnavailable
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self, self.waitingForAuth else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                self.waitingForAuth = false
                self.manager.requestLocation()
            case .denied, .restricted:
                self.waitingForAuth = false
                let cont = self.continuation
                self.continuation = nil
                cont?.resume(throwing: WeatherError.locationDenied)
            case .notDetermined:
                break
            @unknown default:
                self.waitingForAuth = false
                let cont = self.continuation
                self.continuation = nil
                cont?.resume(throwing: WeatherError.locationUnavailable)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.waitingForAuth = false
            let cont = self.continuation
            self.continuation = nil
            cont?.resume(returning: latest)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.waitingForAuth = false
            let cont = self.continuation
            self.continuation = nil
            if let clErr = error as? CLError, clErr.code == .denied {
                cont?.resume(throwing: WeatherError.locationDenied)
            } else {
                cont?.resume(throwing: WeatherError.locationUnavailable)
            }
        }
    }
}

// MARK: - Weather Manager (Open-Meteo + UserDefaults Persistence)

@Observable
@MainActor
final class WeatherManager {
    static let shared = WeatherManager()

    private static let locationKey = "weatherSavedLocation"
    private static let cachedReportKey = "weatherCachedTomorrowReport"

    static let presetCities: [SavedWeatherLocation] = [
        SavedWeatherLocation(name: "北京", latitude: 39.9042, longitude: 116.4074, isFromGPS: false),
        SavedWeatherLocation(name: "上海", latitude: 31.2304, longitude: 121.4737, isFromGPS: false),
        SavedWeatherLocation(name: "广州", latitude: 23.1291, longitude: 113.2644, isFromGPS: false),
        SavedWeatherLocation(name: "深圳", latitude: 22.5431, longitude: 114.0579, isFromGPS: false),
        SavedWeatherLocation(name: "杭州", latitude: 30.2741, longitude: 120.1551, isFromGPS: false),
        SavedWeatherLocation(name: "南京", latitude: 32.0603, longitude: 118.7969, isFromGPS: false),
        SavedWeatherLocation(name: "苏州", latitude: 31.2990, longitude: 120.5853, isFromGPS: false),
        SavedWeatherLocation(name: "成都", latitude: 30.5728, longitude: 104.0668, isFromGPS: false),
        SavedWeatherLocation(name: "武汉", latitude: 30.5928, longitude: 114.3055, isFromGPS: false),
        SavedWeatherLocation(name: "重庆", latitude: 29.5630, longitude: 106.5516, isFromGPS: false),
        SavedWeatherLocation(name: "西安", latitude: 34.3416, longitude: 108.9398, isFromGPS: false),
        SavedWeatherLocation(name: "天津", latitude: 39.0842, longitude: 117.2010, isFromGPS: false)
    ]

    var savedLocation: SavedWeatherLocation? {
        didSet { persistLocation() }
    }

    var report: TomorrowWeatherReport? {
        didSet { persistReport() }
    }

    var isLoading: Bool = false
    var isLocating: Bool = false
    var errorMessage: String?

    private let locationHelper = WeatherLocationHelper()

    private init() {
        if let locData = UserDefaults.standard.data(forKey: Self.locationKey),
           let decodedLoc = try? JSONDecoder().decode(SavedWeatherLocation.self, from: locData) {
            self.savedLocation = decodedLoc
        }
        if let repData = UserDefaults.standard.data(forKey: Self.cachedReportKey),
           let decodedRep = try? JSONDecoder().decode(TomorrowWeatherReport.self, from: repData) {
            self.report = decodedRep
        }
    }

    func refreshIfNeeded(force: Bool = false) async {
        guard let loc = savedLocation else { return }

        let tomorrowStr = Self.tomorrowDateString()
        if !force,
           let cached = report,
           cached.dateString == tomorrowStr,
           cached.locationName == loc.name,
           Date.now.timeIntervalSince(cached.fetchedAt) < 1800 {
            return
        }

        await fetchTomorrowWeather(for: loc)
    }

    func requestCurrentLocationAndFetch() async {
        isLocating = true
        errorMessage = nil
        defer { isLocating = false }

        do {
            let clLocation = try await locationHelper.fetchOneLocation()
            let name = await reverseGeocodeName(for: clLocation)
            let loc = SavedWeatherLocation(
                name: name,
                latitude: clLocation.coordinate.latitude,
                longitude: clLocation.coordinate.longitude,
                isFromGPS: true
            )
            savedLocation = loc
            await fetchTomorrowWeather(for: loc)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func selectManualLocation(_ location: SavedWeatherLocation) async {
        errorMessage = nil
        savedLocation = location
        await fetchTomorrowWeather(for: location)
    }

    func searchCities(query: String) async throws -> [CitySearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var comps = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        comps?.queryItems = [
            URLQueryItem(name: "name", value: trimmed),
            URLQueryItem(name: "count", value: "8"),
            URLQueryItem(name: "language", value: "zh"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = comps?.url else { return [] }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw WeatherError.invalidResponse
        }
        let decoded = try JSONDecoder().decode(GeocodingResponse.self, from: data)
        return decoded.results ?? []
    }

    // MARK: - Private Networking & Geocoding

    private func fetchTomorrowWeather(for location: SavedWeatherLocation) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        comps?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", location.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", location.longitude)),
            URLQueryItem(
                name: "daily",
                value: "weather_code,temperature_2m_max,temperature_2m_min,apparent_temperature_max,apparent_temperature_min,precipitation_probability_max,precipitation_sum,wind_speed_10m_max,uv_index_max"
            ),
            URLQueryItem(
                name: "hourly",
                value: "temperature_2m,weather_code,precipitation_probability"
            ),
            URLQueryItem(name: "forecast_days", value: "3"),
            URLQueryItem(name: "timezone", value: "auto")
        ]

        guard let url = comps?.url else {
            errorMessage = WeatherError.invalidResponse.localizedDescription
            return
        }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw WeatherError.invalidResponse
            }

            let decoded = try JSONDecoder().decode(OpenMeteoForecastResponse.self, from: data)
            let tomorrowStr = Self.tomorrowDateString()
            let dayIdx = decoded.daily.time.firstIndex(of: tomorrowStr) ?? (decoded.daily.time.count > 1 ? 1 : 0)

            guard decoded.daily.time.indices.contains(dayIdx) else {
                throw WeatherError.invalidResponse
            }

            let resolvedDateStr = decoded.daily.time[dayIdx]
            let tMin = decoded.daily.temperature2mMin[safe: dayIdx].flatMap { $0 } ?? 0
            let tMax = decoded.daily.temperature2mMax[safe: dayIdx].flatMap { $0 } ?? tMin
            let aMin = decoded.daily.apparentTemperatureMin[safe: dayIdx].flatMap { $0 } ?? tMin
            let aMax = decoded.daily.apparentTemperatureMax[safe: dayIdx].flatMap { $0 } ?? tMax
            let wCode = decoded.daily.weatherCode[safe: dayIdx].flatMap { $0 } ?? 0
            let precipProb = decoded.daily.precipitationProbabilityMax[safe: dayIdx].flatMap { $0 } ?? 0
            let precipSum = decoded.daily.precipitationSum[safe: dayIdx].flatMap { $0 } ?? 0
            let windMax = decoded.daily.windSpeed10mMax[safe: dayIdx].flatMap { $0 } ?? 0
            let uvMax = decoded.daily.uvIndexMax[safe: dayIdx].flatMap { $0 } ?? 0

            let periodTargets: [(label: String, hour: String)] = [
                ("早", "08:00"),
                ("午", "14:00"),
                ("晚", "21:00")
            ]

            var slots: [WeatherPeriodSlot] = []
            if let hourly = decoded.hourly {
                for target in periodTargets {
                    let key = "\(resolvedDateStr)T\(target.hour)"
                    if let hIdx = hourly.time.firstIndex(of: key) {
                        let temp = hourly.temperature2m[safe: hIdx].flatMap { $0 } ?? tMin
                        let hCode = hourly.weatherCode[safe: hIdx].flatMap { $0 } ?? wCode
                        let hPop = hourly.precipitationProbability[safe: hIdx].flatMap { $0 } ?? precipProb
                        slots.append(
                            WeatherPeriodSlot(
                                label: target.label,
                                hourLabel: target.hour,
                                temperature: temp,
                                weatherCode: hCode,
                                precipitationProbability: hPop
                            )
                        )
                    }
                }
            }

            self.report = TomorrowWeatherReport(
                dateString: resolvedDateStr,
                locationName: location.name,
                weatherCode: wCode,
                tempMin: tMin,
                tempMax: tMax,
                apparentMin: aMin,
                apparentMax: aMax,
                precipitationProbabilityMax: precipProb,
                precipitationSum: precipSum,
                windSpeedMax: windMax,
                uvIndexMax: uvMax,
                periods: slots,
                fetchedAt: .now
            )
        } catch {
            errorMessage = WeatherError.networkFailed(error.localizedDescription).localizedDescription
        }
    }

    private func reverseGeocodeName(for location: CLLocation) async -> String {
        let geocoder = CLGeocoder()
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(
                location,
                preferredLocale: Locale(identifier: "zh_CN")
            )
            if let p = placemarks.first {
                let city = p.locality ?? p.administrativeArea ?? ""
                let sub = p.subLocality ?? ""
                if !city.isEmpty && !sub.isEmpty && city != sub {
                    return "\(city) · \(sub)"
                }
                if !city.isEmpty {
                    return city
                }
                if let name = p.name, !name.isEmpty {
                    return name
                }
            }
        } catch {
            // 反向地理编码失败时回退为通用位置标签，仍可精准获取天气
        }
        return "当前位置"
    }

    private func persistLocation() {
        if let savedLocation, let data = try? JSONEncoder().encode(savedLocation) {
            UserDefaults.standard.set(data, forKey: Self.locationKey)
        }
    }

    private func persistReport() {
        if let report, let data = try? JSONEncoder().encode(report) {
            UserDefaults.standard.set(data, forKey: Self.cachedReportKey)
        }
    }

    private static func tomorrowDateString() -> String {
        let cal = Calendar.mondayFirst
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: .now)) ?? .now
        let fmt = DateFormatter()
        fmt.calendar = cal
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: tomorrow)
    }
}

// MARK: - Open-Meteo JSON Payloads

private struct GeocodingResponse: Decodable {
    let results: [CitySearchResult]?
}

private struct OpenMeteoForecastResponse: Decodable {
    struct Daily: Decodable {
        let time: [String]
        let weatherCode: [Int?]
        let temperature2mMax: [Double?]
        let temperature2mMin: [Double?]
        let apparentTemperatureMax: [Double?]
        let apparentTemperatureMin: [Double?]
        let precipitationProbabilityMax: [Int?]
        let precipitationSum: [Double?]
        let windSpeed10mMax: [Double?]
        let uvIndexMax: [Double?]

        enum CodingKeys: String, CodingKey {
            case time
            case weatherCode = "weather_code"
            case temperature2mMax = "temperature_2m_max"
            case temperature2mMin = "temperature_2m_min"
            case apparentTemperatureMax = "apparent_temperature_max"
            case apparentTemperatureMin = "apparent_temperature_min"
            case precipitationProbabilityMax = "precipitation_probability_max"
            case precipitationSum = "precipitation_sum"
            case windSpeed10mMax = "wind_speed_10m_max"
            case uvIndexMax = "uv_index_max"
        }
    }

    struct Hourly: Decodable {
        let time: [String]
        let temperature2m: [Double?]
        let weatherCode: [Int?]
        let precipitationProbability: [Int?]

        enum CodingKeys: String, CodingKey {
            case time
            case temperature2m = "temperature_2m"
            case weatherCode = "weather_code"
            case precipitationProbability = "precipitation_probability"
        }
    }

    let daily: Daily
    let hourly: Hourly?
}

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
