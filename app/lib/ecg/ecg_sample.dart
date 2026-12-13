// ============================================================================
// ecg_sample.dart - ECG sample representation + raw -> millivolt conversion.
// Everything downstream of this file (buffer, chart) works ONLY in mV.
// ============================================================================

/// Converts raw acquisition values into millivolts.
/// For the current protocol (version 1): mV = (raw - 32768) / 1000.
/// For a future BMD101 mapping, change ONLY this class (or the Arduino encoding).
class EcgConverter {
  final int zeroRaw;
  final double lsbMillivolts;
  const EcgConverter({this.zeroRaw = 32768, this.lsbMillivolts = 0.001});

  double toMillivolts(int raw) => (raw - zeroRaw) * lsbMillivolts;
}

/// A batch of consecutive ECG samples in mV, in time order, 250 Hz spacing.
class EcgSampleBatch {
  final List<double> millivolts;

  /// True if this batch was synthesised to fill a gap left by lost packets.
  final bool isGapFill;
  const EcgSampleBatch(this.millivolts, {this.isGapFill = false});
}
