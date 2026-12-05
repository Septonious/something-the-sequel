layout(std430, binding = 1) buffer giWantedList {
    uint giWantedBits[];
};

const int giWantedWords = VOXEL_VOLUME_SIZE * VOXEL_VOLUME_SIZE * (VOXEL_VOLUME_SIZE / 2) / 32;

int giWantedIndex(ivec3 cell) {
    ivec3 slot = ivec3(mod(vec3(cell) + floor(cameraPosition), voxelVolumeSize));

    return slot.x + (slot.y + slot.z * (VOXEL_VOLUME_SIZE / 2)) * VOXEL_VOLUME_SIZE;
}

bool giWanted(ivec3 cell) {
    int index = giWantedIndex(cell);

    return (((giWantedBits[index >> 5] | giWantedBits[giWantedWords + (index >> 5)]) >> uint(index & 31)) & 1u) != 0u;
}

void giWantedMark(ivec3 cell) {
    int index = giWantedIndex(cell);
    int word = ((frameCounter >> 5) & 1) * giWantedWords + (index >> 5);
    uint bit = 1u << uint(index & 31);

    if ((giWantedBits[word] & bit) == 0u) atomicOr(giWantedBits[word], bit);
}
