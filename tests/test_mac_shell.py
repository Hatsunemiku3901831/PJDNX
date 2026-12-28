from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

from pjdios.common import ROOT


class MacShellTests(unittest.TestCase):
    def test_menu(self):
        program = Path(self.enterContext(TemporaryDirectory())) / "shell"
        mac = ROOT / "native/apple/devmods/mac"
        subprocess.run(["clang", "-fobjc-arc", "-framework", "Cocoa", "-I", mac,
                        ROOT / "tests/mac/shell.m", mac / "PJDShell.m", "-o", program], check=True)
        menu = subprocess.check_output([program], text=True)
        print(menu, end="")
        self.assertEqual([line.split("\t") for line in menu.splitlines()], [
            ["应用", "关于", "检查更新…", "MOD 管理", "隐藏", "隐藏其他", "全部显示", "退出⌘Q"],
            ["显示", "进入全屏幕⌃⌘F", "窗口置顶", "截图⇧⌘S", "打开截图文件夹"],
            ["控制", "重新分配手柄⇧⌘P", "切走时暂停", "静音⇧⌘M"],
            ["窗口", "缩放", "前置全部窗口"],
            ["帮助", "说明书"],
        ])
