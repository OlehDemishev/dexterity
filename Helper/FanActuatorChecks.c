// Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1,
// Tests/FanActuatorChecks.c), MIT License, Copyright (c) 2026 Huntly Digital.
// See THIRD-PARTY-NOTICES.md. Changed only: identifiers and names.
// xcrun clang -ISources/SMCKit -ISources/MacFanOverrideHelper Tests/FanActuatorChecks.c -framework IOKit -framework CoreFoundation -o /tmp/mfo-actuator-checks
// Compiling the actuator here binds its only write transport to the fake even
// when this executable is run on a supported Mac.
#define IOConnectCallStructMethod FakeControlMethod
#define proc_listallpids FakeListPids
#define proc_pidpath FakePidPath
#define clock_gettime_nsec_np FakeClock
#include "../Kit/Sources/CFanActuator/FanActuator.c"
#include <assert.h>
#include <stdio.h>

static bool visibleFlag, acknowledgeWrite, wrongType, lastRequested;
static kern_return_t transportResult;
static bool shortReply;
static unsigned writes, openConnections;
static const io_connect_t fakePort = 1;

// The Mac under test: `Mac15,7` until a check changes it.
static bool testedMac = true, hasFlag = true, lowercaseMode, flagReadFails;
static double fanCount = 2, fakeMode = 3; // a negative count: the controller has no FNum key
static uint32_t lastKey;
static float lastTarget;
static const char zoneKeys[][5] = {"Te04", "Tg04", "Tp00", "Tp04", "Tp08"};
static double zones[5] = {50, -2, 60, 61, 62};
static int zoneCount = 5, unreadableZone = -1;

bool FMIsMac15_7(void) { return testedMac; }

bool FMKeyMissing(io_connect_t connection, const char key[4]) {
    assert(connection == fakePort);
    if (memcmp(key, "FNum", 4) == 0) return fanCount < 0;
    if (memcmp(key, "Ftst", 4) == 0) return !hasFlag && !flagReadFails;
    return memcmp(key + 2, "Md", 2) == 0 && lowercaseMode;
}

int FMDieKeys(io_connect_t connection, const char (**keys)[5]) {
    assert(connection == fakePort && !testedMac);
    *keys = zoneKeys;
    return zoneCount;
}

io_connect_t FMOpenSMC(void) {
    ++openConnections;
    return fakePort;
}

void FMCloseSMC(io_connect_t connection) {
    assert(connection == fakePort && openConnections == 1);
    --openConnections;
}

bool FMReadNumber(io_connect_t connection, const char key[4], double *value) {
    assert(connection == fakePort);
    for (int i = 0; i < 5; ++i) {
        if (memcmp(key, zoneKeys[i], 4) != 0) continue;
        *value = zones[i];
        return i != unreadableZone;
    }
    assert(memcmp(key, "FNum", 4) == 0);
    *value = fanCount;
    return fanCount >= 0;
}

bool FMReadNumberWithType(io_connect_t connection, const char key[4], double *value, char type[5], uint32_t *size) {
    assert(connection == fakePort && size == NULL);
    if (key[0] == 'T') { // the three zones read on Mac15,7
        assert(testedMac);
        strcpy(type, "flt ");
        *value = zones[2];
        return true;
    }
    if (memcmp(key, "Ftst", 4) == 0) {
        if (!hasFlag || flagReadFails) return false;
        strcpy(type, wrongType ? "flt " : "ui8 ");
        *value = visibleFlag;
        return true;
    }
    assert(key[0] == 'F' && key[1] >= '0');
    if (key[1] - '0' >= fanCount) return false;
    bool isMode = memcmp(key + 2, lowercaseMode ? "md" : "Md", 2) == 0;
    if (!isMode && (key[2] == 'M' || key[2] == 'm') && key[3] == 'd') return false;
    strcpy(type, isMode ? "ui8 " : "flt ");
    if (memcmp(key + 2, "Mn", 2) == 0) *value = 1350;
    else if (memcmp(key + 2, "Mx", 2) == 0) *value = 5349;
    else *value = isMode ? fakeMode : 0;
    return true;
}

kern_return_t FakeControlMethod(mach_port_t connection, uint32_t selector, const void *input, size_t inputSize,
                                void *output, size_t *outputSize) {
    assert(connection == fakePort && selector == 2 && inputSize == sizeof(ControlPacket));
    const ControlPacket *request = input;
    ControlPacket *reply = output;
    lastKey = request->key;
    if ((request->key & 0xffff) == ('T' << 8 | 'g')) {
        assert(request->operation == 6 && request->size == 4);
        memcpy(&lastTarget, request->bytes, sizeof(lastTarget));
    } else {
        assert(request->operation == 6 && request->size == 1 && request->bytes[0] <= 1);
        lastRequested = request->bytes[0] != 0;
    }
    ++writes;
    *outputSize = shortReply ? 0 : sizeof(*reply);
    reply->result = acknowledgeWrite ? 0 : 0x82;
    return transportResult;
}

static bool rivalRuns, listFails;
static unsigned scans;
static uint64_t fakeTime = 100 * NSEC_PER_SEC;

uint64_t FakeClock(clockid_t clock) { (void)clock; return fakeTime; }

int FakeListPids(void *pids, int size) {
    if (listFails) return 0;
    if (pids) { assert(size >= (int)sizeof(pid_t)); *(pid_t *)pids = 7; ++scans; }
    return 1;
}

int FakePidPath(int pid, void *path, uint32_t size) {
    assert(pid == 7);
    return (int)strlcpy(path, rivalRuns ? "/Applications/TG Pro.app/Contents/MacOS/TG Pro" : "/sbin/launchd", size);
}

static void checkCompetitorScans(void) {
    // One operation asks many times within milliseconds: one scan answers them all.
    assert(!MFCompetingApp() && !MFCompetingApp() && scans == 1);
    // An app started meanwhile is seen by the next daemon tick, 1 s later (80 ms leeway).
    rivalRuns = true;
    fakeTime += 900 * NSEC_PER_MSEC;
    assert(MFCompetingApp() && scans == 2);
    // Only a clean answer is kept: the app's exit shows at once.
    rivalRuns = false;
    assert(!MFCompetingApp() && scans == 3);
    // A failed listing counts as a competitor and is not kept either.
    fakeTime += NSEC_PER_SEC;
    listFails = true;
    assert(MFCompetingApp());
    listFails = false;
    assert(!MFCompetingApp() && scans == 4);
}

static bool observedDiagnostic(void) {
    MFControlFan fans[2];
    int32_t flag;
    assert(MFControlRead(fans, &flag) == 2 && flag >= 0);
    return flag != 0;
}

static uint32_t code(const char key[4]) {
    return (uint32_t)key[0] << 24 | (uint32_t)key[1] << 16 | (uint32_t)key[2] << 8 | (uint32_t)key[3];
}

static void checkOtherControllers(void) {
    MFControlFan fans[2];
    int32_t flag = 7;
    wrongType = shortReply = false;
    testedMac = false;

    // One fan, no flag, "F0md": every write goes to the key this controller has, and never to Ftst.
    fanCount = 1; hasFlag = false; lowercaseMode = true;
    assert(MFControlRead(fans, &flag) == 1 && flag == -1 && fans[0].mode == 3 && fans[0].maximum == 5349);
    const unsigned before = writes;
    assert(!MFSetDiagnostic(true) && !MFSetDiagnostic(false) && writes == before);
    assert(!MFControlManual(0, true) && !MFControlManual(1, false) && writes == before);
    assert(MFControlManual(0, false) && lastKey == code("F0md") && lastRequested);
    fakeMode = 1;
    assert(MFControlTarget(0, 3000, false) && lastKey == code("F0Tg") && lastTarget == 3000);
    const unsigned inside = writes;
    assert(!MFControlTarget(0, 5350, false) && !MFControlTarget(0, 1349, false) && writes == inside);
    assert(MFControlAuto(0, false) && lastKey == code("F0md") && !lastRequested);
    fakeMode = 3;

    // A flag that cannot be read is not a missing flag.
    hasFlag = true; flagReadFails = true;
    assert(MFControlRead(fans, &flag) == -1);
    const unsigned unread = writes;
    assert(!MFControlManual(0, false) && writes == unread);
    flagReadFails = false;

    // No fans, no FNum key at all, and more fans than are supported.
    fanCount = 0; assert(MFControlRead(fans, &flag) == 0);
    fanCount = -1; assert(MFControlRead(fans, &flag) == 0);
    fanCount = 3; assert(MFControlRead(fans, &flag) == 3);
    fanCount = 2; lowercaseMode = false;
    assert(MFControlRead(fans, &flag) == 2 && openConnections == 0);
}

static void checkUnmappedZones(void) {
    assert(MFThermalLevel() == 0);            // an idle GPU below zero does not count
    zones[3] = 85; assert(MFThermalLevel() == 1); // one hot zone among cool ones is enough
    zones[1] = 100; assert(MFThermalLevel() == 2);
    zones[1] = 279; assert(MFThermalLevel() == 1); // nonsense
    zones[1] = 45; zones[3] = 61;
    unreadableZone = 4; assert(MFThermalLevel() == -1);
    unreadableZone = -1;
    zones[0] = 0; assert(MFThermalLevel() == 0);  // three CPU zones left
    zones[2] = 0; assert(MFThermalLevel() == -1); // two are not enough
    zones[2] = 60; zones[0] = 50;
    zoneCount = -1; assert(MFThermalLevel() == -1);
    testedMac = true;
    assert(MFThermalLevel() == 0 && openConnections == 0);
    zones[2] = 101; assert(MFThermalLevel() == 2);
}

int main(void) {
    acknowledgeWrite = true;
    assert(MFSetDiagnostic(true) && writes == 1 && lastRequested);
    assert(!observedDiagnostic());
    visibleFlag = true;  // Firmware publishes an acknowledged write on a later sample.
    assert(observedDiagnostic());
    assert(!MFSetDiagnostic(true) && writes == 1);
    assert(MFSetDiagnostic(false) && writes == 2 && !lastRequested && observedDiagnostic());
    visibleFlag = false;
    assert(!observedDiagnostic());

    assert(MFSetDiagnostic(true) && lastRequested && !observedDiagnostic());
    assert(MFSetDiagnostic(false) && !lastRequested && writes == 4);
    acknowledgeWrite = false;
    assert(!MFSetDiagnostic(true) && writes == 5);
    acknowledgeWrite = true;
    transportResult = KERN_FAILURE;
    assert(!MFSetDiagnostic(true) && writes == 6);
    transportResult = KERN_SUCCESS;
    shortReply = true;
    assert(!MFSetDiagnostic(true) && writes == 7);
    wrongType = true;
    assert(!MFSetDiagnostic(true) && writes == 7 && openConnections == 0);
    checkCompetitorScans();
    checkOtherControllers();
    checkUnmappedZones();
    puts("PASS: command acknowledgement, delayed enable and disable, SMC refusal, transport failure, invalid metadata, competitor scans, "
         "other controllers and unmapped die zones");
}
