"""Readable 2x bitmap text for the native UTM display; no change to ALBC/API."""
from pathlib import Path
import sys
p=Path(sys.argv[1])/'src/core/platform_ui_render.c';s=p.read_text()
if 'TACTICAL_NATIVE_FONT' not in s:
    s=s.replace('static void text(', '// TACTICAL_NATIVE_FONT: native-screen 2x bitmap glyphs.\nstatic void text(',1)
    s=s.replace('r.width < 6 || r.height < 8','r.width < 12 || r.height < 16').replace('r.width / 6','r.width / 12')
    s=s.replace('+ 6 > r.width','+ 12 > r.width').replace('y += 10','y += 20').replace('+ 7 > r.height','+ 14 > r.height')
    s=s.replace('io_ui_pixel(m, x + (i32)col, y + (i32)row, 0x172033);',
                'io_ui_box(m, (GuiRect){x + (i32)col * 2, y + (i32)row * 2, 2, 2}, 0x172033);')
    s=s.replace('x += 6;', 'x += 12;').replace('safe_insets.top + 64','safe_insets.top + 128')
    s=s.replace('width, 46}', 'width, 110}').replace('r.height = 8;', 'r.height = 16;')
    p.write_text(s)
