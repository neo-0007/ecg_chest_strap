// ============================================================================
//  ecg_nano.ino  -  Arduino Nano 33 BLE simulated single-lead ECG streamer
// ============================================================================
//  Board   : Arduino Nano 33 BLE   (Boards Manager: "Arduino Mbed OS Nano Boards")
//  Library : ArduinoBLE            (Library Manager)
//
//  Data flow:
//     generateECGSample()  --250 Hz-->  packet buffer (10 samples)
//        --> ecgBleSendPacket()  --> BLE notification (~25/s)
//
//  Files: ecg_protocol.h (UUIDs + packet layout), ecg_source.h (sample source),
//         ecg_ble.h (BLE transmit).
// ============================================================================
#include <ArduinoBLE.h>
#include "ecg_protocol.h"
#include "ecg_source.h"
#include "ecg_ble.h"

const uint32_t SAMPLE_PERIOD_US = 1000000UL / ECG_SAMPLE_RATE_HZ; // 4000 us

// ---- timing / packet state ----
static uint32_t nextSampleUs = 0; // time the next sample is due
static uint16_t packetSamples[ECG_SAMPLES_PER_PACKET];
static uint8_t fillCount = 0;
static uint16_t sequence = 0;
static bool wasConnected = false;

// ---- debug counters (printed once per second) ----
static uint32_t packetsSent = 0, sendFailures = 0, samplesGenerated = 0;
static uint32_t lastReportMs = 0;

void setup()
{
  Serial.begin(115200);
  uint32_t t0 = millis();
  while (!Serial && millis() - t0 < 3000)
  {
  } // wait briefly for Serial Monitor

  ecgSourceBegin();
  if (!ecgBleBegin())
  {
    Serial.println("ERROR: BLE.begin() failed");
    while (true)
    {
    }
  }
  Serial.print("Advertising as ");
  Serial.println(ECG_DEVICE_NAME);
  Serial.print("Service UUID: ");
  Serial.println(ECG_SERVICE_UUID);
  Serial.print("Packet size: ");
  Serial.print(ECG_HEADER_SIZE + 2 * ECG_SAMPLES_PER_PACKET);
  Serial.println(" bytes");
  nextSampleUs = micros() + SAMPLE_PERIOD_US;
}

void loop()
{
  BLE.poll(); // service BLE stack events

  bool connected = BLE.connected();
  if (connected && !wasConnected)
  { // new connection: start fresh
    Serial.println("Central connected");
    sequence = 0;
    fillCount = 0;
    nextSampleUs = micros() + SAMPLE_PERIOD_US;
  }
  else if (!connected && wasConnected)
  {
    Serial.println("Central disconnected, advertising again");
    BLE.advertise();
  }
  wasConnected = connected;

  // ---- accurate 250 Hz timing ----
  // We keep an absolute "next sample due" timestamp and ADD the period to it
  // (never "now + period"), so jitter does not accumulate. The signed subtraction
  // is safe across micros() wrap-around (~71 min).
  uint32_t now = micros();
  if ((int32_t)(now - nextSampleUs) > 100000)
  { // >100 ms behind: resync
    nextSampleUs = now;
  }
  while ((int32_t)(now - nextSampleUs) >= 0)
  {
    nextSampleUs += SAMPLE_PERIOD_US;
    uint16_t s = generateECGSample(); // <-- swap source here
    samplesGenerated++;
    if (!connected)
      continue; // nobody listening: discard

    packetSamples[fillCount++] = s;
    if (fillCount == ECG_SAMPLES_PER_PACKET)
    {
      if (ecgBleSendPacket(sequence, packetSamples, fillCount))
        packetsSent++;
      else
        sendFailures++;
      sequence++; // uint16, wraps by itself
      fillCount = 0;
    }
  }

  // ---- low-rate debug output (1 line/second) ----
  if (millis() - lastReportMs >= 1000)
  {
    lastReportMs = millis();
    Serial.print("connected=");
    Serial.print(connected);
    Serial.print(" seq=");
    Serial.print(sequence);
    Serial.print(" sent=");
    Serial.print(packetsSent);
    Serial.print(" failed=");
    Serial.print(sendFailures);
    Serial.print(" samples=");
    Serial.println(samplesGenerated);
  }
}
