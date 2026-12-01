#include "/lib/common.glsl"

#ifdef GI_CACHE_SURFACE
layout (local_size_x = 64) in;

const ivec3 workGroups = ivec3(1, 1, 1);
#elif defined GI_CACHE_TRACE
layout (local_size_x = 16, local_size_y = 1, local_size_z = 32) in;

#if VOXEL_VOLUME_SIZE == 128
const ivec3 workGroups = ivec3(2, 64, 4);
#elif VOXEL_VOLUME_SIZE == 192
const ivec3 workGroups = ivec3(3, 96, 6);
#else
const ivec3 workGroups = ivec3(4, 128, 8);
#endif
#else
layout (local_size_x = 8, local_size_y = 8, local_size_z = 8) in;

#if VOXEL_VOLUME_SIZE == 128
const ivec3 workGroups = ivec3(16, 8, 16);
#elif VOXEL_VOLUME_SIZE == 192
const ivec3 workGroups = ivec3(24, 12, 24);
#else
const ivec3 workGroups = ivec3(32, 16, 32);
#endif
#endif

uniform int frameCounter;

uniform float timeAngle, timeBrightness, wetness;
uniform float shadowFade;

uniform vec3 cameraPosition, previousCameraPosition;

uniform sampler2D shadowtex1;

uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform sampler3D giCacheSampler;
uniform usampler3D voxelGiSampler;
uniform usampler3D quadPoolSampler;
uniform usampler3D quadHashSampler;
uniform usampler3D lightGridSampler;

layout(rgba16f) writeonly uniform image3D gi_cache_img;

#ifdef LPV_FOG
layout(r16f) uniform image3D fog_visibility_img;
#endif

#if defined GI_CACHE_TRACE || defined GI_CACHE_SURFACE
layout(std430, binding = 0) buffer giSurfaceList {
	uvec4 surfaceDispatch;
	uvec2 surfaceCells[];
};
#endif

uniform mat4 shadowProjection;
uniform mat4 shadowModelView;

const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
vec3 sunDirection = normalize(vec3(-sin(ang), cos(ang) * sunRotationData));
float sunVisibility = clamp((sunDirection.y + 0.15) * 3.0, 0.0, 1.0);
vec3 lightDirection = sunDirection * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);

#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToShadow.glsl"
#include "/lib/color/lightColor.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giVoxel.glsl"
#ifdef GI_EDIT_RECOVERY
#include "/lib/vx/giReactive.glsl"
#ifdef GI_CACHE_SURFACE

float giCacheEditConfidence(vec3 position) {
	ivec3 size = textureSize(giReactiveSampler, 0) / ivec3(3, 1, 1);
	vec3 grid = position / 16.0 - 0.5;
	ivec3 base = ivec3(floor(grid));
	vec3 blend = fract(grid);
	ivec3 bank = ivec3((1 + (frameCounter & 1)) * size.x, 0, 0);
	float result = 0.0;

	for (int i = 0; i < 8; i++) {
		ivec3 offset = ivec3(i & 1, (i >> 1) & 1, i >> 2);
		vec3 weight = mix(1.0 - blend, blend, vec3(offset));
		result += texelFetch(giReactiveSampler, clamp(base + offset, ivec3(0), size - 1) + bank, 0).r * weight.x * weight.y * weight.z;
	}

	return clamp(result, 0.0, 1.0);
}
#endif
#endif

#ifdef GI_CACHE_TRACE
#include "/lib/vx/giWanted.glsl"
#endif

vec4 giCacheFetch(ivec3 cell) {
	ivec3 previousCell = ivec3(vec3(cell) - floor(previousCameraPosition) + floor(cameraPosition));

	if (any(lessThan(previousCell, ivec3(0))) || any(greaterThanEqual(previousCell, ivec3(voxelVolumeSize)))) return vec4(0.0, 0.0, 0.0, -1.0);

	return texelFetch(giCacheSampler, previousCell + ivec3(0, (frameCounter & 1) * (VOXEL_VOLUME_SIZE / 2), 0), 0);
}

#if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS && defined OVERWORLD
uniform float frameTimeCounter;

#include "/lib/lighting/cloudShadows.glsl"
#endif

#if defined GI_CACHE_SURFACE && defined GI_EDIT_RECOVERY
float giCacheBounceScale = 1.0;
#endif
#include "/lib/vx/giTrace.glsl"

bool giSolid(ivec3 cell) {
	if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return false;

	uint word = texelFetch(voxelGiSampler, cell, 0).r;

	return word != 0u && !(giVoxelNonFull(word) || giVoxelSeeThrough(word) || giVoxelPlant(word) || giVoxelLeaves(word));
}

uint giSolidFaces(ivec3 pos) {
	uint solidFaces = 0u;

	for (int i = 0; i < 6; i++) {
		ivec3 offset = ivec3(i == 0, i == 1, i == 2) - ivec3(i == 3, i == 4, i == 5);

		uint neighbour = any(lessThan(pos + offset, ivec3(0))) || any(greaterThanEqual(pos + offset, ivec3(voxelVolumeSize))) ? 0u : texelFetch(voxelGiSampler, pos + offset, 0).r;

		if (neighbour != 0u && !giVoxelSeeThrough(neighbour) && !giVoxelPlant(neighbour)) solidFaces |= 1u << uint(i);
	}

	return solidFaces;
}

bool giCacheDense(ivec3 pos) {
	return all(lessThan(abs(vec3(pos) + 0.5 - voxelVolumeSize * 0.5), voxelVolumeSize * (0.5 * GI_CACHE_RANGE)));
}

int giNthFace(uint faces, int n) {
	for (int i = 0; i < 6; i++) {
		if ((faces & (1u << uint(i))) == 0u) continue;
		if (n == 0) return i;

		n--;
	}

	return 0;
}

vec4 giCacheRead(ivec3 pos) {
	vec4 cache = giCacheFetch(pos);

	if (any(isnan(cache)) || any(isinf(cache))) cache = vec4(0.0, 0.0, 0.0, -1.0);

	cache = clamp(cache, vec4(0.0, 0.0, 0.0, -1.0), vec4(64.0, 64.0, 64.0, 1.0));

	return cache;
}

void giCacheCell(ivec3 pos, int jobFace, bool fogTurn, bool dense) {
	vec4 cache = vec4(0.0, 0.0, 0.0, -1.0);

	#if !defined GI_CACHE_TRACE && !defined GI_CACHE_SURFACE
	if (!giSolid(pos)) cache = giCacheRead(pos);
	#elif defined GI_CACHE_SURFACE
	cache = giCacheRead(pos);
	#endif

	#ifdef GI_CACHE_TRACE
	if (giSolid(pos)) return;

	giSeed = uint(pos.x) * 1973u + uint(pos.y) * 9277u + uint(pos.z) * 26699u + uint(frameCounter) * 4099u;
	giRandom();

	uint solidFaces = giSolidFaces(pos);

	if (solidFaces != 0u) {
		bool slow = !dense && !giWanted(pos) && !all(lessThan(abs(vec3(pos) + 0.5 - voxelVolumeSize * 0.5), vec3(48.0)));
        #ifdef GI_EDIT_RECOVERY
        // Temporarily promote edited distant surface cells to the normal 4-frame
        // schedule instead of letting stale energy survive the 16-frame schedule.
        if (slow) {
            ivec3 gridSize = textureSize(giReactiveSampler,0)/ivec3(3,1,1);
            ivec3 grid = clamp(pos/16,ivec3(0),gridSize-1);
            float recovery = texelFetch(giReactiveSampler,grid+ivec3((1+(frameCounter&1))*gridSize.x,0,0),0).r;
            if(recovery>0.10) slow=false;
        }
        #endif

		if (!slow || (((frameCounter >> 2) + pos.x + pos.y * 3 + pos.z * 7) & 3) == 0) {
			uint pick = ((dense ? uint(frameCounter) : uint(frameCounter) >> (slow ? 4u : 2u)) + uint(pos.x + pos.y * 3 + pos.z * 7)) % uint(bitCount(solidFaces));
			uint item = atomicAdd(surfaceDispatch.w, 1u);

			if ((item & 63u) == 0u) atomicAdd(surfaceDispatch.x, 1u);

			surfaceCells[item] = uvec2(uint(pos.x) | (uint(pos.y) << 9u) | (uint(pos.z) << 18u) | (uint(giNthFace(solidFaces, int(pick))) << 27u) | (uint(fogTurn) << 30u) | (uint(dense) << 31u), giSeed);

			return;
		}
	}
	#endif

	#ifdef GI_CACHE_SURFACE
	uint solidFaces = dense ? giSolidFaces(pos) | (1u << uint(jobFace)) : 1u << uint(jobFace);
	int firstFace = bitCount(solidFaces & ((1u << uint(jobFace)) - 1u));
	int pairs = dense ? 4 : 1;
	vec4 current = vec4(0.0);

	float cacheAlpha = dense ? 0.0625 : 0.03125;
	#ifdef GI_EDIT_RECOVERY
	float editConfidence = giCacheEditConfidence(vec3(pos) + 0.5);
	float fallingConfidence = 0.0;
	ivec3 prior = pos + ivec3(floor(cameraPosition) - floor(previousCameraPosition));
	if (all(greaterThanEqual(prior, ivec3(0))) && all(lessThan(prior, ivec3(voxelVolumeSize)))) {
		vec3 nowFlood = (frameCounter & 1) == 0 ? texelFetch(floodfillSamplerCopy, pos, 0).rgb : texelFetch(floodfillSampler, pos, 0).rgb;
		vec3 oldFlood = (frameCounter & 1) == 0 ? texelFetch(floodfillSampler, prior, 0).rgb : texelFetch(floodfillSamplerCopy, prior, 0).rgb;
		float change = maxOf(abs(nowFlood - oldFlood)) / max(max(maxOf(nowFlood), maxOf(oldFlood)), 0.0002);
		float falling = float(maxOf(nowFlood) < maxOf(oldFlood));
		float confidence = smoothstep(0.15, 0.75, change);
		fallingConfidence = falling * confidence;
		cacheAlpha = mix(cacheAlpha, mix(0.25, 0.70, falling), confidence);
	}
	cacheAlpha = max(cacheAlpha, 0.65 * editConfidence);
	// Break stale recursive feedback during a real lighting/geometry edit.
	// Direct source and sun terms are still evaluated at their full strength.
	giCacheBounceScale = 1.0 - 0.85 * max(editConfidence, fallingConfidence);
	#endif

	for (int i = 0; i < pairs; i++) {
		int face = giNthFace(solidFaces, (firstFace + i) % bitCount(solidFaces));
		vec3 normal = -vec3(ivec3(face == 0, face == 1, face == 2) - ivec3(face == 3, face == 4, face == 5));
		vec3 origin = vec3(pos) + 0.5 - normal * 0.45;
		vec3 direction, lampDirection;
		vec2 weights = giLampedDirections(origin, normal, direction, lampDirection);

		current += giTraceRadiance(origin, direction, lightDirection) * weights.x;

		if (weights.y > 0.0) current += giTraceRadiance(origin, lampDirection, lightDirection) * weights.y;
	}

	current /= float(pairs);
    if (any(isnan(current)) || any(isinf(current))) current = vec4(0.0);
    #ifdef GI_EDIT_RECOVERY
    float currentLum = dot(max(current.rgb, vec3(0.0)), vec3(0.2126, 0.7152, 0.0722));
    float cacheLum = dot(max(cache.rgb, vec3(0.0)), vec3(0.2126, 0.7152, 0.0722));
    float stableLimit = max(0.25, cacheLum * 8.0 + 0.12);
    float limit = cache.a < 0.0 ? 64.0 : mix(stableLimit, 64.0, smoothstep(0.065, 0.20, cacheAlpha));
    current.rgb *= min(1.0, limit / max(currentLum, 0.000001));
    #endif
    cache = cache.a < 0.0 ? current : mix(cache, current, cacheAlpha);
    cache = clamp(cache, vec4(0.0), vec4(64.0, 64.0, 64.0, 1.0));
	#endif

	#if defined GI_CACHE_TRACE || defined GI_CACHE_SURFACE
	#ifdef LPV_FOG
	vec3 fogLight = fogTurn ? ((frameCounter & 1) == 0 ? texelFetch(floodfillSamplerCopy, pos, 0).rgb : texelFetch(floodfillSampler, pos, 0).rgb) : vec3(0.0);

	if (fogTurn && maxOf(fogLight) > 0.0001) {
		float offsetX = giRandom();
		float offsetY = giRandom();
		float offsetZ = giRandom();
		ivec3 fogSlot = ivec3(mod(vec3(pos) + floor(cameraPosition), voxelVolumeSize));
		float fogVisibility = giBlockVisibility(vec3(pos) + 0.05 + vec3(offsetX, offsetY, offsetZ) * 0.9);
		float fogHistory = imageLoad(fog_visibility_img, fogSlot).r;

		imageStore(fog_visibility_img, fogSlot, vec4(fogHistory >= 0.0 && fogHistory <= 1.0 ? mix(fogHistory, fogVisibility, 0.0625) : fogVisibility));
	}
	#endif
	#endif

	#ifdef GI_CACHE_TRACE
	// The copy pass already preserved unscheduled surface cells.
	if (solidFaces != 0u) return;
	#endif

	imageStore(gi_cache_img, pos + ivec3(0, (1 - (frameCounter & 1)) * (VOXEL_VOLUME_SIZE / 2), 0), cache);
}

void main() {
	#ifdef GI_CACHE_SURFACE
	if (gl_GlobalInvocationID.x >= surfaceDispatch.w) return;

	uvec2 job = surfaceCells[gl_GlobalInvocationID.x];

	giSeed = job.y;
	giCacheCell(ivec3(job.x & 511u, (job.x >> 9u) & 511u, (job.x >> 18u) & 511u), int((job.x >> 27u) & 7u), ((job.x >> 30u) & 1u) != 0u, (job.x >> 31u) != 0u);
	#elif defined GI_CACHE_TRACE
	ivec3 base = ivec3(gl_GlobalInvocationID);
	int phase = (-(base.y * 3 + base.z * 5 + frameCounter)) & 3;

	for (int i = 0; i < 4; i++) {
		ivec3 pos = ivec3(base.x * 4 + i, base.yz);

		bool dense = giCacheDense(pos) && giWanted(pos);

		if (i == phase || dense) giCacheCell(pos, -1, i == phase, dense);
	}
	#else
	giCacheCell(ivec3(gl_GlobalInvocationID), -1, true, false);
	#endif
}
