#!/usr/bin/env bash
#=============================================================================
#  UVO - Universal VPS Orchestrator
#  一键服务器初始化、安全加固、容器部署、Cloudflare DNS 联动
#  兼容: Ubuntu/Debian/CentOS Stream/Rocky Linux/AlmaLinux
#=============================================================================
set -euo pipefail

readonly UVO_VERSION="1.0.0"
readonly UVO_SCRIPT_NAME="$(basename "$0")"
readonly UVO_LOG_FILE="/var/log/uvo-$(date +%Y%m%d-%H%M%S).log"

#-----------------------------------------------------------------------------
# 颜色与样式定义
#-----------------------------------------------------------------------------
readonly C_RED='\033[0;31m'
readonly C_GREEN='\033[0;32m'
readonly C_YELLOW='\033[0;33m'
readonly C_BLUE='\033[0;34m'
readonly C_MAGENTA='\033[0;35m'
readonly C_CYAN='\033[0;36m'
readonly C_WHITE='\033[1;37m'
readonly C_BOLD='\033[1m'
readonly C_DIM='\033[2m'
readonly C_RESET='\033[0m'

#-----------------------------------------------------------------------------
# 全局状态变量
#-----------------------------------------------------------------------------
declare -A UVO_STATE=(
    [os_id]=""
    [os_version]=""
    [os_codename]=""
    [pkg_manager]=""
    [ssh_port]=""
    [bbr_status]=""
    [docker_version]=""
    [nginx_status]=""
    [cf_result]=""
    [public_ip]=""
    [firewall_type]=""
)

#=============================================================================
# 日志与输出函数
#=============================================================================
_log_to_file() {
    local level="$1"
    shift
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $*" >> "$UVO_LOG_FILE" 2>/dev/null || true
}

info() {
    echo -e "${C_CYAN}[INFO]${C_RESET} $*"
    _log_to_file "INFO" "$*"
}

success() {
    echo -e "${C_GREEN}[OK]${C_RESET} $*"
    _log_to_file "OK" "$*"
}

warn() {
    echo -e "${C_YELLOW}[WARN]${C_RESET} $*" >&2
    _log_to_file "WARN" "$*"
}

error() {
    echo -e "${C_RED}[ERROR]${C_RESET} $*" >&2
    _log_to_file "ERROR" "$*"
}

fatal() {
    echo -e "${C_RED}${C_BOLD}[FATAL]${C_RESET} $*" >&2
    _log_to_file "FATAL" "$*"
    exit 1
}

section() {
    echo ""
    echo -e "${C_BOLD}${C_BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}"
    echo -e "${C_BOLD}${C_BLUE}  $*${C_RESET}"
    echo -e "${C_BOLD}${C_BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${C_RESET}"
    _log_to_file "SECTION" "$*"
}

step() {
    echo -e "  ${C_MAGENTA}●${C_RESET} $*"
    _log_to_file "STEP" "$*"
}

#-----------------------------------------------------------------------------
# 检查是否为 root 用户
#-----------------------------------------------------------------------------
check_root() {
    if [[ $EUID -ne 0 ]]; then
        fatal "此脚本必须以 root 用户运行。请使用: sudo $UVO_SCRIPT_NAME $*"
    fi
}

#-----------------------------------------------------------------------------
# 命令存在性检查
#-----------------------------------------------------------------------------
cmd_exists() {
    command -v "$1" &>/dev/null
}

#-----------------------------------------------------------------------------
# 交互式输入提示 (带默认值)
#-----------------------------------------------------------------------------
prompt_value() {
    local prompt_text="$1"
    local default_value="${2:-}"
    local result=""

    if [[ -n "$default_value" ]]; then
        read -rp "$(echo -e "${C_CYAN}?${C_RESET} ${C_WHITE}${prompt_text}${C_RESET} [${C_DIM}${default_value}${C_RESET}]: ")" result
        echo "${result:-$default_value}"
    else
        while true; do
            read -rp "$(echo -e "${C_CYAN}?${C_RESET} ${C_WHITE}${prompt_text}${C_RESET}: ")" result
            [[ -n "$result" ]] && break
            echo -e "  ${C_RED}此项不能为空，请重新输入${C_RESET}" >&2
        done
        echo "$result"
    fi
}

prompt_yes_no() {
    local prompt_text="$1"
    local default_value="${2:-y}"
    local result=""

    if [[ "$default_value" == "y" ]]; then
        read -rp "$(echo -e "${C_CYAN}?${C_RESET} ${C_WHITE}${prompt_text}${C_RESET} [${C_DIM}Y/n${C_RESET}]: ")" result
        [[ -z "$result" ]] && result="y"
    else
        read -rp "$(echo -e "${C_CYAN}?${C_RESET} ${C_WHITE}${prompt_text}${C_RESET} [${C_DIM}y/N${C_RESET}]: ")" result
        [[ -z "$result" ]] && result="n"
    fi
    [[ "$result" =~ ^[Yy] ]]
}

#=============================================================================
# 参数解析
#=============================================================================
ARG_SSH_PORT=""
ARG_CF_TOKEN=""
ARG_CF_ZONE_ID=""
ARG_CF_DOMAIN=""
ARG_SKIP_CF="false"
ARG_SKIP_HARDENING="false"
ARG_SKIP_DOCKER="false"
ARG_SKIP_NGINX="false"
ARG_MIRROR_CN="false"

show_help() {
    cat <<'EOF'
 __    __   ______   __  __   ______
|  |  |  | /  __  \ |  \/  | |  ___|
|  |  |  ||  |  |  || \  / | |  |_
|  |/\|  ||  |  |  || |\/| | |   _|
|        ||  `--'  || |  | | |  |___
 \__/\__/  \______/ |_|  |_| |______|

Universal VPS Orchestrator v1.0.0

用法:
  sudo ./uvo.sh [选项]

选项:
  --ssh-port PORT        指定 SSH 端口 (5位数字, 留空则交互输入或自动生成)
  --cf-token TOKEN       Cloudflare API Token
  --cf-zone-id ZONE_ID   Cloudflare Zone ID
  --cf-domain DOMAIN     要配置的域名 (如 api.example.com)
  --skip-cf              跳过 Cloudflare DNS 配置
  --skip-hardening       跳过安全加固步骤
  --skip-docker          跳过 Docker 安装
  --skip-nginx           跳过 Nginx 安装
  --mirror-cn            使用中国大陆镜像源加速
  --help                 显示此帮助信息

示例:
  sudo ./uvo.sh
  sudo ./uvo.sh --ssh-port 23456 --cf-token xxx --cf-zone-id yyy --cf-domain api.example.com
  sudo ./uvo.sh --skip-cf --mirror-cn

EOF
    exit 0
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ssh-port)
                ARG_SSH_PORT="$2"; shift 2 ;;
            --cf-token)
                ARG_CF_TOKEN="$2"; shift 2 ;;
            --cf-zone-id)
                ARG_CF_ZONE_ID="$2"; shift 2 ;;
            --cf-domain)
                ARG_CF_DOMAIN="$2"; shift 2 ;;
            --skip-cf)
                ARG_SKIP_CF="true"; shift ;;
            --skip-hardening)
                ARG_SKIP_HARDENING="true"; shift ;;
            --skip-docker)
                ARG_SKIP_DOCKER="true"; shift ;;
            --skip-nginx)
                ARG_SKIP_NGINX="true"; shift ;;
            --mirror-cn)
                ARG_MIRROR_CN="true"; shift ;;
            --help|-h)
                show_help ;;
            *)
                fatal "未知参数: $1\n使用 --help 查看帮助" ;;
        esac
    done
}

#=============================================================================
# 模块 1: 多系统智能适配层
#=============================================================================
detect_os() {
    section "模块 1/6: 系统识别与适配"

    if [[ ! -f /etc/os-release ]]; then
        fatal "无法找到 /etc/os-release，不支持此系统"
    fi

    # shellcheck source=/dev/null
    source /etc/os-release

    local os_id="${ID:-unknown}"
    local os_version="${VERSION_ID:-0}"
    local os_codename="${VERSION_CODENAME:-}"
    local pretty_name="${PRETTY_NAME:-$os_id $os_version}"

    UVO_STATE[os_id]="$os_id"
    UVO_STATE[os_version]="$os_version"

    step "检测到系统: ${C_WHITE}${pretty_name}${C_RESET}"

    case "$os_id" in
        ubuntu)
            UVO_STATE[pkg_manager]="apt"
            [[ -z "$os_codename" ]] && os_codename=$(lsb_release -cs 2>/dev/null || echo "")
            local ver_major="${os_version%%.*}"
            if [[ "$ver_major" -lt 22 ]]; then
                fatal "Ubuntu 版本过低 ($os_version)，最低支持 22.04"
            fi
            success "Ubuntu $os_version ($os_codename) - 适配完成"
            ;;
        debian)
            UVO_STATE[pkg_manager]="apt"
            local ver_major="${os_version%%.*}"
            if [[ "$ver_major" -lt 11 ]]; then
                fatal "Debian 版本过低 ($os_version)，最低支持 11"
            fi
            success "Debian $os_version - 适配完成"
            ;;
        centos|rocky|almalinux)
            UVO_STATE[pkg_manager]="dnf"
            local ver_major="${os_version%%.*}"
            if [[ "$ver_major" -lt 8 ]]; then
                fatal "RHEL 系版本过低 ($os_version)，最低支持 8"
            fi
            success "RHEL 系 $PRETTY_NAME - 适配完成"
            ;;
        *)
            fatal "不支持的发行版: $os_id ($pretty_name)"
            ;;
    esac

    UVO_STATE[os_codename]="$os_codename"
}

#-----------------------------------------------------------------------------
# 包管理器抽象层
#-----------------------------------------------------------------------------
pkg_update() {
    info "更新软件包索引..."
    case "${UVO_STATE[pkg_manager]}" in
        apt)
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -y -qq 2>/dev/null
            ;;
        dnf)
            dnf makecache -y -q 2>/dev/null
            ;;
    esac
    success "软件包索引已更新"
}

pkg_install() {
    local packages=("$@")
    info "安装软件包: ${packages[*]}"
    case "${UVO_STATE[pkg_manager]}" in
        apt)
            apt-get install -y -qq --no-install-recommends "${packages[@]}" 2>/dev/null
            ;;
        dnf)
            dnf install -y -q "${packages[@]}" 2>/dev/null
            ;;
    esac
}

pkg_upgrade() {
    info "升级已安装的软件包..."
    case "${UVO_STATE[pkg_manager]}" in
        apt)
            DEBIAN_FRONTEND=noninteractive apt-get upgrade -y -qq 2>/dev/null
            DEBIAN_FRONTEND=noninteractive apt-get autoremove -y -qq 2>/dev/null
            ;;
        dnf)
            dnf upgrade -y -q 2>/dev/null
            dnf autoremove -y -q 2>/dev/null
            ;;
    esac
    success "系统软件包已升级"
}

#-----------------------------------------------------------------------------
# 配置中国大陆镜像源
#-----------------------------------------------------------------------------
configure_mirror_cn() {
    if [[ "$ARG_MIRROR_CN" != "true" ]]; then
        return 0
    fi

    section "配置中国大陆镜像源"

    case "${UVO_STATE[os_id]}" in
        ubuntu)
            local codename="${UVO_STATE[os_codename]}"
            [[ -z "$codename" ]] && codename=$(lsb_release -cs 2>/dev/null || echo "jammy")
            cp /etc/apt/sources.list /etc/apt/sources.list.bak.$(date +%s) 2>/dev/null || true
            if [[ -d /etc/apt/sources.list.d ]]; then
                cp -r /etc/apt/sources.list.d /etc/apt/sources.list.d.bak.$(date +%s) 2>/dev/null || true
            fi
            cat > /etc/apt/sources.list <<MIRROR_EOF
deb https://mirrors.aliyun.com/ubuntu/ ${codename} main restricted universe multiverse
deb https://mirrors.aliyun.com/ubuntu/ ${codename}-updates main restricted universe multiverse
deb https://mirrors.aliyun.com/ubuntu/ ${codename}-backports main restricted universe multiverse
deb https://mirrors.aliyun.com/ubuntu/ ${codename}-security main restricted universe multiverse
MIRROR_EOF
            success "Ubuntu 阿里云镜像源已配置"
            ;;
        debian)
            local codename="${UVO_STATE[os_codename]}"
            [[ -z "$codename" ]] && codename="bookworm"
            cp /etc/apt/sources.list /etc/apt/sources.list.bak.$(date +%s) 2>/dev/null || true
            cat > /etc/apt/sources.list <<MIRROR_EOF
deb https://mirrors.aliyun.com/debian/ ${codename} main contrib non-free non-free-firmware
deb https://mirrors.aliyun.com/debian/ ${codename}-updates main contrib non-free non-free-firmware
deb https://mirrors.aliyun.com/debian/ ${codename}-backports main contrib non-free non-free-firmware
deb https://mirrors.aliyun.com/debian-security ${codename}-security main contrib non-free non-free-firmware
MIRROR_EOF
            success "Debian 阿里云镜像源已配置"
            ;;
        centos|rocky|almalinux)
            local ver_major="${UVO_STATE[os_version]%%.*}"
            local repo_name="${UVO_STATE[os_id]}"
            if [[ "$repo_name" == "centos" ]]; then
                repo_name="centos"
            fi
            mkdir -p /etc/yum.repos.d/backup.$(date +%s)
            cp /etc/yum.repos.d/*.repo /etc/yum.repos.d/backup.$(date +%s)/ 2>/dev/null || true
            sed -i.bak -e 's|^mirrorlist=|#mirrorlist=|g' \
                       -e 's|^#baseurl=https://dl.rockylinux.org|baseurl=https://mirrors.aliyun.com|g' \
                       /etc/yum.repos.d/*.repo 2>/dev/null || true
            success "RHEL 系阿里云镜像源已配置"
            ;;
    esac
}

#=============================================================================
# 模块 2: 安全加固与内核调优
#=============================================================================
generate_ssh_port() {
    # 生成 5 位数随机端口 (10000-65535)
    echo $(( RANDOM % 55536 + 10000 ))
}

configure_ssh() {
    section "模块 2/6: SSH 安全加固"

    local ssh_port="${ARG_SSH_PORT}"

    # 如果未指定端口，生成随机端口
    if [[ -z "$ssh_port" ]]; then
        ssh_port=$(generate_ssh_port)
        step "自动生成 SSH 端口: ${C_WHITE}${ssh_port}${C_RESET}"
    fi

    # 验证端口范围
    if [[ ! "$ssh_port" =~ ^[0-9]+$ ]] || [[ "$ssh_port" -lt 1024 ]] || [[ "$ssh_port" -gt 65535 ]]; then
        fatal "SSH 端口无效: $ssh_port (必须为 1024-65535)"
    fi

    UVO_STATE[ssh_port]="$ssh_port"

    # 备份原配置
    local backup_file="/etc/ssh/sshd_config.bak.$(date +%s)"
    cp /etc/ssh/sshd_config "$backup_file"
    step "已备份 SSH 配置: ${backup_file}"

    # 确保有 HostKey
    for key_type in ed25519 rsa; do
        local key_file="/etc/ssh/ssh_host_${key_type}_key"
        if [[ ! -f "$key_file" ]]; then
            ssh-keygen -t "$key_type" -f "$key_file" -N "" -q 2>/dev/null || true
        fi
    done

    # 写入加固后的 SSH 配置
    cat > /etc/ssh/sshd_config <<SSH_EOF
# UVO Hardened SSH Configuration
# Generated: $(date -u '+%Y-%m-%d %H:%M:%S UTC')

Port ${ssh_port}
AddressFamily any
ListenAddress 0.0.0.0
ListenAddress ::

HostKey /etc/ssh/ssh_host_ed25519_key
HostKey /etc/ssh/ssh_host_rsa_key

KexAlgorithms sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,diffie-hellman-group16-sha512,diffie-hellman-group18-sha512
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com
MACs hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com

SyslogFacility AUTH
LogLevel INFO

LoginGraceTime 30
MaxAuthTries 3
MaxSessions 5
MaxStartups 10:30:60

PubkeyAuthentication yes
AuthorizedKeysFile .ssh/authorized_keys

PasswordAuthentication no
PermitEmptyPasswords no
ChallengeResponseAuthentication no
UsePAM yes

PermitRootLogin prohibit-password
X11Forwarding no
AllowTcpForwarding no
AllowAgentForwarding no
PermitTunnel no

ClientAliveInterval 300
ClientAliveCountMax 2
TCPKeepAlive yes

Subsystem sftp /usr/lib/openssh/sftp-server -f AUTHPRIV -l INFO
SSH_EOF

    # 确保 .ssh 目录存在并设置权限
    mkdir -p /root/.ssh
    chmod 700 /root/.ssh
    touch /root/.ssh/authorized_keys
    chmod 600 /root/.ssh/authorized_keys

    # 验证配置语法
    if sshd -t -f /etc/ssh/sshd_config 2>/dev/null; then
        success "SSH 配置语法验证通过"
    else
        warn "SSH 配置语法有警告，已保留原配置"
        cp "$backup_file" /etc/ssh/sshd_config
        UVO_STATE[ssh_port]="原端口"
        return 1
    fi

    # 重启 SSH 服务
    if systemctl is-active --quiet sshd 2>/dev/null || systemctl is-active --quiet ssh 2>/dev/null; then
        if systemctl restart sshd 2>/dev/null; then
            systemctl restart sshd
        elif systemctl restart ssh 2>/dev/null; then
            systemctl restart ssh
        fi
        success "SSH 服务已重启，新端口: ${C_WHITE}${ssh_port}${C_RESET}"
    else
        systemctl start sshd 2>/dev/null || systemctl start ssh 2>/dev/null || true
        success "SSH 服务已启动，端口: ${C_WHITE}${ssh_port}${C_RESET}"
    fi

    # 如果端口改变了，更新 firewalld/ufw 的 SSH 服务定义
    if [[ "$ssh_port" != "22" ]]; then
        info "非标准 SSH 端口，将通过防火墙放行..."
    fi
}

configure_firewall() {
    section "配置防火墙"

    case "${UVO_STATE[os_id]}" in
        ubuntu|debian)
            UVO_STATE[firewall_type]="ufw"
            configure_ufw
            ;;
        centos|rocky|almalinux)
            UVO_STATE[firewall_type]="firewalld"
            configure_firewalld
            ;;
    esac
}

configure_ufw() {
    step "使用 UFW 防火墙..."

    # 安装 ufw (通常已预装)
    pkg_install ufw 2>/dev/null || true

    # 先重置规则确保幂等性
    ufw --force reset >/dev/null 2>&1

    # 设置默认策略
    ufw default deny incoming >/dev/null 2>&1
    ufw default allow outgoing >/dev/null 2>&1

    # 放行 SSH 端口
    ufw allow "${UVO_STATE[ssh_port]}/tcp" comment 'SSH' >/dev/null 2>&1

    # 放行 HTTP/HTTPS
    ufw allow 80/tcp comment 'HTTP' >/dev/null 2>&1
    ufw allow 443/tcp comment 'HTTPS' >/dev/null 2>&1

    # 启用防火墙
    ufw --force enable >/dev/null 2>&1

    success "UFW 防火墙已配置: 放行 ${UVO_STATE[ssh_port]}/tcp, 80/tcp, 443/tcp"
}

configure_firewalld() {
    step "使用 firewalld 防火墙..."

    # 安装并启动 firewalld
    pkg_install firewalld 2>/dev/null || true
    systemctl enable firewalld >/dev/null 2>&1
    systemctl start firewalld >/dev/null 2>&1

    # 设置默认区域
    firewall-cmd --set-default-zone=public >/dev/null 2>&1

    # 移除默认的 SSH 服务 (如果存在)
    firewall-cmd --permanent --remove-service=ssh >/dev/null 2>&1 || true

    # 放行自定义 SSH 端口
    firewall-cmd --permanent --add-port="${UVO_STATE[ssh_port]}/tcp" >/dev/null 2>&1

    # 放行 HTTP/HTTPS
    firewall-cmd --permanent --add-service=http >/dev/null 2>&1
    firewall-cmd --permanent --add-service=https >/dev/null 2>&1

    # 重载规则
    firewall-cmd --reload >/dev/null 2>&1

    success "firewalld 已配置: 放行 ${UVO_STATE[ssh_port]}/tcp, 80/tcp, 443/tcp"
}

#-----------------------------------------------------------------------------
# 内核网络调优
#-----------------------------------------------------------------------------
configure_kernel_tuning() {
    section "内核网络调优"

    # 启用 BBR
    configure_bbr

    # Sysctl 参数优化
    configure_sysctl

    # 设置 ulimit
    configure_ulimit
}

configure_bbr() {
    step "检测并启用 BBR 拥塞控制..."

    # 检查内核版本是否支持 BBR (>= 4.9)
    local kernel_major kernel_minor
    kernel_major=$(uname -r | cut -d. -f1)
    kernel_minor=$(uname -r | cut -d. -f2)

    if [[ "$kernel_major" -lt 4 ]] || { [[ "$kernel_major" -eq 4 ]] && [[ "$kernel_minor" -lt 9 ]]; }; then
        warn "内核版本 $(uname -r) 过低，不支持 BBR (需要 >= 4.9)"
        UVO_STATE[bbr_status]="不支持"
        return 0
    fi

    # 检查 BBR 是否已启用
    local current_cc
    current_cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "unknown")

    if [[ "$current_cc" == "bbr" ]]; then
        success "BBR 已处于启用状态"
        UVO_STATE[bbr_status]="已启用"
        return 0
    fi

    # 加载 bbr 模块
    modprobe tcp_bbr 2>/dev/null || true

    # 写入 BBR 配置
    local bbr_conf="/etc/sysctl.d/99-uvo-bbr.conf"
    cat > "$bbr_conf" <<BBR_EOF
# UVO BBR Configuration
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
BBR_EOF

    # 应用配置
    sysctl --system >/dev/null 2>&1

    # 验证
    current_cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "unknown")
    if [[ "$current_cc" == "bbr" ]]; then
        success "BBR 拥塞控制已成功启用"
        UVO_STATE[bbr_status]="已启用"
    else
        warn "BBR 启用可能需要重启生效 (当前: $current_cc)"
        UVO_STATE[bbr_status]="待重启生效"
    fi
}

configure_sysctl() {
    step "优化内核网络参数..."

    local sysctl_conf="/etc/sysctl.d/99-uvo-tuning.conf"
    cat > "$sysctl_conf" <<SYSCTL_EOF
# UVO Kernel Network Tuning
# Generated: $(date -u '+%Y-%m-%d %H:%M:%S UTC')

# --- TCP 基础优化 ---
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1

# --- TCP 缓冲区与窗口调优 ---
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576
net.ipv4.tcp_rmem = 4096 1048576 16777216
net.ipv4.tcp_wmem = 4096 1048576 16777216
net.ipv4.tcp_window_scaling = 1
net.ipv4.tcp_timestamps = 1

# --- TIME_WAIT 优化 ---
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_max_tw_buckets = 20000

# --- 连接队列优化 ---
net.core.somaxconn = 65535
net.core.netdev_max_backlog = 65535
net.ipv4.tcp_max_syn_backlog = 65535
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_syn_retries = 2
net.ipv4.tcp_synack_retries = 2

# --- Keepalive 优化 ---
net.ipv4.tcp_keepalive_time = 600
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5

# --- 端口范围 ---
net.ipv4.ip_local_port_range = 1024 65535

# --- 文件句柄上限 ---
fs.file-max = 1048576
fs.nr_open = 1048576
fs.inotify.max_user_watches = 524288
fs.inotify.max_user_instances = 1024

# --- 虚拟内存 ---
vm.swappiness = 10
vm.dirty_ratio = 30
vm.dirty_background_ratio = 5

# --- 安全加固 ---
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.tcp_rfc1337 = 1

# --- IPv6 安全 ---
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv6.conf.default.accept_source_route = 0

# --- 连接追踪 ---
net.netfilter.nf_conntrack_max = 1048576
net.nf_conntrack_max = 1048576
SYSCTL_EOF

    # 应用 sysctl 参数
    sysctl --system >/dev/null 2>&1
    success "内核网络参数已优化"
}

configure_ulimit() {
    step "配置系统资源限制..."

    local limits_conf="/etc/security/limits.d/99-uvo-limits.conf"
    cat > "$limits_conf" <<LIMITS_EOF
# UVO Resource Limits
* soft nofile 1048576
* hard nofile 1048576
* soft nproc 65535
* hard nproc 65535
* soft memlock unlimited
* hard memlock unlimited
root soft nofile 1048576
root hard nofile 1048576
root soft nproc 65535
root hard nproc 65535
LIMITS_EOF

    # 配置 systemd 默认限制
    if [[ -d /etc/systemd/system.conf.d ]]; then
        mkdir -p /etc/systemd/system.conf.d
    fi
    cat > /etc/systemd/system.conf.d/10-uvo-file-limits.conf <<SYSTEMD_EOF
[Manager]
DefaultLimitNOFILE=1048576
DefaultLimitNPROC=65535
DefaultLimitMEMLOCK=infinity
SYSTEMD_EOF

    # 立即生效当前 shell
    ulimit -n 1048576 2>/dev/null || true

    success "文件描述符和资源限制已优化"
}

#=============================================================================
# 模块 3: Docker 容器生态
#=============================================================================
install_docker() {
    section "模块 3/6: Docker 容器环境"

    # 检查 Docker 是否已安装
    if cmd_exists docker && docker --version &>/dev/null; then
        local current_version
        current_version=$(docker --version | grep -oP '\d+\.\d+\.\d+' | head -1)
        success "Docker 已安装: $current_version"
        UVO_STATE[docker_version]="$current_version"
    else
        step "安装 Docker Engine..."
        install_docker_engine
    fi

    # 确保 Docker 服务运行
    systemctl enable docker >/dev/null 2>&1
    systemctl start docker >/dev/null 2>&1

    # 安装 Docker Compose V2 插件
    install_docker_compose

    # 验证安装
    local docker_ver compose_ver
    docker_ver=$(docker --version 2>/dev/null | grep -oP '\d+\.\d+\.\d+' | head -1 || echo "unknown")
    compose_ver=$(docker compose version 2>/dev/null | grep -oP '\d+\.\d+\.\d+' | head -1 || echo "unknown")

    UVO_STATE[docker_version]="${docker_ver} (Compose: ${compose_ver})"
    success "Docker 生态安装完成: Engine ${docker_ver}, Compose ${compose_ver}"
}

install_docker_engine() {
    case "${UVO_STATE[pkg_manager]}" in
        apt)
            # 移除旧版本
            apt-get remove -y docker docker-engine docker.io containerd runc 2>/dev/null || true

            # 安装依赖
            pkg_install ca-certificates curl gnupg lsb-release

            # 添加 Docker 官方 GPG 密钥
            local keyring_dir="/etc/apt/keyrings"
            mkdir -p "$keyring_dir"

            if [[ "$ARG_MIRROR_CN" == "true" ]]; then
                curl -fsSL https://mirrors.aliyun.com/docker-ce/linux/ubuntu/gpg | gpg --dearmor -o "$keyring_dir/docker.gpg" 2>/dev/null
            else
                curl -fsSL https://download.docker.com/linux/${UVO_STATE[os_id]}/gpg | gpg --dearmor -o "$keyring_dir/docker.gpg" 2>/dev/null
            fi
            chmod a+r "$keyring_dir/docker.gpg"

            # 添加仓库
            local repo_url
            if [[ "$ARG_MIRROR_CN" == "true" ]]; then
                repo_url="https://mirrors.aliyun.com/docker-ce/linux/${UVO_STATE[os_id]}"
            else
                repo_url="https://download.docker.com/linux/${UVO_STATE[os_id]}"
            fi

            local codename="${UVO_STATE[os_codename]}"
            [[ "${UVO_STATE[os_id]}" == "debian" ]] && codename=$(lsb_release -cs 2>/dev/null || echo "bookworm")
            [[ "${UVO_STATE[os_id]}" == "ubuntu" ]] && codename=$(lsb_release -cs 2>/dev/null || echo "jammy")

            echo "deb [arch=$(dpkg --print-architecture) signed-by=$keyring_dir/docker.gpg] $repo_url $codename stable" \
                > /etc/apt/sources.list.d/docker.list

            apt-get update -y -qq 2>/dev/null
            pkg_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
            ;;
        dnf)
            # 移除旧版本
            dnf remove -y docker docker-client docker-client-latest docker-common \
                docker-latest docker-latest-logrotate docker-logrotate docker-engine 2>/dev/null || true

            # 安装依赖
            pkg_install dnf-plugins-core

            # 添加仓库
            local repo_url
            if [[ "$ARG_MIRROR_CN" == "true" ]]; then
                repo_url="https://mirrors.aliyun.com/docker-ce/linux/centos/docker-ce.repo"
            else
                repo_url="https://download.docker.com/linux/centos/docker-ce.repo"
            fi

            dnf config-manager --add-repo "$repo_url" 2>/dev/null

            # 替换为镜像源 (如果使用中国镜像)
            if [[ "$ARG_MIRROR_CN" == "true" ]]; then
                sed -i 's|https://download.docker.com|https://mirrors.aliyun.com/docker-ce|g' /etc/yum.repos.d/docker-ce.repo 2>/dev/null || true
            fi

            pkg_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
            ;;
    esac
}

install_docker_compose() {
    # Docker Compose V2 已作为插件安装，验证即可
    if docker compose version &>/dev/null; then
        step "Docker Compose V2 插件已就绪"
        return 0
    fi

    # 备用方案：单独安装 docker-compose 二进制
    step "单独安装 Docker Compose..."
    local compose_version
    compose_version=$(curl -fsSL https://api.github.com/repos/docker/compose/releases/latest 2>/dev/null | grep '"tag_name"' | grep -oP 'v[\d.]+' || echo "v2.27.0")

    local arch
    arch=$(uname -m)
    case "$arch" in
        x86_64)  arch="x86_64" ;;
        aarch64) arch="aarch64" ;;
        *)       fatal "不支持的架构: $arch" ;;
    esac

    curl -fsSL "https://github.com/docker/compose/releases/download/${compose_version}/docker-compose-linux-${arch}" \
        -o /usr/local/bin/docker-compose 2>/dev/null
    chmod +x /usr/local/bin/docker-compose

    # 创建符号链接让 docker compose 也能用
    mkdir -p /usr/local/lib/docker/cli-plugins
    ln -sf /usr/local/bin/docker-compose /usr/local/lib/docker/cli-plugins/docker-compose 2>/dev/null || true

    success "Docker Compose ${compose_version} 已安装"
}

#=============================================================================
# 模块 4: Nginx 反向代理
#=============================================================================
install_nginx() {
    section "模块 4/6: Nginx 反向代理"

    step "安装 Nginx..."
    pkg_install nginx

    # 启动并设置开机自启
    systemctl enable nginx >/dev/null 2>&1
    systemctl start nginx >/dev/null 2>&1

    success "Nginx 已安装并启动"
    UVO_STATE[nginx_status]="已安装"
}

configure_nginx_reverse_proxy() {
    local domain="${1:-localhost}"
    local upstream_port="${2:-8080}"

    step "生成反向代理配置..."

    # 创建通用反向代理配置片段
    mkdir -p /etc/nginx/conf.d
    mkdir -p /etc/nginx/snippets

    # WebSocket 和代理通用参数片段
    cat > /etc/nginx/snippets/uvo-proxy-params.conf <<'PROXY_EOF'
proxy_http_version 1.1;
proxy_set_header Host $host;
proxy_set_header X-Real-IP $remote_addr;
proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
proxy_set_header X-Forwarded-Proto $scheme;
proxy_set_header X-Forwarded-Host $host;
proxy_set_header X-Forwarded-Port $server_port;

# WebSocket 支持
proxy_set_header Upgrade $http_upgrade;
proxy_set_header Connection $connection_upgrade;

# 超时设置
proxy_connect_timeout 60s;
proxy_send_timeout 60s;
proxy_read_timeout 60s;

# 缓冲设置
proxy_buffering on;
proxy_buffer_size 4k;
proxy_buffers 8 4k;

# 大文件上传限制
client_max_body_size 100m;
client_body_buffer_size 128k;
PROXY_EOF

    # 安全 Header 片段
    cat > /etc/nginx/snippets/uvo-security-headers.conf <<'SECURITY_EOF'
# Security Headers
add_header X-Frame-Options "SAMEORIGIN" always;
add_header X-Content-Type-Options "nosniff" always;
add_header X-XSS-Protection "1; mode=block" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
add_header Content-Security-Policy "default-src 'self' http: https: ws: wss: data: blob: 'unsafe-inline'; frame-ancestors 'self';" always;
add_header Permissions-Policy "interest-cohort=()" always;

# Hide server version
server_tokens off;
SECURITY_EOF

    # 主站点配置
    cat > /etc/nginx/conf.d/uvo-site.conf <<NGINX_EOF
# UVO Auto-generated Nginx Configuration
# Generated: $(date -u '+%Y-%m-%d %H:%M:%S UTC')

# WebSocket upgrade map
map \$http_upgrade \$connection_upgrade {
    default upgrade;
    ''      close;
}

# HTTP -> HTTPS 重定向 (启用 SSL 后取消注释)
# server {
#     listen 80;
#     listen [::]:80;
#     server_name ${domain};
#     return 301 https://\$server_name\$request_uri;
# }

server {
    listen 80;
    listen [::]:80;
    server_name ${domain};

    # 安全 Header
    include /etc/nginx/snippets/uvo-security-headers.conf;

    # 访问日志
    access_log /var/log/nginx/uvo-access.log;
    error_log  /var/log/nginx/uvo-error.log;

    # Gzip 压缩
    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 6;
    gzip_min_length 1000;
    gzip_types text/plain text/css application/json application/javascript text/xml application/xml application/xml+rss text/javascript image/svg+xml;

    # 静态文件缓存
    location ~* \.(jpg|jpeg|png|gif|ico|css|js|woff2|woff|ttf|svg)$ {
        proxy_pass http://127.0.0.1:${upstream_port};
        expires 7d;
        add_header Cache-Control "public, immutable";
        include /etc/nginx/snippets/uvo-proxy-params.conf;
    }

    # 反向代理到后端
    location / {
        proxy_pass http://127.0.0.1:${upstream_port};
        include /etc/nginx/snippets/uvo-proxy-params.conf;
    }

    # 健康检查端点
    location /health {
        access_log off;
        return 200 'UVO OK';
        add_header Content-Type text/plain;
    }
}
NGINX_EOF

    # 移除默认配置 (如果存在)
    rm -f /etc/nginx/sites-enabled/default 2>/dev/null || true
    rm -f /etc/nginx/conf.d/default.conf 2>/dev/null || true

    # 测试配置
    if nginx -t 2>/dev/null; then
        systemctl reload nginx 2>/dev/null || systemctl restart nginx 2>/dev/null
        success "Nginx 反向代理配置已生效"
    else
        error "Nginx 配置测试失败"
        nginx -t
        return 1
    fi
}

#=============================================================================
# 模块 5: 默认站点部署
#=============================================================================
deploy_default_site() {
    section "模块 5/6: 默认站点部署"

    step "通过 Docker Compose 启动默认 Web 服务..."

    local compose_dir="/opt/uvo-site"
    mkdir -p "$compose_dir/html"

    # 创建一个漂亮的欢迎页面
    cat > "$compose_dir/html/index.html" <<'HTML_EOF'
<!DOCTYPE html>
<html lang="zh-CN">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>UVO - Server Ready</title>
    <style>
        * { margin: 0; padding: 0; box-sizing: border-box; }
        body {
            font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
            background: linear-gradient(135deg, #0c0c1d 0%, #1a1a3e 50%, #2d1b69 100%);
            min-height: 100vh;
            display: flex;
            align-items: center;
            justify-content: center;
            color: #fff;
            overflow: hidden;
        }
        .container {
            text-align: center;
            z-index: 10;
            animation: fadeInUp 1s ease-out;
        }
        @keyframes fadeInUp {
            from { opacity: 0; transform: translateY(30px); }
            to { opacity: 1; transform: translateY(0); }
        }
        .logo {
            font-size: 4rem;
            margin-bottom: 1rem;
            text-shadow: 0 0 40px rgba(99, 102, 241, 0.5);
        }
        h1 {
            font-size: 2.5rem;
            font-weight: 700;
            margin-bottom: 0.5rem;
            background: linear-gradient(90deg, #818cf8, #a78bfa, #c084fc);
            -webkit-background-clip: text;
            -webkit-text-fill-color: transparent;
            background-clip: text;
        }
        .subtitle {
            font-size: 1.1rem;
            color: #94a3b8;
            margin-bottom: 2rem;
        }
        .status-card {
            background: rgba(255,255,255,0.05);
            backdrop-filter: blur(10px);
            border: 1px solid rgba(255,255,255,0.1);
            border-radius: 16px;
            padding: 2rem;
            max-width: 500px;
            margin: 0 auto;
        }
        .status-item {
            display: flex;
            align-items: center;
            justify-content: space-between;
            padding: 0.75rem 0;
            border-bottom: 1px solid rgba(255,255,255,0.05);
        }
        .status-item:last-child { border-bottom: none; }
        .status-label { color: #94a3b8; }
        .status-value {
            color: #4ade80;
            font-weight: 600;
            display: flex;
            align-items: center;
            gap: 0.5rem;
        }
        .dot {
            width: 8px;
            height: 8px;
            background: #4ade80;
            border-radius: 50%;
            animation: pulse 2s infinite;
        }
        @keyframes pulse {
            0%, 100% { opacity: 1; }
            50% { opacity: 0.5; }
        }
        .footer {
            margin-top: 2rem;
            color: #475569;
            font-size: 0.85rem;
        }
        .particles {
            position: fixed;
            top: 0; left: 0;
            width: 100%; height: 100%;
            pointer-events: none;
            z-index: 1;
        }
        .particle {
            position: absolute;
            width: 4px;
            height: 4px;
            background: rgba(139, 92, 246, 0.3);
            border-radius: 50%;
            animation: float 15s infinite;
        }
        @keyframes float {
            0%, 100% { transform: translateY(0) translateX(0); opacity: 0; }
            25% { opacity: 1; }
            75% { opacity: 1; }
            100% { transform: translateY(-100vh) translateX(100px); opacity: 0; }
        }
    </style>
</head>
<body>
    <div class="particles" id="particles"></div>
    <div class="container">
        <div class="logo">🚀</div>
        <h1>Server is Ready</h1>
        <p class="subtitle">Universal VPS Orchestrator has configured your server</p>
        <div class="status-card">
            <div class="status-item">
                <span class="status-label">Status</span>
                <span class="status-value"><span class="dot"></span> Running</span>
            </div>
            <div class="status-item">
                <span class="status-label">Docker</span>
                <span class="status-value">Active</span>
            </div>
            <div class="status-item">
                <span class="status-label">Nginx</span>
                <span class="status-value">Proxy Ready</span>
            </div>
            <div class="status-item">
                <span class="status-label">Security</span>
                <span class="status-value">Hardened</span>
            </div>
        </div>
        <p class="footer">Deployed by UVO v1.0.0 &middot; Ready for your application</p>
    </div>
    <script>
        const container = document.getElementById('particles');
        for (let i = 0; i < 20; i++) {
            const p = document.createElement('div');
            p.className = 'particle';
            p.style.left = Math.random() * 100 + '%';
            p.style.top = Math.random() * 100 + '%';
            p.style.animationDelay = Math.random() * 15 + 's';
            p.style.animationDuration = 15 + Math.random() * 10 + 's';
            container.appendChild(p);
        }
    </script>
</body>
</html>
HTML_EOF

    # 创建 Nginx 配置用于静态服务 (端口 8888)
    cat > "$compose_dir/nginx-default.conf" <<'NGINX_DEFAULT_EOF'
server {
    listen 80;
    server_name _;
    root /usr/share/nginx/html;
    index index.html;

    location / {
        try_files $uri $uri/ /index.html;
    }
}
NGINX_DEFAULT_EOF

    # 创建 Docker Compose 文件
    cat > "$compose_dir/docker-compose.yml" <<'COMPOSE_EOF'
version: "3.9"

services:
  uvo-welcome:
    image: nginx:alpine
    container_name: uvo-welcome
    restart: unless-stopped
    ports:
      - "127.0.0.1:8080:80"
    volumes:
      - ./html:/usr/share/nginx/html:ro
    healthcheck:
      test: ["CMD", "wget", "--no-verbose", "--tries=1", "--spider", "http://localhost:80/"]
      interval: 30s
      timeout: 5s
      retries: 3
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
COMPOSE_EOF

    # 拉取镜像并启动
    cd "$compose_dir"
    docker compose pull 2>/dev/null
    docker compose up -d --force-recreate 2>/dev/null
    cd - >/dev/null

    # 等待容器健康
    local retries=10
    while [[ $retries -gt 0 ]]; do
        if curl -sf http://127.0.0.1:8080/ >/dev/null 2>&1; then
            break
        fi
        sleep 2
        ((retries--))
    done

    if [[ $retries -gt 0 ]]; then
        success "默认 Web 服务已启动 (127.0.0.1:8080)"
    else
        warn "Web 服务启动可能需要更多时间"
    fi

    # 配置 Nginx 反向代理
    configure_nginx_reverse_proxy "localhost" "8080"
}

#=============================================================================
# 模块 6: Cloudflare DNS 自动化
#=============================================================================
configure_cloudflare() {
    section "模块 6/6: Cloudflare DNS 自动化"

    # 收集 Cloudflare 参数
    local cf_token="${ARG_CF_TOKEN}"
    local cf_zone_id="${ARG_CF_ZONE_ID}"
    local cf_domain="${ARG_CF_DOMAIN}"

    # 如果缺少参数且未跳过，交互式输入
    if [[ "$ARG_SKIP_CF" == "true" ]]; then
        info "已跳过 Cloudflare DNS 配置"
        UVO_STATE[cf_result]="已跳过"
        return 0
    fi

    if [[ -z "$cf_token" ]]; then
        cf_token=$(prompt_value "Cloudflare API Token" "")
        [[ -z "$cf_token" ]] && { warn "未提供 Cloudflare Token，跳过 DNS 配置"; UVO_STATE[cf_result]="已跳过"; return 0; }
    fi

    if [[ -z "$cf_zone_id" ]]; then
        cf_zone_id=$(prompt_value "Cloudflare Zone ID" "")
        [[ -z "$cf_zone_id" ]] && { warn "未提供 Zone ID，跳过 DNS 配置"; UVO_STATE[cf_result]="已跳过"; return 0; }
    fi

    if [[ -z "$cf_domain" ]]; then
        cf_domain=$(prompt_value "域名 (如 api.example.com)" "")
        [[ -z "$cf_domain" ]] && { warn "未提供域名，跳过 DNS 配置"; UVO_STATE[cf_result]="已跳过"; return 0; }
    fi

    # 获取当前公网 IP
    step "获取当前服务器公网 IP..."
    local public_ip=""
    local ip_services=("https://api.ipify.org" "https://ifconfig.me" "https://icanhazip.com" "https://ipecho.net/plain")

    for ip_svc in "${ip_services[@]}"; do
        public_ip=$(curl -4 -fsSL --max-time 10 "$ip_svc" 2>/dev/null | tr -d '[:space:]') && break
    done

    # 如果 IPv4 失败，尝试 IPv6
    if [[ -z "$public_ip" ]]; then
        for ip_svc in "${ip_services[@]}"; do
            public_ip=$(curl -6 -fsSL --max-time 10 "$ip_svc" 2>/dev/null | tr -d '[:space:]') && break
        done
    fi

    if [[ -z "$public_ip" ]]; then
        fatal "无法获取服务器公网 IP"
    fi

    UVO_STATE[public_ip]="$public_ip"
    step "检测到公网 IP: ${C_WHITE}${public_ip}${C_RESET}"

    # 调用 Cloudflare API
    step "查询 Cloudflare DNS 记录..."

    local cf_api="https://api.cloudflare.com/client/v4"
    local record_type="A"

    # 判断 IP 类型
    if [[ "$public_ip" == *:* ]]; then
        record_type="AAAA"
    fi

    # 查询现有记录
    local existing_record_id=""
    local dns_result
    dns_result=$(curl -fsSL \
        -H "Authorization: Bearer ${cf_token}" \
        -H "Content-Type: application/json" \
        "${cf_api}/zones/${cf_zone_id}/dns_records?type=${record_type}&name=${cf_domain}" 2>/dev/null)

    local result_count
    result_count=$(echo "$dns_result" | grep -oP '"count":\s*\K\d+' || echo "0")

    if [[ "$result_count" -gt 0 ]]; then
        existing_record_id=$(echo "$dns_result" | grep -oP '"id":\s*"\K[^"]+' | head -1)
    fi

    if [[ -n "$existing_record_id" ]]; then
        # 更新现有记录
        step "更新现有 DNS 记录: ${cf_domain} -> ${public_ip}"

        local update_result
        update_result=$(curl -fsSL -X PUT \
            -H "Authorization: Bearer ${cf_token}" \
            -H "Content-Type: application/json" \
            -d "{\"type\":\"${record_type}\",\"name\":\"${cf_domain}\",\"content\":\"${public_ip}\",\"ttl\":1,\"proxied\":true}" \
            "${cf_api}/zones/${cf_zone_id}/dns_records/${existing_record_id}" 2>/dev/null)

        if echo "$update_result" | grep -q '"success":true'; then
            success "DNS 记录已更新: ${cf_domain} -> ${public_ip} (Proxied)"
            UVO_STATE[cf_result]="已更新: ${cf_domain} -> ${public_ip}"
        else
            local err_msg
            err_msg=$(echo "$update_result" | grep -oP '"message":\s*"\K[^"]+' || echo "未知错误")
            error "DNS 记录更新失败: $err_msg"
            UVO_STATE[cf_result]="更新失败: $err_msg"
        fi
    else
        # 创建新记录
        step "创建新 DNS 记录: ${cf_domain} -> ${public_ip}"

        local create_result
        create_result=$(curl -fsSL -X POST \
            -H "Authorization: Bearer ${cf_token}" \
            -H "Content-Type: application/json" \
            -d "{\"type\":\"${record_type}\",\"name\":\"${cf_domain}\",\"content\":\"${public_ip}\",\"ttl\":1,\"proxied\":true}" \
            "${cf_api}/zones/${cf_zone_id}/dns_records" 2>/dev/null)

        if echo "$create_result" | grep -q '"success":true'; then
            success "DNS 记录已创建: ${cf_domain} -> ${public_ip} (Proxied)"
            UVO_STATE[cf_result]="已创建: ${cf_domain} -> ${public_ip}"
        else
            local err_msg
            err_msg=$(echo "$create_result" | grep -oP '"message":\s*"\K[^"]+' || echo "未知错误")
            error "DNS 记录创建失败: $err_msg"
            UVO_STATE[cf_result]="创建失败: $err_msg"
        fi
    fi
}

#=============================================================================
# 最终报告
#=============================================================================
generate_report() {
    section "部署完成报告"

    local os_info="${UVO_STATE[os_id]} ${UVO_STATE[os_version]}"
    local ssh_port="${UVO_STATE[ssh_port]:-N/A}"
    local bbr="${UVO_STATE[bbr_status]:-N/A}"
    local docker="${UVO_STATE[docker_version]:-N/A}"
    local nginx="${UVO_STATE[nginx_status]:-N/A}"
    local firewall="${UVO_STATE[firewall_type]:-N/A}"
    local cf_result="${UVO_STATE[cf_result]:-N/A}"
    local public_ip="${UVO_STATE[public_ip]:-N/A}"

    echo ""
    echo -e "${C_BOLD}${C_CYAN}┌─────────────────────────────────────────────────────────────────┐${C_RESET}"
    echo -e "${C_BOLD}${C_CYAN}│${C_RESET}  ${C_BOLD}${C_WHITE}UVO 部署总结报告${C_RESET}                                        ${C_BOLD}${C_CYAN}│${C_RESET}"
    echo -e "${C_BOLD}${C_CYAN}├─────────────────────────────────────────────────────────────────┤${C_RESET}"
    printf "${C_CYAN}│${C_RESET}  %-20s ${C_GREEN}%-45s${C_RESET} ${C_CYAN}│${C_RESET}\n" "操作系统:" "$os_info"
    printf "${C_CYAN}│${C_RESET}  %-20s ${C_YELLOW}%-45s${C_RESET} ${C_CYAN}│${C_RESET}\n" "SSH 端口:" "$ssh_port"
    printf "${C_CYAN}│${C_RESET}  %-20s ${C_GREEN}%-45s${C_RESET} ${C_CYAN}│${C_RESET}\n" "BBR 状态:" "$bbr"
    printf "${C_CYAN}│${C_RESET}  %-20s ${C_GREEN}%-45s${C_RESET} ${C_CYAN}│${C_RESET}\n" "防火墙:" "$firewall"
    printf "${C_CYAN}│${C_RESET}  %-20s ${C_GREEN}%-45s${C_RESET} ${C_CYAN}│${C_RESET}\n" "Docker:" "$docker"
    printf "${C_CYAN}│${C_RESET}  %-20s ${C_GREEN}%-45s${C_RESET} ${C_CYAN}│${C_RESET}\n" "Nginx:" "$nginx"
    printf "${C_CYAN}│${C_RESET}  %-20s ${C_GREEN}%-45s${C_RESET} ${C_CYAN}│${C_RESET}\n" "公网 IP:" "$public_ip"
    printf "${C_CYAN}│${C_RESET}  %-20s ${C_GREEN}%-45s${C_RESET} ${C_CYAN}│${C_RESET}\n" "Cloudflare DNS:" "$cf_result"
    echo -e "${C_BOLD}${C_CYAN}├─────────────────────────────────────────────────────────────────┤${C_RESET}"
    printf "${C_CYAN}│${C_RESET}  %-20s ${C_WHITE}%-45s${C_RESET} ${C_CYAN}│${C_RESET}\n" "日志文件:" "$UVO_LOG_FILE"
    echo -e "${C_BOLD}${C_CYAN}└─────────────────────────────────────────────────────────────────┘${C_RESET}"
    echo ""

    # 安全提示
    if [[ "${UVO_STATE[ssh_port]}" != "N/A" ]] && [[ "${UVO_STATE[ssh_port]}" != "22" ]] && [[ "${UVO_STATE[ssh_port]}" != "原端口" ]]; then
        echo -e "  ${C_YELLOW}${C_BOLD}⚠  重要安全提示:${C_RESET}"
        echo -e "  ${C_YELLOW}   SSH 端口已更改为 ${C_WHITE}${UVO_STATE[ssh_port]}${C_YELLOW}，请使用以下命令连接:${C_RESET}"
        echo -e ""
        echo -e "  ${C_WHITE}   ssh -p ${UVO_STATE[ssh_port]} root@${public_ip}${C_RESET}"
        echo -e ""
        echo -e "  ${C_YELLOW}   请确保已添加公钥到 /root/.ssh/authorized_keys${C_RESET}"
        echo -e "  ${C_YELLOW}   密码登录已禁用，仅支持公钥认证${C_RESET}"
    fi
    echo ""
}

#=============================================================================
# 主流程控制
#=============================================================================
show_banner() {
    echo -e "${C_CYAN}"
    cat <<'BANNER_EOF'
 __    __   ______   __  __   ______
|  |  |  | /  __  \ |  \/  | |  ___|
|  |  |  ||  |  |  || \  / | |  |_
|  |/\|  ||  |  |  || |\/| | |   _|
|        ||  `--'  || |  | | |  |___
 \__/\__/  \______/ |_|  |_| |______|

Universal VPS Orchestrator v1.0.0
BANNER_EOF
    echo -e "${C_RESET}"
}

preflight_checks() {
    step "执行预检查..."

    # 检查 root 权限
    if [[ $EUID -ne 0 ]]; then
        fatal "此脚本必须以 root 用户运行"
    fi

    # 检查系统类型
    if [[ "$(uname -s)" != "Linux" ]]; then
        fatal "此脚本仅支持 Linux 系统"
    fi

    # 检查必要命令
    for cmd in curl grep sed awk; do
        if ! cmd_exists "$cmd"; then
            fatal "缺少必要命令: $cmd"
        fi
    done

    # 创建日志目录
    mkdir -p "$(dirname "$UVO_LOG_FILE")"
    touch "$UVO_LOG_FILE" 2>/dev/null || true

    success "预检查通过"
}

install_base_tools() {
    step "安装基础工具..."
    case "${UVO_STATE[pkg_manager]}" in
        apt)
            pkg_install curl wget vim htop net-tools jq ca-certificates gnupg lsb-release apt-transport-https software-properties-common 2>/dev/null || true
            ;;
        dnf)
            pkg_install curl wget vim htop net-tools jq ca-certificates gnupg2 2>/dev/null || true
            ;;
    esac
    success "基础工具已安装"
}

collect_parameters() {
    section "参数收集"

    # SSH 端口
    if [[ -z "$ARG_SSH_PORT" ]]; then
        if prompt_yes_no "是否自定义 SSH 端口?" "y"; then
            ARG_SSH_PORT=$(prompt_value "请输入 SSH 端口 (1024-65535)" "$(generate_ssh_port)")
        else
            ARG_SSH_PORT=$(generate_ssh_port)
            info "将使用随机端口: $ARG_SSH_PORT"
        fi
    fi

    # Cloudflare 配置
    if [[ "$ARG_SKIP_CF" != "true" ]]; then
        if [[ -z "$ARG_CF_TOKEN" ]] || [[ -z "$ARG_CF_ZONE_ID" ]] || [[ -z "$ARG_CF_DOMAIN" ]]; then
            if prompt_yes_no "是否配置 Cloudflare DNS?" "n"; then
                ARG_CF_TOKEN=$(prompt_value "Cloudflare API Token" "$ARG_CF_TOKEN")
                ARG_CF_ZONE_ID=$(prompt_value "Cloudflare Zone ID" "$ARG_CF_ZONE_ID")
                ARG_CF_DOMAIN=$(prompt_value "域名 (如 api.example.com)" "$ARG_CF_DOMAIN")
            else
                ARG_SKIP_CF="true"
            fi
        fi
    fi

    # 镜像源
    if [[ "$ARG_MIRROR_CN" != "true" ]]; then
        if prompt_yes_no "是否使用中国大陆镜像源加速?" "n"; then
            ARG_MIRROR_CN="true"
        fi
    fi
}

main() {
    # 解析命令行参数
    parse_args "$@"

    # 显示 Banner
    show_banner

    # 预检查
    preflight_checks

    # 收集参数 (如果非完全静默模式)
    local all_params_set=true
    [[ -z "$ARG_SSH_PORT" ]] && all_params_set=false
    if [[ "$ARG_SKIP_CF" != "true" ]]; then
        if [[ -z "$ARG_CF_TOKEN" ]] || [[ -z "$ARG_CF_ZONE_ID" ]] || [[ -z "$ARG_CF_DOMAIN" ]]; then
            all_params_set=false
        fi
    fi

    if [[ "$all_params_set" == "false" ]]; then
        collect_parameters
    fi

    # 确认执行
    echo ""
    if ! prompt_yes_no "确认开始服务器初始化部署?" "y"; then
        info "用户取消操作"
        exit 0
    fi

    #----------------------------------------------------------------------
    # 阶段 1: 系统识别
    #----------------------------------------------------------------------
    detect_os

    #----------------------------------------------------------------------
    # 阶段 2: 软件源更新与基础工具
    #----------------------------------------------------------------------
    section "软件源更新与基础工具"
    configure_mirror_cn
    pkg_update
    pkg_upgrade
    install_base_tools

    #----------------------------------------------------------------------
    # 阶段 3: 安全加固
    #----------------------------------------------------------------------
    if [[ "$ARG_SKIP_HARDENING" != "true" ]]; then
        configure_ssh
        configure_firewall
        configure_kernel_tuning
    else
        info "已跳过安全加固步骤"
    fi

    #----------------------------------------------------------------------
    # 阶段 4: Docker 部署
    #----------------------------------------------------------------------
    if [[ "$ARG_SKIP_DOCKER" != "true" ]]; then
        install_docker
    else
        info "已跳过 Docker 安装"
    fi

    #----------------------------------------------------------------------
    # 阶段 5: Nginx 与默认站点
    #----------------------------------------------------------------------
    if [[ "$ARG_SKIP_NGINX" != "true" ]]; then
        install_nginx
        if [[ "$ARG_SKIP_DOCKER" != "true" ]]; then
            deploy_default_site
        else
            configure_nginx_reverse_proxy "localhost" "8080"
        fi
    else
        info "已跳过 Nginx 安装"
    fi

    #----------------------------------------------------------------------
    # 阶段 6: Cloudflare DNS
    #----------------------------------------------------------------------
    configure_cloudflare

    #----------------------------------------------------------------------
    # 最终报告
    #----------------------------------------------------------------------
    generate_report

    success "${C_BOLD}UVO 部署全部完成!${C_RESET}"
}

# 执行主函数
main "$@"
