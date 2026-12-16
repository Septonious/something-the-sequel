uniform sampler2D colortex8;

const float skyCaptureSize = float(REFLECTION_CAPTURE_RESOLUTION);

vec3 skyCaptureDirection(vec2 coord) {
    #ifdef END
        vec2 p = coord * 2.0 - 1.0;
        vec3 n = vec3(p.x, 1.0 - abs(p.x) - abs(p.y), p.y);

        if (n.y < 0.0) n.xz = (1.0 - abs(n.zx)) * mix(vec2(-1.0), vec2(1.0), greaterThanEqual(n.xz, vec2(0.0)));

        return normalize(n);
    #else
        vec2 square = coord * 2.0 - 1.0;
        vec2 diamond = vec2(square.x + square.y, square.x - square.y) * 0.5;

        return normalize(vec3(diamond.x, 1.0 - abs(diamond.x) - abs(diamond.y), diamond.y));
    #endif
}

vec2 skyCaptureCoord(vec3 direction) {
    #ifdef END
        vec3 n = direction / max(abs(direction.x) + abs(direction.y) + abs(direction.z), 1e-6);
        vec2 p = n.xz;

        if (n.y < 0.0) p = (1.0 - abs(p.yx)) * mix(vec2(-1.0), vec2(1.0), greaterThanEqual(p, vec2(0.0)));
        vec2 margin = 0.5 / vec2(textureSize(colortex8, 0));

        return clamp(p * 0.5 + 0.5, margin, 1.0 - margin);
    #else
        direction.y = max(direction.y, 0.0);

        vec2 diamond = direction.xz / max(abs(direction.x) + direction.y + abs(direction.z), 0.0001);

        vec2 uv = clamp(vec2(diamond.x + diamond.y, diamond.x - diamond.y) * 0.5 + 0.5, 0.5 / skyCaptureSize, 1.0 - 0.5 / skyCaptureSize);
        #if defined VX_SUPPORT && defined CIRRUS_CLOUDS && defined VOLUMETRIC_CLOUDS
             uv.y *= 0.5;
        #endif

        return uv;
    #endif
}

vec3 getSkyCapture(vec3 direction) {
    return texture2D(colortex8, skyCaptureCoord(direction)).rgb;
}
