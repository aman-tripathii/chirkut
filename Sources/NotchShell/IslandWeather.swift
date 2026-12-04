import Foundation

/// The Home tab's weather: now, today's high and low, and the next days. Data from Open-Meteo
/// (free for non-commercial apps, CC BY 4.0: the widget links "Weather data by Open-Meteo.com").
public struct IslandWeather: Equatable, Sendable {
    public struct Day: Equatable, Sendable {
        public let date: Date
        public let code: Int
        public let high: Double
        public let low: Double
    }

    public let place: String
    public let temperature: Double
    public let code: Int
    public let days: [Day]

    public init(place: String, temperature: Double, code: Int, days: [Day]) {
        self.place = place; self.temperature = temperature; self.code = code; self.days = days
    }

    public var today: Day? { days.first }

    /// Parses Open-Meteo's forecast answer (`current=temperature_2m,weather_code` and
    /// `daily=weather_code,temperature_2m_max,temperature_2m_min`, `timezone=auto`).
    public static func parse(_ data: Data, place: String) -> IslandWeather? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = root["current"] as? [String: Any],
              let temperature = (current["temperature_2m"] as? NSNumber)?.doubleValue,
              let code = (current["weather_code"] as? NSNumber)?.intValue,
              let daily = root["daily"] as? [String: Any],
              let times = daily["time"] as? [String],
              let codes = daily["weather_code"] as? [NSNumber],
              let highs = daily["temperature_2m_max"] as? [NSNumber],
              let lows = daily["temperature_2m_min"] as? [NSNumber] else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let count = min(times.count, codes.count, highs.count, lows.count)
        let days: [Day] = (0..<count).compactMap { i in
            guard let date = formatter.date(from: times[i]) else { return nil }
            return Day(date: date, code: codes[i].intValue, high: highs[i].doubleValue, low: lows[i].doubleValue)
        }
        return IslandWeather(place: place, temperature: temperature, code: code, days: days)
    }

    /// WMO weather interpretation codes (Open-Meteo's `weather_code`) as an SF Symbol and a word.
    public static func describe(_ code: Int, night: Bool = false) -> (symbol: String, text: String) {
        switch code {
        case 0: (night ? "moon.stars.fill" : "sun.max.fill", "Clear")
        case 1: (night ? "moon.fill" : "sun.max.fill", "Mostly clear")
        case 2: (night ? "cloud.moon.fill" : "cloud.sun.fill", "Partly cloudy")
        case 3: ("cloud.fill", "Cloudy")
        case 45, 48: ("cloud.fog.fill", "Fog")
        case 51, 53, 55, 56, 57: ("cloud.drizzle.fill", "Drizzle")
        case 61, 63, 66, 80, 81: ("cloud.rain.fill", "Rain")
        case 65, 67, 82: ("cloud.heavyrain.fill", "Heavy rain")
        case 71, 73, 75, 77, 85, 86: ("cloud.snow.fill", "Snow")
        case 95: ("cloud.bolt.rain.fill", "Thunderstorm")
        case 96, 99: ("cloud.bolt.rain.fill", "Storm, hail")
        default: ("cloud.fill", "—")
        }
    }
}

/// A place picked by name through Open-Meteo's geocoding search.
public struct WeatherPlace: Codable, Equatable, Sendable {
    public let name: String
    public let latitude: Double
    public let longitude: Double

    public init(name: String, latitude: Double, longitude: Double) {
        self.name = name; self.latitude = latitude; self.longitude = longitude
    }

    /// The first result of `geocoding-api.open-meteo.com/v1/search`.
    public static func parse(_ data: Data) -> WeatherPlace? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (root["results"] as? [[String: Any]])?.first,
              let name = first["name"] as? String,
              let lat = (first["latitude"] as? NSNumber)?.doubleValue,
              let lon = (first["longitude"] as? NSNumber)?.doubleValue else { return nil }
        return WeatherPlace(name: name, latitude: lat, longitude: lon)
    }
}
