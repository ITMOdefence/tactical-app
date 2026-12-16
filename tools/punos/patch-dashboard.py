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
if 'TACTICAL_GROUP_GRID' not in s:
    old='''    bool fits = left + right + 48 <= w->configure.width &&
        top + count * step + bottom <= w->configure.height;'''
    assert s.count(old)==1
    s=s.replace(old,'''    /* TACTICAL_GROUP_GRID: seven full-width access controls, then group and map actions. */
    usize rows = count;
    if (dashboard && count > 7) {
        rows = 8 + (count - 7 + 1) / 2;
        if (rows < 14) rows = 14;
    }
    bool fits = left + right + 48 <= w->configure.width &&
        top + rows * step + bottom <= w->configure.height;''',1)
    old='''    for (usize n = 0; n < w->widgetCount; ++n) {
        w->widgets[n].rect = (GuiRect){(i32)left, (i32)(top + n * step),
            left + right < w->configure.width ? (u32)(w->configure.width - left - right) : 0, row_height};
    }'''
    assert s.count(old)==1
    s=s.replace(old,'''    u32 width = left + right < w->configure.width ? (u32)(w->configure.width - left - right) : 0;
    usize map_cell = 6;
    for (usize n = 0; n < w->widgetCount; ++n) {
        IoWidget *widget = &w->widgets[n];
        usize row = n;
        u64 x = left;
        u32 cell_width = width;
        if (dashboard && n >= 7) {
            if (widget->id == 17) {
                row = 7; /* Group name or invitation ID. */
            } else {
                usize cell;
                switch (widget->id) {
                case 7: cell = 0; break; /* Members */
                case 8: cell = 1; break; /* Get invitation */
                case 18: cell = 2; break; /* Rename */
                case 19: cell = 3; break; /* Revoke */
                case 9: cell = 4; break; /* Leave */
                case 10: cell = 5; break; /* Close */
                default: cell = map_cell++; break;
                }
                row = 8 + cell / 2;
                cell_width = width > 8 ? (width - 8) / 2 : 0;
                x += (cell % 2) * (cell_width + 8);
            }
        }
        widget->rect = (GuiRect){(i32)x, (i32)(top + row * step), cell_width, row_height};
    }''',1)
if 'TACTICAL_POINT_FORM' not in s:
    old='''    usize rows = count;
    if (dashboard && count > 7) {
        rows = 8 + (count - 7 + 1) / 2;
        if (rows < 14) rows = 14;
    }'''
    assert s.count(old)==1
    s=s.replace(old,'''    usize rows = count;
    if (dashboard && count > 7) {
        /* Access and group controls form a 14-row pane. Point controls sit above the chart. */
        rows = 14;
        if (count > 26) return false;
    }''',1)
    old='''    usize map_cell = 6;
    for (usize n = 0; n < w->widgetCount; ++n) {
        IoWidget *widget = &w->widgets[n];'''
    assert s.count(old)==1
    s=s.replace(old,'''    /* TACTICAL_POINT_FORM: match the labels in tactical-grid.ppm. */
    static const GuiRect point_form[] = {
        {680, 56, 160, 34}, {1060, 56, 172, 34},
        {680, 94, 160, 34}, {1060, 94, 172, 34},
        {496, 132, 180, 34}, {688, 132, 164, 34}, {864, 132, 192, 34}
    };
    usize map_cell = 6;
    for (usize n = 0; n < w->widgetCount; ++n) {
        IoWidget *widget = &w->widgets[n];
        if (dashboard && widget->id >= 20 && widget->id <= 26) {
            widget->rect = point_form[widget->id - 20];
            continue;
        }''',1)
if 'TACTICAL_PHOTO_SAMPLE' not in s:
    old='''        {496, 132, 180, 34}, {688, 132, 164, 34}, {864, 132, 192, 34}
    };'''
    assert s.count(old)==1
    s=s.replace(old,'''        {496, 132, 180, 34}, {688, 132, 164, 34}, {864, 132, 192, 34},
        /* TACTICAL_PHOTO_SAMPLE: scenario, process and next result. */
        {852, 21, 190, 34}, {1052, 21, 192, 34}, {1068, 132, 164, 34}
    };''',1)
    s=s.replace('if (count > 26) return false;', 'if (count > 29) return false;',1)
    s=s.replace('widget->id >= 20 && widget->id <= 26', 'widget->id >= 20 && widget->id <= 29',1)
if s != original:
    p.write_text(s)
