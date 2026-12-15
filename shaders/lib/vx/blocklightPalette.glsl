#ifndef BLOCKLIGHT_PALETTE_GLSL
#define BLOCKLIGHT_PALETTE_GLSL

// GI uses stable, option-derived source colors. Indexing the constant table
// avoids walking the material chain for every bounce and flood-fill sample.
// This stores no temporal radiance. Chorus flash modulation remains at its
// existing GI source/output sites; the non-GI animated palette is unchanged.
const vec3 giBlocklightPalette[201] = vec3[201](
    vec3(0.0), // 0
    vec3(0.0), // 1
    vec3(0.0), // 2
    vec3(GLSP_R, GLSP_G, GLSP_B) * GLSP_I, // 3
    vec3(BS_R, BS_G, BS_B) * BS_I, // 4
    vec3(TLCF_R, TLCF_G, TLCF_B) * TLCF_I, // 5
    vec3(SOUL_R, SOUL_G, SOUL_B) * SOUL_I, // 6
    vec3(ER_R, ER_G, ER_B) * ER_I, // 7
    vec3(SL_R, SL_G, SL_B) * SL_I, // 8
    vec3(GS_R, GS_G, GS_B) * GS_I, // 9
    vec3(SLRL_R, SLRL_G, SLRL_B) * SLRL_I, // 10
    vec3(RACO_R, RACO_G, RACO_B) * RACO_I, // 11
    vec3(LAVA_R, LAVA_G, LAVA_B + 0.02) * LAVA_I, // 12
    vec3(CB_R, CB_G, CB_B) * CB_I, // 13
    vec3(AM_R, AM_G, AM_B) * AM_I, // 14
    vec3(TLCF_R, TLCF_G, TLCF_B) * TLCF_I, // 15
    vec3(SOUL_R, SOUL_G, SOUL_B) * SOUL_I, // 16
    vec3(0.0), // 17
    vec3(0.0), // 18
    vec3(0.0), // 19
    vec3(0.0), // 20
    vec3(MB_R, MB_G, MB_B) * MB_I, // 21
#if defined EMISSIVE_ORES && defined EMISSIVE_EMERALD_ORE
    normalize(vec3(0.05, 1.00, 0.15)) * 0.25, // 22
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_ORES && defined EMISSIVE_DIAMOND_ORE
    normalize(vec3(0.10, 0.40, 1.00)) * 0.25, // 23
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_ORES && defined EMISSIVE_COPPER_ORE
    normalize(vec3(0.60, 0.70, 0.30)) * 0.25, // 24
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_ORES && defined EMISSIVE_LAPIS_ORE
    normalize(vec3(0.00, 0.10, 1.20)) * 0.25, // 25
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_ORES && defined EMISSIVE_GOLD_ORE
    normalize(vec3(1.00, 0.75, 0.10)) * 0.25, // 26
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_ORES && defined EMISSIVE_IRON_ORE
    normalize(vec3(0.70, 0.40, 0.30)) * 0.25, // 27
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_ORES && defined EMISSIVE_REDSTONE_ORE
    normalize(vec3(1.00, 0.05, 0.00)) * 0.25, // 28
#else
    vec3(0.0),
#endif
    vec3(1.00, 0.05, 0.00) * 0.5, // 29
    vec3(1.00, 0.05, 0.00) * 0.5, // 30
    vec3(NP_R, NP_G, NP_B) * NP_I, // 31
    vec3(OF_R, OF_G, OF_B) * OF_I, // 32
    vec3(VF_R, VF_G, VF_B) * VF_I, // 33
    vec3(PF_R, PF_G, PF_B) * PF_I, // 34
#if defined EMISSIVE_FLOWERS
    normalize(vec3(1.00, 0.05, 0.05)) * 0.20, // 35
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_FLOWERS
    normalize(vec3(0.80, 0.20, 0.60)) * 0.40, // 36
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_FLOWERS
    normalize(vec3(0.80, 0.50, 0.05)) * 0.20, // 37
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_FLOWERS
    normalize(vec3(0.00, 0.15, 1.00)) * 0.20, // 38
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_FLOWERS
    normalize(vec3(0.80, 0.80, 0.80)) * 0.20, // 39
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_FLOWERS
    normalize(vec3(1.00, 0.70, 0.05)) * 0.20, // 40
#else
    vec3(0.0),
#endif
    vec3(JL_R, JL_G, JL_B) * JL_I, // 41
    vec3(ET_R, ET_G, ET_B) * ET_I, // 42
    normalize(vec3(1.0, 0.1, 0.1)), // 43
    normalize(vec3(1.0, 0.5, 0.1)), // 44
    normalize(vec3(1.0, 1.0, 0.1)), // 45
    normalize(vec3(0.7, 0.7, 0.0)), // 46
    normalize(vec3(0.1, 1.0, 0.1)), // 47
    normalize(vec3(0.0, 1.0, 0.1)), // 48
    normalize(vec3(0.1, 0.1, 1.0)), // 49
    normalize(vec3(0.5, 0.5, 1.0)), // 50
    normalize(vec3(0.1, 1.0, 1.0)), // 51
    normalize(vec3(0.7, 0.1, 1.0)), // 52
    normalize(vec3(1.0, 0.1, 1.0)), // 53
    normalize(vec3(1.0, 0.5, 1.0)), // 54
    normalize(vec3(0.3, 0.3, 0.3)), // 55
    normalize(vec3(0.9, 0.9, 0.9)), // 56
    normalize(vec3(0.5, 0.5, 0.5)), // 57
    normalize(vec3(0.7, 0.7, 0.7)), // 58
    normalize(vec3(0.6, 0.5, 0.4)), // 59
    vec3(BC_R, BC_G, BC_B) * BC_I, // 60
    vec3(0.0), // 61
    vec3(0.20, 0.55, 1.00) * 2.5, // 62
    vec3(1.00, 0.25, 0.75) * 2.5, // 63
    vec3(1.0, 0.2, 0.1) * 0.1, // 64
    vec3(1.0, 0.2, 0.1) * 0.2, // 65
    vec3(0.1, 0.5, 0.7) * 0.2, // 66
    vec3(0.0), // 67
    vec3(0.0), // 68
    vec3(0.1, 0.01, 0.15), // 69
    vec3(0.0), // 70
    vec3(EP_R, EP_G, EP_B) * EP_I, // 71
#if defined EMISSIVE_ORES
    vec3(0.4), // 72
#else
    vec3(0.0),
#endif
    vec3(1.0, 0.3, 0.1), // 73
#if defined EMISSIVE_FLOWERS
    normalize(vec3(1.00, 0.05, 0.05)) * 0.20, // 74
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_FLOWERS
    normalize(vec3(0.80, 0.20, 0.60)) * 0.20, // 75
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_FLOWERS
    normalize(vec3(0.80, 0.50, 0.05)) * 0.20, // 76
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_FLOWERS
    normalize(vec3(0.00, 0.15, 1.00)) * 0.20, // 77
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_FLOWERS
    normalize(vec3(0.80, 0.80, 0.80)) * 0.20, // 78
#else
    vec3(0.0),
#endif
#if defined EMISSIVE_FLOWERS
    normalize(vec3(1.00, 0.70, 0.05)) * 0.20, // 79
#else
    vec3(0.0),
#endif
    vec3(1.0, 0.96, 0.80) * 0.08, // 80
    vec3(1.1, 0.3, 0.1) * 0.25, // 81
    vec3(0.3, 0.6, 0.9) * 0.25, // 82
    vec3(CTL_R, CTL_G, CTL_B) * CTL_I, // 83
    vec3(CTL_R, CTL_G, CTL_B) * CTL_I, // 84
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I, // 85
    vec3(0.0), // 86
    vec3(0.0), // 87
    vec3(0.0), // 88
    vec3(0.0), // 89
    normalize(vec3(1.0, 0.1, 0.1)) * 0.25, // 90
    normalize(vec3(1.0, 1.0, 0.1)) * 0.25, // 91
    normalize(vec3(0.1, 0.1, 1.0)) * 0.25, // 92
    normalize(vec3(1.0, 0.1, 1.0)) * 0.25, // 93
    normalize(vec3(1.0, 0.5, 1.0)) * 0.25, // 94
    vec3(SLRL_R, SLRL_G, SLRL_B) * SLRL_I, // 95
    vec3(SLRL_R, SLRL_G, SLRL_B) * SLRL_I * 1.0, // 96
    vec3(SLRL_R, SLRL_G, SLRL_B) * SLRL_I * 0.8, // 97
    vec3(SLRL_R, SLRL_G, SLRL_B) * SLRL_I * 0.5333, // 98
    vec3(SLRL_R, SLRL_G, SLRL_B) * SLRL_I * 0.2667, // 99
    vec3(0.08, 0.55, 0.26) * 0.20, // 100
    vec3(0.45, 0.85, 1.0), // 101
    vec3(0.10, 0.65, 0.65) * 0.4, // 102
    vec3(0.20, 0.55, 1.0) / 15.0, // 103
    vec3(0.8, 0.25, 0.8) / 15.0, // 104
    vec3(0.8, 0.55, 0.3) / 15.0, // 105
    vec3(0.5, 0.15, 0.8) / 15.0, // 106
    vec3(1.0, 0.45, 0.12) * 0.4, // 107
    vec3(EP_R, EP_G, EP_B) * EP_I / 15.0, // 108
    vec3(0.7, 1.0, 0.2) * 0.1333, // 109
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 1.0 / 15.0, // 110
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 2.0 / 15.0, // 111
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 3.0 / 15.0, // 112
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 4.0 / 15.0, // 113
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 5.0 / 15.0, // 114
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 6.0 / 15.0, // 115
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 7.0 / 15.0, // 116
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 8.0 / 15.0, // 117
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 9.0 / 15.0, // 118
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 10.0 / 15.0, // 119
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 11.0 / 15.0, // 120
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 12.0 / 15.0, // 121
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 13.0 / 15.0, // 122
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 14.0 / 15.0, // 123
    vec3(LIGHT_R, LIGHT_G, LIGHT_B) * LIGHT_I * 15.0 / 15.0, // 124
    vec3(0.40, 1.0, 0.50) * 2.0 * 0.2, // 125
    vec3(0.40, 1.0, 0.50) * 3.0 * 0.2, // 126
    vec3(0.40, 1.0, 0.50) * 4.0 * 0.2, // 127
    vec3(0.40, 1.0, 0.50) * 5.0 * 0.2, // 128
    vec3(TLCF_R, TLCF_G, TLCF_B) * TLCF_I * 1.0 * 0.2, // 129
    vec3(TLCF_R, TLCF_G, TLCF_B) * TLCF_I * 2.0 * 0.2, // 130
    vec3(TLCF_R, TLCF_G, TLCF_B) * TLCF_I * 3.0 * 0.2, // 131
    vec3(TLCF_R, TLCF_G, TLCF_B) * TLCF_I * 4.0 * 0.2, // 132
    vec3(RACO_R, RACO_G, RACO_B) * RACO_I * 0.2, // 133
    vec3(RACO_R, RACO_G, RACO_B) * RACO_I * 0.467, // 134
    vec3(RACO_R, RACO_G, RACO_B) * RACO_I * 0.733, // 135
    vec3(RACO_R, RACO_G, RACO_B) * RACO_I * 1.0, // 136
    vec3(AM_R, AM_G, AM_B) * AM_I * 0.2, // 137
    vec3(AM_R, AM_G, AM_B) * AM_I * 0.4, // 138
    vec3(AM_R, AM_G, AM_B) * AM_I * 0.8, // 139
    vec3(AM_R, AM_G, AM_B) * AM_I * 1.0, // 140
    vec3(0.55, 0.6, 0.85), // 141
    vec3(1.0, 0.45, 0.12) * 0.8, // 142
    vec3(1.0, 0.5, 0.15) * 0.267, // 143
    vec3(1.0, 0.5, 0.15) * 0.533, // 144
    vec3(0.15, 0.75, 1.0) * 0.267, // 145
    vec3(0.15, 0.75, 1.0) * 0.533, // 146
    vec3(1.0, 0.05, 0.0) * 0.6, // 147
    vec3(TLCF_R, TLCF_G, TLCF_B) * TLCF_I * 0.867, // 148
    vec3(0.15, 0.75, 1.0) * 0.4, // 149
    vec3(0.15, 0.75, 1.0) * 0.8, // 150
    vec3(0.0), // 151
    vec3(0.0), // 152
    vec3(0.0), // 153
    vec3(0.0), // 154
    vec3(0.0), // 155
    vec3(0.0), // 156
    vec3(0.0), // 157
    vec3(0.0), // 158
    vec3(0.0), // 159
    vec3(0.0), // 160
    vec3(0.0), // 161
    vec3(0.0), // 162
    vec3(0.0), // 163
    vec3(0.0), // 164
    vec3(0.0), // 165
    vec3(0.0), // 166
    vec3(0.0), // 167
    vec3(0.0), // 168
    vec3(0.0), // 169
    vec3(0.0), // 170
    vec3(0.0), // 171
    vec3(0.0), // 172
    vec3(0.0), // 173
    vec3(0.0), // 174
    vec3(0.0), // 175
    vec3(0.0), // 176
    vec3(0.0), // 177
    vec3(0.0), // 178
    vec3(0.0), // 179
    vec3(0.0), // 180
    vec3(0.0), // 181
    vec3(0.0), // 182
    vec3(0.0), // 183
    vec3(0.0), // 184
    vec3(0.0), // 185
    vec3(0.0), // 186
    vec3(0.0), // 187
    vec3(0.0), // 188
    vec3(0.0), // 189
    vec3(0.0), // 190
    vec3(0.0), // 191
    vec3(0.0), // 192
    vec3(0.0), // 193
    normalize(vec3(1.00, 0.05, 0.05)) * 0.50, // 194
    normalize(vec3(1.00, 0.70, 0.05)) * 0.50, // 195
    normalize(vec3(0.80, 0.50, 0.05)) * 0.50, // 196
    normalize(vec3(0.10, 1.00, 0.10)) * 0.50, // 197
    normalize(vec3(0.00, 0.15, 1.00)) * 0.50, // 198
    normalize(vec3(0.70, 0.10, 1.00)) * 0.50, // 199
    normalize(vec3(0.80, 0.80, 0.80)) * 0.50 // 200
 );

vec3 getBlocklightColor(int id) {
    // Tall flower IDs share the same family palette as their small forms.
    if (id >= 305 && id <= 312) {
        const int flowerFamily[8] = int[8](36, 36, 37, 37, 35, 35, 36, 36);
        id = flowerFamily[id - 305];
    }
    if (id < 0 || id >= 201) return vec3(0.0);
    return giBlocklightPalette[id];
}

#endif
