#ifndef SOLAS_END_PORTAL
#define SOLAS_END_PORTAL

#include "/lib/atmosphere/nebulaNoise.glsl"

// Solas v3's eight portal layers, shared by End portals and gateways.
// The packed noise's coherent R channel has a different mean and contrast;
// restore the old range before applying v3's multiplicative nebula shaping.
float endPortalNoise(vec2 coord) {
    return clamp(0.456 + (nebulaNoise(coord, 0) - 0.5) * 1.275, 0.0, 1.0);
}

vec3 endPortalNebula(vec2 coord) {
    float colorMixer = endPortalNoise(coord * 0.25);
    float density = endPortalNoise(coord * 0.50) * colorMixer;
    density *= endPortalNoise(coord * 0.125) * 4.0;

    // Keep the original portal palette independent of the new sky nebula.
    const vec3 warm = vec3(208.0, 132.0, 44.0) * (2.60 / 255.0);
    const vec3 cool = vec3(32.0, 244.0, 184.0) * (1.60 / 255.0);
    vec3 nebula = mix(warm * warm, cool * cool, pow4(colorMixer) * 6.0);
    nebula *= density * density;

    return nebula * length(nebula) * 3.0;
}

vec3 getEndPortalColor(vec3 viewPos, vec3 worldPos, vec3 viewNormal) {
    const vec3 portalColors[8] = vec3[](
        vec3(0.35, 0.65, 0.75),
        vec3(0.60, 0.75, 1.10),
        vec3(0.45, 0.80, 0.90),
        vec3(0.35, 1.05, 1.85),
        vec3(0.75, 0.85, 0.65),
        vec3(0.40, 0.55, 0.80),
        vec3(0.50, 0.65, 1.00),
        vec3(0.55, 0.45, 0.80)
    );

    vec3 portal = vec3(END_AMBIENT_R, END_AMBIENT_G, END_AMBIENT_B)
                * (END_AMBIENT_INTENSITY * 0.25 / 255.0);
    vec3 worldNormal = abs(mat3(gbufferModelViewInverse) * viewNormal);
    vec3 ray = mat3(gbufferModelViewInverse) * viewPos;
    vec3 origin = gbufferModelViewInverse[3].xyz;

    // Horizontal End portals and all three gateway face orientations use the
    // same projection as v3. Normalization cancels in the component ratio.
    int faceAxis = worldNormal.y > 0.95 ? 1 : (worldNormal.x > 0.90 ? 0 : 2);
    vec2 cameraPlane = faceAxis == 1 ? cameraPosition.xz
                     : faceAxis == 0 ? cameraPosition.yz : cameraPosition.yx;
    float planeDistance = worldPos[faceAxis];
    float planeSign = planeDistance < 0.0 ? 1.0 : -1.0;

    for (int layer = 1; layer <= 8; layer++) {
        float depth = float(layer) * 1.5;
        vec3 layerRay = ray * (depth + 1.0) + origin;
        vec2 planeRay = faceAxis == 1 ? layerRay.xz
                      : faceAxis == 0 ? layerRay.yz : layerRay.yx;
        float divisor = layerRay[faceAxis];
        divisor = (divisor < 0.0 ? -1.0 : 1.0) * max(abs(divisor), 0.0001);
        vec2 position = planeRay / divisor * (0.05 * planeSign)
                      * (abs(planeDistance) + depth) - cameraPlane * 0.05;

        float rotation = radians(0.21 - 0.0839 * float(layer));
        float cosine = cos(rotation), sine = sin(rotation);
        float speed = 0.000025 * pow2(16.0 - float(layer));
        vec2 animation = vec2(0.0, fract((frameTimeCounter + 1000.0)
                         * (float(layer) + 8.0) * 0.125 * speed));
        vec2 coord = mat2(cosine, sine, -sine, cosine) * position + animation;

        if ((layer & 1) != 0) coord = coord.yx + vec2(-1.0, 1.0) * animation.y;

        float weight = 1.0 / (25.0 + float(layer));

        if (layer > 6) portal += endPortalNebula(coord) * weight;

        vec3 stars = pow(max(texture2D(gtexture, coord * 2.0).rgb
                       * portalColors[layer - 1], vec3(0.0)), vec3(0.75));
        portal += stars * length(stars) * (weight * 12.0);
    }

    return max(portal, vec3(0.0));
}

#endif
