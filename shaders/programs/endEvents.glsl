#include "/lib/common.glsl"

layout(local_size_x = 1, local_size_y = 1, local_size_z = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);

#if defined END && defined END_GAS_PERSISTENT
#define END_EVENTS_WRITE
#include "/lib/atmosphere/endEvents.glsl"
#include "/lib/atmosphere/endGasMotion.glsl"

uniform int frameCounter;
uniform float frameTime;
uniform mat4 gbufferModelViewInverse;

void clearEndEvent(int slot) {
    endNebulaEvents[slot] = EndNebulaEvent(vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0));
}

void initializeEndEvents() {
    for (int slot = 0; slot < END_EVENT_CAPACITY; slot++) clearEndEvent(slot);

    endEventControl = uvec4(END_EVENT_MAGIC, 0xFFFFFFFFu, 0u, 0u);
    endEventInput = vec4(0.0, 0.0, 1.0, 0.0);
}

bool finiteEndEvent(EndNebulaEvent event) {
    return !any(isnan(event.axisAge)) && !any(isinf(event.axisAge))
        && !any(isnan(event.evolution)) && !any(isinf(event.evolution))
        && !any(isnan(event.tintSeed)) && !any(isinf(event.tintSeed))
        && !any(isnan(event.timers)) && !any(isinf(event.timers));
}

// Compensation keeps the three-minute boundary accurate even at high FPS.
// The clock uses frame durations, so frameTimeCounter's hourly wrap is irrelevant.
void advanceEndEventClock(inout float elapsed, inout float carry, float delta) {
    precise float increment = delta - carry;
    precise float next = elapsed + increment;
    precise float correction = (next - elapsed) - increment;
    carry = correction;
    elapsed = next;
}

void retireEndEvent(int slot) {
    endNebulaEvents[slot].evolution.w = 2.0;
    endNebulaEvents[slot].timers.x = 0.0;
    endNebulaEvents[slot].timers.z = 0.0;
}

void growEndEvent(inout EndNebulaEvent event, float progress) {
    event.evolution.z = max(event.evolution.z, progress);
    float travel = clamp((event.evolution.z - 0.035) / 0.965, 0.0, 1.0);
    float expansion = pow(travel, 0.65);
    event.evolution.x = max(event.evolution.x, mix(endGasBirthRadius, endGasBurstRadius, expansion));
    event.evolution.y = max(event.evolution.y, mix(0.022, endGasBurstWidth, expansion));
}

int allocateEndEvent() {
    int oldest = 0;
    float oldestAge = -1.0;

    for (int slot = 0; slot < END_EVENT_CAPACITY; slot++) {
        EndNebulaEvent event = endNebulaEvents[slot];
        if (event.evolution.w == 0.0) return slot;

        if (event.evolution.w == 2.0 && event.timers.x > oldestAge) {
            oldest = slot;
            oldestAge = event.timers.x;
        }
    }

    return oldest;
}

void updateEndEvents() {
    if (endEventControl.x != END_EVENT_MAGIC) initializeEndEvents();

    uint frame = uint(frameCounter);
    if (endEventControl.y == frame) return;
    endEventControl.y = frame;

    // Keep ordinary low-FPS frame durations intact. Invalid input is ignored;
    // a single very long application stall advances by at most five seconds.
    float delta = isnan(frameTime) || isinf(frameTime) ? 0.0 : clamp(frameTime, 0.0, 5.0);
    bool nativeActive = !isnan(endFlashIntensity) && !isinf(endFlashIntensity) && endFlashIntensity > 0.0;
    float progress = isnan(endFlashProgress) || isinf(endFlashProgress) ? 0.0 : clamp(endFlashProgress, 0.0, 1.0);
    vec3 axis = mat3(gbufferModelViewInverse) * endFlashPosition;
    float axisLengthSquared = dot(axis, axis);
    bool validAxis = !isnan(axisLengthSquared) && !isinf(axisLengthSquared) && axisLengthSquared > 0.000001;
    if (validAxis) axis *= inversesqrt(axisLengthSquared);

    int activeSlot = endEventControl.w > 0u && endEventControl.w <= uint(END_EVENT_CAPACITY)
               ? int(endEventControl.w) - 1 : -1;

    if (activeSlot >= 0 && (endNebulaEvents[activeSlot].evolution.w != 1.0
                    || !finiteEndEvent(endNebulaEvents[activeSlot]))) activeSlot = -1;

    // Native previous intensity may remain zero throughout the first game
    // tick. The stored edge prevents one event being inserted every render.
    bool directionChanged = activeSlot >= 0 && validAxis
                         && dot(axis, endNebulaEvents[activeSlot].axisAge.xyz) < 0.9995;
    bool capture = nativeActive && validAxis
                && (endEventInput.x < 0.5 || activeSlot < 0 || directionChanged);
    int justRetired = -1;

    if (activeSlot >= 0 && (!nativeActive || directionChanged)) {
        retireEndEvent(activeSlot);
        justRetired = activeSlot;
        activeSlot = -1;
    }

    for (int slot = 0; slot < END_EVENT_CAPACITY; slot++) {
        EndNebulaEvent event = endNebulaEvents[slot];
        if (event.evolution.w == 0.0) continue;

        if (!finiteEndEvent(event) || (event.evolution.w != 1.0 && event.evolution.w != 2.0)) {
            clearEndEvent(slot);
            continue;
        }

        advanceEndEventClock(event.axisAge.w, event.timers.w, delta);

        if (event.evolution.w == 1.0 && slot == activeSlot) {
            event.timers.y = event.axisAge.w;
            growEndEvent(event, progress);
        } else {
            // Recover an orphaned active record without creating immortal gas.
            if (event.evolution.w == 1.0) {
                event.evolution.w = 2.0;
                event.timers.x = 0.0;
                event.timers.z = 0.0;
                justRetired = slot;
            }

            if (slot != justRetired) advanceEndEventClock(event.timers.x, event.timers.z, delta);

            if (event.timers.x >= END_EVENT_LIFETIME) {
                clearEndEvent(slot);
                continue;
            }

            // Cooled gas continues a very slow outward drift. No stage reverses
            // the radius, and the renderer can independently cool its radiance.
            event.evolution.x = min(1.02, event.evolution.x + delta * 0.001);
            event.evolution.y = max(event.evolution.y, event.evolution.x * 0.24);
        }

        endNebulaEvents[slot] = event;
    }

    if (capture) {
        activeSlot = allocateEndEvent();
        clearEndEvent(activeSlot);
        endEventControl.z += 1u;
        uint serial = endEventControl.z;
        serial ^= serial >> 16u;
        serial *= 0x7FEB352Du;
        serial ^= serial >> 15u;
        serial *= 0x846CA68Bu;
        serial ^= serial >> 16u;
        float seed = float(serial & 0x00FFFFFFu) / 16777216.0;
        EndNebulaEvent event = EndNebulaEvent(vec4(axis, 0.0), vec4(0.0, 0.0, 0.0, 1.0),
                                             vec4(endFlashTint, seed), vec4(0.0));
        growEndEvent(event, progress);
        endNebulaEvents[activeSlot] = event;
    }

    endEventControl.w = activeSlot >= 0 ? uint(activeSlot + 1) : 0u;
    endEventInput.x = nativeActive ? 1.0 : 0.0;
    endEventInput.y = nativeActive ? endFlashIntensity : 0.0;
}
#endif

void main() {
    #if defined END && defined END_GAS_PERSISTENT
    #ifdef END_EVENTS_SETUP
    // The setup pass also runs on resize. Its initialized fixed-size storage
    // and existing remnants must survive that invocation.
    if (endEventControl.x != END_EVENT_MAGIC) initializeEndEvents();
    endEventInput.z = 1.0;
    #else
    updateEndEvents();
    #endif
    #endif
}
