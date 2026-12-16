/* Native scanout for the PUNos UTM platform. Linux x86_64 framebuffer UAPI.
 * No host libc, HTTP, image export, or injected input is used at runtime. */
#ifndef PUNOS_UTM_FBDEV_H
#define PUNOS_UTM_FBDEV_H
#include <punos/syscall/syscall.h>
#include <sys/core.h>

struct UtmFbBitfield { u32 offset, length, msb_right; };
struct UtmFbVar {
    u32 xres, yres, xres_virtual, yres_virtual, xoffset, yoffset, bits_per_pixel, grayscale;
    struct UtmFbBitfield red, green, blue, transp;
    u32 nonstd, activate, height, width, accel_flags, pixclock;
    u32 left_margin, right_margin, upper_margin, lower_margin, hsync_len, vsync_len;
    u32 sync, vmode, rotate, colorspace, reserved[4];
};
struct UtmFbFix {
    char id[16]; u64 smem_start;
    u32 smem_len, type, type_aux, visual;
    u16 xpanstep, ypanstep, ywrapstep;
    u32 line_length; u64 mmio_start; u32 mmio_len, accel; u16 capabilities, reserved[2];
};
_Static_assert(sizeof(struct UtmFbVar) == 160, "fb_var_screeninfo x86_64 ABI");
_Static_assert(sizeof(struct UtmFbFix) == 80, "fb_fix_screeninfo x86_64 ABI");
struct UtmScanout {
    i32 fd; void *mapping; usize length;
    struct UtmFbVar variable; struct UtmFbFix fixed;
};
static struct UtmScanout utm_scanout = { .fd = -1 };
static void utm_fb_log(const char *text)
{
    usize size = 0; while (text[size]) ++size;
    i32 fd = open("/dev/console", O_WRONLY | O_CLOEXEC, 0);
    if (fd >= 0) { (void)write(fd, text, size); (void)close(fd); }
}
static ErrorCode utm_fb_open(void)
{
    struct UtmScanout *fb = &utm_scanout;
    fb->fd = open("/dev/fb0", O_RDWR | O_CLOEXEC, 0);
    if (fb->fd < 0) return core_error_from_errno(errno);
    if (ioctl(fb->fd, 0x4600, (unsigned long)&fb->variable) < 0 ||
        ioctl(fb->fd, 0x4602, (unsigned long)&fb->fixed) < 0) {
        (void)close(fb->fd); fb->fd = -1; return CORE_IO_ERROR;
    }
    struct UtmFbVar *v = &fb->variable;
    if (v->bits_per_pixel != 32 || v->red.offset != 16 || v->green.offset != 8 ||
        v->blue.offset != 0 || v->red.length != 8 || v->green.length != 8 || v->blue.length != 8 ||
        !v->xres || !v->yres || v->xres > 4096 || v->yres > 4096 ||
        (u64)(v->xres + v->xoffset) * 4 > fb->fixed.line_length ||
        (u64)(v->yres + v->yoffset) * fb->fixed.line_length > fb->fixed.smem_len ||
        fb->fixed.smem_len > 128 * 1024 * 1024) {
        (void)close(fb->fd); fb->fd = -1; return CORE_UNSUPPORTED;
    }
    /* With fbcon disabled the DRM fbdev client needs an explicit initial modeset. */
    v->activate = 0x80; /* FB_ACTIVATE_NOW | FB_ACTIVATE_FORCE */
    if (ioctl(fb->fd, 0x4601, (unsigned long)v) < 0 || ioctl(fb->fd, 0x4611, 0) < 0) {
        (void)close(fb->fd); fb->fd = -1; return CORE_IO_ERROR;
    }
    fb->length = fb->fixed.smem_len;
    fb->mapping = mmap(0, fb->length, PROT_READ | PROT_WRITE, MAP_SHARED, fb->fd, 0);
    if (fb->mapping == MAP_FAILED) {
        (void)close(fb->fd); fb->fd = -1; return CORE_IO_ERROR;
    }
    /* Keep the fbcon cursor from overwriting application pixels. */
    i32 tty = open("/dev/tty0", O_RDWR | O_CLOEXEC, 0);
    if (tty >= 0) { (void)ioctl(tty, 0x4b3a, 1); (void)close(tty); } /* KD_GRAPHICS */
    utm_fb_log("PUNos scanout: framebuffer mapped\n");
    return CORE_OK;
}
static void utm_fb_close(void)
{
    struct UtmScanout *fb = &utm_scanout;
    if (fb->fd >= 0) {
        (void)munmap(fb->mapping, fb->length); (void)close(fb->fd); fb->fd = -1;
    }
}
static ErrorCode utm_fb_present(const u8 *pixels, u32 width, u32 height)
{
    struct UtmScanout *fb = &utm_scanout;
    if (fb->fd < 0 || !width || !height) return CORE_INVALID_STATE;
    const u32 *source = (const u32 *)pixels;
    for (u32 y = 0; y < fb->variable.yres; ++y) {
        u32 sy = (u32)((u64)y * height / fb->variable.yres);
        volatile u32 *row = (volatile u32 *)((u8 *)fb->mapping +
            (y + fb->variable.yoffset) * fb->fixed.line_length) + fb->variable.xoffset;
        if (width == fb->variable.xres) {
            for (u32 x = 0; x < width; ++x) row[x] = source[(usize)sy * width + x];
        } else {
            for (u32 x = 0; x < fb->variable.xres; ++x)
                row[x] = source[(usize)sy * width + (u32)((u64)x * width / fb->variable.xres)];
        }
    }
    return CORE_OK;
}
#endif
