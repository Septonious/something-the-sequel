#ifndef SOLAS_OCT_NORMAL
#define SOLAS_OCT_NORMAL
vec2 pbrOctEncode(vec3 n) {
    n /= max(dot(abs(n), vec3(1.0)), 0.000001);

    if (n.z < 0.0) n.xy = (1.0 - abs(n.yx)) * (step(vec2(0.0), n.xy) * 2.0 - 1.0);

    return n.xy * 0.5 + 0.5;
}

vec3 pbrOctDecode(vec2 v) {
    vec2 p = v * 2.0 - 1.0;
    vec3 n = vec3(p, 1.0 - abs(p.x) - abs(p.y));
    n.xy -= (step(vec2(0.0), n.xy) * 2.0 - 1.0) * max(-n.z, 0.0);
    return normalize(n);
}

#endif
