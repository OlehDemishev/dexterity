/* Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1),
 * MIT License, Copyright (c) 2026 Huntly Digital. See THIRD-PARTY-NOTICES.md. Reads only: nothing here writes to the SMC. */
#include "InternalDriveThermals.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/IOStorageDeviceCharacteristics.h>
#include <IOKit/storage/IOStorageProtocolCharacteristics.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#include <math.h>

static CFTypeRef property(io_service_t device, CFStringRef name) {
    return IORegistryEntryCreateCFProperty(device, name, kCFAllocatorDefault, 0);
}

static CFStringRef dictionaryString(CFTypeRef dictionary, CFStringRef key) {
    if (!dictionary || CFGetTypeID(dictionary) != CFDictionaryGetTypeID()) return NULL;
    CFTypeRef value = CFDictionaryGetValue(dictionary, key);
    return value && CFGetTypeID(value) == CFStringGetTypeID() ? value : NULL;
}

static bool internalModel(io_service_t device, char *model, int capacity) {
    CFTypeRef properties = property(device, CFSTR(kIOPropertyProtocolCharacteristicsKey));
    CFStringRef location = dictionaryString(properties, CFSTR(kIOPropertyPhysicalInterconnectLocationKey));
    bool internal = location && CFEqual(location, CFSTR(kIOPropertyInternalKey));
    if (properties) CFRelease(properties);
    if (!internal) return false;

    properties = property(device, CFSTR(kIOPropertyDeviceCharacteristicsKey));
    CFStringRef name = dictionaryString(properties, CFSTR(kIOPropertyProductNameKey));
    bool copied = name && CFStringGetLength(name) > 0 &&
        CFStringGetCString(name, model, capacity, kCFStringEncodingUTF8);
    if (properties) CFRelease(properties);
    return copied;
}

static double compositeTemperature(io_service_t device) {
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    if (IOCreatePlugInInterfaceForService(device, kIONVMeSMARTUserClientTypeID,
            kIOCFPlugInInterfaceID, &plugin, &score) != kIOReturnSuccess || !plugin) {
        return NAN;
    }
    IONVMeSMARTInterface **smart = NULL;
    HRESULT result = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID), (LPVOID *)&smart);
    double celsius = NAN;
    if (result == S_OK && smart) {
        NVMeSMARTData data = {0};
        if ((*smart)->SMARTReadData(smart, &data) == kIOReturnSuccess) {
            uint16_t kelvin = CFSwapInt16LittleToHost(data.TEMPERATURE);
            double reading = kelvin - 273.15;
            if (reading >= -40 && reading <= 125) celsius = reading;
        }
        (*smart)->Release(smart);
    }
    IODestroyPlugInInterface(plugin);
    return celsius;
}

bool FMReadInternalDriveTemperature(char *model, int capacity, double *celsius) {
    if (!model || capacity <= 0 || !celsius) return false;
    model[0] = '\0';
    *celsius = NAN;
    io_iterator_t devices = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IONVMeBlockStorageDevice"),
            &devices) != kIOReturnSuccess) return false;
    bool found = false;
    io_service_t device;
    while (!found && (device = IOIteratorNext(devices)) != IO_OBJECT_NULL) {
        found = internalModel(device, model, capacity);
        if (found) *celsius = compositeTemperature(device);
        IOObjectRelease(device);
    }
    IOObjectRelease(devices);
    return found;
}
