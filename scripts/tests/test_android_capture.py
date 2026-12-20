import sys
from pathlib import Path
import unittest
from unittest.mock import patch

with patch.object(sys, 'path', [str(Path(__file__).resolve().parents[1]), *sys.path]):
    import verify_android_capture as capture


def node(text, *, enabled=True, selected=False, package=capture.PACKAGE):
    return (f'<node package="{package}" content-desc="{text}" bounds="[10,20][30,60]" clickable="true" '
            f'enabled="{str(enabled).lower()}" selected="{str(selected).lower()}"/>')


def panel(expanded=False):
    data = [node('Android VPN'), node('Network stack&#10;SolidTCP'), node('Strict'),
            node('Native', selected=True), node('Hijack'), node('Auto', enabled=False),
            node('Disabled', enabled=False), node('Auto', package='other.app')]
    if expanded:
        data.append(node(capture.LABELS['description'][1]))
    return capture.controls('<hierarchy>' + ''.join(data) + '</hierarchy>extra')


class AndroidCaptureTest(unittest.TestCase):
    def test_stack_button_cannot_be_merged_into_the_card(self):
        stack = 'Network stack&#10;SolidTCP'
        for entry in (node('Android VPN&#10;' + stack + '&#10;Strict'),
                      node(stack).replace('clickable="true"', 'clickable="false"')):
            with self.assertRaisesRegex(RuntimeError, 'separate clickable row'):
                capture.controls('<hierarchy>' + entry + '</hierarchy>')

    def test_expansion_and_disabled_controls(self):
        for expanded in (False, True):
            view = panel(expanded)
            self.assertEqual(view['stack'][2:], (20, 40))
            capture.check_panel(view, expanded)
            with self.assertRaisesRegex(RuntimeError, 'expansion'):
                capture.check_panel(view, not expanded)

    def test_missing_or_incorrect_mode_state_fails(self):
        for mode in capture.MODES:
            view = panel()
            del view[mode]
            with self.assertRaisesRegex(RuntimeError, mode):
                capture.check_panel(view, False)
            for index in (0, 1):
                view = panel()
                state = list(view[mode])
                state[index] = 'false' if state[index] == 'true' else 'true'
                view[mode] = tuple(state)
                with self.assertRaisesRegex(RuntimeError, mode):
                    capture.check_panel(view, False)

    def test_incomplete_or_unrelated_windows_expose_no_controls(self):
        self.assertFalse(capture.controls('<hierarchy>' + node('Native')))
        xml = node('Native', package='other') + node('secret') + node('Home').replace('[30,60]', '[10,60]')
        self.assertFalse(capture.controls('<hierarchy>' + xml + '</hierarchy>'))
