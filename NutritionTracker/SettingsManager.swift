import Foundation
import SwiftUI

enum MeasurementUnit: String, CaseIterable, Codable {
    case metric = "Metric"
    case imperial = "Imperial"
    
    var weightUnit: String {
        switch self {
        case .metric: return "g"
        case .imperial: return "oz"
        }
    }
    
    var volumeUnit: String {
        switch self {
        case .metric: return "ml"
        case .imperial: return "fl oz"
        }
    }

    // MARK: Body weight (stored in kg; the helpers above are for food)

    static let kilogramsPerPound = 0.45359237

    var bodyWeightUnit: String {
        switch self {
        case .metric: return "kg"
        case .imperial: return "lb"
        }
    }

    func bodyWeight(fromKg kg: Double) -> Double {
        self == .imperial ? kg / Self.kilogramsPerPound : kg
    }

    func kilograms(fromBodyWeight value: Double) -> Double {
        self == .imperial ? value * Self.kilogramsPerPound : value
    }

    /// Number only.
    func formatBodyWeight(kg: Double) -> String {
        String(format: "%.1f", bodyWeight(fromKg: kg))
    }

    func formatBodyWeightWithUnit(kg: Double) -> String {
        "\(formatBodyWeight(kg: kg)) \(bodyWeightUnit)"
    }
}

class SettingsManager: ObservableObject {
    static let shared = SettingsManager()
    
    @AppStorage("measurementUnit") var measurementUnit: MeasurementUnit = .metric
    @AppStorage("usdaAPIKey") var usdaAPIKey: String = ""
    @AppStorage("aiFeaturesEnabled") var aiFeaturesEnabled: Bool = true
    
    // Conversion helpers
    func gramsToOunces(_ grams: Double) -> Double {
        return grams * 0.035274
    }
    
    func ouncesToGrams(_ ounces: Double) -> Double {
        return ounces / 0.035274
    }
    
    func mlToFluidOunces(_ ml: Double) -> Double {
        return ml * 0.033814
    }
    
    func fluidOuncesToMl(_ flOz: Double) -> Double {
        return flOz / 0.033814
    }
    
    // Display weight in user's preferred unit (number only)
    func formatWeight(_ grams: Double) -> String {
        switch measurementUnit {
        case .metric:
            return String(format: "%.1f", grams)
        case .imperial:
            return String(format: "%.2f", gramsToOunces(grams))
        }
    }
    
    // Display weight with unit
    func formatWeightWithUnit(_ grams: Double) -> String {
        return "\(formatWeight(grams)) \(measurementUnit.weightUnit)"
    }
    
    // Display volume in user's preferred unit (number only)
    func formatVolume(_ ml: Double) -> String {
        switch measurementUnit {
        case .metric:
            return String(format: "%.0f", ml)
        case .imperial:
            return String(format: "%.1f", mlToFluidOunces(ml))
        }
    }
    
    // Display volume with unit
    func formatVolumeWithUnit(_ ml: Double) -> String {
        return "\(formatVolume(ml)) \(measurementUnit.volumeUnit)"
    }
    
    // Display body weight in user's preferred unit (number only)
    func formatBodyWeight(_ kg: Double) -> String {
        measurementUnit.formatBodyWeight(kg: kg)
    }

    // Display body weight with unit
    func formatBodyWeightWithUnit(_ kg: Double) -> String {
        measurementUnit.formatBodyWeightWithUnit(kg: kg)
    }

    // Format nutritional weights (carbs, protein). Macros are entered and labelled in grams
    // everywhere (as on nutrition labels), so they stay in grams regardless of unit system.
    func formatNutritionalWeight(_ grams: Double) -> String {
        return String(format: "%.1f", grams)
    }
    
    // Get the unit label for nutritional info
    var nutritionalWeightUnit: String {
        return "g"
    }
}
