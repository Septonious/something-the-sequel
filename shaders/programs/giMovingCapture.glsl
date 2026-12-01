#include "/lib/common.glsl"
#ifdef FSH
/* RENDERTARGETS: 9 */
#if defined GI && defined GI_DYNAMIC_LIGHTS
#include "/lib/vx/giMovingPixels.glsl"
#endif
void main(){
    gl_FragData[0]=vec4(0.0);
    #if defined GI && defined GI_DYNAMIC_LIGHTS
    ivec2 base=textureSize(depthtex0,0),tiles=giMovingTileSize(base),tile=ivec2(gl_FragCoord.xy),lo,hi;
    if(any(greaterThanEqual(tile,tiles))) return;
    giMovingTileBounds(tile,base,tiles,lo,hi);
    float sum=0.0;
    for(int y=lo.y;y<hi.y;++y) for(int x=lo.x;x<hi.x;++x) sum+=giMovingWeight(giMovingPixel(ivec2(x,y)));
    gl_FragData[0]=vec4(giPackMovingWeight(sum),1.0);
    #endif
}
#endif
#ifdef VSH
void main(){gl_Position=ftransform();}
#endif
