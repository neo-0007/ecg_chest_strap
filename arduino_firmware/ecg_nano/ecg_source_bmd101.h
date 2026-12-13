// ============================================================================
//  ecg_source_bmd101.h  -  REAL ECG from the BMD101 (MikroE ECG 4 Click)
// ============================================================================
//  Data path:
//     BMD101 --UART 57600--> packet parser --> 512 Hz raw (int16)
//         --> convert to microvolts --> resample 512 Hz -> 250 Hz
//         --> uint16 (32768 = 0 mV, 1 LSB = 1 uV) --> ecgFifoPush()
//
//  The BMD101 delivers 512 samples/s on its own clock, so there is no micros()
//  pacing here: a sample is produced whenever enough bytes have arrived.
//  The BLE packet format and the Flutter app are unchanged.
//
//  WIRING (Arduino Nano 33 BLE, all 3.3 V):
//     ECG 4 Click TX  -> Nano D1 (Serial1 RX)
//     ECG 4 Click RX  -> Nano D0 (Serial1 TX)   (not used by this sketch)
//     ECG 4 Click CS  -> Nano D10     (held HIGH)
//     ECG 4 Click RST -> Nano D9
//     3.3V, GND common
// ============================================================================
#pragma once
#include <Arduino.h>
#include "ecg_protocol.h"
#include "ecg_fifo.h"
#include "ecg_filter.h"

// ---------------- Configuration ----------------
#define BMD101_PIN_CS    10          // active HIGH
#define BMD101_PIN_RST    9          // active LOW
static const unsigned long BMD101_BAUD       = 57600;
static const unsigned long PACKET_TIMEOUT_MS = 100;   // resync if a packet stalls
static const float BMD101_SAMPLE_RATE_HZ     = 512.0f;

// Conversion for BMD10x ECG raw values:   microvolts = raw * 18.3 / 128
//   - "128" = the chip's fixed gain (BMD101 datasheet, Table 4 note 3: "Gain = 128").
//   - "18.3" is NOT in the datasheet; it comes from NeuroSky's support article
//     "How to convert raw values to voltage" (also says gain may be off by ~+-5 %).
//   - Sanity check: datasheet input range 8 mVp-p / 0.143 uV per count = ~56 000
//     counts, i.e. most of the 16-bit span, so the constant is plausible.
// Absolute mV is therefore approximate; shape and timing are what this viewer shows.
static const float BMD101_UV_PER_COUNT = 18.3f / 128.0f;      // ~0.143 uV/count

// ---------------- Packet parser (from the tested standalone sketch) ----------------
enum Bmd101ParserState : uint8_t {
  BMD_WAIT_SYNC1, BMD_WAIT_SYNC2, BMD_WAIT_PLENGTH, BMD_READ_PAYLOAD, BMD_WAIT_CHECKSUM
};

static Bmd101ParserState bmdState = BMD_WAIT_SYNC1;
static uint8_t  bmdPLength = 0;
static uint8_t  bmdPayload[170];
static uint8_t  bmdPayloadIndex = 0;
static uint8_t  bmdChecksumSum = 0;
static unsigned long bmdLastByteMs = 0;

// Latest values + statistics (printed once per second, not per sample)
static uint8_t  bmdHeartRate = 0;
static uint8_t  bmdSignalQuality = 0;        // code 0x02 value - meaning: see README
static uint32_t bmdGoodPackets = 0, bmdBadPackets = 0, bmdRawSamples = 0, bmdOutSamples = 0;
static uint32_t bmdPrevRaw = 0, bmdPrevOut = 0;

// ---------------- 512 Hz -> 250 Hz resampler ----------------
// "Area averaging": every output sample is the average of the input signal over
// one output interval (512/250 = 2.048 input samples, fractional edges weighted).
// This is a low-pass + decimate in one step, so no aliasing artefacts and the
// QRS shape is preserved. It needs no buffer and no division per input sample.
static const float RS_STEP = BMD101_SAMPLE_RATE_HZ / (float)ECG_SAMPLE_RATE_HZ;  // 2.048
static float rsSum = 0.0f;       // weighted sum of input (uV) for the current output sample
static float rsWeight = 0.0f;    // how much of RS_STEP has been filled so far

static void bmdEmitOutput(float microvolts) {
  long v = lroundf(microvolts) + (long)ECG_RAW_ZERO_MV;
  if (v < 0) v = 0;
  if (v > 65535) v = 65535;
  ecgEmitSample((uint16_t)v);       // moving-average filter, then FIFO (ecg_filter.h)
  bmdOutSamples++;
}

static void bmdResamplerPush(float uv) {
  float need = RS_STEP - rsWeight;           // input-sample weight still missing
  if (need > 1.0f) {                         // whole input sample fits in this output
    rsSum += uv;
    rsWeight += 1.0f;
  } else {                                   // output completes inside this input sample
    rsSum += uv * need;
    bmdEmitOutput(rsSum / RS_STEP);
    float left = 1.0f - need;                // remainder belongs to the next output
    rsSum = uv * left;
    rsWeight = left;
  }
}

// ---------------- Payload parser ----------------
static void bmdParsePayload(const uint8_t* buf, uint8_t len) {
  uint8_t i = 0;
  while (i < len) {
    while (i < len && buf[i] == 0x55) i++;           // skip extended-code bytes
    if (i >= len) break;
    uint8_t code = buf[i++];

    if (code >= 0x80) {                              // multi-byte row: [code][vLength][value...]
      if (i >= len) break;
      uint8_t vLen = buf[i++];
      if (i + vLen > len) break;
      if (code == 0x80 && vLen == 2) {               // raw ECG, int16 big-endian, 512 Hz
        int16_t raw = (int16_t)(((uint16_t)buf[i] << 8) | buf[i + 1]);
        bmdRawSamples++;
        bmdResamplerPush((float)raw * BMD101_UV_PER_COUNT);
      }
      i += vLen;
    } else {                                         // single-byte row: [code][value]
      if (i >= len) break;
      uint8_t val = buf[i++];
      if (code == 0x02)      bmdSignalQuality = val; // datasheet: 0 = sensor off, 200 = sensor on (verify!)
      else if (code == 0x03) bmdHeartRate = val;     // BPM
    }
  }
}

static void bmdProcessByte(uint8_t b) {
  switch (bmdState) {
    case BMD_WAIT_SYNC1:
      if (b == 0xAA) bmdState = BMD_WAIT_SYNC2;
      break;
    case BMD_WAIT_SYNC2:
      bmdState = (b == 0xAA) ? BMD_WAIT_PLENGTH : BMD_WAIT_SYNC1;
      break;
    case BMD_WAIT_PLENGTH:
      if (b == 0xAA) break;                          // extra sync byte
      if (b > 169) { bmdState = BMD_WAIT_SYNC1; }
      else {
        bmdPLength = b; bmdPayloadIndex = 0; bmdChecksumSum = 0;
        bmdState = (bmdPLength == 0) ? BMD_WAIT_CHECKSUM : BMD_READ_PAYLOAD;
      }
      break;
    case BMD_READ_PAYLOAD:
      bmdPayload[bmdPayloadIndex++] = b;
      bmdChecksumSum += b;
      if (bmdPayloadIndex >= bmdPLength) bmdState = BMD_WAIT_CHECKSUM;
      break;
    case BMD_WAIT_CHECKSUM:
      if (b == (uint8_t)(~bmdChecksumSum)) { bmdGoodPackets++; bmdParsePayload(bmdPayload, bmdPLength); }
      else                                 { bmdBadPackets++; }
      bmdState = BMD_WAIT_SYNC1;
      break;
  }
}

// ---------------- Source interface ----------------
const char* ecgSourceName() { return "BMD101"; }

void ecgSourceBegin() {
  Serial1.begin(BMD101_BAUD);
  pinMode(BMD101_PIN_CS, OUTPUT);
  pinMode(BMD101_PIN_RST, OUTPUT);

  // Power-up / reset sequence (same as the tested standalone sketch)
  digitalWrite(BMD101_PIN_CS, HIGH);
  digitalWrite(BMD101_PIN_RST, LOW);
  delay(100);
  digitalWrite(BMD101_PIN_CS, HIGH);
  delay(100);
  digitalWrite(BMD101_PIN_RST, HIGH);
  delay(500);

  while (Serial1.available()) Serial1.read();        // drop boot garbage
  bmdState = BMD_WAIT_SYNC1;
  rsSum = 0; rsWeight = 0;
  bmdLastByteMs = millis();
}

// Call this often (loop() calls it before AND after BLE.poll()).
void ecgSourceService() {
  while (Serial1.available() > 0) {
    uint8_t b = (uint8_t)Serial1.read();
    bmdLastByteMs = millis();
    bmdProcessByte(b);
  }
  if (bmdState != BMD_WAIT_SYNC1 && millis() - bmdLastByteMs > PACKET_TIMEOUT_MS)
    bmdState = BMD_WAIT_SYNC1;                       // resync after a stalled packet
}

// Appended to the once-per-second status line in ecg_nano.ino.
void ecgSourcePrintStatus() {
  Serial.print(" | raw/s="); Serial.print(bmdRawSamples - bmdPrevRaw);   // expect ~512
  Serial.print(" out/s=");   Serial.print(bmdOutSamples - bmdPrevOut);   // expect ~250
  Serial.print(" goodPkt="); Serial.print(bmdGoodPackets);
  Serial.print(" badPkt=");  Serial.print(bmdBadPackets);
  Serial.print(" HR=");      Serial.print(bmdHeartRate);
  Serial.print(" SQ=");      Serial.print(bmdSignalQuality);             // see README: check which value = leads on
  bmdPrevRaw = bmdRawSamples;
  bmdPrevOut = bmdOutSamples;
}
