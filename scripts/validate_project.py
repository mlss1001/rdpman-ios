#!/usr/bin/env python3
"""在 Windows/Linux 上对工程做静态校验（不能替代 Xcode 编译）：
1. 解析 project.pbxproj（NeXTSTEP plist 语法），检查引用完整性；
2. 检查 pbxproj 里列出的每个文件在磁盘上存在；
3. 用 plistlib 解析 Info.plist / entitlements / Contents.json / xcscheme XML；
4. 检查 Swift 源码花括号/圆括号/方括号是否配平（忽略字符串与注释）。

用法: python3 scripts/validate_project.py
"""
import json
import os
import plistlib
import re
import sys
import xml.etree.ElementTree as ET

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
PROJ = os.path.join(ROOT, "RdpMan.xcodeproj", "project.pbxproj")
errors = []
warnings = []


# ---------------- NeXTSTEP plist 解析 ----------------
class Parser:
    def __init__(self, text):
        self.s = text
        self.i = 0
        self.n = len(text)

    def ws(self):
        while self.i < self.n:
            c = self.s[self.i]
            if c in " \t\r\n":
                self.i += 1
            elif self.s.startswith("//", self.i):
                j = self.s.find("\n", self.i)
                self.i = self.n if j < 0 else j + 1
            elif self.s.startswith("/*", self.i):
                j = self.s.find("*/", self.i + 2)
                if j < 0:
                    raise ValueError("unterminated comment")
                self.i = j + 2
            else:
                break

    def value(self):
        self.ws()
        if self.i >= self.n:
            raise ValueError("unexpected end")
        c = self.s[self.i]
        if c == "{":
            return self.dictionary()
        if c == "(":
            return self.array()
        if c == '"':
            return self.quoted()
        return self.bare()

    def dictionary(self):
        self.i += 1
        out = {}
        while True:
            self.ws()
            if self.i >= self.n:
                raise ValueError("unterminated dict")
            if self.s[self.i] == "}":
                self.i += 1
                return out
            key = self.value()
            self.ws()
            if self.i >= self.n or self.s[self.i] != "=":
                raise ValueError("expected = at %d" % self.i)
            self.i += 1
            val = self.value()
            self.ws()
            if self.i >= self.n or self.s[self.i] != ";":
                raise ValueError("expected ; at %d" % self.i)
            self.i += 1
            out[key] = val

    def array(self):
        self.i += 1
        out = []
        while True:
            self.ws()
            if self.i >= self.n:
                raise ValueError("unterminated array")
            if self.s[self.i] == ")":
                self.i += 1
                return out
            out.append(self.value())
            self.ws()
            if self.i < self.n and self.s[self.i] == ",":
                self.i += 1

    def quoted(self):
        self.i += 1
        out = []
        while self.i < self.n:
            c = self.s[self.i]
            if c == "\\":
                self.i += 1
                if self.i >= self.n:
                    raise ValueError("bad escape")
                nxt = self.s[self.i]
                out.append({"n": "\n", "t": "\t", "r": "\r"}.get(nxt, nxt))
                self.i += 1
            elif c == '"':
                self.i += 1
                return "".join(out)
            else:
                out.append(c)
                self.i += 1
        raise ValueError("unterminated string")

    def bare(self):
        start = self.i
        while self.i < self.n and self.s[self.i] not in ' \t\r\n=;,(){}"':
            self.i += 1
        if self.i == start:
            raise ValueError("empty token at %d" % self.i)
        return self.s[start:self.i]


def check_pbxproj():
    with open(PROJ, encoding="utf-8") as f:
        text = f.read()
    try:
        root = Parser(text).value()
    except Exception as e:  # noqa
        errors.append(f"project.pbxproj 解析失败: {e}")
        return
    objs = root.get("objects", {})
    print(f"pbxproj objects: {len(objs)}")
    ids = set(objs.keys())
    id_pat = re.compile(r"^[0-9A-F]{24}$")
    for oid, obj in objs.items():
        if not id_pat.match(oid):
            errors.append(f"非法 object id: {oid}")
        if not isinstance(obj, dict) or "isa" not in obj:
            errors.append(f"对象缺少 isa: {oid}")
            continue
        isa = obj["isa"]
        refs = []
        for k in ("fileRef", "mainGroup", "productRefGroup", "buildConfigurationList", "productReference",
                  "rootObject", "containerPortal"):
            if k in obj and isinstance(obj[k], str) and id_pat.match(obj[k]):
                refs.append((k, obj[k]))
        for k in ("files", "children", "buildPhases", "targets", "buildConfigurations", "dependencies"):
            if k in obj and isinstance(obj[k], list):
                for v in obj[k]:
                    if isinstance(v, str) and id_pat.match(v):
                        refs.append((k, v))
        for k, ref in refs:
            if ref not in ids:
                errors.append(f"{isa} {oid} 的 {k} 指向不存在的对象 {ref}")
    # 根对象检查
    proj = objs.get(root.get("rootObject", ""))
    if not proj:
        errors.append("rootObject 无效")
        return
    if proj.get("isa") != "PBXProject":
        errors.append("rootObject 不是 PBXProject")
    targets = proj.get("targets", [])
    if len(targets) != 1:
        errors.append(f"期望 1 个 target，实际 {len(targets)}")
    # 检查磁盘文件
    disk_names = set()
    for base, dirs, files in os.walk(os.path.join(ROOT, "RdpMan")):
        disk_names.update(files)
        disk_names.update(dirs)
    for oid, obj in objs.items():
        if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference" and obj.get("sourceTree") == "<group>":
            name = obj.get("path", "")
            if name not in disk_names:
                errors.append(f"PBXFileReference 指向的文件不存在: {name}")
    # Sources 阶段必须包含所有 swift 文件
    swift_on_disk = set()
    for base, _, files in os.walk(os.path.join(ROOT, "RdpMan")):
        for fn in files:
            if fn.endswith(".swift"):
                swift_on_disk.add(fn)
    swift_in_proj = set()
    for oid, obj in objs.items():
        if isinstance(obj, dict) and obj.get("isa") == "PBXFileReference" and str(obj.get("path", "")).endswith(".swift"):
            swift_in_proj.add(obj["path"])
    missing = swift_on_disk - swift_in_proj
    if missing:
        errors.append(f"磁盘上有未加入工程的 Swift 文件: {sorted(missing)}")
    print(f"swift files on disk: {len(swift_on_disk)}, in project: {len(swift_in_proj)}")


def check_plists():
    for rel in ["RdpMan/Support/Info.plist", "RdpMan/Support/RdpMan.entitlements"]:
        try:
            with open(os.path.join(ROOT, rel), "rb") as f:
                plistlib.load(f)
            print(f"plist ok: {rel}")
        except Exception as e:  # noqa
            errors.append(f"{rel} 解析失败: {e}")
    for rel in ["RdpMan/Support/Assets.xcassets/Contents.json",
                "RdpMan/Support/Assets.xcassets/AppIcon.appiconset/Contents.json"]:
        try:
            with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
                json.load(f)
        except Exception as e:  # noqa
            errors.append(f"{rel} JSON 解析失败: {e}")
    icon = os.path.join(ROOT, "RdpMan/Support/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")
    if not os.path.exists(icon):
        errors.append("缺少 AppIcon-1024.png")
    else:
        with open(icon, "rb") as f:
            head = f.read(24)
        if head[:8] != b"\x89PNG\r\n\x1a\n":
            errors.append("AppIcon-1024.png 不是合法 PNG")
        else:
            w = int.from_bytes(head[16:20], "big")
            h = int.from_bytes(head[20:24], "big")
            print(f"icon: {w}x{h}")
            if (w, h) != (1024, 1024):
                errors.append(f"AppIcon 尺寸应为 1024x1024，实际 {w}x{h}")
    try:
        ET.parse(os.path.join(ROOT, "RdpMan.xcodeproj/xcshareddata/xcschemes/RdpMan.xcscheme"))
        print("xcscheme XML ok")
    except Exception as e:  # noqa
        errors.append(f"xcscheme XML 解析失败: {e}")


def strip_swift(text):
    out = []
    i = 0
    n = len(text)
    while i < n:
        if text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        if text[i] == '"':
            i += 1
            while i < n:
                if text[i] == "\\":
                    i += 2
                    continue
                if text[i] == '"':
                    i += 1
                    break
                # 字符串插值里的括号不参与配平检查，直接跳过内容
                i += 1
            out.append('""')
            continue
        out.append(text[i])
        i += 1
    return "".join(out)


def check_swift_balance():
    pairs = {")": "(", "]": "[", "}": "{"}
    count = 0
    for base, _, files in os.walk(os.path.join(ROOT, "RdpMan")):
        for fn in files:
            if not fn.endswith(".swift"):
                continue
            path = os.path.join(base, fn)
            with open(path, encoding="utf-8") as f:
                code = strip_swift(f.read())
            stack = []
            ok = True
            for ch in code:
                if ch in "([{":
                    stack.append(ch)
                elif ch in ")]}":
                    if not stack or stack[-1] != pairs[ch]:
                        errors.append(f"{fn}: 括号不配平（多余 {ch}）")
                        ok = False
                        break
                    stack.pop()
            if ok and stack:
                errors.append(f"{fn}: 括号未闭合 {''.join(stack)[:10]}")
            count += 1
    print(f"swift files brace-checked: {count}")


def main():
    check_pbxproj()
    check_plists()
    check_swift_balance()
    for w in warnings:
        print("WARN:", w)
    if errors:
        print("\nFAILED:")
        for e in errors:
            print(" -", e)
        sys.exit(1)
    print("\nALL STATIC CHECKS PASSED")


if __name__ == "__main__":
    main()
