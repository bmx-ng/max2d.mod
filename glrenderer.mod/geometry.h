/* One slot per submission position. Position is only a lookup hint:
   reuse requires byte equality of every input to vertex expansion. */
enum { GL_CACHE_SLOTS=32, GL_CACHE_LIMIT=8*1024*1024, GL_DIRTY_RANGES=32 };
typedef struct {
    GLuint buffer;
    unsigned char *mirror;
    size_t cpu,gpu;
    int unit,count,full,cooldown,height;
    float sx,sy,ox,oy;
} GeometrySlot;

typedef struct {
    GeometrySlot slots[GL_CACHE_SLOTS];
    int enabled,adaptive,next;
    int64_t uploads,reused,skipped,bypasses,cpu,gpu;
} GeometryCache;

typedef struct {
    GeometrySlot *slot;
    int first[GL_DIRTY_RANGES],end[GL_DIRTY_RANGES],ranges;
} GeometryPlan;
