vec2 neighbourOffsets[8] = vec2[8](
    vec2(0.0, -1.0),
    vec2(-1.0, 0.0),
    vec2(1.0, 0.0),
    vec2(0.0, 1.0),
    vec2(-1.0, -1.0),
    vec2(1.0, -1.0),
    vec2(-1.0, 1.0),
    vec2(1.0, 1.0)
);

//Catmull-Rom sampling from Filmic SMAA presentation
vec4 textureCatmullRom(sampler2D colortex, vec2 coord, vec2 view) {
    vec2 position = coord * view;
    vec2 centerPosition = floor(position - 0.5) + 0.5;
    vec2 diff = position - centerPosition;
    vec2 diff2 = diff * diff;
    vec2 diff3 = diff * diff2;

    const float c = 0.7;
    vec2 w0 = -c * diff3 + 2.0 * c * diff2 - c * diff;
    vec2 w1 = (2.0 - c) * diff3 - (3.0 - c) * diff2 + 1.0;
    vec2 w2 = - (2.0 - c) * diff3 + (3.0 - 2.0 * c) * diff2 + c * diff;
    vec2 w3 = c * diff3 - c * diff2;

    vec2 w12 = w1 + w2;
    vec2 tc12 = (centerPosition + w2 / w12) / view;

    vec2 tc0 = (centerPosition - 1.0) / view;
    vec2 tc3 = (centerPosition + 2.0) / view;

    // The existing history taps already read RGBA. The red channel is the
    // reactive coverage; reject the exact footprint used by the color filter.
    vec4 t0 = texture2DLod(colortex, vec2(tc12.x, tc0.y), 0);
    vec4 t1 = texture2DLod(colortex, vec2(tc0.x, tc12.y), 0);
    vec4 t2 = texture2DLod(colortex, vec2(tc12.x, tc12.y), 0);
    vec4 t3 = texture2DLod(colortex, vec2(tc3.x, tc12.y), 0);
    vec4 t4 = texture2DLod(colortex, vec2(tc12.x, tc3.y), 0);
    vec4 color = vec4(t0.gba, 1.0) * (w12.x * w0.y) +
                 vec4(t1.gba, 1.0) * (w0.x * w12.y) +
                 vec4(t2.gba, 1.0) * (w12.x * w12.y) +
                 vec4(t3.gba, 1.0) * (w3.x * w12.y) +
                 vec4(t4.gba, 1.0) * (w12.x * w3.y);
    float reactive = max(max(max(t0.r, t1.r), max(t2.r, t3.r)), t4.r);
    return vec4(reactive, color.rgb / color.a);
}

vec3 RGBToYCoCg(vec3 color) {
    return vec3(
        color.r * 0.25 + color.g * 0.5 + color.b * 0.25,
        color.r * 0.5 - color.b * 0.5,
        color.r * -0.25 + color.g * 0.5 + color.b * -0.25
    );
}

vec3 YCoCgToRGB(vec3 color) {
    float n = color.r - color.b;
    return vec3(n + color.g, color.r + color.b, n - color.g);
}

vec3 ClipAABB(vec3 q, vec3 minAABB, vec3 maxAABB) {
    vec3 clipP = (maxAABB + minAABB) * 0.5;
    vec3 clipE = (maxAABB - minAABB) * 0.5 + 0.00000001;

    vec3 clipV = q - vec3(clipP);
    vec3 unitV = clipV.xyz / clipE;
    vec3 unitA = abs(unitV);
    float maxUnit = max(unitA.x, max(unitA.y, unitA.z));

    if (maxUnit > 1.0) return vec3(clipP) + clipV / maxUnit;
    else return q;
}

vec3 NeighbourhoodClipping(vec3 color, vec3 tempColor, vec2 view) {
    vec3 minclr = RGBToYCoCg(color);
    vec3 maxclr = minclr;

    for (int i = 0; i < 8; i++) {
        vec2 offset = neighbourOffsets[i] * view;
        vec3 clr = texture2DLod(colortex1, texCoord + offset, 0.0).rgb;

        clr = RGBToYCoCg(clr);
        minclr = min(minclr, clr);
        maxclr = max(maxclr, clr);
    }

    tempColor = RGBToYCoCg(tempColor);
    tempColor = ClipAABB(tempColor, minclr, maxclr);

    return YCoCgToRGB(tempColor);
}

vec4 TemporalAA(inout vec3 color, float tempData, float z1) {
    vec2 view = vec2(viewWidth, viewHeight);
    vec3 coord = vec3(texCoord, z1);
    vec2 prvCoord = Reprojection(coord);

    #ifdef GI
    // A previous particle or moving light must not be reprojected into the clean scene.
    if (tempData > 0.5 || any(lessThanEqual(prvCoord, vec2(0.0))) || any(greaterThanEqual(prvCoord, vec2(1.0)))) return vec4(tempData, color);
    #endif
    vec4 history = textureCatmullRom(colortex2, prvCoord, view);
    #ifdef GI
    // Positive interpolated coverage means at least one sampled history texel
    // was reactive. This costs no additional history texture fetches.
    if (history.r > 0.0) return vec4(tempData, color);
    #endif
    vec3 tempColor = history.gba;

    if (tempColor == vec3(0.0)) {
        color = texture2DLod(colortex1, texCoord, 0).rgb;
        return vec4(tempData, color);
    }

    tempColor = NeighbourhoodClipping(color, tempColor, 1.0 / view);

    vec2 velocity = (texCoord - prvCoord.xy) * view;
    float blendFactor = float(
        prvCoord.x > 0.0 && prvCoord.x < 1.0 &&
        prvCoord.y > 0.0 && prvCoord.y < 1.0
    );
    blendFactor *= exp(-length(velocity)) * 0.5 + 0.4;

    #ifdef END
    // React to an actual lighting step, not to the full 5-19 second event.
    // The normalized diffuse history already follows the pulse at display.
    blendFactor *= 1.0 - clamp(endFlashLightingChange() * 8.0, 0.0, 1.0);
    #endif
    color = mix(color, tempColor, blendFactor);

    return vec4(tempData, color);
}
