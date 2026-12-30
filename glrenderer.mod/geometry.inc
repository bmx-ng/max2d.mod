static void release_slot(GeometryCache *cache,GeometrySlot *slot) {
    if (slot->buffer) glDeleteBuffers(1,&slot->buffer);
    free(slot->mirror);
    cache->gpu-=slot->gpu;
    cache->cpu-=slot->cpu;
    memset(slot,0,sizeof(*slot));
}

void m2d_gl_geometry_frame(M2DGL *c) {
    c->last_texture=c->last_target=0;
    GeometryCache *cache=&c->geometry;
    for (int i=cache->next;i<GL_CACHE_SLOTS;i++)
        if (cache->slots[i].buffer || cache->slots[i].cooldown) release_slot(cache,&cache->slots[i]);
    cache->next=0;
}

void m2d_gl_geometry_mode(M2DGL *c,int enabled,int adaptive) {
    c->geometry.next=0;
    m2d_gl_geometry_frame(c);
    c->geometry.enabled=enabled;
    c->geometry.adaptive=adaptive;
}

void m2d_gl_features(M2DGL *c,int *v) {
    v[0]=c->instances.program!=0;
    v[1]=c->use_instances;
    v[2]=c->multi.program!=0;
    v[3]=c->geometry.enabled;
    v[4]=c->geometry.adaptive;
}

void m2d_gl_geometry_stats(M2DGL *c,int64_t *out) {
    GeometryCache *cache=&c->geometry;
    out[0]=cache->uploads; out[1]=cache->reused; out[2]=cache->skipped;
    out[3]=cache->bypasses; out[4]=cache->cpu; out[5]=cache->gpu; out[6]=c->instanced_quads;
    out[7]=c->multi_draws; out[8]=c->texture_slots;
    out[9]=c->draws; out[10]=c->texture_changes; out[11]=c->target_changes;
    out[12]=c->scissors; out[13]=c->clip_draws; out[14]=c->clip_bytes;
}

/* A triangle vertex uses 32 input bytes. An indexed rectangle uses 64,
   plus eight physical clip bytes when clips vary within the batch. */
static void geometry_plan(M2DGL *c,GeometryPlan *p,const float *data,int count,int unit,int clipped) {
    GeometryCache *cache=&c->geometry;
    p->slot=NULL;
    p->ranges=1; p->first[0]=0; p->end[0]=count;
    if (!cache->enabled) return;
    if (cache->next>=GL_CACHE_SLOTS) { cache->bypasses++; return; }
    GeometrySlot *s=&cache->slots[cache->next++];
    if (s->cooldown) { s->cooldown--; cache->bypasses++; return; }
    int input=unit==32 ? 32 : 64;
    size_t bytes=(size_t)input*count, cpu=bytes+(clipped ? count*8 : 0), gpu=(size_t)unit*count;
    if (s->unit!=unit || gpu>s->gpu) {
        int full=s->full;
        release_slot(cache,s);
        if (cpu+gpu+cache->gpu+cache->cpu>GL_CACHE_LIMIT) { cache->bypasses++; return; }
        s->mirror=malloc(cpu);
        if (!s->mirror) { cache->bypasses++; return; }
        glGenBuffers(1,&s->buffer);
        if (!s->buffer) { release_slot(cache,s); return; }
        s->unit=unit; s->gpu=gpu; s->cpu=cpu; s->full=full;
        cache->gpu+=gpu; cache->cpu+=cpu;
    }
    p->slot=s;
    /* Clipped axis-aligned fills are trimmed in virtual coordinates. */
    if (clipped && unit!=72 && (s->height!=c->height || s->sx!=c->sx || s->sy!=c->sy || s->ox!=c->ox || s->oy!=c->oy))
        s->count=0;
    s->height=c->height; s->sx=c->sx; s->sy=c->sy; s->ox=c->ox; s->oy=c->oy;
    if (!s->count) {
        if (cache->adaptive) s->full++;
        return;
    }
    const unsigned char *src=(const unsigned char *)data;
    unsigned char *clips=s->mirror+s->gpu/unit*input;
    p->ranges=0;
    if (count<=s->count && !memcmp(src,s->mirror,bytes) &&
        (!clipped || !memcmp(c->clips,clips,count*8))) {
        s->full=0;
        return;
    }
    for (int i=0;i<count;i++) {
        if (i<s->count && !memcmp(src+i*input,s->mirror+i*input,input) &&
            (!clipped || !memcmp(c->clips[i],clips+i*8,8))) continue;
        int n=p->ranges;
        /* Coalesce tiny gaps and cap the number of driver calls. */
        if (!n || (i>p->end[n-1]+1 && n<GL_DIRTY_RANGES)) {
            p->first[n]=i;
            p->ranges=++n;
        }
        p->end[n-1]=i+1;
    }
    /* Repeatedly rewriting most of a busy buffer can stall the driver.
       Decide before expansion so a bypass always has complete vertex data. */
    if (cache->adaptive) {
        int changed=0;
        for (int j=0;j<p->ranges;j++) changed+=p->end[j]-p->first[j];
        s->full=changed*3>=count*2 ? s->full+1 : 0;
        if (s->full>=3) {
            p->ranges=1; p->first[0]=0; p->end[0]=count;
        }
    }
}

/* Leave the selected VBO bound for submit(). Never publish a failed upload. */
static int upload_geometry(M2DGL *c,GeometryPlan *p,const float *src,const float *vertices,
                           int count,int unit,int clipped,int64_t *streamed) {
    GeometryCache *cache=&c->geometry;
    GeometrySlot *s=p->slot;
    size_t total=(size_t)count*unit;
    int full=p->ranges==1 && !p->first[0] && p->end[0]==count;
    if (s && cache->adaptive && full && s->full>=3) {
        release_slot(cache,s);
        s->cooldown=8;
        s=NULL;
        cache->bypasses++;
    }
    if (!s) {
        glBindBuffer(GL_ARRAY_BUFFER,c->buffer);
        glBufferData(GL_ARRAY_BUFFER,total,vertices,GL_STREAM_DRAW);
        if (clipped) c->clip_bytes+=total/unit*(unit==72 ? 8 : 32);
        *streamed+=total;
        cache->uploads++;
        return 1;
    }
    glBindBuffer(GL_ARRAY_BUFFER,s->buffer);
    size_t sent=0;
    int input=unit==32 ? 32 : 64;
    /* Synchronize with the driver once for scattered changes. Keep the
       unmodified regions intact rather than orphaning the entire VBO. */
    unsigned char *mapped=NULL;
    if (p->ranges>1) {
        mapped=glMapBuffer(GL_ARRAY_BUFFER,GL_WRITE_ONLY);
        if (!mapped) { release_slot(cache,s); return fail("Cannot map geometry buffer"); }
    }
    for (int j=0;j<p->ranges;j++) {
        int i=p->first[j], n=p->end[j]-i;
        size_t len=(size_t)n*unit;
        if (mapped) memcpy(mapped+i*unit,(const unsigned char *)vertices+i*unit,len);
        else if (full && total==s->gpu) glBufferData(GL_ARRAY_BUFFER,total,vertices,GL_DYNAMIC_DRAW);
        else glBufferSubData(GL_ARRAY_BUFFER,i*unit,len,(const unsigned char *)vertices+i*unit);
        memcpy(s->mirror+i*input,(const unsigned char *)src+i*input,n*input);
        if (clipped) memcpy(s->mirror+s->gpu/unit*input+i*8,c->clips[i],n*8);
        sent+=len;
    }
    if (mapped && !glUnmapBuffer(GL_ARRAY_BUFFER)) {
        release_slot(cache,s);
        return fail("Invalidated OpenGL geometry buffer");
    }
    if (p->ranges && !checked()) { release_slot(cache,s); return 0; }
    s->count=count;
    cache->uploads+=mapped ? 1 : p->ranges;
    cache->reused+=total-sent;
    if (!sent) cache->skipped++;
    if (clipped) c->clip_bytes+=sent/unit*(unit==72 ? 8 : 32);
    *streamed+=sent;
    return 1;
}
