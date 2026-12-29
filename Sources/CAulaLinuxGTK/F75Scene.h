// Orthographic F75 Max renderer shared by GTK and Android.
// The cached surface packs key index + 1, light response and luminance.
// Only camera/size changes require triangle traversal and a depth buffer.
#pragma once
#include <stdint.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
typedef struct {
    const int16_t *xyz;
    const uint16_t *indices;
    int vertices,count;
    float x,y,z;
    int key,kind,shade;
} FPart;
#include "F75Mesh.inc"

typedef struct { float x,y,z,lum,spill; } FPoint;
typedef struct {
    int width,height;
    float pitch,yaw,zoom,unit;
    float *depth;
    uint32_t *surface;
    FPoint anchors[97]; // key labels, then LCD at index 96
} FScene;

static float f_limit(float v,float lo,float hi) { return fminf(hi,fmaxf(lo,v)); }

static FPoint f_project(FScene *s,float x,float y,float z) {
    float cy=cosf(s->yaw), sy=sinf(s->yaw), cp=cosf(s->pitch), sp=sinf(s->pitch);
    float d=z*cp+y*sp;
    return (FPoint){s->width*.5f+s->unit*(x*cy+d*sy),
        s->height*.5f+s->unit*(y*cp-z*sp),d*cy-x*sy,0,0};
}

static void f_triangle(FScene *s,FPoint a,FPoint b,FPoint c,int key,int shade,int kind) {
    float bx=b.x-a.x, by=b.y-a.y, cx=c.x-a.x, cy=c.y-a.y;
    float det=bx*cy-by*cx;
    if(fabsf(det)<.0001f) return;
    int left=fmaxf(0,floorf(fminf(a.x,fminf(b.x,c.x))));
    int right=fminf(s->width-1,ceilf(fmaxf(a.x,fmaxf(b.x,c.x))));
    int top=fmaxf(0,floorf(fminf(a.y,fminf(b.y,c.y))));
    int bottom=fminf(s->height-1,ceilf(fmaxf(a.y,fmaxf(b.y,c.y))));
    int leftCenter=ceilf(fminf(a.x,fminf(b.x,c.x))-.5001f);
    int rightCenter=floorf(fmaxf(a.x,fmaxf(b.x,c.x))-.4999f);
    if(leftCenter>rightCenter) return;
    left=leftCenter>left?leftCenter:left;
    right=rightCenter<right?rightCenter:right;
    float dzx=(cy*(b.z-a.z)-by*(c.z-a.z))*s->unit/det;
    float dzy=(bx*(c.z-a.z)-cx*(b.z-a.z))*s->unit/det;
    float diffuse=(.85f+.35f*dzx+.48f*dzy)/sqrtf(1+dzx*dzx+dzy*dzy);
    int lum=f_limit(shade*(.46f+.68f*fmaxf(0,diffuse)),1,255);
    int light=0;
    if(kind==2) { lum=12; light=128; }
    else if(kind==3) { lum=56; light=255; }
    else if(kind==4) lum=f_limit(shade*.75f+80*powf(fmaxf(diffuse,0),10),0,255);
    uint32_t material=((key+1)<<16)|(light<<8)|lum;
    for(int y=top;y<=bottom;y++) {
        for(int x=left;x<=right;x++) {
            float dx=x+.5f-a.x, dy=y+.5f-a.y;
            float u=(dx*cy-dy*cx)/det, v=(dy*bx-dx*by)/det;
            if(u<-.0001f || v<-.0001f || u+v>1.0001f) continue;
            float z=a.z+u*(b.z-a.z)+v*(c.z-a.z);
            int i=y*s->width+x;
            if(z>s->depth[i]) {
                s->depth[i]=z;
                if(kind==1) {
                    float intensity=a.lum+u*(b.lum-a.lum)+v*(c.lum-a.lum);
                    float spill=a.spill+u*(b.spill-a.spill)+v*(c.spill-a.spill);
                    s->surface[i]=((key+1)<<16)|((unsigned)f_limit(spill,0,254)<<8)|(unsigned)f_limit(intensity,1,255);
                } else s->surface[i]=material;
            }
        }
    }
}

static int f_begin(FScene *s,int w,int h,float pitch,float yaw,float zoom) {
    if(w<=0 || h<=0 || (int64_t)w*h>8000000) return 0;
    free(s->surface);
    s->surface=calloc(w*h,sizeof(uint32_t));
    s->depth=malloc(w*h*sizeof(float));
    if(!s->surface || !s->depth) {
        free(s->surface); free(s->depth);
        s->surface=NULL; s->depth=NULL;
        return 0;
    }
    for(int i=0;i<w*h;i++) s->depth[i]=-100;
    s->width=w; s->height=h;
    s->pitch=f_limit(pitch,0,.65f);
    s->yaw=f_limit(yaw,-.65f,.65f);
    s->zoom=f_limit(zoom,.75f,2);
    float height=7.49f*cosf(s->pitch)+1.8f*sinf(s->pitch);
    float width=17.06f*cosf(s->yaw)+(7.49f*sinf(s->pitch)+1.8f)*fabsf(sinf(s->yaw));
    s->unit=.95f*s->zoom*fminf(w/width,h/height);
    FPoint *v=malloc(F_MAX_VERTICES*sizeof(FPoint));
    if(!v) {
        free(s->depth); free(s->surface);
        s->surface=NULL; s->depth=NULL;
        return 0;
    }
    // The source's six rings have 28 vertices each, followed by the dish centre.
    const float finish[]={.08f,.10f,.34f,.72f,1.f,1.f,.90f};
    const float spill[]={76,52,12,3,0,0,0};
    for(size_t n=0;n<sizeof(f_parts)/sizeof(*f_parts);n++) {
        const FPart *p=&f_parts[n];
        if(p->kind==1) s->anchors[p->key]=f_project(s,p->x,-p->y-.068f,p->z+.461f);
        float radius=p->kind==1 ? (p->xyz[0]/3500.f) : 1;
        for(int i=0;i<p->vertices;i++) {
            const int16_t *q=p->xyz+i*3;
            v[i]=f_project(s,p->x+q[0]/3500.f,-p->y-q[1]/3500.f,p->z+q[2]/3500.f);
            if(p->kind==1) {
                int layer=i/28;
                float x=q[0]/(3500.f*radius), y=q[1]/3500.f;
                float rim=layer==4 ? 26 : 0;
                float studio=1-.20f*x+.24f*y-.18f*s->yaw;
                v[i].lum=p->shade*finish[layer]*studio+rim+6;
                v[i].spill=spill[layer];
            }
        }
        for(int i=0;i<p->count;i+=3) {
            const uint16_t *t=p->indices+i;
            f_triangle(s,v[t[0]],v[t[1]],v[t[2]],p->key,p->shade,p->kind);
        }
    }
    free(v);
    free(s->depth);
    s->depth=NULL;
    s->anchors[96]=f_project(s,6.235f,-2.691f,.235f);
    return 1;
}

static int f_pick(const FScene *s,int x,int y) {
    if(!s->surface || x<0 || y<0 || x>=s->width || y>=s->height) return -1;
    return (int)(s->surface[y*s->width+x]>>16)-1;
}

static uint32_t f_color(uint32_t material,const uint32_t *colors) {
    if(!material) return 0;
    int id=material>>16, shade=material&255, amount=(material>>8)&255;
    uint32_t rgb=id?colors[id-1]:0;
    if(amount==255) amount=395;
    else if(rgb&0x1000000) { rgb=0xff921e; amount=185; shade/=2; }
    uint32_t out=0xff000000;
    for(int shift=0;shift<=16;shift+=8) {
        unsigned v=shade+(((rgb>>shift)&255)*amount>>8);
        out|=(v>255?255:v)<<shift;
    }
    return out;
}
