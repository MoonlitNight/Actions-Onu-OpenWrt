#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
resolve-device.py —— 把 devices/<platform>/<id>/ 解析成构建参数。

用法：
  python3 scripts/resolve-device.py <device-id>            # 输出 KEY=VALUE（可 eval）
  python3 scripts/resolve-device.py <device-id> --json      # JSON
  python3 scripts/resolve-device.py <device-id> --export    # export KEY=VALUE
  python3 scripts/resolve-device.py <device-id> --github-output FILE

输出键：
  DEVICE_ID PLATFORM SOURCE SOURCE_REPO SOURCE_REF FEEDS_FILE TARGET SUBTARGET
  IMAGE_DEVICE CONFIG_MODE CONFIG_PATH OUTPUT_GLOB CACHE_PREFIX COMMON_PLUGINS DEVICE_DIR
无第三方依赖。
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


def load():
    sources = {c[0]: {"repo": c[1], "feeds": c[2], "default_ref": c[3], "artifacts_dir": c[4]}
               for c in read_tsv(os.path.join(ROOT, "config", "sources.tsv"), 5)}
    platforms = {c[0]: {"source": c[1], "target": c[2], "subtarget": c[3], "family": c[4],
                        "cache_prefix": c[5], "common_plugins": c[6]}
                 for c in read_tsv(os.path.join(ROOT, "config", "platforms.tsv"), 7)}
    return sources, platforms


def locate(did):
    devroot = os.path.join(ROOT, "devices")
    for platform in sorted(os.listdir(devroot)):
        pdir = os.path.join(devroot, platform)
        if not os.path.isdir(pdir):
            continue
        conf = os.path.join(pdir, did, "device.conf")
        if os.path.isfile(conf):
            return platform, did, read_conf(conf)
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("device_id")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--export", action="store_true")
    ap.add_argument("--github-output", default="")
    args = ap.parse_args()

    found = locate(args.device_id)
    if not found:
        print(f"::error::resolve-device: 找不到设备 {args.device_id} 的 device.conf", file=sys.stderr)
        return 2
    platform, did, dev = found
    sources, platforms = load()
    plat = platforms.get(platform, {})
    src_name = dev.get("source") or plat.get("source", "")
    src = sources.get(src_name, {})
    ref = dev.get("ref") or src.get("default_ref", "")
    config = dev.get("config", "config")
    if config.startswith("upstream:"):
        config_path = config  # 保留 upstream: 前缀，由 workflow 从源码树解析
    else:
        config_path = os.path.join("devices", platform, did, config)

    out = {
        "DEVICE_ID": did,
        "PLATFORM": platform,
        "SOURCE": src_name,
        "SOURCE_REPO": src.get("repo", ""),
        "SOURCE_REF": ref,
        "FEEDS_FILE": os.path.join("config", "feeds", src.get("feeds", "")),
        "TARGET": dev.get("target") or plat.get("target", ""),
        "SUBTARGET": dev.get("subtarget") or plat.get("subtarget", ""),
        "IMAGE_DEVICE": dev.get("device", did),
        "CONFIG_MODE": dev.get("config_mode", "merge"),
        "CONFIG_PATH": config_path,
        "OUTPUT_GLOB": dev.get("output_glob", ""),
        "PACKAGES_AFTER_DEFCONFIG": dev.get("packages_after_defconfig", ""),
        "PATCHES_DIR": (os.path.join("devices", platform, did, dev.get("patches", ""))
                        if dev.get("patches") else ""),
        "FILES_DIR": (os.path.join("devices", platform, did, dev.get("files", ""))
                      if dev.get("files") else ""),
        "EXTRA_CONFIG": dev.get("extra_config", ""),
        "CACHE_PREFIX": plat.get("cache_prefix", src_name),
        "COMMON_PLUGINS": plat.get("common_plugins", ""),
        "DEVICE_DIR": os.path.join("devices", platform, did),
    }

    if args.github_output:
        with open(args.github_output, "a", encoding="utf-8") as f:
            for k, v in out.items():
                f.write(f"{k}={v}\n")

    if args.json:
        print(json.dumps(out, ensure_ascii=False, indent=2))
    else:
        prefix = "export " if args.export else ""
        for k, v in out.items():
            print(f"{prefix}{k}={v}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
