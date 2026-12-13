// ============================================================================
//  ecg_source.h  -  CHOOSE THE ECG SOURCE HERE
// ============================================================================
//  Every source provides the same four functions; the rest of the sketch
//  (ecg_nano.ino, ecg_ble.h, the BLE protocol, the Flutter app) never changes:
//
//     void ecgSourceBegin();         // init hardware / timers
//     void ecgSourceService();       // call as often as possible; pushes finished
//                                    //   250 Hz samples into the FIFO (ecg_fifo.h)
//     void ecgSourcePrintStatus();   // optional one-line debug text (1x/second)
//     const char* ecgSourceName();
//
//  Sample encoding pushed into the FIFO (see ecg_protocol.h):
//     raw uint16, 32768 = 0 mV, 1 LSB = 1 microvolt, 250 Hz.
// ============================================================================
#pragma once

#define ECG_SOURCE_BMD101 1     // 1 = real BMD101 on Serial1,  0 = prerecorded simulation

#include "ecg_protocol.h"
#include "ecg_fifo.h"
#include "ecg_filter.h"     // moving-average smoothing (ECG_FILTER_ENABLE / ECG_FILTER_TAPS)

#if ECG_SOURCE_BMD101
  #include "ecg_source_bmd101.h"
#else
  #include "ecg_source_sim.h"
#endif
