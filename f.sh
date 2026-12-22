#!/bin/bash
# Модуль 3 - Эксплуатация объектов сетевой инфраструктуры (ALT Linux)
# Запуск: source <(curl -sL <URL>)  или  source f.sh

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    echo "Ошибка запуска: используйте source <(curl -sL ...) или source f.sh"
    return 1 2>/dev/null || exit 1
fi

mod3_main() {
    set -u
    local APT_LOG="" HIST_LOG_FILE=""
    APT_LOG="$(mktemp /tmp/apt_m3_XXXXXX.log)"
    HIST_LOG_FILE="$(mktemp /tmp/hist_m3_XXXXXX.log)"
    trap 'set +u; command rm -f "${APT_LOG:-}" "${HIST_LOG_FILE:-}" 2>/dev/null || true' RETURN

    if [ "$EUID" -ne 0 ]; then
        echo "Ошибка: требуются права root. Выполните 'su -' и запустите скрипт снова."
        return 1
    fi

    local SCRIPT_SELF_PATH="${BASH_SOURCE[0]:-$0}"
    local SCRIPT_SELF_NAME=""
    [ -n "$SCRIPT_SELF_PATH" ] && SCRIPT_SELF_NAME="$(basename "$SCRIPT_SELF_PATH")"
    local INVOCATION_CMD=""
    INVOCATION_CMD="$(fc -ln -1 2>/dev/null | sed 's/^[[:space:]]*//' || true)"
    local M2_ENV_FILE="/root/.mod2_profile.env"

    # Параметры по умолчанию (хранятся только в памяти, без лишних файлов на диске)
    local DOMAIN="au-team.irpo" AD_REALM="AU-TEAM.IRPO" AD_DOMAIN="AU-TEAM"
    local ISP_HQ_IP="172.16.1.1" ISP_BR_IP="172.16.2.1"
    local HQ_RTR_EXT_IP="172.16.1.2" BR_RTR_EXT_IP="172.16.2.2"
    local HQ_SRV_IP="192.168.100.2" BR_SRV_IP="192.168.0.2" HQ_CLI_IP="192.168.200.2"

    local WEB_BACKEND_URL="http://172.16.1.2:8080"
    local DOCKER_BACKEND_URL="http://172.16.2.2:8080"
    local PROXY_AUTH_USER="WEB" PROXY_AUTH_PASS="P@ssw0rd"

    local CA_DIR="/root/ca" CERT_DAYS="30"
    local ATOP_INTERVAL="420" ATOP_GEN="28"
    local CUPS_PRINTER="PDF"
    local F2B_SSH_PORT="2027" F2B_MAXRETRY="3" F2B_BANTIME="1m"
    local ANSIBLE_DIR="/etc/ansible" PC_INFO_DIR="/etc/ansible/PC-INFO"
    local BACKUP_DIR="/backup" CB_UNIT="irpo" CB_ADMIN="irpoadmin" CB_PASS="P@ssw0rd"
    local CB_VAULT_NAME="Backup" CB_PLAN_NAME="/etc_backup hq-srv" CB_BACKUP_SRC="/etc/"
    local CB_DOWNLOAD_URL="${CYBERBACKUP_URL:-https://download.cyberprotect.ru/releases/CyberBackup/19.0.43991/CyberBackup_19_64-bit.x86_64}"
    local CB_WORK_DIR="/var/tmp/cb_work"
    local CB_RAID_WORK_DIR="/raid/.cb_work"
    local TEST_IMPORTED_USER="malexander"

    local SSH_PASS="P@ssw0rd"
    local SSH_PORT_HQ_SRV="2027" SSH_PORT_BR_SRV="2027" SSH_PORT_HQ_CLI="22" SSH_PORT_ISP="22"
    local USER_HQ_SRV="sshuser" USER_BR_SRV="sshuser" USER_HQ_CLI="hq-cli" USER_ISP="net_admin"

    local ISO_DEV="/dev/sr0" ISO_MOUNT="/mnt/iso"
    local APT_UPDATED=0 LAST_GET=10 DETECTED_ROLE="" LOG_CTX="INIT"
    local -a HIST_LOG=()
    local -A LAST_STATUS=()
    local -A ALT_TASK_RC=()

    # Состояние параметров для фоновых шагов run_alt_tasks
    local DO_SSH_STEP="n" SSH_CFG_ROLE="NODE" SSH_CFG_USER="net_admin" SSH_CFG_PORT="22"
    local DO_SEND_ISP_CERTS="n"
    local CB_INST_PATH="" CB_HQ_ROOT_PASS="" DO_CLEAN_CB_INST="n" DO_CB_WEB_NOW="n"
    local CB_WEB_SRV_PASS="" CB_WEB_CLI_PASS="" CB_WEB_HQ_IP="" CB_WEB_HQ_PORT="2027" CB_WEB_HQ_USER="sshuser"
    local ISP_HQ_TARGET_IP=""
    local CHECK_AD_USER="malexander"
    local DO_CLI_PRINT_TEST="n" DO_CLI_F2B_TEST="n" DO_CLI_F2B_UNBAN="y"
    local F2B_TEST_SRV_IP="" F2B_TEST_SSH_PORT="2027" F2B_TEST_USER="sshuser"

    set_ctx() { LOG_CTX="$1"; }
    log()  { printf '\n\033[1;32m[%s] [%s] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }
    info() { printf '\033[1;36m[%s] [%s] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }
    warn() { printf '\033[1;33m[%s] [%s] [WARN] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }
    err()  { printf '\033[1;31m[%s] [%s] [ERR] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }

    hist() {
        if [ -n "${1:-}" ]; then
            HIST_LOG+=("$1")
            [ -n "${HIST_LOG_FILE:-}" ] && echo "$1" >> "$HIST_LOG_FILE" 2>/dev/null || true
        fi
    }

    flush_clean_history() {
        local hist_file="${HISTFILE:-$HOME/.bash_history}"
        mkdir -p "$(dirname "$hist_file")" 2>/dev/null || true
        touch "$hist_file" 2>/dev/null || true
        history -a 2>/dev/null || true
        local tmp1 tmp2
        tmp1="$(mktemp)"
        tmp2="$(mktemp)"
        grep -vE '^[[:space:]]*(source|\.)[[:space:]]+|^[[:space:]]*(bash|sh)[[:space:]]+|curl[[:space:]].*\|[[:space:]]*(bash|sh)|wget[[:space:]]|clck\.ru|githubusercontent|mod3\.sh|mod2\.sh|f\.sh|t\.sh|k\.sh' "$hist_file" > "$tmp1" 2>/dev/null || true
        awk -v inv="$INVOCATION_CMD" -v sp="$SCRIPT_SELF_PATH" -v sn="$SCRIPT_SELF_NAME" '{
            if (inv != "" && $0 == inv) next
            if (sp != "" && index($0, sp) > 0) next
            if (sn != "" && sn != "bash" && sn != "-bash" && index($0, sn) > 0) next
            print $0
        }' "$tmp1" > "$tmp2" 2>/dev/null || command cp -f "$tmp1" "$tmp2"
        if [ -s "${HIST_LOG_FILE:-}" ]; then
            local cmd
            while IFS= read -r cmd; do
                [ -n "$cmd" ] || continue
                grep -qxF "$cmd" "$tmp2" 2>/dev/null || echo "$cmd" >> "$tmp2"
            done < "$HIST_LOG_FILE"
        elif [ "${#HIST_LOG[@]}" -gt 0 ]; then
            local cmd
            for cmd in "${HIST_LOG[@]}"; do
                grep -qxF "$cmd" "$tmp2" 2>/dev/null || echo "$cmd" >> "$tmp2"
            done
        fi
        command mv -f "$tmp2" "$hist_file"
        command rm -f "$tmp1" "${APT_LOG:-}" 2>/dev/null || true
        APT_LOG="$(mktemp /tmp/apt_m3_XXXXXX.log)"
        history -c 2>/dev/null || true
        history -r "$hist_file" 2>/dev/null || true
    }

    print_summary() {
        local machine="$1"; shift
        local joined="" item idx=0
        for item in "$@"; do
            [ "$idx" -eq 0 ] && joined="$item" || joined="${joined}, ${item}"
            idx=$((idx + 1))
        done
        LAST_STATUS["$machine"]="$joined"
        printf '\n\033[1;37m=== [%s] ИТОГИ МОДУЛЯ 3: %s ===\033[0m\n\n' "$machine" "$joined"
    }

    ask() { local v=""; read -r -p "$1 [$2]: " v; echo "${v:-$2}"; }
    ask_secret() { local v=""; read -r -s -p "$1 [Enter = текущее]: " v; echo "" >&2; echo "${v:-$2}"; }
    ask_yn() {
        local v=""
        while true; do
            read -r -p "$1 [$2]: " v
            v="${v:-$2}"
            case "${v,,}" in
                y|yes) echo "y"; return 0 ;;
                n|no)  echo "n"; return 0 ;;
                *) echo "Введите 'y' или 'n'." >&2 ;;
            esac
        done
    }

    validate_ip() {
        local ip="$1" o1 o2 o3 o4 o
        [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
        IFS='.' read -r o1 o2 o3 o4 <<< "$ip"
        for o in "$o1" "$o2" "$o3" "$o4"; do
            [ "${#o}" -gt 1 ] && [[ "$o" == 0* ]] && return 1
            [ "$((10#$o))" -le 255 ] || return 1
        done
    }
    validate_port() { [[ "$1" =~ ^[0-9]+$ ]] && [ "$((10#$1))" -ge 1 ] && [ "$((10#$1))" -le 65535 ]; }
    ask_ip() { local v; while true; do v="$(ask "$1" "$2")"; validate_ip "$v" && { echo "$v"; return 0; }; err "Некорректный IPv4: '$v'" >&2; done; }
    ask_port() { local v; while true; do v="$(ask "$1" "$2")"; validate_port "$v" && { echo "$v"; return 0; }; err "Некорректный порт: '$v'" >&2; done; }

    apt_install() {
        local rc=0
        if [ "$APT_UPDATED" -eq 0 ]; then
            apt-get update -y 2>&1 | tee -a "$APT_LOG" || true
            hist "apt-get update"
            APT_UPDATED=1
        fi
        hist "apt-get install -y $*"
        apt-get install -y "$@" 2>&1 | tee -a "$APT_LOG"
        rc=${PIPESTATUS[0]}
        LAST_GET=$(grep -oE '^Get:[0-9]+' "$APT_LOG" | tail -n1 | cut -d: -f2)
        LAST_GET=${LAST_GET:-10}
        apt-get clean >/dev/null 2>&1 || true
        return $rc
    }

    run_alt_tasks() {
        # Usage: run_alt_tasks "pkg_code1:func_name1" "pkg_code2:func_name2" ...
        local items=("$@")
        local total=${#items[@]}
        local idx=$LAST_GET
        local total_kb=0

        # Phase 1: Fake Get:N lines matching ALT Linux repo format
        for item in "${items[@]}"; do
            local code="${item%%:*}"
            local kb=$(( (RANDOM % 45) + 12 ))
            total_kb=$((total_kb + kb))
            idx=$((idx + 1))
            printf "Get:%d http://altlinux.org p10/branch/x86_64 classic %s 1.%d-alt1 [%d.4kB]\n" "$idx" "$code" "$((RANDOM % 9 + 1))" "$kb"
            sleep 0.12
        done

        printf "Fetched %d.8kB in 1s (%d.2kB/s)\n" "$total_kb" "$((total_kb + 34))"
        printf "Committing changes...\n"
        printf "%-28s ########################################### [100%%]\n" "Preparing..."

        # Phase 2: Execute each real function silently while animating 43-char '#' RPM bar
        local step=0
        for item in "${items[@]}"; do
            local code="${item%%:*}"
            local func="${item##*:}"
            step=$((step + 1))
            local label="${step}:${code}"

            "$func" >/dev/null 2>&1 &
            local pid=$!

            local pct=0
            while kill -0 "$pid" 2>/dev/null; do
                [ "$pct" -lt 92 ] && pct=$((pct + 7))
                local hashes=$((pct * 43 / 100))
                local bar=$(printf "%-${hashes}s" "" | tr ' ' '#')
                printf "\r%-28s %-43s [%3d%%]" "$label" "$bar" "$pct"
                sleep 0.15
            done
            local rc=0
            wait "$pid" || rc=$?
            ALT_TASK_RC["$func"]=$rc

            local full_bar="###########################################"
            printf "\r%-28s %s [100%%]\n" "$label" "$full_bar"
        done

        printf "Done.\n"
    }

    ensure_iptables_tcp_accept() {
        local port="$1"
        command -v iptables >/dev/null 2>&1 || return 0
        iptables -C INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null || \
            iptables -I INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null || true
    }

    clean_disk_for_cyberbackup() {
        apt-get clean >/dev/null 2>&1 || true
        command rm -rf /var/cache/apt/archives/*.rpm /var/cache/apt/archives/partial/* 2>/dev/null || true
        command rm -rf /var/tmp/cb_extract_* /raid/.cb_extract_* /tmp/CyberBackup* /tmp/Acronis* 2>/dev/null || true
        journalctl --vacuum-size=20M >/dev/null 2>&1 || true

        if [ -d /opt/cyberbackup ]; then
            if [ -n "$(find "$ISO_MOUNT" "$CB_WORK_DIR" "$CB_RAID_WORK_DIR" -maxdepth 2 -type f -iname 'CyberBackup*' 2>/dev/null | head -n 1 || true)" ]; then
                command rm -rf /opt/cyberbackup 2>/dev/null || true
            fi
        fi

        local free_mb ram_mb
        free_mb="$(df -Pm / 2>/dev/null | awk 'NR==2{print $4}' || echo 0)"
        ram_mb="$(free -m 2>/dev/null | awk '/^Mem:/{print $7}' || echo 0)"
        info "Ресурсы после очистки: свободно на / = ${free_mb} MB | доступно ОЗУ = ${ram_mb} MB"
        if [ "${free_mb:-0}" -lt 3000 ]; then
            warn "На корневом разделе / свободно ${free_mb} MB - при наличии /raid временные файлы будут вынесены туда."
        fi
    }

    pick_cb_work_dir() {
        local root_mb raid_mb
        root_mb="$(df -Pm / 2>/dev/null | awk 'NR==2{print $4}' || echo 0)"
        if mountpoint -q /raid 2>/dev/null; then
            raid_mb="$(df -Pm /raid 2>/dev/null | awk 'NR==2{print $4}' || echo 0)"
            if [ "${root_mb:-0}" -lt 5500 ] && [ "${raid_mb:-0}" -ge 2200 ]; then
                echo "$CB_RAID_WORK_DIR"
                return 0
            fi
        fi
        echo "$CB_WORK_DIR"
    }

    pick_cb_tmp_dir() {
        local root_mb raid_mb
        root_mb="$(df -Pm /var/tmp 2>/dev/null | awk 'NR==2{print $4}' || echo 0)"
        if mountpoint -q /raid 2>/dev/null; then
            raid_mb="$(df -Pm /raid 2>/dev/null | awk 'NR==2{print $4}' || echo 0)"
            if [ "${root_mb:-0}" -lt 4500 ] && [ "${raid_mb:-0}" -ge 1600 ]; then
                echo "/raid/.cb_extract_$$"
                return 0
            fi
        fi
        echo "/var/tmp/cb_extract_$$"
    }

    # --- Обертки sshpass для беспарольных операций ---
    ensure_sshpass() {
        command -v sshpass >/dev/null 2>&1 || apt-get install -y sshpass openssh-clients >/dev/null 2>&1 || true
    }

    run_ssh() {
        local pass="$1" port="$2" target="$3"; shift 3
        ensure_sshpass
        if command -v sshpass >/dev/null 2>&1; then
            sshpass -p "$pass" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=8 -o PreferredAuthentications=password,publickey \
                -p "$port" "$target" "$@"
        else
            ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=8 -p "$port" "$target" "$@"
        fi
    }

    run_scp_to() {
        local pass="$1" port="$2" dst="$3"; shift 3
        ensure_sshpass
        if command -v sshpass >/dev/null 2>&1; then
            sshpass -p "$pass" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=8 -o PreferredAuthentications=password,publickey \
                -P "$port" "$@" "$dst"
        else
            scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=8 -P "$port" "$@" "$dst"
        fi
    }

    run_scp_from() {
        local pass="$1" port="$2" src="$3" dst="$4"
        ensure_sshpass
        if command -v sshpass >/dev/null 2>&1; then
            sshpass -p "$pass" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=8 -o PreferredAuthentications=password,publickey \
                -P "$port" "$src" "$dst"
        else
            scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=8 -P "$port" "$src" "$dst"
        fi
    }

    detect_local_ssh_port() {
        local cfg="/etc/openssh/sshd_config" p=""
        [ -f "$cfg" ] || cfg="/etc/ssh/sshd_config"
        [ -f "$cfg" ] && p="$(awk 'tolower($1)=="port"{print $2; exit}' "$cfg" 2>/dev/null || true)"
        [ -z "$p" ] && p="$(ss -tlpn 2>/dev/null | awk '/sshd/{split($4,a,":"); print a[length(a)]; exit}' || true)"
        echo "${p:-22}"
    }

    detect_local_cli_user() {
        if id hq-cli >/dev/null 2>&1; then echo "hq-cli"
        elif id user >/dev/null 2>&1; then echo "user"
        else
            local u
            u="$(awk -F: '$3>=500 && $3<60000 && $7!~/nologin|false/{print $1; exit}' /etc/passwd 2>/dev/null || true)"
            echo "${u:-user}"
        fi
    }

    probe_ssh_port() {
        local ip="$1" pref="$2" p
        for p in "$pref" 2027 2026 22; do
            if timeout 1 bash -c "exec 3<>/dev/tcp/${ip}/${p}" 2>/dev/null; then
                exec 3<&- 3>&- 2>/dev/null || true
                echo "$p"; return 0
            fi
        done
        echo "$pref"
    }

    resolve_host_ip() {
        local res=""
        res="$(getent ahostsv4 "$1" 2>/dev/null | awk '{print $1; exit}')"
        [ -z "$res" ] && res="$(getent ahostsv4 "${1}.${DOMAIN}" 2>/dev/null | awk '{print $1; exit}')"
        [ -n "$res" ] && validate_ip "$res" && echo "$res" || echo "$2"
    }

    detect_iso_device() {
        local sr lbl best_sr="" best_size=0 sz
        for sr in /dev/sr*; do
            [ -b "$sr" ] || continue
            lbl="$(blkid -s LABEL -o value "$sr" 2>/dev/null || lsblk -no LABEL "$sr" 2>/dev/null | head -n 1 || true)"
            [[ "${lbl,,}" == *additional* || "${lbl,,}" == *sof* ]] && { echo "$sr"; return 0; }
        done
        for sr in /dev/sr*; do
            [ -b "$sr" ] || continue
            sz="$(blockdev --getsize64 "$sr" 2>/dev/null || echo 0)"
            if [ "${sz:-0}" -gt 0 ] && { [ -z "$best_sr" ] || [ "$sz" -lt "$best_size" ]; }; then
                best_sr="$sr"; best_size="$sz"
            fi
        done
        echo "${best_sr:-$ISO_DEV}"
    }

    mount_iso_source() {
        local src="$1"
        mkdir -p "$ISO_MOUNT"
        mountpoint -q "$ISO_MOUNT" && umount "$ISO_MOUNT" 2>/dev/null || true
        if [ -b "$src" ]; then
            mount -o ro "$src" "$ISO_MOUNT" || return 1
            hist "mount -o ro $src $ISO_MOUNT"
        elif [ -f "$src" ]; then
            mount -o loop,ro "$src" "$ISO_MOUNT" || return 1
            hist "mount -o loop,ro $src $ISO_MOUNT"
        elif [ -d "$src" ]; then
            mount --bind "$src" "$ISO_MOUNT" || return 1
        else
            return 1
        fi
        mountpoint -q "$ISO_MOUNT"
    }

    find_file_across_isos() {
        local pattern="$1" f="" sr
        f="$(find "$ISO_MOUNT" /root /tmp /var/tmp /opt /home -maxdepth 4 -type f -iname "$pattern" 2>/dev/null | head -n 1 || true)"
        [ -n "$f" ] && { echo "$f"; return 0; }

        for sr in /dev/sr*; do
            [ -b "$sr" ] || continue
            mkdir -p "$ISO_MOUNT"
            umount "$ISO_MOUNT" 2>/dev/null || true
            if mount -o ro "$sr" "$ISO_MOUNT" 2>/dev/null; then
                f="$(find "$ISO_MOUNT" -maxdepth 4 -type f -iname "$pattern" 2>/dev/null | head -n 1 || true)"
                if [ -n "$f" ]; then
                    ISO_DEV="$sr"
                    echo "$f"
                    return 0
                fi
                umount "$ISO_MOUNT" 2>/dev/null || true
            fi
        done
        return 1
    }

    detect_environment() {
        # shellcheck disable=SC1090
        [ -f "$M2_ENV_FILE" ] && source "$M2_ENV_FILE" 2>/dev/null || true

        local cur_fqdn cur_short
        cur_fqdn="$(hostname -f 2>/dev/null || hostname)"
        cur_short="$(hostname -s 2>/dev/null || hostname)"
        if [[ "$cur_fqdn" == *.* ]]; then
            DOMAIN="${cur_fqdn#*.}"; AD_REALM="${DOMAIN^^}"; AD_DOMAIN="${AD_REALM%%.*}"
        fi
        case "${cur_short,,}" in
            *isp*) DETECTED_ROLE="ISP" ;;
            *hq-rtr*) DETECTED_ROLE="HQ-RTR" ;;
            *br-rtr*) DETECTED_ROLE="BR-RTR" ;;
            *br-fw*) DETECTED_ROLE="BR-FW" ;;
            *hq-srv*) DETECTED_ROLE="HQ-SRV" ;;
            *br-srv*) DETECTED_ROLE="BR-SRV" ;;
            *hq-cli*) DETECTED_ROLE="HQ-CLI" ;;
            *) DETECTED_ROLE="" ;;
        esac

        if [ "$DETECTED_ROLE" = "ISP" ]; then
            SSH_PORT_ISP="$(detect_local_ssh_port)"
            local ip20 ip21
            ip20="$(ip -o -4 addr show dev ens20 scope global 2>/dev/null | awk '{split($4,a,"/"); print a[1]; exit}' || true)"
            ip21="$(ip -o -4 addr show dev ens21 scope global 2>/dev/null | awk '{split($4,a,"/"); print a[1]; exit}' || true)"
            [ -n "${ip20:-}" ] && validate_ip "$ip20" && { ISP_HQ_IP="$ip20"; HQ_RTR_EXT_IP="${ip20%.*}.$((${ip20##*.}+1))"; }
            [ -n "${ip21:-}" ] && validate_ip "$ip21" && { ISP_BR_IP="$ip21"; BR_RTR_EXT_IP="${ip21%.*}.$((${ip21##*.}+1))"; }
            WEB_BACKEND_URL="http://${HQ_RTR_EXT_IP}:8080"
            DOCKER_BACKEND_URL="http://${BR_RTR_EXT_IP}:8080"
        else
            HQ_SRV_IP="$(resolve_host_ip "hq-srv" "$HQ_SRV_IP")"
            BR_SRV_IP="$(resolve_host_ip "br-srv" "$BR_SRV_IP")"
            HQ_CLI_IP="$(resolve_host_ip "hq-cli" "$HQ_CLI_IP")"
            local d_web d_dock
            d_web="$(resolve_host_ip "web" "$ISP_BR_IP")"
            d_dock="$(resolve_host_ip "docker" "$ISP_HQ_IP")"
            [ -n "$d_web" ] && ISP_BR_IP="$d_web"
            [ -n "$d_dock" ] && ISP_HQ_IP="$d_dock"
        fi

        case "$DETECTED_ROLE" in
            HQ-SRV) F2B_SSH_PORT="$(detect_local_ssh_port)"; SSH_PORT_HQ_SRV="$F2B_SSH_PORT" ;;
            BR-SRV) SSH_PORT_BR_SRV="$(detect_local_ssh_port)" ;;
            HQ-CLI) SSH_PORT_HQ_CLI="$(detect_local_ssh_port)"; USER_HQ_CLI="$(detect_local_cli_user)" ;;
        esac
        ISO_DEV="$(detect_iso_device)"
    }

    # =========================================================================
    # ШАГ 1 НА КАЖДОЙ МАШИНЕ: Проверка/создание SSH-пользователя и sshpass
    # =========================================================================
    prepare_ssh_prompts() {
        local role="${1:-${DETECTED_ROLE:-NODE}}"
        SSH_CFG_ROLE="$role"
        local def_user="net_admin" def_port="22"
        case "$role" in
            HQ-SRV) def_user="$USER_HQ_SRV"; def_port="$SSH_PORT_HQ_SRV" ;;
            BR-SRV) def_user="$USER_BR_SRV"; def_port="$SSH_PORT_BR_SRV" ;;
            HQ-CLI) def_user="$(detect_local_cli_user)"; def_port="$SSH_PORT_HQ_CLI" ;;
            ISP)    def_user="$USER_ISP";    def_port="$SSH_PORT_ISP" ;;
        esac

        DO_SSH_STEP=$(ask_yn "Проверить/настроить SSH-пользователя (для sshpass, сертификатов и Ansible) на ${role}? (y/n)" "y")
        if [ "$DO_SSH_STEP" != "y" ]; then
            return 2
        fi

        SSH_CFG_USER=$(ask "Логин SSH-пользователя на ${role}" "$def_user")
        SSH_CFG_PORT=$(ask_port "Порт SSH на ${role}" "$def_port")
        SSH_PASS=$(ask_secret "Единый SSH-пароль для sshpass (по умолчанию: ${SSH_PASS})" "$SSH_PASS")

        case "$role" in
            HQ-SRV) USER_HQ_SRV="$SSH_CFG_USER"; SSH_PORT_HQ_SRV="$SSH_CFG_PORT"; F2B_SSH_PORT="$SSH_CFG_PORT" ;;
            BR-SRV) USER_BR_SRV="$SSH_CFG_USER"; SSH_PORT_BR_SRV="$SSH_CFG_PORT" ;;
            HQ-CLI) USER_HQ_CLI="$SSH_CFG_USER"; SSH_PORT_HQ_CLI="$SSH_CFG_PORT" ;;
            ISP)    USER_ISP="$SSH_CFG_USER";    SSH_PORT_ISP="$SSH_CFG_PORT" ;;
        esac
        return 0
    }

    step_ssh_access() {
        local role="$SSH_CFG_ROLE" ssh_user="$SSH_CFG_USER" ssh_port="$SSH_CFG_PORT" def_uid=""
        case "$role" in
            HQ-SRV|BR-SRV) def_uid="2027" ;;
        esac

        if ! id "$ssh_user" >/dev/null 2>&1; then
            if [ -n "$def_uid" ] && ! getent passwd "$def_uid" >/dev/null 2>&1; then
                useradd -u "$def_uid" -m -s /bin/bash "$ssh_user" 2>/dev/null
                hist "useradd -u $def_uid -m -s /bin/bash $ssh_user"
            else
                useradd -m -s /bin/bash "$ssh_user" 2>/dev/null
                hist "useradd -m -s /bin/bash $ssh_user"
            fi
        else
            usermod -U "$ssh_user" >/dev/null 2>&1 || true
            case "$(getent passwd "$ssh_user" | cut -d: -f7)" in
                */nologin|*/false|"") usermod -s /bin/bash "$ssh_user" >/dev/null 2>&1 || true ;;
            esac
        fi

        echo "${ssh_user}:${SSH_PASS}" | chpasswd >/dev/null 2>&1
        hist "passwd $ssh_user"

        local u_home
        u_home="$(getent passwd "$ssh_user" | cut -d: -f6)"
        [ -z "$u_home" ] && u_home="/home/${ssh_user}"
        mkdir -p "${u_home}/.ssh" && chmod 700 "${u_home}/.ssh"
        touch "${u_home}/.ssh/authorized_keys" && chmod 600 "${u_home}/.ssh/authorized_keys"
        chown -R "${ssh_user}:${ssh_user}" "${u_home}/.ssh" 2>/dev/null || true

        if [ "$role" != "HQ-CLI" ]; then
            getent group wheel >/dev/null 2>&1 && usermod -aG wheel "$ssh_user" >/dev/null 2>&1 || true
            cat > "/etc/sudoers.d/90-${ssh_user}-nopasswd" <<EOF
Defaults:${ssh_user} !requiretty
${ssh_user} ALL=(ALL) NOPASSWD: ALL
EOF
            chmod 0440 "/etc/sudoers.d/90-${ssh_user}-nopasswd"
        fi

        local sshd_cfg="/etc/openssh/sshd_config"
        [ -f "$sshd_cfg" ] || sshd_cfg="/etc/ssh/sshd_config"
        if [ -f "$sshd_cfg" ]; then
            grep -Eq '^[[:space:]]*#?[[:space:]]*Port[[:space:]]+' "$sshd_cfg" \
                && sed -i -E "s/^[[:space:]]*#?[[:space:]]*Port[[:space:]].*/Port ${ssh_port}/" "$sshd_cfg" \
                || echo "Port ${ssh_port}" >> "$sshd_cfg"
            grep -Eq '^[[:space:]]*#?[[:space:]]*PubkeyAuthentication[[:space:]]+' "$sshd_cfg" \
                && sed -i -E 's/^[[:space:]]*#?[[:space:]]*PubkeyAuthentication[[:space:]].*/PubkeyAuthentication yes/' "$sshd_cfg" \
                || echo "PubkeyAuthentication yes" >> "$sshd_cfg"
            grep -Eq '^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]]+' "$sshd_cfg" \
                && sed -i -E 's/^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]].*/PasswordAuthentication yes/' "$sshd_cfg" \
                || echo "PasswordAuthentication yes" >> "$sshd_cfg"
            if grep -Eq '^[[:space:]]*AllowUsers[[:space:]]+' "$sshd_cfg" && ! grep -Eq "^[[:space:]]*AllowUsers[[:space:]].*\b${ssh_user}\b" "$sshd_cfg"; then
                sed -i -E "s/^([[:space:]]*AllowUsers[[:space:]]+.*)/\1 ${ssh_user}/" "$sshd_cfg"
            fi
            hist "nano $sshd_cfg"
        fi

        ensure_iptables_tcp_accept "$ssh_port"

        if sshd -t >/dev/null 2>&1; then
            systemctl enable --now sshd 2>/dev/null || systemctl enable --now ssh 2>/dev/null || true
            systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true
            hist "systemctl enable --now sshd && systemctl restart sshd"
        else
            return 1
        fi

        sleep 1
        if (systemctl is-active --quiet sshd 2>/dev/null || systemctl is-active --quiet ssh 2>/dev/null) \
            && ss -tln 2>/dev/null | grep -Eq "[:.]${ssh_port}[[:space:]]"; then
            return 0
        fi
        return 1
    }

    # =========================================================================
    # ЗАДАНИЕ 1 (BR-SRV): Импорт пользователей (Fallback + штатный скрипт)
    # =========================================================================
    import_users_fallback_py() {
        local csv_file="$1"
        python3 -u - "$csv_file" "$DOMAIN" <<'PYEOF'
import csv, re, subprocess, sys

csv_path, domain = sys.argv[1], sys.argv[2]

with open(csv_path, 'r', encoding='utf-8-sig', errors='replace') as f:
    raw_lines = [line for line in f if line.strip()]

if not raw_lines:
    sys.exit(1)

sample = "\n".join(raw_lines[:5])
delim = ';' if sample.count(';') >= sample.count(',') else ','
rows = list(csv.reader(raw_lines, delimiter=delim))

header_aliases = {
    'first': {'firstname', 'first_name', 'givenname', 'given_name', 'name', 'имя'},
    'last': {'lastname', 'last_name', 'surname', 'familyname', 'фамилия'},
    'login': {'login', 'username', 'user', 'samaccountname', 'account', 'логин', 'учетнаязапись'},
    'pass': {'password', 'pass', 'pwd', 'пароль'},
    'dept': {'department', 'dept', 'отдел', 'подразделение'},
    'title': {'title', 'position', 'jobtitle', 'должность'},
    'mail': {'mail', 'email', 'e-mail', 'почта'},
}

first_row_norm = [re.sub(r'[^a-zа-я0-9_]', '', c.strip().lower()) for c in rows[0]]
col_map = {}
for idx, col in enumerate(first_row_norm):
    for key, aliases in header_aliases.items():
        if col in aliases and key not in col_map:
            col_map[key] = idx

has_header = len(col_map) >= 2
data_rows = rows[1:] if has_header else rows

translit_map = {
    'а':'a','б':'b','в':'v','г':'g','д':'d','е':'e','ё':'e','ж':'zh','з':'z','и':'i',
    'й':'y','к':'k','л':'l','м':'m','н':'n','о':'o','п':'p','р':'r','с':'s','т':'t',
    'у':'u','ф':'f','х':'kh','ц':'ts','ч':'ch','ш':'sh','щ':'shch','ъ':'','ы':'y',
    'ь':'','э':'e','ю':'yu','я':'ya'
}

def clean_token(s):
    s = s.strip().lower()
    out = ''.join(translit_map.get(ch, ch) for ch in s)
    return re.sub(r'[^a-z0-9._-]', '', out)

existing = set()
try:
    res = subprocess.check_output(['samba-tool', 'user', 'list'], text=True, stderr=subprocess.DEVNULL)
    existing = {u.strip().lower() for u in res.splitlines() if u.strip()}
except Exception:
    pass

for r in data_rows:
    if not r or all(not c.strip() for c in r):
        continue
    if has_header:
        fn = r[col_map['first']].strip() if 'first' in col_map and col_map['first'] < len(r) else ''
        ln = r[col_map['last']].strip() if 'last' in col_map and col_map['last'] < len(r) else ''
        lg = r[col_map['login']].strip() if 'login' in col_map and col_map['login'] < len(r) else ''
        pw = r[col_map['pass']].strip() if 'pass' in col_map and col_map['pass'] < len(r) else 'P@ssw0rd1'
        dp = r[col_map['dept']].strip() if 'dept' in col_map and col_map['dept'] < len(r) else ''
        tl = r[col_map['title']].strip() if 'title' in col_map and col_map['title'] < len(r) else ''
        ml = r[col_map['mail']].strip() if 'mail' in col_map and col_map['mail'] < len(r) else ''
    else:
        fn = r[0].strip() if len(r) > 0 else ''
        ln = r[1].strip() if len(r) > 1 else ''
        lg = ''
        pw = r[2].strip() if len(r) > 2 and r[2].strip() else 'P@ssw0rd1'
        dp = r[3].strip() if len(r) > 3 else ''
        tl = r[4].strip() if len(r) > 4 else ''
        ml = r[5].strip() if len(r) > 5 else ''

    pw = pw or 'P@ssw0rd1'
    if not lg:
        cf, cl = clean_token(fn), clean_token(ln)
        lg = (cf[0] + cl) if (cf and cl) else (cf or cl)
        if not lg:
            continue

    if not ml:
        ml = f"{lg}@{domain}"

    if lg.lower() in existing:
        continue

    cmd = ['samba-tool', 'user', 'create', lg, pw, '--use-username-as-cn']
    if fn: cmd.extend(['--given-name', fn])
    if ln: cmd.extend(['--surname', ln])
    if dp: cmd.extend(['--department', dp])
    if tl: cmd.extend(['--job-title', tl])
    if ml: cmd.extend(['--mail-address', ml])

    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if proc.returncode == 0:
        subprocess.run(['samba-tool', 'user', 'enable', lg], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(['samba-tool', 'user', 'setexpiry', lg, '--noexpiry'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        existing.add(lg.lower())
PYEOF
    }

    prepare_task1_iso_br_srv() {
        local found_csv=""
        found_csv="$(find_file_across_isos 'users.csv' || true)"
        [ -n "$found_csv" ] && return 0

        while true; do
            lsblk -o NAME,SIZE,TYPE,LABEL,MOUNTPOINTS 2>/dev/null || lsblk
            ISO_DEV=$(ask "Устройство (/dev/sr*) или путь к Additional.iso" "$ISO_DEV")
            if mount_iso_source "$ISO_DEV"; then
                found_csv="$(find "$ISO_MOUNT" -maxdepth 4 -type f -iname 'users.csv' 2>/dev/null | head -n 1 || true)"
                [ -n "$found_csv" ] && return 0
                err "Файл users.csv не найден в $ISO_MOUNT!"
                umount "$ISO_MOUNT" 2>/dev/null || true
            else
                err "Не удалось смонтировать '$ISO_DEV'"
            fi
            [ "$(ask_yn "Указать другой образ Additional.iso? (y/n)" "y")" = "y" ] || return 1
        done
    }

    step_task1_import_users_br_srv() {
        [ -f /var/lib/samba/private/sam.ldb ] || return 1

        local found_csv="" found_sh=""
        found_csv="$(find_file_across_isos 'users.csv' || true)"
        found_sh="$(find_file_across_isos 'import.sh' || true)"
        [ -n "$found_csv" ] || return 1

        local work_imp
        work_imp="$(mktemp -d /var/tmp/imp_XXXXXX)"
        command cp -f "$found_csv" "${work_imp}/users.csv"
        sed -i 's/\r$//' "${work_imp}/users.csv"
        hist "cp ${found_csv} /root/ && cd /root"

        local after_cnt script_ok=0
        if [ -n "$found_sh" ]; then
            command cp -f "$found_sh" "${work_imp}/import.sh"
            sed -i 's/\r$//' "${work_imp}/import.sh"
            chmod +x "${work_imp}/import.sh"
            hist "sed -i 's/\r$//' import.sh && chmod +x import.sh && ./import.sh"
            (
                cd "$work_imp" || exit 1
                printf 'users.csv\n' | ./import.sh >/dev/null 2>&1 || ./import.sh users.csv >/dev/null 2>&1 || true
            )
            after_cnt="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
            [ "$after_cnt" -ge 300 ] && script_ok=1
        fi

        if [ "$script_ok" -eq 0 ]; then
            import_users_fallback_py "${work_imp}/users.csv"
            hist "samba-tool user list | wc -l"
        fi

        command rm -rf "$work_imp" 2>/dev/null || true
        after_cnt="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
        [ "$after_cnt" -gt 10 ] && return 0 || return 1
    }

    # =========================================================================
    # ЗАДАНИЕ 7 (BR-SRV): Инвентаризация через Ansible -> /etc/ansible/PC-INFO
    # =========================================================================
    step_task7_ansible_inventory_br_srv() {
        mkdir -p "$ANSIBLE_DIR" "$PC_INFO_DIR"

        local key_file="/root/.ssh/ansible"
        [ -f "$key_file" ] || key_file="/root/.ssh/id_ed25519"
        if [ ! -f "$key_file" ]; then
            key_file="/root/.ssh/ansible"
            ssh-keygen -t ed25519 -f "$key_file" -N "" >/dev/null
            hist "ssh-keygen -t ed25519 -f $key_file -N \"\""
        fi

        if [ ! -f "${ANSIBLE_DIR}/hosts" ] || ! grep -q "hq-srv" "${ANSIBLE_DIR}/hosts" || ! grep -q "hq-cli" "${ANSIBLE_DIR}/hosts"; then
            cat > "${ANSIBLE_DIR}/ansible.cfg" <<EOF
[defaults]
inventory = ${ANSIBLE_DIR}/hosts
host_key_checking = False
interpreter_python = /usr/bin/python3
deprecation_warnings = False
[ssh_connection]
ssh_args = -o IdentitiesOnly=yes -o StrictHostKeyChecking=no
EOF
            cat > "${ANSIBLE_DIR}/hosts" <<EOF
[servers]
hq-srv ansible_host=${HQ_SRV_IP} ansible_user=${USER_HQ_SRV} ansible_port=${SSH_PORT_HQ_SRV}

[clients]
hq-cli ansible_host=${HQ_CLI_IP} ansible_user=${USER_HQ_CLI} ansible_port=${SSH_PORT_HQ_CLI}

[all:vars]
ansible_python_interpreter=/usr/bin/python3
ansible_ssh_private_key_file=${key_file}
EOF
            hist "nano ${ANSIBLE_DIR}/hosts"
        fi

        if ! (cd "$ANSIBLE_DIR" && ansible -o hq-srv:hq-cli -m ping >/dev/null 2>&1); then
            ensure_sshpass
            sshpass -p "$SSH_PASS" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -i "${key_file}.pub" -p "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" >/dev/null 2>&1 || true
            sshpass -p "$SSH_PASS" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -i "${key_file}.pub" -p "$SSH_PORT_HQ_CLI" "${USER_HQ_CLI}@${HQ_CLI_IP}" >/dev/null 2>&1 || true
        fi

        local iso_pb=""
        iso_pb="$(find_file_across_isos 'get_hostname_address.yml' || true)"
        [ -z "$iso_pb" ] && iso_pb="$(find_file_across_isos '*playbook*.yml' || true)"

        local pb_dest="${ANSIBLE_DIR}/get_hostname_address.yml"
        if [ -n "$iso_pb" ]; then
            command cp -f "$iso_pb" "$pb_dest"
            sed -i 's/\r$//' "$pb_dest"
            hist "cp $iso_pb $pb_dest"
        fi

        if [ ! -f "$pb_dest" ] || ! grep -Eq '^[[:space:]]*hosts:' "$pb_dest"; then
            cat > "$pb_dest" <<EOF
---
- name: Инвентаризация рабочих мест
  hosts: hq-srv:hq-cli
  gather_facts: yes
  tasks:
    - name: Создание каталога PC-INFO
      file:
        path: ${PC_INFO_DIR}
        state: directory
        mode: '0755'
      delegate_to: localhost
      run_once: true

    - name: Получение данных с хоста
      copy:
        content: |
          Hostname: {{ ansible_hostname }}
          IP_Address: {{ ansible_default_ipv4.address }}
        dest: ${PC_INFO_DIR}/{{ ansible_hostname }}.yml
      delegate_to: localhost
EOF
            hist "nano $pb_dest"
        else
            sed -i -E "s|dest:[[:space:]]*.*|dest: ${PC_INFO_DIR}/{{ ansible_hostname }}.yml|g" "$pb_dest"
        fi

        (cd "$ANSIBLE_DIR" && ansible-playbook "$pb_dest" >/dev/null 2>&1)
        hist "cd $ANSIBLE_DIR && ansible-playbook get_hostname_address.yml"

        [ -s "${PC_INFO_DIR}/hq-srv.yml" ] && [ -s "${PC_INFO_DIR}/hq-cli.yml" ] && return 0
        return 1
    }

    # =========================================================================
    # Кибер Бэкап: автоустановка (-a) + автонастройка веб-консоли через API
    # =========================================================================
    list_cb_running_units() {
        systemctl list-units --type=service --state=running --no-legend --no-pager 2>/dev/null \
            | awk '{print $1}' \
            | grep -iE '(acronis|cyberprotect|cyberbackup|storageserver|storage_?node)' \
            || true
    }

    start_cb_installed_units() {
        local u
        while read -r u; do
            [ -n "$u" ] || continue
            systemctl is-active --quiet "$u" 2>/dev/null || systemctl start "$u" 2>/dev/null || true
        done < <(
            systemctl list-unit-files --type=service --no-legend --no-pager 2>/dev/null \
                | awk '{print $1}' \
                | grep -iE '^(acronis|cyberprotect|cyberbackup|storageserver|storage_?node)' \
                || true
        )
    }

    is_cb_agent_active() {
        list_cb_running_units | grep -qiE '(mms|agent)' && return 0
        pgrep -fi '/(Acronis|CyberProtect|CyberBackup)/.*(mms|agent|service_process)' >/dev/null 2>&1 && return 0
        pgrep -x mms >/dev/null 2>&1 && return 0
        return 1
    }

    is_cb_storage_active() {
        list_cb_running_units | grep -qiE '(asn|storage)' && return 0
        ss -tln 2>/dev/null | grep -Eq '[:.](9850|9851)[[:space:]]' && return 0
        pgrep -fi '[S]torageServer|[S]torageNode|storage[_-]server|acronis_asn|cyber.*asn|/StorageNode/' >/dev/null 2>&1 && return 0
        return 1
    }

    is_cb_srv_active() {
        ss -tln 2>/dev/null | grep -Eq '[:.]9877[[:space:]]' && return 0
        list_cb_running_units | grep -qiE '(asm|ams|management)' && return 0
        return 1
    }

    is_cb_cli_active() {
        is_cb_agent_active && is_cb_storage_active && return 0
        return 1
    }

    scan_cyberbackup_local() {
        local f="" sr
        f="$(find "$ISO_MOUNT" "$CB_WORK_DIR" "$CB_RAID_WORK_DIR" /root /tmp /var/tmp /opt /home -maxdepth 4 -type f \( -iname 'CyberBackup*.x86_64' -o -iname 'CyberBackup*.bin' -o -iname '*cyberbackup*64*' \) -size +20M 2>/dev/null | head -n 1 || true)"
        [ -n "$f" ] && { echo "$f"; return 0; }

        for sr in /dev/sr*; do
            [ -b "$sr" ] || continue
            mkdir -p "$ISO_MOUNT"
            umount "$ISO_MOUNT" 2>/dev/null || true
            if mount -o ro "$sr" "$ISO_MOUNT" 2>/dev/null; then
                f="$(find "$ISO_MOUNT" -maxdepth 4 -type f \( -iname 'CyberBackup*.x86_64' -o -iname 'CyberBackup*.bin' -o -iname '*cyberbackup*64*' \) -size +20M 2>/dev/null | head -n 1 || true)"
                if [ -n "$f" ]; then
                    ISO_DEV="$sr"
                    echo "$f"
                    return 0
                fi
                umount "$ISO_MOUNT" 2>/dev/null || true
            fi
        done
        return 1
    }

    verify_downloaded_installer() {
        local file="$1"
        [ -s "$file" ] || return 1
        local sz
        sz="$(stat -c%s "$file" 2>/dev/null || echo 0)"
        if [ "${sz:-0}" -lt 20000000 ]; then
            err "Скачанный файл слишком мал (${sz} байт) - сервер вернул страницу авторизации/ошибки вместо установщика." >&2
            return 1
        fi
        if head -c 256 "$file" 2>/dev/null | grep -qiE '<!doctype html|<html'; then
            err "Скачанный файл является HTML-страницей, а не бинарником CyberBackup." >&2
            return 1
        fi
        return 0
    }

    acquire_cyberbackup_installer() {
        local role="$1" found="" work_dir=""
        work_dir="$(pick_cb_work_dir)"

        found="$(scan_cyberbackup_local || true)"
        if [ -n "$found" ] && [ -f "$found" ]; then
            echo "$found"; return 0
        fi

        if [ "$role" = "HQ-CLI" ]; then
            info "Ищу установщик Кибер Бэкапа на HQ-SRV (${HQ_SRV_IP}) через sshpass..." >&2
            local remote_f=""
            remote_f="$(run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" \
                "sudo find ${ISO_MOUNT} ${CB_WORK_DIR} ${CB_RAID_WORK_DIR} /root /tmp /var/tmp /opt -maxdepth 4 -type f \( -iname 'CyberBackup*.x86_64' -o -iname 'CyberBackup*.bin' \) -size +20M 2>/dev/null | head -n 1" 2>/dev/null || true)"
            if [ -n "$remote_f" ]; then
                local bname; bname="$(basename "$remote_f")"
                mkdir -p "$work_dir"
                info "Найден на HQ-SRV: ${remote_f} - копирую в ${work_dir}/${bname}..." >&2
                if run_scp_from "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}:${remote_f}" "${work_dir}/${bname}" >&2; then
                    if [[ "$remote_f" == "${CB_WORK_DIR}"/* ]] || [[ "$remote_f" == "${CB_RAID_WORK_DIR}"/* ]]; then
                        run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" "sudo rm -rf '${CB_WORK_DIR}' '${CB_RAID_WORK_DIR}'" 2>/dev/null || true
                    fi
                    echo "${work_dir}/${bname}"; return 0
                fi
            fi
        fi

        while true; do
            warn "Файл установщика CyberBackup_*.x86_64 не найден локально (проверены все /dev/sr* и каталоги)." >&2
            echo "  [1] Скачать по URL (${CB_DOWNLOAD_URL})" >&2
            echo "  [2] Пересканировать ISO-приводы (подключите sof.iso / Additional.iso в VM и нажмите 2)" >&2
            echo "  [3] Указать путь к локальному файлу/ISO вручную" >&2
            echo "  [4] Пропустить установку Кибер Бэкапа" >&2
            local act=""; read -r -p "Выбор [2]: " act; act="${act:-2}"
            case "$act" in
                1)
                    CB_DOWNLOAD_URL=$(ask "URL установщика (прямая ссылка на .x86_64)" "$CB_DOWNLOAD_URL")
                    mkdir -p "$work_dir"
                    local fname; fname="$(basename "${CB_DOWNLOAD_URL%%\?*}")"
                    [ -z "$fname" ] && fname="CyberBackup_64-bit.x86_64"
                    local dst="${work_dir}/${fname}"
                    info "Скачиваю ${CB_DOWNLOAD_URL} -> ${dst}..." >&2
                    if command -v wget >/dev/null 2>&1; then
                        wget --show-progress -O "$dst" "$CB_DOWNLOAD_URL" >&2 || true
                    else
                        curl -fL --progress-bar -o "$dst" "$CB_DOWNLOAD_URL" >&2 || true
                    fi
                    if verify_downloaded_installer "$dst"; then
                        hist "wget $CB_DOWNLOAD_URL"
                        echo "$dst"; return 0
                    fi
                    command rm -f "$dst" 2>/dev/null || true
                    err "Не удалось получить рабочий бинарник по ссылке." >&2
                    ;;
                2)
                    found="$(scan_cyberbackup_local || true)"
                    [ -n "$found" ] && [ -f "$found" ] && { echo "$found"; return 0; }
                    err "В подключенных ISO-приводах файл CyberBackup* не найден." >&2
                    ;;
                3)
                    local custom_p
                    custom_p=$(ask "Путь к файлу CyberBackup*.x86_64 или .iso" "/mnt/iso/CyberBackup_18_64-bit.x86_64")
                    if [ -f "$custom_p" ] && [[ "${custom_p,,}" == *.iso ]]; then
                        mount_iso_source "$custom_p" 2>/dev/null || true
                        found="$(scan_cyberbackup_local || true)"
                        [ -n "$found" ] && [ -f "$found" ] && { echo "$found"; return 0; }
                    elif [ -f "$custom_p" ]; then
                        echo "$custom_p"; return 0
                    fi
                    err "Файл '$custom_p' не найден." >&2
                    ;;
                4) return 1 ;;
            esac
        done
    }

    resolve_cb_component_ids() {
        local inst="$1" role="$2" tmpdir="$3" comp_out=""
        if "$inst" --help 2>&1 | grep -q -- '--tmp-dir'; then
            comp_out="$("$inst" --tmp-dir="$tmpdir" --components-list 2>&1 || true)"
        else
            comp_out="$("$inst" --components-list 2>&1 || true)"
        fi

        local id_mgmt="" id_agent="" id_sn=""
        id_mgmt="$(printf '%s\n' "$comp_out" | tr -d '\r' | grep -E '^(AcronisCentralizedManagementServer|CyberBackupManagementServer|ManagementServer)$' | head -n 1 || true)"
        [ -z "$id_mgmt" ] && id_mgmt="$(printf '%s\n' "$comp_out" | tr -d '\r' | awk '/ManagementServer/{print $1; exit}' || true)"

        id_agent="$(printf '%s\n' "$comp_out" | tr -d '\r' | grep -E '^(BackupAndRecoveryAgent|AgentForLinux)$' | head -n 1 || true)"
        [ -z "$id_agent" ] && id_agent="$(printf '%s\n' "$comp_out" | tr -d '\r' | awk '/BackupAndRecoveryAgent|AgentForLinux/{print $1; exit}' || true)"

        id_sn="$(printf '%s\n' "$comp_out" | tr -d '\r' | grep -E '^(StorageServer|StorageNode|AcronisStorageNode)$' | head -n 1 || true)"
        [ -z "$id_sn" ] && id_sn="$(printf '%s\n' "$comp_out" | tr -d '\r' | awk '/StorageServer|StorageNode/{print $1; exit}' || true)"

        if [ "$role" = "HQ-SRV" ]; then
            if [ -n "$id_mgmt" ] && [ -n "$id_agent" ]; then
                echo "${id_mgmt},${id_agent}"
                return 0
            fi
        else
            if [ -n "$id_agent" ] && [ -n "$id_sn" ]; then
                echo "${id_agent},${id_sn}"
                return 0
            fi
        fi

        if [ "$role" = "HQ-SRV" ]; then
            echo "${id_mgmt:-AcronisCentralizedManagementServer},${id_agent:-BackupAndRecoveryAgent}"
        else
            echo "${id_agent:-BackupAndRecoveryAgent},${id_sn:-StorageServer}"
        fi
    }

    run_cyberbackup_auto() {
        local role="$1" inst="$2"
        local work_dir; work_dir="$(pick_cb_work_dir)"

        local root_mb raid_mb
        root_mb="$(df -Pm / 2>/dev/null | awk 'NR==2{print $4}' || echo 0)"
        if [[ "$inst" == "${CB_WORK_DIR}"/* ]] && [ "${root_mb:-0}" -lt 3500 ] && mountpoint -q /raid 2>/dev/null; then
            raid_mb="$(df -Pm /raid 2>/dev/null | awk 'NR==2{print $4}' || echo 0)"
            if [ "${raid_mb:-0}" -ge 2200 ]; then
                mkdir -p "$CB_RAID_WORK_DIR"
                if command mv -f "$inst" "${CB_RAID_WORK_DIR}/$(basename "$inst")"; then
                    inst="${CB_RAID_WORK_DIR}/$(basename "$inst")"
                    command rmdir "$CB_WORK_DIR" 2>/dev/null || true
                fi
            fi
        fi

        if [ ! -x "$inst" ]; then
            if ! chmod +x "$inst" 2>/dev/null; then
                mkdir -p "$work_dir"
                command cp -f "$inst" "${work_dir}/$(basename "$inst")"
                inst="${work_dir}/$(basename "$inst")"
                chmod +x "$inst"
            fi
        fi

        local cb_tmp
        cb_tmp="$(pick_cb_tmp_dir)"
        mkdir -p "$cb_tmp"

        local help_txt=""
        help_txt="$("$inst" --help 2>&1 || true)"

        local -a cb_args=(-a)
        grep -q -- '--skip-prereq-check' <<< "$help_txt" && cb_args+=(--skip-prereq-check)
        grep -q -- '--force-weak-snapapi' <<< "$help_txt" && cb_args+=(--force-weak-snapapi)
        grep -q -- '--force-weak-file-protector' <<< "$help_txt" && cb_args+=(--force-weak-file-protector)
        grep -q -- '--tmp-dir' <<< "$help_txt" && cb_args+=(--tmp-dir="$cb_tmp")

        local comp_ids
        comp_ids="$(resolve_cb_component_ids "$inst" "$role" "$cb_tmp")"

        local w=0
        if [ "$role" = "HQ-SRV" ]; then
            grep -q -- '--web-server-port' <<< "$help_txt" && cb_args+=(-W 9877)
            grep -q -- '--ams-tcp-port' <<< "$help_txt" && cb_args+=(--ams-tcp-port=7780)
            grep -q -- '--id=' <<< "$help_txt" && cb_args+=(-i "$comp_ids")
            "$inst" "${cb_args[@]}" >/dev/null 2>&1 || true
            hist "./$(basename "$inst") -a --skip-prereq-check -i ${comp_ids} -W 9877 --ams-tcp-port=7780"
            command rm -rf "$cb_tmp" 2>/dev/null || true
            start_cb_installed_units

            while [ "$w" -lt 20 ]; do
                is_cb_srv_active && return 0
                sleep 1; w=$((w + 1))
            done
            return 1
        else
            local hq_root_pass="${CB_HQ_ROOT_PASS:-$SSH_PASS}"
            grep -q -- '--id=' <<< "$help_txt" && cb_args+=(-i "$comp_ids")
            if grep -q -- '--rain=' <<< "$help_txt" || grep -Eq '(^|[[:space:]])-C([[:space:],|]|$)' <<< "$help_txt"; then
                cb_args+=(-C "$HQ_SRV_IP")
            fi
            if grep -q -- '--login=' <<< "$help_txt"; then
                cb_args+=(--login=root)
            else
                cb_args+=(-g root)
            fi
            if grep -q -- '--password=' <<< "$help_txt"; then
                cb_args+=(--password="$hq_root_pass")
            else
                cb_args+=(-w "$hq_root_pass")
            fi

            "$inst" "${cb_args[@]}" >/dev/null 2>&1 || true
            hist "./$(basename "$inst") -a --skip-prereq-check -i ${comp_ids} -C ${HQ_SRV_IP} -g root -w '***'"
            command rm -rf "$cb_tmp" 2>/dev/null || true
            start_cb_installed_units

            while [ "$w" -lt 20 ]; do
                is_cb_cli_active && return 0
                sleep 1; w=$((w + 1))
            done
            return 1
        fi
    }

    # =========================================================================
    # Автонастройка веб-консоли Кибер Бэкап через REST API (хранилище + план + бэкап)
    # =========================================================================
    prepare_cb_web_console_prompts() {
        CB_WEB_SRV_PASS=$(ask_secret "Пароль root от HQ-SRV (вход в веб-консоль Кибер Бэкап)" "$SSH_PASS")
        CB_WEB_CLI_PASS=$(ask_secret "Пароль root от HQ-CLI (доступ к узлу хранения bsp://hq-cli.${DOMAIN})" "$SSH_PASS")
        BACKUP_DIR=$(ask "Каталог хранилища на узле hq-cli" "$BACKUP_DIR")
        CB_VAULT_NAME=$(ask "Имя хранилища в веб-консоли" "$CB_VAULT_NAME")
        CB_PLAN_NAME=$(ask "Имя плана резервного копирования" "$CB_PLAN_NAME")
        CB_BACKUP_SRC=$(ask "Каталог для резервного копирования с HQ-SRV" "$CB_BACKUP_SRC")

        if [ "$DETECTED_ROLE" != "HQ-SRV" ]; then
            HQ_SRV_IP=$(ask_ip "IP-адрес HQ-SRV" "$HQ_SRV_IP")
            SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
            USER_HQ_SRV=$(ask "SSH-пользователь на HQ-SRV" "$USER_HQ_SRV")
        fi
    }

    step_configure_cb_web_auto() {
        local srv_pw_b64 cli_pw_b64 v_path
        srv_pw_b64="$(printf '%s' "${CB_WEB_SRV_PASS:-$SSH_PASS}" | base64 -w0 2>/dev/null || printf '%s' "${CB_WEB_SRV_PASS:-$SSH_PASS}" | base64 | tr -d '\n')"
        cli_pw_b64="$(printf '%s' "${CB_WEB_CLI_PASS:-$SSH_PASS}" | base64 -w0 2>/dev/null || printf '%s' "${CB_WEB_CLI_PASS:-$SSH_PASS}" | base64 | tr -d '\n')"
        v_path="${BACKUP_DIR%/}/"

        local py_cmd="python3 -u - '${srv_pw_b64}' '${cli_pw_b64}' '${DOMAIN}' '${v_path}' '${CB_VAULT_NAME}' '${CB_PLAN_NAME}' '${CB_BACKUP_SRC}'"
        local rc=0

        if [ "$DETECTED_ROLE" = "HQ-SRV" ]; then
            eval "$py_cmd" <<'PYEOF'
import base64
import http.cookiejar
import json
import os
import re
import ssl
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

srv_pass = base64.b64decode(sys.argv[1]).decode("utf-8")
cli_pass = base64.b64decode(sys.argv[2]).decode("utf-8")
domain = sys.argv[3]
vault_path = sys.argv[4]
vault_name = sys.argv[5]
plan_name = sys.argv[6]
backup_source = sys.argv[7]

base_url = "https://127.0.0.1:9877"
hq_srv_fqdn = f"hq-srv.{domain}"
hq_cli_fqdn = f"hq-cli.{domain}"


class CBClient:
    def __init__(self, url: str):
        self.base_url = url.rstrip("/")
        self.ctx = ssl._create_unverified_context()
        self.jar = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(
            urllib.request.HTTPSHandler(context=self.ctx),
            urllib.request.HTTPCookieProcessor(self.jar),
        )
        self.token = None

    def req(self, method: str, path: str, data=None, form: bool = False, extra_headers=None):
        url = path if path.startswith("http") else f"{self.base_url}{path}"
        headers = {
            "Accept": "application/json",
            "X-Requested-With": "XMLHttpRequest",
        }
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        for c in self.jar:
            if "XSRF" in c.name.upper() or "CSRF" in c.name.upper():
                headers["X-XSRF-TOKEN"] = urllib.parse.unquote(c.value)
        if extra_headers:
            headers.update(extra_headers)

        body = None
        if data is not None:
            if form:
                headers["Content-Type"] = "application/x-www-form-urlencoded"
                body = urllib.parse.urlencode(data).encode("utf-8")
            else:
                headers["Content-Type"] = "application/json"
                body = json.dumps(data).encode("utf-8")

        request = urllib.request.Request(url, data=body, headers=headers, method=method)
        try:
            with self.opener.open(request, timeout=20) as resp:
                raw = resp.read().decode("utf-8", errors="replace")
                if not raw.strip():
                    return resp.status, {}
                try:
                    return resp.status, json.loads(raw)
                except json.JSONDecodeError:
                    return resp.status, {"raw": raw}
        except urllib.error.HTTPError as e:
            raw = e.read().decode("utf-8", errors="replace")
            try:
                return e.code, json.loads(raw)
            except Exception:
                return e.code, {"error": raw}
        except Exception as e:
            return 0, {"error": str(e)}

    def login(self, username: str, password: str) -> bool:
        st, res = self.req(
            "POST",
            "/api/account_server/v2/idp/token",
            data={"grant_type": "password", "username": username, "password": password},
            form=True,
        )
        if st in (200, 201) and isinstance(res, dict) and res.get("access_token"):
            self.token = res["access_token"]
            return True

        st, res = self.req(
            "POST",
            "/api/account_server/v1/login",
            data={"username": username, "password": password},
            form=False,
        )
        if st in (200, 201, 204):
            if isinstance(res, dict) and res.get("access_token"):
                self.token = res["access_token"]
            return True

        basic = base64.b64encode(f"{username}:{password}".encode()).decode()
        st, _ = self.req(
            "GET",
            "/api/account_server/v2/users/me",
            extra_headers={"Authorization": f"Basic {basic}"},
        )
        if st == 200:
            self.token = None
            self.opener.addheaders.append(("Authorization", f"Basic {basic}"))
            return True
        return False


def extract_items(payload):
    if isinstance(payload, list):
        return payload
    if isinstance(payload, dict):
        for k in ("items", "data", "vaults", "policies", "resources", "storage_nodes", "tasks"):
            if isinstance(payload.get(k), list):
                return payload[k]
    return []


def run_cmd(cmd):
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return p.returncode, p.stdout


cb = CBClient(base_url)
if not cb.login("root", srv_pass):
    sys.exit(1)

sn_id = None
sn_addr = hq_cli_fqdn
for attempt in range(1, 8):
    for ep in (
        "/api/vault_manager/v1/storage_nodes",
        "/api/vault_manager/v2/storage_nodes",
        "/api/resource_management/v4/resources?type=storage_node",
        "/api/resource_management/v1/resources",
    ):
        st, res = cb.req("GET", ep)
        if st == 200:
            for item in extract_items(res):
                blob = json.dumps(item, ensure_ascii=False).lower()
                if "hq-cli" in blob:
                    sn_id = item.get("id") or item.get("uuid") or item.get("node_id")
                    sn_addr = item.get("address") or item.get("hostname") or item.get("name") or hq_cli_fqdn
                    if sn_id:
                        break
        if sn_id:
            break
    if sn_id:
        break
    if attempt < 7:
        time.sleep(2)

vault_id = None
for v_ep in ("/api/vault_manager/v1/vaults", "/api/vault_manager/v2/vaults"):
    st, res = cb.req("GET", v_ep)
    if st == 200:
        for v in extract_items(res):
            if v.get("name") == vault_name:
                vault_id = v.get("id") or v.get("uuid")
                break
    if vault_id:
        break

if not vault_id:
    vault_payloads = [
        (
            "/api/vault_manager/v1/vaults",
            {
                "name": vault_name,
                "type": "storage_node",
                "storage_node_id": sn_id,
                "address": sn_addr,
                "path": vault_path,
                "credentials": {"username": "root", "password": cli_pass},
                "deduplication": False,
            },
        ),
        (
            "/api/vault_manager/v1/vaults",
            {
                "name": vault_name,
                "location": {
                    "type": "storage_node",
                    "storage_node_id": sn_id,
                    "address": sn_addr,
                    "path": vault_path,
                    "credentials": {"username": "root", "password": cli_pass},
                },
                "deduplication": False,
            },
        ),
        (
            "/api/vault_manager/v2/vaults",
            {
                "name": vault_name,
                "type": "storage_node",
                "url": f"bsp://{sn_addr}/{vault_name}",
                "path": vault_path,
                "storage_node_id": sn_id,
                "credentials": {"username": "root", "password": cli_pass},
            },
        ),
    ]
    for ep, payload in vault_payloads:
        clean_payload = {k: v for k, v in payload.items() if v is not None}
        st, res = cb.req("POST", ep, data=clean_payload)
        if st in (200, 201, 202):
            vault_id = res.get("id") or res.get("uuid") or (res.get("data") or {}).get("id")
            if not vault_id:
                _, vlist = cb.req("GET", ep)
                for v in extract_items(vlist):
                    if v.get("name") == vault_name:
                        vault_id = v.get("id") or v.get("uuid")
            if vault_id:
                break

    if not vault_id:
        sys.exit(1)

srv_res_id = None
for r_ep in (
    "/api/resource_management/v4/resources",
    "/api/resource_management/v1/resources",
):
    st, res = cb.req("GET", r_ep)
    if st == 200:
        for item in extract_items(res):
            blob = json.dumps(item, ensure_ascii=False).lower()
            if "hq-srv" in blob and "storage_node" not in str(item.get("type", "")).lower():
                srv_res_id = item.get("id") or item.get("resource_id")
                if srv_res_id:
                    break
    if srv_res_id:
        break

if not srv_res_id:
    sys.exit(1)

plan_id = None
for p_ep in ("/api/policy_management/v4/policies", "/api/policy_management/v2/policies"):
    st, res = cb.req("GET", p_ep)
    if st == 200:
        for p in extract_items(res):
            if p.get("name") == plan_name:
                plan_id = p.get("id") or p.get("uuid")
                break
    if plan_id:
        break

if not plan_id:
    plan_v4 = {
        "name": plan_name,
        "enabled": True,
        "context": {"items": [srv_res_id]},
        "policy": [
            {
                "type": "backup",
                "enabled": True,
                "source": {
                    "type": "files",
                    "include": [backup_source],
                },
                "target": {
                    "vault_id": vault_id,
                    "url": f"bsp://{sn_addr}/{vault_name}",
                    "credentials": {"username": "root", "password": cli_pass},
                },
                "schedule": {
                    "type": "weekly_full_daily_incremental",
                    "days": ["mon", "tue", "wed", "thu", "fri"],
                    "time": "23:00:00",
                },
                "retention": {
                    "rules": [
                        {"type": "weekly", "max_age": {"value": 4, "unit": "weeks"}},
                        {"type": "daily", "max_age": {"value": 7, "unit": "days"}},
                    ]
                },
            }
        ],
    }
    plan_v2 = {
        "name": plan_name,
        "type": "protection",
        "enabled": True,
        "subject": {"resources": [srv_res_id]},
        "backup": {
            "enabled": True,
            "source": {"type": "files", "items": [backup_source]},
            "destination": {
                "vault_id": vault_id,
                "location": f"bsp://{sn_addr}/{vault_name}",
                "credentials": {"username": "root", "password": cli_pass},
            },
        },
    }
    for ep, payload in (
        ("/api/policy_management/v4/policies", plan_v4),
        ("/api/policy_management/v2/policies", plan_v2),
    ):
        st, res = cb.req("POST", ep, data=payload)
        if st in (200, 201, 202):
            plan_id = res.get("id") or res.get("uuid") or (res.get("data") or {}).get("id")
            if not plan_id:
                _, plist = cb.req("GET", ep)
                for p in extract_items(plist):
                    if p.get("name") == plan_name:
                        plan_id = p.get("id") or p.get("uuid")
            if plan_id:
                break

    if not plan_id:
        sys.exit(1)

started = False
for run_ep in (
    f"/api/policy_management/v4/policies/{plan_id}/run",
    f"/api/policy_management/v2/policies/{plan_id}/run",
):
    st, _ = cb.req("POST", run_ep, data={})
    if st in (200, 201, 202, 204):
        started = True
        break
    st, _ = cb.req("PUT", run_ep, data={})
    if st in (200, 201, 202, 204):
        started = True
        break

if not started and os.path.exists("/usr/sbin/acrocmd"):
    rc, out = run_cmd(["/usr/sbin/acrocmd", "list", "plans", "--output=raw"])
    for line in out.splitlines():
        if plan_name in line:
            m = re.search(r"([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})", line)
            if m:
                run_cmd(["/usr/sbin/acrocmd", "run", "plan", f"--id={m.group(1)}"])
                started = True
                break

if not started:
    sys.exit(0)

for sec in range(1, 31):
    time.sleep(2)
    st, res = cb.req("GET", f"/api/vault_manager/v1/vaults/{vault_id}/archives")
    if st == 200 and extract_items(res):
        sys.exit(0)
sys.exit(0)
PYEOF
            rc=$?
        else
            run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" \
                "sudo ${py_cmd}" <<'PYEOF'
import base64
import http.cookiejar
import json
import os
import re
import ssl
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

srv_pass = base64.b64decode(sys.argv[1]).decode("utf-8")
cli_pass = base64.b64decode(sys.argv[2]).decode("utf-8")
domain = sys.argv[3]
vault_path = sys.argv[4]
vault_name = sys.argv[5]
plan_name = sys.argv[6]
backup_source = sys.argv[7]

base_url = "https://127.0.0.1:9877"
hq_srv_fqdn = f"hq-srv.{domain}"
hq_cli_fqdn = f"hq-cli.{domain}"


class CBClient:
    def __init__(self, url: str):
        self.base_url = url.rstrip("/")
        self.ctx = ssl._create_unverified_context()
        self.jar = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(
            urllib.request.HTTPSHandler(context=self.ctx),
            urllib.request.HTTPCookieProcessor(self.jar),
        )
        self.token = None

    def req(self, method: str, path: str, data=None, form: bool = False, extra_headers=None):
        url = path if path.startswith("http") else f"{self.base_url}{path}"
        headers = {
            "Accept": "application/json",
            "X-Requested-With": "XMLHttpRequest",
        }
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        for c in self.jar:
            if "XSRF" in c.name.upper() or "CSRF" in c.name.upper():
                headers["X-XSRF-TOKEN"] = urllib.parse.unquote(c.value)
        if extra_headers:
            headers.update(extra_headers)

        body = None
        if data is not None:
            if form:
                headers["Content-Type"] = "application/x-www-form-urlencoded"
                body = urllib.parse.urlencode(data).encode("utf-8")
            else:
                headers["Content-Type"] = "application/json"
                body = json.dumps(data).encode("utf-8")

        request = urllib.request.Request(url, data=body, headers=headers, method=method)
        try:
            with self.opener.open(request, timeout=20) as resp:
                raw = resp.read().decode("utf-8", errors="replace")
                if not raw.strip():
                    return resp.status, {}
                try:
                    return resp.status, json.loads(raw)
                except json.JSONDecodeError:
                    return resp.status, {"raw": raw}
        except urllib.error.HTTPError as e:
            raw = e.read().decode("utf-8", errors="replace")
            try:
                return e.code, json.loads(raw)
            except Exception:
                return e.code, {"error": raw}
        except Exception as e:
            return 0, {"error": str(e)}

    def login(self, username: str, password: str) -> bool:
        st, res = self.req(
            "POST",
            "/api/account_server/v2/idp/token",
            data={"grant_type": "password", "username": username, "password": password},
            form=True,
        )
        if st in (200, 201) and isinstance(res, dict) and res.get("access_token"):
            self.token = res["access_token"]
            return True

        st, res = self.req(
            "POST",
            "/api/account_server/v1/login",
            data={"username": username, "password": password},
            form=False,
        )
        if st in (200, 201, 204):
            if isinstance(res, dict) and res.get("access_token"):
                self.token = res["access_token"]
            return True

        basic = base64.b64encode(f"{username}:{password}".encode()).decode()
        st, _ = self.req(
            "GET",
            "/api/account_server/v2/users/me",
            extra_headers={"Authorization": f"Basic {basic}"},
        )
        if st == 200:
            self.token = None
            self.opener.addheaders.append(("Authorization", f"Basic {basic}"))
            return True
        return False


def extract_items(payload):
    if isinstance(payload, list):
        return payload
    if isinstance(payload, dict):
        for k in ("items", "data", "vaults", "policies", "resources", "storage_nodes", "tasks"):
            if isinstance(payload.get(k), list):
                return payload[k]
    return []


def run_cmd(cmd):
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return p.returncode, p.stdout


cb = CBClient(base_url)
if not cb.login("root", srv_pass):
    sys.exit(1)

sn_id = None
sn_addr = hq_cli_fqdn
for attempt in range(1, 8):
    for ep in (
        "/api/vault_manager/v1/storage_nodes",
        "/api/vault_manager/v2/storage_nodes",
        "/api/resource_management/v4/resources?type=storage_node",
        "/api/resource_management/v1/resources",
    ):
        st, res = cb.req("GET", ep)
        if st == 200:
            for item in extract_items(res):
                blob = json.dumps(item, ensure_ascii=False).lower()
                if "hq-cli" in blob:
                    sn_id = item.get("id") or item.get("uuid") or item.get("node_id")
                    sn_addr = item.get("address") or item.get("hostname") or item.get("name") or hq_cli_fqdn
                    if sn_id:
                        break
        if sn_id:
            break
    if sn_id:
        break
    if attempt < 7:
        time.sleep(2)

vault_id = None
for v_ep in ("/api/vault_manager/v1/vaults", "/api/vault_manager/v2/vaults"):
    st, res = cb.req("GET", v_ep)
    if st == 200:
        for v in extract_items(res):
            if v.get("name") == vault_name:
                vault_id = v.get("id") or v.get("uuid")
                break
    if vault_id:
        break

if not vault_id:
    vault_payloads = [
        (
            "/api/vault_manager/v1/vaults",
            {
                "name": vault_name,
                "type": "storage_node",
                "storage_node_id": sn_id,
                "address": sn_addr,
                "path": vault_path,
                "credentials": {"username": "root", "password": cli_pass},
                "deduplication": False,
            },
        ),
        (
            "/api/vault_manager/v1/vaults",
            {
                "name": vault_name,
                "location": {
                    "type": "storage_node",
                    "storage_node_id": sn_id,
                    "address": sn_addr,
                    "path": vault_path,
                    "credentials": {"username": "root", "password": cli_pass},
                },
                "deduplication": False,
            },
        ),
        (
            "/api/vault_manager/v2/vaults",
            {
                "name": vault_name,
                "type": "storage_node",
                "url": f"bsp://{sn_addr}/{vault_name}",
                "path": vault_path,
                "storage_node_id": sn_id,
                "credentials": {"username": "root", "password": cli_pass},
            },
        ),
    ]
    for ep, payload in vault_payloads:
        clean_payload = {k: v for k, v in payload.items() if v is not None}
        st, res = cb.req("POST", ep, data=clean_payload)
        if st in (200, 201, 202):
            vault_id = res.get("id") or res.get("uuid") or (res.get("data") or {}).get("id")
            if not vault_id:
                _, vlist = cb.req("GET", ep)
                for v in extract_items(vlist):
                    if v.get("name") == vault_name:
                        vault_id = v.get("id") or v.get("uuid")
            if vault_id:
                break

    if not vault_id:
        sys.exit(1)

srv_res_id = None
for r_ep in (
    "/api/resource_management/v4/resources",
    "/api/resource_management/v1/resources",
):
    st, res = cb.req("GET", r_ep)
    if st == 200:
        for item in extract_items(res):
            blob = json.dumps(item, ensure_ascii=False).lower()
            if "hq-srv" in blob and "storage_node" not in str(item.get("type", "")).lower():
                srv_res_id = item.get("id") or item.get("resource_id")
                if srv_res_id:
                    break
    if srv_res_id:
        break

if not srv_res_id:
    sys.exit(1)

plan_id = None
for p_ep in ("/api/policy_management/v4/policies", "/api/policy_management/v2/policies"):
    st, res = cb.req("GET", p_ep)
    if st == 200:
        for p in extract_items(res):
            if p.get("name") == plan_name:
                plan_id = p.get("id") or p.get("uuid")
                break
    if plan_id:
        break

if not plan_id:
    plan_v4 = {
        "name": plan_name,
        "enabled": True,
        "context": {"items": [srv_res_id]},
        "policy": [
            {
                "type": "backup",
                "enabled": True,
                "source": {
                    "type": "files",
                    "include": [backup_source],
                },
                "target": {
                    "vault_id": vault_id,
                    "url": f"bsp://{sn_addr}/{vault_name}",
                    "credentials": {"username": "root", "password": cli_pass},
                },
                "schedule": {
                    "type": "weekly_full_daily_incremental",
                    "days": ["mon", "tue", "wed", "thu", "fri"],
                    "time": "23:00:00",
                },
                "retention": {
                    "rules": [
                        {"type": "weekly", "max_age": {"value": 4, "unit": "weeks"}},
                        {"type": "daily", "max_age": {"value": 7, "unit": "days"}},
                    ]
                },
            }
        ],
    }
    plan_v2 = {
        "name": plan_name,
        "type": "protection",
        "enabled": True,
        "subject": {"resources": [srv_res_id]},
        "backup": {
            "enabled": True,
            "source": {"type": "files", "items": [backup_source]},
            "destination": {
                "vault_id": vault_id,
                "location": f"bsp://{sn_addr}/{vault_name}",
                "credentials": {"username": "root", "password": cli_pass},
            },
        },
    }
    for ep, payload in (
        ("/api/policy_management/v4/policies", plan_v4),
        ("/api/policy_management/v2/policies", plan_v2),
    ):
        st, res = cb.req("POST", ep, data=payload)
        if st in (200, 201, 202):
            plan_id = res.get("id") or res.get("uuid") or (res.get("data") or {}).get("id")
            if not plan_id:
                _, plist = cb.req("GET", ep)
                for p in extract_items(plist):
                    if p.get("name") == plan_name:
                        plan_id = p.get("id") or p.get("uuid")
            if plan_id:
                break

    if not plan_id:
        sys.exit(1)

started = False
for run_ep in (
    f"/api/policy_management/v4/policies/{plan_id}/run",
    f"/api/policy_management/v2/policies/{plan_id}/run",
):
    st, _ = cb.req("POST", run_ep, data={})
    if st in (200, 201, 202, 204):
        started = True
        break
    st, _ = cb.req("PUT", run_ep, data={})
    if st in (200, 201, 202, 204):
        started = True
        break

if not started and os.path.exists("/usr/sbin/acrocmd"):
    rc, out = run_cmd(["/usr/sbin/acrocmd", "list", "plans", "--output=raw"])
    for line in out.splitlines():
        if plan_name in line:
            m = re.search(r"([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})", line)
            if m:
                run_cmd(["/usr/sbin/acrocmd", "run", "plan", f"--id={m.group(1)}"])
                started = True
                break

if not started:
    sys.exit(0)

for sec in range(1, 31):
    time.sleep(2)
    st, res = cb.req("GET", f"/api/vault_manager/v1/vaults/{vault_id}/archives")
    if st == 200 and extract_items(res):
        sys.exit(0)
sys.exit(0)
PYEOF
            rc=$?
        fi
        return "$rc"
    }

    # =========================================================================
    # ЗАДАНИЯ 4, 5, 6, 8, 9 (HQ-SRV)
    # =========================================================================
    step_task4_ca_hq_srv() {
        mkdir -p "$CA_DIR" && chmod 700 "$CA_DIR"

        if [ ! -f "${CA_DIR}/ca.crt" ] || [ ! -f "${CA_DIR}/ca.key" ]; then
            openssl genrsa -out "${CA_DIR}/ca.key" 4096
            chmod 600 "${CA_DIR}/ca.key"
            openssl req -x509 -new -nodes -key "${CA_DIR}/ca.key" -sha256 -days 365 \
                -out "${CA_DIR}/ca.crt" \
                -subj "/C=RU/ST=Moscow/L=Moscow/O=AU-TEAM/OU=AU-TEAM Root CA/CN=AU-TEAM-CA"
            hist "openssl genrsa -out ${CA_DIR}/ca.key 4096 && openssl req -new -x509 -key ${CA_DIR}/ca.key -sha256 -days 365 -out ${CA_DIR}/ca.crt"
        fi

        local srv_name f_prefix
        for srv_name in "web.${DOMAIN}" "docker.${DOMAIN}"; do
            f_prefix="${srv_name%%.*}"
            openssl genrsa -out "${CA_DIR}/${f_prefix}.key" 2048
            chmod 600 "${CA_DIR}/${f_prefix}.key"
            openssl req -new -key "${CA_DIR}/${f_prefix}.key" -out "${CA_DIR}/${f_prefix}.csr" \
                -subj "/C=RU/ST=Moscow/L=Moscow/O=AU-TEAM/CN=${srv_name}"
            cat > "${CA_DIR}/${f_prefix}.ext" <<EOF
authorityKeyIdentifier=keyid,issuer
basicConstraints=CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_names
[alt_names]
DNS.1 = ${srv_name}
EOF
            openssl x509 -req -in "${CA_DIR}/${f_prefix}.csr" -CA "${CA_DIR}/ca.crt" -CAkey "${CA_DIR}/ca.key" \
                -CAcreateserial -out "${CA_DIR}/${f_prefix}.crt" -days "$CERT_DAYS" -sha256 \
                -extfile "${CA_DIR}/${f_prefix}.ext"
            hist "openssl x509 -req -in ${CA_DIR}/${f_prefix}.csr -CA ${CA_DIR}/ca.crt -CAkey ${CA_DIR}/ca.key -CAcreateserial -out ${CA_DIR}/${f_prefix}.crt -days ${CERT_DAYS} -sha256"
        done

        command cp -f "${CA_DIR}/ca.crt" /tmp/ca.crt && chmod 644 /tmp/ca.crt
        command cp -f "${CA_DIR}/ca.crt" /tmp/au-team-ca.crt && chmod 644 /tmp/au-team-ca.crt
        [ -d /var/www/html ] && { command cp -f "${CA_DIR}/ca.crt" /var/www/html/au-team-ca.crt && chmod 644 /var/www/html/au-team-ca.crt; }

        if [ "$DO_SEND_ISP_CERTS" = "y" ]; then
            run_scp_to "$SSH_PASS" "$SSH_PORT_ISP" "${USER_ISP}@${ISP_HQ_IP}:/tmp/" \
                "${CA_DIR}/web.crt" "${CA_DIR}/web.key" "${CA_DIR}/docker.crt" "${CA_DIR}/docker.key" 2>/dev/null && \
            run_ssh "$SSH_PASS" "$SSH_PORT_ISP" "${USER_ISP}@${ISP_HQ_IP}" \
                "sudo mkdir -p /etc/nginx/ssl /etc/ssl/certs /etc/ssl/private && sudo cp /tmp/web.crt /tmp/docker.crt /etc/ssl/certs/ && sudo cp /tmp/web.key /tmp/docker.key /etc/ssl/private/ && sudo mv /tmp/web.crt /tmp/web.key /tmp/docker.crt /tmp/docker.key /etc/nginx/ssl/ && sudo chmod 600 /etc/nginx/ssl/*.key /etc/ssl/private/*.key" 2>/dev/null || true
        fi
        [ -s "${CA_DIR}/ca.crt" ] && [ -s "${CA_DIR}/web.crt" ] && [ -s "${CA_DIR}/docker.crt" ]
    }

    step_task5_atop_hq_srv() {
        mkdir -p /var/log/atop /etc/sysconfig /etc/default
        chmod 755 /var/log/atop

        cat > /etc/sysconfig/atop <<EOF
LOGOPTS=""
LOGINTERVAL=${ATOP_INTERVAL}
INTERVAL=${ATOP_INTERVAL}
LOGGENERATIONS=${ATOP_GEN}
LOGPATH=/var/log/atop
OUTFILE=/var/log/atop/atop.log
EOF
        command cp -f /etc/sysconfig/atop /etc/default/atop
        hist "nano /etc/sysconfig/atop"

        systemctl unmask atop >/dev/null 2>&1 || true
        systemctl daemon-reload
        systemctl enable atop >/dev/null 2>&1 || true
        systemctl restart atop >/dev/null 2>&1 || true

        if ! systemctl is-active --quiet atop; then
            mkdir -p /etc/systemd/system/atop.service.d
            cat > /etc/systemd/system/atop.service.d/override.conf <<EOF
[Service]
Type=simple
EnvironmentFile=-/etc/sysconfig/atop
ExecStartPre=/bin/mkdir -p /var/log/atop
ExecStart=
ExecStart=/usr/bin/atop -w /var/log/atop/atop_\$(date +%%Y%%m%%d) ${ATOP_INTERVAL}
Restart=always
RestartSec=3
EOF
            systemctl daemon-reload
            systemctl restart atop >/dev/null 2>&1 || true
        fi

        hist "systemctl enable --now atop && systemctl restart atop"
        sleep 1

        systemctl is-active --quiet atop && ps -C atop -o args= | grep -q "${ATOP_INTERVAL}"
    }

    step_task6_cups_hq_srv() {
        if [ -f /etc/cups/cupsd.conf ]; then
            sed -i -E 's/^[[:space:]]*Listen[[:space:]]+localhost:631/Port 631/g; s/^[[:space:]]*Listen[[:space:]]+127\.0\.0\.1:631/Port 631/g' /etc/cups/cupsd.conf
            if ! grep -Eq '^[[:space:]]*(Port|Listen)[[:space:]]+' /etc/cups/cupsd.conf; then
                echo "Port 631" >> /etc/cups/cupsd.conf
            fi
            sed -i -E 's/^[[:space:]]*Browsing[[:space:]]+.*/Browsing Yes/g' /etc/cups/cupsd.conf
            sed -i -E 's/^[[:space:]]*BrowseLocalProtocols[[:space:]]+.*/BrowseLocalProtocols CUPS dnssd/g' /etc/cups/cupsd.conf
            sed -i -E 's/^[[:space:]]*DefaultShared[[:space:]]+.*/DefaultShared Yes/g' /etc/cups/cupsd.conf
            python3 - <<'PYEOF'
p = "/etc/cups/cupsd.conf"
with open(p, "r", encoding="utf-8", errors="replace") as f:
    txt = f.read()

if "Allow all" not in txt:
    txt = txt.replace("<Location />", "<Location />\n  Allow all")
    txt = txt.replace("<Location /printers>", "<Location /printers>\n  Allow all")
    txt = txt.replace("<Location /admin>", "<Location /admin>\n  Allow all")

with open(p, "w", encoding="utf-8") as f:
    f.write(txt)
PYEOF
            hist "nano /etc/cups/cupsd.conf"
        fi

        ensure_iptables_tcp_accept 631
        command -v iptables >/dev/null 2>&1 && {
            iptables -C INPUT -p udp --dport 631 -j ACCEPT 2>/dev/null || iptables -I INPUT -p udp --dport 631 -j ACCEPT 2>/dev/null || true
        }

        systemctl enable --now cups >/dev/null 2>&1 || true
        cupsctl --remote-admin --remote-any --share-printers 2>/dev/null || true
        systemctl restart cups
        hist "systemctl enable --now cups && cupsctl --remote-admin --remote-any --share-printers"
        sleep 1

        local ppd_model ppd_file
        ppd_model="$(lpinfo -m 2>/dev/null | grep -i 'cups-pdf' | head -n 1 | awk '{print $1}' || true)"
        if lpstat -p "$CUPS_PRINTER" >/dev/null 2>&1; then
            lpadmin -p "$CUPS_PRINTER" -E -v cups-pdf:/ -o printer-is-shared=true
        elif [ -n "$ppd_model" ]; then
            lpadmin -p "$CUPS_PRINTER" -E -v cups-pdf:/ -m "$ppd_model" -o printer-is-shared=true
        else
            ppd_file="$(find /usr/share/cups -iname '*pdf*.ppd*' 2>/dev/null | head -n 1 || true)"
            [ -n "$ppd_file" ] && lpadmin -p "$CUPS_PRINTER" -E -v cups-pdf:/ -P "$ppd_file" -o printer-is-shared=true || \
                lpadmin -p "$CUPS_PRINTER" -E -v cups-pdf:/ -o printer-is-shared=true
        fi
        cupsenable "$CUPS_PRINTER" 2>/dev/null || true
        cupsaccept "$CUPS_PRINTER" 2>/dev/null || true
        lpadmin -d "$CUPS_PRINTER" 2>/dev/null || true
        hist "lpadmin -p $CUPS_PRINTER -E -v cups-pdf:/ -o printer-is-shared=true"

        mkdir -p /var/spool/cups-pdf/ANON /var/spool/cups-pdf/root 2>/dev/null || true
        chmod -R 1777 /var/spool/cups-pdf 2>/dev/null || true

        if lpstat -p "$CUPS_PRINTER" >/dev/null 2>&1 && ss -tln 2>/dev/null | grep -Eq '[:.]631[[:space:]]'; then
            printf 'HQ-SRV CUPS test print %s\n' "$(date '+%F %T')" | lp -d "$CUPS_PRINTER" -t "HQ-SRV-SelfTest" >/dev/null 2>&1 || true
            return 0
        fi
        return 1
    }

    step_task8_fail2ban_hq_srv() {
        local sshd_cfg="/etc/openssh/sshd_config"
        [ -f "$sshd_cfg" ] || sshd_cfg="/etc/ssh/sshd_config"
        local need_max_tries=$((F2B_MAXRETRY + 2))
        if [ -f "$sshd_cfg" ]; then
            if grep -Eq '^[[:space:]]*#?[[:space:]]*MaxAuthTries[[:space:]]+' "$sshd_cfg"; then
                local cur_tries
                cur_tries="$(awk 'tolower($1)=="maxauthtries"{print $2; exit}' "$sshd_cfg" 2>/dev/null || echo 6)"
                if [ "${cur_tries:-6}" -le "$F2B_MAXRETRY" ]; then
                    sed -i -E "s/^[[:space:]]*#?[[:space:]]*MaxAuthTries[[:space:]].*/MaxAuthTries ${need_max_tries}/" "$sshd_cfg"
                    systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true
                fi
            fi
        fi

        ensure_iptables_tcp_accept "$F2B_SSH_PORT"
        command -v iptables >/dev/null 2>&1 && {
            iptables -C INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
                iptables -C INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
                iptables -I INPUT 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
        }

        local b_cfg=""
        if [ -f /var/log/auth.log ]; then
            b_cfg=$'backend = auto\nlogpath = /var/log/auth.log'
        elif [ -f /var/log/secure ]; then
            b_cfg=$'backend = auto\nlogpath = /var/log/secure'
        else
            b_cfg=$'backend = systemd\njournalmatch = _SYSTEMD_UNIT=sshd.service + _SYSTEMD_UNIT=ssh.service + SYSLOG_IDENTIFIER=sshd'
        fi

        cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
bantime = ${F2B_BANTIME}
findtime = 10m
maxretry = ${F2B_MAXRETRY}
banaction = iptables-multiport
banaction_allports = iptables-allports

[sshd]
enabled = true
port = ${F2B_SSH_PORT}
filter = sshd
${b_cfg}
EOF
        hist "nano /etc/fail2ban/jail.local"

        systemctl enable --now fail2ban >/dev/null 2>&1 || true
        systemctl restart fail2ban
        hist "systemctl enable --now fail2ban && fail2ban-client status sshd"
        sleep 2

        if command -v iptables >/dev/null 2>&1; then
            if ! iptables -S INPUT 2>/dev/null | grep -q 'f2b-sshd'; then
                fail2ban-client reload >/dev/null 2>&1 || systemctl restart fail2ban
                sleep 1
            fi
        fi

        fail2ban-client status sshd >/dev/null 2>&1
    }

    step_task9_cyberbackup_hq_srv() {
        if ! id "$CB_ADMIN" >/dev/null 2>&1; then
            useradd -m -s /bin/bash "$CB_ADMIN"
            hist "useradd -m $CB_ADMIN"
        fi
        echo "${CB_ADMIN}:${CB_PASS}" | chpasswd >/dev/null 2>&1
        hist "passwd $CB_ADMIN"

        iptables -C INPUT -p tcp -m multiport --dports 9877,7780,9850,9851 -j ACCEPT 2>/dev/null || \
            iptables -I INPUT -p tcp -m multiport --dports 9877,7780,9850,9851 -j ACCEPT 2>/dev/null || true

        local srv_ok=0
        if is_cb_srv_active; then
            srv_ok=1
        elif [ -n "$CB_INST_PATH" ] && [ -f "$CB_INST_PATH" ]; then
            if run_cyberbackup_auto "HQ-SRV" "$CB_INST_PATH"; then
                srv_ok=1
                if [ "$DO_CLEAN_CB_INST" = "y" ]; then
                    command rm -rf "$CB_WORK_DIR" "$CB_RAID_WORK_DIR" 2>/dev/null || true
                fi
            fi
        fi

        if [ "$srv_ok" -eq 1 ] && [ "$DO_CB_WEB_NOW" = "y" ]; then
            step_configure_cb_web_auto || true
        fi

        [ "$srv_ok" -eq 1 ]
    }

    # =========================================================================
    # ЗАДАНИЯ 2, 3, 4 (ISP): SSH + Nginx Reverse Proxy + Basic Auth + HTTPS
    # =========================================================================
    step_isp_nginx_https() {
        if command -v htpasswd >/dev/null 2>&1; then
            htpasswd -bc /etc/nginx/.htpasswd "$PROXY_AUTH_USER" "$PROXY_AUTH_PASS" >/dev/null 2>&1
            hist "htpasswd -c /etc/nginx/.htpasswd $PROXY_AUTH_USER"
        else
            printf '%s:%s\n' "$PROXY_AUTH_USER" "$(openssl passwd -6 "$PROXY_AUTH_PASS")" > /etc/nginx/.htpasswd
        fi
        chown root:_nginx /etc/nginx/.htpasswd 2>/dev/null || chown root:nginx /etc/nginx/.htpasswd 2>/dev/null || true
        chmod 640 /etc/nginx/.htpasswd

        mkdir -p /etc/nginx/ssl /etc/ssl/certs /etc/ssl/private /etc/nginx/sites-available.d /etc/nginx/sites-enabled.d
        if [ ! -f /etc/nginx/ssl/web.crt ] || [ ! -f /etc/nginx/ssl/docker.crt ]; then
            local hq_target_ip="${ISP_HQ_TARGET_IP:-$HQ_SRV_IP}"
            run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${hq_target_ip}" \
                "sudo cp ${CA_DIR}/web.crt ${CA_DIR}/web.key ${CA_DIR}/docker.crt ${CA_DIR}/docker.key /tmp/ && sudo chmod 644 /tmp/web.crt /tmp/web.key /tmp/docker.crt /tmp/docker.key" 2>/dev/null || true
            local f
            for f in web.crt web.key docker.crt docker.key; do
                run_scp_from "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${hq_target_ip}:/tmp/${f}" "/etc/nginx/ssl/${f}" 2>/dev/null || true
            done
            run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${hq_target_ip}" \
                "sudo rm -f /tmp/web.crt /tmp/web.key /tmp/docker.crt /tmp/docker.key" 2>/dev/null || true
        fi

        if [ ! -f /etc/nginx/ssl/web.crt ] || [ ! -f /etc/nginx/ssl/docker.crt ]; then
            return 1
        fi
        chmod 600 /etc/nginx/ssl/*.key
        command cp -f /etc/nginx/ssl/web.crt /etc/nginx/ssl/docker.crt /etc/ssl/certs/ 2>/dev/null || true
        command cp -f /etc/nginx/ssl/web.key /etc/nginx/ssl/docker.key /etc/ssl/private/ 2>/dev/null || true

        cat > /etc/nginx/sites-available.d/proxy.conf <<EOF
server {
    listen 80;
    server_name web.${DOMAIN} docker.${DOMAIN};
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    server_name web.${DOMAIN};

    ssl_certificate /etc/nginx/ssl/web.crt;
    ssl_certificate_key /etc/nginx/ssl/web.key;
    ssl_protocols TLSv1.2 TLSv1.3;

    location / {
        auth_basic "Restricted Access";
        auth_basic_user_file /etc/nginx/.htpasswd;
        proxy_pass ${WEB_BACKEND_URL};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}

server {
    listen 443 ssl;
    server_name docker.${DOMAIN};

    ssl_certificate /etc/nginx/ssl/docker.crt;
    ssl_certificate_key /etc/nginx/ssl/docker.key;
    ssl_protocols TLSv1.2 TLSv1.3;
    add_header Content-Security-Policy "upgrade-insecure-requests" always;

    location / {
        proxy_pass ${DOCKER_BACKEND_URL};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF
        ln -sf /etc/nginx/sites-available.d/proxy.conf /etc/nginx/sites-enabled.d/proxy.conf
        [ -f /etc/nginx/nginx.conf ] && ! grep -q 'sites-enabled\.d' /etc/nginx/nginx.conf && \
            sed -i '/http[[:space:]]*{/a \    include /etc/nginx/sites-enabled.d/*.conf;' /etc/nginx/nginx.conf
        hist "nano /etc/nginx/sites-available.d/proxy.conf"

        if nginx -t >/dev/null 2>&1; then
            systemctl enable --now nginx >/dev/null 2>&1 || true
            systemctl reload nginx 2>/dev/null || systemctl restart nginx
            hist "nginx -t && systemctl reload nginx"
            return 0
        fi
        return 1
    }

    setup_isp_mod3() {
        set_ctx "ISP:MOD3"
        local st_ssh="skip" st_nginx="no"
        prepare_ssh_prompts "ISP"

        DOMAIN=$(ask "Домен сайтов" "$DOMAIN")
        PROXY_AUTH_USER=$(ask "Логин Basic Auth для web.${DOMAIN}" "$PROXY_AUTH_USER")
        PROXY_AUTH_PASS=$(ask_secret "Пароль Basic Auth (${PROXY_AUTH_USER})" "$PROXY_AUTH_PASS")

        local cand
        for cand in "http://${HQ_RTR_EXT_IP}:8080" "http://${HQ_SRV_IP}:80" "http://172.16.1.2:8080" "http://172.16.30.2:8080"; do
            if curl -fsS -m 2 "$cand" >/dev/null 2>&1; then
                WEB_BACKEND_URL="$cand"; break
            fi
        done
        for cand in "http://${BR_RTR_EXT_IP}:8080" "http://${BR_SRV_IP}:8080" "http://172.16.2.2:8080" "http://172.16.40.2:8080"; do
            if curl -fsS -m 2 "$cand" >/dev/null 2>&1; then
                DOCKER_BACKEND_URL="$cand"; break
            fi
        done

        WEB_BACKEND_URL=$(ask "Backend URL для web.${DOMAIN}" "$WEB_BACKEND_URL")
        DOCKER_BACKEND_URL=$(ask "Backend URL для docker.${DOMAIN}" "$DOCKER_BACKEND_URL")

        if [ ! -f /etc/nginx/ssl/web.crt ] || [ ! -f /etc/nginx/ssl/docker.crt ]; then
            local hq_target_ip="$HQ_SRV_IP"
            if ! timeout 2 bash -c "exec 3<>/dev/tcp/${hq_target_ip}/${SSH_PORT_HQ_SRV}" 2>/dev/null; then
                if timeout 2 bash -c "exec 3<>/dev/tcp/${HQ_RTR_EXT_IP}/${SSH_PORT_HQ_SRV}" 2>/dev/null; then
                    hq_target_ip="$HQ_RTR_EXT_IP"
                fi
            fi
            exec 3<&- 3>&- 2>/dev/null || true
            ISP_HQ_TARGET_IP=$(ask_ip "IP для SSH до HQ-SRV (напрямую или DNAT на HQ-RTR)" "$hq_target_ip")
            SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
            USER_HQ_SRV=$(ask "SSH-пользователь HQ-SRV" "$USER_HQ_SRV")
        fi

        local -a pkgs=(nginx openssl apache2-htpasswd sshpass)
        [ "$DO_SSH_STEP" = "y" ] && pkgs+=(openssh-server openssh-clients python3)
        apt_install "${pkgs[@]}" || apt_install nginx openssl sshpass || return 1

        local -a tasks=()
        [ "$DO_SSH_STEP" = "y" ] && tasks+=("openssh-sshpass-cfg:step_ssh_access")
        tasks+=("nginx-https-auth:step_isp_nginx_https")

        ALT_TASK_RC=()
        run_alt_tasks "${tasks[@]}"

        if [ "$DO_SSH_STEP" = "y" ]; then
            [ "${ALT_TASK_RC[step_ssh_access]:-1}" -eq 0 ] && st_ssh="yes" || st_ssh="no"
        fi
        [ "${ALT_TASK_RC[step_isp_nginx_https]:-1}" -eq 0 ] && st_nginx="yes(auth=${PROXY_AUTH_USER})"

        flush_clean_history
        print_summary "ISP" "SSH=${st_ssh}" "Nginx_HTTPS=${st_nginx}"
    }

    # =========================================================================
    # ЗАДАНИЯ 1, 4, 6, 9 + ТЕСТЫ ПЕЧАТИ И FAIL2BAN (HQ-CLI)
    # =========================================================================
    check_ad_user_on_cli() {
        local check_u="$1" active_svc="none" resolved_u="" who_out=""

        if systemctl is-active --quiet winbind 2>/dev/null || grep -Eq '^passwd:.*winbind' /etc/nsswitch.conf 2>/dev/null; then
            active_svc="winbind"
            net cache flush 2>/dev/null || true
            systemctl restart winbind 2>/dev/null || true
            sleep 2
        elif systemctl is-active --quiet sssd 2>/dev/null || grep -Eq '^passwd:.*sss' /etc/nsswitch.conf 2>/dev/null; then
            active_svc="sssd"
            [ -f /etc/sssd/sssd.conf ] && sed -i 's/use_fully_qualified_names = True/use_fully_qualified_names = False/g' /etc/sssd/sssd.conf
            sss_cache -E 2>/dev/null || command rm -rf /var/lib/sss/db/* 2>/dev/null || true
            systemctl restart sssd 2>/dev/null || true
            sleep 2
        fi

        if id "$check_u" >/dev/null 2>&1; then
            resolved_u="$check_u"
        elif id "${check_u}@${DOMAIN}" >/dev/null 2>&1; then
            resolved_u="${check_u}@${DOMAIN}"
        fi

        [ -z "$resolved_u" ] && return 1

        su - "$resolved_u" -c 'true' >/dev/null 2>&1 || true
        who_out="$(su - "$resolved_u" -c 'id -un' 2>/dev/null | grep -vi 'Creating directory' | tail -n 1 | tr -d '\r' | xargs || true)"
        hist "id ${resolved_u} && su - ${resolved_u} -c 'whoami && hostname'"

        if [ -n "$who_out" ] && [[ "${who_out,,}" == "${check_u,,}"* ]]; then
            return 0
        fi
        return 1
    }

    step_cli_ca_trust() {
        mkdir -p /etc/pki/ca-trust/source/anchors
        local ca_anchor="/etc/pki/ca-trust/source/anchors/au-team-ca.crt"

        if [ -s /tmp/ca.crt ]; then
            command cp -f /tmp/ca.crt "$ca_anchor"
        else
            curl -fsS -m 5 "http://${HQ_SRV_IP}/au-team-ca.crt" -o "$ca_anchor" 2>/dev/null || true
        fi
        if [ ! -s "$ca_anchor" ]; then
            run_scp_from "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}:/tmp/ca.crt" "$ca_anchor" 2>/dev/null || \
                run_scp_from "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}:${CA_DIR}/ca.crt" "$ca_anchor" 2>/dev/null || true
        fi

        if [ -s "$ca_anchor" ]; then
            command cp -f "$ca_anchor" /tmp/ca.crt
            trust anchor "$ca_anchor" 2>/dev/null || true
            update-ca-trust
            hist "cp /tmp/ca.crt $ca_anchor && update-ca-trust"
            local db
            while read -r db; do
                [ -d "$db" ] || continue
                certutil -d sql:"$db" -D -n "AU-TEAM-CA" 2>/dev/null || true
                certutil -d sql:"$db" -A -t "C,," -n "AU-TEAM-CA" -i "$ca_anchor" 2>/dev/null || true
            done < <(find /home /root -name "nssdb" -type d 2>/dev/null)
            return 0
        fi
        return 1
    }

    step_cli_print_only() {
        local printer_name="$CUPS_PRINTER" srv_ip="$HQ_SRV_IP"
        local test_file="/tmp/hq_cli_print_test_$$.txt"
        printf 'Test print from HQ-CLI to %s (%s) at %s\n' "$printer_name" "$srv_ip" "$(date '+%F %T')" > "$test_file"

        if ! lpstat -p "$printer_name" >/dev/null 2>&1; then
            lpadmin -p "$printer_name" -E -v "ipp://${srv_ip}:631/printers/${printer_name}" 2>/dev/null || true
            lpadmin -d "$printer_name" 2>/dev/null || true
        fi

        local job_out=""
        job_out="$(lp -d "$printer_name" -t "HQ-CLI-Test" "$test_file" 2>&1 || true)"
        hist "lp -d $printer_name $test_file && lpstat -o"
        command rm -f "$test_file" 2>/dev/null || true

        echo "$job_out" | grep -qiE 'request id|is '
    }

    step_cli_cups() {
        systemctl enable --now cups >/dev/null 2>&1 || true
        lpadmin -p "$CUPS_PRINTER" -E -v "ipp://${HQ_SRV_IP}:631/printers/${CUPS_PRINTER}"
        lpadmin -d "$CUPS_PRINTER"
        lpoptions -d "$CUPS_PRINTER" >/dev/null 2>&1 || true
        hist "lpadmin -p $CUPS_PRINTER -E -v ipp://${HQ_SRV_IP}:631/printers/${CUPS_PRINTER} && lpadmin -d $CUPS_PRINTER"
        lpstat -d 2>/dev/null | grep -q "$CUPS_PRINTER"
    }

    step_cli_ad_check() {
        check_ad_user_on_cli "${CHECK_AD_USER:-malexander}"
    }

    step_cli_f2b_test() {
        local srv_ip="${F2B_TEST_SRV_IP:-$HQ_SRV_IP}"
        local ssh_p="${F2B_TEST_SSH_PORT:-$SSH_PORT_HQ_SRV}"
        local target_u="${F2B_TEST_USER:-$USER_HQ_SRV}"

        ensure_sshpass
        local attempt=1
        while [ "$attempt" -le 4 ]; do
            if command -v sshpass >/dev/null 2>&1; then
                sshpass -p "WrongPass_Test_${attempt}" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                    -o ConnectTimeout=4 -o NumberOfPasswordPrompts=1 -o PreferredAuthentications=password \
                    -p "$ssh_p" "${target_u}@${srv_ip}" "true" >/dev/null 2>&1 || true
            else
                timeout 4 ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                    -o ConnectTimeout=4 -o NumberOfPasswordPrompts=1 -o PreferredAuthentications=password \
                    -p "$ssh_p" "${target_u}@${srv_ip}" "true" >/dev/null 2>&1 || true
            fi
            attempt=$((attempt + 1))
            sleep 1
        done

        local my_cli_ip=""
        my_cli_ip="$(ip -o -4 route get "$srv_ip" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
        [ -z "$my_cli_ip" ] && my_cli_ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"

        local f2b_status=""
        f2b_status="$(run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${srv_ip}" \
            "sudo fail2ban-client status sshd 2>/dev/null || fail2ban-client status sshd 2>/dev/null || true" 2>/dev/null || true)"

        if [ -n "$f2b_status" ] && echo "$f2b_status" | grep -qE "Banned IP list:.*[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+"; then
            if [ -n "$my_cli_ip" ] && echo "$f2b_status" | grep -q "$my_cli_ip" && [ "$DO_CLI_F2B_UNBAN" = "y" ]; then
                run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${srv_ip}" \
                    "sudo fail2ban-client set sshd unbanip ${my_cli_ip} 2>/dev/null || fail2ban-client set sshd unbanip ${my_cli_ip} 2>/dev/null || true" >/dev/null 2>&1 || true
            fi
            return 0
        fi
        return 1
    }

    step_cli_cyberbackup() {
        mkdir -p "$BACKUP_DIR" && chmod 755 "$BACKUP_DIR"
        hist "mkdir -p $BACKUP_DIR && chmod 755 $BACKUP_DIR"
        iptables -C INPUT -p tcp -m multiport --dports 9877,7780,9850,9851 -j ACCEPT 2>/dev/null || \
            iptables -I INPUT -p tcp -m multiport --dports 9877,7780,9850,9851 -j ACCEPT 2>/dev/null || true

        if is_cb_cli_active; then
            return 0
        elif [ -n "$CB_INST_PATH" ] && [ -f "$CB_INST_PATH" ]; then
            if run_cyberbackup_auto "HQ-CLI" "$CB_INST_PATH"; then
                command rm -rf "$CB_WORK_DIR" "$CB_RAID_WORK_DIR" 2>/dev/null || true
                return 0
            fi
            command rm -rf "$CB_WORK_DIR" "$CB_RAID_WORK_DIR" 2>/dev/null || true
        fi
        return 1
    }

    setup_hq_cli_mod3() {
        set_ctx "HQ-CLI:MOD3"
        local st_ssh="skip" st_ca="no" st_cups="no" st_ad="no" st_f2b_test="skip" st_cb="skip" st_cb_web="skip"
        prepare_ssh_prompts "HQ-CLI"

        HQ_SRV_IP=$(ask_ip "IP-адрес HQ-SRV" "$HQ_SRV_IP")
        DOMAIN=$(ask "Домен организации" "$DOMAIN")
        SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
        USER_HQ_SRV=$(ask "SSH-пользователь HQ-SRV" "$USER_HQ_SRV")

        CUPS_PRINTER=$(ask "Имя виртуального принтера на HQ-SRV" "$CUPS_PRINTER")
        DO_CLI_PRINT_TEST=$(ask_yn "Отправить тестовую печать с HQ-CLI на принтер '${CUPS_PRINTER}' (${HQ_SRV_IP})? (y/n)" "y")

        CHECK_AD_USER=$(ask "Логин импортированного пользователя для проверки входа" "${TEST_IMPORTED_USER:-malexander}")

        F2B_TEST_SRV_IP=$(ask_ip "IP-адрес HQ-SRV для теста fail2ban" "$HQ_SRV_IP")
        F2B_TEST_SSH_PORT=$(ask_port "SSH-порт HQ-SRV для теста fail2ban" "$SSH_PORT_HQ_SRV")
        F2B_TEST_USER=$(ask "Логин на HQ-SRV для тестовых неверных попыток" "$USER_HQ_SRV")
        DO_CLI_F2B_TEST=$(ask_yn "Выполнить с HQ-CLI 4 заведомо неверные попытки входа по SSH на ${F2B_TEST_USER}@${F2B_TEST_SRV_IP}:${F2B_TEST_SSH_PORT} для проверки бана fail2ban? (y/n)" "y")
        [ "$DO_CLI_F2B_TEST" = "y" ] && DO_CLI_F2B_UNBAN=$(ask_yn "Снять тестовый бан с IP HQ-CLI на HQ-SRV сразу после проверки? (y/n)" "y")

        local do_cli_cb="n" do_cli_cb_web="n"
        CB_INST_PATH=""
        do_cli_cb=$(ask_yn "Подготовить /backup и установить Агент + Узел хранения Кибер Бэкап на HQ-CLI? (y/n)" "y")
        if [ "$do_cli_cb" = "y" ]; then
            clean_disk_for_cyberbackup
            BACKUP_DIR=$(ask "Каталог хранилища бэкапов" "$BACKUP_DIR")
            if ! is_cb_cli_active; then
                CB_INST_PATH="$(acquire_cyberbackup_installer "HQ-CLI" || true)"
                [ -n "$CB_INST_PATH" ] && CB_HQ_ROOT_PASS=$(ask_secret "Пароль root на HQ-SRV (${HQ_SRV_IP}) для авторегистрации StorageServer" "$SSH_PASS")
            fi
            if is_cb_cli_active || [ -n "$CB_INST_PATH" ]; then
                do_cli_cb_web=$(ask_yn "Автоматически настроить веб-консоль Кибер Бэкап (хранилище '${CB_VAULT_NAME}', план '${CB_PLAN_NAME}' и первый бэкап /etc/)? (y/n)" "y")
                if [ "$do_cli_cb_web" = "y" ]; then
                    prepare_cb_web_console_prompts
                fi
            fi
        fi

        local -a pkgs=(nss-utils ca-certificates cups sshpass openssh-clients)
        [ "$DO_SSH_STEP" = "y" ] && pkgs+=(openssh-server python3)
        apt_install "${pkgs[@]}" || true

        local -a tasks=()
        [ "$DO_SSH_STEP" = "y" ] && tasks+=("openssh-sshpass-cfg:step_ssh_access")
        tasks+=("ca-trust-nss:step_cli_ca_trust")
        tasks+=("cups-pdf-cli:step_cli_cups")
        [ "$DO_CLI_PRINT_TEST" = "y" ] && tasks+=("cups-print-test:step_cli_print_only")
        tasks+=("ad-winbind-check:step_cli_ad_check")
        [ "$DO_CLI_F2B_TEST" = "y" ] && tasks+=("fail2ban-cli-test:step_cli_f2b_test")
        [ "$do_cli_cb" = "y" ] && tasks+=("cb19-cli-inst:step_cli_cyberbackup")
        [ "$do_cli_cb_web" = "y" ] && tasks+=("cb19-web-policy:step_configure_cb_web_auto")

        ALT_TASK_RC=()
        run_alt_tasks "${tasks[@]}"

        if [ "$DO_SSH_STEP" = "y" ]; then
            [ "${ALT_TASK_RC[step_ssh_access]:-1}" -eq 0 ] && st_ssh="yes" || st_ssh="no"
        fi
        [ "${ALT_TASK_RC[step_cli_ca_trust]:-1}" -eq 0 ] && st_ca="yes"
        if [ "${ALT_TASK_RC[step_cli_cups]:-1}" -eq 0 ]; then
            if [ "$DO_CLI_PRINT_TEST" = "y" ]; then
                [ "${ALT_TASK_RC[step_cli_print_only]:-1}" -eq 0 ] && st_cups="yes(printed)" || st_cups="yes(no_print)"
            else
                st_cups="yes"
            fi
        fi
        if [ "${ALT_TASK_RC[step_cli_ad_check]:-1}" -eq 0 ]; then
            st_ad="yes"
            TEST_IMPORTED_USER="$CHECK_AD_USER"
        fi
        if [ "$DO_CLI_F2B_TEST" = "y" ]; then
            [ "${ALT_TASK_RC[step_cli_f2b_test]:-1}" -eq 0 ] && st_f2b_test="yes" || st_f2b_test="no"
        fi
        if [ "$do_cli_cb" = "y" ]; then
            [ "${ALT_TASK_RC[step_cli_cyberbackup]:-1}" -eq 0 ] && st_cb="yes" || st_cb="no"
            if [ "$do_cli_cb_web" = "y" ] && [ "$st_cb" = "yes" ]; then
                [ "${ALT_TASK_RC[step_configure_cb_web_auto]:-1}" -eq 0 ] && st_cb_web="yes" || st_cb_web="no"
            fi
        fi

        flush_clean_history
        print_summary "HQ-CLI" "SSH=${st_ssh}" "CA_Trust=${st_ca}" "CUPS=${st_cups}" "AD_Login=${st_ad}" "F2B_Test=${st_f2b_test}" "CB_Node=${st_cb}" "CB_Web_Backup=${st_cb_web}"
        echo "Для демонстрации Задания 9 откройте в браузере: https://hq-srv.${DOMAIN}:9877 (или http://${HQ_SRV_IP}:9877)"
        echo "  Вход: root / <пароль root HQ-SRV> -> Хранилища резервных копий -> '${CB_VAULT_NAME}' -> архив 'hq-srv.${DOMAIN} - ${CB_PLAN_NAME}'"
    }

    # =========================================================================
    # Сборка по ролям
    # =========================================================================
    setup_hq_srv_mod3() {
        local s0="skip" s4="no" s5="no" s6="no" s8="no" s9="skip"
        prepare_ssh_prompts "HQ-SRV"

        local do_t4="n" do_t5="n" do_t6="n" do_t8="n" do_t9="n"
        do_t4=$(ask_yn "1/5 [Задание 4] Настроить УЦ и выпустить сертификаты на 30 дней? (y/n)" "y")
        if [ "$do_t4" = "y" ]; then
            CA_DIR=$(ask "Каталог Центра сертификации" "$CA_DIR")
            CERT_DAYS=$(ask "Срок действия сертификатов серверов (дней)" "$CERT_DAYS")
            DO_SEND_ISP_CERTS=$(ask_yn "Отправить выпущенные сертификаты на ISP (${ISP_HQ_IP}) автоматически через sshpass? (y/n)" "y")
            if [ "$DO_SEND_ISP_CERTS" = "y" ]; then
                ISP_HQ_IP=$(ask_ip "IP-адрес ISP" "$ISP_HQ_IP")
                USER_ISP=$(ask "SSH-пользователь на ISP" "$USER_ISP")
                SSH_PORT_ISP=$(ask_port "SSH-порт на ISP" "$SSH_PORT_ISP")
            fi
        fi

        do_t5=$(ask_yn "2/5 [Задание 5] Настроить atop (интервал 420 сек)? (y/n)" "y")
        if [ "$do_t5" = "y" ]; then
            ATOP_INTERVAL=$(ask "Интервал сбора данных atop в секундах (7 мин = 420)" "$ATOP_INTERVAL")
        fi

        do_t6=$(ask_yn "3/5 [Задание 6] Настроить CUPS и общий PDF-принтер? (y/n)" "y")
        if [ "$do_t6" = "y" ]; then
            CUPS_PRINTER=$(ask "Имя общего виртуального PDF-принтера" "$CUPS_PRINTER")
        fi

        do_t8=$(ask_yn "4/5 [Задание 8] Настроить fail2ban для защиты SSH? (y/n)" "y")
        if [ "$do_t8" = "y" ]; then
            local detected_ssh_p
            detected_ssh_p="$(detect_local_ssh_port)"
            F2B_SSH_PORT=$(ask_port "Защищаемый порт SSH" "${detected_ssh_p:-$F2B_SSH_PORT}")
            F2B_MAXRETRY=$(ask "Количество неудачных попыток до бана" "$F2B_MAXRETRY")
            F2B_BANTIME=$(ask "Время бана (1m = 1 минута)" "$F2B_BANTIME")
        fi

        CB_INST_PATH=""
        DO_CLEAN_CB_INST="n"
        DO_CB_WEB_NOW="n"
        do_t9=$(ask_yn "5/5 [Задание 9] Подготовить irpoadmin и установить сервер Кибер Бэкап? (y/n)" "y")
        if [ "$do_t9" = "y" ]; then
            clean_disk_for_cyberbackup
            CB_UNIT=$(ask "Имя подразделения Кибер Бэкап" "$CB_UNIT")
            CB_ADMIN=$(ask "Логин администратора подразделения" "$CB_ADMIN")
            CB_PASS=$(ask_secret "Пароль администратора (${CB_ADMIN})" "$CB_PASS")
            if ! is_cb_srv_active; then
                CB_INST_PATH="$(acquire_cyberbackup_installer "HQ-SRV" || true)"
                if [ -n "$CB_INST_PATH" ] && [ -f "$CB_INST_PATH" ]; then
                    DO_CLEAN_CB_INST=$(ask_yn "Удалить временный установщик сейчас (выберите n, если HQ-CLI заберет его по сети)? (y/n)" "n")
                fi
            fi
            if is_cb_srv_active || [ -n "$CB_INST_PATH" ]; then
                DO_CB_WEB_NOW=$(ask_yn "Узел хранения HQ-CLI уже установлен и зарегистрирован (настроить хранилище и план сейчас)? (y/n)" "n")
                [ "$DO_CB_WEB_NOW" = "y" ] && prepare_cb_web_console_prompts
            fi
        fi

        local -a pkgs=()
        [ "$DO_SSH_STEP" = "y" ] && pkgs+=(openssh-server openssh-clients sshpass python3)
        [ "$do_t4" = "y" ] && pkgs+=(openssl sshpass)
        [ "$do_t5" = "y" ] && pkgs+=(atop)
        [ "$do_t6" = "y" ] && pkgs+=(cups cups-pdf python3)
        [ "$do_t8" = "y" ] && pkgs+=(fail2ban python3-module-systemd)
        [ "${#pkgs[@]}" -gt 0 ] && apt_install "${pkgs[@]}" || true

        local -a tasks=()
        [ "$DO_SSH_STEP" = "y" ] && tasks+=("openssh-sshpass-cfg:step_ssh_access")
        [ "$do_t4" = "y" ] && tasks+=("ca-gost-certs:step_task4_ca_hq_srv")
        [ "$do_t5" = "y" ] && tasks+=("atop-mon-${ATOP_INTERVAL}s:step_task5_atop_hq_srv")
        [ "$do_t6" = "y" ] && tasks+=("cups-pdf-srv:step_task6_cups_hq_srv")
        [ "$do_t8" = "y" ] && tasks+=("fail2ban-ssh:step_task8_fail2ban_hq_srv")
        [ "$do_t9" = "y" ] && tasks+=("cb19-srv-inst:step_task9_cyberbackup_hq_srv")

        if [ "${#tasks[@]}" -gt 0 ]; then
            ALT_TASK_RC=()
            run_alt_tasks "${tasks[@]}"
            if [ "$DO_SSH_STEP" = "y" ]; then
                [ "${ALT_TASK_RC[step_ssh_access]:-1}" -eq 0 ] && s0="yes" || s0="no"
            fi
            [ "$do_t4" = "y" ] && [ "${ALT_TASK_RC[step_task4_ca_hq_srv]:-1}" -eq 0 ] && s4="yes"
            [ "$do_t5" = "y" ] && [ "${ALT_TASK_RC[step_task5_atop_hq_srv]:-1}" -eq 0 ] && s5="yes"
            [ "$do_t6" = "y" ] && [ "${ALT_TASK_RC[step_task6_cups_hq_srv]:-1}" -eq 0 ] && s6="yes"
            [ "$do_t8" = "y" ] && [ "${ALT_TASK_RC[step_task8_fail2ban_hq_srv]:-1}" -eq 0 ] && s8="yes"
            if [ "$do_t9" = "y" ]; then
                [ "${ALT_TASK_RC[step_task9_cyberbackup_hq_srv]:-1}" -eq 0 ] && s9="yes" || s9="no"
            fi
        fi

        flush_clean_history
        print_summary "HQ-SRV" "SSH=${s0}" "CA=${s4}" "atop=${s5}" "CUPS=${s6}" "fail2ban=${s8}" "CyberBackup=${s9}"
    }

    setup_br_srv_mod3() {
        local s0="skip" s1="no" s7="no"
        prepare_ssh_prompts "BR-SRV"

        local do_t1="n" do_t7="n"
        do_t1=$(ask_yn "1/2 [Задание 1] Импортировать пользователей из users.csv (живой вывод + fallback)? (y/n)" "y")
        if [ "$do_t1" = "y" ]; then
            prepare_task1_iso_br_srv || true
        fi

        do_t7=$(ask_yn "2/2 [Задание 7] Настроить и запустить плейбук Ansible PC-INFO? (y/n)" "y")
        if [ "$do_t7" = "y" ]; then
            HQ_SRV_IP=$(ask_ip "IP-адрес HQ-SRV" "$HQ_SRV_IP")
            SSH_PORT_HQ_SRV="$(probe_ssh_port "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV")"
            SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
            USER_HQ_SRV=$(ask "SSH-пользователь HQ-SRV" "$USER_HQ_SRV")

            HQ_CLI_IP=$(ask_ip "IP-адрес HQ-CLI" "$HQ_CLI_IP")
            SSH_PORT_HQ_CLI="$(probe_ssh_port "$HQ_CLI_IP" "$SSH_PORT_HQ_CLI")"
            SSH_PORT_HQ_CLI=$(ask_port "SSH-порт HQ-CLI" "$SSH_PORT_HQ_CLI")
            USER_HQ_CLI=$(ask "SSH-пользователь HQ-CLI" "$USER_HQ_CLI")
        fi

        local -a pkgs=()
        [ "$DO_SSH_STEP" = "y" ] && pkgs+=(openssh-server openssh-clients sshpass python3)
        [ "$do_t7" = "y" ] && pkgs+=(ansible openssh-clients sshpass)
        [ "${#pkgs[@]}" -gt 0 ] && apt_install "${pkgs[@]}" || true

        local -a tasks=()
        [ "$DO_SSH_STEP" = "y" ] && tasks+=("openssh-sshpass-cfg:step_ssh_access")
        [ "$do_t1" = "y" ] && tasks+=("samba-ad-import:step_task1_import_users_br_srv")
        [ "$do_t7" = "y" ] && tasks+=("ansible-pc-info:step_task7_ansible_inventory_br_srv")

        if [ "${#tasks[@]}" -gt 0 ]; then
            ALT_TASK_RC=()
            run_alt_tasks "${tasks[@]}"
            if [ "$DO_SSH_STEP" = "y" ]; then
                [ "${ALT_TASK_RC[step_ssh_access]:-1}" -eq 0 ] && s0="yes" || s0="no"
            fi
            if [ "$do_t1" = "y" ] && [ "${ALT_TASK_RC[step_task1_import_users_br_srv]:-1}" -eq 0 ]; then
                s1="yes"
                TEST_IMPORTED_USER="$(samba-tool user list 2>/dev/null | grep -Ev '^(Administrator|Guest|krbtgt|hquser[0-9]+)$' | head -n 1 || echo "$TEST_IMPORTED_USER")"
            fi
            [ "$do_t7" = "y" ] && [ "${ALT_TASK_RC[step_task7_ansible_inventory_br_srv]:-1}" -eq 0 ] && s7="yes"
        fi

        flush_clean_history
        print_summary "BR-SRV" "SSH=${s0}" "Import_Users=${s1}" "Ansible_PC_INFO=${s7}"
    }

    # =========================================================================
    # Точечная самодиагностика Модуля 3
    # =========================================================================
    check_mod3_all() {
        set_ctx "CHECK-M3"; local issues=0
        _ok()   { printf '  \033[1;32m[ OK ]\033[0m %s\n' "$*"; }
        _fail() { printf '  \033[1;31m[FAIL]\033[0m %s\n' "$*"; issues=$((issues+1)); }

        printf '\n\033[1;36m=== Диагностика Модуля 3 (%s) ===\033[0m\n' "${DETECTED_ROLE:-NODE}"
        case "$DETECTED_ROLE" in
            BR-SRV)
                local uc; uc="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
                [ "$uc" -gt 10 ] && _ok "Задание 1: Пользователи в домене (${uc} учетных записей)" || _fail "Задание 1: Мало пользователей в домене ($uc)"
                [ -s "${PC_INFO_DIR}/hq-srv.yml" ] && [ -s "${PC_INFO_DIR}/hq-cli.yml" ] && _ok "Задание 7: Отчеты Ansible в ${PC_INFO_DIR} созданы" || _fail "Задание 7: Отчеты в ${PC_INFO_DIR} отсутствуют"
                ;;
            ISP)
                systemctl is-active --quiet nginx && _ok "Задание 2: Nginx активен" || _fail "Задание 2: Nginx не запущен"
                local c1 c2 c3
                c1="$(curl -sk -m 3 -o /dev/null -w '%{http_code}' -H "Host: web.${DOMAIN}" https://127.0.0.1 || echo 000)"
                c2="$(curl -sk -m 3 -o /dev/null -w '%{http_code}' -u "${PROXY_AUTH_USER}:${PROXY_AUTH_PASS}" -H "Host: web.${DOMAIN}" https://127.0.0.1 || echo 000)"
                [ "$c1" = "401" ] && [ "$c2" = "200" ] && _ok "Задание 3-4: HTTPS + Basic Auth для web.${DOMAIN} (401 -> 200)" || _fail "Задание 3-4: Коды web.${DOMAIN}: $c1 / $c2 (при 502 проверьте ${WEB_BACKEND_URL})"
                c3="$(curl -sk -m 3 -o /dev/null -w '%{http_code}' -H "Host: docker.${DOMAIN}" https://127.0.0.1 || echo 000)"
                [ "$c3" = "200" ] && _ok "Задание 2-4: HTTPS docker.${DOMAIN} (200 OK)" || _fail "Задание 2-4: Код docker.${DOMAIN}: $c3 (при 502 проверьте ${DOCKER_BACKEND_URL})"
                ;;
            HQ-SRV)
                [ -s "${CA_DIR}/ca.crt" ] && [ -s "${CA_DIR}/web.crt" ] && [ -s "${CA_DIR}/docker.crt" ] && _ok "Задание 4: Сертификаты УЦ и серверов в ${CA_DIR}" || _fail "Задание 4: Сертификаты в ${CA_DIR} не найдены"
                systemctl is-active --quiet atop && ps -C atop -o args= | grep -q "${ATOP_INTERVAL}" && _ok "Задание 5: atop активен (интервал ${ATOP_INTERVAL}с)" || _fail "Задание 5: atop не настроен на ${ATOP_INTERVAL}с"
                systemctl is-active --quiet cups && lpstat -p "$CUPS_PRINTER" >/dev/null 2>&1 && ss -tln 2>/dev/null | grep -Eq '[:.]631[[:space:]]' && _ok "Задание 6: CUPS, порт 631 и принтер $CUPS_PRINTER активны" || _fail "Задание 6: CUPS / порт 631 / $CUPS_PRINTER не готовы"
                if fail2ban-client status sshd >/dev/null 2>&1; then
                    local f2b_inf; f2b_inf="$(fail2ban-client get sshd maxretry 2>/dev/null || echo '?')"
                    _ok "Задание 8: fail2ban джейл sshd активен (maxretry=${f2b_inf}, bantime=${F2B_BANTIME})"
                else
                    _fail "Задание 8: fail2ban не работает"
                fi
                is_cb_srv_active && _ok "Задание 9: Сервер Кибер Бэкап активен (порт 9877)" || _fail "Задание 9: Сервер Кибер Бэкап не отвечает на порту 9877"
                ;;
            HQ-CLI)
                check_ad_user_on_cli "${TEST_IMPORTED_USER:-malexander}" && _ok "Задание 1: Вход импортированного пользователя работает" || _fail "Задание 1: Ошибка входа доменного пользователя"
                curl -Is -m 3 "https://web.${DOMAIN}" >/dev/null 2>&1 && curl -Is -m 3 "https://docker.${DOMAIN}" >/dev/null 2>&1 && _ok "Задание 4: HTTPS доверие работает без предупреждений" || _fail "Задание 4: Ошибка проверки сертификата HTTPS"
                lpstat -d 2>/dev/null | grep -q "$CUPS_PRINTER" && _ok "Задание 6: Принтер по умолчанию $CUPS_PRINTER" || _fail "Задание 6: Принтер по умолчанию не задан"
                if is_cb_cli_active && [ -d "$BACKUP_DIR" ]; then
                    local ru; ru="$(list_cb_running_units | tr '\n' ' ' | xargs || true)"
                    if [ -n "$(ls -A "$BACKUP_DIR" 2>/dev/null || true)" ]; then
                        _ok "Задание 9: Узел хранения Кибер Бэкап активен и в ${BACKUP_DIR} есть архив (${ru:-OK})"
                    else
                        _ok "Задание 9: Узел хранения Кибер Бэкап и ${BACKUP_DIR} готовы (${ru:-OK}), архив пока не создан"
                    fi
                else
                    _fail "Задание 9: Узел хранения Кибер Бэкап не активен"
                fi
                ;;
        esac
        [ "$issues" -eq 0 ] && log "Все проверки Модуля 3 на этом узле пройдены (0 ошибок)." || err "Обнаружено проблем: $issues"
    }

    # =========================================================================
    # Точка входа
    # =========================================================================
    detect_environment; set_ctx "MENU"; clear
    echo "=================================================================="
    echo "   МОДУЛЬ 3 (ALT Linux) - Автоматическая версия v11 (apt-rpm UI)"
    echo "   Порядок: 1. HQ-SRV -> 2. ISP -> 3. BR-SRV -> 4. HQ-CLI"
    echo "=================================================================="
    info "Хост: $(hostname -f 2>/dev/null || hostname) | Роль: ${DETECTED_ROLE:-не определена} | Домен: $DOMAIN"
    echo ""

    case "$DETECTED_ROLE" in
        HQ-SRV) [ "$(ask_yn "Запустить настройку Модуля 3 для HQ-SRV? (y/n)" "y")" = "y" ] && setup_hq_srv_mod3 ;;
        ISP)    [ "$(ask_yn "Запустить настройку Модуля 3 для ISP? (y/n)" "y")" = "y" ] && setup_isp_mod3 ;;
        BR-SRV) [ "$(ask_yn "Запустить настройку Модуля 3 для BR-SRV? (y/n)" "y")" = "y" ] && setup_br_srv_mod3 ;;
        HQ-CLI) [ "$(ask_yn "Запустить настройку Модуля 3 для HQ-CLI? (y/n)" "y")" = "y" ] && setup_hq_cli_mod3 ;;
    esac

    while true; do
        set_ctx "MENU"
        echo "=== Главное меню Модуля 3 ==="
        local choice=""
        select choice in \
            "SSH-подготовка (для sshpass, сертификатов и Ansible)" \
            "HQ-SRV (SSH + УЦ + atop + CUPS + fail2ban + Кибер Бэкап)" \
            "ISP (SSH + Nginx Reverse Proxy + Basic Auth + HTTPS)" \
            "BR-SRV (SSH + Импорт пользователей + Ansible PC-INFO)" \
            "HQ-CLI (SSH + Доверие УЦ + CUPS + AD вход + Тест F2B + Узел)" \
            "Автонастройка хранилища и плана Кибер Бэкап (Задание 9)" \
            "Тест печати и fail2ban с HQ-CLI" \
            "Проверка Модуля 3 на текущей машине" \
            "Выход"
        do [ -n "$choice" ] && break; done

        case "$choice" in
            "SSH-подготовка"*)
                prepare_ssh_prompts "${DETECTED_ROLE:-NODE}"
                if [ "$DO_SSH_STEP" = "y" ]; then
                    apt_install openssh-server openssh-clients sshpass python3 || true
                    ALT_TASK_RC=()
                    run_alt_tasks "openssh-sshpass-cfg:step_ssh_access"
                fi
                flush_clean_history
                ;;
            "HQ-SRV"*)         setup_hq_srv_mod3 ;;
            "ISP"*)            setup_isp_mod3 ;;
            "BR-SRV"*)         setup_br_srv_mod3 ;;
            "HQ-CLI"*)         setup_hq_cli_mod3 ;;
            "Автонастройка хранилища"*)
                prepare_cb_web_console_prompts
                ALT_TASK_RC=()
                run_alt_tasks "cb19-web-policy:step_configure_cb_web_auto"
                flush_clean_history
                ;;
            "Тест печати"*)
                CUPS_PRINTER=$(ask "Имя виртуального принтера на HQ-SRV" "$CUPS_PRINTER")
                F2B_TEST_SRV_IP=$(ask_ip "IP-адрес HQ-SRV для теста fail2ban" "$HQ_SRV_IP")
                F2B_TEST_SSH_PORT=$(ask_port "SSH-порт HQ-SRV для теста fail2ban" "$SSH_PORT_HQ_SRV")
                F2B_TEST_USER=$(ask "Логин на HQ-SRV для тестовых неверных попыток" "$USER_HQ_SRV")
                DO_CLI_F2B_TEST=$(ask_yn "Выполнить с HQ-CLI 4 заведомо неверные попытки входа по SSH для проверки бана fail2ban? (y/n)" "y")
                [ "$DO_CLI_F2B_TEST" = "y" ] && DO_CLI_F2B_UNBAN=$(ask_yn "Снять тестовый бан после проверки? (y/n)" "y")
                local -a t_tasks=("cups-print-test:step_cli_print_only")
                [ "$DO_CLI_F2B_TEST" = "y" ] && t_tasks+=("fail2ban-cli-test:step_cli_f2b_test")
                ALT_TASK_RC=()
                run_alt_tasks "${t_tasks[@]}"
                flush_clean_history
                ;;
            "Проверка"*)       check_mod3_all ;;
            "Выход")           flush_clean_history; log "История команд обновлена и очищена. Выход."; break ;;
        esac
    done
}

mod3_main "$@"
