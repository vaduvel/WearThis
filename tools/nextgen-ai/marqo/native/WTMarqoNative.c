#include "WTMarqoNative.h"
#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "turbojpeg.h"

enum { SIDE = 224, PLANE = SIDE * SIDE, SHIFT = 22, ROUNDING = 1 << (SHIFT - 1) };
enum { INVALID = -1, NO_MEMORY = -2, CODEC = -3, COEFFICIENT = -4 };

typedef unsigned char u8x4 __attribute__((ext_vector_type(4)));
typedef int32_t i32x4 __attribute__((ext_vector_type(4)));
typedef struct { int low, count; int32_t *coeff; } KernelRow;
typedef struct { KernelRow rows[SIDE]; int32_t *coeff; size_t capacity; int input; } Kernel;

struct WTMarqoScratch {
    uint8_t *rgba;
    size_t rgba_capacity;
    u8x4 *horizontal;
    size_t horizontal_capacity;
    Kernel x, y;
    tjhandle decoder;
};

WTMarqoScratch *wt_marqo_create(void) {
    return (WTMarqoScratch *)calloc(1,sizeof(WTMarqoScratch));
}

void wt_marqo_destroy(WTMarqoScratch *s) {
    if (!s) return;
    if (s->decoder) tj3Destroy(s->decoder);
    free(s->rgba); free(s->horizontal); free(s->x.coeff); free(s->y.coeff);
    free(s);
}

static int extent(int w,int h,int orientation) {
    return w > 0 && h > 0 && w <= 16384 && h <= 16384 &&
        (int64_t)w*h <= 32000000 && orientation >= 1 && orientation <= 8;
}

static double cubic(double value) {
    const double x=fabs(value), a=-0.5;
    if (x<1) return ((a+2)*x-(a+3))*x*x+1;
    if (x<2) return (((x-5)*x+8)*x-4)*a;
    return 0;
}

static int kernel(Kernel *k,int n) {
    if (k->input==n) return 0;
    const double scale=(double)n/SIDE, sampling=scale>1?scale:1, support=2*sampling;
    const size_t stride=2*(size_t)ceil(support)+1;
    const size_t needed=SIDE*stride;
    if(k->capacity<needed) {
        int32_t *p=(int32_t *)realloc(k->coeff, needed*sizeof(*p));
        if(!p) return NO_MEMORY;
        k->coeff=p; k->capacity=needed;
    }
    k->input=0;
    for(int i=0;i<SIDE;++i) {
        const double center=((double)i+0.5)*scale;
        int low=(int)(center-support+0.5), high=(int)(center+support+0.5);
        if(low<0) low=0;
        if(high>n) high=n;
        if(low>=high || (size_t)(high-low)>stride) return COEFFICIENT;
        double total=0;
        for(int p=low;p<high;++p)
            total+=cubic(((double)p-center+0.5)/sampling);
        if(total==0 || !isfinite(total)) return COEFFICIENT;
        const double fixed=1<<SHIFT;
        int64_t positives=0, negatives=0;
        KernelRow *row=k->rows+i;
        row->low=low; row->count=high-low; row->coeff=k->coeff+i*stride;
        for(int p=low;p<high;++p) {
            const double coeff=(cubic(((double)p-center+0.5)/sampling)/total)*fixed;
            const int32_t q=(int32_t)(coeff<0?coeff-0.5:coeff+0.5);
            row->coeff[p-low]=q;
            if(q>0) positives+=q; else negatives-=q;
        }
        // Verify accumulator and every possible prefix are in range for uint8 channels.
        if(positives>((INT32_MAX-ROUNDING)/255) || negatives>(INT32_MAX/255))
            return COEFFICIENT;
    }
    k->input=n;
    return 0;
}

static ptrdiff_t raw_pixel(int x,int y,int w,int h,int o){
    int rx=x,ry=y;
    switch(o) {
        case 2: rx=w-1-x; break;
        case 3: rx=w-1-x; ry=h-1-y; break;
        case 4: ry=h-1-y; break;
        case 5: rx=y; ry=x; break;
        case 6: rx=y; ry=h-1-x; break;
        case 7: rx=w-1-y; ry=h-1-x; break;
        case 8: rx=w-1-y; ry=x; break;
    }
    return (ptrdiff_t)4*((ptrdiff_t)ry*w+rx);
}

static inline u8x4 clip(i32x4 acc) {
    acc=acc>>SHIFT;
    acc=acc<0?0:acc;
    acc=acc>255?255:acc;
    return __builtin_convertvector(acc,u8x4);
}

static int resample(WTMarqoScratch *s,const uint8_t *rgba,int w,int h,int o,float *out) {
    const int ww=o>=5?h:w,hh=o>=5?w:h;
    int r=kernel(&s->x,ww);
    if(r) return r;
    r=kernel(&s->y,hh);
    if(r) return r;
    const size_t needed=(size_t)hh*SIDE;
    if(needed>s->horizontal_capacity) {
        u8x4 *p=(u8x4 *)realloc(s->horizontal,needed*sizeof(u8x4));
        if(!p) return NO_MEMORY;
        s->horizontal=p; s->horizontal_capacity=needed;
    }
    const ptrdiff_t dx=ww>1?raw_pixel(1,0,w,h,o)-raw_pixel(0,0,w,h,o):0;
    for(int y=0;y<hh;++y) {
        const ptrdiff_t origin=raw_pixel(0,y,w,h,o);
        for(int x=0;x<SIDE;++x){
            const KernelRow *k=s->x.rows+x;
            ptrdiff_t index=origin+k->low*dx;
            i32x4 acc=(i32x4)ROUNDING;
            for(int q=0;q<k->count;++q){
                u8x4 p;
                memcpy(&p,rgba+index,sizeof(p));
                acc+=__builtin_convertvector(p,i32x4)*k->coeff[q];
                index+=dx;
            }
            s->horizontal[y*SIDE+x]=clip(acc);
        }
    }
    float norm[256];
    for(int i=0;i<256;++i) norm[i]=((float)i/255.0f-0.5f)/0.5f;
    for(int y=0;y<SIDE;++y) {
        const KernelRow *k=s->y.rows+y;
        for(int x=0;x<SIDE;++x) {
            i32x4 acc=(i32x4)ROUNDING;
            for(int q=0;q<k->count;++q) {
                const u8x4 rgb=s->horizontal[(k->low+q)*SIDE+x];
                acc+=__builtin_convertvector(rgb,i32x4)*k->coeff[q];
            }
            const u8x4 color=clip(acc);
            const int i=y*SIDE+x;
            out[i]=norm[color[0]]; out[PLANE+i]=norm[color[1]]; out[2*PLANE+i]=norm[color[2]];
        }
    }
    return 0;
}

int wt_marqo_rgba(WTMarqoScratch *s,const uint8_t *pixels,size_t count,int w,int h,int o,float *out,size_t out_count) {
    if(!s || !pixels || !out || !extent(w,h,o) || count!=(size_t)w*h*4 || out_count!=3*PLANE)
        return INVALID;
    return resample(s,pixels,w,h,o,out);
}

int wt_marqo_jpeg(WTMarqoScratch *s,const uint8_t *data,size_t bytes,int w,int h,int o,float *out,size_t out_count) {
    if(!s || !data || !out || !extent(w,h,o) || bytes<2 || bytes>64000000 || out_count!=3*PLANE)
        return INVALID;
    if(!s->decoder) {
        s->decoder=tj3Init(TJINIT_DECOMPRESS);
        if(!s->decoder) return NO_MEMORY;
    }
    if(tj3Set(s->decoder,TJPARAM_STOPONWARNING,1) || tj3Set(s->decoder,TJPARAM_FASTDCT,0) ||
       tj3Set(s->decoder,TJPARAM_FASTUPSAMPLE,0) || tj3Set(s->decoder,TJPARAM_MAXPIXELS,32000000) ||
       tj3Set(s->decoder,TJPARAM_MAXMEMORY,192)) return CODEC;
    if(tj3DecompressHeader(s->decoder,data,bytes)!=0 || tj3Get(s->decoder,TJPARAM_JPEGWIDTH)!=w ||
       tj3Get(s->decoder,TJPARAM_JPEGHEIGHT)!=h || tj3Get(s->decoder,TJPARAM_PRECISION)!=8) return CODEC;
    /* This is an opaque RGB numeric-colorant path. Reject non-RGB/YCbCr JPEG
       rather than relying on an implicit grayscale, CMYK or YCCK conversion. */
    const int colorspace=tj3Get(s->decoder,TJPARAM_COLORSPACE);
    if(colorspace!=TJCS_RGB && colorspace!=TJCS_YCbCr) return CODEC;
    const size_t size=(size_t)w*h*4;
    if(s->rgba_capacity<size) {
        uint8_t *p=(uint8_t *)realloc(s->rgba,size);
        if(!p) return NO_MEMORY;
        s->rgba=p; s->rgba_capacity=size;
    }
    if(tj3Decompress8(s->decoder,data,bytes,s->rgba,w*4,TJPF_RGBX)!=0) return CODEC;
    return resample(s,s->rgba,w,h,o,out);
}
