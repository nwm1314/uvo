#!/usr/bin/env bash
set -euo pipefail

# UVO 快速安装器
# 用法: curl -fsSL https://你的域名/install.sh | sudo bash -s -- [uvo参数]

UVO_REPO="nwm1314/uvo"
UVO_BRANCH="main"
UVO_RAW_URL="https://raw.githubusercontent.com/${UVO_REPO}/${UVO_BRANCH}/uvo.sh"

RED='\033[0;31m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
RESET='\033[0m'

echo -e "${CYAN}[UVO Installer]${RESET} 正在下载 uvo.sh ..."

# 下载脚本到临时文件
TMP_SCRIPT=$(mktemp /tmp/uvo-XXXXXX.sh)
trap "rm -f '$TMP_SCRIPT'" EXIT

if command -v curl &>/dev/null; then
    curl -fsSL "$UVO_RAW_URL" -o "$TMP_SCRIPT"
elif command -v wget &>/dev/null; then
    wget -qO "$TMP_SCRIPT" "$UVO_RAW_URL"
else
    echo -e "${RED}[ERROR]${RESET} 需要 curl 或 wget" >&2
    exit 1
fi

# 验证下载
if [[ ! -s "$TMP_SCRIPT" ]]; then
    echo -e "${RED}[ERROR]${RESET} 下载失败，请检查网络或仓库地址" >&2
    exit 1
fi

chmod +x "$TMP_SCRIPT"

echo -e "${GREEN}[OK]${RESET} 下载完成，启动 UVO ..."
echo ""

# 执行 uvo.sh 并传递所有参数
exec bash "$TMP_SCRIPT" "$@"
