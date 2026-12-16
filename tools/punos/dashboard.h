/* Application-specific style, compiled into the native tactical profile. */
static bool dashboard_window(const IoWindow *w)
{
    return platform_text_equals(&w->title, "Tactical client");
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
    if (count > 33 || split < 32 || right < 32) return false;
    /* The first seven widgets occupy full rows. Group controls follow in pairs. */
    for (usize n = 0; n < w->widgetCount; ++n) {
        IoWidget *widget = &w->widgets[n];
        i32 id = widget->id;
        if (id >= 0 && id < 20) {
            static const u8 cells[] = {0,0,0,0,0,10,6,0,1,4,5,0,9,7,8,0,0,0,2,3};
            if (n < 7 || id == 17)
                widget->rect = dashboard_cell(8, split - 12, 1, 0, 222 + 38 * (id == 17 ? 7 : n));
            else {
                u32 cell = cells[id];
                widget->rect = dashboard_cell(8, split - 12, 2, cell % 2, 526 + 38 * (cell / 2));
            }
        } else if (id >= 30 && id <= 33) {
            widget->rect = dashboard_cell(split, right, 4, id - 30, 34);
            if (right >= 640) {
                if (id == 30) widget->rect.width += 20;
                if (id == 31) { widget->rect.x += 20; widget->rect.width -= 20; }
            }
        } else if (id >= 20 && id <= 23) {
            widget->rect = dashboard_cell(split, right, 4, id - 20, 98);
        } else if (id <= 26) {
            widget->rect = dashboard_cell(split, right, 3, id - 24, 136);
        } else if (id <= 29) {
            widget->rect = dashboard_cell(split, right, 3, id - 27, 174);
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
    if (m->height > 220)
        io_map_render(&w->map, m, (GuiRect){(i32)split,212,m->width - split - 6,m->height - 220});
    char *labels[] = {"Широта цели", "Долгота цели", "Азимут, cdeg", "Дальность, мм"};
    dashboard_label(m, dashboard_cell(split, m->width - split, 4, 0, 10), "Моя позиция");
    GuiRect lat_label = dashboard_cell(split, m->width - split, 4, 1, 10);
    if (m->width - split >= 640) { lat_label.x += 20; lat_label.width -= 20; }
    dashboard_label(m, lat_label, "Широта ±90");
    dashboard_label(m, dashboard_cell(split, m->width - split, 4, 2, 10), "Долгота ±180");
    bool gnss = dashboard_gnss(w);
    dashboard_label(m, dashboard_cell(split, m->width - split, 4, 3, 10), gnss ? "Датчик GNSS" : "Вручную");
    for (u32 i = 0; i < 4; ++i)
        dashboard_label(m, dashboard_cell(split, m->width - split, 4, i, 76), labels[i]);
    for (usize i = 0; i < w->widgetCount; ++i) {
        IoWidget *widget = &w->widgets[i];
        GuiRect r = widget->rect;
        if (r.width < 18) continue;
        bool locked = gnss && widget->id >= 31 && widget->id <= 33;
        bool invalid = (widget->id == 31 && dashboard_error(&w->text, "Широта от ")) ||
                       (widget->id == 32 && dashboard_error(&w->text, "Долгота от ")) ||
                       (widget->id == 20 && dashboard_error(&w->text, "Широта цели от ")) ||
                       (widget->id == 21 && dashboard_error(&w->text, "Долгота цели от "));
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
