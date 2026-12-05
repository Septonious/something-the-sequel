#ifndef SOLAS_OPAQUE_MATERIAL
#define SOLAS_OPAQUE_MATERIAL
#include "/lib/util/octNormal.glsl"

// Staging layout (only before deferred7):
// 0 = unlit gamma-encoded albedo; 9 = two oct normals, negative alpha is the tag.
// 10 = emission, shading-normal length, subsurface. 11 = GI marker, smoothness,
// packed flags/metalness, packed GI emission. 13 = lightmap, vertex alpha, AO.
// Deferred7 consumes 11.gb locally and writes the resolved receptor into 13
// only for moving-emitter PT. Marker/emission (11.r/a) never need rewriting.
const int MATERIAL_TERRAIN = 1;
const int MATERIAL_ENTITY = 2;
const int MATERIAL_BLOCK = 3;
const int MATERIAL_LEAF_OR_HEAD = 4;
const int MATERIAL_FOLIAGE = 8;
const int MATERIAL_F0 = 16;

struct OpaqueMaterial {
    vec3 shadingNormal;
    vec3 geometryNormal;
    vec2 lightmap;
    float vertexAlpha;
    float vanillaAo;
    float emission;
    float smoothness;
    float puddle;
    float metalness;
    float f0;
    float subsurface;
    int flags;
};

vec3 materialSafeNormal(vec3 n) {
    float n2 = dot(n, n);

    return n2 > 1e-12 ? n * inversesqrt(n2) : vec3(0.0, 0.0, 1.0);
}

vec4 materialNormals(vec3 shading, vec3 geometry) {
    vec2 a = pbrOctEncode(materialSafeNormal(shading));
    vec2 b = pbrOctEncode(materialSafeNormal(geometry));
    return vec4(a, b.x, -1.0 - b.y);
}

bool materialIsOpaque(vec4 normals) {
    return normals.a <= -1.0;
}

float materialFlags(int flags, float metalness, float f0) {
    uint m = metalness > 0.0 || f0 <= 0.04 ? 1024u + uint(clamp(metalness, 0.0, 1.0) * 1023.0 + 0.5) : uint(clamp(f0, 0.0, 0.9) / 0.9 * 1023.0 + 0.5);
    return float((m << 5u) | uint(flags & 31)) / 65535.0;
}

float materialSmoothness(float smoothness, float puddle) {
    return float(uint(clamp(smoothness, 0.0, 1.0) * 8191.0 + 0.5) | (uint(clamp(puddle, 0.0, 1.0) * 7.0 + 0.5) << 13u)) / 65535.0;
}

OpaqueMaterial materialDecode(vec4 normals, vec3 parameters, vec4 metadata, vec4 lighting) {
    OpaqueMaterial m;
    uint bits = uint(metadata.b * 65535.0 + 0.5);
    uint smoothBits = uint(metadata.g * 65535.0 + 0.5);
    m.shadingNormal = pbrOctDecode(normals.rg) * (1.0 - parameters.g);
    m.geometryNormal = pbrOctDecode(vec2(normals.b, -1.0 - normals.a));
    m.lightmap = lighting.rg;
    m.vertexAlpha = lighting.b;
    m.vanillaAo = lighting.a;
    m.emission = parameters.r;
    m.smoothness = float(smoothBits & 8191u) / 8191.0;
    m.puddle = float(smoothBits >> 13u) / 7.0;
    uint reflectance = bits >> 5u;
    m.metalness = reflectance >= 1024u ? float(reflectance - 1024u) / 1023.0 : 0.0;
    m.f0 = reflectance >= 1024u ? 0.04 : float(reflectance) / 1023.0 * 0.9;
    m.subsurface = parameters.b;
    m.flags = int(bits & 31u);

    return m;
}
#endif
