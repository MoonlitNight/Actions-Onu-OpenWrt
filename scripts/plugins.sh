#!/usr/bin/env bash
# =============================================================================
# plugins.sh —— 插件分层解析器
#
#   catalog.tsv(定义) + common.plugins(公用) + sets/*(复用) + configs/<机型>.plugins(差异)
#        -> 最终启用的插件集合 -> ADD_* 开关 / CONFIG_PACKAGE_* 行 / 校验清单
#
# 用法：
#   scripts/plugins.sh env      <profile>   # export ADD_xxx=true/false（只有最终集合为 true）
#   scripts/plugins.sh config   <profile>   # CONFIG_PACKAGE_xxx=y（去重，按顺序）
#   scripts/plugins.sh required <profile>   # 只输出包名（供 Validate 校验）
#   scripts/plugins.sh show     <profile>   # 人读：公用/继承/增量/排除/最终
#   scripts/plugins.sh check    <profile>   # 校验未知插件名、@set 不存在、排除项不存在
#   scripts/plugins.sh names                # 列出 catalog 全部插件与开关
#
# profile 可以留空：只解析 common.plugins（用于没有机型上下文时）。
# 兼容 bash 3.2（macOS 默认）与 bash 5（CI runner）：不用关联数组 / mapfile。
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CAT="$ROOT/plugins/catalog.tsv"
COMMON="$ROOT/plugins/common.plugins"
SETS="$ROOT/plugins/sets"

die() { echo "::error::plugins.sh: $*" >&2; exit 1; }
warn() { echo "::warning::plugins.sh: $*" >&2; }

[ -f "$CAT" ] || die "缺插件目录 $CAT"

# 去空白
trim() { printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }

# catalog 字段查询：cat_field <name> <列号>
cat_field() {
  awk -F'\t' -v n="$1" -v c="$2" '
    /^[[:space:]]*#/ || NF < 4 { next }
    $1 == n { print $c; exit }
  ' "$CAT"
}

# catalog 里是否存在该 name
cat_has() {
  awk -F'\t' -v n="$1" '
    /^[[:space:]]*#/ || NF < 4 { next }
    $1 == n { found = 1; exit }
    END { exit !found }
  ' "$CAT"
}

# 递归收集清单文件里的 token，写入 $POS / $NEG
collect_file() {
  local file="$1" depth="${2:-0}" line tok setname
  [ "$depth" -gt 10 ] && die "引用层级过深（@set 循环引用？）: $file"
  [ -f "$file" ] || die "找不到清单文件: $file"
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%%#*}"
    line="$(trim "$line")"
    [ -z "$line" ] && continue
    for tok in $line; do
      case "$tok" in
        @*)
          setname="${tok#@}"
          [ -f "$SETS/$setname.plugins" ] || die "引用了不存在的插件组 @${setname}（缺 plugins/sets/${setname}.plugins）"
          collect_file "$SETS/$setname.plugins" $((depth + 1))
          ;;
        -*) printf '%s\n' "${tok#-}" >> "$NEG" ;;
        +*) printf '%s\n' "${tok#+}" >> "$POS" ;;
        *)  printf '%s\n' "$tok"     >> "$POS" ;;
      esac
    done
  done < "$file"
}

# 找设备目录：devices/<platform>/<id>/plugins -> 打印 "<platform>\t<path>"
find_device() {
  local id="$1" p
  for p in "$ROOT"/devices/*/"$id"; do
    [ -d "$p" ] || continue
    if [ -f "$p/plugins" ]; then
      printf '%s\t%s\n' "$(basename "$(dirname "$p")")" "$p/plugins"
      return 0
    fi
  done
  return 1
}

# resolve <profile|device-id> -> 打印临时目录；目录内含 final / pos.u / neg.u
# 支持两种清单来源：
#   · 设备：devices/<platform>/<id>/plugins + plugins/common/<platform>.plugins
#   · 旧兼容：configs/<profile>.plugins + plugins/common.plugins
resolve() {
  local profile="${1:-}" dir list common platform dev
  dir="$(mktemp -d "${TMPDIR:-/tmp}/plugins.XXXXXX")" || die "mktemp 失败"
  POS="$dir/pos"; NEG="$dir/neg"; : > "$POS"; : > "$NEG"

  if [ -n "$profile" ] && dev="$(find_device "$profile")"; then
    platform="$(printf '%s' "$dev" | cut -f1)"
    list="$(printf '%s' "$dev" | cut -f2)"
    common="$ROOT/plugins/common/${platform}.plugins"
    [ -f "$common" ] || common="$COMMON"
  else
    common="$COMMON"
    list=""
    [ -n "$profile" ] && list="$ROOT/configs/$profile.plugins"
  fi

  [ -f "$common" ] && collect_file "$common" 0
  if [ -n "$profile" ]; then
    [ -n "$list" ] && [ -f "$list" ] || die "找不到机型清单（设备目录与 configs/$profile.plugins 均无）"
    collect_file "$list" 0
  fi

  sort -u "$POS" > "$dir/pos.u"
  sort -u "$NEG" > "$dir/neg.u"

  # 引用名必须都在 catalog 里
  local bad="" n
  while IFS= read -r n; do
    [ -z "$n" ] && continue
    cat_has "$n" || bad="$bad $n"
  done < <(cat "$dir/pos.u" "$dir/neg.u" 2>/dev/null)
  [ -n "$bad" ] && die "以下插件名不在 plugins/catalog.tsv：$bad"

  # 最终集合 = 正 - 负
  comm -23 "$dir/pos.u" "$dir/neg.u" > "$dir/final"

  printf '%s\n' "$dir"
}

# 去重但保留「最后一次出现」（env 里 true 在 false 之后，保住 true）
dedup_last() {
  awk '{ line[NR]=$0; k=$0; sub(/=.*/,"",k); last[k]=NR }
       END { for (i=1;i<=NR;i++){ k=line[i]; sub(/=.*/,"",k); if (last[k]==i) print line[i] } }'
}

cmd_env() {
  local dir sw n out
  dir="$(resolve "${1:-}")" || exit 1
  out="$dir/env"; : > "$out"
  # 全部开关默认 false
  awk -F'\t' '/^[[:space:]]*#/ || NF < 4 { next } { print $2 }' "$CAT" | sort -u | \
    while IFS= read -r sw; do [ -n "$sw" ] && printf 'export %s=false\n' "$sw" >> "$out"; done
  # 最终集合涉及到的开关置 true
  while IFS= read -r n; do
    [ -z "$n" ] && continue
    sw="$(cat_field "$n" 2)"
    [ -n "$sw" ] && printf 'export %s=true\n' "$sw" >> "$out"
  done < "$dir/final"
  dedup_last < "$out"
  rm -rf "$dir"
}

cmd_config() {
  local dir n pkgs p out
  dir="$(resolve "${1:-}")" || exit 1
  out="$dir/cfg"; : > "$out"
  while IFS= read -r n; do
    [ -z "$n" ] && continue
    pkgs="$(cat_field "$n" 3)"
    [ -z "$pkgs" ] && continue
    printf '%s\n' "$pkgs" | tr ',' '\n' | while IFS= read -r p; do
      p="$(trim "$p")"
      [ -n "$p" ] && printf 'CONFIG_PACKAGE_%s=y\n' "$p" >> "$out"
    done
  done < "$dir/final"
  awk '!seen[$0]++' "$out"
  rm -rf "$dir"
}

cmd_required() {
  local dir n pkgs p out
  dir="$(resolve "${1:-}")" || exit 1
  out="$dir/req"; : > "$out"
  while IFS= read -r n; do
    [ -z "$n" ] && continue
    pkgs="$(cat_field "$n" 3)"
    [ -z "$pkgs" ] && continue
    printf '%s\n' "$pkgs" | tr ',' '\n' | while IFS= read -r p; do
      p="$(trim "$p")"
      [ -n "$p" ] && printf '%s\n' "$p" >> "$out"
    done
  done < "$dir/final"
  awk '!seen[$0]++' "$out"
  rm -rf "$dir"
}

cmd_show() {
  local profile="${1:-}" dir n
  dir="$(resolve "$profile")" || exit 1
  echo "===== 插件解析: ${profile:-<common only>} ====="
  echo "[公用 common.plugins]"
  if [ -f "$COMMON" ]; then
    grep -vE '^[[:space:]]*(#|$)' "$COMMON" | sed 's/#.*//; s/[[:space:]]*$//' | sed '/^$/d' | sed 's/^/  /'
  else
    echo "  (无)"
  fi
  if [ -n "$profile" ]; then
    echo "[机型差异 configs/$profile.plugins]"
    grep -vE '^[[:space:]]*(#|$)' "$ROOT/configs/$profile.plugins" | sed 's/#.*//; s/[[:space:]]*$//' | sed '/^$/d' | sed 's/^/  /'
  fi
  echo "[最终启用]"
  if [ -s "$dir/final" ]; then sed 's/^/  /' "$dir/final"; else echo "  (无)"; fi
  echo "[开关]"
  cmd_env "$profile" | sed 's/^/  /'
  rm -rf "$dir"
}

cmd_check() {
  local profile="${1:-}" dir
  dir="$(resolve "$profile")" || exit 1
  # 负项里若不在正项集合中，只提示（可能是模板里没启用却写了 -x）
  local extra
  extra="$(comm -13 "$dir/pos.u" "$dir/neg.u" | tr '\n' ' ')"
  [ -n "$extra" ] && warn "以下 -排除项 不在启用集合里（无害）: $extra"
  echo "✅ 清单校验通过: ${profile:-<common only>}（最终 $(wc -l < "$dir/final" | tr -d ' ') 个插件）"
  rm -rf "$dir"
  return 0
}

cmd_names() {
  echo "插件名            开关              提供的包"
  awk -F'\t' '/^[[:space:]]*#/ || NF < 4 { next } { printf "%-17s %-17s %s\n", $1, $2, $3 }' "$CAT"
}

cmd="${1:-}"; shift || true
case "$cmd" in
  env)      cmd_env "${1:-}" ;;
  config)   cmd_config "${1:-}" ;;
  required) cmd_required "${1:-}" ;;
  show)     cmd_show "${1:-}" ;;
  check)    cmd_check "${1:-}" ;;
  names)    cmd_names ;;
  ""|-h|--help|help)
    sed -n '3,17p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *) die "未知子命令: $cmd（支持 env/config/required/show/check/names）" ;;
esac
