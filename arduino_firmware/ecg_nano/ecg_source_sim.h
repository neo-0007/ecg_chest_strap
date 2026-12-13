// ============================================================================
//  ecg_source_sim.h  -  prerecorded ECG beat, replayed at exactly 250 Hz
//  (the original simulation, now using the common source interface)
// ============================================================================
#pragma once
#include <Arduino.h>
#include "ecg_protocol.h"
#include "ecg_fifo.h"
#include "ecg_filter.h"

// One beat: 200 samples @ 250 Hz = 0.8 s = 75 bpm. Values = microvolts + 32768.
static const uint16_t ECG_BEAT[] PROGMEM = {
  32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768,
  32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768,
  32769, 32769, 32770, 32771, 32773, 32775, 32778, 32782, 32787, 32794,
  32801, 32811, 32821, 32832, 32844, 32855, 32866, 32875, 32882, 32886,
  32888, 32886, 32882, 32875, 32866, 32855, 32844, 32832, 32821, 32811,
  32801, 32794, 32787, 32782, 32778, 32775, 32773, 32771, 32770, 32769,
  32769, 32768, 32768, 32768, 32768, 32768, 32767, 32764, 32757, 32744,
  32721, 32692, 32668, 32672, 32730, 32865, 33084, 33365, 33651, 33867,
  33943, 33849, 33613, 33305, 33006, 32772, 32630, 32574, 32581, 32622,
  32671, 32712, 32740, 32756, 32763, 32767, 32768, 32768, 32769, 32769,
  32769, 32770, 32770, 32771, 32772, 32773, 32774, 32776, 32778, 32780,
  32783, 32787, 32791, 32796, 32802, 32809, 32816, 32825, 32835, 32846,
  32857, 32870, 32884, 32899, 32914, 32930, 32946, 32962, 32978, 32994,
  33008, 33022, 33034, 33045, 33054, 33061, 33065, 33068, 33068, 33065,
  33061, 33054, 33045, 33034, 33022, 33008, 32994, 32978, 32962, 32946,
  32930, 32914, 32899, 32884, 32870, 32857, 32846, 32835, 32825, 32816,
  32809, 32802, 32796, 32791, 32787, 32783, 32780, 32778, 32776, 32774,
  32773, 32772, 32771, 32770, 32770, 32769, 32769, 32769, 32768, 32768,
  32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768,
  32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768, 32768,
};
static const uint16_t ECG_BEAT_LEN = sizeof(ECG_BEAT) / sizeof(ECG_BEAT[0]);

static uint16_t ecgBeatIndex = 0;
static uint32_t simNextUs = 0;
static const uint32_t SIM_PERIOD_US = 1000000UL / ECG_SAMPLE_RATE_HZ;   // 4000 us

const char* ecgSourceName() { return "SIM"; }

void ecgSourceBegin() {
  ecgBeatIndex = 0;
  simNextUs = micros() + SIM_PERIOD_US;
}

uint16_t generateECGSample() {
  uint16_t v = pgm_read_word(&ECG_BEAT[ecgBeatIndex]);
  if (++ecgBeatIndex >= ECG_BEAT_LEN) ecgBeatIndex = 0;
  return v;
}

// Absolute-deadline timing: add the period to the previous deadline (never
// "now + period") so jitter does not accumulate. Signed difference is safe
// across micros() wrap-around.
void ecgSourceService() {
  uint32_t now = micros();
  if ((int32_t)(now - simNextUs) > 100000) simNextUs = now;   // >100 ms behind: resync
  while ((int32_t)(now - simNextUs) >= 0) {
    simNextUs += SIM_PERIOD_US;
    ecgEmitSample(generateECGSample());   // moving-average filter, then FIFO
  }
}

void ecgSourcePrintStatus() {}
