# ECG-Nano (Arduino Nano 33 BLE) - BMD101 / simulated ECG over BLE

## Files
| File | Role |
|------|------|
| `ecg_nano.ino` | main loop: service source -> BLE.poll -> send packets |
| `ecg_source.h` | **source switch**: `#define ECG_SOURCE_BMD101 1` (real) or `0` (simulation) |
| `ecg_source_bmd101.h` | BMD101 UART parser, uV conversion, 512 -> 250 Hz resampler |
| `ecg_source_sim.h` | prerecorded beat at 250 Hz (unchanged behaviour) |
| `ecg_fifo.h` | 512-sample FIFO between source and BLE |
| `ecg_ble.h` | BLE service + packet builder (unchanged) |
| `ecg_protocol.h` | UUIDs and packet layout (unchanged - Flutter app needs no change) |

## Wiring (BMD101 / ECG 4 Click, 3.3 V)
| ECG 4 Click | Nano 33 BLE |
|-------------|-------------|
| TX | D1 (Serial1 RX) |
| RX | D0 (Serial1 TX), not used |
| CS | D10 |
| RST | D9 |
| 3V3 / GND | 3V3 / GND |

Same pins and 57600 baud as your standalone test sketch.

## Data path
```
BMD101 --57600 baud--> parser (AA AA len payload ~sum) --> raw int16 @ 512 Hz
  -> microvolts = raw * 18.3 / 128          (NeuroSky BMD10x ECG formula)
  -> area-averaging resampler 512 -> 250 Hz (low-pass + decimate, no aliasing)
  -> uint16 = 32768 + uV                    (protocol encoding, 1 LSB = 1 uV)
  -> FIFO -> 10 samples/packet -> BLE notification (~25/s)
```
Range check: the full int16 span is about +-4.7 mV, which fits the protocol's +-32 mV range.

## Verify
Serial Monitor @115200, one line per second:
```
connected=1 seq=... sent=... failed=0 fifo=0..9 overflow=0 | raw/s=512 out/s=250 goodPkt=... badPkt=0 HR=.. SQ=0
```
- `raw/s` about 512 and `out/s` about 250: the sensor link and resampler work.
- `badPkt` rising: UART overruns or wiring noise (see below).
- `SQ=200`: electrodes off. SQ=0 is good contact. HR is the BMD101's own estimate.
- `fifo` stays small and `overflow=0`: BLE keeps up with the sensor.

## Notes / limitations
- **Calibration:** NeuroSky quotes the gain as accurate to about +-5 %, so mV amplitudes are
  approximate. Timing and morphology are reliable. For calibrated amplitude, inject a known signal and
  adjust `BMD101_UV_PER_COUNT` in `ecg_source_bmd101.h`.
- **Signal quality / HR are not sent over BLE** (the packet format is unchanged); they only appear on Serial.
  If you later want them in the app, bump `ECG_PROTOCOL_VERSION` and add fields in both
  `ecg_protocol.h` and `ecg_protocol.dart`.
- **UART overruns:** `loop()` drains Serial1 before and after `BLE.poll()` and never uses long delays.
  If `badPkt` keeps rising while connected, raise the Serial1 RX buffer size in the core, or shorten the
  BLE connection interval.
- **Latency:** about 10 samples per packet (40 ms) plus the app's 30-sample jitter cushion (120 ms).
- **Switch back to the simulation:** set `ECG_SOURCE_BMD101` to `0` in `ecg_source.h`.
- This is a visualization prototype, not a medical device.

## BLE protocol (unchanged)
Service `9f1c0001-5a3e-4c1b-8d52-3b7a1e0c0001`, ECG characteristic (Read + Notify)
`9f1c0002-5a3e-4c1b-8d52-3b7a1e0c0001`. Packet, little-endian:
`0xEC | 0x01 | seq uint16 | count N | N x uint16`, 250 Hz, `mV = (raw - 32768) / 1000`.
Full documentation is in `ecg_protocol.h`.
