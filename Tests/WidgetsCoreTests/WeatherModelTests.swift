import Foundation
import Testing
@testable import WidgetsCore

// Port of the Omarchy plugin's Model.test.js.

private typealias W = Weather

private func json(_ obj: Any) -> Data { try! JSONSerialization.data(withJSONObject: obj) }

private func nwsHour(_ stamp: String, _ pop: Any, _ temp: Double, _ wind: String = "5 mph", _ dir: String = "") -> [String: Any] {
  ["startTime": stamp, "windDirection": dir, "temperature": temp, "temperatureUnit": "F",
   "probabilityOfPrecipitation": ["unitCode": "wmoUnit:percent", "value": pop], "windSpeed": wind]
}

private func hour(_ date: String, _ h: Int, _ pop: Int?, _ src: W.HourSource, temp: Double? = 60, wind: Double? = 3) -> W.Hour {
  W.Hour(date: date, hour: h, pop: pop, tempF: temp, windMph: wind, source: src)
}

private func slot(pop: Int? = nil, temp: Double? = nil, wind: Double? = nil, h: Int = 0) -> W.Hour {
  W.Hour(date: "2026-10-04", hour: h, pop: pop, tempF: temp, windMph: wind, source: .nws)
}

@Suite struct WeatherModelTests {
  @Test func nwsHourlyUrlSitsBesideDaily() {
    #expect(W.nwsHourlyURL("https://api.weather.gov/gridpoints/FFC/51,87/forecast")
      == "https://api.weather.gov/gridpoints/FFC/51,87/forecast/hourly")
    #expect(W.nwsHourlyURL("none") == "")
    #expect(W.nwsHourlyURL("") == "")
  }

  @Test func nwsHourlyReadsLocalStampNullChanceIsZero() throws {
    let rows = try #require(W.nwsHourly(json(["properties": ["periods": [
      nwsHour("2026-10-04T23:00:00-04:00", 61, 73, "0 mph"),
      nwsHour("2026-10-05T00:00:00-04:00", NSNull(), 70, "5 to 10 mph", "NE").merging([
        "relativeHumidity": ["unitCode": "wmoUnit:percent", "value": 82],
        "dewpoint": ["unitCode": "wmoUnit:degC", "value": 15],
        "icon": "https://api.weather.gov/icons/land/night/ovc?size=small", "isDaytime": false,
      ]) { $1 },
    ]]])))
    #expect(rows.count == 2)
    #expect(rows[0] == W.Hour(date: "2026-10-04", hour: 23, pop: 61, tempF: 73, windMph: 0, windDir: nil,
      start: W.nwsDate("2026-10-05T03:00:00Z"), source: .nws))
    #expect(rows[1].date == "2026-10-05")
    #expect(rows[1].hour == 0)
    #expect(rows[1].pop == 0)
    #expect(rows[1].windMph == 10)
    #expect(rows[1].windDir == 45)
    #expect(rows[1].humidity == 82)
    #expect(abs(rows[1].dewPointF! - 59) < 1e-9)
    #expect(rows[1].nwsIconCode == "ovc")
    #expect(rows[1].nwsNight)
    #expect(W.nwsHourly(Data("<html>500</html>".utf8)) == nil)
    #expect(W.nwsHourly(json(["properties": ["periods": []]])) == nil)
  }

  @Test func openMeteoHourlyConvertsUnits() throws {
    let report = try #require(W.OpenMeteoReport.parse(json(["hourly": [
      "time": ["2026-10-04T00:00", "2026-10-04T01:00"],
      "temperature_2m": [20, NSNull()],
      "precipitation_probability": [40, NSNull()],
      "wind_speed_10m": [10, 0],
      "wind_direction_10m": [200, NSNull()],
      "relative_humidity_2m": [64, NSNull()],
      "dew_point_2m": [10, NSNull()],
    ]])))
    let rows = W.openMeteoHourly(report)
    #expect(rows[0].tempF == 68)
    #expect(rows[0].pop == 40)
    #expect(abs(rows[0].windMph! - 6.21371) < 1e-6)
    #expect(rows[1].pop == nil)
    #expect(rows[0].windDir == 200)
    #expect(rows[1].windDir == nil)
    #expect(rows[0].humidity == 64)
    #expect(rows[0].dewPointF == 50)
    #expect(rows[1].dewPointF == nil)
    #expect(W.openMeteoHourly(nil).isEmpty)
  }

  @Test func hourlyForDayNwsWinsOpenMeteoFills() {
    var om = (0..<24).map { hour("2026-10-04", $0, 5, .openMeteo) }
    om.append(hour("2026-10-05", 0, 99, .openMeteo))
    let nws = [hour("2026-10-04", 12, 61, .nws, temp: 73, wind: 0), hour("2026-10-04", 13, 0, .nws, temp: 74, wind: 0)]
    let slots = W.hourlyForDay("2026-10-04", nws: nws, openMeteo: om)
    #expect(slots.count == 24)
    #expect(slots[11]?.source == .openMeteo)
    #expect(slots[12]?.pop == 61)
    #expect(slots[13]?.pop == 0)
    #expect(slots[13]?.source == .nws)
    #expect(slots.allSatisfy { $0 != nil })
    #expect(W.hourlyForDay("2026-10-06", nws: nws, openMeteo: []).allSatisfy { $0 == nil })
  }

  @Test func dstFallBackRepeatKeepsFirstHour() {
    let nws = [hour("2026-11-01", 1, 10, .nws), hour("2026-11-01", 1, 80, .nws)]
    #expect(W.hourlyForDay("2026-11-01", nws: nws, openMeteo: [])[1]?.pop == 10)
  }

  @Test func peakPrecipHour() {
    let slots: [W.Hour?] = [nil, slot(pop: 30, h: 1), slot(pop: 50, h: 2), slot(pop: 50, h: 3), slot(pop: 0, h: 4)]
    #expect(W.peakPrecipHour(slots)?.hour == 2)
    #expect(W.peakPrecipHour([nil, slot(pop: 0, h: 1)]) == nil)
  }

  @Test func nwsGridUrlSitsAboveForecast() {
    #expect(W.nwsGridURL("https://api.weather.gov/gridpoints/MRX/30,10/forecast")
      == "https://api.weather.gov/gridpoints/MRX/30,10")
    #expect(W.nwsGridURL("none") == "")
    #expect(W.nwsGridURL("") == "")
  }

  @Test func isoDurations() {
    #expect(W.isoDuration("PT3H") == 10800.0)
    #expect(W.isoDuration("P1DT9H") == 118800.0)
    #expect(W.isoDuration("P2D") == 172800.0)
    #expect(W.isoDuration("PT90M") == 5400.0)
    #expect(W.isoDuration("P1M") == nil)
    #expect(W.isoDuration("PT3") == nil)
    #expect(W.isoDuration("3H") == nil)
    #expect(W.isoDuration("P") == nil)
  }

  @Test func nwsThunderReadsSpansAndSkipsBadOnes() throws {
    let spans = try #require(W.nwsThunder(json(["properties": ["probabilityOfThunder": ["values": [
      ["validTime": "2026-11-04T12:00:00+00:00/PT3H", "value": 23],
      ["validTime": "2026-11-04T15:00:00+00:00/nonsense", "value": 26],
      ["validTime": "2026-11-04T18:00:00+00:00/PT3H", "value": NSNull()],
    ]]]])))
    let start = try #require(W.nwsDate("2026-11-04T12:00:00Z"))
    #expect(spans == [W.ThunderSpan(start: start, end: start + 3 * 3600, chance: 23)])
    #expect(W.nwsThunder(json(["properties": [:]])) == [])
    #expect(W.nwsThunder(Data("<html>500</html>".utf8)) == nil)
    #expect(W.nwsThunder(json(["status": 500])) == nil)
  }

  // The span is in UTC and the hours are in local time, so they have to meet
  // on the absolute time: 7 am EST is 12:00 UTC.
  @Test func withThunderMatchesLocalHoursToUtcSpans() throws {
    let hours = try #require(W.nwsHourly(json(["properties": ["periods": [
      nwsHour("2026-11-04T06:00:00-05:00", 40, 60),
      nwsHour("2026-11-04T07:00:00-05:00", 69, 60),
      nwsHour("2026-11-04T09:00:00-05:00", 69, 60),
      nwsHour("2026-11-04T10:00:00-05:00", 69, 60),
    ]]])))
    let start = try #require(W.nwsDate("2026-11-04T12:00:00+00:00"))
    let out = W.withThunder(hours, [W.ThunderSpan(start: start, end: start + 3 * 3600, chance: 23)])
    #expect(out.map(\.thunderChance) == [nil, 23, 23, nil])
    #expect(W.withThunder(hours, []) == hours)
  }

  @Test func thunderFlaggedByNwsTextOrIconAndOpenMeteoCode() throws {
    let rows = try #require(W.nwsHourly(json(["properties": ["periods": [
      nwsHour("2026-11-04T07:00:00-05:00", 69, 60).merging(["shortForecast": "Showers And Thunderstorms Likely"]) { $1 },
      nwsHour("2026-11-04T08:00:00-05:00", 69, 60).merging(
        ["icon": "https://api.weather.gov/icons/land/day/tsra,70?size=small"]) { $1 },
      nwsHour("2026-11-04T09:00:00-05:00", 69, 60).merging(["shortForecast": "Rain Showers Likely"]) { $1 },
    ]]])))
    #expect(rows.map(\.thunderForecast) == [true, true, false])

    let report = try #require(W.OpenMeteoReport.parse(json(["hourly": [
      "time": ["2026-10-04T00:00", "2026-10-04T01:00", "2026-10-04T02:00", "2026-10-04T03:00", "2026-10-04T04:00"],
      "weather_code": [95, 96, 99, 61, NSNull()],
    ]])))
    #expect(W.openMeteoHourly(report).map(\.thunderForecast) == [true, true, true, false, false])
  }

  @Test func openMeteoAsksForHourlyWeatherCodes() throws {
    let point = try #require(W.forecastPoint(latitude: 35, longitude: -85))
    #expect(W.openMeteoURL(point: point, forecastDays: 10).absoluteString.contains("dew_point_2m,weather_code&"))
  }

  @Test func thunderLevels() {
    func level(_ chance: Int?, named: Bool = false) -> W.ThunderLevel? {
      W.thunderLevel(W.Hour(date: "2026-11-04", hour: 0, pop: 90, tempF: nil, windMph: nil,
        thunderChance: chance, thunderForecast: named, source: .nws))
    }
    #expect(W.thunderLevel(nil) == nil)
    #expect(level(nil) == nil)
    #expect(level(0) == nil)
    #expect(level(14) == nil)
    #expect(level(15) == .slight)
    #expect(level(24) == .slight)
    #expect(level(25) == .chance)
    #expect(level(54) == .chance)
    #expect(level(55) == .likely)
    #expect(level(100) == .likely)
    #expect(level(nil, named: true) == .slight)
    #expect(level(3, named: true) == .slight)
    #expect(level(30, named: true) == .chance)
  }

  @Test func peakThunderHourAndLabel() {
    func storm(_ h: Int, _ chance: Int?, named: Bool = false) -> W.Hour {
      W.Hour(date: "2026-11-04", hour: h, pop: 90, tempF: nil, windMph: nil,
        thunderChance: chance, thunderForecast: named, source: .nws)
    }
    let slots: [W.Hour?] = [nil, storm(1, 5), storm(2, 20), storm(3, 30), storm(4, 30)]
    #expect(W.peakThunderHour(slots)?.hour == 3)
    #expect(W.peakThunderHour([nil, storm(1, 5)]) == nil)
    #expect(W.peakThunderHour([storm(1, nil, named: true), storm(2, 20)])?.hour == 2)
    #expect(W.peakThunderHour([storm(1, nil, named: true)])?.hour == 1)
    #expect(W.thunderLabel(storm(3, 30)) == "30%")
    #expect(W.thunderLabel(storm(1, nil, named: true)) == "possible")
    #expect(W.thunderLabel(storm(1, 5, named: true)) == "possible")
  }

  @Test func hourlyTempRange() {
    let slots: [W.Hour?] = [slot(temp: 50), nil, slot(temp: 68), slot(temp: nil)]
    #expect(W.hourlyTempRange(slots, imperial: true) == W.ValueRange(min: 50, max: 68, span: 18))
    #expect(W.hourlyTempRange(slots, imperial: false) == W.ValueRange(min: 10, max: 20, span: 10))
    #expect(W.hourlyTempRange([nil], imperial: true) == nil)
  }

  @Test func compass() {
    #expect(W.compassDegrees("N") == 0)
    #expect(W.compassDegrees("sw") == 225)
    #expect(W.compassDegrees("") == nil)
    #expect(W.compassName(44) == "NE")
    #expect(W.compassName(359) == "N")
    #expect(W.compassName(-90) == "W")
    #expect(W.compassName(nil) == "")
  }

  @Test func hourlyWindRangeFromZero() {
    #expect(W.hourlyWindRange([slot(wind: 5), slot(wind: 0), nil], imperial: true) == W.ValueRange(min: 0, max: 10, span: 10))
    #expect(W.hourlyWindRange([slot(wind: 25)], imperial: true) == W.ValueRange(min: 0, max: 25, span: 25))
    #expect(W.hourlyWindRange([slot(wind: 5)], imperial: false)?.max == 16)
    #expect(W.hourlyWindRange([nil, slot(wind: nil)], imperial: true) == nil)
    #expect(W.windValue(nil, imperial: true) == nil)
  }

  @Test func niceRange() {
    func r(_ a: Double, _ b: Double) -> W.ValueRange { W.ValueRange(min: a, max: b, span: b - a) }
    #expect(W.niceRange(r(57, 82))?.ticks == [50, 60, 70, 80, 90])
    #expect(W.niceRange(r(64, 79))?.ticks == [60, 65, 70, 75, 80])
    #expect(W.niceRange(r(68, 70))?.ticks == [68, 69, 70])
    #expect(W.niceRange(r(0, 10))?.ticks == [0, 5, 10])
    #expect(W.niceRange(r(0, 23))?.ticks == [0, 10, 20, 30])
    #expect(W.niceRange(r(-3, 4))?.ticks == [-4, -2, 0, 2, 4])
    #expect(W.niceRange(r(70, 70)) == W.ValueRange(min: 70, max: 71, span: 1, ticks: [70, 71]))
    #expect(W.niceRange(nil) == nil)
  }

  @Test func labels() {
    #expect(W.hourLabel(0) == "12 AM")
    #expect(W.hourLabel(12) == "12 PM")
    #expect(W.hourLabel(15) == "3 PM")
    #expect(W.clockFromStamp("2026-10-04T07:37") == "7:37 AM")
    #expect(W.clockFromStamp("2026-10-04T19:19") == "7:19 PM")
    #expect(W.clockFromStamp("") == "")
  }

  @Test func dayExtrasAndLabels() throws {
    let report = try #require(W.OpenMeteoReport.parse(json(["daily": [
      "time": ["2026-10-04", "2026-10-05"],
      "precipitation_sum": [12.9, 0],
      "uv_index_max": [2.2, 5.9],
      "wind_speed_10m_max": [13.4, 21.2],
      "wind_gusts_10m_max": [26.6, 37.4],
      "sunrise": ["2026-10-04T07:37", "2026-10-05T07:38"],
      "sunset": ["2026-10-04T19:19", "2026-10-05T19:18"],
    ]])))
    let today = W.openMeteoDayExtras(report, date: "2026-10-04")
    #expect(today?.sunrise == "7:37 AM")
    #expect(today?.sunset == "7:19 PM")
    #expect(W.precipAmountLabel(today, imperial: true) == "0.51 in")
    #expect(W.precipAmountLabel(today, imperial: false) == "13 mm")
    let tomorrow = W.openMeteoDayExtras(report, date: "2026-10-05")
    #expect(W.precipAmountLabel(tomorrow, imperial: true) == "0 in")
    #expect(W.uvLabel(today) == "2 · Low")
    #expect(W.uvLabel(tomorrow) == "6 · High")
    #expect(W.openMeteoDayExtras(report, date: "2026-10-09") == nil)

    // Hourly NWS wind beats the daily max; gusts come along when stronger.
    #expect(W.windLabel([slot(wind: 12), nil, slot(wind: 7)], extras: today, imperial: true) == "12 mph, gusts 17")
    #expect(W.windLabel([], extras: today, imperial: true) == "8 mph, gusts 17")
    #expect(W.windLabel([], extras: nil, imperial: true) == "")
  }

  @Test func humidityAtHottestHourDewPointPeakFrom10To3() {
    func muggy(_ h: Int, _ temp: Double?, _ rh: Double?, _ dew: Double?) -> W.Hour {
      W.Hour(date: "2026-10-04", hour: h, pop: 0, tempF: temp, windMph: 0, humidity: rh, dewPointF: dew, source: .nws)
    }
    var slots = [W.Hour?](repeating: nil, count: 24)
    slots[6] = muggy(6, 70, 98, 72)    // dawn is outside the window
    slots[10] = muggy(10, 78, 71, 66)
    slots[13] = muggy(13, 86, 55, 68.6)
    slots[14] = muggy(14, 86, 52, 67)  // ties the hottest; the earlier hour wins
    slots[15] = muggy(15, 90, nil, nil) // hottest, but no humidity
    slots[16] = muggy(16, 95, 90, 75)  // and the evening is outside too
    #expect(W.humidityLabel(slots) == "55%")
    #expect(W.dewPointLabel(slots, imperial: true) == "69°")
    #expect(W.dewPointLabel(slots, imperial: false) == "20°")
    #expect(W.humidityLabel([slots[6], slots[16]]) == "")
    #expect(W.dewPointLabel([], imperial: true) == "")
  }

  @Test func nwsForecastDaysKeepNarratives() throws {
    let days = try #require(W.nwsForecastDays(json(["properties": ["periods": [
      ["name": "Today", "startTime": "2026-10-04T08:00:00-04:00", "isDaytime": true, "temperature": 79, "temperatureUnit": "F",
       "icon": "https://api.weather.gov/icons/land/day/tsra,70", "shortForecast": "Showers", "detailedForecast": "Rain likely."],
      ["name": "Tonight", "startTime": "2026-10-04T18:00:00-04:00", "isDaytime": false, "temperature": 64, "temperatureUnit": "F",
       "icon": "https://api.weather.gov/icons/land/night/sct", "shortForecast": "Partly Cloudy", "detailedForecast": "Clearing."],
    ]]])))
    #expect(days[0].nwsDayText?.name == "Today")
    #expect(days[0].nwsDayText?.detailedForecast == "Rain likely.")
    #expect(days[0].nwsNightText?.shortForecast == "Partly Cloudy")
    #expect(days[0].maxtempF == 79)
    #expect(days[0].mintempF == 64)
    #expect(days[0].nwsIconCode == "tsra")
  }

  @Test func eachDayRowCarriesPrecipChance() throws {
    let days = try #require(W.nwsForecastDays(json(["properties": ["periods": [
      ["name": "Today", "startTime": "2026-10-04T08:00:00-04:00", "isDaytime": true, "temperature": 79, "temperatureUnit": "F",
       "icon": "https://api.weather.gov/icons/land/day/sct", "probabilityOfPrecipitation": ["value": 20]],
      ["name": "Tonight", "startTime": "2026-10-04T18:00:00-04:00", "isDaytime": false, "temperature": 64, "temperatureUnit": "F",
       "icon": "https://api.weather.gov/icons/land/night/tsra,60", "probabilityOfPrecipitation": ["value": 60]],
      ["name": "Monday", "startTime": "2026-10-05T06:00:00-04:00", "isDaytime": true, "temperature": 75, "temperatureUnit": "F",
       "icon": "https://api.weather.gov/icons/land/day/few", "probabilityOfPrecipitation": ["value": NSNull()]],
    ]]])))
    // The row spans day and night, so tonight's storms count.
    #expect(W.dayPrecipChance(days[0]) == 60)
    #expect(W.precipChanceLabel(days[0]) == "60%")
    // NWS's null chance is "none worth mentioning".
    #expect(W.dayPrecipChance(days[1]) == 0)
    #expect(W.precipChanceLabel(days[1]) == "")

    let om = try #require(W.OpenMeteoReport.parse(json(["daily": [
      "time": ["2026-10-04", "2026-10-05", "2026-10-06"],
      "precipitation_probability_max": [90, 35, 6],
    ]])))
    #expect(W.openMeteoForecastDays(om, today: "2026-10-04", limit: 3).map(W.precipChanceLabel) == ["35%", ""])
    #expect(W.precipChanceLabel(nil) == "")
  }

  @Test func eveningForecastOpensOnTonight() throws {
    let days = try #require(W.nwsForecastDays(json(["properties": ["periods": [
      ["name": "Tonight", "startTime": "2026-10-04T18:00:00-04:00", "isDaytime": false, "temperature": 60, "temperatureUnit": "F",
       "icon": "https://api.weather.gov/icons/land/night/skc"],
      ["name": "Monday", "startTime": "2026-10-05T06:00:00-04:00", "isDaytime": true, "temperature": 75, "temperatureUnit": "F",
       "icon": "https://api.weather.gov/icons/land/day/few"],
    ]]])))
    #expect(days.count == 2)
    #expect(days[0].date == "2026-10-04")
    #expect(days[0].maxtempF == nil)
    #expect(days[0].mintempF == 60)
    #expect(days[0].nwsNight)
    #expect(W.dayIcon(days[0]) == "moon.stars.fill")
    // The last daytime period has no night: it borrows Open-Meteo's low.
    let fb = W.withMissingTemps(days[1], from: { var d = W.Day(date: "2026-10-05"); d.mintempF = 55; return d }())
    #expect(fb.mintempF == 55)
    #expect(fb.maxtempF == 75)
  }

  @Test func forecastRowsTodayThenNwsThenOpenMeteo() throws {
    let om = try #require(W.OpenMeteoReport.parse(json(["daily": [
      "time": ["2026-10-04", "2026-10-05", "2026-10-06", "2026-10-07"],
      "temperature_2m_max": [20, 21, 22, 23], "temperature_2m_min": [10, 11, 12, 13],
      "weather_code": [0, 3, 61, 95],
    ]])))
    var nws = W.Day(date: "2026-10-05"); nws.maxtempF = 80; nws.nwsIconCode = "rain"
    let rows = W.buildForecastRows(om, today: "2026-10-04", limit: 4, nwsDays: [nws])
    #expect(rows.map(\.date) == ["2026-10-04", "2026-10-05", "2026-10-06", "2026-10-07"])
    #expect(rows[0].openMeteoWeatherCode == 0)
    #expect(rows[1].maxtempF == 80)
    #expect(rows[1].mintempF == 52) // borrowed: 11 °C
    #expect(W.dayIcon(rows[1]) == "cloud.rain.fill")
    #expect(W.dayIcon(rows[3]) == "cloud.bolt.rain.fill")
    #expect(W.buildForecastRows(om, today: "2026-10-04", limit: 1, nwsDays: []).count == 1)
  }

  @Test func rowChanceComesFromItsHours() throws {
    let om = try #require(W.OpenMeteoReport.parse(json(["daily": [
      "time": ["2026-10-04", "2026-10-05", "2026-10-06"],
      "precipitation_probability_max": [6, 96, 40],
    ]])))
    // Tonight's 80% is rain due before dawn tomorrow.
    var tonight = W.Day(date: "2026-10-04"); tonight.precipChance = 80
    var monday = W.Day(date: "2026-10-05"); monday.precipChance = 97
    let omHours = (0..<24).map { hour("2026-10-04", $0, $0 == 17 ? 2 : 0, .openMeteo) }
      + (0..<24).map { hour("2026-10-05", $0, $0 == 5 ? 96 : 50, .openMeteo) }
    let nwsHours = (18..<24).map { hour("2026-10-04", $0, $0 - 16, .nws) }
      + (0..<12).map { hour("2026-10-05", $0, $0 == 5 ? 80 : 30, .nws) }

    let today = W.withHourlyPrecipChance(tonight, nws: nwsHours, openMeteo: omHours)
    #expect(today.precipChance == 7)
    #expect(W.precipChanceLabel(today) == "")
    #expect(W.withHourlyPrecipChance(monday, nws: nwsHours, openMeteo: omHours).precipChance == 80)
    // Hours that don't cover the day leave the daily figure alone.
    #expect(W.withHourlyPrecipChance(tonight, nws: nwsHours, openMeteo: []).precipChance == 80)
    var dry = W.Day(date: "2026-10-04"); dry.precipChance = 30
    #expect(W.withHourlyPrecipChance(dry, nws: [], openMeteo: (0..<24).map { hour("2026-10-04", $0, 0, .openMeteo) })
      .precipChance == 0)

    // Built rows use the report's hours too; a day past them keeps its daily max.
    let omWithHours = try #require(W.OpenMeteoReport.parse(json([
      "daily": ["time": ["2026-10-04", "2026-10-05", "2026-10-06"], "precipitation_probability_max": [6, 96, 40]],
      "hourly": ["time": omHours.map { "\($0.date)T\(String(format: "%02d", $0.hour)):00" },
                 "precipitation_probability": omHours.map { $0.pop! }],
    ])))
    let rows = W.buildForecastRows(omWithHours, today: "2026-10-04", limit: 3, nwsDays: [tonight, monday], nwsHours: nwsHours)
    #expect(rows.map(\.precipChance) == [7, 80, 40])
    #expect(W.buildTodayForecast(omWithHours, today: "2026-10-04", nwsDays: [tonight], nwsHours: nwsHours)?.precipChance == 7)
    #expect(W.buildForecastRows(om, today: "2026-10-04", limit: 3, nwsDays: [tonight, monday]).map(\.precipChance) == [80, 97, 40])
  }

  @Test func rowIconComesFromItsHours() {
    func nwsIcon(_ date: String, _ h: Int, _ code: String, night: Bool) -> W.Hour {
      W.Hour(date: date, hour: h, pop: 0, tempF: 60, windMph: 3, nwsIconCode: code, nwsNight: night, source: .nws)
    }
    // Tonight's period icon is storms, but they arrive after midnight.
    var tonight = W.Day(date: "2026-10-04"); tonight.nwsIconCode = "tsra"; tonight.nwsNight = true
    let hours = (19..<24).map { nwsIcon("2026-10-04", $0, "ovc", night: true) }
      + (0..<6).map { nwsIcon("2026-10-05", $0, $0 < 4 ? "ovc" : "tsra", night: true) }
    let today = W.withHourlyIcon(tonight, nws: hours)
    #expect(today.nwsIconCode == "ovc")
    #expect(today.nwsNight)
    #expect(W.dayIcon(today) == "cloud.fill")

    // A daytime hour left makes it a day icon; rain in any hour beats sky cover.
    var monday = W.Day(date: "2026-10-05"); monday.nwsIconCode = "skc"
    func day(_ code: (Int) -> String) -> [W.Hour] {
      (0..<24).map { nwsIcon("2026-10-05", $0, code($0), night: $0 < 6 || $0 >= 18) }
    }
    let full = day { $0 == 2 ? "rain_showers" : "few" }
    let wet = W.withHourlyIcon(monday, nws: full)
    #expect(wet.nwsIconCode == "rain_showers")
    #expect(!wet.nwsNight)

    // The commonest wet hour wins: a stormy hour doesn't outvote the showers.
    #expect(W.withHourlyIcon(monday, nws: day { $0 < 2 ? "tsra" : $0 < 20 ? "rain_showers" : "sct" }).nwsIconCode
      == "rain_showers")
    // Sky is the daytime majority, so a cloudy night doesn't cloud the day.
    #expect(W.withHourlyIcon(monday, nws: day { $0 < 9 ? "sct" : "few" }).nwsIconCode == "few")
    #expect(W.withHourlyIcon(monday, nws: day { $0 < 9 || $0 >= 18 ? "few" : "sct" }).nwsIconCode == "sct")
    // A tie goes to the cloudier sky; fog shows only when it's all there is.
    #expect(W.withHourlyIcon(monday, nws: day { $0 < 12 ? "skc" : "bkn" }).nwsIconCode == "bkn")
    #expect(W.withHourlyIcon(monday, nws: day { $0 < 16 ? "fog" : "skc" }).nwsIconCode == "skc")
    #expect(W.withHourlyIcon(monday, nws: day { _ in "fog" }).nwsIconCode == "fog")

    // Hours that stop before 11 pm, and Open-Meteo rows, keep their icon.
    #expect(W.withHourlyIcon(monday, nws: hours).nwsIconCode == "skc")
    var om = W.Day(date: "2026-10-05"); om.openMeteoWeatherCode = 0
    #expect(W.withHourlyIcon(om, nws: full).nwsIconCode == nil)
  }

  @Test func iconCodePicksDominantCondition() {
    #expect(W.nwsIconCode("https://api.weather.gov/icons/land/day/rain_showers,20/tsra_hi,60?size=medium") == "tsra_hi")
    #expect(W.nwsIconCode("https://api.weather.gov/icons/land/day/fog/skc") == "skc")
    #expect(W.nwsIconCode("") == "")
  }

  @Test func forecastPointAndRound() {
    #expect(W.forecastPoint(latitude: 33.74901, longitude: -84.38798)?.key == "33.749,-84.388")
    #expect(W.jsRound(2.5) == 3)
    #expect(W.jsRound(-2.5) == -2)
  }

  @Test func currentConditions() throws {
    let om = try #require(W.OpenMeteoReport.parse(json(["current": [
      "temperature_2m": 21.4, "apparent_temperature": 20, "relative_humidity_2m": 55,
      "wind_speed_10m": 10, "weather_code": 2, "is_day": 0,
    ]])))
    let c = try #require(W.openMeteoCurrent(om))
    #expect(c.tempF == 71)
    #expect(c.tempC == 21)
    #expect(c.feelsLikeF == 68)
    #expect(c.windMph == 6)
    #expect(c.humidity == 55)
    #expect(W.currentIcon(c) == "cloud.moon.fill")
  }

  @Test func geocoding() {
    let places = W.parseGeocodingResults(json(["results": [
      ["name": "Paris", "latitude": 48.85, "longitude": 2.35, "admin1": "Île-de-France", "country": "France"],
      ["name": "Nowhere"],
    ]]))
    #expect(places == [W.Place(name: "Paris", description: "Île-de-France, France", latitude: 48.85, longitude: 2.35)])
    #expect(W.parseGeocodingResults(Data("{}".utf8)).isEmpty)
  }

  @Test func geocodingPopulation() {
    let places = W.parseGeocodingResults(json(["results": [
      ["name": "Saint Augustine", "latitude": 29.89, "longitude": -81.31, "population": 12975],
    ]]))
    #expect(places.first?.population == 12975)
  }

  @Test func spelledOutQuery() {
    #expect(W.spelledOutQuery("St. Augustine, Florida") == "Saint Augustine, Florida")
    #expect(W.spelledOutQuery("st augustine fl") == "Saint augustine fl")
    #expect(W.spelledOutQuery("Ft Lauderdale") == "Fort Lauderdale")
    #expect(W.spelledOutQuery("Mt. Pleasant") == "Mount Pleasant")
    #expect(W.spelledOutQuery("Ste. Genevieve") == "Sainte Genevieve")
    #expect(W.spelledOutQuery("Port St. Lucie") == "Port Saint Lucie")
    #expect(W.spelledOutQuery("Fort St. John, BC") == "Fort Saint John, BC")
    // Only whole words: "Stowe" and "Mtwara" aren't abbreviations.
    #expect(W.spelledOutQuery("Stowe") == nil)
    #expect(W.spelledOutQuery("Mtwara") == nil)
    #expect(W.spelledOutQuery("Saint Augustine") == nil)
  }

  @Test func mergePlacesByPopulation() {
    func p(_ name: String, _ lat: Double, _ pop: Int?) -> W.Place {
      W.Place(name: name, description: "", latitude: lat, longitude: 0, population: pop)
    }
    // "St. Louis" finds Missouri by its short name, and "Saint Louis" finds
    // Senegal: the bigger one leads either way.
    let typed = [p("St Louis", 1, 279_695), p("St. Louis", 2, nil)]
    let spelled = [p("Saint-Louis", 3, 254_171), p("Saint Louis", 4, 7_482), p("St Louis", 1, 279_695)]
    #expect(W.mergePlaces([typed, spelled]).map(\.latitude) == [1, 3, 4, 2])
    // Unknown populations keep their order, the typed query's first.
    let unknown = [p("a", 5, nil), p("b", 6, nil)]
    #expect(W.mergePlaces([unknown, [p("c", 7, nil)]]).map(\.latitude) == [5, 6, 7])
    #expect(W.mergePlaces([typed, spelled], limit: 2).count == 2)
  }

  @Test func unitPreference() {
    #expect(W.shouldUseImperial(unit: "F"))
    #expect(!W.shouldUseImperial(unit: "metric"))
    #expect(W.shouldUseImperial(unit: "", localeIdentifier: "en_US"))
    #expect(!W.shouldUseImperial(unit: "", localeIdentifier: "en_GB"))
  }

  /// WEATHER_FIXTURES=dir with hourly.json (NWS) and om.json (Open-Meteo).
  @Test func realPayloadsParse() throws {
    guard let dir = ProcessInfo.processInfo.environment["WEATHER_FIXTURES"] else { return }
    let nws = try #require(W.nwsHourly(Data(contentsOf: URL(fileURLWithPath: dir + "/hourly.json"))))
    let om = W.openMeteoHourly(W.OpenMeteoReport.parse(try Data(contentsOf: URL(fileURLWithPath: dir + "/om.json"))))
    #expect(nws.count > 100)
    #expect(om.count >= 24 * 8)
    let slots = W.hourlyForDay(nws[30].date, nws: nws, openMeteo: om)
    #expect(slots.allSatisfy { $0?.source == .nws })
    if let forecast = try? Data(contentsOf: URL(fileURLWithPath: dir + "/forecast.json")) {
      let days = try #require(W.nwsForecastDays(forecast))
      #expect(days.count >= 7)
    }
  }
}
