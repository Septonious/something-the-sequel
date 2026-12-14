vec3 nvec3(vec4 pos) {
    return pos.xyz / pos.w;
}

vec4 nvec4(vec3 pos) {
    return vec4(pos.xyz, 1.0);
}

float cdist(vec2 coord) {
    return max(abs(coord.x - 0.5), abs(coord.y - 0.5)) * 2.0;
}

const float errMult = 2.2;

vec4 rayTrace(sampler2D depthtex, vec3 viewPos, vec3 normal, float dither, float fresnel, out float border, int refSamples, int samples, float refMult, float incMult) {
    vec3 pos = vec3(0.0);
    bool hit = false;

    vec3 start = viewPos + normal * (0.075 + (1.0 - fresnel) * length(viewPos) * 0.125);

    vec3 rayDir = 0.5 * reflect(normalize(viewPos), normalize(normal));
    vec3 viewPosRT = viewPos + rayDir;
    vec3 rayPos = rayDir;
    int refinementPasses = 0;

    for (int i = 0; i < samples; i++) {
        if (viewPosRT.z >= -near) break;
        pos = nvec3(gbufferProjection * vec4(viewPosRT, 1.0)) * 0.5 + 0.5;

        if (any(lessThanEqual(pos.xy, vec2(0.0))) || any(greaterThanEqual(pos.xy, vec2(1.0)))) break;

        float sceneDepth = texture2D(depthtex, pos.xy).r;
        vec3 rfragpos = vec3(pos.xy, sceneDepth);
        rfragpos = nvec3(gbufferProjectionInverse * vec4(rfragpos * 2.0 - 1.0, 1.0));

        float err = length(viewPosRT - rfragpos);
        float lVector = length(rayDir) * pow(length(rayPos), 0.1) * errMult;

        if (err < lVector) {
            refinementPasses++;

            if (refinementPasses >= refSamples) {
                hit = sceneDepth > 0.56 && sceneDepth < 1.0 && pos.z > 0.0 && pos.z < 1.0;
                break;
            }
            rayPos -= rayDir;
            rayDir *= refMult;
        }

        rayDir *= incMult;
        rayPos += rayDir * (0.15 * dither + 0.85);
        viewPosRT = start + rayPos;
    }

    border = cdist(pos.st);

    // The RGB opaque capture has no alpha channel. Export real trace success
    // so a miss cannot replace the environment with an arbitrary screen texel.
    return vec4(pos, float(hit));
}
