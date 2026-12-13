# devices/ —— 设备层（同类型机型归入同一大目录）

```
devices/
├── airoha-an7581/            # Airoha AN7581 PON 平台（14 台）
│   ├── fiberhome_an4475-g2/
│   │   ├── device.conf       # 构建参数（source/device/config/输出 glob）
│   │   ├── config            # 精简 diffconfig
│   │   └── plugins           # 机型插件差异
│   ├── nokia_xg-140g-tf-ubi/ # config_mode=upstream，直接用 ponwrt 自带整份 config
│   └── ...
├── airoha-an7583/            # Airoha AN7583（2 台）
└── realtek-rtl9617c/          # Realtek RTL9617C（Taurus）
    └── youhua_pt1570_h10_ct_2p5g/
```

## device.conf 字段

| key | 含义 |
|---|---|
| `id` | 设备唯一 id（产物/缓存/tag 用它） |
| `platform` | 所属平台，决定 source/target/subtarget/feeds/公用插件 |
| `source` | `config/sources.tsv` 里的源码名（可省略，用平台默认） |
| `ref` | 覆盖源码分支；留空用 `sources.tsv` 的 default_ref |
| `device` | image Makefile 里的 `Device/<name>` |
| `config_mode` | `merge`（cat 到 .config）/ `replace`（cp 成 .config）/ `upstream`（从源码树取整份） |
| `config` | 本目录配置文件名，或 `upstream:configs/xxx.config` |
| `output_glob` | 产物匹配 glob |
| `packages_after_defconfig` | defconfig 后补 `=y` 的隐藏包（逗号分隔） |
| `patches` | 补丁目录（相对设备目录），构建时 clone 上游后 `git apply`，如 `patches` |
| `files` | 设备级 rootfs overlay 目录（叠加到源码树 `files/`），如 `files` |
| `extra_config` | defconfig 前追加的额外 CONFIG 行（逗号分隔），如 `CONFIG_CCACHE=y` |

## 常用命令

```bash
python3 scripts/gen-matrix.py --list                 # 列出全部设备
python3 scripts/gen-matrix.py --json --ids a,b       # 选定设备生成矩阵
python3 scripts/resolve-device.py fiberhome_hg5382a  # 输出该设备构建参数
bash scripts/plugins.sh show fiberhome_hg5382a       # 看该设备插件解析结果
```

新增机型：在对应平台目录下建 `<id>/`，放 `device.conf` + `config` + `plugins`，无需改 workflow。
