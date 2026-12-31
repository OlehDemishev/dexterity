// Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1,
// Sources/MacFanOverrideHelper/FanActuator.h), MIT License, Copyright (c) 2026 Huntly Digital.
// See THIRD-PARTY-NOTICES.md. Changed only: identifiers and names.
#ifndef MFO_FAN_ACTUATOR_H
#define MFO_FAN_ACTUATOR_H
#include <stdbool.h>
#include <stdint.h>
typedef struct { int32_t mode, target, actual, minimum, maximum; } MFControlFan;
// The number of fans, filled in when it is 1 or 2, or -1 if anything could not be read.
// diagnosticFlag: 0 or 1, or -1 on a controller without the paired mode flag.
int32_t MFControlRead(MFControlFan fans[2], int32_t *diagnosticFlag);
bool MFControlManual(int32_t index, bool expectedDiagnostic);
bool MFControlTarget(int32_t index, int32_t rpm, bool expectedDiagnostic);
bool MFControlAuto(int32_t index, bool expectedDiagnostic);
// Success acknowledges the command. Observe MFControlRead on a later sample
// to confirm that the firmware actually applied it.
bool MFSetDiagnostic(bool enabled);
bool MFCompetingApp(void);
// 0: below 85 °C, 1: hot, 2: 100 °C or more, -1: the die zones could not be read.
int MFThermalLevel(void);
bool MFWatchPower(void (*onSleepOrWake)(intptr_t, bool));
void MFAcknowledgeSleep(intptr_t token);
#endif
