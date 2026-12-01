#include "/lib/common.glsl"
#ifdef FSH
/* RENDERTARGETS: 3 */
#if defined GI && defined GI_FAR_COLOR_BLUR
uniform sampler2D depthtex0, colortex11;
#ifdef GENERATED_MATERIAL_DATA
uniform sampler2D colortex7;
uniform mat4 gbufferModelView;
#endif
uniform vec3 cameraPosition;
uniform int frameCounter;
uniform mat4 gbufferProjectionInverse, gbufferModelViewInverse;
#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giNormal.glsl"
#include "/lib/vx/giEmission.glsl"
#include "/lib/vx/giMovingEmission.glsl"
#if GI_FAR_PASS != 0
uniform sampler2D colortex3;
#endif
#endif
void main() {
#if defined GI && defined GI_FAR_COLOR_BLUR
    ivec2 q = ivec2(gl_FragCoord.xy);
    ivec2 full = textureSize(depthtex0,0);
    ivec2 size = max(full/8,ivec2(1));
    #if GI_FAR_PASS == 0
    if (any(greaterThanEqual(q,size))) discard;
    // Partition the full-resolution image exactly, including odd window sizes.
    ivec2 lo = q*full/size, hi = (q+1)*full/size;
    vec3 sum=vec3(0.0); float depth=0.0, total=0.0;
    for (int y=lo.y; y<hi.y; ++y) for (int x=lo.x; x<hi.x; ++x) {
        ivec2 p=ivec2(x,y);
        vec4 emitterData=texelFetch(colortex11,p,0);
        if (giIsMovingEmitter(emitterData.r)) continue;
        float encoded=emitterData.a;
        if (!giEmissionValid(encoded)) continue;
        vec3 emission=giUnpackEmission(encoded);
        float peak=maxOf(emission);
        if (peak<=0.0) continue;
        float z=texelFetch(depthtex0,p,0).r;
        if (z<=0.56 || z>=1.0) continue;
        vec3 view=giToView(vec3((vec2(p)+0.5)/vec2(full),z));
        if (isInsideVoxelVolume(worldToVoxel(ToWorld(view)))) continue;
        float d=-view.z;
        // Do not average unrelated depth layers into a nonexistent intermediate source.
        if (total>0.0 && abs(d-depth)>3.0) {
            if (peak<=total) continue;
            sum=vec3(0.0); total=0.0; depth=0.0;
        }
        depth=(depth*total+d*peak)/(total+peak);
        total+=peak; sum+=emission;
    }
    gl_FragData[0]=vec4(sum/float(max((hi.x-lo.x)*(hi.y-lo.y),1)),depth);
    #else
    #if GI_FAR_PASS == 1
    const ivec2 axis=ivec2(1,0);
    #else
    const ivec2 axis=ivec2(0,1);
    #endif
    if (any(greaterThanEqual(q,size))) discard;
    vec2 uv=(vec2(q)+0.5)/vec2(size);
    ivec2 p=clamp(ivec2(uv*vec2(full)),ivec2(0),full-1);
    float z=texelFetch(depthtex0,p,0).r;
    if (z<=0.56 || z>=1.0) {gl_FragData[0]=vec4(0.0);return;}
    vec3 view=giToView(vec3((vec2(p)+0.5)/vec2(full),z));
    if (isInsideVoxelVolume(worldToVoxel(ToWorld(view)))) {gl_FragData[0]=vec4(0.0);return;}
    vec2 scale=abs(vec2(gbufferProjectionInverse[0].x,gbufferProjectionInverse[1].y));
    float depth=-view.z;
    vec2 pitch=2.0*depth*scale/vec2(size);
    float stepSize=dot(pitch,vec2(axis));
    // Two separable Gaussian passes: isotropic on a constant-depth surface.
    // Fit four standard deviations in the 64-tap radius even at large render sizes.
    float sigma=min(3.2,16.0*min(pitch.x,pitch.y));
    int radius=int(clamp(ceil(4.0*sigma/max(stepSize,0.0001)),1.0,64.0));
    vec3 sum=vec3(0.0);
    for (int i=-radius;i<=radius;++i) {
        ivec2 tap=q+axis*i;
        if(any(lessThan(tap,ivec2(0)))||any(greaterThanEqual(tap,size))) continue;
        vec4 e=texelFetch(colortex3,tap,0);
        if(e.a<=0.0 || abs(e.a-depth)>=6.0 || maxOf(e.rgb)<=0.0) continue;
        float x=float(i)*stepSize/max(sigma,0.0001);
        float w=exp(-0.5*x*x)*(1.0-smoothstep(3.0,4.0,abs(x)));
        w*=1.0-smoothstep(1.0,6.0,abs(e.a-depth));
        #if GI_FAR_PASS == 1
        // Convert averaged radiance to projected emitter area in world units.
        // Area is applied only once; never normalize away distance falloff.
        w*=4.0*scale.x*scale.y*e.a*e.a/float(size.x*size.y);
        #endif
        sum+=e.rgb*w;
    }
    gl_FragData[0]=vec4(min(sum,vec3(1024.0)),depth);
    #endif
#else
    gl_FragData[0]=vec4(0.0);
#endif
}
#endif
#ifdef VSH
void main() { gl_Position=ftransform(); }
#endif
