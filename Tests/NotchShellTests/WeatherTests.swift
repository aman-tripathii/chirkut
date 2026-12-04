import Foundation
import Testing
@testable import NotchShell

@Suite("Weather")
struct WeatherTests {
    @Test("Parses Open-Meteo's forecast")
    func forecast() throws {
        let json = #"{"current":{"temperature_2m":18.4,"weather_code":0},"daily":{"time":["2026-12-04","2026-12-05"],"weather_code":[0,2],"temperature_2m_max":[21.0,19.5],"temperature_2m_min":[12.0,11.2]}}"#
        let weather = try #require(IslandWeather.parse(Data(json.utf8), place: "Lisbon"))
        #expect(weather.place == "Lisbon")
        #expect(weather.temperature == 18.4)
        #expect(weather.days.count == 2)
        #expect(weather.today?.high == 21)
        #expect(weather.days[1].code == 2)
    }

    @Test("A broken answer is nil")
    func broken() {
        #expect(IslandWeather.parse(Data(#"{"current":{}}"#.utf8), place: "x") == nil)
        #expect(IslandWeather.parse(Data("nope".utf8), place: "x") == nil)
    }

    @Test("Weather codes map to symbols and words")
    func codes() {
        #expect(IslandWeather.describe(0).text == "Clear")
        #expect(IslandWeather.describe(0, night: true).symbol == "moon.stars.fill")
        #expect(IslandWeather.describe(63).symbol == "cloud.rain.fill")
        #expect(IslandWeather.describe(95).text == "Thunderstorm")
    }

    @Test("Geocoding: the first result, or nil")
    func place() throws {
        let json = #"{"results":[{"name":"Lucknow","latitude":26.85,"longitude":80.92}]}"#
        let place = try #require(WeatherPlace.parse(Data(json.utf8)))
        #expect(place.name == "Lucknow")
        #expect(place.latitude == 26.85)
        #expect(WeatherPlace.parse(Data(#"{"generationtime_ms":0.1}"#.utf8)) == nil)
    }
}
