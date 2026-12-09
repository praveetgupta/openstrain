import CoreModels
import DesignSystem
import Testing

@Suite struct RecoveryBandTests {
    @Test func everyBandHasALabelSoColourIsNeverTheOnlyCue() {
        #expect(RecoveryBand.allCases.map(\.label) == ["Green", "Yellow", "Red"])
    }
}
