#ifndef CMULTITOUCH_H
#define CMULTITOUCH_H

#include <stdint.h>

// Structs of the private MultitouchSupport.framework.
// Layout taken from open-source projects (MiddleClick, OpenMultitouchSupport).
// Apple does not document it: if coordinates go wrong after a macOS update,
// check this struct first.

typedef struct {
    float x;
    float y;
} MTPoint;

typedef struct {
    MTPoint position;
    MTPoint velocity;
} MTVector;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;   // finger id, stable while the finger stays down
    int32_t state;        // 1..7: from "approaching" to "lifting"
    int32_t fingerID;
    int32_t handID;
    MTVector normalized;  // 0..1 coordinates, origin bottom-left
    float size;           // contact area
    int32_t zero1;
    float angle;
    float majorAxis;
    float minorAxis;
    MTVector absolute;    // millimetres
    int32_t zero2[2];
    float zDensity;
} MTFinger;

#endif
