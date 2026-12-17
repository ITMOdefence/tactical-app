"""Protocol-boundary checks for the UTM viewer adapter."""
import socket
import struct
import threading
import tarfile
from prepare import source_filter
import unittest
from lab import Lab, frame, receive


class WireTests(unittest.TestCase):
    def test_native_runtime_headers_survive_packaging(self):
        header = tarfile.TarInfo('PUNos/System/NativeRuntime/include/runtime/thread-state.h')
        self.assertIs(source_filter(header), header)
        self.assertIsNone(source_filter(tarfile.TarInfo('GVM/build/gon-on-vm')))

    def test_fragmented_ipc_header_and_body(self):
        a, b = socket.socketpair()
        message = frame(15, b'configure')
        def writer():
            with a:
                for byte in message:
                    a.sendall(bytes([byte]))
        worker = threading.Thread(target=writer)
        worker.start()
        with b:
            self.assertEqual(receive(b), (15, b'configure'))
        worker.join()

    def test_refuse_oversized_ipc_before_reading_body(self):
        a, b = socket.socketpair()
        with a, b:
            a.sendall(struct.pack('<II', 1048577, 1))
            with self.assertRaises(ValueError):
                receive(b)

    def test_click_encodes_real_gui_fixed_point_coordinates(self):
        lab = Lab()
        a, b = socket.socketpair()
        with a, b:
            lab.window_client, lab.window = a, 17
            lab.click(120, 204)
            down_type, down = receive(b)
            up_type, up = receive(b)
            self.assertEqual((down_type, up_type), (19, 19))
            self.assertEqual(len(down), 45)
            self.assertEqual(struct.unpack_from('<Q', down)[0], 17)
            self.assertEqual((down[28], up[28]), (2, 3))
            self.assertEqual(struct.unpack_from('<ii', down, 37), (120 * 256, 204 * 256))

    def test_shifted_punctuation_and_backspace(self):
        lab = Lab()
        messages = []
        lab.emit = lambda kind, tail: messages.append((kind, struct.unpack('<IBI', tail)))
        lab.key(':')
        lab.key('Backspace')
        self.assertEqual(messages, [(20, (39, 1, 1)), (20, (39, 2, 1)),
                                    (20, (14, 1, 0)), (20, (14, 2, 0))])

    def test_input_rejects_unsupported_characters_and_click_outside_window(self):
        lab = Lab()
        with self.assertRaises(ValueError):
            lab.enter_text('é')
        with self.assertRaises(ValueError):
            lab.click(720, 1)

    def test_russian_input_switches_layout_and_restores_it(self):
        lab = Lab()
        messages = []
        lab.emit = lambda kind, tail: messages.append((kind, struct.unpack('<IBI', tail)))
        lab.key('Ё')
        self.assertEqual(messages, [(20, (57, 1, 2)), (20, (57, 2, 2)),
                                    (20, (41, 1, 1)), (20, (41, 2, 1)),
                                    (20, (57, 1, 2)), (20, (57, 2, 2))])

    def test_paste_keeps_current_focus(self):
        lab = Lab()
        keys = []
        lab.key = keys.append
        lab.enter_text('59.938630')
        self.assertEqual(''.join(keys[-9:]), '59.938630')


if __name__ == '__main__':
    unittest.main()
