"""Development-only software-display export; applied to the VM's PUNos copy."""
from pathlib import Path
import sys

root = Path(sys.argv[1])
path = root / 'System/SystemLibs/libgraphics/src/graphics.c'
if not path.exists():
    candidates = list((root / 'System/SystemLibs/libgraphics/src').glob('*.c'))
    path = next(p for p in candidates if 'graphics_output_present(' in p.read_text())
text = path.read_text()
marker = '    tail = (device->event_head + device->event_count) %'
if 'tactical-frame.raw' not in text:
    assert text.count(marker) == 1
    export = '''    /* Tactical lab: export the real software framebuffer for a browser viewer. */
    {
        i32 fd = open("/run/punos/tactical-frame.raw.part", O_WRONLY | O_CREAT | O_TRUNC, 0600);
        if (fd >= 0) {
            usize at = 0;
            while (at < device->framebuffer.size) {
                ssize_t written = write(fd, device->framebuffer.data + at, device->framebuffer.size - at);
                if (written <= 0) break;
                at += (usize)written;
            }
            (void)close(fd);
            if (at == device->framebuffer.size)
                (void)rename("/run/punos/tactical-frame.raw.part", "/run/punos/tactical-frame.raw");
        }
    }
'''
    path.write_text(text.replace(marker, export + marker))
path = root / 'System/SpecialLibs/displaylib/src/display.c'
if not path.exists():
    path = next(p for p in (root / 'System/SpecialLibs/displaylib/src').glob('*.c')
                if '1080, 1920' in p.read_text())
text = path.read_text()
assert '1080, 1920' in text or '720, 800' in text
path.write_text(text.replace('1080, 1920', '720, 800'))
