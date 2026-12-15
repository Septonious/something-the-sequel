#include "/lib/common.glsl"

#ifdef FSH

uniform float viewWidth, viewHeight;

uniform vec3 cameraPosition, previousCameraPosition;

uniform sampler2D colortex4, colortex12;
uniform sampler2D depthtex0;
#if defined GI && defined GI_EDIT_RECOVERY
uniform sampler3D giReactiveSampler;
uniform int frameCounter;
#endif

uniform mat4 gbufferProjection, gbufferProjectionInverse;
uniform mat4 gbufferModelView, gbufferModelViewInverse;

const bool colortex12Clear = false;

#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/util/ToScreen.glsl"
#include "/lib/pbr/farProbe.glsl"

void main() {
    ivec2 texel = ivec2(gl_FragCoord.xy);
    vec2 angle = (vec2(texel) + 0.5) / vec2(farProbeSize) * vec2(6.2831853, 3.1415927);
    vec3 direction = vec3(cos(angle.x) * sin(angle.y), cos(angle.y), sin(angle.x) * sin(angle.y));
    vec3 viewDirection = mat3(gbufferModelView) * direction;
    vec2 screen = ToScreen(viewDirection).xy;
    ivec2 pixel = ivec2(screen * vec2(viewWidth, viewHeight));
    float depth = viewDirection.z < 0.0 && clamp(screen, 0.0, 1.0) == screen ? texelFetch(depthtex0, pixel, 0).r : 0.0;
    vec4 probe = vec4(0.0);

    if (depth > 0.56) {
        if (depth < 1.0) {
            // Only the packed RGB8 probe needs the eighth-root HDR encoding.
            vec3 colour = min(floor(pow(max(texelFetch(colortex4, pixel, 0).rgb, vec3(0.0)), vec3(0.125)) * 127.5 + 0.5), 255.0);

            probe = vec4(colour.r * 65536.0 + colour.g * 256.0 + colour.b + 1.0, ToWorld(ToView(vec3((vec2(pixel) + 0.5) / vec2(viewWidth, viewHeight), depth))) + cameraPosition);
        }
    } else {
        #ifdef END
        // Unseen colour cannot be relit for a new flash. Retire that record
        // through the first dark frame; traced geometry and sky remain live.
        if (endFlashTransient()) {
            gl_FragData[0] = vec4(0.0);
            return;
        }
        #endif
        float nearest = 1.0e30;

        for (int i = 0; i < 9; i++) {
            ivec2 source = ivec2((texel.x + i % 3 - 1 + farProbeSize.x) % farProbeSize.x, texel.y + i / 3 - 1);

            if (source.y < 0 || source.y >= farProbeSize.y) continue;

            vec4 entry = texelFetch(colortex12, source, 0);
            vec3 offset = entry.yzw - cameraPosition;
            float entryDistance = length(offset);

            if (entry.x > 0.5 && entryDistance < nearest && farProbeTexel(offset / entryDistance) == texel) {
                nearest = entryDistance;
                probe = entry;
            }
        }

        if (probe.x < 0.5 && length(cameraPosition - previousCameraPosition) < 4.0) {
            probe = texelFetch(colortex12, texel, 0);

            for (int i = 0; i < 2 && probe.x > 0.5; i++) {
                probe = texelFetch(colortex12, farProbeTexel(normalize(direction * length(probe.yzw - cameraPosition) + (cameraPosition - previousCameraPosition))), 0);
            }
        }
        #if defined GI && defined GI_EDIT_RECOVERY
        if (frameCounter < 2) probe = vec4(0.0);
        else if (probe.x > 0.5) {
            vec3 voxel = probe.yzw - floor(cameraPosition) + vec3(VOXEL_VOLUME_SIZE, VOXEL_VOLUME_SIZE * 0.5, VOXEL_VOLUME_SIZE) * 0.5;
            ivec3 cell = ivec3(floor(voxel / 16.0));
            ivec3 size = textureSize(giReactiveSampler, 0) / ivec3(3, 1, 1);

            // This record contains captured color, so it cannot be relit after
            // an emitter or occluder edit. Retire only affected unseen records.
            if (all(greaterThanEqual(cell, ivec3(0))) && all(lessThan(cell, size))) {
                vec2 edit = texelFetch(giReactiveSampler, cell, 0).rg;
                if (edit.r > 0.0 && edit.g >= float(frameCounter)) probe = vec4(0.0);
            }
        }
        #endif
    }

    /* RENDERTARGETS: 12 */
    gl_FragData[0] = probe;
}

#endif

#ifdef VSH

void main() {
    gl_Position = ftransform();
}

#endif
