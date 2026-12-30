/* Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1),
 * MIT License, Copyright (c) 2026 Huntly Digital. See THIRD-PARTY-NOTICES.md. Reads only: nothing here writes to the SMC. */
#ifndef MACFANOVERRIDE_INTERNAL_DRIVE_THERMALS_H
#define MACFANOVERRIDE_INTERNAL_DRIVE_THERMALS_H

#include <stdbool.h>

// Reads the built-in NVMe drive on the supported notebook. Returns true if
// the device and model were found; an unavailable SMART reading is NAN.
bool FMReadInternalDriveTemperature(char *model, int capacity, double *celsius);

#endif
