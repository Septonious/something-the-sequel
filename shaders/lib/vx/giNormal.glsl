#ifdef TAA
#include "/lib/antialiasing/jitterPattern.glsl"
#endif

// Jitter is applied in clip space. UV displacement is half the NDC displacement.
vec2 giJitterUV(int frame) {
    #ifdef TAA
    return jitterOffsets8[0] * 0.5 / vec2(textureSize(depthtex0, 0));
    #else
    return vec2(0.0);
    #endif
}

vec3 giToView(vec3 screenPos) {
    return ToView(vec3(screenPos.xy - giJitterUV(frameCounter), screenPos.z));
}

// Convert a GI texel to the actual full-resolution depth sample selected by gather.
vec2 giDepthCoord(vec2 giUV) {
    vec2 viewSize = vec2(textureSize(depthtex0, 0));
    return (floor(giUV * viewSize - 0.5) + 0.5) / viewSize;
}

// Continuous confidence at the existing plane-reprojection boundary.
float giPlaneHistoryConfidence(float offset, float tolerance) {
    return 1.0 - smoothstep(0.5, 1.0, abs(offset) / max(tolerance, 1e-6));
}

float giDepthScale(float depth) {
    return gbufferProjectionInverse[2].w * (depth * 2.0 - 1.0) + gbufferProjectionInverse[3].w;
}

bool giThinAxis(float scale, float ahead, float aheadFar, float behind, float behindFar, float limit) {
    vec4 steps = scale / vec4(ahead, aheadFar, behind, behindFar) - 1.0;

    return (steps.x > limit && (steps.z > limit || steps.w > limit)) || (steps.z > limit && steps.y > limit) || (steps.x < -limit && (steps.z < -limit || steps.w < -limit)) || (steps.z < -limit && steps.y < -limit);
}

vec3 giViewNormal(vec2 coord, vec3 viewPos, out bool thin) {
    vec2 pixelSize = 1.0 / vec2(textureSize(depthtex0, 0));
    vec2 stepX = vec2(pixelSize.x, 0.0);
    vec2 stepY = vec2(0.0, pixelSize.y);
    float depth = texture2D(depthtex0, coord).r;
    float depthRight = texture2D(depthtex0, coord + stepX).r;
    float depthLeft = texture2D(depthtex0, coord - stepX).r;
    float depthUp = texture2D(depthtex0, coord + stepY).r;
    float depthDown = texture2D(depthtex0, coord - stepY).r;
    float depthRightFar = texture2D(depthtex0, coord + stepX * 2.0).r;
    float depthLeftFar = texture2D(depthtex0, coord - stepX * 2.0).r;
    float depthUpFar = texture2D(depthtex0, coord + stepY * 2.0).r;
    float depthDownFar = texture2D(depthtex0, coord - stepY * 2.0).r;
    bool useRight = abs(depthRight * 2.0 - depthRightFar - depth) < abs(depthLeft * 2.0 - depthLeftFar - depth);
    bool useUp = abs(depthUp * 2.0 - depthUpFar - depth) < abs(depthDown * 2.0 - depthDownFar - depth);
    float thinLimit = 8.0 * gbufferProjectionInverse[1].y * pixelSize.y;

    thin = giThinAxis(giDepthScale(depth), giDepthScale(depthRight), giDepthScale(depthRightFar), giDepthScale(depthLeft), giDepthScale(depthLeftFar), thinLimit) || giThinAxis(giDepthScale(depth), giDepthScale(depthUp), giDepthScale(depthUpFar), giDepthScale(depthDown), giDepthScale(depthDownFar), thinLimit);

    vec3 horizontal = useRight ? giToView(vec3(coord + stepX, depthRight)) - viewPos : viewPos - giToView(vec3(coord - stepX, depthLeft));
    vec3 vertical = useUp ? giToView(vec3(coord + stepY, depthUp)) - viewPos : viewPos - giToView(vec3(coord - stepY, depthDown));
    vec3 area = cross(horizontal, vertical);
    float area2 = dot(area, area);
    vec3 normal = area2 > 1e-20 && !isinf(area2) ? area * inversesqrt(area2) : vec3(0.0, 0.0, 1.0);

    normal = faceforward(normal, viewPos, normal);

    #ifdef GI_VOXEL_NORMALS
    vec3 blockDirection = mat3(gbufferModelViewInverse) * viewPos;
    vec3 blockPos = worldToVoxel(blockDirection + gbufferModelViewInverse[3].xyz);

    if (isInsideVoxelVolume(blockPos)) {
        vec3 plane = floor(blockPos + 0.5);
        vec3 gap = abs(blockPos - plane);
        vec3 lean = thin ? vec3(0.0) : abs(mat3(gbufferModelViewInverse) * normal) * 0.05;
        float fit = 0.0;
        int face = -1;
        bool solid = false;

        for (int i = 0; i < 3; i++) {
            if (gap[i] >= 0.05) continue;

            ivec3 cell = ivec3(floor(blockPos));

            cell[i] = int(plane[i]) - int(blockDirection[i] <= 0.0);

            if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) continue;

            uint word = texelFetch(voxelGiSampler, cell, 0).r;

            if (word == 0u || (word >> 31u) != 0u) continue;

            bool holed = (word >> 28u) < 4u || giVoxelLeaves(word);

            if (!holed && gap[i] >= 0.004 - viewPos.z * 0.0002) continue;

            solid = solid || !holed;

            if (0.05 - gap[i] + lean[i] > fit) {
                fit = 0.05 - gap[i] + lean[i];
                face = i;
            }
        }

        if (face >= 0 && (thin || !solid)) {
            vec3 faceNormal = vec3(gbufferModelViewInverse[0][face], gbufferModelViewInverse[1][face], gbufferModelViewInverse[2][face]);

            thin = false;

            return faceforward(faceNormal, viewPos, faceNormal);
        }
    }

    #endif
    return normal;
}

vec3 giViewNormal(vec2 coord, vec3 viewPos) { bool thin; return giViewNormal(coord,viewPos,thin); }

int giFace(vec3 normal) {
    vec3 extent = abs(normal);
    int axis = extent.x > extent.y ? (extent.x > extent.z ? 0 : 2) : (extent.y > extent.z ? 1 : 2);

    return axis * 2 + int(normal[axis] < 0.0);
}

// Face codes 0-5 are geometric faces; 6 is a foliage receiver.
bool giIsFoliage(float marker) {
    return marker > 0.125;
}

bool giIsCanopy(float marker) {
    return marker > 0.03 && marker < 0.125;
}

bool giIsTransientSurface(float marker) {
    // Moving item geometry shares the transient-history path with particles.
    return (marker > 0.4 && marker < 0.5)
        #ifdef GI_DYNAMIC_LIGHTS
        || abs(marker - 1.0 / 65535.0) < 0.5 / 65535.0
        #endif
        ;
}

int giStoredFace(vec4 surface) {
    return int(surface.r < 0.0) + int(surface.g < 0.0) * 2 + int(surface.a < 0.0) * 4;
}
