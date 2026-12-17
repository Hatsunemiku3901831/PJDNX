"""The compiled host owns localized strings. No generated game files are needed."""

import unittest

from pjdios.common import NX, ROOT


class LocalizeTest(unittest.TestCase):
    def test_host_and_ensemble_text(self):
        source = NX / "dm/ios/Sources"
        menu = (source / "GameMenu.swift").read_text()
        self.assertIn('section == "Controls"', menu)
        self.assertIn('#if PJD_ENSEMBLE', menu)
        self.assertIn('编辑按键布局', menu)
        self.assertIn('交换 A/B 和 X/Y', menu)
        self.assertIn('交换 ○/× 和 △/□', menu)
        self.assertIn('截图', (source / 'front_ios.m').read_text())
        self.assertIn('内置游戏数据无效', (source / 'main.m').read_text())
        boot = (ROOT / 'native/apple/PJDA1.m').read_text()
        self.assertIn('{joined} / {min}', boot)
        self.assertIn('游戏设置', boot)
