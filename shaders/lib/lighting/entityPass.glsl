// Both entity programs use the same pass selection. Iris discovers boolean
// menu options through a standalone #ifdef or #ifndef in the shader source.
#ifdef DEFERRED_ENTITIES
#if defined IRIS_FEATURE_ENTITY_TRANSLUCENT && !defined SOLAS_FORWARD_TRANSLUCENT
#define SOLAS_DEFERRED_ENTITY
#endif
#endif
