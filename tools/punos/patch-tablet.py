"""Support the fixed UTM QEMU USB tablet in native windowserv input routing."""
from pathlib import Path
import sys
p=Path(sys.argv[1])/'System/SystemServices/windowserv/src/windowserv.c'
s=p.read_text()
if 'utm_tablet_id' not in s:
    s=s.replace('    u32 viewport_width;', '    u64 utm_tablet_id; /* QEMU 0627:0001 absolute pointer, axes 0..32767. */\n    u32 viewport_width;',1)
    needle='''    for (index = 0; index < frame->event_count; ++index) {'''
    assert s.count(needle)==1
    s=s.replace(needle, '''    bool tablet = service->utm_tablet_id != 0 && frame->device_id == service->utm_tablet_id;
    if (tablet) {
        bool moved = false;
        for (index = 0; index < frame->event_count; ++index) {
            const GuiIoInputEvent *event = &frame->events[index];
            if (event->kind != GUI_IO_INPUT_ABSOLUTE_AXIS ||
                (event->code != LINUX_ABS_X && event->code != LINUX_ABS_Y)) continue;
            u32 value = event->value < 0 ? 0 : (u32)event->value;
            if (value > 32767) value = 32767;
            u32 coordinate = (u32)((u64)value * viewport_physical_limit(service, event->code == LINUX_ABS_X) / 32767);
            if (event->code == LINUX_ABS_X) service->io_pointer_x = (i32)coordinate;
            else service->io_pointer_y = (i32)coordinate;
            moved = true;
        }
        if (moved) (void)route_io_pointer_move(service, 0, 0);
    }
''' + needle,1)
    s=s.replace('''        } else if (event->kind == GUI_IO_INPUT_ABSOLUTE_AXIS) {
            if (event->code''','''        } else if (event->kind == GUI_IO_INPUT_ABSOLUTE_AXIS) {
            if (tablet) continue;
            if (event->code''',1)
    needle='''        if (message->type == GUI_IO_DEVICE_REMOVED) {
            if (service->io_touch_down'''
    assert needle in s
    s=s.replace(needle,'''        if (message->type == GUI_IO_DEVICE_ADDED && event.vendor == 0x0627 && event.product == 1 &&
            (event.classes & (GUI_INPUT_DEVICE_POINTER | GUI_INPUT_DEVICE_TOUCH)) ==
                (GUI_INPUT_DEVICE_POINTER | GUI_INPUT_DEVICE_TOUCH)) service->utm_tablet_id = event.device_id;
        if (message->type == GUI_IO_DEVICE_REMOVED) {
            if (service->utm_tablet_id == event.device_id) service->utm_tablet_id = 0;
            if (service->io_touch_down''',1)
    # A disconnected IOserv invalidates its device IDs.
    needle='''static void io_suspend(WindowServiceHandle service)
{'''
    assert needle in s
    s=s.replace(needle,needle+'\n    service->utm_tablet_id = 0;',1)
    p.write_text(s)
