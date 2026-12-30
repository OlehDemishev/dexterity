/* Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1),
 * MIT License, Copyright (c) 2026 Huntly Digital. See THIRD-PARTY-NOTICES.md. Reads only: nothing here writes to the SMC. */
#include "ReadFans.h"
#include "SMCRead.h"
#include <math.h>
#include <os/lock.h>
#include <stddef.h>
#include <string.h>
#include <sys/sysctl.h>

typedef struct {
    uint32_t key;
    uint8_t reserved0[24];
    uint32_t size;
    uint32_t type;
    uint8_t reserved1[4];
    uint8_t result;
    uint8_t status;
    uint8_t command;
    uint8_t reserved2;
    uint32_t index;
    uint8_t data[32];
} ReadPacket;

_Static_assert(sizeof(ReadPacket) == 80 && offsetof(ReadPacket, data) == 48,
               "Unexpected AppleSMC packet layout");

bool FMIsMac15_7(void) {
    char model[64] = {0};
    size_t length = sizeof(model);
    return sysctlbyname("hw.model", model, &length, NULL, 0) == 0 &&
           strcmp(model, "Mac15,7") == 0;
}

static uint32_t tag(const char code[4]) {
    return (uint32_t)(uint8_t)code[0] << 24 | (uint32_t)(uint8_t)code[1] << 16 |
           (uint32_t)(uint8_t)code[2] << 8 | (uint8_t)code[3];
}

static void dropSharedSMC(io_connect_t connection);

static bool query(io_connect_t connection, const ReadPacket *request, ReadPacket *reply) {
    size_t size = sizeof(*reply);
    kern_return_t result = IOConnectCallStructMethod(connection, 2, request,
        sizeof(*request), reply, &size);
    // A missing key or an SMC error comes back as KERN_SUCCESS with an error byte, over a healthy
    // connection. Any failed call itself means the connection is gone, unless the SMC is only busy.
    if (result != KERN_SUCCESS && result != kIOReturnBusy && result != kIOReturnNotReady && result != kIOReturnTimeout) {
        dropSharedSMC(connection);
    }
    return result == KERN_SUCCESS && size == sizeof(*reply) && reply->result == 0;
}

io_connect_t FMOpenSMC(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault,
        IOServiceMatching("AppleSMC"));
    if (!service) return IO_OBJECT_NULL;
    io_connect_t connection = IO_OBJECT_NULL;
    kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    return result == KERN_SUCCESS ? connection : IO_OBJECT_NULL;
}

void FMCloseSMC(io_connect_t connection) {
    if (connection != IO_OBJECT_NULL) IOServiceClose(connection);
}

static io_connect_t sharedConnection = IO_OBJECT_NULL;
static os_unfair_lock sharedLock = OS_UNFAIR_LOCK_INIT;

io_connect_t FMSharedSMC(void) {
    os_unfair_lock_lock(&sharedLock);
    if (sharedConnection == IO_OBJECT_NULL) sharedConnection = FMOpenSMC();
    io_connect_t connection = sharedConnection;
    os_unfair_lock_unlock(&sharedLock);
    return connection;
}

static void dropSharedSMC(io_connect_t connection) {
    os_unfair_lock_lock(&sharedLock);
    bool current = connection != IO_OBJECT_NULL && connection == sharedConnection;
    if (current) sharedConnection = IO_OBJECT_NULL;
    os_unfair_lock_unlock(&sharedLock);
    if (current) FMCloseSMC(connection);
}

static bool decode(uint32_t type, uint32_t size, const uint8_t *bytes, double *number) {
    if (type == tag("flt ") && size == sizeof(float)) {
        float value;
        memcpy(&value, bytes, sizeof(value));
        if (!isfinite(value)) return false;
        *number = value;
        return true;
    }
    if (type == tag("ui8 ") && size == 1) {
        *number = bytes[0];
        return true;
    }
    if (size == 2) {
        uint16_t bits = (uint16_t)((uint16_t)bytes[0] << 8 | bytes[1]);
        if (type == tag("fpe2")) {
            *number = bits / 4.0;
            return true;
        }
        if (type == tag("sp78")) {
            *number = (int16_t)bits / 256.0;
            return true;
        }
    }
    return false;
}

// A key's type and size never change while the Mac runs: asking once halves the SMC calls per read.
// Pollers read on separate queues, hence the lock.
enum { InfoSlots = 64 + FMMaxDieKeys };
static struct { uint32_t key, type, size; } infoCache[InfoSlots];
static os_unfair_lock infoLock = OS_UNFAIR_LOCK_INIT;

static bool knownInfo(uint32_t key, ReadPacket *info) {
    bool found = false;
    os_unfair_lock_lock(&infoLock);
    for (int i = 0; i < InfoSlots && infoCache[i].key; ++i) {
        if (infoCache[i].key == key) {
            info->type = infoCache[i].type;
            info->size = infoCache[i].size;
            found = true;
            break;
        }
    }
    os_unfair_lock_unlock(&infoLock);
    return found;
}

static void rememberInfo(uint32_t key, const ReadPacket *info) {
    os_unfair_lock_lock(&infoLock);
    for (int i = 0; i < InfoSlots; ++i) {
        if (infoCache[i].key == key) break;
        if (!infoCache[i].key) {
            infoCache[i].key = key;
            infoCache[i].type = info->type;
            infoCache[i].size = info->size;
            break;
        }
    }
    os_unfair_lock_unlock(&infoLock);
}

bool FMReadNumberWithType(io_connect_t connection, const char key[4], double *number,
                          char type[5], uint32_t *size) {
    if (type) type[0] = '\0';
    if (size) *size = 0;
    if (connection == IO_OBJECT_NULL || !key || !number) return false;

    ReadPacket info = {0};
    if (!knownInfo(tag(key), &info)) {
        const ReadPacket askType = {.key = tag(key), .command = 9};
        if (!query(connection, &askType, &info)) return false;
        // A key without data now may get it later: only a usable answer is kept.
        if (info.type != 0 && info.size >= 1 && info.size <= sizeof(info.data)) rememberInfo(tag(key), &info);
    }
    if (type) {
        for (int i = 0; i < 4; ++i) type[i] = (char)(info.type >> (24 - 8 * i));
        type[4] = '\0';
    }
    if (size) *size = info.size;
    if (info.size == 0 || info.size > 4) return false;

    const ReadPacket askValue = {.key = tag(key), .size = info.size, .command = 5};
    ReadPacket value = {0};
    return query(connection, &askValue, &value) &&
           decode(info.type, info.size, value.data, number);
}

bool FMReadNumber(io_connect_t connection, const char key[4], double *number) {
    return FMReadNumberWithType(connection, key, number, NULL, NULL);
}

bool FMKeyMissing(io_connect_t connection, const char key[4]) {
    ReadPacket info = {0};
    if (connection == IO_OBJECT_NULL || knownInfo(tag(key), &info)) return false;
    const ReadPacket askType = {.key = tag(key), .command = 9};
    // Only the controller's own "no such key" counts; a failed call says nothing about the key.
    return !query(connection, &askType, &info) && info.result == 0x84;
}

int FMDieKeys(io_connect_t connection, const char (**keys)[5]) {
    static char found[FMMaxDieKeys][5];
    static int count = -1;
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    os_unfair_lock_lock(&lock);
    if (count < 0 && connection != IO_OBJECT_NULL) {
        const ReadPacket askCount = {.key = tag("#KEY"), .size = 4, .command = 5};
        ReadPacket total = {0};
        bool ok = query(connection, &askCount, &total);
        const uint32_t listed = (uint32_t)total.data[0] << 24 | (uint32_t)total.data[1] << 16 |
                                (uint32_t)total.data[2] << 8 | total.data[3];
        int next = 0;
        for (uint32_t i = 0; ok && i < listed; ++i) {
            const ReadPacket askKey = {.command = 8, .index = i};
            ReadPacket entry = {0};
            ok = query(connection, &askKey, &entry);
            const char a = (char)(entry.key >> 24), b = (char)(entry.key >> 16);
            if (!ok || a != 'T' || (b != 'p' && b != 'e' && b != 'g')) continue;
            const char key[5] = {a, b, (char)(entry.key >> 8), (char)entry.key, 0};
            const ReadPacket askType = {.key = entry.key, .command = 9};
            ReadPacket info = {0};
            // A list cut short could miss the hottest zone: one failed question or too many zones, and there is none.
            ok = query(connection, &askType, &info);
            if (!ok || info.type != tag("flt ")) continue;
            ok = next < FMMaxDieKeys;
            if (ok) memcpy(found[next++], key, sizeof(key));
        }
        if (ok) count = next;
    }
    *keys = found;
    const int result = count;
    os_unfair_lock_unlock(&lock);
    return result;
}

static int32_t readRPM(io_connect_t connection, int index, const char suffix[2]) {
    const char key[4] = {'F', (char)('0' + index), suffix[0], suffix[1]};
    double rpm;
    if (!FMReadNumber(connection, key, &rpm) || rpm < 0 || rpm > 65535) return -1;
    return (int32_t)lround(rpm);
}

int fm_read_fan_info(FMFanInfo data[FMMaxFans]) {
    if (!data) return -1;
    for (int i = 0; i < FMMaxFans; ++i) data[i] = (FMFanInfo){-1, -1, -1};

    io_connect_t connection = FMSharedSMC();
    double rawCount;
    int count = -1;
    if (FMKeyMissing(connection, "FNum")) return 0; // a Mac without fans may not have the key at all
    if (FMReadNumber(connection, "FNum", &rawCount) && rawCount >= 0 &&
        rawCount <= FMMaxFans && rawCount == trunc(rawCount)) {
        count = (int)rawCount;
        for (int i = 0; i < count; ++i) {
            data[i].actual = readRPM(connection, i, "Ac");
            data[i].minimum = readRPM(connection, i, "Mn");
            data[i].maximum = readRPM(connection, i, "Mx");
        }
    }
    return count;
}

int fm_read_fans(int32_t rpm[FMMaxFans]) {
    if (!rpm) return -1;
    FMFanInfo data[FMMaxFans];
    int count = fm_read_fan_info(data);
    for (int i = 0; i < count; ++i) rpm[i] = data[i].actual;
    return count;
}
