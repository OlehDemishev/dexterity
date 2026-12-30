/* Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1),
 * MIT License, Copyright (c) 2026 Huntly Digital. See THIRD-PARTY-NOTICES.md. Reads only: nothing here writes to the SMC. */
#ifndef MAC_FAN_OVERRIDE_SMC_READ_H
#define MAC_FAN_OVERRIDE_SMC_READ_H

#include <IOKit/IOKitLib.h>
#include <stdbool.h>
#include <stdint.h>

// An unavailable service returns IO_OBJECT_NULL. Close once after each batch (the helper's pattern).
io_connect_t FMOpenSMC(void);
void FMCloseSMC(io_connect_t connection);

// The app's monitors share one connection for the life of the process instead of opening one per poll.
// Never close it: a call that finds it dead (after sleep, a service restart) drops it, and the next
// FMSharedSMC opens a fresh one.
io_connect_t FMSharedSMC(void);

// Reads four ASCII key bytes. The number is written only after a successful decode.
bool FMReadNumber(io_connect_t connection, const char key[4], double *number);

// type and size are optional. When key metadata is available, these describe
// the stored data even if the value cannot be read or decoded.
bool FMReadNumberWithType(io_connect_t connection, const char key[4], double *number,
                          char type[5], uint32_t *size);

// True only when the controller itself says that it has no such key.
bool FMKeyMissing(io_connect_t connection, const char key[4]);

// The CPU and GPU die zones ("Tp", "Te", "Tg") this controller lists, for Macs without a sensor map.
// The list is read once per process. -1 if it could not be read in full.
enum { FMMaxDieKeys = 256 };
int FMDieKeys(io_connect_t connection, const char (**keys)[5]);

#endif
