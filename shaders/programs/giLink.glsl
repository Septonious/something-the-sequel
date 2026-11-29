#include "/lib/common.glsl"

layout (local_size_x = 8, local_size_y = 8, local_size_z = 8) in;

#if VOXEL_VOLUME_SIZE == 256
const ivec3 workGroups = ivec3(8, 8, 32);
#elif VOXEL_VOLUME_SIZE == 192
const ivec3 workGroups = ivec3(8, 8, 16);
#else
const ivec3 workGroups = ivec3(8, 8, 8);
#endif

uniform usampler3D quadHashSampler;

layout(r32ui) uniform uimage3D voxel_box_img;
layout(rgba32ui) uniform uimage3D quad_pool_img;

layout(std430, binding = 0) buffer giSurfaceList {
	uvec4 surfaceDispatch;
	uvec2 surfaceCells[];
};

layout(std430, binding = 1) buffer giWantedList {
	uint giWantedBits[];
};

uniform int frameCounter;

const int giWantedWords = VOXEL_VOLUME_SIZE * VOXEL_VOLUME_SIZE * (VOXEL_VOLUME_SIZE / 2) / 32;

void main() {
	ivec3 slot = ivec3(gl_GlobalInvocationID);
	ivec3 base = ivec3(slot.x * 16, slot.yz);

	if (slot == ivec3(0)) surfaceDispatch = uvec4(0u, 1u, 1u, 0u);

	if ((frameCounter & 31) == 0 && slot.x + slot.y * 64 + slot.z * 4096 < giWantedWords) giWantedBits[((frameCounter >> 5) & 1) * giWantedWords + slot.x + slot.y * 64 + slot.z * 4096] = 0u;

	if (texelFetch(quadHashSampler, base, 0).r == 0u) return;

	uint corner = texelFetch(quadHashSampler, base + ivec3(2, 0, 0), 0).r;
	uint edgeA = texelFetch(quadHashSampler, base + ivec3(3, 0, 0), 0).r;
	uint edgeB = texelFetch(quadHashSampler, base + ivec3(4, 0, 0), 0).r;
	uint uvFlags = corner >> 30u;
	int cellIndex = int(((corner >> 18u) & 4095u) | (((edgeA >> 18u) & 2047u) << 12u));
	ivec3 cell = ivec3(cellIndex % VOXEL_VOLUME_SIZE, (cellIndex / VOXEL_VOLUME_SIZE) % (VOXEL_VOLUME_SIZE / 2), cellIndex / (VOXEL_VOLUME_SIZE * (VOXEL_VOLUME_SIZE / 2)));
	uint index = uint(slot.x + slot.y * 64 + slot.z * 4096);
	uint previous = imageAtomicExchange(voxel_box_img, ivec3(cell.x * 2, cell.yz), index + 1u);
	ivec3 pointA = ivec3(corner & 63u, (corner >> 6u) & 63u, (corner >> 12u) & 63u);
	ivec3 pointB = ivec3(edgeA & 63u, (edgeA >> 6u) & 63u, (edgeA >> 12u) & 63u);
	ivec3 pointC = ivec3(edgeB & 63u, (edgeB >> 6u) & 63u, (edgeB >> 12u) & 63u);
	ivec3 spanA = pointB - pointA;
	ivec3 spanB = pointC - pointA;
	ivec3 facing = spanA.yzx * spanB.zxy - spanA.zxy * spanB.yzx;
	ivec3 low = min(min(pointA, pointB), min(pointC, pointB + spanB));
	ivec3 high = max(max(pointA, pointB), max(pointC, pointB + spanB));
	uvec3 boundLow = uvec3(low >> 2);
	uvec3 boundHigh = uvec3((high + 3) >> 2);
	uvec4 quad = uvec4(corner & 262143u, edgeA & 262143u, edgeB & 262143u, previous);
	bool aligned = int(spanA.x != 0) + int(spanA.y != 0) + int(spanA.z != 0) == 1 && int(spanB.x != 0) + int(spanB.y != 0) + int(spanB.z != 0) == 1 && facing != ivec3(0);
	int axis = facing.x != 0 ? 0 : (facing.y != 0 ? 1 : 2);
	ivec2 plane = ivec2(axis == 0 ? 1 : 0, axis == 2 ? 1 : 2);
	ivec2 uvCorner = ivec2(uvFlags, uvFlags >> 1u) & 1;
	ivec2 uvSpanA = (ivec2(edgeA >> 29u, edgeA >> 30u) & 1) - uvCorner;
	ivec2 uvSpanB = (ivec2(edgeB >> 18u, edgeB >> 19u) & 1) - uvCorner;
	bool sideways = aligned && spanA[plane.x] == 0;
	ivec2 start = aligned ? (sideways ? ivec2(spanA[plane.y] < 0, spanB[plane.x] < 0) : ivec2(spanA[plane.x] < 0, spanB[plane.y] < 0)) : ivec2(0);
	ivec2 uvStart = uvCorner + start.x * uvSpanA + start.y * uvSpanB;
	bool holes = false;

	imageAtomicOr(voxel_box_img, ivec3(cell.x * 2 + 1, cell.yz), (1u << boundLow.x) | (1u << boundHigh.x) | (512u << boundLow.y) | (512u << boundHigh.y) | (262144u << boundLow.z) | (262144u << boundHigh.z));

	if (abs(uvSpanA.x) + abs(uvSpanA.y) == 1 && abs(uvSpanB.x) + abs(uvSpanB.y) == 1 && abs(uvSpanA.x) != abs(uvSpanB.x)) {
		for (int i = 0; i < 8; i++) {
			holes = holes || texelFetch(quadHashSampler, base + ivec3(6 + i, 0, 0), 0).r != 0u;
		}
	}

	quad.a |= (uint((sideways ? uvSpanB.x : uvSpanA.x) == 0) << 21u) | (uint(uvStart.x & 1) << 22u) | (uint(uvStart.y & 1) << 23u) | (uint(holes) << 24u);

	if (aligned) {
		uint face = uint(axis * 2 + int(facing[axis] > 0));

		quad.r = uint(low.x) | (uint(low.y) << 6u) | (uint(low.z) << 12u) | (face << 18u) | 0x80000000u;
		quad.g = uint(high.x) | (uint(high.y) << 6u) | (uint(high.z) << 12u);
	}

	imageStore(quad_pool_img, ivec3(index & 63u, (index >> 6u) & 63u, index >> 12u), quad);
}
