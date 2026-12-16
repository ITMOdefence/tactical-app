"""Apply the native UTM scanout platform to a clean pinned PUNos source tree."""
from pathlib import Path
import shutil
import sys

root = Path(sys.argv[1])
profile = Path(__file__).resolve().parent
path = root / 'System/SystemLibs/libgraphics/src/graphics.c'
text = path.read_text()
if '#include "fbdev.h"' not in text:
    text = text.replace('#define GRAPHICS_MAX_DIMENSION', '#include "fbdev.h"\n\n#define GRAPHICS_MAX_DIMENSION', 1)
    text = text.replace('    *out_device = device;', '''    result = utm_fb_open();
    if (result != CORE_OK) {
        (void)close(event_fd); (void)memory_free(&framebuffer); (void)memory_free(&handle_block);
        return result;
    }
    *out_device = device;''', 1)
    needle = '    tail = (device->event_head + device->event_count) %'
    assert text.count(needle) == 1
    text = text.replace(needle, '''    result = utm_fb_present(device->framebuffer.data, device->mode.width_px, device->mode.height_px);
    if (result != CORE_OK) return result;
''' + needle)
    text = text.replace('    (void)memory_free(&handle->framebuffer);', '    utm_fb_close();\n    (void)memory_free(&handle->framebuffer);')
    path.write_text(text)
shutil.copyfile(profile / 'fbdev.h', path.with_name('fbdev.h'))
path = root / 'System/SpecialLibs/displaylib/src/display.c'
text = path.read_text().replace('1080, 1920', '1280, 800')
path.write_text(text)
# The native screen is larger than the original software test output.
# Compile the pixel loops with optimization so emulated x86_64 remains usable.
for relative in ['System/SystemLibs/libgraphics/Makefile', 'System/SystemServices/compositorserv/Makefile']:
    makefile = root / relative
    content = makefile.read_text()
    if '# TACTICAL_NATIVE_SCANOUT' not in content:
        content += '\n# TACTICAL_NATIVE_SCANOUT\nCFLAGS += -O2\n'
        if 'libgraphics' in relative:
            content += '$(BUILD_DIR)/graphics.o: src/fbdev.h\n'
        makefile.write_text(content)
        for generated in (makefile.parent / 'build').glob('*.o'):
            generated.unlink()
