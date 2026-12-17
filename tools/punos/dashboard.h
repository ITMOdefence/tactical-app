/* Application-specific style, compiled into the native tactical profile. */
static bool dashboard_window(const IoWindow *w)
{
    return platform_text_equals(&w->title, "Общая карта");
}

bool dashboard_gnss(const IoWindow *w)
{
    const char prefix[] = "Датчик GNSS";
    if (!dashboard_window(w) || w->text.length < sizeof(prefix) - 1) return false;
    for (usize i = 0; i < sizeof(prefix) - 1; ++i)
        if (w->text.data[i] != prefix[i]) return false;
    return true;
}

static GuiRect dashboard_cell(u32 left, u32 width, u32 columns, u32 index, u32 y)
{
    u32 step = width / columns;
    return (GuiRect){(i32)(left + step * index), (i32)y, step > 6 ? step - 6 : 0, 32};
}

static bool dashboard_layout(IoWindow *w, usize count)
{
    if (!dashboard_window(w)) return io_ui_layout(w, count);
    u32 width = w->configure.width;
    u32 split = width * 36 / 100;
    u32 right = width - split;
    if (count > 16 || split < 32 || right < 32) return false;
    u32 panel = split - 12;
    for (usize n = 0; n < w->widgetCount; ++n) {
        IoWidget *widget = &w->widgets[n];
        switch (widget->id) {
        case 2: widget->rect = dashboard_cell(8, panel, 1, 0, 222); break;
        case 15: widget->rect = dashboard_cell(8, panel, 2, 0, 284); break;
        case 3: widget->rect = dashboard_cell(8, panel, 2, 1, 284); break;
        case 16: widget->rect = dashboard_cell(8, panel, 2, 0, 346); break;
        case 4: widget->rect = dashboard_cell(8, panel, 2, 1, 346); break;
        case 7: widget->rect = dashboard_cell(8, panel, 2, 0, 390); break;
        case 8: widget->rect = dashboard_cell(8, panel, 2, 1, 390); break;
        case 1: widget->rect = dashboard_cell(8, panel, 2, 0, 452); break;
        case 11: widget->rect = dashboard_cell(8, panel, 2, 1, 452); break;
        case 30: case 31: case 32: case 33:
            widget->rect = dashboard_cell(split, right, 4, widget->id - 30, 34);
            break;
        case 14: widget->rect = dashboard_cell(split, right, 3, 0, 78); break;
        case 13: widget->rect = dashboard_cell(split, right, 3, 1, 78); break;
        case 34: widget->rect = dashboard_cell(split, right, 3, 2, 78); break;
        }
    }
    return true;
}

static void dashboard_label(UiMappedBuffer *m, GuiRect rect, char *label)
{
    usize length = 0;
    while (label[length]) ++length;
    String line = {label, length};
    text(m, &line, rect, false);
}

static String dashboard_degrees(char *buf, i32 value)
{
    usize n = 0;
    if (value < 0) { buf[n++] = '-'; value = -value; }
    n = io_append_u64(buf, n, value / 1000000);
    buf[n++] = '.';
    for (i32 scale = 100000; scale; scale /= 10) buf[n++] = '0' + value / scale % 10;
    return (String){buf, n};
}

static bool dashboard_error(const String *message, const char *prefix)
{
    for (usize i = 0; i < message->length; ++i) {
        if (i && message->data[i-1] != '\n') continue;
        usize n = 0;
        while (prefix[n] && i+n < message->length && prefix[n] == message->data[i+n]) ++n;
        if (!prefix[n]) return true;
    }
    return false;
}

static void dashboard_render(IoWindow *w, UiMappedBuffer *m)
{
    if (!dashboard_window(w)) { io_ui_render(w, m); return; }
    u32 split = m->width * 36 / 100;
    if (split < 32 || m->width - split < 32) return;
    io_ui_box(m, (GuiRect){0,0,m->width,m->height}, 0xf3f6fb);
    text(m, &w->text, (GuiRect){8,8,split - 18,208}, false);
    if (m->height > 128)
        io_map_render(&w->map, m, (GuiRect){(i32)split,120,m->width - split - 6,m->height - 128});
    dashboard_label(m, dashboard_cell(8, split - 12, 1, 0, 262), "Название группы");
    dashboard_label(m, dashboard_cell(8, split - 12, 1, 0, 324), "Код приглашения");
    dashboard_label(m, dashboard_cell(8, split - 12, 1, 0, 430), "Команда группы");
    u32 right = m->width - split;
    dashboard_label(m, dashboard_cell(split, right, 4, 0, 10), "Моя позиция");
    dashboard_label(m, dashboard_cell(split, right, 4, 1, 10), "Широта");
    dashboard_label(m, dashboard_cell(split, right, 4, 2, 10), "Долгота");
    bool gnss = dashboard_gnss(w);
    dashboard_label(m, dashboard_cell(split, right, 4, 3, 10), gnss ? "Датчик GNSS" : "Вручную");
    for (usize i = 0; i < w->widgetCount; ++i) {
        IoWidget *widget = &w->widgets[i];
        GuiRect r = widget->rect;
        if (r.width < 18) continue;
        bool locked = gnss && widget->id >= 31 && widget->id <= 33;
        bool invalid = (widget->id == 31 && dashboard_error(&w->text, "Широта от ")) ||
                       (widget->id == 32 && dashboard_error(&w->text, "Долгота от "));
        u32 border = !locked && w->focus == (i32)i ? 0x215ee8 : 0xb9cbdc;
        io_ui_box(m, r, invalid ? 0xe02836 : border);
        r.x += 2; r.y += 2; r.width -= 4; r.height -= 4;
        io_ui_box(m, r, locked ? 0xe9eef3 : widget->input ? 0xffffff : 0xdceafb);
        r.x += 6; r.y += 7; r.width -= 12; r.height = 16;
        if (locked && widget->input) {
            if (w->map.positioned) {
                char buf[24];
                String value = dashboard_degrees(buf, widget->id == 31 ? w->map.latitude : w->map.longitude);
                text(m, &value, r, true);
            }
        } else text(m, &widget->text, r, widget->input);
    }
}
