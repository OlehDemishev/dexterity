/* Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1),
 * MIT License, Copyright (c) 2026 Huntly Digital. See THIRD-PARTY-NOTICES.md. Reads only: nothing here writes to the SMC. */
#include "Thermals.h"
#include "SMCRead.h"
#include "ReadFans.h"
#include <IOKit/hidsystem/IOHIDEventSystemClient.h>
#include <IOKit/hidsystem/IOHIDServiceClient.h>
#include <math.h>
#include <stddef.h>
#include <string.h>

// Temperature events are optional IOHID SPI. Other sources remain usable if the
// OS stops exporting these symbols. No HID events are posted or subscribed to.
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef) __attribute__((weak_import));
extern void IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef, CFDictionaryRef) __attribute__((weak_import));
extern CFTypeRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef, int64_t, int32_t, int64_t) __attribute__((weak_import));
extern double IOHIDEventGetFloatValue(CFTypeRef, int32_t) __attribute__((weak_import));

typedef enum { Chassis, CPUCore, GPUCluster, CPUZone, CPUAverage, GPUAverage, PowerAverage, GasGauge } Source;
typedef struct { const char *id, *label; Source source; } ThermalChannel;

// Mac15,7 (MacBookPro20,5). Each core/cluster number is the model-specific
// display mapping; the SMC key stays the persistent ID for existing presets.
static const ThermalChannel channels[] = {
    {"Te05", "CPU Efficiency Core 1", CPUCore},
    {"Te0P", "CPU Efficiency Core 2", CPUCore},
    {"Te0H", "CPU Efficiency Core 3", CPUCore},
    {"Te04", "CPU Efficiency Core 4", CPUCore},
    {"Te0S", "CPU Efficiency Core 5", CPUCore},
    {"Te0U", "CPU Efficiency Core 6", CPUCore},
    {"Tp05", "CPU Performance Core 1", CPUCore},
    {"Tp0D", "CPU Performance Core 2", CPUCore},
    {"Tp0L", "CPU Performance Core 3", CPUCore},
    {"Tp0S", "CPU Performance Core 4", CPUCore},
    {"Tp17", "CPU Performance Core 5", CPUCore},
    {"Tp1F", "CPU Performance Core 6", CPUCore},
    {"Tp0V", "CPU Zone Tp0V", CPUZone},
    {"Tg05", "GPU Cluster 1", GPUCluster},
    {"Tg0D", "GPU Cluster 2", GPUCluster},
    {"Tg0v", "GPU Cluster 3", GPUCluster},
    {"Tg1B", "GPU Cluster 4", GPUCluster},
    {"TW0P", "Airport Proximity", Chassis},
    {"TPMP", "Power Supply Proximity", Chassis},
    {"Ts0P", "Trackpad", Chassis},
    {"Ts1P", "Trackpad Actuator", Chassis},
    {"TB0T", "Battery", Chassis},
    {"TB1T", "Battery Sensor 1", Chassis},
    {"TB2T", "Battery Sensor 2", Chassis},
    {"cpu.average", "CPU Core Average", CPUAverage},
    {"gpu.average", "GPU Clusters Average", GPUAverage},
    {"pmu.average", "Power Manager Die Average", PowerAverage},
    {"battery.gas-gauge", "Battery Gas Gauge", GasGauge}
};
enum { ChannelCount = sizeof(channels) / sizeof(channels[0]) };

// Any other Mac: averages over the die zones its controller lists, without names for single cores.
static const ThermalChannel averages[] = {
    {"cpu.average", "CPU Average", CPUAverage},
    {"gpu.average", "GPU Average", GPUAverage}
};

int FMThermalCount(void) {
    if (FMIsMac15_7()) return ChannelCount;
    const char (*keys)[5];
    const int found = FMDieKeys(FMSharedSMC(), &keys);
    bool cpu = false, gpu = false;
    for (int i = 0; i < found; ++i) *(keys[i][1] == 'g' ? &gpu : &cpu) = true;
    return cpu ? 1 + gpu : 0;
}

static const ThermalChannel *channel(int i) {
    if (i < 0 || i >= FMThermalCount()) return NULL;
    return FMIsMac15_7() ? &channels[i] : &averages[i];
}

const char *FMThermalID(int i) {
    const ThermalChannel *found = channel(i);
    return found ? found->id : NULL;
}

const char *FMThermalLabel(int i) {
    const ThermalChannel *found = channel(i);
    return found ? found->label : NULL;
}

static bool usable(double value, bool die) {
    return isfinite(value) && value > 0 && value <= 125 && (!die || value >= 15);
}

static void readAverages(double *celsius, int capacity, const bool *wanted) {
    double sums[2] = {0};
    unsigned counts[2] = {0};
    io_connect_t connection = FMSharedSMC();
    const char (*keys)[5];
    const int found = FMDieKeys(connection, &keys);
    for (int i = 0; i < found; ++i) {
        const int group = keys[i][1] == 'g';
        double value;
        // Idle zones are switched off and report nonsense, so a mean over the plausible ones is all there is.
        if (group >= capacity || (wanted && !wanted[group]) ||
            !FMReadNumber(connection, keys[i], &value) || !usable(value, true)) continue;
        sums[group] += value;
        ++counts[group];
    }
    for (int i = 0; i < 2 && i < capacity; ++i) if (counts[i] > 0) celsius[i] = sums[i] / counts[i];
}

static IOHIDEventSystemClientRef makeTemperatureClient(void) {
    if (!IOHIDEventSystemClientCreate || !IOHIDEventSystemClientSetMatching ||
        !IOHIDServiceClientCopyEvent || !IOHIDEventGetFloatValue) return NULL;
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!client) return NULL;
    int page = 0xff00, usage = 5;
    CFNumberRef pageNumber = CFNumberCreate(NULL, kCFNumberIntType, &page);
    CFNumberRef usageNumber = CFNumberCreate(NULL, kCFNumberIntType, &usage);
    const void *keys[] = { CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage") };
    const void *values[] = { pageNumber, usageNumber };
    CFDictionaryRef matching = CFDictionaryCreate(NULL, keys, values, 2,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    IOHIDEventSystemClientSetMatching(client, matching);
    CFRelease(matching);
    CFRelease(pageNumber);
    CFRelease(usageNumber);
    return client;
}

static void readHIDTemperatures(double *battery, double *power) {
    // This function runs on the serial thermal queue. Keep one filtered
    // client, but discover its current services again after sleep or hotplug.
    static IOHIDEventSystemClientRef client;
    if (!client) client = makeTemperatureClient();
    if (!client) return;
    CFArrayRef devices = IOHIDEventSystemClientCopyServices(client);
    if (!devices || CFArrayGetCount(devices) == 0) {
        if (devices) CFRelease(devices);
        CFRelease(client);
        client = NULL;
        return;
    }
    double sums[2] = {0};
    int counts[2] = {0};
    for (CFIndex i = 0; i < CFArrayGetCount(devices); ++i) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(devices, i);
        CFTypeRef product = IOHIDServiceClientCopyProperty(service, CFSTR("Product"));
        if (!product) continue;
        char name[32] = "";
        if (CFGetTypeID(product) == CFStringGetTypeID())
            CFStringGetCString((CFStringRef)product, name, sizeof(name), kCFStringEncodingUTF8);
        CFRelease(product);
        int group;
        if (strcmp(name, "gas gauge battery") == 0) group = 0;
        else if (!strncmp(name, "PMU tdie", 8) && strlen(name) == 9 && strchr("1245678", name[8])) group = 1;
        else continue;
        const int temperatureEvent = 15;
        CFTypeRef event = IOHIDServiceClientCopyEvent(service, temperatureEvent, 0, 0);
        if (!event) continue;
        double v = IOHIDEventGetFloatValue(event, temperatureEvent << 16);
        CFRelease(event);
        if (usable(v, group == 1)) { sums[group] += v; counts[group]++; }
    }
    CFRelease(devices);
    if (counts[0] > 0) *battery = sums[0] / counts[0];
    if (counts[1] > 0) *power = sums[1] / counts[1];
}

void FMReadThermals(double *celsius, int capacity, const bool *wanted) {
    if (!celsius || capacity <= 0) return;
    for (int i = 0; i < capacity; ++i) celsius[i] = NAN;
    if (!FMIsMac15_7()) { readAverages(celsius, capacity, wanted); return; }
    bool cpu = !wanted, gpu = !wanted, hid = !wanted;
    for (int i = 0; wanted && i < capacity && i < ChannelCount; ++i) {
        if (!wanted[i]) continue;
        if (channels[i].source == CPUAverage) cpu = true;
        if (channels[i].source == GPUAverage) gpu = true;
        if (channels[i].source == PowerAverage || channels[i].source == GasGauge) hid = true;
    }
    double samples[ChannelCount];
    double cpuSum = 0, gpuSum = 0, power = NAN, battery = NAN;
    unsigned cpuCount = 0, gpuCount = 0;
    io_connect_t connection = FMSharedSMC();
    for (int i = 0; i < ChannelCount; ++i) {
        const ThermalChannel *ch = &channels[i];
        samples[i] = NAN;
        if (ch->source >= CPUAverage || !connection) continue;
        bool needed = !wanted || (i < capacity && wanted[i]) || (ch->source == CPUCore && cpu) || (ch->source == GPUCluster && gpu);
        if (!needed) continue;
        double value;
        if (!FMReadNumber(connection, ch->id, &value) || !usable(value, ch->source != Chassis)) continue;
        samples[i] = value;
        if (ch->source == CPUCore) { cpuSum += value; ++cpuCount; }
        if (ch->source == GPUCluster) { gpuSum += value; ++gpuCount; }
    }
    if (hid) readHIDTemperatures(&battery, &power);
    // Require the entire model's core/cluster set for a mean. A missing die
    // must not silently bias the average feeding an existing temperature rule.
    for (int i = 0; i < capacity && i < ChannelCount; ++i) {
        switch (channels[i].source) {
        case CPUAverage:   celsius[i] = cpuCount == 12 ? cpuSum / cpuCount : NAN; break;
        case GPUAverage:   celsius[i] = gpuCount == 4 ? gpuSum / gpuCount : NAN; break;
        case PowerAverage: celsius[i] = power; break;
        case GasGauge:     celsius[i] = battery; break;
        default:           celsius[i] = samples[i]; break;
        }
    }
}
