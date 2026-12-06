#!/usr/bin/env bash
# 只读检测「虚假的多路径」：找出所有 RocksDB 实例目录与缓存根，标出可能已经不再被读取的孤儿。
#
# 背景（见 docs/rocksdb-audit-report.md 与本次修复）：
#   1) main.cj 先初始化 RocksDB（LocalKVService.initializeFromSettings），之后才初始化系统设置
#      （SystemSettingsService.initializeFromEnv）。首次启动时 system_settings 表还不存在，
#      RocksDB 会回退到 env 的 CACHE_PATH；而设置初始化把硬编码默认 "./data/cache" 写进 DB，
#      其它模块读到的就是另一个根目录 —— 同进程两个缓存根。
#   2) 重启后 RocksDB 也改读 DB 值，env 那个目录变成永不读取的孤儿。
#   3) 管理员在 UI 改过 CACHE_PATH 后，旧目录同样成为孤儿。
#   4) getPath 在 DB 值为空时返回空串，joinPath("", "task/1") 会把文件写到进程工作目录。
#
# 本脚本**只读**：只做 find / du / stat，不删除、不修改任何文件。
# 输出里的清理命令需要人工确认后自行执行。
#
# 用法：
#   tools/find-orphan-rocksdb.sh                       # 扫默认根目录
#   tools/find-orphan-rocksdb.sh --root /data --root /srv
#   tools/find-orphan-rocksdb.sh --active /data/cache  # 显式指定当前生效的 CACHE_PATH
#   CACHE_PATH=/data/cache tools/find-orphan-rocksdb.sh
set -uo pipefail

ACTIVE="${CACHE_PATH:-}"
ROOTS=()

while [ $# -gt 0 ]; do
    case "$1" in
        --active) ACTIVE="${2:-}"; shift 2 ;;
        --root)   ROOTS+=("${2:-}"); shift 2 ;;
        -h|--help)
            sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) echo "未知参数：$1（--help 查看用法）" >&2; exit 2 ;;
    esac
done

if [ ${#ROOTS[@]} -eq 0 ]; then
    ROOTS=("." "/data" "/var/lib/lanlu" "/srv" "$HOME")
fi

# 归一化：去掉末尾斜杠；相对路径转绝对，便于比较
norm() { local p="$1"; p="${p%/}"; case "$p" in /*) printf '%s' "$p" ;; *) printf '%s' "$PWD/$p" ;; esac; }

ACTIVE_ABS=""
[ -n "$ACTIVE" ] && ACTIVE_ABS="$(norm "$ACTIVE")"

echo "=============================================================="
echo "  只读检测：RocksDB 实例 / 缓存根 / 相对路径落盘痕迹"
echo "  当前生效 CACHE_PATH : ${ACTIVE_ABS:-<未指定，用 --active 或 CACHE_PATH 传入>}"
echo "  扫描根目录          : ${ROOTS[*]}"
echo "=============================================================="
echo

# ---------- 1) RocksDB 实例目录 ----------
echo "## 1) RocksDB 实例目录（含 CURRENT 且含 MANIFEST-* 或 *.sst）"
echo

found_any=0
for root in "${ROOTS[@]}"; do
    [ -d "$root" ] || continue
    # 只找名字像实例的目录：其自身含 CURRENT
    while IFS= read -r cur; do
        dir="$(dirname "$cur")"
        sst_count=$(find "$dir" -maxdepth 1 -name '*.sst' 2>/dev/null | wc -l | tr -d ' ')
        manifest_count=$(find "$dir" -maxdepth 1 -name 'MANIFEST-*' 2>/dev/null | wc -l | tr -d ' ')
        if [ "$sst_count" -eq 0 ] && [ "$manifest_count" -eq 0 ]; then
            continue
        fi
        found_any=1
        size=$(du -sm "$dir" 2>/dev/null | cut -f1)
        newest=$(find "$dir" -maxdepth 1 \( -name '*.sst' -o -name 'MANIFEST-*' -o -name '*.log' \) \
                    -printf '%TY-%Tm-%Td %TH:%TM\n' 2>/dev/null | sort -r | head -1)
        dir_abs="$(norm "$dir")"

        status="未知（未指定 --active）"
        if [ -n "$ACTIVE_ABS" ]; then
            if [ "$dir_abs" = "$ACTIVE_ABS/rocksdb" ]; then
                status="ACTIVE（当前在用）"
            else
                status="孤儿候选（不在当前 CACHE_PATH 下）"
            fi
        fi

        printf '  %s\n' "$dir_abs"
        printf '    大小=%sMB  sst=%s  manifest=%s  最后写入=%s\n' \
               "${size:-?}" "$sst_count" "$manifest_count" "${newest:-?}"
        printf '    状态=%s\n\n' "$status"
    done < <(find "$root" -maxdepth 6 -type f -name CURRENT 2>/dev/null)
done
[ "$found_any" -eq 0 ] && echo "  （未发现 RocksDB 实例目录）" && echo

# ---------- 2) 缓存根（含 rocksdb 子目录） ----------
echo "## 2) 缓存根候选（含 rocksdb 子目录的目录）"
echo
found_any=0
for root in "${ROOTS[@]}"; do
    [ -d "$root" ] || continue
    while IFS= read -r d; do
        found_any=1
        parent="$(dirname "$d")"
        parent_abs="$(norm "$parent")"
        size=$(du -sm "$parent" 2>/dev/null | cut -f1)
        status="未知（未指定 --active）"
        if [ -n "$ACTIVE_ABS" ]; then
            if [ "$parent_abs" = "$ACTIVE_ABS" ]; then
                status="ACTIVE（当前在用）"
            else
                status="孤儿候选"
            fi
        fi
        printf '  %s  大小=%sMB  状态=%s\n' "$parent_abs" "${size:-?}" "$status"
    done < <(find "$root" -maxdepth 5 -type d -name rocksdb 2>/dev/null)
done
[ "$found_any" -eq 0 ] && echo "  （未发现）"
echo

# ---------- 3) 相对路径落盘痕迹 ----------
# getPath 返回空串时，joinPath("", "task/1") 会在进程工作目录生成这些目录。
echo "## 3) 相对路径落盘痕迹（getPath 返回空串时会在 CWD 生成）"
echo "   注意：同名目录可能本就合法（如 data/logs/task），需人工判断。"
echo
MARKERS=(task plugins tag_icon tag_background plugin_cover_install
         avatar_asset_consume tag_asset_consume category_cover volume_cache)
found_any=0
for root in "${ROOTS[@]}"; do
    [ -d "$root" ] || continue
    for m in "${MARKERS[@]}"; do
        while IFS= read -r d; do
            found_any=1
            size=$(du -sm "$d" 2>/dev/null | cut -f1)
            newest=$(find "$d" -type f -printf '%TY-%Tm-%Td %TH:%TM\n' 2>/dev/null | sort -r | head -1)
            printf '  %s  大小=%sMB  最后写入=%s\n' "$(norm "$d")" "${size:-?}" "${newest:-无文件}"
        done < <(find "$root" -maxdepth 4 -type d -name "$m" 2>/dev/null)
    done
done
[ "$found_any" -eq 0 ] && echo "  （未发现）"
echo

# ---------- 4) 提示 ----------
echo "=============================================================="
echo "  说明"
echo "=============================================================="
cat <<'EOF'
* 「孤儿候选」= 该目录不在当前生效的 CACHE_PATH 下，进程不会再读它。
  但它可能仍被其它组件（备份、挂载卷、另一套实例）使用，**删除前必须人工确认**。

* 确认后再手工清理，例如：
    systemctl stop lanlu            # 先停服务
    du -sh <孤儿目录>               # 二次确认体积与内容
    mv <孤儿目录> /tmp/backup-$(date +%F)   # 建议先移走而不是直接 rm
    systemctl start lanlu

* 若发现第 3 节有输出，说明历史上出现过 getPath 返回空串的窗口；
  本次修复已给 getPath 加了默认值兜底，但已落盘的文件需要人工迁移。

* 本脚本不做任何写操作。
EOF
