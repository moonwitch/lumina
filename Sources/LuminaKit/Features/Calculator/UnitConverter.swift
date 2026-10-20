import Foundation

/// Converts phrases like `10 km to mi`, `72 f in c` or `3 gb to mb`.
enum UnitConverter {
    struct Result {
        let value: Double
        let unitName: String
    }

    static func convert(_ input: String) -> Result? {
        guard let groups = input.firstMatch(#"^\s*(-?\d*[.,]?\d+)\s*(.+?)\s+(?:to|in|as|into|=)\s+(.+?)\s*$"#),
              let number = groups[1], let fromName = groups[2], let toName = groups[3],
              let value = Double(number.replacingOccurrences(of: ",", with: ".")),
              let from = unit(named: fromName), let to = unit(named: toName),
              type(of: from.dimension) == type(of: to.dimension) else { return nil }
        let converted = Measurement(value: value, unit: from.dimension).converted(to: to.dimension).value
        return Result(value: converted, unitName: to.display)
    }

    private struct Entry {
        let dimension: Dimension
        let display: String
    }

    private static func unit(named name: String) -> Entry? {
        let key = name.lowercased().trimmingCharacters(in: .whitespaces)
        return table[key] ?? (key.hasSuffix("s") ? table[String(key.dropLast())] : nil)
    }

    private static let table: [String: Entry] = {
        let groups: [(Dimension, String, [String])] = [
            // Length
            (UnitLength.meters, "m", ["m", "meter", "metre"]),
            (UnitLength.kilometers, "km", ["km", "kilometer", "kilometre"]),
            (UnitLength.centimeters, "cm", ["cm", "centimeter", "centimetre"]),
            (UnitLength.millimeters, "mm", ["mm", "millimeter", "millimetre"]),
            (UnitLength.miles, "mi", ["mi", "mile"]),
            (UnitLength.feet, "ft", ["ft", "foot", "feet"]),
            (UnitLength.inches, "in", ["in", "inch", "inche", "\""]),
            (UnitLength.yards, "yd", ["yd", "yard"]),
            (UnitLength.nauticalMiles, "nmi", ["nmi", "nautical mile"]),
            // Mass
            (UnitMass.kilograms, "kg", ["kg", "kilo", "kilogram"]),
            (UnitMass.grams, "g", ["g", "gram"]),
            (UnitMass.milligrams, "mg", ["mg", "milligram"]),
            (UnitMass.pounds, "lb", ["lb", "lbs", "pound"]),
            (UnitMass.ounces, "oz", ["oz", "ounce"]),
            (UnitMass.stones, "st", ["st", "stone"]),
            (UnitMass.metricTons, "t", ["t", "ton", "tonne"]),
            // Temperature
            (UnitTemperature.celsius, "°C", ["c", "°c", "celsius", "degc"]),
            (UnitTemperature.fahrenheit, "°F", ["f", "°f", "fahrenheit", "degf"]),
            (UnitTemperature.kelvin, "K", ["k", "kelvin"]),
            // Volume
            (UnitVolume.liters, "L", ["l", "liter", "litre"]),
            (UnitVolume.milliliters, "mL", ["ml", "milliliter", "millilitre"]),
            (UnitVolume.gallons, "gal", ["gal", "gallon"]),
            (UnitVolume.quarts, "qt", ["qt", "quart"]),
            (UnitVolume.pints, "pt", ["pt", "pint"]),
            (UnitVolume.cups, "cups", ["cup"]),
            (UnitVolume.fluidOunces, "fl oz", ["floz", "fl oz", "fluid ounce"]),
            (UnitVolume.tablespoons, "tbsp", ["tbsp", "tablespoon"]),
            (UnitVolume.teaspoons, "tsp", ["tsp", "teaspoon"]),
            (UnitVolume.cubicMeters, "m³", ["m3", "m³", "cubic meter"]),
            // Speed
            (UnitSpeed.kilometersPerHour, "km/h", ["kmh", "km/h", "kph"]),
            (UnitSpeed.milesPerHour, "mph", ["mph"]),
            (UnitSpeed.metersPerSecond, "m/s", ["m/s", "mps"]),
            (UnitSpeed.knots, "kn", ["kn", "knot", "kt"]),
            // Area
            (UnitArea.squareMeters, "m²", ["m2", "m²", "sqm", "square meter"]),
            (UnitArea.squareKilometers, "km²", ["km2", "km²", "square kilometer"]),
            (UnitArea.squareFeet, "ft²", ["ft2", "ft²", "sqft", "square feet", "square foot"]),
            (UnitArea.acres, "ac", ["acre", "ac"]),
            (UnitArea.hectares, "ha", ["ha", "hectare"]),
            // Data
            (UnitInformationStorage.bytes, "B", ["b", "byte"]),
            (UnitInformationStorage.kilobytes, "KB", ["kb", "kilobyte"]),
            (UnitInformationStorage.megabytes, "MB", ["mb", "megabyte"]),
            (UnitInformationStorage.gigabytes, "GB", ["gb", "gigabyte"]),
            (UnitInformationStorage.terabytes, "TB", ["tb", "terabyte"]),
            (UnitInformationStorage.kibibytes, "KiB", ["kib"]),
            (UnitInformationStorage.mebibytes, "MiB", ["mib"]),
            (UnitInformationStorage.gibibytes, "GiB", ["gib"]),
            (UnitInformationStorage.bits, "bit", ["bit"]),
            // Duration
            (UnitDuration.seconds, "s", ["s", "sec", "second"]),
            (UnitDuration.minutes, "min", ["min", "minute"]),
            (UnitDuration.hours, "h", ["h", "hr", "hour"]),
            (UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400)), "days", ["d", "day"]),
            (UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800)), "weeks", ["wk", "week"]),
            // Energy
            (UnitEnergy.joules, "J", ["j", "joule"]),
            (UnitEnergy.kilojoules, "kJ", ["kj", "kilojoule"]),
            (UnitEnergy.calories, "cal", ["cal", "calorie"]),
            (UnitEnergy.kilocalories, "kcal", ["kcal", "kilocalorie"]),
            (UnitEnergy.kilowattHours, "kWh", ["kwh"]),
            // Pressure
            (UnitPressure.bars, "bar", ["bar"]),
            (UnitPressure.poundsForcePerSquareInch, "psi", ["psi"]),
            (UnitPressure.kilopascals, "kPa", ["kpa"]),
            (UnitPressure.hectopascals, "hPa", ["hpa"]),
            // Angle
            (UnitAngle.degrees, "°", ["deg", "degree", "°"]),
            (UnitAngle.radians, "rad", ["rad", "radian"]),
        ]
        var table: [String: Entry] = [:]
        for (dimension, display, names) in groups {
            for name in names { table[name] = Entry(dimension: dimension, display: display) }
        }
        return table
    }()
}
