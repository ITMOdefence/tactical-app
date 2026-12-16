"""Install the tactical style in a disposable GVM source tree before building."""
from pathlib import Path
import shutil
import sys

core = Path(sys.argv[1]) / 'src/core'
shutil.copyfile(Path(__file__).with_name('dashboard.h'), core / 'dashboard.h')
render = core / 'platform_ui_render.c'
source = render.read_text()
if '#include "dashboard.h"' not in source:
    render.write_text(source + '\n#include "dashboard.h"\n'
                      'const IoUiStyle io_ui_style = { dashboard_layout, dashboard_render, NULL };\n')
(core / 'platform_ui_style.c').write_text('/* Style provided by the tactical renderer. */\n')
ui = core / 'platform_ui.c'
source = ui.read_text()
anchor = '    widget = &w->widgets[w->focus]; length = widget->text.length;'
if 'dashboard_gnss(w)' not in source:
    assert source.count(anchor) == 1
    declaration = 'extern bool dashboard_gnss(const IoWindow *);'
    guard = '    if ((widget->id == 31 || widget->id == 32) && dashboard_gnss(w)) return;'
    ui.write_text(source.replace('static void key_input(', declaration + '\n\nstatic void key_input(')
                  .replace(anchor, anchor + '\n' + guard))
