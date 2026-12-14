#include "/lib/common.glsl"

#define COMPOSITE4

#ifdef FSH

// VSH Data //
in vec2 texCoord;

// Uniforms //
uniform float viewWidth, viewHeight;

uniform sampler2D colortex0;
#if defined GI && defined GI_DYNAMIC_LIGHTS
uniform sampler2D colortex9;
#endif
uniform sampler2D colortex2;
uniform sampler2D depthtex1;

#ifdef TAA
uniform sampler2D colortex7;
#ifdef GI
uniform sampler2D colortex11;
#ifdef GI_EDIT_RECOVERY
uniform sampler3D giReactiveSampler;
uniform int frameCounter;
#endif
#endif
uniform sampler2D depthtex0;

uniform vec3 cameraPosition, previousCameraPosition;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferPreviousProjection;
uniform mat4 gbufferPreviousModelView, gbufferModelViewInverse;
#endif

// Pipeline Options //
const bool colortex2Clear = false;

// Includes //
#ifdef TAA
#include "/lib/util/reprojection.glsl"

#define colortex1 colortex0
#include "/lib/antialiasing/taa.glsl"
#undef colortex1
#endif

// Main //
void main() {
    vec3 color = texture2DLod(colortex0, texCoord, 0.0).rgb;
    vec4 temporalHistory = vec4(0.0, color);

    #ifdef TAA
    float depth = texture2D(depthtex1, texCoord).r;
    float depth0 = texture2D(depthtex0, texCoord).r;

    if (depth0 > 0.56 && texture2D(colortex7, texCoord).b < 0.2) depth = depth0;

    #ifdef GI
    // Store current reactivity in the red channel of the existing RGBA history.
    float reactive = texelFetch(colortex11, ivec2(gl_FragCoord.xy), 0).r;
    #ifdef GI_EDIT_RECOVERY
    if (frameCounter < 2) reactive = 1.0;
    else if (reactive <= 0.5 && depth > 0.56 && depth < 1.0) {
        vec4 view = gbufferProjectionInverse * vec4(texCoord * 2.0 - 1.0, depth * 2.0 - 1.0, 1.0);
        vec3 world = mat3(gbufferModelViewInverse) * (view.xyz / view.w) + gbufferModelViewInverse[3].xyz;
        vec3 voxel = world + fract(cameraPosition) + vec3(VOXEL_VOLUME_SIZE, VOXEL_VOLUME_SIZE * 0.5, VOXEL_VOLUME_SIZE) * 0.5;
        ivec3 size = textureSize(giReactiveSampler, 0) / ivec3(3, 1, 1);
        ivec3 cell = ivec3(floor(voxel / 16.0));

        // giLink already dilates confirmed edits over their lighting reach.
        // One coherent coarse lookup prevents TAA from reviving removed light.
        if (all(greaterThanEqual(cell, ivec3(0))) && all(lessThan(cell, size)) && texelFetch(giReactiveSampler, cell, 0).r > 0.0) reactive = 1.0;
    }
    #endif
    temporalHistory = TemporalAA(color, reactive, depth);
    #else
    temporalHistory = TemporalAA(color, 0.0, depth);
    #endif
    color = temporalHistory.gba;
    #endif

    #if defined GI && defined GI_DYNAMIC_LIGHTS
    // Only the resolved display receives transient radiance. History remains static.
    color += texelFetch(colortex9, ivec2(gl_FragCoord.xy), 0).rgb;
    #endif
    // colortex1: resolved HDR, then tonemapped in-place by the normal composite flip.
    // colortex2: HDR TAA history.
    /* DRAWBUFFERS:12 */
    gl_FragData[0] = vec4(color, 1.0);
    gl_FragData[1] = temporalHistory;
}

#endif

//**//**//**//**//**//**//**//**//**//**//**//**//**//**//

#ifdef VSH

out vec2 texCoord;

void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    gl_Position = ftransform();
}

#endif
