// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellWeatherChoice: Equatable {
    struct Stored: Encodable {
        let city: String?
        let latitude: Double?
        let longitude: Double?
        let units: String
        let refresh: Double
    }

    var city = ""
    var coordinates = false
    var latitude = 0.0
    var longitude = 0.0
    var fahrenheit = false
    var refreshMinutes = 15.0

    init(_ location: ShellWeatherLocation?) {
        guard let location else { return }
        switch location.place {
        case let .city(name): city = name
        case let .coordinates(lat, lon):
            coordinates = true
            latitude = lat
            longitude = lon
        }
        fahrenheit = location.fahrenheit
        refreshMinutes = Double(location.refresh.components.seconds) / 60
    }

    var valid: Bool {
        coordinates
            ? latitude.isFinite && longitude.isFinite && (-90 ... 90).contains(latitude)
            && (-180 ... 180).contains(longitude)
            : !city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var stored: Stored {
        Stored(
            city: coordinates ? nil : city.trimmingCharacters(in: .whitespacesAndNewlines),
            latitude: coordinates ? latitude : nil,
            longitude: coordinates ? longitude : nil,
            units: fahrenheit ? "fahrenheit" : "celsius",
            refresh: refreshMinutes
        )
    }
}
