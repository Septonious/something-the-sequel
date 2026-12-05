#ifndef SOLAS_MOVING_BUFFER_INCLUDED
#define SOLAS_MOVING_BUFFER_INCLUDED
const int giMovingSamples = 4;

// SSBO 0 is the irradiance job queue during shadowcomp. After that dispatch,
// it is dead until giLink resets its header next frame. Reuse its allocation.
layout(std430, binding = 0) GI_MOVING_ACCESS buffer giMovingBuffer {
    vec4 movingHeader;
    vec4 movingRecords[8]; // position + validity, then weighted RGB flux
    float movingWeights[];
};
#endif
