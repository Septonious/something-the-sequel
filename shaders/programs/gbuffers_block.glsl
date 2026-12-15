#define GBUFFERS_BLOCK

#include "/lib/common.glsl"
#include "/lib/lighting/entityPass.glsl"

#ifdef FSH

// VSH Data
in vec4 color;
in vec3 normal;
in vec2 texCoord, lmCoord;
#ifdef LABPBR_NORMALS
in vec3 tangent, binormal;
#endif

// Uniforms
uniform int isEyeInWater;
uniform int frameCounter;
uniform int blockEntityId;

uniform float viewWidth, viewHeight;
uniform float blindFactor, nightVision;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif

uniform float frameTimeCounter;
#ifdef OVERWORLD

uniform float wetness;
uniform float shadowFade;
uniform float timeAngle, timeBrightness;
#endif

uniform ivec2 eyeBrightnessSmooth;
uniform vec3 cameraPosition;
uniform vec4 lightningBoltPosition;

uniform sampler2D gtexture, noisetex;
#ifdef GI_LABPBR_EMISSION
uniform sampler2D specular;
#endif
#ifdef LABPBR_NORMALS
uniform sampler2D normals;
#endif

#ifdef VX_SUPPORT
uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform usampler3D voxelSampler;
#endif

#if defined GENERATED_EMISSION && defined IS_IRIS
#include "/lib/pbr/vanillaEmission.glsl"
#endif
#ifdef GI

uniform sampler3D giCacheSampler;
#endif

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 shadowProjection;
uniform mat4 shadowModelView;

// Global Variables //
#include "/lib/lighting/frameLighting.glsl"

// Includes
#include "/lib/util/bayerDithering.glsl"
#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToNDC.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/color/lightColor.glsl"
#ifndef SOLAS_DEFERRED_ENTITY
#include "/lib/util/ToShadow.glsl"
#include "/lib/pbr/ggx.glsl"
#endif

#ifdef VX_SUPPORT
#include "/lib/vx/blocklightColor.glsl"
#include "/lib/vx/voxelization.glsl"
#endif

#ifndef SOLAS_DEFERRED_ENTITY
#include "/lib/lighting/lightning.glsl"
#include "/lib/lighting/shadows.glsl"
#include "/lib/lighting/gbuffersLighting.glsl"
#else
#include "/lib/lighting/opaqueOutput.glsl"
#endif

#ifdef GI
#include "/lib/vx/giApply.glsl"
#include "/lib/vx/giSource.glsl"
#endif
#ifdef LABPBR_NORMALS
#include "/lib/pbr/labPBR.glsl"
#endif
#include "/lib/atmosphere/endPortal.glsl"

// Main //
void main() {
    vec3 screenPos = vec3(gl_FragCoord.xy / vec2(viewWidth, viewHeight), gl_FragCoord.z);
    vec3 viewPos = ToNDC(screenPos);
    vec3 worldPos = ToWorld(viewPos);

    // Keep the GI material ID: remapping to v3's 9999 would lose the emitter.
    // Portals are already lit, so they bypass deferred material lighting and
    // overwrite every staging tag beneath them, including reflection data.
    if (blockEntityId == 10141) {
        vec3 portal = getEndPortalColor(viewPos, worldPos, normal);
        gl_FragData[0] = vec4(portal, 1.0);
        #ifndef SOLAS_FORWARD_TRANSLUCENT
        gl_FragData[1] = vec4(0.0);
        gl_FragData[2] = vec4(0.0);
        #ifdef GI
        gl_FragData[3] = vec4(0.0, 0.0, 0.0, giPackEmission(pow(portal, vec3(2.2))));
        #else
        gl_FragData[3] = vec4(0.0);
        #endif
        gl_FragData[4] = vec4(0.0);
        gl_FragData[5] = vec4(0.0);
        #ifdef GENERATED_MATERIAL_DATA
        gl_FragData[6] = vec4(0.0);
        #endif
        #endif

        return;
    }

    vec4 albedo = texture2D(gtexture, texCoord) * color;

    if (albedo.a <= 0.0001) discard;

    vec2 lightmap = clamp(lmCoord, vec2(0.0), vec2(1.0));
    vec3 newNormal = normal;
    #ifdef LABPBR_NORMALS
    newNormal = labPBRNormal(texture2D(normals, texCoord), normal, tangent, binormal);
    #endif
    float subsurface = 0.0;
    float emission = 0.0;
    #if defined GENERATED_EMISSION && defined IS_IRIS
    emission = max(0.0, vanillaEmissionMask(blockEntityId - 10000, albedo.rgb));
    #endif

    #ifndef SOLAS_DEFERRED_ENTITY
    float NoU = clamp(dot(newNormal, upVec), -1.0, 1.0);
    float NoL = clamp(dot(newNormal, lightVec), 0.0, 1.0);
    float NoE = clamp(dot(newNormal, eastVec), -1.0, 1.0);
    #endif

    #ifdef GI_LABPBR_EMISSION
    // LabPBR alpha 255 is reserved; 0..254 is linear emission.
    float labEmission = texture2D(specular, texCoord).a * 255.0;
    emission = max(emission, labEmission < 254.5 ? labEmission / 254.0 : 0.0);
    #endif
    #ifndef SOLAS_DEFERRED_ENTITY
    vec3 shadow = vec3(0.0);
    gbuffersLighting(albedo, screenPos, viewPos, worldPos, newNormal, shadow, lightmap, NoU, NoL, NoE, subsurface, emission, 0.0, 0.0, 0.0);

    #ifdef GI
    if (emission > 0.0 && blockEntityId == 10100)
        giEmission = giSourcePixel(100, getBlocklightColor(100), giEmission / EMISSION_STRENGTH);
    #endif

    #if defined GI && !defined SOLAS_FORWARD_TRANSLUCENT
    if (blockEntityId == 10086) {
        vec3 cachePos = worldToVoxel(worldPos) + mat3(gbufferModelViewInverse) * newNormal * 0.5 - 0.5;
        vec3 cacheBlend = fract(cachePos);
        vec4 gi = vec4(0.0);
        float giWeight = 0.0;

        for (int i = 0; i < 8; i++) {
            ivec3 corner = ivec3(i & 1,(i >> 1) & 1, i >> 2);
            ivec3 cell = ivec3(floor(cachePos)) + corner;

            if (clamp(cell, ivec3(0), ivec3(voxelVolumeSize) - 1) != cell) continue;

            vec4 cached = texelFetch(giCacheSampler, giCacheAddressAt(cell, frameCounter), 0);
            vec3 side = mix(1.0 - cacheBlend, cacheBlend, vec3(corner));

            if (cached.a < 0.0) continue;

            gi += cached * (side.x * side.y * side.z);
            giWeight += side.x * side.y * side.z;
        }

        if (giWeight > 0.01) {
            float giFade = giVolumeFade(worldPos, cameraPosition);

            albedo.rgb = pow(max(pow(albedo.rgb, vec3(2.2)) + giReceptor * giReceptor * giFade * ((1.0 - giSurface.y) * giAmbientDelta(gi / giWeight, giSurface.x, 1.0, viewPos) + giSurface.y * gi.rgb / giWeight * GI_STRENGTH), vec3(0.0)), vec3(1.0 / 2.2));
        }
    }
    #endif

    #ifdef SOLAS_FORWARD_TRANSLUCENT
    /* RENDERTARGETS: 0 */
    gl_FragData[0] = albedo;
    #else
    #ifdef GENERATED_MATERIAL_DATA
    /* RENDERTARGETS: 0,9,10,11,13,7,4 */
    gl_FragData[5] = vec4(0.0);
    #else
    /* RENDERTARGETS: 0,9,10,11,13,4 */
    #endif
    gl_FragData[0] = albedo;
    gl_FragData[1] = vec4(directLighting, albedo.a);
    gl_FragData[2] = vec4(occludableLighting, albedo.a);
    #ifdef GI
    gl_FragData[3] = vec4(0.0, giSurface, giPackEmission(giEmission));
    gl_FragData[4] = vec4(giReceptor, giFarBlockIntensity);
    #else
    gl_FragData[3] = vec4(0.0);
    gl_FragData[4] = vec4(0.0);
    #endif
    #ifdef GENERATED_MATERIAL_DATA
    gl_FragData[6] = vec4(0.0);
    #else
    gl_FragData[5] = vec4(0.0);
    #endif
    #endif
    #else
    float packedEmission = 0.0;
    int flags = MATERIAL_BLOCK;
    #ifdef GI
    vec3 emitted = opaqueEmission(albedo.rgb, emission);
    if (emission > 0.0 && blockEntityId == 10100)
        emitted = giSourcePixel(100, getBlocklightColor(100), emitted / EMISSION_STRENGTH);
    packedEmission = giPackEmission(emitted);

    if (blockEntityId == 10086) flags |= MATERIAL_LEAF_OR_HEAD;
    #endif
    #ifdef GENERATED_MATERIAL_DATA
    /* RENDERTARGETS: 0,9,10,11,13,7,4 */
    #else
    /* RENDERTARGETS: 0,9,10,11,13,4 */
    #endif
    writeOpaqueMaterial(albedo, newNormal, normal, lightmap, color.a, pow2(color.a), emission, 0.0, 0.0, 0.0, subsurface, flags, 0.0, packedEmission, 0.0, vec4(0.0));
    #endif
}

#endif

//**//**//**//**//**//**//**//**//**//**//**//**//**//**//

#ifdef VSH

// VSH Data
out vec4 color;
out vec3 normal;
out vec2 texCoord, lmCoord;
#ifdef LABPBR_NORMALS
out vec3 tangent, binormal;
attribute vec4 at_tangent;
#endif

// Uniforms
#ifdef TAA
uniform float viewWidth, viewHeight;
#endif

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;

// Includes
#ifdef TAA
#include "/lib/antialiasing/jitter.glsl"
#endif

// Main //
void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

    lmCoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    lmCoord = clamp((lmCoord - 0.03125) * 1.06667, vec2(0.0), vec2(0.9333, 1.0));

    color = gl_Color;

    normal = normalize(gl_NormalMatrix * gl_Normal);
    #ifdef LABPBR_NORMALS
    tangent = normalize(gl_NormalMatrix * at_tangent.xyz);
    binormal = normalize(gl_NormalMatrix * cross(at_tangent.xyz, gl_Normal.xyz) * at_tangent.w);
    #endif

    //Position
    vec4 position = gbufferModelViewInverse * gl_ModelViewMatrix * gl_Vertex;

    gl_Position = gl_ProjectionMatrix * gbufferModelView * position;

    //TAA jittering
    #ifdef TAA
    gl_Position.xy = TAAJitter(gl_Position.xy, gl_Position.w);
    #endif
}

#endif
