import Foundation

/// 内置工具：单位换算。覆盖长度、重量、温度，以及货币换算（走实时汇率）。
struct UnitConvertTool: BuiltinTool {
    let name = "unit_convert"
    var displayName: String { L("单位换算") }
    let defaultsKey = "tools.unit_convert"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("当需要进行单位换算时调用。支持长度（m/km/cm/mm/mi/yd/ft/in）、重量（g/kg/mg/t/lb/oz）、温度（c/f/k），以及常见货币代码（如 USD/CNY/EUR/JPY）之间的换算。",
                                 "Call this tool to convert units. Supports length (m/km/cm/mm/mi/yd/ft/in), weight (g/kg/mg/t/lb/oz), temperature (c/f/k), and common currency codes (e.g., USD/CNY/EUR/JPY)."),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "value": .object([
                        "type": .string("number"),
                        "description": .string("要换算的数值")
                    ]),
                    "from": .object([
                        "type": .string("string"),
                        "description": .string("源单位或货币代码，如 km、lb、c、USD")
                    ]),
                    "to": .object([
                        "type": .string("string"),
                        "description": .string("目标单位或货币代码，如 mi、kg、f、CNY")
                    ])
                ]),
                "required": .array([.string("value"), .string("from"), .string("to")])
            ])
        )
    }

    /// 长度换算（基准：米）
    private static let lengthFactors: [String: Double] = [
        "m": 1, "meter": 1, "meters": 1,
        "km": 1000, "kilometer": 1000, "kilometers": 1000,
        "cm": 0.01, "centimeter": 0.01, "centimeters": 0.01,
        "mm": 0.001, "millimeter": 0.001, "millimeters": 0.001,
        "mi": 1609.344, "mile": 1609.344, "miles": 1609.344,
        "yd": 0.9144, "yard": 0.9144, "yards": 0.9144,
        "ft": 0.3048, "foot": 0.3048, "feet": 0.3048,
        "in": 0.0254, "inch": 0.0254, "inches": 0.0254
    ]

    /// 重量换算（基准：克）
    private static let weightFactors: [String: Double] = [
        "g": 1, "gram": 1, "grams": 1,
        "kg": 1000, "kilogram": 1000, "kilograms": 1000,
        "mg": 0.001, "milligram": 0.001, "milligrams": 0.001,
        "t": 1_000_000, "ton": 1_000_000, "tons": 1_000_000,
        "tonne": 1_000_000, "tonnes": 1_000_000,
        "lb": 453.59237, "lbs": 453.59237, "pound": 453.59237, "pounds": 453.59237,
        "oz": 28.349523125, "ounce": 28.349523125, "ounces": 28.349523125
    ]

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        guard let value = ToolArguments.double(arguments, "value") else {
            return toolText("换算失败：数值参数无效", "Conversion failed: invalid value")
        }
        guard let fromRaw = ToolArguments.string(arguments, "from"),
              let toRaw = ToolArguments.string(arguments, "to") else {
            return toolText("换算失败：缺少单位参数", "Conversion failed: missing unit")
        }
        let from = fromRaw.lowercased()
        let to = toRaw.lowercased()

        if let result = Self.convertLinear(value, from: from, to: to, table: Self.lengthFactors) {
            return String(format: toolText("换算结果：%@ %@ = %@ %@", "Result: %@ %@ = %@ %@"), Self.format(value), fromRaw, Self.format(result), toRaw)
        }
        if let result = Self.convertLinear(value, from: from, to: to, table: Self.weightFactors) {
            return String(format: toolText("换算结果：%@ %@ = %@ %@", "Result: %@ %@ = %@ %@"), Self.format(value), fromRaw, Self.format(result), toRaw)
        }
        if let result = Self.convertTemperature(value, from: from, to: to) {
            return String(format: toolText("换算结果：%@ %@ = %@ %@", "Result: %@ %@ = %@ %@"), Self.format(value), fromRaw, Self.format(result), toRaw)
        }
        if Self.isCurrencyCode(from), Self.isCurrencyCode(to) {
            return await Self.convertCurrency(value, from: fromRaw, to: toRaw)
        }
        return String(format: toolText("换算失败：不支持的单位 %@ → %@", "Conversion failed: unsupported units %@ → %@"), fromRaw, toRaw)
    }

    /// 同表内线性换算：统一换算到基准再换出
    private static func convertLinear(_ value: Double,
                                      from: String,
                                      to: String,
                                      table: [String: Double]) -> Double? {
        guard let fromFactor = table[from], let toFactor = table[to] else { return nil }
        return value * fromFactor / toFactor
    }

    /// 温度换算：先转摄氏再转目标
    private static func convertTemperature(_ value: Double, from: String, to: String) -> Double? {
        guard let celsius = toCelsius(value, unit: from) else { return nil }
        switch to {
        case "c", "celsius":
            return celsius
        case "f", "fahrenheit":
            return celsius * 9 / 5 + 32
        case "k", "kelvin":
            return celsius + 273.15
        default:
            return nil
        }
    }

    private static func toCelsius(_ value: Double, unit: String) -> Double? {
        switch unit {
        case "c", "celsius":
            return value
        case "f", "fahrenheit":
            return (value - 32) * 5 / 9
        case "k", "kelvin":
            return value - 273.15
        default:
            return nil
        }
    }

    /// 3 位字母且不属于长度/重量单位时按货币处理
    private static func isCurrencyCode(_ code: String) -> Bool {
        guard code.count == 3,
              code.allSatisfy({ $0.isLetter && $0.isASCII }),
              lengthFactors[code] == nil,
              weightFactors[code] == nil else {
            return false
        }
        return true
    }

    private static func convertCurrency(_ value: Double, from: String, to: String) async -> String {
        do {
            let result = try await ExchangeRateClient.shared.convert(amount: value,
                                                                     from: from,
                                                                     to: to)
            return String(format: toolText("换算结果：%@ %@ = %@ %@（汇率可能非实时）", "Result: %@ %@ = %@ %@ (rate may not be live)"), format(value), from.uppercased(), format(result), to.uppercased())
        } catch let error as ExchangeRateError {
            return String(format: toolText("换算失败：%@", "Conversion failed: %@"), error.errorDescription ?? L("未知错误"))
        } catch {
            return String(format: toolText("换算失败：%@", "Conversion failed: %@"), error.localizedDescription)
        }
    }

    /// 数值格式化：接近整数则输出整数，否则保留最多 6 位小数
    private static func format(_ value: Double) -> String {
        let rounded = (value * 1_000_000).rounded() / 1_000_000
        if rounded == rounded.rounded(), abs(rounded) < 9.2e18 {
            return String(Int64(rounded))
        }
        return String(rounded)
    }
}
