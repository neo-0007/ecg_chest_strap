// ============================================================================
// ecg_protocol.dart - BLE UUIDs + binary packet decoding.
// Mirrors ecg_nano/ecg_protocol.h on the Arduino. Keep both in sync.
//
// Packet (little-endian):
//   [0]    magic    0xEC
//   [1]    version  0x01
//   [2..3] sequence uint16, +1 per packet, wraps at 65535
//   [4]    count    N samples
//   [5..]  N x uint16 raw samples
// ============================================================================

const String kEcgDeviceName = 'ECG-Nano';
const String kEcgServiceUuid = '9f1c0001-5a3e-4c1b-8d52-3b7a1e0c0001';
const String kEcgDataCharUuid = '9f1c0002-5a3e-4c1b-8d52-3b7a1e0c0001';

const int kEcgMagic = 0xEC;
const int kEcgVersion = 0x01;
const int kEcgHeaderSize = 5;
const int kEcgSampleRateHz = 250;

/// A decoded packet: sequence number + raw (unconverted) samples.
class EcgPacket {
  final int sequence;
  final List<int> rawSamples;
  const EcgPacket(this.sequence, this.rawSamples);
}

class EcgPacketException implements Exception {
  final String message;
  EcgPacketException(this.message);
  @override
  String toString() => 'EcgPacketException: $message';
}

/// Decodes one BLE notification. Throws [EcgPacketException] if malformed.
EcgPacket decodeEcgPacket(List<int> data) {
  if (data.length < kEcgHeaderSize) {
    throw EcgPacketException('too short (${data.length} bytes)');
  }
  if (data[0] != kEcgMagic) {
    throw EcgPacketException('bad magic 0x${data[0].toRadixString(16)}');
  }
  if (data[1] != kEcgVersion) {
    throw EcgPacketException('unsupported version ${data[1]}');
  }
  final seq = data[2] | (data[3] << 8);
  final count = data[4];
  final expected = kEcgHeaderSize + 2 * count;
  if (count == 0 || data.length != expected) {
    throw EcgPacketException(
        'length ${data.length} != expected $expected for count=$count '
        '(ATT MTU too small? see README)');
  }
  final samples = List<int>.generate(
      count, (i) => data[kEcgHeaderSize + 2 * i] | (data[kEcgHeaderSize + 2 * i + 1] << 8),
      growable: false);
  return EcgPacket(seq, samples);
}

/// Tracks sequence numbers and reports gaps / out-of-order packets.
class SequenceTracker {
  int? _expected;
  int lost = 0;
  int outOfOrder = 0;

  void reset() {
    _expected = null;
  }

  /// Returns the number of packets missed immediately before this one
  /// (0 if none). Out-of-order / duplicate packets return -1 and should be dropped.
  int update(int seq) {
    final exp = _expected;
    if (exp == null) {
      _expected = (seq + 1) & 0xFFFF;
      return 0;
    }
    final gap = (seq - exp) & 0xFFFF;
    if (gap >= 0x8000) {
      // seq is "behind" what we expected: duplicate or reordered
      outOfOrder++;
      return -1;
    }
    lost += gap;
    _expected = (seq + 1) & 0xFFFF;
    return gap;
  }
}
