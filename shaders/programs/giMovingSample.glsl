#include "/lib/common.glsl"
#ifdef FSH
/* RENDERTARGETS: 10 */
#if defined GI && defined GI_DYNAMIC_LIGHTS
uniform sampler2D colortex9;
#include "/lib/vx/giMovingPixels.glsl"
const int giMovingSamples=4;
float movingTileWeight(ivec2 q) {
    return giUnpackMovingWeight(texelFetch(colortex9,q,0).rgb);
}
// Exact tile partition; no reliance on implementation-specific NPOT mip filters.
// First choose a tile by its emitted flux, then an actual emissive pixel in it.
bool movingChoose(float u,out ivec2 p,out vec3 weighted) {
    ivec2 base=textureSize(depthtex0,0),tiles=giMovingTileSize(base);
    p=ivec2(0); weighted=vec3(0.0); float total=0.0;
    for(int y=0;y<tiles.y;++y) for(int x=0;x<tiles.x;++x) total+=movingTileWeight(ivec2(x,y));
    if(total<=0.0) return false;
    float target=min(u*total,total*(1.0-1e-7));float cdf=0.0,w=0.0;ivec2 chosen=ivec2(-1);
    for(int y=0;y<tiles.y && chosen.x<0;++y) for(int x=0;x<tiles.x;++x){
        float a=movingTileWeight(ivec2(x,y));
        if(a>0.0 && target<cdf+a){chosen=ivec2(x,y);w=a;break;}cdf+=a;
    }
    if(chosen.x<0) return false;
    u=clamp((target-cdf)/w,0.0,0.99999994); float pdfTile=w/total;
    ivec2 lo,hi;giMovingTileBounds(chosen,base,tiles,lo,hi);
    total=0.0;
    for(int y=lo.y;y<hi.y;++y) for(int x=lo.x;x<hi.x;++x) total+=giMovingWeight(giMovingPixel(ivec2(x,y)));
    if(total<=0.0) return false;
    target=min(u*total,total*(1.0-1e-7));cdf=0.0;
    for(int y=lo.y;y<hi.y;++y) for(int x=lo.x;x<hi.x;++x){
        ivec2 q=ivec2(x,y);vec3 e=giMovingPixel(q);float a=giMovingWeight(e);
        if(a>0.0 && target<cdf+a){p=q;weighted=e/max(pdfTile*(a/total)*float(base.x*base.y),1e-20);return true;}cdf+=a;
    }
    return false;
}
#endif
void main() {
    #if defined GI && defined GI_DYNAMIC_LIGHTS
    ivec2 q=ivec2(gl_FragCoord.xy);
    if(q.x>=giMovingSamples || q.y>=3) discard;
    ivec2 p;vec3 weighted;
    bool valid=movingChoose((float(q.x)+0.5)/float(giMovingSamples),p,weighted);
    // Store exact pixel coordinates in R11F_G11F_B10F via two base-64 digits.
    vec3 data=vec3(0.0);
    if(valid) {
        if(q.y==0) data=vec3(vec2(p%64),1.0);
        else if(q.y==1) data=vec3(vec2(p/64),0.0);
        // Sqrt encoding preserves weak sparks and avoids HDR saturation after area weighting.
        else data=sqrt(max(weighted,vec3(0.0)));
    }
    gl_FragData[0]=vec4(data,1.0);
    #else
    gl_FragData[0]=vec4(0.0);
    #endif
}
#endif
#ifdef VSH
void main(){gl_Position=ftransform();}
#endif
