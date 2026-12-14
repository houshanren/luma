#!/usr/bin/env bash
# =============================================================================
# restore-optimizer-etc.sh
#
# 用途：从运行中容器的挂载命名空间，一次性恢复被 rm -rf 删除的 bind mount 源文件，
#       并反推生成 docker compose 配置 + 保存全部容器元数据。
#
# 原理：文件被 bind mount 后，即使宿主机上的目录项被删除，挂载点仍持有该 inode
#       的引用；只要容器不重启，就能通过 /proc/<pid>/root<目标路径> 原样读回内容。
#
# 安全性：全程只读容器，不 stop / 不 restart / 不 rm 任何容器。
#
# 用法：
#   ./restore-optimizer-etc.sh --dry-run     # 只体检，不写文件（建议先跑这个）
#   ./restore-optimizer-etc.sh               # 真正恢复
#
# 要求：root 权限、bash、docker、coreutils。CentOS 8 默认环境即可。
# =============================================================================

set -uo pipefail

WORKDIR="${WORKDIR:-/mnt/datadisk0/rescue}"
STAMP="$(date +%F-%H%M%S)"
REPORT="$WORKDIR/restore-report-$STAMP.log"
DOCKER_AUTOCOMPOSE_IMAGE="${DOCKER_AUTOCOMPOSE_IMAGE:-ghcr.io/red5d/docker-autocompose}"

RESTORE_COMPOSE=1          # 1=把重建的 compose 写回 label 中记录的原始路径

APPLY=1
for arg in "$@"; do
  case "$arg" in
    --dry-run) APPLY=0 ;;
    -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
    *) echo "未知参数: $arg"; exit 1 ;;
  esac
done

log() { echo "$*" | tee -a "$REPORT"; }
die() { log "[FATAL] $*"; exit 1; }
hr()  { log "-------------------------------------------------------------------------------"; }

# ---------------------------------------------------------------- 0. 前置检查
[ "$EUID" -eq 0 ] || die "必须以 root 运行"
command -v docker >/dev/null 2>&1 || die "未找到 docker 命令"
docker ps >/dev/null 2>&1 || die "docker daemon 不可用"
[ -n "$(docker ps -aq)" ] || die "没有任何容器，脚本无意义"

mkdir -p "$WORKDIR" || die "无法创建 $WORKDIR"
TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT

log "模式: $([ "$APPLY" -eq 1 ] && echo '实际恢复 APPLY' || echo '仅体检 DRY-RUN')"
log "工作目录: $WORKDIR"
log "报告文件: $REPORT"

# ---------------------------------------------------------- 1. 元数据全量快照
hr
log "===== 阶段 1/6：保存容器元数据快照（这是最终兜底，先存再说）====="

docker inspect $(docker ps -aq) > "$WORKDIR/docker-inspect-all-$STAMP.json" 2>/dev/null
docker ps -a --no-trunc        > "$WORKDIR/docker-ps-$STAMP.txt"       2>/dev/null
docker image ls --digests      > "$WORKDIR/docker-images-$STAMP.txt"   2>/dev/null
docker volume ls               > "$WORKDIR/docker-volumes-$STAMP.txt"  2>/dev/null
docker network ls              > "$WORKDIR/docker-networks-$STAMP.txt" 2>/dev/null
log "已保存: docker-inspect-all-$STAMP.json / docker-ps / docker-images / docker-volumes / docker-networks"

# ------------------------------------------------ 2. 扫描缺失的 bind mount 源
hr
log "===== 阶段 2/6：扫描所有 bind mount，找出源路径已丢失的项 ====="

: > "$TMPD/mounts.raw"
for cid in $(docker ps -aq); do
  cname="$(docker inspect -f '{{.Name}}' "$cid" 2>/dev/null | sed 's#^/##')"
  cpid="$(docker inspect -f '{{.State.Pid}}' "$cid" 2>/dev/null)"
  [ -z "${cpid:-}" ] && continue
  docker inspect -f '{{range .Mounts}}{{if eq .Type "bind"}}{{.Source}}{{"|"}}{{.Destination}}{{"\n"}}{{end}}{{end}}' "$cid" 2>/dev/null > "$TMPD/cur.mounts"
  while IFS='|' read -r src dst; do
    [ -z "${src:-}" ] && continue
    [ -e "$src" ] && continue                       # 源还在，跳过
    printf '%s|%s|%s|%s|%s\n' "$src" "$dst" "$cid" "$cname" "$cpid" >> "$TMPD/mounts.raw"
  done < "$TMPD/cur.mounts"
done

if [ ! -s "$TMPD/mounts.raw" ]; then
  log "没有发现丢失的 bind mount 源文件。"
else
  # 同一个源路径可能被多个容器挂载（如 bin/wait-for-it.sh），按源路径去重
  awk -F'|' '!seen[$1]++' "$TMPD/mounts.raw" > "$TMPD/mounts.dedup"
  log "缺失源路径条目: $(wc -l < "$TMPD/mounts.raw") 条，去重后 $(wc -l < "$TMPD/mounts.dedup") 个"
fi

# -------------------------------------------------- 3. 判定可恢复性 + 空间预算
hr
log "===== 阶段 3/6：判定每项可恢复性（file / dir / MISSING）====="

: > "$TMPD/plan"
NEED_BYTES=0
N_FILE=0; N_DIR=0; N_MISS=0

if [ -s "$TMPD/mounts.dedup" ]; then
  while IFS='|' read -r src dst cid cname cpid; do
    ns="/proc/$cpid/root$dst"
    if   [ -f "$ns" ]; then kind=file;  N_FILE=$((N_FILE+1))
    elif [ -d "$ns" ]; then kind=dir;   N_DIR=$((N_DIR+1))
    else                    kind=MISSING; N_MISS=$((N_MISS+1)); fi

    sz=0
    if [ "$kind" != "MISSING" ]; then
      sz="$(du -sb "$ns" 2>/dev/null | cut -f1)"
      sz="${sz:-0}"
      NEED_BYTES=$((NEED_BYTES + sz))
    fi
    printf '%s|%s|%s|%s|%s|%s\n' "$src" "$dst" "$cname" "$cpid" "$kind" "$sz" >> "$TMPD/plan"
    log "$(printf '%-8s %-22s %12s bytes   %s' "$kind" "$cname" "$sz" "$dst")"
    log "$(printf '%-8s %-22s %12s        <- %s' '' '' '' "$src")"
  done < "$TMPD/mounts.dedup"
fi

log "统计: 文件 $N_FILE 项, 目录 $N_DIR 项, 不可恢复 $N_MISS 项, 预计占用 $NEED_BYTES 字节"

if [ "$NEED_BYTES" -gt 0 ]; then
  AVAIL="$(df -B1 --output=avail /opt 2>/dev/null | tail -1 | tr -d ' ')"
  [ -z "${AVAIL:-}" ] && AVAIL="$(df -B1 /opt | awk 'NR==2{print $4}')"
  AVAIL="${AVAIL:-0}"
  log "根盘可用空间: $AVAIL 字节"
  if [ "$NEED_BYTES" -gt $((AVAIL / 2)) ]; then
    die "可用空间不足（需要 $NEED_BYTES 字节，仅剩 $AVAIL 字节，脚本要求占用不超过剩余空间的 50%）。请先清理根盘再重跑。"
  fi
fi

# --------------------------------------------------------------- 4. 执行恢复
hr
log "===== 阶段 4/6：按原路径恢复 ====="

OK=0; FAIL=0; SKIP=0
if [ -s "$TMPD/plan" ]; then
  while IFS='|' read -r src dst cname cpid kind sz; do
    if [ "$kind" = "MISSING" ]; then
      log "[MISS] $cname : $dst  (容器内也不可见，需重写)"
      SKIP=$((SKIP+1)); continue
    fi
    ns="/proc/$cpid/root$dst"
    if [ "$APPLY" -eq 0 ]; then
      log "[DRY ] $src"
      continue
    fi
    mkdir -p "$(dirname "$src")" 2>/dev/null || { log "[FAIL] 无法创建目录 $(dirname "$src")"; FAIL=$((FAIL+1)); continue; }
    if [ "$kind" = "file" ]; then
      if cp -a "$ns" "$src" 2>>"$REPORT"; then
        log "[OK  ] $src"
        OK=$((OK+1))
      else
        log "[FAIL] $src"
        FAIL=$((FAIL+1))
      fi
    else
      mkdir -p "$src"
      if cp -a "$ns/." "$src/" 2>>"$REPORT"; then
        log "[OK  ] $src/  (目录)"
        OK=$((OK+1))
      else
        log "[FAIL] $src/"
        FAIL=$((FAIL+1))
      fi
    fi
  done < "$TMPD/plan"
fi
sync
log "恢复结果: 成功 $OK 项, 失败 $FAIL 项, 跳过 $SKIP 项"

# ------------------------------------------------------- 5. 复检 + 内容完整性
hr
log "===== 阶段 5/6：复检（重新扫描缺失项 + 0 字节文件）====="

REMAIN=0
for cid in $(docker ps -aq); do
  docker inspect -f '{{range .Mounts}}{{if eq .Type "bind"}}{{.Source}}{{"\n"}}{{end}}{{end}}' "$cid" 2>/dev/null \
    | while read -r s; do
        [ -z "${s:-}" ] && continue
        [ -e "$s" ] || echo "$s"
      done
done > "$TMPD/remain.txt" 2>/dev/null
REMAIN="$(sort -u "$TMPD/remain.txt" | wc -l | tr -d ' ')"

if [ "$APPLY" -eq 1 ] && [ "$REMAIN" -gt 0 ]; then
  log "仍缺失的源路径（$REMAIN 个）："
  sort -u "$TMPD/remain.txt" | tee -a "$REPORT"
else
  log "复检通过：所有 bind mount 源路径均已存在。"
fi

SRCROOT="/opt/skydatapilot"
if [ -d "$SRCROOT" ]; then
  log "恢复后 $SRCROOT 下文件数: $(find "$SRCROOT" -type f 2>/dev/null | wc -l | tr -d ' ')"
  ZERO="$(find "$SRCROOT" -type f -size 0 2>/dev/null | head -50)"
  if [ -n "$ZERO" ]; then
    log "注意：以下文件为 0 字节，原文件本身可能为空，请确认："
    echo "$ZERO" | tee -a "$REPORT"
  fi
fi

# ------------------------------------------------- 6. 重建 compose
hr
log "===== 阶段 6/6：反推 compose 配置 ====="

COMPOSE_DIR="$WORKDIR/compose"
mkdir -p "$COMPOSE_DIR"

PROJECTS="$(docker ps -a --format '{{.Label "com.docker.compose.project"}}' 2>/dev/null | sort -u | grep -v '^$' || true)"

if [ -z "$PROJECTS" ]; then
  log "未发现 compose 项目标签，跳过 compose 生成。"
else
  for p in $PROJECTS; do
    ids="$(docker ps -aq --filter "label=com.docker.compose.project=$p")"
    out="$COMPOSE_DIR/docker-compose.$p.yml"
    log "生成 project=$p （容器数 $(echo $ids | wc -w | tr -d ' ')）-> $out"
    if docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
         "$DOCKER_AUTOCOMPOSE_IMAGE" $ids > "$out" 2>"$TMPD/ac.err"; then
      chmod 600 "$out"
      log "  OK  $(wc -l < "$out" | tr -d ' ') 行"
    else
      log "  FAIL 生成失败，原因记录在报告尾部（可能是无法拉取 $DOCKER_AUTOCOMPOSE_IMAGE）"
      cat "$TMPD/ac.err" >> "$REPORT" 2>/dev/null
      rm -f "$out"
      continue
    fi

    # 写回原始 compose 路径（label 中记录的 config_files）
    if [ "$RESTORE_COMPOSE" -eq 1 ]; then
      first_id="$(echo $ids | awk '{print $1}')"
      cfg="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$first_id" 2>/dev/null)"
      cfg_path="$(echo "${cfg:-}" | cut -d',' -f1)"
      if [ -n "${cfg_path:-}" ] && [ ! -e "$cfg_path" ]; then
        mkdir -p "$(dirname "$cfg_path")"
        {
          echo "# ============================================================"
          echo "# 本文件由 restore-optimizer-etc.sh 于 $STAMP 从运行中容器反推生成"
          echo "# 内容为运行时实际配置的还原结果，缺少 depends_on / build / .env 变量名"
          echo "# 使用前务必与 docker inspect 逐项核对，不要直接 docker compose up -d"
          echo "# ============================================================"
          cat "$out"
        } > "$cfg_path"
        log "  已写回原始路径: $cfg_path"
      fi
      workdir_label="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$first_id" 2>/dev/null)"
      [ -n "${workdir_label:-}" ] && log "  原始工作目录: $workdir_label"
    fi
  done
fi

# ------------------------------------------------------------------- 汇总
hr
log "===== 完成 ====="
log "报告:        $REPORT"
log "元数据:      $WORKDIR/docker-inspect-all-$STAMP.json"
log "compose:     $COMPOSE_DIR/"
log ""
log "【必须遵守】"
log "1. 恢复完成前，禁止重启任何容器、禁止重启机器。Docker 在 bind mount 源路径缺失时"
log "   会自动创建空目录，重启后 /etc/my.cnf / users.xml 等将变成目录，服务直接起不来。"
log "2. compose 为反推产物，缺 depends_on / build / .env 变量名，禁止直接 up -d。"
log "3. compose 中含明文密码，已 chmod 600，注意分发范围。"
log "4. 下一步：mysqldump 备份 -> 迁移 docker data-root 到 /mnt/datadisk0 -> 落 cron。"
hr