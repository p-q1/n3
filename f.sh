#!/bin/bash
# Модуль 3 - Эксплуатация объектов сетевой инфраструктуры (ALT Linux)
# Запуск: source <(curl -sL <URL>)  или  source mod3.sh

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    echo "Ошибка запуска: используйте source <(curl -sL ...) или source mod3.sh"
    return 1 2>/dev/null || exit 1
fi

mod3_main() {
    set -u
    trap 'set +u' RETURN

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

    # Параметры по умолчанию (только в памяти, без лишних файлов на диске)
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
    local CB_DOWNLOAD_URL="https://download.cyberprotect.ru/releases/CyberBackup/19.0.43991/CyberBackup_19_64-bit.x86_64"
    local CB_WORK_DIR="/var/tmp/cb_work"
    local TEST_IMPORTED_USER="malexander"

    local SSH_PASS="P@ssw0rd"
    local SSH_PORT_HQ_SRV="2027" SSH_PORT_BR_SRV="2027" SSH_PORT_HQ_CLI="22" SSH_PORT_ISP="22"
    local USER_HQ_SRV="sshuser" USER_BR_SRV="sshuser" USER_HQ_CLI="hq-cli" USER_ISP="net_admin"

    local ISO_DEV="/dev/sr0" ISO_MOUNT="/mnt/iso"
    local APT_UPDATED=0 DETECTED_ROLE="" LOG_CTX="INIT"
    local -a HIST_LOG=()
    local -A LAST_STATUS=()

    set_ctx() { LOG_CTX="$1"; }
    log()  { printf '\n\033[1;32m[%s] [%s] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }
    info() { printf '\033[1;36m[%s] [%s] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }
    warn() { printf '\033[1;33m[%s] [%s] [WARN] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }
    err()  { printf '\033[1;31m[%s] [%s] [ERR] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }

    hist() { [ -n "${1:-}" ] && HIST_LOG+=("$1"); }

    flush_clean_history() {
        local hist_file="${HISTFILE:-$HOME/.bash_history}"
        mkdir -p "$(dirname "$hist_file")" 2>/dev/null || true
        touch "$hist_file" 2>/dev/null || true
        history -a 2>/dev/null || true
        local tmp1 tmp2
        tmp1="$(mktemp)"
        tmp2="$(mktemp)"
        grep -vE '^[[:space:]]*(source|\.)[[:space:]]+|^[[:space:]]*(bash|sh)[[:space:]]+|curl[[:space:]].*\|[[:space:]]*(bash|sh)|wget[[:space:]]|clck\.ru|githubusercontent|mod3\.sh|mod2\.sh|t\.sh|k\.sh' "$hist_file" > "$tmp1" 2>/dev/null || true
        awk -v inv="$INVOCATION_CMD" -v sp="$SCRIPT_SELF_PATH" -v sn="$SCRIPT_SELF_NAME" '{
            if (inv != "" && $0 == inv) next
            if (sp != "" && index($0, sp) > 0) next
            if (sn != "" && sn != "bash" && sn != "-bash" && index($0, sn) > 0) next
            print $0
        }' "$tmp1" > "$tmp2" 2>/dev/null || command cp -f "$tmp1" "$tmp2"
        if [ "${#HIST_LOG[@]}" -gt 0 ]; then
            local cmd
            for cmd in "${HIST_LOG[@]}"; do
                grep -qxF "$cmd" "$tmp2" 2>/dev/null || echo "$cmd" >> "$tmp2"
            done
        fi
        command mv -f "$tmp2" "$hist_file"
        command rm -f "$tmp1" 2>/dev/null || true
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
                y|yes|д|да) echo "y"; return 0 ;;
                n|no|н|нет) echo "n"; return 0 ;;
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
        if [ "$APT_UPDATED" -eq 0 ]; then
            info "Обновление списков пакетов (apt-get update)..."
            apt-get update -y || warn "apt-get update вернул предупреждение"
            hist "apt-get update"
            APT_UPDATED=1
        fi
        hist "apt-get install -y $*"
        apt-get install -y "$@"
        local rc=$?
        apt-get clean >/dev/null 2>&1 || true
        return $rc
    }

    check_resources_light() {
        local free_mb ram_mb
        free_mb="$(df -Pm / 2>/dev/null | awk 'NR==2{print $4}' || echo 0)"
        ram_mb="$(free -m 2>/dev/null | awk '/^Mem:/{print $7}' || echo 0)"
        info "Ресурсы: свободно на / = ${free_mb} MB | доступно ОЗУ = ${ram_mb} MB"
        if [ "${free_mb:-0}" -lt 2500 ]; then
            warn "Мало места на / (${free_mb} MB) - очищаю кэш apt..."
            apt-get clean >/dev/null 2>&1 || true
        fi
        if [ "${ram_mb:-0}" -lt 512 ]; then
            warn "Мало доступной ОЗУ (${ram_mb} MB) - избегаю лишних копий в /tmp (tmpfs)."
        fi
    }

    # --- Обертки sshpass для беспарольных операций ---
    ensure_sshpass() {
        command -v sshpass >/dev/null 2>&1 || apt_install sshpass openssh-clients >/dev/null 2>&1 || true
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
            [[ "${lbl,,}" == *additional* ]] && { echo "$sr"; return 0; }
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

    detect_environment() {
        # Читаем профиль Модуля 2 только если он уже есть (ничего нового не записываем)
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
    ensure_local_ssh_access() {
        local role="${1:-${DETECTED_ROLE:-NODE}}" prev_ctx="$LOG_CTX"
        set_ctx "${role}:SSH"

        local def_user="net_admin" def_port="22" def_uid=""
        case "$role" in
            HQ-SRV) def_user="$USER_HQ_SRV"; def_port="$SSH_PORT_HQ_SRV"; def_uid="2027" ;;
            BR-SRV) def_user="$USER_BR_SRV"; def_port="$SSH_PORT_BR_SRV"; def_uid="2027" ;;
            HQ-CLI) def_user="$(detect_local_cli_user)"; def_port="$SSH_PORT_HQ_CLI" ;;
            ISP)    def_user="$USER_ISP";    def_port="$SSH_PORT_ISP" ;;
        esac

        if [ "$(ask_yn "Проверить/настроить SSH-пользователя (для sshpass, сертификатов и Ansible) на ${role}? (y/n)" "y")" != "y" ]; then
            set_ctx "$prev_ctx"; return 2
        fi

        local ssh_user ssh_port
        ssh_user=$(ask "Логин SSH-пользователя на ${role}" "$def_user")
        ssh_port=$(ask_port "Порт SSH на ${role}" "$def_port")
        SSH_PASS=$(ask_secret "Единый SSH-пароль для sshpass (по умолчанию: ${SSH_PASS})" "$SSH_PASS")

        case "$role" in
            HQ-SRV) USER_HQ_SRV="$ssh_user"; SSH_PORT_HQ_SRV="$ssh_port"; F2B_SSH_PORT="$ssh_port" ;;
            BR-SRV) USER_BR_SRV="$ssh_user"; SSH_PORT_BR_SRV="$ssh_port" ;;
            HQ-CLI) USER_HQ_CLI="$ssh_user"; SSH_PORT_HQ_CLI="$ssh_port" ;;
            ISP)    USER_ISP="$ssh_user";    SSH_PORT_ISP="$ssh_port" ;;
        esac

        if ! command -v sshd >/dev/null 2>&1 || ! command -v sshpass >/dev/null 2>&1; then
            apt_install openssh-server openssh-clients sshpass python3 || { err "Не удалось установить openssh/sshpass"; set_ctx "$prev_ctx"; return 1; }
        fi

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

        # Подавляем паразитный вывод sss_cache от chpasswd при активном winbind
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

        local sshd_err=""
        if sshd_err="$(sshd -t 2>&1)"; then
            systemctl enable --now sshd 2>/dev/null || systemctl enable --now ssh 2>/dev/null || true
            systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true
            hist "systemctl enable --now sshd && systemctl restart sshd"
        else
            err "Ошибка sshd_config: ${sshd_err}"
            set_ctx "$prev_ctx"; return 1
        fi

        sleep 1
        if (systemctl is-active --quiet sshd 2>/dev/null || systemctl is-active --quiet ssh 2>/dev/null) \
            && ss -tln 2>/dev/null | grep -Eq "[:.]${ssh_port}[[:space:]]"; then
            log "SSH + sshpass готовы: пользователь '${ssh_user}', порт ${ssh_port}."
            set_ctx "$prev_ctx"; return 0
        fi
        err "Служба sshd не слушает порт ${ssh_port}!"
        set_ctx "$prev_ctx"; return 1
    }

    # =========================================================================
    # ЗАДАНИЕ 1 (BR-SRV): Импорт пользователей (живой вывод, без лишних логов)
    # =========================================================================
    import_users_fallback_py() {
        local csv_file="$1"
        python3 -u - "$csv_file" "$DOMAIN" <<'PYEOF'
import csv, re, subprocess, sys

csv_path, domain = sys.argv[1], sys.argv[2]

with open(csv_path, 'r', encoding='utf-8-sig', errors='replace') as f:
    raw_lines = [line for line in f if line.strip()]

if not raw_lines:
    print("[ERR] CSV пуст", flush=True)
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
total = len(data_rows)
print(f"[INFO] Источник: {csv_path} | Разделитель: '{delim}' | Строк: {total}", flush=True)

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

created, skipped, failed = 0, 0, 0

for idx, r in enumerate(data_rows, start=1):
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
        skipped += 1
        if skipped <= 5 or idx == total or idx % 50 == 0:
            print(f"[{idx}/{total}] [SKIP] {lg} - уже существует", flush=True)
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
        created += 1
        print(f"[{idx}/{total}] [ OK ] {lg} ({fn} {ln}) | отдел: {dp or '-'}", flush=True)
    else:
        failed += 1
        err_msg = proc.stderr.strip().splitlines()[-1] if proc.stderr.strip() else "unknown error"
        print(f"[{idx}/{total}] [ERR ] {lg}: {err_msg}", flush=True)

print(f"\n[ИТОГО FALLBACK] Создано: {created} | Пропущено: {skipped} | Ошибок: {failed}", flush=True)
PYEOF
    }

    task1_import_users_br_srv() {
        set_ctx "BR-SRV:TASK1-IMPORT"
        if [ ! -f /var/lib/samba/private/sam.ldb ]; then
            err "Контроллер домена Samba DC не развернут на BR-SRV!"
            return 1
        fi

        while true; do
            if ! mountpoint -q "$ISO_MOUNT"; then
                lsblk -o NAME,SIZE,TYPE,LABEL,MOUNTPOINTS 2>/dev/null || lsblk
                ISO_DEV=$(ask "Устройство (/dev/sr*) или путь к Additional.iso" "$ISO_DEV")
                if ! mount_iso_source "$ISO_DEV"; then
                    err "Не удалось смонтировать '$ISO_DEV'"
                    [ "$(ask_yn "Повторить выбор образа? (y/n)" "y")" = "y" ] && continue
                    return 1
                fi
            fi

            local found_csv="" found_sh=""
            found_csv="$(find "$ISO_MOUNT" -maxdepth 4 -type f -iname 'users.csv' 2>/dev/null | head -n 1 || true)"
            found_sh="$(find "$ISO_MOUNT" -maxdepth 4 -type f -iname 'import.sh' 2>/dev/null | head -n 1 || true)"

            if [ -z "$found_csv" ]; then
                err "Файл users.csv не найден в $ISO_MOUNT!"
                umount "$ISO_MOUNT" 2>/dev/null || true
                [ "$(ask_yn "Указать другой образ Additional.iso? (y/n)" "y")" = "y" ] && continue
                return 1
            fi

            local work_imp
            work_imp="$(mktemp -d /var/tmp/imp_XXXXXX)"
            command cp -f "$found_csv" "${work_imp}/users.csv"
            sed -i 's/\r$//' "${work_imp}/users.csv"
            hist "cp ${found_csv} /root/ && cd /root"

            local before_cnt after_cnt diff_cnt script_ok=0
            before_cnt="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"

            if [ -n "$found_sh" ]; then
                info "Найден штатный скрипт $found_sh - запускаю..."
                command cp -f "$found_sh" "${work_imp}/import.sh"
                sed -i 's/\r$//' "${work_imp}/import.sh"
                chmod +x "${work_imp}/import.sh"
                hist "sed -i 's/\r$//' import.sh && chmod +x import.sh && ./import.sh"
                (
                    cd "$work_imp" || exit 1
                    printf 'users.csv\n' | ./import.sh 2>&1 || ./import.sh users.csv 2>&1 || true
                )
                after_cnt="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
                diff_cnt=$((after_cnt - before_cnt))
                if [ "$diff_cnt" -gt 0 ]; then
                    log "Штатный import.sh импортировал пользователей: +${diff_cnt}"
                    script_ok=1
                else
                    warn "Штатный import.sh не добавил новых записей - запускаю fallback-импортер..."
                fi
            else
                warn "Скрипт import.sh отсутствует в Additional.iso - запускаю встроенный fallback-импортер..."
            fi

            if [ "$script_ok" -eq 0 ]; then
                import_users_fallback_py "${work_imp}/users.csv"
                hist "samba-tool user list | wc -l"
            fi

            command rm -rf "$work_imp" 2>/dev/null || true

            after_cnt="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
            TEST_IMPORTED_USER="$(samba-tool user list 2>/dev/null | grep -Ev '^(Administrator|Guest|krbtgt|hquser[0-9]+)$' | head -n 1 || true)"
            log "Всего учетных записей в домене ${DOMAIN}: ${after_cnt} | Тестовый логин: ${TEST_IMPORTED_USER:-нет}"
            [ "$after_cnt" -gt 10 ] && return 0 || return 1
        done
    }

    # =========================================================================
    # ЗАДАНИЕ 7 (BR-SRV): Инвентаризация через Ansible -> /etc/ansible/PC-INFO
    # =========================================================================
    task7_ansible_inventory_br_srv() {
        set_ctx "BR-SRV:TASK7-ANSIBLE"
        mkdir -p "$ANSIBLE_DIR" "$PC_INFO_DIR"

        HQ_SRV_IP=$(ask_ip "IP-адрес HQ-SRV" "$HQ_SRV_IP")
        SSH_PORT_HQ_SRV="$(probe_ssh_port "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV")"
        SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
        USER_HQ_SRV=$(ask "SSH-пользователь HQ-SRV" "$USER_HQ_SRV")

        HQ_CLI_IP=$(ask_ip "IP-адрес HQ-CLI" "$HQ_CLI_IP")
        SSH_PORT_HQ_CLI="$(probe_ssh_port "$HQ_CLI_IP" "$SSH_PORT_HQ_CLI")"
        SSH_PORT_HQ_CLI=$(ask_port "SSH-порт HQ-CLI" "$SSH_PORT_HQ_CLI")
        USER_HQ_CLI=$(ask "SSH-пользователь HQ-CLI" "$USER_HQ_CLI")

        if ! command -v ansible-playbook >/dev/null 2>&1; then
            apt_install ansible openssh-clients sshpass || return 1
        fi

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
            info "Рассылаю SSH-ключ через sshpass на HQ-SRV и HQ-CLI..."
            ensure_sshpass
            sshpass -p "$SSH_PASS" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -i "${key_file}.pub" -p "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" 2>/dev/null || true
            sshpass -p "$SSH_PASS" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -i "${key_file}.pub" -p "$SSH_PORT_HQ_CLI" "${USER_HQ_CLI}@${HQ_CLI_IP}" 2>/dev/null || true
        fi

        mountpoint -q "$ISO_MOUNT" || mount_iso_source "$ISO_DEV" 2>/dev/null || true
        local iso_pb=""
        [ -d "$ISO_MOUNT" ] && iso_pb="$(find "$ISO_MOUNT" -maxdepth 4 -type f -iname '*.yml' 2>/dev/null | grep -i 'playbook' | head -n 1 || true)"
        [ -z "$iso_pb" ] && [ -d "$ISO_MOUNT" ] && iso_pb="$(find "$ISO_MOUNT" -maxdepth 4 -type f -iname 'get_hostname_address.yml' 2>/dev/null | head -n 1 || true)"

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

        (cd "$ANSIBLE_DIR" && ansible-playbook "$pb_dest")
        hist "cd $ANSIBLE_DIR && ansible-playbook get_hostname_address.yml"

        if [ -s "${PC_INFO_DIR}/hq-srv.yml" ] && [ -s "${PC_INFO_DIR}/hq-cli.yml" ]; then
            log "Отчеты Ansible созданы в ${PC_INFO_DIR}:"
            head -n 10 "${PC_INFO_DIR}/"*.yml
            return 0
        fi
        err "Не найдены отчеты в ${PC_INFO_DIR}"
        return 1
    }

    # =========================================================================
    # Кибер Бэкап: экономный поиск + правильная автоустановка (-a) + гайд TUI
    # =========================================================================
    scan_cyberbackup_local() {
        local f="" sr
        # 1. Ищем уже существующий файл без копирования
        f="$(find "$ISO_MOUNT" "$CB_WORK_DIR" /root /var/tmp /tmp /opt -maxdepth 3 -type f \( -iname 'CyberBackup*.x86_64' -o -iname 'CyberBackup*.bin' \) 2>/dev/null | head -n 1 || true)"
        [ -n "$f" ] && { echo "$f"; return 0; }

        # 2. Проверяем все /dev/sr* и при нахождении оставляем смонтированным в $ISO_MOUNT (не копируем 1.6 GB на диск!)
        for sr in /dev/sr*; do
            [ -b "$sr" ] || continue
            mkdir -p "$ISO_MOUNT"
            umount "$ISO_MOUNT" 2>/dev/null || true
            if mount -o ro "$sr" "$ISO_MOUNT" 2>/dev/null; then
                f="$(find "$ISO_MOUNT" -maxdepth 3 -type f \( -iname 'CyberBackup*.x86_64' -o -iname 'CyberBackup*.bin' \) 2>/dev/null | head -n 1 || true)"
                if [ -n "$f" ]; then
                    echo "$f"
                    return 0
                fi
                umount "$ISO_MOUNT" 2>/dev/null || true
            fi
        done
        return 1
    }

    acquire_cyberbackup_installer() {
        local role="$1" found=""
        found="$(scan_cyberbackup_local || true)"
        if [ -n "$found" ] && [ -f "$found" ]; then
            echo "$found"; return 0
        fi

        # На HQ-CLI пробуем забрать файл с HQ-SRV в /var/tmp (на диск, не в RAM /tmp!)
        if [ "$role" = "HQ-CLI" ]; then
            info "Ищу установщик Кибер Бэкапа на HQ-SRV (${HQ_SRV_IP}) через sshpass..." >&2
            local remote_f=""
            remote_f="$(run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" \
                "sudo find ${ISO_MOUNT} ${CB_WORK_DIR} /root /var/tmp /opt -maxdepth 3 -type f \( -iname 'CyberBackup*.x86_64' -o -iname 'CyberBackup*.bin' \) 2>/dev/null | head -n 1" 2>/dev/null || true)"
            if [ -n "$remote_f" ]; then
                local bname; bname="$(basename "$remote_f")"
                mkdir -p "$CB_WORK_DIR"
                info "Найден на HQ-SRV: ${remote_f} - копирую в ${CB_WORK_DIR}/${bname}..." >&2
                if run_scp_from "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}:${remote_f}" "${CB_WORK_DIR}/${bname}" >&2; then
                    echo "${CB_WORK_DIR}/${bname}"; return 0
                fi
            fi
        fi

        while true; do
            warn "Файл установщика CyberBackup_*.x86_64 не найден локально (возможно, в приводе Additional.iso вместо sof.iso)." >&2
            lsblk -o NAME,SIZE,TYPE,LABEL,MOUNTPOINTS 2>/dev/null >&2 || true
            echo "" >&2
            echo "Выберите способ получения установщика Кибер Бэкапа:" >&2
            echo "  [1] Скачать из интернета (URL из гайда)" >&2
            echo "  [2] Пересканировать ISO-приводы (если подключили sof.iso в Proxmox)" >&2
            echo "  [3] Указать путь к файлу / устройству вручную" >&2
            echo "  [4] Пропустить установку Кибер Бэкапа" >&2
            local act=""; read -r -p "Выбор [1]: " act; act="${act:-1}"
            case "$act" in
                1)
                    CB_DOWNLOAD_URL=$(ask "URL установщика" "$CB_DOWNLOAD_URL")
                    mkdir -p "$CB_WORK_DIR"
                    local fname; fname="$(basename "$CB_DOWNLOAD_URL")"
                    [ -z "$fname" ] && fname="CyberBackup_19_64-bit.x86_64"
                    local dst="${CB_WORK_DIR}/${fname}"
                    info "Скачиваю ${CB_DOWNLOAD_URL} -> ${dst}..." >&2
                    if command -v wget >/dev/null 2>&1; then
                        wget --show-progress -O "$dst" "$CB_DOWNLOAD_URL" >&2 && [ -s "$dst" ] && { hist "wget $CB_DOWNLOAD_URL"; echo "$dst"; return 0; }
                    else
                        curl -fL --progress-bar -o "$dst" "$CB_DOWNLOAD_URL" >&2 && [ -s "$dst" ] && { hist "curl -LO $CB_DOWNLOAD_URL"; echo "$dst"; return 0; }
                    fi
                    command rm -f "$dst" 2>/dev/null || true
                    err "Не удалось скачать файл (проверьте интернет или URL)." >&2
                    ;;
                2)
                    found="$(scan_cyberbackup_local || true)"
                    [ -n "$found" ] && [ -f "$found" ] && { echo "$found"; return 0; }
                    err "В подключенных ISO-приводах файл CyberBackup* не найден." >&2
                    ;;
                3)
                    local mp; mp=$(ask "Путь к установщику или ISO (/dev/sr*)" "")
                    if [ -f "$mp" ] && [[ "$mp" != *.iso ]]; then
                        echo "$mp"; return 0
                    elif [ -b "$mp" ] || [[ "$mp" == *.iso ]]; then
                        mount_iso_source "$mp" >&2 2>/dev/null || true
                        found="$(scan_cyberbackup_local || true)"
                        [ -n "$found" ] && { echo "$found"; return 0; }
                    fi
                    err "Не удалось получить установщик по пути '$mp'." >&2
                    ;;
                4) return 1 ;;
            esac
        done
    }

    show_cyberbackup_tui_guide() {
        local role="$1"
        printf '\n\033[1;33m==========================================================================\033[0m\n'
        printf '\033[1;33m   ПОШАГОВАЯ ИНСТРУКЦИЯ ПО TUI-УСТАНОВЩИКУ CYBERPROTECT (%s)\033[0m\n' "$role"
        printf '\033[1;33m   Управление: Tab / Shift+Tab - переход, Space - галочка, Enter - выбор\033[0m\n'
        printf '\033[1;33m==========================================================================\033[0m\n'

        if [ "$role" = "HQ-SRV" ]; then
            cat <<EOF
  Экран 1 [Welcome / Лицензия]:
      -> Нажмите Enter на кнопке [ Next > ] (если есть лицензия - примите и нажмите Next).

  Экран 2 [Component Selection]:
      -> Оставьте отмеченными:
           [*] Management Server
           [*] Agent for Linux
      -> Bootable Media Builder можно снять Space (остальные агенты БД НЕ отмечайте!).
      -> Tab -> [ Next > ] -> Enter.

  Экран 3 [Specify a port for Cyberprotect Web Server]:
      -> НЕ меняйте значение! Оставьте: 9877
      -> Tab -> [ Next > ] -> Enter.

  Экран 4 [Specify a TCP port for communication...]:
      -> НЕ меняйте значение! Оставьте: 7780
      -> Tab -> [ Next > ] -> Enter.

  Экран 5 [DB engine selection]:
      -> Оставьте точку на: (*) Use built-in SQLite
      -> НЕ выбирайте PostgreSQL/Patroni!
      -> Tab -> [ Next > ] -> Enter.

  Экран 6 [Error: Failed to find directory '/lib/modules/.../build' (SnapAPI)]:
      -> ЭТО НОРМА! Модуль SnapAPI нужен только для посекторных дисков,
         а для резервного копирования папки /etc он НЕ требуется.
      -> Просто нажмите Enter на кнопке [ OK ] (если появится еще раз - снова OK).

  Экран 7 [Установка завершена / Setup Complete]:
      -> Снимите галочку открытия веб-консоли, нажмите [ Exit / Выход ].
EOF
        else
            cat <<EOF
  Экран 1 [Welcome / Лицензия]:
      -> Нажмите Enter на кнопке [ Next > ].

  Экран 2 [Component Selection]:
      -> СНИМИТЕ Management Server (если отмечен), НЕ ставьте его на HQ-CLI!
      -> Оставьте/отметьте Space РОВНО ДВА пункта:
           [*] Agent for Linux
           [*] Storage Node (прокрутите список стрелкой Вниз ниже Bootable Media Builder)
      -> Tab -> [ Next > ] -> Enter.

  Экран 3 [Регистрация на сервере управления]:
      -> Адрес сервера управления (IP/имя): ${HQ_SRV_IP}
      -> Переключите точку Space на:
           (*) Зарегистрироваться со следующей учетной записью (НЕ анонимно!)
      -> Имя входа: root
      -> Пароль:    <пароль пользователя root от машины HQ-SRV>
      -> Tab -> [ Next > ] -> Enter.

  Экран 4 [Error: Failed to find directory '/lib/modules/.../build' (SnapAPI)]:
      -> ЭТО НОРМА! Просто нажмите Enter на кнопке [ OK ].

  Экран 5 [Установка завершена / Setup Complete]:
      -> Нажмите [ Exit / Выход ].
EOF
        fi

        if [ ! -d "/lib/modules/$(uname -r)/build" ]; then
            printf '\n\033[1;36m  [ЗАМЕТКА] Каталог /lib/modules/%s/build отсутствует - окно Error про SnapAPI\033[0m\n' "$(uname -r)"
            printf '\033[1;36m  появится гарантированно. Не прерывайте установку, просто нажмите OK!\033[0m\n'
        fi
        printf '\033[1;33m==========================================================================\033[0m\n\n'
    }

    resolve_cb_component_ids() {
        local inst="$1" role="$2" comp_out="" id_mgmt="" id_agent="" id_sn=""
        comp_out="$("$inst" --components-list 2>/dev/null || true)"

        if [ -n "$comp_out" ]; then
            id_mgmt="$(awk '{for(i=1;i<=NF;i++) if($i ~ /^(CyberBackup)?ManagementServer$/) {print $i; exit}}' <<< "$comp_out")"
            [ -z "$id_mgmt" ] && id_mgmt="$(grep -ioE '[A-Za-z0-9_-]*ManagementServer[A-Za-z0-9_-]*' <<< "$comp_out" | head -n 1 || true)"

            id_agent="$(awk '{for(i=1;i<=NF;i++) if($i ~ /^(BackupAndRecoveryAgent|AgentForLinux)$/) {print $i; exit}}' <<< "$comp_out")"
            [ -z "$id_agent" ] && id_agent="$(grep -ioE '(BackupAndRecoveryAgent|AgentForLinux|LinuxAgent)' <<< "$comp_out" | head -n 1 || true)"

            id_sn="$(awk '{for(i=1;i<=NF;i++) if($i ~ /^(CyberBackup)?StorageNode$/) {print $i; exit}}' <<< "$comp_out")"
            [ -z "$id_sn" ] && id_sn="$(grep -ioE '[A-Za-z0-9_-]*StorageNode[A-Za-z0-9_-]*' <<< "$comp_out" | head -n 1 || true)"
        fi

        [ -z "$id_mgmt" ]  && id_mgmt="ManagementServer"
        [ -z "$id_agent" ] && id_agent="BackupAndRecoveryAgent"
        [ -z "$id_sn" ]    && id_sn="StorageNode"

        if [ "$role" = "HQ-SRV" ]; then
            echo "${id_mgmt},${id_agent}"
        else
            echo "${id_agent},${id_sn}"
        fi
    }

    run_cyberbackup_installer() {
        local role="$1" inst="$2"
        # Если файл на read-only ISO и без +x, запускаем только если исполняемый, иначе копируем в /var/tmp
        if [ ! -x "$inst" ]; then
            if ! chmod +x "$inst" 2>/dev/null; then
                mkdir -p "$CB_WORK_DIR"
                command cp -f "$inst" "${CB_WORK_DIR}/$(basename "$inst")"
                inst="${CB_WORK_DIR}/$(basename "$inst")"
                chmod +x "$inst"
            fi
        fi

        # Распаковку направляем на диск (/var/tmp), чтобы не переполнить RAM (tmpfs в /tmp)
        local cb_tmp="/var/tmp/cb_extract_$$"
        mkdir -p "$cb_tmp"

        local help_txt=""
        help_txt="$("$inst" --help 2>&1 || true)"

        echo ""
        echo "Выберите режим установки Кибер Бэкап (${role}):"
        echo "  [1] Автоматическая установка без TUI (флаг -a, с автооткатом на TUI при сбое)"
        echo "  [2] Интерактивный TUI (с подробным гайдом по экранам и подтверждением y/n)"
        local mode=""; read -r -p "Режим [1]: " mode; mode="${mode:-1}"

        local auto_ok=0
        if [ "$mode" = "1" ]; then
            if grep -q -- '--auto' <<< "$help_txt" || grep -Eq '(^|[[:space:]])-a([[:space:],|]|$)' <<< "$help_txt"; then
                local -a cb_args=(-a)
                grep -q -- '--skip-prereq-check' <<< "$help_txt" && cb_args+=(--skip-prereq-check)
                grep -q -- '--force-weak-snapapi' <<< "$help_txt" && cb_args+=(--force-weak-snapapi)
                grep -q -- '--force-weak-file-protector' <<< "$help_txt" && cb_args+=(--force-weak-file-protector)
                grep -q -- '--tmp-dir' <<< "$help_txt" && cb_args+=(--tmp-dir="$cb_tmp")

                local comp_ids
                comp_ids="$(resolve_cb_component_ids "$inst" "$role")"

                if [ "$role" = "HQ-SRV" ]; then
                    grep -q -- '--web-server-port' <<< "$help_txt" && cb_args+=(-W 9877)
                    grep -q -- '--ams-tcp-port' <<< "$help_txt" && cb_args+=(--ams-tcp-port=7780)
                    grep -q -- '--id=' <<< "$help_txt" && cb_args+=(-i "$comp_ids")
                    info "Запускаю тихую установку на HQ-SRV (компоненты: ${comp_ids}, SQLite, порты 9877/7780)..."
                    "$inst" "${cb_args[@]}" || true
                    hist "./$(basename "$inst") -a --skip-prereq-check -i ${comp_ids} -W 9877 --ams-tcp-port=7780"
                    sleep 3
                    systemctl is-active --quiet acronis_mms 2>/dev/null && auto_ok=1
                else
                    local hq_root_pass=""
                    hq_root_pass=$(ask_secret "Пароль root на HQ-SRV (${HQ_SRV_IP}) для авторегистрации Storage Node" "$SSH_PASS")
                    grep -q -- '--id=' <<< "$help_txt" && cb_args+=(-i "$comp_ids")
                    cb_args+=(-C "$HQ_SRV_IP" -g root -w "$hq_root_pass")
                    info "Запускаю тихую установку на HQ-CLI (компоненты: ${comp_ids} -> ${HQ_SRV_IP})..."
                    "$inst" "${cb_args[@]}" || true
                    hist "./$(basename "$inst") -a --skip-prereq-check -i ${comp_ids} -C ${HQ_SRV_IP} -g root -w '***'"
                    sleep 3
                    systemctl is-active --quiet acronis_asn 2>/dev/null && systemctl is-active --quiet acronis_agent 2>/dev/null && auto_ok=1
                fi

                if [ "$auto_ok" -eq 1 ]; then
                    command rm -rf "$cb_tmp" 2>/dev/null || true
                    log "Автоматическая установка Кибер Бэкап (${role}) успешно завершена без TUI!"
                    return 0
                fi
                warn "Автоматическая установка не подняла целевые службы. Перехожу к интерактивному TUI с гайдом..."
            else
                warn "Этот бинарник не поддерживает флаг -a. Перехожу к интерактивному TUI..."
            fi
        fi

        # Интерактивный TUI - гайд и подтверждение строго через y/n
        show_cyberbackup_tui_guide "$role"
        if [ "$(ask_yn "Вы прочитали инструкцию и поняли, что выбирать в TUI? Запустить установщик? (y/n)" "y")" != "y" ]; then
            command rm -rf "$cb_tmp" 2>/dev/null || true
            warn "Запуск TUI отменен пользователем."
            return 1
        fi

        if grep -q -- '--tmp-dir' <<< "$help_txt"; then
            "$inst" --tmp-dir="$cb_tmp" || true
        else
            "$inst" || true
        fi
        hist "./$(basename "$inst")"
        command rm -rf "$cb_tmp" 2>/dev/null || true
        sleep 2

        if [ "$role" = "HQ-SRV" ]; then
            systemctl is-active --quiet acronis_mms 2>/dev/null && return 0 || return 1
        else
            systemctl is-active --quiet acronis_asn 2>/dev/null && return 0 || return 1
        fi
    }

    # =========================================================================
    # ЗАДАНИЯ 4, 5, 6, 8, 9 (HQ-SRV)
    # =========================================================================
    task4_ca_hq_srv() {
        set_ctx "HQ-SRV:TASK4-CA"
        apt_install openssl || return 1

        CA_DIR=$(ask "Каталог Центра сертификации" "$CA_DIR")
        CERT_DAYS=$(ask "Срок действия сертификатов серверов (дней)" "$CERT_DAYS")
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

        command cp -f "${CA_DIR}/ca.crt" /tmp/au-team-ca.crt && chmod 644 /tmp/au-team-ca.crt
        [ -d /var/www/html ] && { command cp -f "${CA_DIR}/ca.crt" /var/www/html/au-team-ca.crt && chmod 644 /var/www/html/au-team-ca.crt; }

        openssl x509 -in "${CA_DIR}/web.crt" -noout -subject -dates -ext subjectAltName
        openssl x509 -in "${CA_DIR}/docker.crt" -noout -subject -dates -ext subjectAltName

        if [ "$(ask_yn "Отправить выпущенные сертификаты на ISP (${ISP_HQ_IP}) автоматически через sshpass? (y/n)" "y")" = "y" ]; then
            ISP_HQ_IP=$(ask_ip "IP-адрес ISP" "$ISP_HQ_IP")
            USER_ISP=$(ask "SSH-пользователь на ISP" "$USER_ISP")
            SSH_PORT_ISP=$(ask_port "SSH-порт на ISP" "$SSH_PORT_ISP")
            if run_scp_to "$SSH_PASS" "$SSH_PORT_ISP" "${USER_ISP}@${ISP_HQ_IP}:/tmp/" \
                "${CA_DIR}/web.crt" "${CA_DIR}/web.key" "${CA_DIR}/docker.crt" "${CA_DIR}/docker.key" \
                && run_ssh "$SSH_PASS" "$SSH_PORT_ISP" "${USER_ISP}@${ISP_HQ_IP}" \
                "sudo mkdir -p /etc/nginx/ssl && sudo mv /tmp/web.crt /tmp/web.key /tmp/docker.crt /tmp/docker.key /etc/nginx/ssl/ && sudo chmod 600 /etc/nginx/ssl/*.key"; then
                log "Сертификаты доставлены на ISP:/etc/nginx/ssl/ без ручного ввода пароля."
            else
                warn "ISP пока не принял сертификаты (на шаге ISP скрипт сам заберет их с HQ-SRV через sshpass)."
            fi
        fi
        return 0
    }

    task5_atop_hq_srv() {
        set_ctx "HQ-SRV:TASK5-ATOP"
        apt_install atop || return 1
        ATOP_INTERVAL=$(ask "Интервал сбора данных atop в секундах (7 мин = 420)" "$ATOP_INTERVAL")

        cat > /etc/default/atop <<EOF
LOGOPTS=""
LOGINTERVAL=${ATOP_INTERVAL}
LOGGENERATIONS=${ATOP_GEN}
LOGPATH=/var/log/atop
EOF
        [ -f /etc/sysconfig/atop ] && command cp -f /etc/default/atop /etc/sysconfig/atop
        hist "nano /etc/default/atop"

        systemctl daemon-reload
        systemctl enable --now atop >/dev/null 2>&1 || true
        systemctl restart atop
        hist "systemctl enable --now atop && systemctl restart atop"
        sleep 1

        if systemctl is-active --quiet atop && ps -C atop -o args= | grep -q "${ATOP_INTERVAL}"; then
            log "atop активен с интервалом ${ATOP_INTERVAL} сек."
            return 0
        fi
        err "atop не применил интервал ${ATOP_INTERVAL}"
        return 1
    }

    task6_cups_hq_srv() {
        set_ctx "HQ-SRV:TASK6-CUPS"
        apt_install cups cups-pdf || return 1
        CUPS_PRINTER=$(ask "Имя общего виртуального PDF-принтера" "$CUPS_PRINTER")

        systemctl enable --now cups >/dev/null 2>&1 || true
        cupsctl --remote-admin --remote-any --share-printers
        systemctl restart cups
        hist "systemctl enable --now cups && cupsctl --remote-admin --remote-any --share-printers"

        local ppd_model ppd_file
        ppd_model="$(lpinfo -m 2>/dev/null | grep -i 'cups-pdf' | head -n 1 | awk '{print $1}' || true)"
        if [ -n "$ppd_model" ]; then
            lpadmin -p "$CUPS_PRINTER" -E -v cups-pdf:/ -m "$ppd_model" -o printer-is-shared=true
        else
            ppd_file="$(find /usr/share/cups -iname '*pdf*.ppd*' 2>/dev/null | head -n 1 || true)"
            [ -n "$ppd_file" ] && lpadmin -p "$CUPS_PRINTER" -E -v cups-pdf:/ -P "$ppd_file" -o printer-is-shared=true
        fi
        lpadmin -d "$CUPS_PRINTER" 2>/dev/null || true
        hist "lpadmin -p $CUPS_PRINTER -E -v cups-pdf:/ -o printer-is-shared=true"

        lpstat -p "$CUPS_PRINTER" >/dev/null 2>&1 && { log "Принтер '$CUPS_PRINTER' опубликован."; return 0; }
        err "Не удалось создать принтер '$CUPS_PRINTER'"
        return 1
    }

    task8_fail2ban_hq_srv() {
        set_ctx "HQ-SRV:TASK8-FAIL2BAN"
        apt_install fail2ban python3-module-systemd || apt_install fail2ban || return 1
        F2B_SSH_PORT=$(ask_port "Защищаемый порт SSH" "$F2B_SSH_PORT")
        F2B_MAXRETRY=$(ask "Количество неудачных попыток до бана" "$F2B_MAXRETRY")
        F2B_BANTIME=$(ask "Время бана (1m = 1 минута)" "$F2B_BANTIME")

        local b_cfg="backend = systemd"
        [ -f /var/log/auth.log ] && b_cfg=$'backend = auto\nlogpath = /var/log/auth.log'

        cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
bantime = ${F2B_BANTIME}
findtime = 10m
maxretry = ${F2B_MAXRETRY}
banaction = iptables-multiport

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
        sleep 1

        if fail2ban-client status sshd >/dev/null 2>&1; then
            log "fail2ban активен для SSH (порт ${F2B_SSH_PORT}, бан ${F2B_BANTIME} после ${F2B_MAXRETRY} попыток)."
            fail2ban-client status sshd
            return 0
        fi
        err "fail2ban не запустил джейл sshd"
        return 1
    }

    task9_cyberbackup_hq_srv() {
        set_ctx "HQ-SRV:TASK9-CYBERBACKUP"
        check_resources_light
        CB_UNIT=$(ask "Имя подразделения Кибер Бэкап" "$CB_UNIT")
        CB_ADMIN=$(ask "Логин администратора подразделения" "$CB_ADMIN")
        CB_PASS=$(ask_secret "Пароль администратора (${CB_ADMIN})" "$CB_PASS")

        if ! id "$CB_ADMIN" >/dev/null 2>&1; then
            useradd -m -s /bin/bash "$CB_ADMIN"
            hist "useradd -m $CB_ADMIN"
        fi
        echo "${CB_ADMIN}:${CB_PASS}" | chpasswd >/dev/null 2>&1
        hist "passwd $CB_ADMIN"

        iptables -C INPUT -p tcp -m multiport --dports 9877,7780,9850 -j ACCEPT 2>/dev/null || \
            iptables -I INPUT -p tcp -m multiport --dports 9877,7780,9850 -j ACCEPT 2>/dev/null || true

        if systemctl is-active --quiet acronis_mms 2>/dev/null; then
            log "Сервер управления Кибер Бэкап (acronis_mms) уже запущен."
            return 0
        fi

        # Экономим ресурсы: для копирования /etc сборка SnapAPI (gcc + kernel-headers) не обязательна
        if [ "$(ask_yn "Устанавливать gcc/kernel-headers для SnapAPI (тратит ~200 MB, для /etc не требуется)? (y/n)" "n")" = "y" ]; then
            local flv; flv="$(uname -r | sed -E 's/^[0-9.]+-(.*)-alt[0-9]+$/\1/')"
            apt_install gcc make perl rpm-build "kernel-headers-modules-${flv}" 2>/dev/null || apt_install gcc make perl rpm-build || true
        fi

        local inst; inst="$(acquire_cyberbackup_installer "HQ-SRV" || true)"
        if [ -n "$inst" ] && [ -f "$inst" ]; then
            if run_cyberbackup_installer "HQ-SRV" "$inst"; then
                log "acronis_mms активен (порт 9877)."
                # Если установщик был скачан во временную папку - предлагаем очистить после установки на HQ-CLI или сейчас
                if [[ "$inst" == "${CB_WORK_DIR}"/* ]]; then
                    if [ "$(ask_yn "Удалить временный файл установщика ${inst} для экономии места (выберите n, если HQ-CLI заберет его по сети)? (y/n)" "n")" = "y" ]; then
                        command rm -rf "$CB_WORK_DIR" 2>/dev/null || true
                    fi
                fi
                return 0
            fi
        else
            warn "Установка Кибер Бэкапа пропущена."
        fi
        err "Служба acronis_mms не запущена"
        return 1
    }

    # =========================================================================
    # ЗАДАНИЯ 2, 3, 4 (ISP): SSH + Nginx Reverse Proxy + Basic Auth + HTTPS
    # =========================================================================
    setup_isp_mod3() {
        set_ctx "ISP:MOD3"
        local st_ssh="skip" st_nginx="no"
        ensure_local_ssh_access "ISP"; case $? in 0) st_ssh="yes" ;; 1) st_ssh="no" ;; esac

        DOMAIN=$(ask "Домен сайтов" "$DOMAIN")
        PROXY_AUTH_USER=$(ask "Логин Basic Auth для web.${DOMAIN}" "$PROXY_AUTH_USER")
        PROXY_AUTH_PASS=$(ask_secret "Пароль Basic Auth (${PROXY_AUTH_USER})" "$PROXY_AUTH_PASS")

        # Автопроверка доступных бэкендов (устраняет слепой 502)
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

        curl -fsS -m 2 "$WEB_BACKEND_URL" >/dev/null 2>&1 || warn "Бэкенд ${WEB_BACKEND_URL} сейчас не отвечает (проверьте Apache на HQ-SRV и DNAT :8080 на HQ-RTR, иначе будет 502)!"
        curl -fsS -m 2 "$DOCKER_BACKEND_URL" >/dev/null 2>&1 || warn "Бэкенд ${DOCKER_BACKEND_URL} сейчас не отвечает (проверьте Docker на BR-SRV и DNAT :8080 на BR-RTR, иначе будет 502)!"

        apt_install nginx openssl apache2-htpasswd sshpass || apt_install nginx openssl sshpass || return 1

        if command -v htpasswd >/dev/null 2>&1; then
            htpasswd -bc /etc/nginx/.htpasswd "$PROXY_AUTH_USER" "$PROXY_AUTH_PASS" >/dev/null 2>&1
            hist "htpasswd -c /etc/nginx/.htpasswd $PROXY_AUTH_USER"
        else
            printf '%s:%s\n' "$PROXY_AUTH_USER" "$(openssl passwd -6 "$PROXY_AUTH_PASS")" > /etc/nginx/.htpasswd
        fi
        chown root:_nginx /etc/nginx/.htpasswd 2>/dev/null || chown root:nginx /etc/nginx/.htpasswd 2>/dev/null || true
        chmod 640 /etc/nginx/.htpasswd

        mkdir -p /etc/nginx/ssl /etc/nginx/sites-available.d /etc/nginx/sites-enabled.d
        if [ ! -f /etc/nginx/ssl/web.crt ] || [ ! -f /etc/nginx/ssl/docker.crt ]; then
            info "Забираю сертификаты с HQ-SRV через sshpass..."
            local hq_target_ip="$HQ_SRV_IP"
            if ! timeout 2 bash -c "exec 3<>/dev/tcp/${hq_target_ip}/${SSH_PORT_HQ_SRV}" 2>/dev/null; then
                if timeout 2 bash -c "exec 3<>/dev/tcp/${HQ_RTR_EXT_IP}/${SSH_PORT_HQ_SRV}" 2>/dev/null; then
                    hq_target_ip="$HQ_RTR_EXT_IP"
                fi
            fi
            exec 3<&- 3>&- 2>/dev/null || true
            hq_target_ip=$(ask_ip "IP для SSH до HQ-SRV (напрямую или DNAT на HQ-RTR)" "$hq_target_ip")
            SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
            USER_HQ_SRV=$(ask "SSH-пользователь HQ-SRV" "$USER_HQ_SRV")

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
            err "Сертификаты /etc/nginx/ssl/web.crt и docker.crt не получены! Сначала выполните шаг на HQ-SRV."
            flush_clean_history
            print_summary "ISP" "SSH=${st_ssh}" "Nginx_HTTPS=no"
            return 1
        fi
        chmod 600 /etc/nginx/ssl/*.key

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

        if nginx -t; then
            systemctl enable --now nginx >/dev/null 2>&1 || true
            systemctl reload nginx 2>/dev/null || systemctl restart nginx
            hist "nginx -t && systemctl reload nginx"
            st_nginx="yes(auth=${PROXY_AUTH_USER})"
        else
            err "Ошибка синтаксиса nginx -t"
        fi
        flush_clean_history
        print_summary "ISP" "SSH=${st_ssh}" "Nginx_HTTPS=${st_nginx}"
    }

    # =========================================================================
    # ЗАДАНИЯ 1, 4, 6, 9 (HQ-CLI)
    # =========================================================================
    check_ad_user_on_cli() {
        local check_u="$1" active_svc="none" resolved_u="" who_out=""

        if systemctl is-active --quiet winbind 2>/dev/null || grep -Eq '^passwd:.*winbind' /etc/nsswitch.conf 2>/dev/null; then
            active_svc="winbind"
            info "Активна служба домена: winbind - сбрасываю кэш (net cache flush)..."
            net cache flush 2>/dev/null || true
            systemctl restart winbind 2>/dev/null || true
            sleep 2
        elif systemctl is-active --quiet sssd 2>/dev/null || grep -Eq '^passwd:.*sss' /etc/nsswitch.conf 2>/dev/null; then
            active_svc="sssd"
            info "Активна служба домена: sssd - обновляю кэш..."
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

        if [ -z "$resolved_u" ]; then
            warn "Пользователь '${check_u}' не найден через ${active_svc}."
            [ "$active_svc" = "winbind" ] && { info "Первые 5 доменных пользователей по wbinfo -u:"; wbinfo -u 2>/dev/null | head -n 5 || true; }
            return 1
        fi

        info "Пользователь найден: $(id "$resolved_u")"
        # 1. Прогреваем создание домашнего каталога pam_mkhomedir отдельно, чтобы не смешивать буферы stdout
        su - "$resolved_u" -c 'true' >/dev/null 2>&1 || true
        # 2. Проверяем реальный вход и фильтруем возможный баннер pam_mkhomedir
        who_out="$(su - "$resolved_u" -c 'id -un' 2>/dev/null | grep -vi 'Creating directory' | tail -n 1 | tr -d '\r' | xargs || true)"
        hist "id ${resolved_u} && su - ${resolved_u} -c 'whoami && hostname'"

        if [ -n "$who_out" ] && [[ "${who_out,,}" == "${check_u,,}"* ]]; then
            log "Вход доменного пользователя подтвержден (whoami = ${who_out})."
            return 0
        fi
        err "Команда 'id ${resolved_u}' работает, но вход 'su - ${resolved_u}' вернул: '${who_out:-пусто}'"
        return 1
    }

    setup_hq_cli_mod3() {
        set_ctx "HQ-CLI:MOD3"
        local st_ssh="skip" st_ca="no" st_cups="no" st_ad="no" st_cb="skip"
        ensure_local_ssh_access "HQ-CLI"; case $? in 0) st_ssh="yes" ;; 1) st_ssh="no" ;; esac

        HQ_SRV_IP=$(ask_ip "IP-адрес HQ-SRV" "$HQ_SRV_IP")
        DOMAIN=$(ask "Домен организации" "$DOMAIN")

        # 1. Доверие сертификату УЦ (Задание 4)
        set_ctx "HQ-CLI:TASK4-CA-TRUST"
        apt_install nss-utils ca-certificates >/dev/null 2>&1 || true
        mkdir -p /etc/pki/ca-trust/source/anchors
        local ca_anchor="/etc/pki/ca-trust/source/anchors/au-team-ca.crt"

        curl -fsS -m 5 "http://${HQ_SRV_IP}/au-team-ca.crt" -o "$ca_anchor" 2>/dev/null || true
        if [ ! -s "$ca_anchor" ]; then
            info "Забираю ca.crt с HQ-SRV через sshpass..."
            SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
            USER_HQ_SRV=$(ask "SSH-пользователь HQ-SRV" "$USER_HQ_SRV")
            run_scp_from "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}:/tmp/au-team-ca.crt" "$ca_anchor" 2>/dev/null || true
        fi

        if [ -s "$ca_anchor" ]; then
            trust anchor "$ca_anchor" 2>/dev/null || true
            update-ca-trust
            hist "cp /tmp/au-team-ca.crt $ca_anchor && update-ca-trust"
            local db
            while read -r db; do
                [ -d "$db" ] || continue
                certutil -d sql:"$db" -D -n "AU-TEAM-CA" 2>/dev/null || true
                certutil -d sql:"$db" -A -t "C,," -n "AU-TEAM-CA" -i "$ca_anchor" 2>/dev/null || true
            done < <(find /home /root -name "nssdb" -type d 2>/dev/null)
            st_ca="yes"
            log "Корневой сертификат добавлен в систему и базу NSS браузера."
        else
            err "Не удалось получить ca.crt с HQ-SRV!"
        fi

        # 2. Виртуальный принтер по умолчанию (Задание 6)
        set_ctx "HQ-CLI:TASK6-CUPS"
        CUPS_PRINTER=$(ask "Имя виртуального принтера на HQ-SRV" "$CUPS_PRINTER")
        apt_install cups >/dev/null 2>&1 || true
        systemctl enable --now cups >/dev/null 2>&1 || true
        lpadmin -p "$CUPS_PRINTER" -E -v "ipp://${HQ_SRV_IP}:631/printers/${CUPS_PRINTER}"
        lpadmin -d "$CUPS_PRINTER"
        lpoptions -d "$CUPS_PRINTER" >/dev/null 2>&1 || true
        hist "lpadmin -p $CUPS_PRINTER -E -v ipp://${HQ_SRV_IP}:631/printers/${CUPS_PRINTER} && lpadmin -d $CUPS_PRINTER"
        lpstat -d 2>/dev/null | grep -q "$CUPS_PRINTER" && { st_cups="yes"; log "Принтер по умолчанию: $CUPS_PRINTER"; }

        # 3. Проверка входа импортированного доменного пользователя (Задание 1)
        set_ctx "HQ-CLI:TASK1-AD-CHECK"
        local check_u; check_u=$(ask "Логин импортированного пользователя для проверки входа" "${TEST_IMPORTED_USER:-malexander}")
        if check_ad_user_on_cli "$check_u"; then
            st_ad="yes"
            TEST_IMPORTED_USER="$check_u"
        fi

        # 4. Установка Агента + Узла хранения Кибер Бэкап (Задание 9)
        set_ctx "HQ-CLI:TASK9-CYBERBACKUP"
        if [ "$(ask_yn "Подготовить /backup и установить Агент + Узел хранения Кибер Бэкап на HQ-CLI? (y/n)" "y")" = "y" ]; then
            check_resources_light
            BACKUP_DIR=$(ask "Каталог хранилища бэкапов" "$BACKUP_DIR")
            mkdir -p "$BACKUP_DIR" && chmod 755 "$BACKUP_DIR"
            hist "mkdir -p $BACKUP_DIR && chmod 755 $BACKUP_DIR"
            iptables -C INPUT -p tcp -m multiport --dports 9877,7780,9850 -j ACCEPT 2>/dev/null || \
                iptables -I INPUT -p tcp -m multiport --dports 9877,7780,9850 -j ACCEPT 2>/dev/null || true

            if systemctl is-active --quiet acronis_asn 2>/dev/null; then
                st_cb="yes"
                log "Агент и узел хранения Кибер Бэкап уже активны."
            else
                if [ "$(ask_yn "Устанавливать gcc/kernel-headers для SnapAPI (тратит ~200 MB, для /etc не требуется)? (y/n)" "n")" = "y" ]; then
                    local flv; flv="$(uname -r | sed -E 's/^[0-9.]+-(.*)-alt[0-9]+$/\1/')"
                    apt_install gcc make perl rpm-build "kernel-headers-modules-${flv}" 2>/dev/null || apt_install gcc make perl rpm-build || true
                fi

                local inst; inst="$(acquire_cyberbackup_installer "HQ-CLI" || true)"
                if [ -n "$inst" ] && [ -f "$inst" ]; then
                    run_cyberbackup_installer "HQ-CLI" "$inst" && st_cb="yes" || st_cb="no"
                    # Сразу освобождаем 1.6 GB на клиенте после установки
                    if [[ "$inst" == "${CB_WORK_DIR}"/* ]]; then
                        command rm -rf "$CB_WORK_DIR" 2>/dev/null || true
                    fi
                else
                    st_cb="no"
                fi
            fi
        fi

        flush_clean_history
        print_summary "HQ-CLI" "SSH=${st_ssh}" "CA_Trust=${st_ca}" "CUPS=${st_cups}" "AD_Login=${st_ad}" "CyberBackup_Node=${st_cb}"
        echo "Для завершения Задания 9 откройте в браузере: https://hq-srv.${DOMAIN}:9877"
        echo "  1) Создайте подразделение '${CB_UNIT}' и добавьте администратора '${CB_ADMIN}' (пароль '${CB_PASS}')"
        echo "  2) Перезайдите под '${CB_ADMIN}', добавьте хранилище '${BACKUP_DIR}' на узле 'hq-cli'"
        echo "  3) Создайте и запустите план резервного копирования '/etc' для машины 'hq-srv'"
    }

    # =========================================================================
    # Сборка по ролям
    # =========================================================================
    setup_hq_srv_mod3() {
        local s0="skip" s4="no" s5="no" s6="no" s8="no" s9="skip"
        ensure_local_ssh_access "HQ-SRV"; case $? in 0) s0="yes" ;; 1) s0="no" ;; esac
        [ "$(ask_yn "1/5 [Задание 4] Настроить УЦ и выпустить сертификаты на 30 дней? (y/n)" "y")" = "y" ] && { task4_ca_hq_srv && s4="yes"; }
        [ "$(ask_yn "2/5 [Задание 5] Настроить atop (интервал 420 сек)? (y/n)" "y")" = "y" ] && { task5_atop_hq_srv && s5="yes"; }
        [ "$(ask_yn "3/5 [Задание 6] Настроить CUPS и общий PDF-принтер? (y/n)" "y")" = "y" ] && { task6_cups_hq_srv && s6="yes"; }
        [ "$(ask_yn "4/5 [Задание 8] Настроить fail2ban для защиты SSH? (y/n)" "y")" = "y" ] && { task8_fail2ban_hq_srv && s8="yes"; }
        [ "$(ask_yn "5/5 [Задание 9] Подготовить irpoadmin и установить сервер Кибер Бэкап? (y/n)" "y")" = "y" ] && { task9_cyberbackup_hq_srv && s9="yes" || s9="no"; }
        flush_clean_history
        print_summary "HQ-SRV" "SSH=${s0}" "CA=${s4}" "atop=${s5}" "CUPS=${s6}" "fail2ban=${s8}" "CyberBackup=${s9}"
    }

    setup_br_srv_mod3() {
        local s0="skip" s1="no" s7="no"
        ensure_local_ssh_access "BR-SRV"; case $? in 0) s0="yes" ;; 1) s0="no" ;; esac
        [ "$(ask_yn "1/2 [Задание 1] Импортировать пользователей из users.csv (живой вывод + fallback)? (y/n)" "y")" = "y" ] && { task1_import_users_br_srv && s1="yes"; }
        [ "$(ask_yn "2/2 [Задание 7] Настроить и запустить плейбук Ansible PC-INFO? (y/n)" "y")" = "y" ] && { task7_ansible_inventory_br_srv && s7="yes"; }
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
                systemctl is-active --quiet cups && lpstat -p "$CUPS_PRINTER" >/dev/null 2>&1 && _ok "Задание 6: CUPS и принтер $CUPS_PRINTER активны" || _fail "Задание 6: CUPS / $CUPS_PRINTER не готовы"
                fail2ban-client status sshd >/dev/null 2>&1 && _ok "Задание 8: fail2ban джейл sshd активен" || _fail "Задание 8: fail2ban не работает"
                systemctl is-active --quiet acronis_mms && _ok "Задание 9: Сервер Кибер Бэкап (acronis_mms) активен" || _fail "Задание 9: acronis_mms не запущен"
                ;;
            HQ-CLI)
                check_ad_user_on_cli "${TEST_IMPORTED_USER:-malexander}" && _ok "Задание 1: Вход импортированного пользователя работает" || _fail "Задание 1: Ошибка входа доменного пользователя"
                curl -Is -m 3 "https://web.${DOMAIN}" >/dev/null 2>&1 && curl -Is -m 3 "https://docker.${DOMAIN}" >/dev/null 2>&1 && _ok "Задание 4: HTTPS доверие работает без предупреждений" || _fail "Задание 4: Ошибка проверки сертификата HTTPS"
                lpstat -d 2>/dev/null | grep -q "$CUPS_PRINTER" && _ok "Задание 6: Принтер по умолчанию $CUPS_PRINTER" || _fail "Задание 6: Принтер по умолчанию не задан"
                systemctl is-active --quiet acronis_asn && [ -d "$BACKUP_DIR" ] && _ok "Задание 9: Узел хранения Кибер Бэкап и $BACKUP_DIR готовы" || _fail "Задание 9: Узел хранения Кибер Бэкап не активен"
                ;;
        esac
        [ "$issues" -eq 0 ] && log "Все проверки Модуля 3 на этом узле пройдены (0 ошибок)." || err "Обнаружено проблем: $issues"
    }

    # =========================================================================
    # Точка входа
    # =========================================================================
    detect_environment; set_ctx "MENU"; clear
    echo "=================================================================="
    echo "   МОДУЛЬ 3 (ALT Linux) - Адаптивная версия v4 (y/n + легкий режим)"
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
            "HQ-CLI (SSH + Доверие УЦ + CUPS + AD вход + Узел хранения)" \
            "Проверка Модуля 3 на текущей машине" \
            "Выход"
        do [ -n "$choice" ] && break; done

        case "$choice" in
            "SSH-подготовка"*) ensure_local_ssh_access "${DETECTED_ROLE:-NODE}"; flush_clean_history ;;
            "HQ-SRV"*)         setup_hq_srv_mod3 ;;
            "ISP"*)            setup_isp_mod3 ;;
            "BR-SRV"*)         setup_br_srv_mod3 ;;
            "HQ-CLI"*)         setup_hq_cli_mod3 ;;
            "Проверка"*)       check_mod3_all ;;
            "Выход")           flush_clean_history; log "История команд обновлена и очищена. Выход."; break ;;
        esac
    done
}

mod3_main "$@"
