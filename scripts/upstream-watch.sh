#!/usr/bin/env bash
# 只读巡检上游仓库 (upstream/main) 更新并生成报告；绝不修改工作区、不合并、不推送。
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

COMMON_DIR="$(git rev-parse --git-common-dir)"
case "$COMMON_DIR" in
  /*) ;;
  *) COMMON_DIR="$REPO_ROOT/$COMMON_DIR" ;;
esac
STATE_DIR="$COMMON_DIR/upstream-watch"
MARK_FILE="$STATE_DIR/last-reviewed"
mkdir -p "$STATE_DIR"

git fetch upstream --quiet
UPSTREAM_SHA="$(git rev-parse upstream/main)"

if [[ "${1:-}" == "--mark" ]]; then
  printf '%s\n' "$UPSTREAM_SHA" > "$MARK_FILE"
  echo "MARKED $UPSTREAM_SHA"
  exit 0
fi

if [[ -f "$MARK_FILE" ]]; then
  MARK_SHA="$(tr -d '[:space:]' < "$MARK_FILE")"
else
  MARK_SHA="$(git merge-base HEAD upstream/main)"
fi

if [[ "$UPSTREAM_SHA" == "$MARK_SHA" ]]; then
  echo "NO_UPDATE $UPSTREAM_SHA"
  exit 0
fi

REPORT_PATH="$STATE_DIR/report-$(date +%Y%m%d-%H%M).md"
CHANGED_FILES="$(git diff --name-only "$MARK_SHA" upstream/main)"

PROTECTED_PATTERNS=(
  "STV/Views/RootTabView.swift"
  "STV/Library/HGAccountSync.swift"
  "STV/Providers/Hongguo/HGAccountCloud.swift"
  "STV/Providers/Hongguo/HGAccountQR.swift"
  "STV/Views/HGAccountSyncView.swift"
  "STVTests/HGAccountSyncTests.swift"
  "STV/Library/LibraryStore.swift"
  "STV/Playback/PlaybackCoordinator.swift"
  "STV/Views/DramaDetailView.swift"
  "STV/Views/HomeView.swift"
  "STV/Views/ProfileView.swift"
  "STV/Views/SharedViews.swift"
  "STV/Views/VerticalPlayerView.swift"
  "STV/Plugins/PluginCF.swift"
  "STV/Plugins/PluginManifest.swift"
  "STV/Plugins/PluginNet.swift"
  "STV/Plugins/PluginProviders.swift"
  "STV/Plugins/PluginRuntime.swift"
  "STV/Plugins/PluginStore.swift"
  "STV/Views/PluginViews.swift"
  "STV/Manga/MangaViews.swift"
  "STVTests/PluginTests.swift"
)

emit_group() {
  local title="$1"
  local pattern="$2"
  local matches
  matches="$(printf '%s\n' "$CHANGED_FILES" | grep -E "$pattern" || true)"
  echo "### $title"
  if [[ -z "$matches" ]]; then
    echo "- （无改动）"
  else
    while IFS= read -r f; do
      [[ -z "$f" ]] && continue
      local tag=""
      for p in "${PROTECTED_PATTERNS[@]}"; do
        if [[ "$f" == "$p" ]]; then
          tag=" **[受保护定制项，需人工合并]**"
          break
        fi
      done
      echo "- \`$f\`$tag"
    done <<< "$matches"
  fi
  echo ""
}

{
  echo "# 上游更新巡检报告 ($(date '+%Y-%m-%d %H:%M'))"
  echo ""
  echo "- 基线提交：\`$MARK_SHA\`"
  echo "- 上游最新：\`$UPSTREAM_SHA\`"
  echo "- 新增提交数：$(git rev-list --count "$MARK_SHA..upstream/main")"
  echo ""
  echo "## 提交列表（不含合并提交）"
  echo '```'
  git log --oneline --no-merges "$MARK_SHA..upstream/main"
  echo '```'
  echo ""
  echo "## 变更统计（git diff --stat）"
  echo '```'
  git diff --stat "$MARK_SHA" upstream/main
  echo '```'
  echo ""
  echo "## 受保护定制项碰撞检查（对照 AGENTS.md 第 2 节）"
  hit_any=0
  for p in "${PROTECTED_PATTERNS[@]}"; do
    if printf '%s\n' "$CHANGED_FILES" | grep -qxF "$p"; then
      echo "- \`$p\` — 受保护定制项，需人工合并"
      hit_any=1
    fi
  done
  if [[ "$hit_any" -eq 0 ]]; then
    echo "- 本次上游改动未涉及受保护定制文件。"
  fi
  echo ""
  echo "## 按重点目录分组"
  echo ""
  emit_group "configs/hongguo-protocol.json" '^configs/hongguo-protocol\.json$'
  if printf '%s\n' "$CHANGED_FILES" | grep -qxF "configs/hongguo-protocol.json"; then
    echo '```diff'
    git diff "$MARK_SHA" upstream/main -- configs/hongguo-protocol.json
    echo '```'
    echo ""
  fi
  emit_group "STV/Providers/Hongguo/" '^STV/Providers/Hongguo/'
  emit_group "STV/Music/" '^STV/Music/'
  emit_group "STV/Playback/" '^STV/Playback/'
  emit_group "STV/Views/VerticalPlayerView.swift" '^STV/Views/VerticalPlayerView\.swift$'
  emit_group "STV/Plugins/" '^STV/Plugins/'
  echo "> 报告已保存至：$REPORT_PATH"
  echo "> 审阅完毕后可运行：\`bash scripts/upstream-watch.sh --mark\`"
} | tee "$REPORT_PATH"
