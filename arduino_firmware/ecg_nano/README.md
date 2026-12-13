# ECG-Nano (Arduino Nano 33 BLE) - BMD101 / simulated ECG over BLE

## Files
| File | Role |
|------|------|
| `ecg_nano.ino` | main loop: service source -> BLE.poll -> send packets |
| `ecg_source.h` | **source switch**: `#define ECG_SOURCE_BMD101 1` (real) or `0` (simulation) |
| `ecg_source_bmd101.h` | BMD101 UART parser, uV conversion, 512 -> 250 Hz resampler |
| `ecg_source_sim.h` | prerecorded beat at 250 Hz (unchanged behaviour) |
| `ecg_filter.h` | **moving-average smoothing** (`ECG_FILTER_ENABLE`, `ECG_FILTER_TAPS`) |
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
  -> moving average, N taps @ 250 Hz        (ecg_filter.h)
  -> FIFO -> 10 samples/packet -> BLE notification (~25/s)
```
Range check: the full int16 span is about +-4.7 mV, which fits the protocol's +-32 mV range.

## Moving-average filter (`ecg_filter.h`)
`#define ECG_FILTER_TAPS 3` (default) and `#define ECG_FILTER_ENABLE 1`. Applies to both the BMD101 and the simulation.

The BMD101 datasheet lists a built-in 0.5-100 Hz band-pass and a 50/60 Hz notch of at least -60 dB, so mains
hum and baseline drift are already handled in hardware. This filter only smooths residual broadband noise;
use the smallest N that looks clean.

| N | -3 dB | 50 Hz hum left | R-peak kept (sim beat) |
|---|-------|----------------|------------------------|
| off | - | 91 % | 100 % |
| **3** | ~37 Hz | 50 % | 95 % |
| 5 | ~22 Hz | ~0 % (exact null) | 87 % |
| 7 | ~16 Hz | 21 % | 76 % |

Measured on the host with a synthetic 10 Hz + 50 Hz signal and the simulated beat (no chip notch in that test).
It lowers the R-peak and softens sharp edges; the larger N, the more.
Delay is (N-1)/2 samples (8 ms for N = 5). Set `ECG_FILTER_ENABLE 0` to stream unfiltered data.

## Verify
Serial Monitor @115200, one line per second:
```
connected=1 seq=... sent=... failed=0 fifo=0..9 overflow=0 | raw/s=512 out/s=250 goodPkt=... badPkt=0 HR=.. SQ=0
```
- `raw/s` about 512 and `out/s` about 250: the sensor link and resampler work.
- `badPkt` rising: UART overruns or wiring noise (see below).
- `SQ`: the datasheet (Table 1) says "0 = sensor off, 200 = sensor on", but NeuroSky's ThinkGear convention
  (and your original sketch comment) is the opposite. **Test it:** note SQ with the electrodes attached to a
  person and with them unplugged; whichever value appears with a clean trace means "on".
  HR is the BMD101's own estimate (datasheet range 24-200 bpm).
- `fifo` stays small and `overflow=0`: BLE keeps up with the sensor.

## Serial plot of the streamed ECG (`ECG_SERIAL_PLOT` in `ecg_nano.ino`)
`#define ECG_SERIAL_PLOT 1` prints every sample that was successfully sent to the phone as `ECG_mV:<value>`
(mV, same conversion as the app), one per line. Open **Tools > Serial Plotter @115200** to see the live trace.
Output is generated only while a central is connected, and the text debug lines are muted so they do not
disturb the plot. Set it to `0` to get the normal text status output back.

## Notes / limitations
- **Calibration:** gain = 128 is in the datasheet; the 18.3 factor is from NeuroSky's support article, which also quotes about +-5 %, so mV amplitudes are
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
