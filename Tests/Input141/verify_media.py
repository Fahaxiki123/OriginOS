"""Cross-check the actual standalone ISO, FAT32 and retained desktop package list.
Run with python -B -X utf8 Tests/Input141/verify_media.py. No guest is started.
"""
import hashlib
import json
import os
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[2]
out = root / "output"
target = out / "ISO/1.4.1-日常自用版"
old = out / "ISO/1.4.0-日常自用版"
usb = out / "介质工坊/1.4.1-日常自用版"
vm = out / "虚拟机-1.4.1/高级选项"
tool = Path(os.environ.get("FAHA_SEVENZIP", r"E:\7-Zip\7z.exe"))
prefix = "sources\\$OEM$\\$1\\"
personal = prefix + "Program Files\\FahaOS\\Personal\\"
desktop = prefix + "Users\\Public\\Desktop\\常用软件安装包\\"


def check(ok, label):
    if not ok:
        raise ValueError(label)


def read(p):
    return json.loads(p.read_text(encoding="utf-8-sig"))


def digest(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest().upper()


def index(rows):
    mapping = {i["Path"]: (i["Length"], i["SHA256"]) for i in rows}
    check(len({p.casefold() for p in mapping}) == len(rows), "duplicate release member")
    return mapping


def actual(iso):
    result = {}
    lines = subprocess.check_output(
        [tool, "l", "-tUdf", "-ba", "-slt", "-sccUTF-8", "--", iso],
        creationflags=subprocess.CREATE_NO_WINDOW).decode("utf8")
    for line in lines.splitlines():
        if line.startswith("Path = "):
            name = line[7:]
        elif line.startswith("Folder = "):
            regular = line[9:] == "-"
        elif line.startswith("Size = ") and regular:
            check(name not in result, "duplicate archive member")
            result[name] = int(line[7:])
    return result


def main():
    check(digest(tool) == "DC0493429FE28136FCB177A0E77C9875CBB3B0BFF5F2F8EEBA4DF302E98CEF76", "tool changed")
    check(digest(old/"tree.json") == "2D1F4A13AAF1ADE60BA4AD676A32AD3482C858A1ED27A5E0C7C5FAEFEC391560", "baseline index")
    check(digest(old/"build.json") == "C661AA9173A136F96BF7370E5E29C23F6E94894F327A53409BA875F516A8E700", "baseline build")
    before = index(read(old / "tree.json"))
    meta = read(target / "build.json")
    check(meta["Output"]=="FahaOS-1.4.1-Pro-Personal-Standalone.iso", "wrong image filename")
    cd = target / meta["Output"]
    check(meta["ControlCenterIncluded"] is False and meta["CenterSHA256"] is None, "app unexpectedly referenced")
    check(digest(target/"tree.json") == meta["TreeSHA256"], "tree metadata")
    new = index(read(target/"tree.json"))
    check(len(new) == 1099 and actual(cd) == {k: n for k, (n, _) in new.items()}, "ISO contents")
    check({k for k in new if k.startswith(prefix)} ==
          {k for k in new if k.startswith((personal, desktop))}, "extra OEM material")
    added = new.keys() - before.keys()
    check(added == {personal+"Input.ps1"} and not (before.keys()-new.keys()), "unexpected addition/removal")
    changed = {k for k in before if new[k]!=before[k]}
    payload=root/"Personal/Daily141/Payload"
    allowed={personal+name for name in ("Apply-Desktop.cmd","Desktop.ps1","Faha.json","Personal.id","Readme.md","Setup.ps1",
        r"WidgetFix\Policy.ps1",r"WidgetFix\PolicyCore.ps1",r"WidgetFix\Probe.ps1",r"WidgetFix\README.md")}
    patches={personal+str(p.relative_to(payload)):digest(p) for p in payload.rglob("*") if p.is_file()}
    check(changed == allowed, "wrong patch scope")
    check(set(patches)==allowed|added and all(new[k][1]==v for k,v in patches.items()), "unexpected patch")
    check((payload/"Personal.id").read_text(encoding="utf-8-sig")=="FahaOS.Personal.1.4.1", "personal identity")
    profile = {r["id"]: r["value"] for r in read(payload/"Faha.json")["items"]}
    shell = (payload/"Desktop.ps1").read_text(encoding="utf-8-sig")
    keyboard = (payload/"Input.ps1").read_text(encoding="utf-8-sig")
    check(profile["D07"]=="系统浅色、应用浅色" and digest(payload/"Faha.json") in shell, "theme and profile binding")
    check(all(value in shell for value in ("SystemUsesLightTheme 1 D07.System", "AppsUseLightTheme 1 D07.Apps",
                                          "'Input.ps1'", "Invoke-ProfileKeyboard $Kind", "Invoke-ProfileKeyboard 'Undo'")),
          "theme or keyboard setup and undo not configured")
    check(all(value in keyboard for value in ("0804:{81D4E9C9", "en-US", "0409:00000409", "Set-InputSwitches '223'")),
          "keyboard pair and Ctrl+Shift profile")
    for path, expected_hash in patches.items():
        data = subprocess.check_output([tool,"x","-tUdf","-so","-bsp0","--",cd,path],
                                       creationflags=subprocess.CREATE_NO_WINDOW)
        check(hashlib.sha256(data).hexdigest().upper()==expected_hash, "UDF payload mismatch "+path)
    check(meta["Personal"]["Version"]=="1.4.1" and meta["DesktopBundle"]["SourceISO"]==read(old/"build.json")["OutputSHA256"], "source version")
    expected = {personal+i["Path"]: (i["Length"],i["SHA256"]) for i in read(target/"personal-files.json")}
    packages = read(target/"desktop-packages.json")["Files"]
    check(len(expected) == 17 and len(packages) == 15, "personal package counts")
    for i in packages:
        check(Path(i["Name"]).suffix.lower() in {".msi",".exe"}, "unexpected desktop file type")
        expected[desktop+i["Name"]] = i["Length"],i["SHA256"]
    check({k:v for k,v in new.items() if k.startswith(prefix)} == expected, "OEM files")
    check(not any(k.lower().endswith(("fahaos.exe","fahaos.lnk")) for k in new), "forbidden center executable or shortcut")
    print(f"PASS ISO inventory, {len(changed)} updated, Input.ps1 added, 17 personal files, 15 installers")
    fat = read(usb/"FAT32.json")
    split = index(fat["Items"])
    check(len(split)==1100 and fat["ControlCenterIncluded"] is False and fat["ISO"] == meta["OutputSHA256"], "split version")
    oldfat = out / "介质工坊/1.4.0-日常自用版/FAT32.json"
    check(digest(oldfat)=="600811DACEF6E60226D1FE8063D5E99BB4A875C4FA2809C7BD957AB1DFB7AC82", "baseline split manifest")
    prior = index(read(oldfat)["Items"])
    check(all(split[p]==prior[p] for p in (r"sources\install.swm",r"sources\install2.swm")), "wrong SWM segments")
    check(new.keys()-split.keys() == {r"sources\install.wim"} and
          split.keys()-new.keys() == {r"sources\install.swm", r"sources\install2.swm"}, "split-only members")
    check(all(new[p]==split[p] for p in new.keys() & split.keys()), "FAT32 and UDF mismatch")
    staged = {str(p.relative_to(usb/"FAT32")):p.stat().st_size for p in (usb/"FAT32").rglob("*") if p.is_file()}
    check(staged == {p:v[0] for p,v in split.items()}, "actual FAT32 contents")
    for p, (_,sha) in split.items():
        check(sha == digest(usb/"FAT32"/p), "FAT32 item mismatch "+p)
    apphash = '31BD92022CE5294DE8E1773A2F0C2D24E5DFE23C6272DC4C2DB540D360A674B6'
    check(not any(h==apphash for _,h in split.values()), "renamed center in split release")
    print("PASS FAT32, both SWM segments, 32 deployed files, no center content")
    launch = (root/"Tests/Release141/launcher.mjs").read_text(encoding="utf8")
    iso_hash = digest(cd)
    check(iso_hash == meta["OutputSHA256"] == Path(str(cd)+".sha256").read_text(encoding="utf-8-sig").split()[0], "ISO hash")
    disks = (root/"Tests/Release141/vm-disks.mjs").read_text(encoding="utf8")
    check(iso_hash in launch and cd.name in launch, "wrong installer")
    check("from './vm-disks.mjs'" in launch and "path.join(lab, 'standalone141')" in disks
          and 'plan.preview' in launch and 'snapshot=on' in launch, "wrong preview disk or writable preview")
    check(digest(vm/"VM-Setup-Standalone.iso") in launch, "WinPE helper mismatch")
    audit={}
    for member in ("install.wim","boot.wim","install.swm"):
        path=(usb/"FAT32" if member.endswith(".swm") else root/"tmp/standalone141/Build/Tree")/"sources"/member
        listing=subprocess.check_output([tool,"l","-tWim","-slt","-ba","-sccUTF-8","--",path],creationflags=subprocess.CREATE_NO_WINDOW).decode("utf-8")
        names=[ln[7:] for ln in listing.splitlines() if ln.startswith("Path = ")]
        denied=[v for v in names if v.lower().endswith(("fahaos.exe","fahaos.lnk"))]
        check(len(names)>50000 and not denied,"WIM or SWM check "+member)
        audit[member]={"Entries":len(names),"CenterFiles":denied}
    audit["Added"]=sorted(added)
    audit["Updated"]=sorted(changed)
    audit["ISO"]=iso_hash
    audit_file=target/"NoCenter-Audit.json"
    if audit_file.exists():
        check(read(audit_file)==audit,"previous audit does not match")
    else:
        with audit_file.open("x",encoding="utf8") as stream:
            json.dump(audit,stream,indent=2,ensure_ascii=False)
    print("PASS launcher and verified ISO", iso_hash)


if __name__ == "__main__":
    main()
