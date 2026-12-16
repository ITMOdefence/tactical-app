"""Client-specific native GVM layout, preserving the existing Gon-On/ALBC ABI."""
from pathlib import Path
import sys
p=Path(sys.argv[1])/'src/core/platform_ui_render.c'
s=p.read_text()
original=s
if 'TACTICAL_DASHBOARD' not in s:
    assert 'TACTICAL_NATIVE_FONT' in s, 'Apply patch-font.py first'
    needle='bool io_ui_layout(IoWindow *w, usize count)'
    assert s.count(needle)==1
    s=s.replace(needle,'''/* TACTICAL_DASHBOARD: only the client at its fixed native 1280x800 mode. */
static bool tactical_dashboard(const IoWindow *w)
{
    const char *title = "Tactical client";
    if (w->title.length != 15 || w->configure.width != 1280 || w->configure.height != 800) return false;
    for (usize n = 0; n < 15; ++n) if (w->title.data[n] != title[n]) return false;
    return true;
}

'''+needle,1)
    s=s.replace('''    u64 left = (u64)w->configure.safe_insets.left + 8;
    u64 right = (u64)w->configure.safe_insets.right + 8;
    u64 top = (u64)w->configure.safe_insets.top + 128;''','''    bool dashboard = tactical_dashboard(w);
    u64 left = (u64)w->configure.safe_insets.left + 8;
    u64 right = (u64)w->configure.safe_insets.right + (dashboard ? 820 : 8);
    u64 top = (u64)w->configure.safe_insets.top + (dashboard ? 224 : 128);
    u64 step = dashboard ? 38 : 56;
    u32 row_height = dashboard ? 34 : 48;''',1)
    s=s.replace('top + count * 56 + bottom','top + count * step + bottom',1)
    s=s.replace('top + n * 56','top + n * step',1)
    s=s.replace('w->configure.width - left - right) : 0, 48}', 'w->configure.width - left - right) : 0, row_height}',1)
    s=s.replace('''        text(m, &w->text, (GuiRect){left, top, width, 110}, false);''','''        bool dashboard = tactical_dashboard(w);
        if (dashboard && width > 444) width = 444;
        text(m, &w->text, (GuiRect){left, top, width, dashboard ? 200 : 110}, false);''',1)
    assert 'count * step' in s and 'dashboard ? 200' in s and 'row_height}' in s
else:
    s=s.replace('u64 step = dashboard ? 44 : 56;', 'u64 step = dashboard ? 38 : 56;')
    s=s.replace('u32 row_height = dashboard ? 40 : 48;', 'u32 row_height = dashboard ? 34 : 48;')
if s != original:
    p.write_text(s)
