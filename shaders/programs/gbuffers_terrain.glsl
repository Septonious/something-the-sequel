#define GBUFFERS_TERRAIN
#define OPAQUE_TERRAIN_OUTPUT

#include "/lib/common.glsl"

#ifdef FSH

// VSH Data
in vec4 color;
in vec3 normal;
in vec2 texCoord, lmCoord;
flat in int mat;
#if defined GI && defined GI_FAR_COLOR_BLUR
flat in float giVanillaEmission;
#include "/lib/vx/giFarSource.glsl"
#endif
#if defined GENERATED_NORMALS || defined LABPBR_NORMALS
in vec3 tangent, binormal;
#endif
#ifdef GENERATED_NORMALS
flat in vec2 midCoord, absMidCoordPos;
#endif

// Uniforms
uniform int isEyeInWater;
uniform int frameCounter;

uniform float frameTimeCounter;
uniform float viewWidth, viewHeight;
uniform float blindFactor, nightVision;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif

#ifdef OVERWORLD
uniform float wetness;
uniform float shadowFade;
uniform float timeAngle, timeBrightness;

#ifdef RAIN_PUDDLES
uniform float isRainyBiome;
#endif
#endif

uniform ivec2 eyeBrightnessSmooth;
uniform vec3 cameraPosition;
uniform vec4 lightningBoltPosition;

uniform sampler2D texture, noisetex;
#if defined GI_LABPBR_EMISSION || defined LABPBR_SPECULAR || defined LABPBR_NORMALS
uniform sampler2D specular;
#endif
#ifdef LABPBR_NORMALS
uniform sampler2D normals;
#endif

#ifdef VX_SUPPORT
uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform usampler3D voxelSampler;

#if AO_TYPE == 0 && !defined GI
in float aoFull;

uniform usampler3D aoLatticeSampler;
#endif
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

#ifdef VX_SUPPORT
#include "/lib/vx/blocklightColor.glsl"
#include "/lib/vx/giSource.glsl"
#include "/lib/vx/voxelization.glsl"
#endif

#if AO_TYPE == 0 && defined VX_SUPPORT && !defined GI
#include "/lib/lighting/aoLattice.glsl"
#endif

#include "/lib/lighting/opaqueOutput.glsl"

#if defined GENERATED_EMISSION || defined GENERATED_SPECULAR
#include "/lib/pbr/generatedPBR.glsl"
#endif
#if defined LABPBR_SPECULAR || defined LABPBR_NORMALS
#include "/lib/pbr/labPBR.glsl"
#endif
#ifdef GENERATED_NORMALS
#include "/lib/pbr/generatedNormals.glsl"
#endif
#ifdef TAA
#include "/lib/antialiasing/jitterPattern.glsl"
#endif

// Main //
void main() {
    vec4 albedoTexture = texture2D(texture, texCoord);
    vec4 albedo = albedoTexture * color;
    #ifndef GBUFFERS_TERRAIN_SOLID
    if (!(albedo.a > 0.1)) discard;
    #endif

    vec2 lightmap = clamp(lmCoord, vec2(0.0), vec2(1.0));
    vec3 newNormal = normal;
    vec3 screenPos = vec3(gl_FragCoord.xy / vec2(viewWidth, viewHeight), gl_FragCoord.z);
    vec3 geometryPos = screenPos;
    #ifdef TAA
    geometryPos.xy -= jitterOffsets8[0] * 0.5 / vec2(viewWidth, viewHeight);
    #endif
    vec3 viewPos = ToNDC(geometryPos);
    vec3 worldPos = ToWorld(viewPos);

    float leaves = float(mat == 10314);
    float saplings = float(mat == 10317);
    float foliage = float(mat >= 10304 && mat <= 10319 || mat >= 10035 && mat <= 10040) * (1.0 - leaves) * (1.0 - saplings);
    float subsurface = leaves + foliage * 0.6 + saplings * 0.4;
    float emission = 0.0, smoothness = 0.0, metalness = 0.0, f0 = 0.0;
    #if defined LABPBR_SPECULAR || defined LABPBR_NORMALS
    vec4 specularMap = texture2D(specular, texCoord);
    #endif

    if (foliage > 0.5) {
        float foliageNormalDistance = min(1.0, length(viewPos.xz) / shadowDistance);
        newNormal = normalize(upVec) * (1.0 - foliageNormalDistance * 0.5 * timeBrightness);
    }

    #ifdef GENERATED_NORMALS
    if (subsurface < 0.1 && mat != 10013) generateNormals(newNormal, albedoTexture.rgb, viewPos, mat);
    #endif
    #ifdef LABPBR_NORMALS
    vec4 normalMap = texture2D(normals, texCoord);

    if (subsurface < 0.1 && mat != 10013 && labPBRMaterial(specularMap, normalMap)) newNormal = labPBRNormal(normalMap, normal, tangent, binormal);
    #endif
    float NoU = clamp(dot(newNormal, upVec), -1.0, 1.0);

    #if defined GENERATED_EMISSION || defined GENERATED_SPECULAR
    float generatedEmission = emission;
    float generatedSmoothness = 0.0;
    float generatedMetalness = 0.0;
    float generatedSubsurface = subsurface;

    generateIPBR(albedo, worldPos, viewPos, lightmap, NoU, generatedEmission, generatedSmoothness, generatedMetalness, generatedSubsurface, mat);

    #ifdef GENERATED_EMISSION
    emission = max(emission, generatedEmission);
    #endif

    #ifdef GENERATED_SPECULAR
    smoothness = max(smoothness, generatedSmoothness);
    metalness = max(metalness, generatedMetalness);
    #endif

    subsurface = max(subsurface, generatedSubsurface);

    if (smoothness > 0.01 && f0 <= 0.0) f0 = 0.04;
    #endif

    #ifdef LABPBR_SPECULAR
    if (specularMap != vec4(0.0)) {
        labPBRSpecular(specularMap, smoothness, metalness, f0);

        if (smoothness <= 0.01) f0 = 0.0;
    }
    #endif

    float puddle = 0.0;
    #if defined RAIN_PUDDLES && defined OVERWORLD
    float rainWetness = wetness * isRainyBiome * clamp(lightmap.y * 15.0 - 14.0, 0.0, 1.0) * (1.0 - leaves - foliage - saplings) * float(emission < 0.01);

    if (rainWetness > 0.001) {
        vec3 worldNormal = mat3(gbufferModelViewInverse) * normal;
        vec2 puddleCoord = worldPos.xz + cameraPosition.xz;
        float puddleNoise = texture2D(noisetex, puddleCoord / 320.0).g * 0.65 + texture2D(noisetex, puddleCoord / 96.0 + 0.37).g * 0.35;
        float puddleThreshold = rainWetness * PUDDLE_AMOUNT;
        puddle = (1.0 - smoothstep(puddleThreshold - 0.02, puddleThreshold, puddleNoise)) * step(0.99, worldNormal.y);

        float wetDarkening = max(rainWetness * clamp(worldNormal.y * 0.3 + 0.3, 0.0, 0.6), puddle);
        albedo.rgb = pow(albedo.rgb, vec3(1.0 + wetDarkening * 0.35)) * (1.0 - wetDarkening * 0.2);
        smoothness = max(smoothness, wetDarkening * 0.6 + puddle * 0.35);
    }
    #endif

    #ifdef GI_LABPBR_EMISSION
    // LabPBR alpha 255 is reserved; 0..254 is linear emission.
    float labEmission = texture2D(specular, texCoord).a * 255.0;
    emission = max(emission, labEmission < 254.5 ? labEmission / 254.0 : 0.0);
    #endif
    float marker = foliage;
    float packedEmission = 0.0;
    #ifdef GI
    vec3 emitted = opaqueEmission(albedo.rgb, emission);
    int sourceId = mat - 10000;

    // The persistent far tint reads this same radiance. Keep configured lamp
    // colours on both sides of the voxel boundary, including the fallback.
    if (emission > 0.0 && giCalibratedSource(sourceId))
        emitted = giSourcePixel(sourceId, getBlocklightColor(sourceId), emitted / EMISSION_STRENGTH);
    packedEmission = giPackEmission(emitted);
    marker = min(max(max(foliage, 0.25 * float(saplings > 0.5 || mat == 10013)), 0.0625 * leaves), 0.99);
    #ifdef GI_FAR_COLOR_BLUR
    marker = giFarSourceMarker(marker, giFarTerrainSource(sourceId, giVanillaEmission) && giVoxelBorder(worldToVoxel(worldPos)) < 32.0);
    #endif
    #endif
    float vanillaAo = pow2(color.a);
    #if AO_TYPE == 0 && defined VX_SUPPORT && !defined GI
    vanillaAo = pow2(getAoLattice(worldPos));
    #endif
    int flags = MATERIAL_TERRAIN | (leaves > 0.5 ? MATERIAL_LEAF_OR_HEAD : 0)
        | (foliage > 0.5 ? MATERIAL_FOLIAGE : 0) | (f0 > 0.0 ? MATERIAL_F0 : 0);

    /* RENDERTARGETS: 0,9,10,11,13 */
    writeOpaqueMaterial(albedo, newNormal, normal, lightmap, color.a, vanillaAo, emission, smoothness, metalness, f0, subsurface, flags, marker, packedEmission, puddle, vec4(0.0));
}

#endif

//**//**//**//**//**//**//**//**//**//**//**//**//**//**//

#ifdef VSH

// VSH Data
out vec4 color;
out vec3 normal;
out vec2 texCoord, lmCoord;
flat out int mat;
#if defined GI && defined GI_FAR_COLOR_BLUR
flat out float giVanillaEmission;
#endif
#if defined GENERATED_NORMALS || defined LABPBR_NORMALS
out vec3 tangent, binormal;
attribute vec4 at_tangent;
#endif
#ifdef GENERATED_NORMALS
flat out vec2 midCoord, absMidCoordPos;
#endif

#if AO_TYPE == 0 && defined VX_SUPPORT && !defined GI
out float aoFull;
#endif

// Uniforms
#if defined TAA || defined WAVING_LEAVES
uniform float viewWidth, viewHeight;
#endif
#ifdef WAVING_LEAVES
uniform mat4 gbufferProjection;
#endif

#if defined WAVING_LEAVES || defined WAVING_PLANTS
uniform float frameTimeCounter, rainStrength;

uniform vec3 cameraPosition;
#endif

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;

// Attributes //
attribute vec4 mc_Entity;

#if defined WAVING_PLANTS || defined WAVING_LEAVES || defined GENERATED_NORMALS
attribute vec4 mc_midTexCoord;
#endif

#if (AO_TYPE == 0 && defined VX_SUPPORT && !defined GI) || (defined GI && defined GI_FAR_COLOR_BLUR && defined IRIS_FEATURE_BLOCK_EMISSION_ATTRIBUTE)
attribute vec4 at_midBlock;
#endif

// Includes
#ifdef TAA
#include "/lib/antialiasing/jitter.glsl"
#endif

#if defined WAVING_LEAVES || defined WAVING_PLANTS
#include "/lib/pbr/waving.glsl"
#endif

// Main //
void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

    lmCoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    lmCoord = clamp((lmCoord - 0.03125) * 1.06667, vec2(0.0), vec2(0.9333, 1.0));

    color = gl_Color;

    normal = normalize(gl_NormalMatrix * gl_Normal);
    #if defined GENERATED_NORMALS || defined LABPBR_NORMALS
    tangent = normalize(gl_NormalMatrix * at_tangent.xyz);
    binormal = normalize(gl_NormalMatrix * cross(at_tangent.xyz, gl_Normal.xyz) * at_tangent.w);
    #endif
    #ifdef GENERATED_NORMALS
    midCoord = (gl_TextureMatrix[0] * vec4(mc_midTexCoord.xy, 0.0, 1.0)).xy;
    absMidCoordPos = abs(texCoord - midCoord);
    #endif

    mat = int(mc_Entity.x + 0.5);
    #if defined GI && defined GI_FAR_COLOR_BLUR
    #ifdef IRIS_FEATURE_BLOCK_EMISSION_ATTRIBUTE
    giVanillaEmission = at_midBlock.w;
    #else
    // Fragment shader falls back to known emitting material states.
    giVanillaEmission = 0.0;
    #endif
    #endif

    #if AO_TYPE == 0 && defined VX_SUPPORT && !defined GI
    aoFull = float(all(greaterThanEqual(abs(at_midBlock.xyz), vec3(31.0))));
    #endif

    //Position
    vec4 position = gbufferModelViewInverse * gl_ModelViewMatrix * gl_Vertex;

    #if defined WAVING_PLANTS || defined WAVING_LEAVES
    float istopv = gl_MultiTexCoord0.t < mc_midTexCoord.t ? 1.0 : 0.0;
    position.xyz = getWavingBlocks(position.xyz, istopv, lmCoord.y);
    #endif

    gl_Position = gl_ProjectionMatrix * gbufferModelView * position;

    //TAA jittering
    #ifdef TAA
    gl_Position.xy = TAAJitter(gl_Position.xy, gl_Position.w);
    #endif
}

#endif
