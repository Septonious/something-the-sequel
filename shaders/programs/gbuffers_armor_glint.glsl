//Settings//
#include "/lib/common.glsl"

#define GBUFFERS_ARMOR_GLINT

#ifdef FSH

// VSH Data //
in vec4 color;
in vec2 texCoord;

// Uniforms //
uniform sampler2D texture;
uniform sampler2D colortex9;

// Main //
void main() {
    vec4 albedo = texture2D(texture, texCoord) * color;

    // Before deferred lighting, keep additive overlays out of the material albedo.
    vec3 contribution = pow(albedo.rgb * 0.5, vec3(2.0));
    bool staged = texelFetch(colortex9, ivec2(gl_FragCoord.xy), 0).a <= -1.0;

    /* RENDERTARGETS: 0,4 */
    gl_FragData[0] = vec4(staged ? vec3(0.0) : contribution, 0.0);
    gl_FragData[1] = vec4(staged ? contribution : vec3(0.0), 0.0);
}

#endif

//**//**//**//**//**//**//**//**//**//**//**//**//**//**//

#ifdef VSH

// VSH Data //
out vec4 color;
out vec2 texCoord;

// Main //
void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

    color = gl_Color;

    gl_Position = ftransform();
}

#endif