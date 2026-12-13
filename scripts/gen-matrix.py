#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
gen-matrix.py —— 由 config/ 与 devices/ 生成 GitHub Actions 构建矩阵。

用法：
  python3 scripts/gen-matrix.py --json                 # JSON 数组（matrix.include）
  python3 scripts/gen-matrix.py --json --ids a,b       # 只选指定设备
  python3 scripts/gen-matrix.py --list                 # 人读表格
  python3 scripts/gen-matrix.py --github-output FILE   # 写 firmware_matrix=<json> 到 $GITHUB_OUTPUT

无第三方依赖（不依赖 PyYAML）。
"""
import os, sys, json, argparse

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read_tsv(path, mincols):
    rows = []
    with open(path, encoding="utf-8") as f:
        for ln in f:
            ln = ln.rstrip("\n")
            if not ln.strip() or ln.lstrip().startswith("#"):
                continue
            cols = ln.split("\t")
            if len(cols) < mincols:
                continue
            rows.append(cols)
    return rows


def read_conf(path):
    d = {}
    with open(path, encoding="utf-8") as f:
        for ln in f:
            ln = ln.strip()
            if not ln or ln.startswith("#") or "=" not in ln:
                continue
            k, v = ln.split("=", 1)
            d[k.strip()] = v.strip()
    return d


def load_config():
    sources = {}
    for c in read_tsv(os.path.join(ROOT, "config", "sources.tsv"), 5):
        sources[c[0]] = {"source": c[0], "repo": c[1], "feeds": c[2],
                         "default_ref": c[3], "artifacts_dir": c[4]}
    platforms = {}
    for c in read_tsv(os.path.join(ROOT, "config", "platforms.tsv"), 7):
        platforms[c[0]] = {"platform": c[0], "source": c[1], "target": c[2],
                           "subtarget": c[3], "family": c[4], "cache_prefix": c[5],
                           "common_plugins": c[6]}
    return sources, platforms


def find_devices(platforms):
    out = []
    devroot = os.path.join(ROOT, "devices")
    if not os.path.isdir(devroot):
        return out
    for platform in sorted(os.listdir(devroot)):
        pdir = os.path.join(devroot, platform)
        if not os.path.isdir(pdir):
            continue
        for did in sorted(os.listdir(pdir)):
            conf = os.path.join(pdir, did, "device.conf")
            if not os.path.isfile(conf):
                continue
            dev = read_conf(conf)
            out.append((platform, did, dev))
    return out


def build_entry(platform, did, dev, sources, platforms):
    plat = platforms.get(platform, {})
    src_name = dev.get("source") or plat.get("source", "")
    src = sources.get(src_name, {})
    ref = dev.get("ref") or src.get("default_ref", "")
    return {
        "id": did,
        "platform": platform,
        "family": plat.get("family", ""),
        "source": src_name,
        "repo": src.get("repo", ""),
        "ref": ref,
        "feeds": src.get("feeds", ""),
        "target": dev.get("target") or plat.get("target", ""),
        "subtarget": dev.get("subtarget") or plat.get("subtarget", ""),
        "device": dev.get("device", did),
        "config_mode": dev.get("config_mode", "merge"),
        "config": dev.get("config", "config"),
        "output_glob": dev.get("output_glob", ""),
        "packages_after_defconfig": dev.get("packages_after_defconfig", ""),
        "patches": dev.get("patches", ""),
        "files": dev.get("files", ""),
        "extra_config": dev.get("extra_config", ""),
        "cache_prefix": plat.get("cache_prefix", src_name),
        "common_plugins": plat.get("common_plugins", ""),
        "device_dir": os.path.relpath(os.path.join(ROOT, "devices", platform, did), ROOT),
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--ids", default="", help="逗号分隔的设备 id；留空=全部")
    ap.add_argument("--platform", default="", help="只列某平台（单值，兼容旧用法）")
    ap.add_argument("--platforms", default="", help="平台过滤，逗号分隔；留空=全部")
    ap.add_argument("--github-output", default="")
    args = ap.parse_args()

    sources, platforms = load_config()
    wanted = {x.strip() for x in args.ids.split(",") if x.strip()}
    plat_wanted = {x.strip() for x in (args.platforms or args.platform).split(",") if x.strip()}
    entries = []
    for platform, did, dev in find_devices(platforms):
        if plat_wanted and platform not in plat_wanted:
            continue
        if wanted and did not in wanted:
            continue
        entries.append(build_entry(platform, did, dev, sources, platforms))

    if args.github_output:
        with open(args.github_output, "a", encoding="utf-8") as f:
            f.write("firmware_matrix=" + json.dumps({"include": entries}) + "\n")
            f.write("firmware_count=" + str(len(entries)) + "\n")

    if args.json:
        print(json.dumps({"include": entries}, ensure_ascii=False))
        return 0

    if args.list or not (args.json or args.github_output):
        print(f"{'platform':<22}{'id':<28}{'source':<20}{'ref':<32}{'target/subtarget'}")
        for e in entries:
            print(f"{e['platform']:<22}{e['id']:<28}{e['source']:<20}{e['ref']:<32}{e['target']}/{e['subtarget']}")
        print(f"\n共 {len(entries)} 个设备")
    return 0


if __name__ == "__main__":
    sys.exit(main())
