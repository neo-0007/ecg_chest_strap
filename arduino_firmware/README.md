# ECG-Nano (Arduino Nano 33 BLE) - simulated ECG over BLE

## Architecture
```
ecg_source.h   generateECGSample()  -> one uint16 sample (prerecorded beat, loops)
ecg_nano.ino   micros() scheduler   -> 250 Hz, packs 10 samples per packet
ecg_ble.h      ecgBleSendPacket()   -> binary BLE notification (~25/s)
ecg_protocol.h UUIDs + packet layout (single source of truth)
```

## UUIDs
- Device name: `ECG-Nano`
- Service: `9f1c0001-5a3e-4c1b-8d52-3b7a1e0c0001`
- ECG characteristic (Read + Notify): `9f1c0002-5a3e-4c1b-8d52-3b7a1e0c0001`

## Packet (little-endian)
| Byte | Field | Notes |
|------|-------|-------|
| 0 | magic | 0xEC |
| 1 | version | 0x01 |
| 2-3 | sequence | uint16, +1 per packet, wraps |
| 4 | count N | samples in packet (10) |
| 5.. | samples | N x uint16 LE; mV = (raw - 32768) / 1000 |

Default: 5 + 20 = 25 bytes, 25 packets/s, 250 samples/s.

## Build
1. Arduino IDE -> Boards Manager -> install **Arduino Mbed OS Nano Boards**.
2. Library Manager -> install **ArduinoBLE**.
3. Open `ecg_nano.ino` (folder name must stay `ecg_nano`), select *Arduino Nano 33 BLE*, upload.
4. Serial Monitor @115200 prints one status line per second.

## Test without Flutter (nRF Connect app / web)
1. Open nRF Connect (phone), scan, connect to `ECG-Nano`.
2. Open the service `9f1c0001-...`, tap the notify (triple-arrow) icon on `9f1c0002-...`.
3. You should see ~25 values/s starting with `EC 01 ..`. The 3rd/4th bytes increase by 1 each time.
4. Serial Monitor: `connected=1 sent=` grows by ~25 per second, `failed=0`.

## MTU note
Packets are 25 bytes. A default ATT MTU of 23 only carries 20 bytes. Chrome (BlueZ/Windows/macOS) and
Android normally negotiate a larger MTU, but if the Flutter app reports "malformed ... length" errors,
set `ECG_SAMPLES_PER_PACKET = 7` in `ecg_protocol.h` (19-byte packets, ~36 packets/s).

## Replacing the simulation with BMD101 (step 12)
Only `ecg_source.h` changes:
1. In `ecgSourceBegin()` initialise the BMD101 UART.
2. Replace the body of `generateECGSample()` with `readBMD101Sample()`: return the newest BMD101 value
   converted to microvolts, plus 32768, clamped to 0..65535.
3. The BMD101 outputs its own sample rate (512 Hz raw). Either resample/decimate to 250 Hz in the
   source, or change `ECG_SAMPLE_RATE_HZ` (here AND `kEcgSampleRateHz` in Flutter).
`ecg_ble.h`, the packet format, and the Flutter app stay unchanged.
