import DesignSystem
import SwiftUI

/// Sheet that shows the plates per side for a weight on a bar.
struct PlateCalculatorView: View {
    let unit: WeightUnit

    @Environment(\.dismiss) private var dismiss
    @State private var target: Double?
    @State private var bar: Double

    init(unit: WeightUnit, weightKg: Double?) {
        self.unit = unit
        _target = State(initialValue: weightKg.map { unit.display(kilograms: $0) })
        _bar = State(initialValue: PlateCalculator.barChoices(unit).first ?? 20)
    }

    private var result: PlateCalculator.Result? {
        target.flatMap { PlateCalculator.plates(target: $0, bar: bar, available: PlateCalculator.standardPlates(unit)) }
    }

    var body: some View {
        Form {
            Section("Weight on the bar") {
                HStack {
                    TextField("Total weight", value: $target, format: .number)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("plates.target")
                    Text(unit.symbol).foregroundStyle(Palette.textSecondary)
                }
                Picker("Bar", selection: $bar) {
                    ForEach(PlateCalculator.barChoices(unit), id: \.self) { choice in
                        Text("\(TrainFormat.plate(choice)) \(unit.symbol)").tag(choice)
                    }
                }
            }
            Section("Each side") {
                if let result {
                    Text(result.perSide.isEmpty ? "No plates: the bar alone." : PlateCalculator.describe(result.perSide))
                        .font(.title3.monospacedDigit())
                        .accessibilityIdentifier("plates.result")
                    if result.shortfall > 0 {
                        Text("That makes \(TrainFormat.plate(result.loadedWeight)) \(unit.symbol). "
                            + "The last \(TrainFormat.plate(result.shortfall)) \(unit.symbol) needs smaller plates.")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text(target == nil ? "Enter a weight." : "That is lighter than the bar.")
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        }
        .navigationTitle("Plate calculator")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
    }
}
