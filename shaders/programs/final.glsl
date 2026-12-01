#include "/lib/common.glsl"

#ifdef FSH

// VSH Data //
in vec2 texCoord;

// Uniforms //
uniform sampler2D colortex1;

uniform float viewWidth, viewHeight;

// Pipeline Options //
const bool shadowHardwareFiltering0 = true;
const int noiseTextureResolution = 512;
const float shadowDistanceRenderMul = 1.0;
#if VOXEL_VOLUME_SIZE == 128
const float voxelDistance = 64.0;
#elif VOXEL_VOLUME_SIZE == 192
const float voxelDistance = 96.0;
#elif VOXEL_VOLUME_SIZE == 256
const float voxelDistance = 128.0;
#elif VOXEL_VOLUME_SIZE == 384
const float voxelDistance = 192.0;
#else
const float voxelDistance = 256.0;
#endif
const float wetnessHalflife = 128.0;
const vec4 colortex7ClearColor = vec4(0.0, 0.0, 0.0, 0.0);

#ifdef GI
const vec4 colortex11ClearColor = vec4(0.0, 0.0, 0.0, 0.0);
const vec4 colortex13ClearColor = vec4(0.0, 0.0, 0.0, 0.0);
/*
const int colortex0Format = RGB16F;
const int colortex11Format = RGBA16;
const int colortex13Format = RGBA8;
const int colortex14Format = RGBA32F;
const int colortex15Format = RGBA32F;
*/
#else
/*
const int colortex0Format = R11F_G11F_B10F; //Main HDR scene
const int colortex11Format = R8;
*/
#endif

/*
const int colortex1Format = R11F_G11F_B10F; //Tonemapped / final scene
const int colortex2Format = RGBA16F; //HDR TAA history
const int colortex4Format = R11F_G11F_B10F; //Reflections / auxiliary HDR
const int colortex5Format = RGBA16F;
const int colortex6Format = RG16F;
const int colortex7Format = RGBA16;
const int colortex8Format = RGBA16F;
const int colortex9Format = R11F_G11F_B10F;
const int colortex10Format = R11F_G11F_B10F;
*/

#if defined GI && defined GI_FAR_COLOR_BLUR
/*
const int colortex3Format = RGBA16F;
*/
#else
/*
const int colortex3Format = R11F_G11F_B10F;
*/
#endif

#ifdef WORLD_SPACE_REFLECTIONS
/*
const int colortex12Format = RGBA32F;
*/
#else
/*
const int colortex12Format = RG16F;
*/
#endif

// Includes //
#if MC_VERSION >= 11200
#include "/lib/post/sharpenFilter.glsl"
#endif

// Main //
void main() {
    vec3 color = texture2D(colortex1, texCoord).rgb;

	#if MC_VERSION >= 11200
	sharpenFilter(color, texCoord);
	#endif

    gl_FragColor.rgb = color;
}

#endif


//**//**//**//**//**//**//**//**//**//**//**//**//**//**//


#ifdef VSH

// VSH Data //
out vec2 texCoord;

// Main //
void main() {
    texCoord = gl_MultiTexCoord0.xy;
	
	gl_Position = ftransform();
}

#endif