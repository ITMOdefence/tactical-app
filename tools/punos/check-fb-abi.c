/* Compile-only check against the Linux UAPI used by the target kernel. */
#include <linux/fb.h>
#include "fbdev.h"
#define CHECK_MEMBER(ours, official, member) \
    _Static_assert(__builtin_offsetof(struct ours, member)==__builtin_offsetof(struct official, member), #member " ABI offset")
_Static_assert(sizeof(struct UtmFbVar)==sizeof(struct fb_var_screeninfo), "variable framebuffer ABI");
_Static_assert(sizeof(struct UtmFbFix)==sizeof(struct fb_fix_screeninfo), "fixed framebuffer ABI");
CHECK_MEMBER(UtmFbVar,fb_var_screeninfo,xres);
CHECK_MEMBER(UtmFbVar,fb_var_screeninfo,bits_per_pixel);
CHECK_MEMBER(UtmFbVar,fb_var_screeninfo,red);
CHECK_MEMBER(UtmFbFix,fb_fix_screeninfo,smem_len);
CHECK_MEMBER(UtmFbFix,fb_fix_screeninfo,line_length);
