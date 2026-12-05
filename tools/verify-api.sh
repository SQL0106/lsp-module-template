#!/bin/bash
# verify-api.sh — 产物层闸门：确认 APK 是 libxposed API 102 模块，而不是旧版 Xposed API 82。
#
# 用法: tools/verify-api.sh <apk>
#   rc=0  全部检查 PASS
#   rc=1  有检查 FAIL（逐条打印 PASS/FAIL 和原因）
#   rc=2  用法/环境错误（找不到 APK、缺 unzip）
#
# 只依赖 unzip + grep；strings 存在就用，不存在用 tr 兜底；不需要 aapt。
set -u

PROG=${0##*/}
usage() {
    cat <<EOF
用法: $PROG <apk>

检查项（逐条 PASS/FAIL）:
  1  classes*.dex 中不得出现字符串 de.robv.android.xposed
  2  不得存在 assets/xposed_init（老式 Xposed 入口）
  3  必须存在 META-INF/xposed/java_init.list 且非空（至少一个入口类）
  4  META-INF/xposed/module.prop 声明 API 102
     （接受 apiVersion=102，或 libxposed 现行写法 targetApiVersion=102 + minApiVersion>=100）
  5  必须存在 META-INF/xposed/scope.list 且至少一条作用域
  6  META-INF/xposed/module.prop 必须 autoHotReload=true（API 102 热重载已启用）
     false 或缺行都算没启用新功能

退出码: 0 全 PASS / 1 有 FAIL / 2 用法或环境错误
EOF
}

if [ $# -eq 1 ]; then
    case $1 in
        -h|--help) usage; exit 0 ;;
    esac
fi
if [ $# -ne 1 ]; then
    usage >&2
    exit 2
fi

APK=$1
if [ ! -f "$APK" ]; then
    echo "FAIL  参数           找不到 APK: $APK" >&2
    exit 2
fi
if ! command -v unzip >/dev/null 2>&1; then
    echo "FAIL  环境           缺 unzip" >&2
    exit 2
fi

TMPD=$(mktemp -d "${TMPDIR:-/tmp}/verify-api.XXXXXX") || { echo "FAIL  环境           mktemp 失败" >&2; exit 2; }
trap 'rm -rf "$TMPD"' EXIT INT TERM

FAILS=0
PASS_N=0
pass() { printf 'PASS  %s  %s\n' "$1" "$2"; PASS_N=$((PASS_N + 1)); }
fail() { printf 'FAIL  %s  %s\n' "$1" "$2"; FAILS=$((FAILS + 1)); }
note() { printf '      %s\n' "$*"; }

LIST="$TMPD/list.txt"
if ! unzip -l "$APK" > "$LIST" 2> "$TMPD/unzip.err"; then
    echo "FAIL  参数           $APK 不是可读 zip: $(tr '\n' ' ' < "$TMPD/unzip.err")" >&2
    exit 2
fi

# unzip -l 的数据行：第 1 列是长度（数字），第 4 列是条目名
entries() { awk 'NR > 3 && $1 ~ /^[0-9]+$/ { print $4 }' "$LIST"; }
has_entry() { entries | grep -qxF -- "$1"; }

# 把二进制里的可打印字符串抽出来（strings 缺失时用 tr 近似，不依赖 binutils）
to_strings() {
    if command -v strings >/dev/null 2>&1; then
        strings -a
    else
        tr -c '[:print:]' '\n'
    fi
}
# 读 zip 内文本条目，去掉 NUL / CR
read_entry() { unzip -p "$APK" "$1" 2>/dev/null | tr -d '\000' | sed 's/\r$//'; }

echo "== verify-api: $APK"

# ---- 检查 1：classes*.dex 不得引用旧 API -----------------------------------
# dex 里两种写法都要查：类型描述符 Lde/robv/android/xposed/...; 和字符串常量
# de.robv.android.xposed.*（只查点号会漏掉纯类型引用的旧包）。
DEXES=$(entries | grep -E '^classes[0-9]*\.dex$' || true)
if [ -z "$DEXES" ]; then
    fail "1/旧API" "APK 内没有 classes*.dex"
else
    DEXLIST=$(printf '%s' "$DEXES" | paste -sd, -)
    HIT=""
    REFS=""
    for d in $DEXES; do
        unzip -p "$APK" "$d" 2>/dev/null | to_strings > "$TMPD/dex.str"
        if grep -qE 'de[./]robv[./]android[./]xposed' "$TMPD/dex.str"; then
            HIT="${HIT:+$HIT }$d"
            REFS="$REFS$(grep -aoE 'L?de[./]robv[./]android[./]xposed[A-Za-z0-9_./$;]*' "$TMPD/dex.str" | sort -u | head -3)
"
        fi
    done
    if [ -z "$HIT" ]; then
        pass "1/旧API" "dex 中无 de.robv.android.xposed / de/robv/android/xposed（$DEXLIST）"
    else
        fail "1/旧API" "dex 中仍有旧 API 引用（$HIT）—— 这是 API 82 代码"
        printf '%s' "$REFS" | sed '/^$/d; s/^/      引用: /'
    fi
fi

# ---- 检查 2：不得有 assets/xposed_init -------------------------------------
if has_entry 'assets/xposed_init'; then
    fail "2/assets_init" "存在 assets/xposed_init —— 老式 Xposed 入口，API 102 用 META-INF/xposed/java_init.list"
else
    pass "2/assets_init" "无 assets/xposed_init"
fi

# ---- 检查 3：java_init.list 存在且非空 -------------------------------------
JAVA_INIT='META-INF/xposed/java_init.list'
if has_entry "$JAVA_INIT"; then
    read_entry "$JAVA_INIT" > "$TMPD/java_init.list"
    ENTRIES=$(grep -vE '^[[:space:]]*(#|$)' "$TMPD/java_init.list" || true)
    if [ -n "$ENTRIES" ]; then
        pass "3/java_init" "$JAVA_INIT 非空: $(printf '%s' "$ENTRIES" | paste -sd, -)"
    else
        fail "3/java_init" "$JAVA_INIT 存在但没有入口类（空或全是注释）"
    fi
else
    fail "3/java_init" "缺 $JAVA_INIT（API 102 的 Java 入口清单）"
fi

# ---- 检查 4：module.prop 声明 API 102 --------------------------------------
PROP='META-INF/xposed/module.prop'
prop_get() {
    sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$TMPD/module.prop" | head -1 | tr -d '[:space:]'
}
if has_entry "$PROP"; then
    read_entry "$PROP" > "$TMPD/module.prop"
    APIV=$(prop_get apiVersion)
    MINV=$(prop_get minApiVersion)
    TARGV=$(prop_get targetApiVersion)
    XMV=$(prop_get xposedminversion)
    note "module.prop: apiVersion=${APIV:-<无>} minApiVersion=${MINV:-<无>} targetApiVersion=${TARGV:-<无>}"

    OLD=""
    for kv in "apiVersion=$APIV" "minApiVersion=$MINV" "targetApiVersion=$TARGV" "xposedminversion=$XMV"; do
        k=${kv%%=*}; v=${kv#*=}
        case $v in ''|*[!0-9]*) continue ;; esac
        [ "$v" -lt 100 ] && OLD="$OLD $k=$v"
    done

    if [ -n "$OLD" ]; then
        fail "4/api102" "$PROP 声明了旧 API 版本:$OLD（API 82 = 老式 Xposed）"
    elif [ -n "$APIV" ]; then
        if [ "$APIV" = "102" ]; then
            pass "4/api102" "$PROP apiVersion=102"
        else
            fail "4/api102" "$PROP apiVersion=$APIV（要求 102）"
        fi
    elif [ -n "$TARGV" ]; then
        if [ "$TARGV" = "102" ] && [ -n "$MINV" ] && [ "$MINV" -ge 100 ] 2>/dev/null; then
            pass "4/api102" "$PROP targetApiVersion=102, minApiVersion=$MINV"
        else
            fail "4/api102" "$PROP targetApiVersion=${TARGV:-<无>} minApiVersion=${MINV:-<无>}（要求 targetApiVersion=102 且 minApiVersion>=100）"
        fi
    else
        fail "4/api102" "$PROP 未声明 apiVersion / targetApiVersion"
    fi
else
    if has_entry 'assets/xposed/module.prop'; then
        fail "4/api102" "module.prop 在旧路径 assets/xposed/，API 102 要求 $PROP"
    else
        fail "4/api102" "缺 $PROP"
    fi
fi

# ---- 检查 5：scope.list 存在且至少一条 -------------------------------------
SCOPE='META-INF/xposed/scope.list'
if has_entry "$SCOPE"; then
    read_entry "$SCOPE" > "$TMPD/scope.list"
    PKS=$(grep -vE '^[[:space:]]*(#|$)' "$TMPD/scope.list" || true)
    if [ -n "$PKS" ]; then
        pass "5/scope" "$SCOPE: $(printf '%s' "$PKS" | paste -sd, -)"
    else
        fail "5/scope" "$SCOPE 存在但没有任何作用域包名"
    fi
else
    fail "5/scope" "缺 $SCOPE（静态作用域必须写在这里）"
fi

# ---- 检查 6：autoHotReload=true -------------------------------------------
# 新功能没用上的产物级判据：API 102 模块默认 autoHotReload=false，安装后更新仍需重启宿主。
if has_entry "$PROP"; then
    AUTO=$(prop_get autoHotReload)
    case ${AUTO,,} in
        true) pass "6/autohotreload" "$PROP autoHotReload=true" ;;
        '')   fail "6/autohotreload" "$PROP 缺 autoHotReload=true —— 产物没有热重载，更新后仍要重启宿主" ;;
        *)    fail "6/autohotreload" "$PROP autoHotReload=$AUTO（要求 true）" ;;
    esac
else
    fail "6/autohotreload" "缺 $PROP"
fi

echo
if [ "$FAILS" -eq 0 ]; then
    echo "== RESULT: PASS（$PASS_N 项全过，产物是 libxposed API 102 模块）"
    exit 0
fi
echo "== RESULT: FAIL（$FAILS 项失败）—— 不要上传/安装这个 APK"
exit 1