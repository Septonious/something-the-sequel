#ifndef SOLAS_END_EVENTS
#define SOLAS_END_EVENTS

#if defined END && defined END_GAS_PERSISTENT
const int END_EVENT_CAPACITY = 8;
const uint END_EVENT_MAGIC = 0x53454E44u;
const float END_EVENT_LIFETIME = 180.0;

// std430: four vec4 values, exactly 64 bytes per event.
struct EndNebulaEvent {
    vec4 axisAge;   // World direction; elapsed seconds since capture.
    vec4 evolution; // Radius, width, monotonic flash progress, state (0/1/2).
    vec4 tintSeed;  // Flash RGB; deterministic per-event seed in [0, 1).
    vec4 timers;    // Seconds since off, active seconds, two internal carries.
};

// Exactly 544 bytes: two 16-byte headers followed by eight 64-byte records.
// setup2 initializes once; screen resizing must preserve the existing pool.
// begin1 is the only writer during normal rendering. Later passes only read.
layout(std430, binding = 7)
#ifndef END_EVENTS_WRITE
readonly
#endif
buffer EndEventStorage {
    uvec4 endEventControl; // Magic, last frame, sequence number, active slot + 1.
    vec4 endEventInput;    // Previous active, previous intensity, cache ready, reserved.
    EndNebulaEvent endNebulaEvents[END_EVENT_CAPACITY];
};
#endif

#endif
