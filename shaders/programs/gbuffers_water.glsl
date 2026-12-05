#define GBUFFERS_WATER

#include "/lib/common.glsl"

#ifdef FSH

// VSH Data //
in vec4 color;
in vec3 normal, binormal, tangent;
in vec2 texCoord, lmCoord;

#if WATER_NORMALS > 0
in vec3 viewVector;
in float viewDistance;
#endif

flat in int mat;

// Uniforms //
uniform int isEyeInWater;
uniform int frameCounter;

uniform float frameTimeCounter;
uniform float far, near;
uniform float viewWidth, viewHeight;
uniform float blindFactor, nightVision;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif

#ifdef OVERWORLD
uniform float wetness;
uniform float shadowFade;
uniform float timeAngle, timeBrightness;

#if MC_VERSION >= 12104
uniform float isPaleGarden;
#endif

uniform vec3 skyColor;
#endif

uniform vec3 fogColor;

uniform ivec2 eyeBrightnessSmooth;
uniform vec3 cameraPosition;
uniform vec4 lightningBoltPosition;

uniform sampler2D texture, noisetex;
uniform sampler2D gaux1;
uniform sampler2D depthtex1;

#ifdef VOLUMETRIC_CLOUDS
uniform sampler2D colortex5, colortex6;
#endif

#ifdef GI
uniform sampler2D colortex14;

#ifdef GI_REUSE
uniform sampler2D giFarSampler;
#endif
#endif

uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 shadowProjection;
uniform mat4 shadowModelView;

#ifdef WORLD_SPACE_REFLECTIONS
uniform usampler3D voxelGiSampler, quadPoolSampler, quadHashSampler, lightGridSampler;
uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform sampler3D giCacheSampler;
uniform sampler2D colortex12;

#if !defined SHADOW_COLOR && !defined VPS
uniform sampler2D shadowtex1;
#endif
#endif

// Global Variables //
#include "/lib/lighting/frameLighting.glsl"

// Includes //
#include "/lib/util/bayerDithering.glsl"
#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToNDC.glsl"
#include "/lib/util/ToScreen.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/util/ToShadow.glsl"
#include "/lib/color/lightColor.glsl"
#include "/lib/pbr/ggx.glsl"
#include "/lib/lighting/lightning.glsl"
#include "/lib/lighting/shadows.glsl"
#ifdef GI
#include "/lib/vx/voxelization.glsl"
#endif
#if defined GI && defined GI_FAR_COLOR_BLUR
#include "/lib/vx/giFarColor.glsl"
#endif
#include "/lib/lighting/gbuffersLighting.glsl"
#include "/lib/water/waterFog.glsl"

#ifdef GI
#include "/lib/vx/giApply.glsl"
#endif

#ifdef OVERWORLD
#include "/lib/atmosphere/sky.glsl"
#endif

#include "/lib/atmosphere/fog.glsl"

#if WATER_NORMALS > 0
#include "/lib/water/waterNormals.glsl"
#endif

#ifdef WATER_REFLECTIONS
#ifdef WORLD_SPACE_REFLECTIONS

#include "/lib/vx/giVoxel.glsl"
#include "/lib/vx/giWanted.glsl"

vec4 giCacheFetch(ivec3 cell) {
    if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return vec4(0.0, 0.0, 0.0, -1.0);

    vec4 cached = texelFetch(giCacheSampler, giCacheAddressAt(cell, frameCounter), 0);

    if (cached.a < 0.0 || (ivec2(gl_FragCoord.xy) & 1) == ivec2(frameCounter & 1,(frameCounter >> 1) & 1)) giWantedMark(cell);

    return cached;
}

#define GENERATED_REFLECTION_TRACE
#include "/lib/vx/giTrace.glsl"
#include "/lib/util/ToView.glsl"
#include "/lib/vx/reflectionTrace.glsl"
#include "/lib/vx/reflectionAlbedo.glsl"
#include "/lib/vx/voxelReflection.glsl"
#include "/lib/pbr/farProbe.glsl"
#include "/lib/pbr/farReflection.glsl"
#endif

#include "/lib/atmosphere/skyCapture.glsl"
#include "/lib/pbr/raytracer.glsl"
#include "/lib/pbr/waterReflection.glsl"
#endif

// Main //
void main() {
    vec4 albedo = texture2D(texture, texCoord);
    vec4 albedoTexture = albedo;

    if (albedo.a <= 0.00001) discard;

    if (gl_FragCoord.z - 0.00000024 > texelFetch(depthtex1, ivec2(gl_FragCoord.xy), 0).r) discard;
    albedo *= color;

    if (mat == 10001) {
        albedo.rgb = mix(color.rgb, waterColor.rgb, 0.5) * WATER_I;
		#ifdef VANILLA_WATER
        albedo.rgb *= albedoTexture.rgb * (1.0 + pow4(length(albedoTexture.rgb)));
		#endif
        albedo.a = WATER_A;
    }

    float lAlbedo = length(albedoTexture.rgb);

    vec2 lightmap = clamp(lmCoord, vec2(0.0), vec2(1.0));
    #ifdef END
    lightmap.y = 1.0;
    #endif
    vec3 newNormal = normal;
    vec3 screenPos = vec3(gl_FragCoord.xy / vec2(viewWidth, viewHeight), gl_FragCoord.z);
    vec3 viewPos = ToNDC(screenPos);
    vec3 worldPos = ToWorld(viewPos);
    vec3 nViewPos = normalize(viewPos);
    vec2 refraction = vec2(0.0);

	#ifdef VOLUMETRIC_CLOUDS
    vec4 cloud = texelFetch(colortex5, ivec2(gl_FragCoord.xy), 0);
    vec2 cloudRange = texelFetch(colortex6, ivec2(gl_FragCoord.xy), 0).rg;
    float cloudCoverage = cloud.a * clamp((length(viewPos) - cloudRange.x) / max(cloudRange.y - cloudRange.x, 0.0001), 0.0, 1.0);

    if (cloudCoverage > 0.999) discard;
	#endif

    float portal = float(mat == 10031);
    float ice = float(mat == 10000);
    float water = float(mat == 10001);
    float glass = float(mat >= 10201 && mat <= 10216);
    float emission = portal * lAlbedo * lAlbedo * 2.0;

	//Water Normals
    float fresnel = clamp(1.0 + dot(normalize(normal), nViewPos), 0.0, 1.0);

	#if WATER_NORMALS > 0
    if (water > 0.5) {
        getWaterNormal(newNormal, worldPos, fresnel);
    }
	#endif

    refraction = (newNormal.xy - normal.xy) * 0.5 + 0.5;

    float NoU = clamp(dot(newNormal, upVec), -1.0, 1.0);
    float NoL = clamp(dot(newNormal, lightVec), 0.0, 1.0);
    float NoE = clamp(dot(newNormal, eastVec), -1.0, 1.0);

    vec3 shadow = vec3(0.0);
    gbuffersLighting(albedo, screenPos, viewPos, worldPos, newNormal, shadow, lightmap, NoU, NoL, NoE, 0.0, emission, 0.6, 0.0, 0.0);

    #ifdef GI
    float giFade = giVolumeWeight(worldToVoxel(worldPos));

    if (water < 0.5 && giFade > 0.0) {

        #ifdef GI_REUSE
        ivec2 giShownSize = textureSize(giFarSampler, 0) / ivec2(4, 3);
        ivec2 giShownAtlasOffset = giShownSize * ivec2(3, 2);
        vec2 giShownPos = screenPos.xy * vec2(giShownSize) - 0.5;
        ivec2 giShownBase = ivec2(floor(giShownPos));
        vec2 giShownBlend = giShownPos - vec2(giShownBase);
        vec4 gi = vec4(0.0);

        for (int i = 0; i < 4; i++) {
            ivec2 giShownOffset = ivec2(i & 1, i >> 1);
            vec2 giShownWeight = mix(1.0 - giShownBlend, giShownBlend, vec2(giShownOffset));

            gi += texelFetch(giFarSampler, clamp(giShownBase + giShownOffset, ivec2(0), giShownSize - 1) + giShownAtlasOffset, 0) * (giShownWeight.x * giShownWeight.y);
        }
        #else
        vec4 gi = texture2D(colortex14, screenPos.xy);
        #endif

        albedo.rgb = pow(max(pow(albedo.rgb, vec3(2.2)) + giFade * giReceptor * giReceptor * ((1.0 - giSurface.y) * giAmbientDelta(gi, giSurface.x, 1.0, viewPos) + giSurface.y * gi.rgb * GI_STRENGTH), vec3(0.0)), vec3(1.0 / 2.2));
    }
    #endif

    #if defined OVERWORLD
    float atmosphereHardMixFactor = 0.0;
    vec3 atmosphereColor = getAtmosphere(viewPos, worldPos, atmosphereHardMixFactor);
	#elif defined NETHER
    vec3 atmosphereColor = netherColSqrt.rgb * 0.25;
	#elif defined END
    vec3 atmosphereColor = endAmbientColSqrt * 0.175;
	#endif

	//Water Light Absorption & Scattering
    if (water > 0.5) {
		#ifdef VANILLA_WATER
        albedo.rgb *= albedoTexture.rgb;
        albedo.a = WATER_A;
		#else
		//Water Light Absorption & Scattering
        vec4 waterFog = vec4(0.0);

        float oDepth = texture2D(depthtex1, screenPos.xy).r;
        vec3 oScreenPos = vec3(gl_FragCoord.xy / vec2(viewWidth, viewHeight), oDepth);
        vec3 oViewPos = ToNDC(oScreenPos);

        vec3 colorMult = vec3(1.0);
        waterFog = getWaterFog(colorMult, viewPos - oViewPos);

		// A water surface is not an emissive blue layer. Keep its scattering
        // source bounded in linear space before the existing gamma conversion.
        float waterAmbient = 0.10 + lightmap.y * lightmap.y * (0.08 + 0.42 * timeBrightness);
        albedo.rgb = pow(max(waterFog.rgb * waterAmbient, vec3(0.0)), vec3(1.0 / 2.2));

        // Ordinary alpha blending cannot transmit RGB independently. Approximate
        // extinction by luminance; the underwater composite uses full RGB.
        float transmission = dot(colorMult, vec3(0.2126, 0.7152, 0.0722)) * (1.0 - waterFog.a);
        albedo.a = clamp(1.0 - transmission, 0.02, 0.98) * min(2.0 * WATER_A, 1.0);
		#endif
    } else if (portal > 0.5) {
        vec2 noisePos = worldPos.xy + cameraPosition.xy;
             noisePos += worldPos.zy + cameraPosition.zy;
             noisePos.y *= 0.5;
        float portalNoise = texture2D(noisetex, noisePos * 0.1 + 0.01 * vec2(sin(frameTimeCounter * 0.6) + frameTimeCounter * 0.4, frameTimeCounter * 0.5 - cos(frameTimeCounter * 0.7))).r;
              portalNoise *= portalNoise * portalNoise;
              portalNoise = clamp(portalNoise, 0.0, 1.0);
        albedo.rgb = pow(vec3(NP_R, NP_G, NP_B), max(vec3(1.0 - portalNoise * 3.0 - pow4(lAlbedo) * 0.25), vec3(0.1))) * 2.0 * portalNoise * (0.7 + pow4(lAlbedo) * 4.3);
    }

	//Reflections
	#ifdef WATER_REFLECTIONS
    if (water > 0.5 || glass > 0.5) {
        fresnel = (water > 0.5 ? 0.0204 : 0.04) + (water > 0.5 ? 0.9796 : 0.96) * pow5(fresnel);
        float reflectionWeight = fresnel;

        if (water > 0.5 && isEyeInWater == 1) {
            float cosTransmitted = sqrt(max(1.0 - 1.7689 * (1.0 - pow2(dot(newNormal, nViewPos))), 0.0));

            fresnel = 0.02 + 0.98 * pow5(1.0 - cosTransmitted);
            reflectionWeight = fresnel;

            if (cosTransmitted > 0.0) albedo.rgb = getSnellWindow(worldPos, viewPos, nViewPos, newNormal, lightmap.y);

            albedo.a = 1.0;
            refraction = vec2(0.0);
        }

        getReflection(albedo, worldPos, viewPos, nViewPos, newNormal, reflectionWeight, lightmap.y);
        albedo.a = mix(albedo.a, 1.0, fresnel);
    }
	#endif

	//Specular Highlights
	#if !defined DISTANT_HORIZONS && !defined NETHER && defined SPECULAR_HIGHLIGHTS
    if (emission < 0.1 && portal < 0.1) {
        float vanillaDiffuse = (0.25 * NoU + 0.75) + (0.667 - abs(NoE)) * (1.0 - abs(NoU)) * 0.15;
                vanillaDiffuse *= vanillaDiffuse;

        float smoothnessF = 0.82;
        float waterF0 = water > 0.5 ? 0.0204 : 0.04;

		#ifdef OVERWORLD
        vec3 specularHighlight = getSpecularHighlight(newNormal, viewPos, smoothnessF, 0.0,
            albedo.rgb, waterF0, lightColSqrt, shadow * vanillaDiffuse, color.a);
		#else
        vec3 specularHighlight = getSpecularHighlight(newNormal, viewPos, smoothnessF, 0.0,
            albedo.rgb, waterF0, endLightCol * 0.35, shadow * vanillaDiffuse, color.a);
		#endif

        specularHighlight = clamp(specularHighlight, vec3(0.0), vec3(1.0));
        albedo.rgb += specularHighlight * mix(0.6, 1.0, clamp(albedo.a, 0.0, 1.0));
    }
	#endif

    //Fog
    Fog(albedo.rgb, viewPos, atmosphereColor, 0.0);

	#ifdef VOLUMETRIC_CLOUDS
    albedo.rgb = mix(albedo.rgb, cloud.rgb, cloudCoverage);
	#endif

	/* DRAWBUFFERS:07 */
    gl_FragData[0] = albedo;
    gl_FragData[1] = vec4(refraction * water, water * 0.4 + 0.4, 1.0);
}

#endif


//**//**//**//**//**//**//**//**//**//**//**//**//**//**//


#ifdef VSH

// VSH Data //
out vec4 color;
out vec3 normal, binormal, tangent;
out vec2 texCoord, lmCoord;

#if WATER_NORMALS > 0
out vec3 viewVector;
out float viewDistance;
#endif

flat out int mat;

// Uniforms //
#ifdef TAA
uniform float viewWidth, viewHeight;
#endif

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;

// Attributes //
attribute vec4 at_tangent;
attribute vec4 mc_Entity;

// Includes //
#ifdef TAA
#include "/lib/antialiasing/jitter.glsl"
#endif

// Main //
void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

    lmCoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    lmCoord = clamp((lmCoord - 0.03125) * 1.06667, vec2(0.0), vec2(0.9333, 1.0));

    color = gl_Color;

	//Normal, Binormal and Tangent
    normal = normalize(gl_NormalMatrix * gl_Normal);
    binormal = normalize(gl_NormalMatrix * cross(at_tangent.xyz, gl_Normal.xyz) * at_tangent.w);
    tangent = normalize(gl_NormalMatrix * at_tangent.xyz);

	#if WATER_NORMALS > 0
    mat3 tbnMatrix = mat3(tangent.x, binormal.x, normal.x,
                          tangent.y, binormal.y, normal.y,
                          tangent.z, binormal.z, normal.z);

    viewVector = tbnMatrix * (gl_ModelViewMatrix * gl_Vertex).xyz;
    viewDistance = length(gl_ModelViewMatrix * gl_Vertex);
	#endif

    mat = int(mc_Entity.x + 0.5);

	//Position
    vec4 position = gbufferModelViewInverse * gl_ModelViewMatrix * gl_Vertex;

    gl_Position = gl_ProjectionMatrix * gbufferModelView * position;

	//TAA jittering
    #ifdef TAA
    gl_Position.xy = TAAJitter(gl_Position.xy, gl_Position.w);
    #endif
}

#endif