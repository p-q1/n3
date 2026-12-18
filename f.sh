#!/bin/bash
# Модуль 3 - Эксплуатация объектов сетевой инфраструктуры (ALT Linux)
# Запуск: source <(curl -sL <URL>)  или  source f.sh

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    echo "Ошибка запуска: используйте source <(curl -sL ...) или source f.sh"
    return 1 2>/dev/null || exit 1
fi

mod3_main() {
    set -u
    trap 'set +u' RETURN

    if [ "$EUID" -ne 0 ]; then
        echo "Ошибка: требуются права root. Выполните 'su -' и запустите скрипт снова."
        return 1
    fi

    # Отключаем системные HTTP/HTTPS-прокси для локальных подсетей, чтобы не получать 503 на 127.0.0.1 / 192.168.x.x
    unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY 2>/dev/null || true
    export no_proxy="127.0.0.1,localhost,192.168.0.0/16,172.16.0.0/12,10.0.0.0/8,.au-team.irpo"
    export NO_PROXY="$no_proxy"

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
    local CUPS_PRINTER_DESC="Virtual PDF Printer"
    local CUPS_PRINTER_LOC="HQ-SRV"
    local F2B_SSH_PORT="2026" F2B_MAXRETRY="3" F2B_BANTIME="1m"
    local ANSIBLE_DIR="/etc/ansible" PC_INFO_DIR="/etc/ansible/PC-INFO"
    local BACKUP_DIR="/backup" CB_UNIT="irpo" CB_ADMIN="irpoadmin" CB_PASS="P@ssw0rd"
    local CB_VAULT_NAME="Backup" CB_PLAN_NAME="/etc_backup hq-srv" CB_BACKUP_SRC="/etc/"
    local CB_DOWNLOAD_URL="https://download.cyberprotect.ru/releases/CyberBackup/19.0.43991/CyberBackup_19_64-bit.x86_64"
    local CB_WORK_DIR="/var/tmp/cb_work"
    local CB_RAID_WORK_DIR="/raid/.cb_work"
    local TEST_IMPORTED_USER="malexander"

    local SSH_PASS="P@ssw0rd"
    local ROOT_PASS_HQ_SRV="" ROOT_PASS_HQ_CLI=""
    local SSH_PORT_HQ_SRV="2026" SSH_PORT_BR_SRV="2027" SSH_PORT_HQ_CLI="22" SSH_PORT_ISP="22"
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
        grep -vE '^[[:space:]]*(source|\.)[[:space:]]+|^[[:space:]]*(bash|sh)[[:space:]]+|curl[[:space:]].*\|[[:space:]]*(bash|sh)|wget[[:space:]]|clck\.ru|githubusercontent|mod3\.sh|mod2\.sh|f\.sh|t\.sh|k\.sh' "$hist_file" > "$tmp1" 2>/dev/null || true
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

    ensure_iptables_tcp_accept() {
        local port="$1"
        command -v iptables >/dev/null 2>&1 || return 0
        iptables -C INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null || \
            iptables -I INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null || true
    }

    upsert_hosts_entry() {
        local ip="$1" short_h="$2" dom="$3"
        [ -f /etc/hosts ] || return 0
        validate_ip "$ip" || return 0
        python3 - /etc/hosts "$ip" "$short_h" "$dom" <<'PYEOF'
import re, sys

hosts_path, ip, short_h, dom = sys.argv[1:5]
fqdn = f"{short_h}.{dom}"
with open(hosts_path, "r", encoding="utf-8", errors="replace") as f:
    lines = f.readlines()

new_lines = []
pat = re.compile(rf'(^|\s)({re.escape(short_h)}|{re.escape(fqdn)})(\s|$)', re.I)
for line in lines:
    stripped = line.strip()
    if stripped and not stripped.startswith("#"):
        parts = stripped.split()
        if parts and parts[0].startswith("127.") and pat.search(stripped):
            filtered = [parts[0]] + [tok for tok in parts[1:] if tok.lower() not in (short_h.lower(), fqdn.lower())]
            if len(filtered) > 1:
                new_lines.append(" ".join(filtered) + "\n")
            continue
        if pat.search(stripped):
            continue
    new_lines.append(line)

new_lines.append(f"{ip} {fqdn} {short_h}\n")
with open(hosts_path, "w", encoding="utf-8") as f:
    f.writelines(new_lines)
PYEOF
    }

    ensure_cb_firewall_and_hosts() {
        if command -v iptables >/dev/null 2>&1; then
            iptables -C INPUT -i lo -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -i lo -j ACCEPT 2>/dev/null || true
            iptables -C OUTPUT -o lo -j ACCEPT 2>/dev/null || iptables -I OUTPUT 1 -o lo -j ACCEPT 2>/dev/null || true
            iptables -C INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
                iptables -C INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
                iptables -I INPUT 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
            iptables -C INPUT -p tcp -m multiport --dports 9877,7780,9850,9851,9852,8443 -j ACCEPT 2>/dev/null || \
                iptables -I INPUT -p tcp -m multiport --dports 9877,7780,9850,9851,9852,8443 -j ACCEPT 2>/dev/null || true
        fi
        upsert_hosts_entry "$HQ_SRV_IP" "hq-srv" "$DOMAIN"
        upsert_hosts_entry "$HQ_CLI_IP" "hq-cli" "$DOMAIN"
        upsert_hosts_entry "$BR_SRV_IP" "br-srv" "$DOMAIN"
    }

    # --- Разблокировка входа под root по SSH и локально в ALT Linux ---
    unlock_root_ssh_local() {
        local ssh_port="${1:-}"
        usermod -U root >/dev/null 2>&1 || true
        passwd -u root >/dev/null 2>&1 || true
        case "$(getent passwd root 2>/dev/null | cut -d: -f7)" in
            */nologin|*/false|"") usermod -s /bin/bash root >/dev/null 2>&1 || true ;;
        esac

        local sshd_cfg="/etc/openssh/sshd_config"
        [ -f "$sshd_cfg" ] || sshd_cfg="/etc/ssh/sshd_config"
        if [ -f "$sshd_cfg" ]; then
            if grep -Eq '^[[:space:]]*#?[[:space:]]*PermitRootLogin[[:space:]]+' "$sshd_cfg"; then
                sed -i -E 's/^[[:space:]]*#?[[:space:]]*PermitRootLogin[[:space:]].*/PermitRootLogin yes/' "$sshd_cfg"
            else
                echo "PermitRootLogin yes" >> "$sshd_cfg"
            fi
            if grep -Eq '^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]]+' "$sshd_cfg"; then
                sed -i -E 's/^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]].*/PasswordAuthentication yes/' "$sshd_cfg"
            else
                echo "PasswordAuthentication yes" >> "$sshd_cfg"
            fi
            if grep -Eq '^[[:space:]]*#?[[:space:]]*KbdInteractiveAuthentication[[:space:]]+' "$sshd_cfg"; then
                sed -i -E 's/^[[:space:]]*#?[[:space:]]*KbdInteractiveAuthentication[[:space:]].*/KbdInteractiveAuthentication yes/' "$sshd_cfg"
            fi
            if [ -n "$ssh_port" ] && validate_port "$ssh_port"; then
                ensure_iptables_tcp_accept "$ssh_port"
            fi
            if sshd -t >/dev/null 2>&1; then
                systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true
            fi
        fi
    }

    unlock_root_ssh_remote() {
        local ip="$1" ssh_port="$2" ssh_user="$3" ssh_pass="$4" target_port="${5:-22}"
        local ssh_pw_b64
        ssh_pw_b64="$(printf '%s' "$ssh_pass" | base64 -w0 2>/dev/null || printf '%s' "$ssh_pass" | base64 | tr -d '\n')"
        timeout 12 run_ssh "$ssh_pass" "$ssh_port" "${ssh_user}@${ip}" \
            "if sudo -n true 2>/dev/null; then sudo bash -s -- '${target_port}'; else printf '%s' '${ssh_pw_b64}' | base64 -d | sudo -S -p '' bash -s -- '${target_port}'; fi" <<'REMUNLOCK' >/dev/null 2>&1 || true
tport="$1"
usermod -U root >/dev/null 2>&1 || true
passwd -u root >/dev/null 2>&1 || true
case "$(getent passwd root 2>/dev/null | cut -d: -f7)" in
    */nologin|*/false|"") usermod -s /bin/bash root >/dev/null 2>&1 || true ;;
esac
cfg="/etc/openssh/sshd_config"
[ -f "$cfg" ] || cfg="/etc/ssh/sshd_config"
if [ -f "$cfg" ]; then
    if grep -Eq '^[[:space:]]*#?[[:space:]]*PermitRootLogin[[:space:]]+' "$cfg"; then
        sed -i -E 's/^[[:space:]]*#?[[:space:]]*PermitRootLogin[[:space:]].*/PermitRootLogin yes/' "$cfg"
    else
        echo "PermitRootLogin yes" >> "$cfg"
    fi
    if grep -Eq '^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]]+' "$cfg"; then
        sed -i -E 's/^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]].*/PasswordAuthentication yes/' "$cfg"
    else
        echo "PasswordAuthentication yes" >> "$cfg"
    fi
    if command -v iptables >/dev/null 2>&1 && [ -n "$tport" ]; then
        iptables -C INPUT -p tcp --dport "$tport" -j ACCEPT 2>/dev/null || iptables -I INPUT -p tcp --dport "$tport" -j ACCEPT 2>/dev/null || true
    fi
    if sshd -t >/dev/null 2>&1; then
        systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true
    fi
fi
REMUNLOCK
    }

    # --- Проверка пароля локально и удаленно (ALT Linux /etc/tcb + /etc/shadow + libcrypt + sudo/SSH) ---
    verify_local_user_password() {
        local user="$1" pass="$2"
        [ -n "$pass" ] || return 1
        local pw_b64
        pw_b64="$(printf '%s' "$pass" | base64 -w0 2>/dev/null || printf '%s' "$pass" | base64 | tr -d '\n')"
        python3 - "$user" "$pw_b64" <<'PYEOF'
import base64, ctypes, os, sys

user = sys.argv[1]
pw = base64.b64decode(sys.argv[2]).decode("utf-8", errors="replace")

def get_hash(u):
    for path in (f"/etc/tcb/{u}/shadow", "/etc/shadow"):
        if os.path.isfile(path):
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as f:
                    for line in f:
                        parts = line.rstrip("\r\n").split(":")
                        if len(parts) >= 2 and parts[0] == u:
                            return parts[1]
            except Exception:
                pass
    return None

def check_crypt(password, salt_hash):
    for libname in ("libcrypt.so.1", "libcrypt.so.2", "libcrypt.so"):
        try:
            lib = ctypes.CDLL(libname)
            lib.crypt.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
            lib.crypt.restype = ctypes.c_char_p
            res = lib.crypt(password.encode("utf-8"), salt_hash.encode("utf-8"))
            if res:
                return res.decode("utf-8", errors="replace") == salt_hash
        except Exception:
            continue
    try:
        import crypt
        res = crypt.crypt(password, salt_hash)
        if res is not None:
            return res == salt_hash
    except Exception:
        pass
    return None

h = get_hash(user)
if not h:
    sys.exit(2)
if h in ("!", "*", "!!", "x") or h.startswith("!") or h.startswith("*"):
    sys.exit(1)
ok = check_crypt(pw, h)
if ok is None:
    sys.exit(2)
sys.exit(0 if ok else 1)
PYEOF
        local rc=$?
        [ "$rc" -eq 0 ] && return 0
        if [ "$rc" -eq 2 ] && command -v sshpass >/dev/null 2>&1; then
            local lp; lp="$(detect_local_ssh_port)"
            timeout 5 sshpass -p "$pass" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=3 -o NumberOfPasswordPrompts=1 -o PubkeyAuthentication=no \
                -o PreferredAuthentications=keyboard-interactive,password \
                -p "$lp" "${user}@127.0.0.1" "true" >/dev/null 2>&1 && return 0
        fi
        return 1
    }

    verify_remote_user_password() {
        local ip="$1" ssh_port="$2" ssh_user="$3" ssh_pass="$4" target_user="$5" target_pass="$6"
        [ -n "$target_pass" ] || return 1
        local pw_b64 ssh_pw_b64
        pw_b64="$(printf '%s' "$target_pass" | base64 -w0 2>/dev/null || printf '%s' "$target_pass" | base64 | tr -d '\n')"
        ssh_pw_b64="$(printf '%s' "$ssh_pass" | base64 -w0 2>/dev/null || printf '%s' "$ssh_pass" | base64 | tr -d '\n')"

        # 1. Проверка через обычного SSH-пользователя + sudo на удаленной машине (не требует PermitRootLogin)
        if timeout 10 run_ssh "$ssh_pass" "$ssh_port" "${ssh_user}@${ip}" \
            "if sudo -n true 2>/dev/null; then sudo python3 - '${target_user}' '${pw_b64}'; else printf '%s' '${ssh_pw_b64}' | base64 -d | sudo -S -p '' python3 - '${target_user}' '${pw_b64}'; fi" <<'PYEOF' >/dev/null 2>&1
import base64, ctypes, os, sys

user = sys.argv[1]
pw = base64.b64decode(sys.argv[2]).decode("utf-8", errors="replace")

def get_hash(u):
    for path in (f"/etc/tcb/{u}/shadow", "/etc/shadow"):
        if os.path.isfile(path):
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as f:
                    for line in f:
                        parts = line.rstrip("\r\n").split(":")
                        if len(parts) >= 2 and parts[0] == u:
                            return parts[1]
            except Exception:
                pass
    return None

def check_crypt(password, salt_hash):
    for libname in ("libcrypt.so.1", "libcrypt.so.2", "libcrypt.so"):
        try:
            lib = ctypes.CDLL(libname)
            lib.crypt.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
            lib.crypt.restype = ctypes.c_char_p
            res = lib.crypt(password.encode("utf-8"), salt_hash.encode("utf-8"))
            if res:
                return res.decode("utf-8", errors="replace") == salt_hash
        except Exception:
            continue
    try:
        import crypt
        res = crypt.crypt(password, salt_hash)
        if res is not None:
            return res == salt_hash
    except Exception:
        pass
    return None

h = get_hash(user)
if not h or h in ("!", "*", "!!", "x") or h.startswith("!") or h.startswith("*"):
    sys.exit(1)
ok = check_crypt(pw, h)
sys.exit(0 if ok else 1)
PYEOF
        then
            return 0
        fi

        # 2. Пробуем разблокировать root SSH на удаленной машине и проверить прямой вход
        unlock_root_ssh_remote "$ip" "$ssh_port" "$ssh_user" "$ssh_pass" "$ssh_port"
        if command -v sshpass >/dev/null 2>&1; then
            timeout 6 sshpass -p "$target_pass" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=4 -o NumberOfPasswordPrompts=1 -o PubkeyAuthentication=no \
                -o PreferredAuthentications=keyboard-interactive,password \
                -p "$ssh_port" "${target_user}@${ip}" "true" >/dev/null 2>&1 && return 0
        fi
        return 1
    }

    ask_verified_local_password() {
        local prompt="$1" user="$2" def_pass="$3" candidate=""
        if [ "$user" = "root" ]; then
            unlock_root_ssh_local "$(detect_local_ssh_port)"
        fi
        if [ -n "$def_pass" ] && verify_local_user_password "$user" "$def_pass"; then
            candidate=$(ask_secret "$prompt" "$def_pass")
        else
            read -r -s -p "${prompt}: " candidate
            echo "" >&2
        fi
        while true; do
            if [ -n "$candidate" ] && verify_local_user_password "$user" "$candidate"; then
                info "Пароль для '${user}' (локально) подтвержден." >&2
                echo "$candidate"
                return 0
            fi
            err "Введенный пароль НЕ подходит для пользователя '${user}'!" >&2
            read -r -s -p "Повторите ввод пароля для '${user}': " candidate
            echo "" >&2
        done
    }

    ask_verified_remote_password() {
        local prompt="$1" ip="$2" ssh_port="$3" ssh_user="$4" ssh_pass="$5" target_user="$6" def_pass="$7" candidate=""
        if [ "$target_user" = "root" ]; then
            unlock_root_ssh_remote "$ip" "$ssh_port" "$ssh_user" "$ssh_pass" "$ssh_port"
        fi
        if [ -n "$def_pass" ] && verify_remote_user_password "$ip" "$ssh_port" "$ssh_user" "$ssh_pass" "$target_user" "$def_pass"; then
            candidate=$(ask_secret "$prompt" "$def_pass")
        else
            read -r -s -p "${prompt}: " candidate
            echo "" >&2
        fi
        while true; do
            if [ -n "$candidate" ] && verify_remote_user_password "$ip" "$ssh_port" "$ssh_user" "$ssh_pass" "$target_user" "$candidate"; then
                info "Пароль для '${target_user}' на ${ip} подтвержден." >&2
                echo "$candidate"
                return 0
            fi
            err "Введенный пароль НЕ подходит для пользователя '${target_user}' на ${ip}!" >&2
            read -r -s -p "Повторите ввод пароля для '${target_user}' на ${ip}: " candidate
            echo "" >&2
        done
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

    # --- Обертки sshpass с жесткими таймаутами (без зависаний на DROP) ---
    ensure_sshpass() {
        command -v sshpass >/dev/null 2>&1 || apt_install sshpass openssh-clients >/dev/null 2>&1 || true
    }

    run_ssh() {
        local pass="$1" port="$2" target="$3"; shift 3
        ensure_sshpass
        if command -v sshpass >/dev/null 2>&1; then
            timeout 15 sshpass -p "$pass" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -o NumberOfPasswordPrompts=1 \
                -o PreferredAuthentications=keyboard-interactive,password,publickey \
                -p "$port" "$target" "$@"
        else
            timeout 15 ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -o NumberOfPasswordPrompts=1 \
                -p "$port" "$target" "$@"
        fi
    }

    run_scp_to() {
        local pass="$1" port="$2" dst="$3"; shift 3
        ensure_sshpass
        if command -v sshpass >/dev/null 2>&1; then
            timeout 25 sshpass -p "$pass" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -o NumberOfPasswordPrompts=1 \
                -o PreferredAuthentications=keyboard-interactive,password,publickey \
                -P "$port" "$@" "$dst"
        else
            timeout 25 scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -o NumberOfPasswordPrompts=1 \
                -P "$port" "$@" "$dst"
        fi
    }

    run_scp_from() {
        local pass="$1" port="$2" src="$3" dst="$4"
        ensure_sshpass
        if command -v sshpass >/dev/null 2>&1; then
            timeout 25 sshpass -p "$pass" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -o NumberOfPasswordPrompts=1 \
                -o PreferredAuthentications=keyboard-interactive,password,publickey \
                -P "$port" "$src" "$dst"
        else
            timeout 25 scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -o NumberOfPasswordPrompts=1 \
                -P "$port" "$src" "$dst"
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
        for p in "$pref" 2026 2027 22; do
            if timeout 2 bash -c "exec 3<>/dev/tcp/${ip}/${p}" 2>/dev/null; then
                exec 3<&- 3>&- 2>/dev/null || true
                echo "$p"; return 0
            fi
        done
        echo "$pref"
    }

    resolve_host_ip() {
        local res=""
        res="$(getent ahostsv4 "$1" 2>/dev/null | awk '$1 !~ /^127\./ {print $1; exit}')"
        [ -z "$res" ] && res="$(getent ahostsv4 "${1}.${DOMAIN}" 2>/dev/null | awk '$1 !~ /^127\./ {print $1; exit}')"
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

        echo "${ssh_user}:${SSH_PASS}" | chpasswd >/dev/null 2>&1
        hist "passwd $ssh_user"

        local u_home
        u_home="$(getent passwd "$ssh_user" | cut -d: -f6)"
        [ -z "$u_home" ] && u_home="/home/${ssh_user}"
        mkdir -p "${u_home}/.ssh" && chmod 700 "${u_home}/.ssh"
        touch "${u_home}/.ssh/authorized_keys" && chmod 600 "${u_home}/.ssh/authorized_keys"
        chown -R "${ssh_user}:${ssh_user}" "${u_home}/.ssh" 2>/dev/null || true

        getent group wheel >/dev/null 2>&1 && usermod -aG wheel "$ssh_user" >/dev/null 2>&1 || true
        mkdir -p /etc/sudoers.d
        cat > "/etc/sudoers.d/90-${ssh_user}-nopasswd" <<EOF
Defaults:${ssh_user} !requiretty
${ssh_user} ALL=(ALL) NOPASSWD: ALL
EOF
        chmod 0440 "/etc/sudoers.d/90-${ssh_user}-nopasswd"

        usermod -U root >/dev/null 2>&1 || true
        passwd -u root >/dev/null 2>&1 || true
        case "$(getent passwd root 2>/dev/null | cut -d: -f7)" in
            */nologin|*/false|"") usermod -s /bin/bash root >/dev/null 2>&1 || true ;;
        esac

        local sshd_cfg="/etc/openssh/sshd_config"
        [ -f "$sshd_cfg" ] || sshd_cfg="/etc/ssh/sshd_config"
        if [ -f "$sshd_cfg" ]; then
            grep -Eq '^[[:space:]]*#?[[:space:]]*Port[[:space:]]+' "$sshd_cfg" \
                && sed -i -E "s/^[[:space:]]*#?[[:space:]]*Port[[:space:]].*/Port ${ssh_port}/" "$sshd_cfg" \
                || echo "Port ${ssh_port}" >> "$sshd_cfg"
            grep -Eq '^[[:space:]]*#?[[:space:]]*PermitRootLogin[[:space:]]+' "$sshd_cfg" \
                && sed -i -E 's/^[[:space:]]*#?[[:space:]]*PermitRootLogin[[:space:]].*/PermitRootLogin yes/' "$sshd_cfg" \
                || echo "PermitRootLogin yes" >> "$sshd_cfg"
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
            log "SSH + sshpass готовы: пользователь '${ssh_user}' (и root разблокирован), порт ${ssh_port}."
            set_ctx "$prev_ctx"; return 0
        fi
        err "Служба sshd не слушает порт ${ssh_port}!"
        set_ctx "$prev_ctx"; return 1
    }

    # =========================================================================
    # ЗАДАНИЕ 1 (BR-SRV): Импорт пользователей (живой вывод + Fallback)
    # =========================================================================
    import_users_fallback_py() {
        local csv_file="$1"
        python3 -u - "$csv_file" "$DOMAIN" <<'PYEOF'
import csv, re, subprocess, sys

csv_path, domain = sys.argv[1], sys.argv[2]

with open(csv_path, 'rb') as fb:
    raw_bytes = fb.read()

try:
    text = raw_bytes.decode('utf-8-sig')
except UnicodeDecodeError:
    text = raw_bytes.decode('cp1251', errors='replace')

raw_lines = [line for line in text.splitlines() if line.strip()]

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

        samba-tool domain passwordsettings set --complexity=off --min-pwd-length=1 --min-pwd-age=0 --max-pwd-age=0 >/dev/null 2>&1 || true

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
            [ -z "$found_csv" ] && found_csv="$(find "$ISO_MOUNT" -maxdepth 4 -type f -iname '*user*.csv' 2>/dev/null | head -n 1 || true)"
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
                    printf 'users.csv\n' | ./import.sh users.csv 2>&1 || true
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

        if ! (cd "$ANSIBLE_DIR" && ansible -o hq-srv:hq-cli -m ping >/dev/null 2>&1); then
            info "Рассылаю SSH-ключ через sshpass на HQ-SRV и HQ-CLI..."
            ensure_sshpass
            timeout 12 sshpass -p "$SSH_PASS" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -i "${key_file}.pub" -p "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" 2>/dev/null || true
            timeout 12 sshpass -p "$SSH_PASS" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -i "${key_file}.pub" -p "$SSH_PORT_HQ_CLI" "${USER_HQ_CLI}@${HQ_CLI_IP}" 2>/dev/null || true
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
    # Кибер Бэкап: исправление PAM (ALT Linux), права групп, запуск служб и API
    # =========================================================================
    fix_cyberbackup_pam_and_perms() {
        local admin_user="${1:-irpoadmin}"
        local extra_user="${2:-sshuser}"
        local pam_f grp svc_u changed=0

        mkdir -p /etc/pam.d

        for pam_f in /etc/pam.d/acronisagent /etc/pam.d/*acronis* /etc/pam.d/*cyber*; do
            case "$pam_f" in
                *'*'*) continue ;;
            esac
            cat > "$pam_f" <<'EOF'
#%PAM-1.0
auth     include  system-auth
account  include  system-auth
password include  system-auth
session  include  system-auth
EOF
            chmod 644 "$pam_f" 2>/dev/null || true
            changed=1
        done

        for svc_u in acronis cyberbackup cyberprotect; do
            if id "$svc_u" >/dev/null 2>&1; then
                getent group tcb >/dev/null 2>&1 && usermod -aG tcb "$svc_u" 2>/dev/null || true
                getent group shadow >/dev/null 2>&1 && usermod -aG shadow "$svc_u" 2>/dev/null || true
                changed=1
            fi
        done

        for grp in $(getent group | awk -F: 'tolower($1) ~ /(acronis|cyber)/ {print $1}'); do
            usermod -aG "$grp" root 2>/dev/null && changed=1 || true
            id "$admin_user" >/dev/null 2>&1 && usermod -aG "$grp" "$admin_user" 2>/dev/null || true
            id "$extra_user" >/dev/null 2>&1 && usermod -aG "$grp" "$extra_user" 2>/dev/null || true
        done
        getent group wheel >/dev/null 2>&1 && {
            usermod -aG wheel root 2>/dev/null || true
            id "$admin_user" >/dev/null 2>&1 && usermod -aG wheel "$admin_user" 2>/dev/null || true
        }

        local acc_xml
        for acc_xml in /etc/Acronis/*.config /etc/Acronis/*/*.config /var/lib/Acronis/*/*.config; do
            [ -f "$acc_xml" ] || continue
            if grep -q 'pam_succeed_if' "$acc_xml" 2>/dev/null; then
                sed -i 's/pam_succeed_if[^<]*/system-auth/g' "$acc_xml" 2>/dev/null || true
                changed=1
            fi
        done

        ensure_cb_firewall_and_hosts
        [ "$changed" -eq 1 ] && systemctl daemon-reload 2>/dev/null || true
    }

    list_cb_running_units() {
        systemctl list-units --type=service --state=running --no-legend --no-pager 2>/dev/null \
            | awk '{print $1}' \
            | grep -iE '(acronis|cyberprotect|cyberbackup|storageserver|storage_?node)' \
            || true
    }

    start_cb_installed_units() {
        local u init_s
        ensure_cb_firewall_and_hosts
        systemctl daemon-reload 2>/dev/null || true
        for u in acronis_asm.service acronis_ams.service acronis_mms.service acronis_web.service acronis_asn.service; do
            systemctl is-active --quiet "$u" 2>/dev/null || systemctl start "$u" 2>/dev/null || true
        done
        while read -r u; do
            [ -n "$u" ] || continue
            systemctl is-active --quiet "$u" 2>/dev/null || systemctl start "$u" 2>/dev/null || true
        done < <(
            systemctl list-unit-files --type=service --no-legend --no-pager 2>/dev/null \
                | awk '{print $1}' \
                | grep -iE '^(acronis|cyberprotect|cyberbackup|storageserver|storage_?node)' \
                || true
        )
        for init_s in /etc/rc.d/init.d/*acronis* /etc/rc.d/init.d/*cyber* /etc/init.d/*acronis* /etc/init.d/*cyber*; do
            [ -x "$init_s" ] || continue
            "$init_s" status >/dev/null 2>&1 || "$init_s" start >/dev/null 2>&1 || true
        done
    }

    wait_cb_api_ready() {
        local host="$1" max_sec="${2:-45}"
        local elapsed=0 http_info="000|" https_info="000|"
        local code_http="000" loc_http="" code_https="000" loc_https=""
        local follow_http="000" follow_https="000"
        while [ "$elapsed" -lt "$max_sec" ]; do
            http_info="$(curl --noproxy '*' -s -m 3 -o /dev/null -w '%{http_code}|%{redirect_url}' "http://${host}:9877/api/account_server/v2/users/me" 2>/dev/null || echo '000|')"
            code_http="${http_info%%|*}"; loc_http="${http_info#*|}"
            https_info="$(curl --noproxy '*' -sk -m 3 -o /dev/null -w '%{http_code}|%{redirect_url}' "https://${host}:9877/api/account_server/v2/users/me" 2>/dev/null || echo '000|')"
            code_https="${https_info%%|*}"; loc_https="${https_info#*|}"

            if [[ "$code_http" =~ ^(200|401|403|405)$ ]] || [[ "$code_https" =~ ^(200|401|403|405)$ ]]; then
                log "API сервера управления (${host}:9877) готов (HTTP=${code_http}, HTTPS=${code_https})."
                return 0
            fi

            if [[ "$code_http" =~ ^(301|302|303|307|308)$ ]] || [[ "$code_https" =~ ^(301|302|303|307|308)$ ]]; then
                if [[ "${loc_http,,}${loc_https,,}" != *"/error"* ]] && [[ "${loc_http,,}${loc_https,,}" != *"503"* ]]; then
                    follow_http="$(curl --noproxy '*' -sLk --max-redirs 5 -m 4 -o /dev/null -w '%{http_code}' "http://${host}:9877/api/account_server/v2/users/me" 2>/dev/null || echo 000)"
                    follow_https="$(curl --noproxy '*' -sLk --max-redirs 5 -m 4 -o /dev/null -w '%{http_code}' "https://${host}:9877/api/account_server/v2/users/me" 2>/dev/null || echo 000)"
                    if [[ "$follow_http" =~ ^(200|301|302|303|307|308|401|403|405)$ ]] || [[ "$follow_https" =~ ^(200|301|302|303|307|308|401|403|405)$ ]]; then
                        log "API/веб-консоль (${host}:9877) готовы (HTTP=${code_http}->${follow_http}, HTTPS=${code_https}->${follow_https})."
                        return 0
                    fi
                    if [[ ! "$follow_http" =~ ^50[234]$ ]] && [[ ! "$follow_https" =~ ^50[234]$ ]]; then
                        log "API/веб-консоль (${host}:9877) отвечают редиректом (HTTP=${code_http}${loc_http:+->$loc_http}, HTTPS=${code_https}${loc_https:+->$loc_https})."
                        return 0
                    fi
                fi
            fi

            if [ "$elapsed" -eq 0 ] || [ $((elapsed % 10)) -eq 0 ]; then
                info "Ожидаю готовность бэкенда acronis_asm/ams на ${host}:9877 (сейчас HTTP=${code_http}${loc_http:+->$loc_http}, HTTPS=${code_https}${loc_https:+->$loc_https}, ${elapsed}/${max_sec}с)..."
            fi
            sleep 2
            elapsed=$((elapsed + 2))
        done
        warn "Таймаут ожидания API на ${host}:9877 (HTTP=${code_http}, HTTPS=${code_https})."
        return 1
    }

    is_cb_agent_active() {
        list_cb_running_units | grep -qiE '(mms|agent)' && return 0
        pgrep -fi '/(Acronis|CyberProtect|CyberBackup)/.*(mms|agent|service_process)' >/dev/null 2>&1 && return 0
        pgrep -x mms >/dev/null 2>&1 && return 0
        return 1
    }

    is_cb_storage_active() {
        list_cb_running_units | grep -qiE '(asn|storage)' && return 0
        ss -tln 2>/dev/null | grep -Eq '[:.](9850|9851|9852)[[:space:]]' && return 0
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
        f="$(find "$ISO_MOUNT" "$CB_WORK_DIR" "$CB_RAID_WORK_DIR" /root /var/tmp /opt -maxdepth 3 -type f \( -iname 'CyberBackup*.x86_64' -o -iname 'CyberBackup*.bin' \) 2>/dev/null | head -n 1 || true)"
        [ -n "$f" ] && { echo "$f"; return 0; }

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
                "sudo find ${ISO_MOUNT} ${CB_WORK_DIR} ${CB_RAID_WORK_DIR} /root /var/tmp /opt -maxdepth 3 -type f \( -iname 'CyberBackup*.x86_64' -o -iname 'CyberBackup*.bin' \) 2>/dev/null | head -n 1" 2>/dev/null || true)"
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
            warn "Файл установщика CyberBackup_*.x86_64 не найден локально." >&2
            echo "  [1] Скачать из интернета (${CB_DOWNLOAD_URL})" >&2
            echo "  [2] Пересканировать ISO-приводы (если подключили sof.iso в Proxmox)" >&2
            echo "  [3] Пропустить установку Кибер Бэкапа" >&2
            local act=""; read -r -p "Выбор [1]: " act; act="${act:-1}"
            case "$act" in
                1)
                    CB_DOWNLOAD_URL=$(ask "URL установщика" "$CB_DOWNLOAD_URL")
                    mkdir -p "$work_dir"
                    local fname; fname="$(basename "$CB_DOWNLOAD_URL")"
                    [ -z "$fname" ] && fname="CyberBackup_19_64-bit.x86_64"
                    local dst="${work_dir}/${fname}"
                    info "Скачиваю ${CB_DOWNLOAD_URL} -> ${dst}..." >&2
                    if command -v wget >/dev/null 2>&1; then
                        wget --show-progress -O "$dst" "$CB_DOWNLOAD_URL" >&2 && [ -s "$dst" ] && { hist "wget $CB_DOWNLOAD_URL"; echo "$dst"; return 0; }
                    else
                        curl -fL --progress-bar -o "$dst" "$CB_DOWNLOAD_URL" >&2 && [ -s "$dst" ] && { hist "curl -LO $CB_DOWNLOAD_URL"; echo "$dst"; return 0; }
                    fi
                    command rm -f "$dst" 2>/dev/null || true
                    err "Не удалось скачать файл." >&2
                    ;;
                2)
                    found="$(scan_cyberbackup_local || true)"
                    [ -n "$found" ] && [ -f "$found" ] && { echo "$found"; return 0; }
                    err "В подключенных ISO-приводах файл CyberBackup* не найден." >&2
                    ;;
                3) return 1 ;;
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

        warn "Не удалось автоматически сопоставить оба ID из --components-list. Вывод бинарника:" >&2
        printf '%s\n' "$comp_out" >&2
        local fallback_def=""
        [ "$role" = "HQ-SRV" ] && fallback_def="${id_mgmt:-AcronisCentralizedManagementServer},${id_agent:-BackupAndRecoveryAgent}" \
                               || fallback_def="${id_agent:-BackupAndRecoveryAgent},${id_sn:-StorageServer}"
        ask "Укажите 2 ID компонентов через запятую из списка выше" "$fallback_def"
    }

    run_cyberbackup_auto() {
        local role="$1" inst="$2"
        local work_dir; work_dir="$(pick_cb_work_dir)"
        ensure_cb_firewall_and_hosts

        local root_mb raid_mb
        root_mb="$(df -Pm / 2>/dev/null | awk 'NR==2{print $4}' || echo 0)"
        if [[ "$inst" == "${CB_WORK_DIR}"/* ]] && [ "${root_mb:-0}" -lt 3500 ] && mountpoint -q /raid 2>/dev/null; then
            raid_mb="$(df -Pm /raid 2>/dev/null | awk 'NR==2{print $4}' || echo 0)"
            if [ "${raid_mb:-0}" -ge 2200 ]; then
                info "На / мало места (${root_mb} MB) - временно переношу установщик на /raid..."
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

        info "Определяю точные ID компонентов установщика..."
        local comp_ids
        comp_ids="$(resolve_cb_component_ids "$inst" "$role" "$cb_tmp")"

        local w=0 running_u=""
        if [ "$role" = "HQ-SRV" ]; then
            grep -q -- '--web-server-port' <<< "$help_txt" && cb_args+=(-W 9877)
            grep -q -- '--ams-tcp-port' <<< "$help_txt" && cb_args+=(--ams-tcp-port=7780)
            grep -q -- '--id=' <<< "$help_txt" && cb_args+=(-i "$comp_ids")
            info "Тихая автоустановка на HQ-SRV (компоненты: ${comp_ids}, SQLite, порты 9877/7780, tmp: ${cb_tmp})..."
            "$inst" "${cb_args[@]}" || true
            hist "./$(basename "$inst") -a --skip-prereq-check -i ${comp_ids} -W 9877 --ams-tcp-port=7780"
            command rm -rf "$cb_tmp" 2>/dev/null || true
            fix_cyberbackup_pam_and_perms "$CB_ADMIN" "$USER_HQ_SRV"
            start_cb_installed_units

            info "Ожидаю запуск веб-консоли и внутренних служб (acronis_asm/ams) на порту 9877..."
            if wait_cb_api_ready "127.0.0.1" 45; then
                running_u="$(list_cb_running_units | tr '\n' ' ' | xargs || true)"
                log "Сервер управления Кибер Бэкап активен и готов к подключениям (порт 9877 | службы: ${running_u:-OK})!"
                return 0
            fi
            err "Сервер управления не ответил на 9877 (проверьте свободное место на /: df -h / и ОЗУ: free -m)."
            return 1
        else
            ROOT_PASS_HQ_SRV="$(ask_verified_remote_password "Пароль root на HQ-SRV (${HQ_SRV_IP}) для авторегистрации StorageServer" "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$SSH_PASS" "root" "${ROOT_PASS_HQ_SRV:-$SSH_PASS}")"
            local hq_root_pass="$ROOT_PASS_HQ_SRV"

            info "Подготавливаю службы (acronis_asm/ams/mms/web), firewall (lo, 9877, 7780) и PAM на HQ-SRV (${HQ_SRV_IP})..."
            run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" "sudo bash -s" <<'REMPAM'
mkdir -p /etc/pam.d
for pam_f in /etc/pam.d/acronisagent /etc/pam.d/*acronis* /etc/pam.d/*cyber*; do
    case "$pam_f" in *'*'*) continue ;; esac
    printf '#%%PAM-1.0\nauth     include  system-auth\naccount  include  system-auth\npassword include  system-auth\nsession  include  system-auth\n' > "$pam_f"
    chmod 644 "$pam_f" 2>/dev/null || true
done
for svc_u in acronis cyberbackup cyberprotect; do
    if id "$svc_u" >/dev/null 2>&1; then
        getent group tcb >/dev/null 2>&1 && usermod -aG tcb "$svc_u" 2>/dev/null || true
        getent group shadow >/dev/null 2>&1 && usermod -aG shadow "$svc_u" 2>/dev/null || true
    fi
done
for grp in $(getent group | awk -F: 'tolower($1) ~ /(acronis|cyber)/ {print $1}'); do
    usermod -aG "$grp" root 2>/dev/null || true
    id irpoadmin >/dev/null 2>&1 && usermod -aG "$grp" irpoadmin 2>/dev/null || true
done
getent group wheel >/dev/null 2>&1 && usermod -aG wheel root 2>/dev/null || true

if command -v iptables >/dev/null 2>&1; then
    iptables -C INPUT -i lo -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -i lo -j ACCEPT 2>/dev/null || true
    iptables -C OUTPUT -o lo -j ACCEPT 2>/dev/null || iptables -I OUTPUT 1 -o lo -j ACCEPT 2>/dev/null || true
    iptables -C INPUT -p tcp -m multiport --dports 9877,7780,9850,9851,9852,8443 -j ACCEPT 2>/dev/null || \
        iptables -I INPUT -p tcp -m multiport --dports 9877,7780,9850,9851,9852,8443 -j ACCEPT 2>/dev/null || true
fi

systemctl daemon-reload 2>/dev/null || true
for u in acronis_asm.service acronis_ams.service acronis_mms.service acronis_web.service; do
    systemctl is-active --quiet "$u" 2>/dev/null || systemctl restart "$u" 2>/dev/null || true
done
for init_s in /etc/rc.d/init.d/*acronis* /etc/rc.d/init.d/*cyber* /etc/init.d/*acronis* /etc/init.d/*cyber*; do
    [ -x "$init_s" ] || continue
    "$init_s" status >/dev/null 2>&1 || "$init_s" start >/dev/null 2>&1 || true
done
REMPAM

            if ! wait_cb_api_ready "$HQ_SRV_IP" 45; then
                err "Сервер управления на ${HQ_SRV_IP}:9877 по-прежнему недоступен или возвращает 503. Проверьте службы на HQ-SRV."
                command rm -rf "$cb_tmp" 2>/dev/null || true
                return 1
            fi

            local -a reg_args=("${cb_args[@]}")
            grep -q -- '--id=' <<< "$help_txt" && reg_args+=(-i "$comp_ids")
            if grep -q -- '--rain=' <<< "$help_txt" || grep -Eq '(^|[[:space:]])-C([[:space:],|]|$)' <<< "$help_txt"; then
                reg_args+=(-C "$HQ_SRV_IP")
            fi
            if grep -q -- '--login=' <<< "$help_txt"; then
                reg_args+=(--login=root)
            else
                reg_args+=(-g root)
            fi
            if grep -q -- '--password=' <<< "$help_txt"; then
                reg_args+=(--password="$hq_root_pass")
            else
                reg_args+=(-w "$hq_root_pass")
            fi

            info "Тихая автоустановка на HQ-CLI (компоненты: ${comp_ids} -> ${HQ_SRV_IP}, tmp: ${cb_tmp})..."
            "$inst" "${reg_args[@]}" || true
            hist "./$(basename "$inst") -a --skip-prereq-check -i ${comp_ids} -C ${HQ_SRV_IP} -g root -w '***'"

            if ! is_cb_cli_active; then
                warn "Пробую локальную установку компонентов (${comp_ids}) с последующей регистрацией через RegisterAgent..."
                local -a local_args=("${cb_args[@]}")
                grep -q -- '--id=' <<< "$help_txt" && local_args+=(-i "$comp_ids")
                "$inst" "${local_args[@]}" || true
            fi

            command rm -rf "$cb_tmp" 2>/dev/null || true
            fix_cyberbackup_pam_and_perms "$CB_ADMIN" "$USER_HQ_CLI"
            start_cb_installed_units

            local reg_tool=""
            reg_tool="$(find /usr/lib /opt -maxdepth 5 -type f -name 'RegisterAgent' 2>/dev/null | head -n 1 || true)"
            if [ -n "$reg_tool" ] && [ -x "$reg_tool" ]; then
                "$reg_tool" -o register -t cloud -a "http://${HQ_SRV_IP}:9877" -u root -p "$hq_root_pass" >/dev/null 2>&1 || \
                "$reg_tool" -o register -t cloud -a "https://${HQ_SRV_IP}:9877" -u root -p "$hq_root_pass" >/dev/null 2>&1 || \
                "$reg_tool" -o register -a "http://${HQ_SRV_IP}:9877" -u root -p "$hq_root_pass" >/dev/null 2>&1 || \
                "$reg_tool" -o register -a "https://${HQ_SRV_IP}:9877" -u root -p "$hq_root_pass" >/dev/null 2>&1 || true
            fi

            while [ "$w" -lt 25 ]; do
                if is_cb_cli_active; then
                    running_u="$(list_cb_running_units | tr '\n' ' ' | xargs || true)"
                    log "Агент и узел хранения Кибер Бэкап успешно установлены и активны (${running_u:-порты/процессы OK})!"
                    return 0
                fi
                sleep 1; w=$((w + 1))
            done

            err "Службы агента или узла хранения Кибер Бэкап не обнаружены после автоустановки."
            info "Диагностика юнитов и портов:"
            systemctl list-units --all --no-pager 2>/dev/null | grep -iE 'acronis|cyber|storageserver|storage_node|mms|ams|asm|asn' || true
            ss -tlpn 2>/dev/null | grep -E '9850|9851|9852|7780|9877' || true
            return 1
        fi
    }

    # =========================================================================
    # Полная автонастройка веб-консоли Кибер Бэкап (v15: фикс action:create + acrocmd)
    # =========================================================================
    configure_cyberbackup_web_console() {
        local prev_ctx="$LOG_CTX"
        set_ctx "${DETECTED_ROLE:-NODE}:CB-WEB-AUTO"

        local srv_root_pass="" cli_root_pass=""
        if [ "$DETECTED_ROLE" = "HQ-SRV" ]; then
            unlock_root_ssh_local "$SSH_PORT_HQ_SRV"
            unlock_root_ssh_remote "$HQ_CLI_IP" "$SSH_PORT_HQ_CLI" "$USER_HQ_CLI" "$SSH_PASS" "$SSH_PORT_HQ_CLI"
            ROOT_PASS_HQ_SRV="$(ask_verified_local_password "Пароль root от HQ-SRV (вход в веб-консоль Кибер Бэкап)" "root" "${ROOT_PASS_HQ_SRV:-$SSH_PASS}")"
            ROOT_PASS_HQ_CLI="$(ask_verified_remote_password "Пароль root от HQ-CLI (доступ к узлу хранения bsp://hq-cli.${DOMAIN})" "$HQ_CLI_IP" "$SSH_PORT_HQ_CLI" "$USER_HQ_CLI" "$SSH_PASS" "root" "${ROOT_PASS_HQ_CLI:-$ROOT_PASS_HQ_SRV}")"
        else
            unlock_root_ssh_remote "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$SSH_PASS" "$SSH_PORT_HQ_SRV"
            unlock_root_ssh_local "$SSH_PORT_HQ_CLI"
            ROOT_PASS_HQ_SRV="$(ask_verified_remote_password "Пароль root от HQ-SRV (вход в веб-консоль Кибер Бэкап)" "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$SSH_PASS" "root" "${ROOT_PASS_HQ_SRV:-$SSH_PASS}")"
            ROOT_PASS_HQ_CLI="$(ask_verified_local_password "Пароль root от HQ-CLI (доступ к узлу хранения bsp://hq-cli.${DOMAIN})" "root" "${ROOT_PASS_HQ_CLI:-$ROOT_PASS_HQ_SRV}")"
        fi
        srv_root_pass="$ROOT_PASS_HQ_SRV"
        cli_root_pass="$ROOT_PASS_HQ_CLI"

        BACKUP_DIR=$(ask "Каталог хранилища на узле hq-cli" "$BACKUP_DIR")
        CB_VAULT_NAME=$(ask "Имя хранилища в веб-консоли" "$CB_VAULT_NAME")
        CB_PLAN_NAME=$(ask "Имя плана резервного копирования" "$CB_PLAN_NAME")
        CB_BACKUP_SRC=$(ask "Каталог для резервного копирования с HQ-SRV" "$CB_BACKUP_SRC")

        local srv_pw_b64 cli_pw_b64 adm_pw_b64 v_path
        srv_pw_b64="$(printf '%s' "$srv_root_pass" | base64 -w0 2>/dev/null || printf '%s' "$srv_root_pass" | base64 | tr -d '\n')"
        cli_pw_b64="$(printf '%s' "$cli_root_pass" | base64 -w0 2>/dev/null || printf '%s' "$cli_root_pass" | base64 | tr -d '\n')"
        adm_pw_b64="$(printf '%s' "$CB_PASS" | base64 -w0 2>/dev/null || printf '%s' "$CB_PASS" | base64 | tr -d '\n')"
        v_path="${BACKUP_DIR%/}"
        [ -z "$v_path" ] && v_path="/backup"

        local cb_py_script
        read -r -d '' cb_py_script <<'PYEOF' || true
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
vault_path = sys.argv[4].rstrip("/") or "/backup"
vault_name = sys.argv[5]
plan_name = sys.argv[6]
backup_source = sys.argv[7]
unit_name = sys.argv[8]
admin_user = sys.argv[9]
admin_pass = base64.b64decode(sys.argv[10]).decode("utf-8")

hq_srv_fqdn = f"hq-srv.{domain}"
hq_cli_fqdn = f"hq-cli.{domain}"


def is_html_payload(res) -> bool:
    if isinstance(res, dict) and isinstance(res.get("raw"), str):
        sample = res["raw"].lstrip().lower()
        return sample.startswith("<!doctype html") or sample.startswith("<html") or "<html" in sample[:400]
    return False


class CBClient:
    def __init__(self, url: str):
        self.base_url = url.rstrip("/")
        self.last_url = self.base_url
        self.ctx = ssl._create_unverified_context()
        self.jar = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(
            urllib.request.ProxyHandler({}),
            urllib.request.HTTPSHandler(context=self.ctx),
            urllib.request.HTTPHandler(),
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
                self.last_url = resp.geturl()
                raw = resp.read().decode("utf-8", errors="replace")
                if not raw.strip():
                    return resp.status, {}
                try:
                    return resp.status, json.loads(raw)
                except json.JSONDecodeError:
                    return resp.status, {"raw": raw}
        except urllib.error.HTTPError as e:
            self.last_url = e.geturl()
            raw = e.read().decode("utf-8", errors="replace")
            try:
                return e.code, json.loads(raw)
            except Exception:
                return e.code, {"error": raw}
        except Exception as e:
            return 0, {"error": str(e)}

    def wait_backend(self, timeout_sec: int = 40) -> bool:
        deadline = time.time() + timeout_sec
        while time.time() < deadline:
            st, _ = self.req("GET", "/api/account_server/v2/users/me")
            if st in (200, 301, 302, 303, 307, 308, 401, 403, 405):
                return True
            time.sleep(2)
        return False

    def align_scheme_from_root(self):
        self.req("GET", "/")
        parsed = urllib.parse.urlparse(self.last_url or "")
        if parsed.scheme in ("http", "https") and parsed.netloc:
            target_port = parsed.port or (443 if parsed.scheme == "https" else 80)
            if parsed.hostname in ("127.0.0.1", "localhost", hq_srv_fqdn.lower(), "hq-srv"):
                self.base_url = f"{parsed.scheme}://127.0.0.1:{target_port}"

    def login(self, username: str, password: str):
        self.align_scheme_from_root()
        last_diag = None
        for ep in (
            "/api/account_server/v2/idp/token",
            "/idp/token",
            "/api/2/idp/token",
            "/bc/idp/token",
        ):
            st, res = self.req(
                "POST",
                ep,
                data={"grant_type": "password", "username": username, "password": password},
                form=True,
            )
            if st in (200, 201) and isinstance(res, dict) and res.get("access_token"):
                self.token = res["access_token"]
                return True, f"token via {ep}"
            last_diag = (ep, st, res)

        st, res = self.req(
            "POST",
            "/api/account_server/v1/login",
            data={"username": username, "password": password},
            form=False,
        )
        if st in (200, 201, 204) and not is_html_payload(res):
            if isinstance(res, dict) and res.get("access_token"):
                self.token = res["access_token"]
            st_me, res_me = self.req("GET", "/api/account_server/v2/users/me")
            if st_me == 200 and not is_html_payload(res_me):
                return True, "session via /api/account_server/v1/login"
            last_diag = ("/api/account_server/v1/login->me", st_me, res_me)
        else:
            last_diag = ("/api/account_server/v1/login", st, res)

        basic = base64.b64encode(f"{username}:{password}".encode()).decode()
        st, res = self.req(
            "GET",
            "/api/account_server/v2/users/me",
            extra_headers={"Authorization": f"Basic {basic}"},
        )
        if st == 200 and not is_html_payload(res):
            self.token = None
            self.opener.addheaders.append(("Authorization", f"Basic {basic}"))
            return True, "Basic Auth"
        return False, last_diag


def extract_items(payload):
    if isinstance(payload, list):
        return payload
    if isinstance(payload, dict):
        for k in ("items", "data", "vaults", "policies", "resources", "storage_nodes", "tasks", "tenants"):
            if isinstance(payload.get(k), list):
                return payload[k]
    return []


def run_cmd(cmd):
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return p.returncode, p.stdout


cb = None
active_url = None
diag_log = []
for cand_url in ("https://127.0.0.1:9877", "http://127.0.0.1:9877"):
    client = CBClient(cand_url)
    if not client.wait_backend(timeout_sec=35):
        diag_log.append(f"{cand_url}: бэкенд acronis_asm/ams не ответил (503/таймаут)")
        continue
    for u, pw in (("root", srv_pass), (admin_user, admin_pass)):
        ok, info_msg = client.login(u, pw)
        if ok:
            cb = client
            active_url = client.base_url
            print(f"[ OK ] Авторизация в консоли Кибер Бэкап ({active_url}) выполнена под '{u}' ({info_msg}).", flush=True)
            break
        diag_log.append(f"{client.base_url} [{u}]: {info_msg}")
    if cb:
        break

if not cb:
    print("[ERR] Не удалось авторизоваться в консоли Кибер Бэкап (порт 9877):", flush=True)
    for d in diag_log:
        print(f"  - {d}", flush=True)
    sys.exit(1)

st_t, res_t = cb.req("GET", "/api/account_server/v2/tenants")
if st_t == 200:
    tenants = extract_items(res_t)
    root_tid = None
    unit_tid = None
    for t in tenants:
        if t.get("name") == unit_name:
            unit_tid = t.get("id")
        if t.get("parent_id") in (None, "", "00000000-0000-0000-0000-000000000000"):
            root_tid = t.get("id")
    if not unit_tid and root_tid:
        st_c, res_c = cb.req(
            "POST",
            "/api/account_server/v2/tenants",
            data={"name": unit_name, "parent_id": root_tid, "kind": "unit", "enabled": True},
        )
        if st_c in (200, 201):
            unit_tid = res_c.get("id")
            print(f"[ OK ] Подразделение '{unit_name}' создано (id={unit_tid}).", flush=True)

sn_id = None
sn_addr = hq_cli_fqdn
for attempt in range(1, 8):
    for ep in (
        "/api/vault_manager/v1/storage_nodes",
        "/api/vault_manager/v2/storage_nodes",
        "/api/resource_management/v4/resources?type=storage_node",
        "/api/resource_management/v1/resources?type=storage_node",
    ):
        st, res = cb.req("GET", ep)
        if st == 200:
            for item in extract_items(res):
                blob = json.dumps(item, ensure_ascii=False).lower()
                if "hq-cli" in blob:
                    if "resource_management" in ep and "storage_node" not in str(item.get("type", "")).lower():
                        continue
                    sn_id = item.get("id") or item.get("uuid") or item.get("node_id")
                    sn_addr = item.get("address") or item.get("hostname") or item.get("name") or hq_cli_fqdn
                    if sn_id:
                        break
        if sn_id:
            break
    if sn_id:
        break
    if attempt == 2:
        cb.req(
            "POST",
            "/api/vault_manager/v1/storage_nodes",
            data={"address": hq_cli_fqdn, "credentials": {"username": "root", "password": cli_pass}},
        )
    if attempt < 7:
        time.sleep(2)

print(f"[INFO] Узел хранения: {sn_addr} (id={sn_id or 'по имени'})", flush=True)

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

if vault_id:
    print(f"[ OK ] Хранилище '{vault_name}' уже существует (id={vault_id}).", flush=True)
else:
    vault_payloads = [
        (
            "/api/vault_manager/v1/vaults",
            {
                "action": "create",
                "name": vault_name,
                "type": "storage_node",
                "storage_node_id": sn_id,
                "address": sn_addr,
                "path": vault_path,
                "credentials": {"username": "root", "password": cli_pass},
                "deduplication": {"enabled": False},
            },
        ),
        (
            "/api/vault_manager/v1/vaults",
            {
                "action": "create",
                "name": vault_name,
                "location": {
                    "type": "storage_node",
                    "storage_node_id": sn_id,
                    "address": sn_addr,
                    "path": vault_path,
                    "credentials": {"username": "root", "password": cli_pass},
                },
            },
        ),
        (
            "/api/vault_manager/v1/vaults",
            {
                "action": "create",
                "name": vault_name,
                "url": f"bsp://{sn_addr}/{vault_name}",
                "path": vault_path,
                "storage_node_id": sn_id,
                "credentials": {"username": "root", "password": cli_pass},
            },
        ),
    ]
    vault_errs = []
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
        vault_errs.append((ep, st, res))

    if not vault_id and os.path.exists("/usr/sbin/acrocmd"):
        _, help_out = run_cmd(["/usr/sbin/acrocmd", "create", "vault", "--help"])
        loc_flag = "--vault" if "--vault" in help_out else ("--location" if "--location" in help_out else "--loc")
        rc_v, out_v = run_cmd([
            "/usr/sbin/acrocmd", "create", "vault",
            "--service=ams", "--host=127.0.0.1",
            f"--credentials=root,{srv_pass}",
            f"--name={vault_name}",
            f"{loc_flag}=bsp://{sn_addr}/{vault_name}",
            f"--path={vault_path}",
            f"--vault_credentials=root,{cli_pass}",
        ])
        if rc_v != 0:
            rc_v, out_v = run_cmd([
                "/usr/sbin/acrocmd", "create", "vault",
                f"--name={vault_name}",
                f"{loc_flag}=bsp://{sn_addr}/{vault_name}",
                f"--path={vault_path}",
                f"--credentials=root,{cli_pass}",
            ])
        if rc_v == 0:
            vault_id = vault_name
        else:
            vault_errs.append(("acrocmd", rc_v, out_v.strip()))

    if not vault_id:
        print(f"[ERR] Не удалось создать хранилище '{vault_name}': {vault_errs}", flush=True)
        sys.exit(1)
    print(f"[ OK ] Хранилище '{vault_name}' ({vault_path} на {sn_addr}) создано (id={vault_id}).", flush=True)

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
    print("[ERR] Машина с агентом hq-srv не найдена в списке устройств.", flush=True)
    sys.exit(1)
print(f"[INFO] Целевая машина: {hq_srv_fqdn} (resource_id={srv_res_id})", flush=True)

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

if plan_id:
    print(f"[ OK ] План защиты '{plan_name}' уже существует (id={plan_id}).", flush=True)
else:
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
                    "type": "daily",
                    "time": "23:00:00",
                },
            }
        ],
    }
    plan_v4_minimal = {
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
                    "url": f"bsp://{sn_addr}/{vault_name}",
                    "credentials": {"username": "root", "password": cli_pass},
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
    plan_errs = []
    for ep, payload in (
        ("/api/policy_management/v4/policies", plan_v4),
        ("/api/policy_management/v4/policies", plan_v4_minimal),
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
        plan_errs.append((ep, st, res))

    if not plan_id and os.path.exists("/usr/sbin/acrocmd"):
        rc_p, out_p = run_cmd([
            "/usr/sbin/acrocmd", "create", "plan",
            "--service=ams", "--host=127.0.0.1",
            f"--credentials=root,{srv_pass}",
            f"--name={plan_name}",
            f"--include={backup_source}",
            f"--loc=bsp://{sn_addr}/{vault_name}",
            f"--vault_credentials=root,{cli_pass}",
            "--arc=etc_backup_hq_srv",
        ])
        if rc_p == 0:
            plan_id = plan_name
        else:
            plan_errs.append(("acrocmd", rc_p, out_p.strip()))

    if not plan_id:
        print(f"[ERR] Не удалось создать план '{plan_name}': {plan_errs}", flush=True)
        sys.exit(1)
    print(f"[ OK ] План защиты '{plan_name}' создан (id={plan_id}).", flush=True)

print(f"[INFO] Запускаю резервное копирование по плану '{plan_name}'...", flush=True)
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
    rc, out = run_cmd(["/usr/sbin/acrocmd", "list", "plans", "--service=ams", "--host=127.0.0.1", f"--credentials=root,{srv_pass}", "--output=raw"])
    for line in out.splitlines():
        if plan_name in line:
            m = re.search(r"([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})", line)
            if m:
                run_cmd(["/usr/sbin/acrocmd", "run", "plan", "--service=ams", "--host=127.0.0.1", f"--credentials=root,{srv_pass}", f"--id={m.group(1)}"])
                started = True
                break
    if not started:
        rc_b, _ = run_cmd([
            "/usr/sbin/acrocmd", "backup", "file",
            f"--include={backup_source}",
            f"--loc=bsp://{sn_addr}/{vault_name}",
            f"--credentials=root,{cli_pass}",
            "--arc=etc_backup_hq_srv",
        ])
        if rc_b == 0:
            started = True

if not started:
    print("[WARN] Автозапуск плана через API не подтвержден - проверьте веб-консоль.", flush=True)
    sys.exit(0)

for sec in range(1, 31):
    time.sleep(2)
    st, res = cb.req("GET", f"/api/vault_manager/v1/vaults/{vault_id}/archives")
    if st == 200 and extract_items(res):
        print(f"[ OK ] Резервная копия создана и отображается в хранилище '{vault_name}'!", flush=True)
        sys.exit(0)
    if sec % 5 == 0:
        print(f"  ... ожидание завершения копирования {backup_source} ({sec * 2} сек)", flush=True)

print("[INFO] Задача копирования отправлена в очередь (проверьте каталог хранилища).", flush=True)
PYEOF

        local py_cmd="python3 -u - '${srv_pw_b64}' '${cli_pw_b64}' '${DOMAIN}' '${v_path}' '${CB_VAULT_NAME}' '${CB_PLAN_NAME}' '${CB_BACKUP_SRC}' '${CB_UNIT}' '${CB_ADMIN}' '${adm_pw_b64}'"
        local rc=0

        if [ "$DETECTED_ROLE" = "HQ-SRV" ]; then
            fix_cyberbackup_pam_and_perms "$CB_ADMIN" "$USER_HQ_SRV"
            start_cb_installed_units
            wait_cb_api_ready "127.0.0.1" 45 || true
            info "Настраиваю подразделение '${CB_UNIT}', хранилище '${CB_VAULT_NAME}', план '${CB_PLAN_NAME}' и запускаю копирование локально на HQ-SRV..."
            eval "$py_cmd" <<< "$cb_py_script"
            rc=$?
            if [ "$rc" -eq 0 ]; then
                sleep 2
                local remote_ls=""
                remote_ls="$(run_ssh "$cli_root_pass" "$SSH_PORT_HQ_CLI" "root@${HQ_CLI_IP}" "ls -lh '${BACKUP_DIR}' 2>/dev/null" 2>/dev/null || true)"
                if [ -n "$remote_ls" ]; then
                    info "Содержимое ${BACKUP_DIR} на HQ-CLI:"
                    printf '%s\n' "$remote_ls"
                fi
            fi
        else
            HQ_SRV_IP=$(ask_ip "IP-адрес HQ-SRV" "$HQ_SRV_IP")
            SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
            USER_HQ_SRV=$(ask "SSH-пользователь на HQ-SRV" "$USER_HQ_SRV")
            info "Передаю конфигурацию веб-консоли на HQ-SRV (${HQ_SRV_IP}) через sshpass..."
            run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" \
                "sudo ${py_cmd}" <<< "$cb_py_script"
            rc=$?
            if [ "$rc" -eq 0 ] && [ -d "$BACKUP_DIR" ]; then
                sleep 2
                info "Содержимое ${BACKUP_DIR} на HQ-CLI:"
                ls -lh "$BACKUP_DIR" 2>/dev/null || true
            fi
        fi

        set_ctx "$prev_ctx"
        return "$rc"
    }

    # =========================================================================
    # ЗАДАНИЯ 4, 5, 6, 8, 9 (HQ-SRV)
    # =========================================================================
    task4_ca_hq_srv() {
        set_ctx "HQ-SRV:TASK4-CA"
        apt_install openssl ca-certificates || return 1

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
        [ -d /var/www/apache2/html ] && { command cp -f "${CA_DIR}/ca.crt" /var/www/apache2/html/au-team-ca.crt && chmod 644 /var/www/apache2/html/au-team-ca.crt; }
        mkdir -p /etc/pki/ca-trust/source/anchors
        command cp -f "${CA_DIR}/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-ca.crt && chmod 644 /etc/pki/ca-trust/source/anchors/au-team-ca.crt
        update-ca-trust 2>/dev/null || true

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
INTERVAL=${ATOP_INTERVAL}
LOGINTERVAL=${ATOP_INTERVAL}
LOGGENERATIONS=${ATOP_GEN}
LOGPATH=/var/log/atop
EOF
        mkdir -p /etc/sysconfig
        command cp -f /etc/default/atop /etc/sysconfig/atop
        hist "nano /etc/sysconfig/atop"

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

    configure_cupsd_conf_file() {
        local allow_remote="${1:-yes}"
        [ -f /etc/cups/cupsd.conf ] || return 0
        python3 - "$allow_remote" <<'PYEOF'
import re, sys

allow_remote = sys.argv[1] == "yes"
p = "/etc/cups/cupsd.conf"
with open(p, "r", encoding="utf-8", errors="replace") as f:
    txt = f.read()

if allow_remote:
    txt = re.sub(r'^\s*Listen\s+(localhost|127\.0\.0\.1):631\b', 'Port 631', txt, flags=re.M)
    if not re.search(r'^\s*(Port|Listen)\s+', txt, flags=re.M):
        txt = "Port 631\n" + txt

for k, v in (
    ("DefaultEncryption", "Never"),
    ("ServerAlias", "*"),
    ("Browsing", "Yes"),
    ("BrowseLocalProtocols", "dnssd cups"),
    ("DefaultShared", "Yes"),
):
    if re.search(rf'^\s*{k}\b', txt, flags=re.M):
        txt = re.sub(rf'^\s*{k}\b.*', f'{k} {v}', txt, flags=re.M)
    else:
        txt = f"{k} {v}\n" + txt

txt = re.sub(r'^\s*AuthType\s+\S+', '  AuthType None', txt, flags=re.M)
txt = re.sub(r'^(\s*Require\s+user\s+.*)', r'# \1', txt, flags=re.M)

if allow_remote:
    for loc in ("<Location />", "<Location /printers>", "<Location /admin>", "<Location /admin/conf>"):
        marker = f"{loc}\n  Order allow,deny\n  Allow all"
        if loc in txt and marker not in txt:
            txt = txt.replace(loc, marker)

with open(p, "w", encoding="utf-8") as f:
    f.write(txt)
PYEOF
    }

    task6_cups_hq_srv() {
        set_ctx "HQ-SRV:TASK6-CUPS"
        apt_install cups cups-pdf ghostscript || apt_install cups cups-pdf || return 1
        CUPS_PRINTER=$(ask "Имя общего виртуального PDF-принтера" "$CUPS_PRINTER")
        CUPS_PRINTER_DESC=$(ask "Описание принтера" "$CUPS_PRINTER_DESC")
        CUPS_PRINTER_LOC=$(ask "Расположение принтера" "$CUPS_PRINTER_LOC")

        configure_cupsd_conf_file "yes"
        hist "nano /etc/cups/cupsd.conf"

        if [ -f /etc/cups/cups-pdf.conf ]; then
            sed -i -E 's|^[[:space:]]*#?[[:space:]]*Out[[:space:]]+.*|Out /var/spool/cups-pdf/${USER}|g' /etc/cups/cups-pdf.conf
            sed -i -E 's|^[[:space:]]*#?[[:space:]]*AnonDirName[[:space:]]+.*|AnonDirName /var/spool/cups-pdf/ANONYMOUS|g' /etc/cups/cups-pdf.conf
            sed -i -E 's|^[[:space:]]*#?[[:space:]]*UserUMask[[:space:]]+.*|UserUMask 0000|g' /etc/cups/cups-pdf.conf
        fi
        mkdir -p /var/spool/cups-pdf/ANONYMOUS /var/spool/cups-pdf/ANON /var/spool/cups-pdf/root 2>/dev/null || true
        chmod -R 1777 /var/spool/cups-pdf 2>/dev/null || true

        local grp
        for grp in lpadmin sys wheel; do
            getent group "$grp" >/dev/null 2>&1 && {
                usermod -aG "$grp" root 2>/dev/null || true
                id "$USER_HQ_SRV" >/dev/null 2>&1 && usermod -aG "$grp" "$USER_HQ_SRV" 2>/dev/null || true
            }
        done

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
        ppd_model="$(lpinfo -m 2>/dev/null | grep -iE 'cups-pdf|generic.*pdf' | head -n 1 | awk '{print $1}' || true)"
        ppd_file="$(find /usr/share/cups -iname '*cups-pdf*.ppd*' -o -iname '*generic*pdf*.ppd*' 2>/dev/null | head -n 1 || true)"

        lpadmin -x "$CUPS_PRINTER" 2>/dev/null || true
        if [ -n "$ppd_file" ]; then
            lpadmin -p "$CUPS_PRINTER" -E -v "cups-pdf:/" -P "$ppd_file" \
                -D "$CUPS_PRINTER_DESC" -L "$CUPS_PRINTER_LOC" -o printer-is-shared=true
        elif [ -n "$ppd_model" ]; then
            lpadmin -p "$CUPS_PRINTER" -E -v "cups-pdf:/" -m "$ppd_model" \
                -D "$CUPS_PRINTER_DESC" -L "$CUPS_PRINTER_LOC" -o printer-is-shared=true
        else
            lpadmin -p "$CUPS_PRINTER" -E -v "cups-pdf:/" \
                -D "$CUPS_PRINTER_DESC" -L "$CUPS_PRINTER_LOC" -o printer-is-shared=true
        fi

        cancel -a "$CUPS_PRINTER" 2>/dev/null || true
        cupsenable "$CUPS_PRINTER" 2>/dev/null || true
        cupsaccept "$CUPS_PRINTER" 2>/dev/null || true
        lpadmin -d "$CUPS_PRINTER" 2>/dev/null || true
        hist "lpadmin -p $CUPS_PRINTER -E -v cups-pdf:/ -o printer-is-shared=true && lpadmin -d $CUPS_PRINTER"

        if lpstat -p "$CUPS_PRINTER" >/dev/null 2>&1 && ss -tln 2>/dev/null | grep -Eq '[:.]631[[:space:]]'; then
            printf 'HQ-SRV CUPS self-test %s\n' "$(date '+%F %T')" | LC_ALL=C lp -d "$CUPS_PRINTER" -t "HQ-SRV-SelfTest" >/dev/null 2>&1 || true
            sleep 1
            log "Принтер '$CUPS_PRINTER' настроен (ServerAlias *, DefaultEncryption Never, AuthType None) и опубликован на порту 631."
            return 0
        fi
        err "Не удалось настроить/опубликовать принтер '$CUPS_PRINTER' на порту 631"
        return 1
    }

    task8_fail2ban_hq_srv() {
        set_ctx "HQ-SRV:TASK8-FAIL2BAN"
        apt_install fail2ban python3-module-systemd || apt_install fail2ban || return 1

        local detected_ssh_p
        detected_ssh_p="$(detect_local_ssh_port)"
        F2B_SSH_PORT=$(ask_port "Защищаемый порт SSH" "${detected_ssh_p:-$F2B_SSH_PORT}")
        F2B_MAXRETRY=$(ask "Количество неудачных попыток до бана" "$F2B_MAXRETRY")
        F2B_BANTIME=$(ask "Время бана (1m = 1 минута)" "$F2B_BANTIME")

        local sshd_cfg="/etc/openssh/sshd_config"
        [ -f "$sshd_cfg" ] || sshd_cfg="/etc/ssh/sshd_config"
        local need_max_tries=$((F2B_MAXRETRY + 3))
        if [ -f "$sshd_cfg" ]; then
            if grep -Eq '^[[:space:]]*#?[[:space:]]*MaxAuthTries[[:space:]]+' "$sshd_cfg"; then
                local cur_tries
                cur_tries="$(awk 'tolower($1)=="maxauthtries"{print $2; exit}' "$sshd_cfg" 2>/dev/null || echo 6)"
                if [ "${cur_tries:-6}" -le "$F2B_MAXRETRY" ]; then
                    sed -i -E "s/^[[:space:]]*#?[[:space:]]*MaxAuthTries[[:space:]].*/MaxAuthTries ${need_max_tries}/" "$sshd_cfg"
                fi
            fi
            grep -Eq '^[[:space:]]*#?[[:space:]]*LogLevel[[:space:]]+' "$sshd_cfg" \
                && sed -i -E 's/^[[:space:]]*#?[[:space:]]*LogLevel[[:space:]].*/LogLevel INFO/' "$sshd_cfg" \
                || echo "LogLevel INFO" >> "$sshd_cfg"
            systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true
        fi

        ensure_iptables_tcp_accept "$F2B_SSH_PORT"
        command -v iptables >/dev/null 2>&1 && {
            iptables -C INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
                iptables -C INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
                iptables -I INPUT 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
        }

        local b_cfg="" use_file_log=0
        if [ -f /var/log/auth/all ]; then
            systemctl is-active --quiet syslog-ng 2>/dev/null || systemctl start syslog-ng 2>/dev/null || true
            if systemctl is-active --quiet syslog-ng 2>/dev/null; then
                logger -p authpriv.info "f2b_probe_$$" 2>/dev/null || true
                sleep 1
                grep -q "f2b_probe_$$" /var/log/auth/all 2>/dev/null && use_file_log=1
            fi
        fi

        if [ "$use_file_log" -eq 1 ]; then
            b_cfg=$'backend = auto\nlogpath = /var/log/auth/all'
        elif [ -f /var/log/auth.log ] && [ -s /var/log/auth.log ]; then
            b_cfg=$'backend = auto\nlogpath = /var/log/auth.log'
        elif [ -f /var/log/secure ] && [ -s /var/log/secure ]; then
            b_cfg=$'backend = auto\nlogpath = /var/log/secure'
        else
            b_cfg=$'backend = systemd\njournalmatch = _COMM=sshd'
        fi

        cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
ignoreip = 127.0.0.1/8 ::1
bantime = ${F2B_BANTIME}
findtime = 10m
maxretry = ${F2B_MAXRETRY}
banaction = iptables-multiport
banaction_allports = iptables-allports

[sshd]
enabled = true
port = ${F2B_SSH_PORT}
filter = sshd[mode=aggressive]
${b_cfg}
EOF
        hist "nano /etc/fail2ban/jail.local"

        systemctl enable --now fail2ban >/dev/null 2>&1 || true
        systemctl restart fail2ban
        hist "systemctl enable --now fail2ban && fail2ban-client status sshd"
        sleep 2

        if ! fail2ban-client status sshd >/dev/null 2>&1; then
            sed -i 's/^filter = sshd\[mode=aggressive\]/filter = sshd/' /etc/fail2ban/jail.local
            systemctl restart fail2ban
            sleep 2
        fi

        if command -v iptables >/dev/null 2>&1; then
            if ! iptables -S INPUT 2>/dev/null | grep -q 'f2b-sshd'; then
                warn "Цепочка f2b-sshd не найдена в INPUT - перезапускаю fail2ban и проверяю iptables..."
                fail2ban-client reload >/dev/null 2>&1 || systemctl restart fail2ban
                sleep 1
            fi
        fi

        if fail2ban-client status sshd >/dev/null 2>&1; then
            log "fail2ban активен для SSH (порт ${F2B_SSH_PORT}, maxretry=${F2B_MAXRETRY}, бан=${F2B_BANTIME})."
            fail2ban-client status sshd
            return 0
        fi
        err "fail2ban не запустил джейл sshd"
        return 1
    }

    task9_cyberbackup_hq_srv() {
        set_ctx "HQ-SRV:TASK9-CYBERBACKUP"
        clean_disk_for_cyberbackup
        CB_UNIT=$(ask "Имя подразделения Кибер Бэкап" "$CB_UNIT")
        CB_ADMIN=$(ask "Логин администратора подразделения" "$CB_ADMIN")
        CB_PASS=$(ask_secret "Пароль администратора (${CB_ADMIN})" "$CB_PASS")

        if ! id "$CB_ADMIN" >/dev/null 2>&1; then
            useradd -m -s /bin/bash "$CB_ADMIN"
            hist "useradd -m $CB_ADMIN"
        fi
        echo "${CB_ADMIN}:${CB_PASS}" | chpasswd >/dev/null 2>&1
        hist "passwd $CB_ADMIN"

        ensure_cb_firewall_and_hosts

        local srv_ok=0
        if is_cb_srv_active; then
            fix_cyberbackup_pam_and_perms "$CB_ADMIN" "$USER_HQ_SRV"
            start_cb_installed_units
            wait_cb_api_ready "127.0.0.1" 35 || true
            log "Сервер управления Кибер Бэкап запущен (порт 9877), службы, права и PAM синхронизированы."
            srv_ok=1
        else
            local inst; inst="$(acquire_cyberbackup_installer "HQ-SRV" || true)"
            if [ -n "$inst" ] && [ -f "$inst" ]; then
                if run_cyberbackup_auto "HQ-SRV" "$inst"; then
                    srv_ok=1
                    if [ -d "$CB_WORK_DIR" ] || [ -d "$CB_RAID_WORK_DIR" ]; then
                        if [ "$(ask_yn "Удалить временный установщик сейчас (выберите n, если HQ-CLI заберет его по сети)? (y/n)" "n")" = "y" ]; then
                            command rm -rf "$CB_WORK_DIR" "$CB_RAID_WORK_DIR" 2>/dev/null || true
                        fi
                    fi
                fi
            else
                warn "Установка Кибер Бэкапа пропущена."
            fi
        fi

        if [ "$srv_ok" -eq 1 ]; then
            if [ "$(ask_yn "Узел хранения HQ-CLI уже установлен и зарегистрирован (настроить хранилище и план сейчас)? (y/n)" "n")" = "y" ]; then
                configure_cyberbackup_web_console || true
            else
                info "После установки агента и узла хранения на HQ-CLI настройка хранилища и плана выполнится автоматически."
            fi
            return 0
        fi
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

        local cand
        for cand in "http://${HQ_RTR_EXT_IP}:8080" "http://${HQ_SRV_IP}:80" "http://172.16.1.2:8080" "http://172.16.30.2:8080"; do
            if curl -sS -o /dev/null -m 2 "$cand" 2>/dev/null; then
                WEB_BACKEND_URL="$cand"; break
            fi
        done
        for cand in "http://${BR_RTR_EXT_IP}:8080" "http://${BR_SRV_IP}:8080" "http://172.16.2.2:8080" "http://172.16.40.2:8080"; do
            if curl -sS -o /dev/null -m 2 "$cand" 2>/dev/null; then
                DOCKER_BACKEND_URL="$cand"; break
            fi
        done

        WEB_BACKEND_URL=$(ask "Backend URL для web.${DOMAIN}" "$WEB_BACKEND_URL")
        DOCKER_BACKEND_URL=$(ask "Backend URL для docker.${DOMAIN}" "$DOCKER_BACKEND_URL")

        curl -sS -o /dev/null -m 2 "$WEB_BACKEND_URL" 2>/dev/null || warn "Бэкенд ${WEB_BACKEND_URL} сейчас не отвечает (проверьте Apache на HQ-SRV и DNAT :8080 на HQ-RTR, иначе будет 502)!"
        curl -sS -o /dev/null -m 2 "$DOCKER_BACKEND_URL" 2>/dev/null || warn "Бэкенд ${DOCKER_BACKEND_URL} сейчас не отвечает (проверьте Docker на BR-SRV и DNAT :8080 на BR-RTR, иначе будет 502)!"

        apt_install nginx openssl apache2-htpasswd sshpass || apt_install nginx openssl sshpass || return 1

        if command -v htpasswd >/dev/null 2>&1; then
            htpasswd -bc /etc/nginx/.htpasswd "$PROXY_AUTH_USER" "$PROXY_AUTH_PASS" >/dev/null 2>&1
            hist "htpasswd -c /etc/nginx/.htpasswd $PROXY_AUTH_USER"
        else
            printf '%s:%s\n' "$PROXY_AUTH_USER" "$(openssl passwd -6 "$PROXY_AUTH_PASS")" > /etc/nginx/.htpasswd
        fi
        chown root:_nginx /etc/nginx/.htpasswd 2>/dev/null || chown root:nginx /etc/nginx/.htpasswd 2>/dev/null || true
        chmod 640 /etc/nginx/.htpasswd

        mkdir -p /etc/nginx/ssl /etc/nginx/sites-available.d /etc/nginx/sites-enabled.d /etc/nginx/conf.d
        if [ ! -f /etc/nginx/ssl/web.crt ] || [ ! -f /etc/nginx/ssl/docker.crt ]; then
            info "Забираю сертификаты с HQ-SRV через sshpass (с таймаутом, без зависаний)..."
            local hq_target_ip="$HQ_SRV_IP"
            if ! timeout 2 bash -c "exec 3<>/dev/tcp/${hq_target_ip}/${SSH_PORT_HQ_SRV}" 2>/dev/null; then
                if timeout 2 bash -c "exec 3<>/dev/tcp/${HQ_RTR_EXT_IP}/${SSH_PORT_HQ_SRV}" 2>/dev/null; then
                    hq_target_ip="$HQ_RTR_EXT_IP"
                else
                    local probed_p
                    probed_p="$(probe_ssh_port "$HQ_RTR_EXT_IP" "$SSH_PORT_HQ_SRV")"
                    if timeout 2 bash -c "exec 3<>/dev/tcp/${HQ_RTR_EXT_IP}/${probed_p}" 2>/dev/null; then
                        hq_target_ip="$HQ_RTR_EXT_IP"
                        SSH_PORT_HQ_SRV="$probed_p"
                    fi
                fi
            fi
            exec 3<&- 3>&- 2>/dev/null || true
            hq_target_ip=$(ask_ip "IP для SSH до HQ-SRV (напрямую или DNAT на HQ-RTR)" "$hq_target_ip")
            SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
            USER_HQ_SRV=$(ask "SSH-пользователь HQ-SRV" "$USER_HQ_SRV")

            if timeout 2 bash -c "exec 3<>/dev/tcp/${hq_target_ip}/${SSH_PORT_HQ_SRV}" 2>/dev/null; then
                exec 3<&- 3>&- 2>/dev/null || true
                run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${hq_target_ip}" \
                    "sudo cp ${CA_DIR}/web.crt ${CA_DIR}/web.key ${CA_DIR}/docker.crt ${CA_DIR}/docker.key /tmp/ && sudo chmod 644 /tmp/web.crt /tmp/web.key /tmp/docker.crt /tmp/docker.key" 2>/dev/null || true
                local f
                for f in web.crt web.key docker.crt docker.key; do
                    run_scp_from "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${hq_target_ip}:/tmp/${f}" "/etc/nginx/ssl/${f}" 2>/dev/null || true
                done
                run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${hq_target_ip}" \
                    "sudo rm -f /tmp/web.crt /tmp/web.key /tmp/docker.crt /tmp/docker.key" 2>/dev/null || true
            else
                exec 3<&- 3>&- 2>/dev/null || true
                warn "Порт ${hq_target_ip}:${SSH_PORT_HQ_SRV} недоступен (DROP/закрыт). Передайте сертификаты вручную с HQ-SRV на ISP или откройте DNAT."
            fi
        fi

        if [ ! -f /etc/nginx/ssl/web.crt ] || [ ! -f /etc/nginx/ssl/docker.crt ]; then
            err "Сертификаты /etc/nginx/ssl/web.crt и docker.crt не получены! Сначала выполните шаг на HQ-SRV (или отправьте файлы с HQ-SRV на ISP)."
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
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF
        ln -sf /etc/nginx/sites-available.d/proxy.conf /etc/nginx/sites-enabled.d/proxy.conf
        if [ -f /etc/nginx/nginx.conf ] && ! grep -Eq 'sites-enabled\.d|conf\.d' /etc/nginx/nginx.conf; then
            python3 - <<'PYEOF'
p = "/etc/nginx/nginx.conf"
with open(p, "r", encoding="utf-8", errors="replace") as f:
    txt = f.read()
idx = txt.rfind("}")
if idx != -1:
    txt = txt[:idx] + "    include /etc/nginx/sites-enabled.d/*.conf;\n" + txt[idx:]
with open(p, "w", encoding="utf-8") as f:
    f.write(txt)
PYEOF
        elif [ -f /etc/nginx/nginx.conf ] && ! grep -q 'sites-enabled\.d' /etc/nginx/nginx.conf && grep -q 'conf\.d' /etc/nginx/nginx.conf; then
            ln -sf /etc/nginx/sites-available.d/proxy.conf /etc/nginx/conf.d/proxy.conf
        fi
        hist "nano /etc/nginx/sites-available.d/proxy.conf"

        ensure_iptables_tcp_accept 80
        ensure_iptables_tcp_accept 443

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
    # Настройка принтера и тесты с HQ-CLI (CUPS + fail2ban)
    # =========================================================================
    configure_cli_printer() {
        local srv_ip="$1"
        CUPS_PRINTER=$(ask "Название принтера на клиенте HQ-CLI" "$CUPS_PRINTER")
        CUPS_PRINTER_DESC=$(ask "Описание принтера (Description)" "$CUPS_PRINTER_DESC")
        CUPS_PRINTER_LOC=$(ask "Расположение принтера (Location)" "$CUPS_PRINTER_LOC")

        apt_install cups cups-filters ghostscript >/dev/null 2>&1 || apt_install cups >/dev/null 2>&1 || true

        configure_cupsd_conf_file "no"

        local grp
        for grp in lpadmin sys wheel; do
            getent group "$grp" >/dev/null 2>&1 && {
                usermod -aG "$grp" root 2>/dev/null || true
                id "$USER_HQ_CLI" >/dev/null 2>&1 && usermod -aG "$grp" "$USER_HQ_CLI" 2>/dev/null || true
                id "$TEST_IMPORTED_USER" >/dev/null 2>&1 && usermod -aG "$grp" "$TEST_IMPORTED_USER" 2>/dev/null || true
            }
        done

        systemctl enable --now cups >/dev/null 2>&1 || true
        cupsctl --remote-admin --share-printers 2>/dev/null || true
        systemctl restart cups
        sleep 1

        local cli_model="" cli_ppd="" added=0
        cli_model="$(lpinfo -m 2>/dev/null | grep -viE '^everywhere([[:space:]]|$)' | grep -iE 'generic.*postscript|generic.*pdf|drv:///sample\.drv/generic\.ppd|cups-pdf' | head -n 1 | awk '{print $1}' || true)"
        [ -z "$cli_model" ] && cli_ppd="$(find /usr/share/cups -iname '*generic*pdf*.ppd*' -o -iname '*cups-pdf*.ppd*' -o -iname '*postscript*.ppd*' 2>/dev/null | head -n 1 || true)"

        lpadmin -x "$CUPS_PRINTER" 2>/dev/null || true
        if [ -n "$cli_model" ]; then
            lpadmin -p "$CUPS_PRINTER" -E \
                -v "ipp://${srv_ip}:631/printers/${CUPS_PRINTER}" \
                -m "$cli_model" \
                -D "$CUPS_PRINTER_DESC" \
                -L "$CUPS_PRINTER_LOC" \
                -o printer-is-shared=false 2>/dev/null && added=1
        fi
        if [ "$added" -eq 0 ] && [ -n "$cli_ppd" ]; then
            lpadmin -p "$CUPS_PRINTER" -E \
                -v "ipp://${srv_ip}:631/printers/${CUPS_PRINTER}" \
                -P "$cli_ppd" \
                -D "$CUPS_PRINTER_DESC" \
                -L "$CUPS_PRINTER_LOC" \
                -o printer-is-shared=false 2>/dev/null && added=1
        fi
        if [ "$added" -eq 0 ]; then
            lpadmin -p "$CUPS_PRINTER" -E \
                -v "ipp://${srv_ip}:631/printers/${CUPS_PRINTER}" \
                -m raw \
                -D "$CUPS_PRINTER_DESC" \
                -L "$CUPS_PRINTER_LOC" \
                -o printer-is-shared=false 2>/dev/null || \
            lpadmin -p "$CUPS_PRINTER" -E \
                -v "ipp://${srv_ip}:631/printers/${CUPS_PRINTER}" \
                -D "$CUPS_PRINTER_DESC" \
                -L "$CUPS_PRINTER_LOC"
        fi

        cancel -a "$CUPS_PRINTER" 2>/dev/null || true
        cupsenable "$CUPS_PRINTER" 2>/dev/null || true
        cupsaccept "$CUPS_PRINTER" 2>/dev/null || true
        lpadmin -d "$CUPS_PRINTER"
        lpoptions -d "$CUPS_PRINTER" >/dev/null 2>&1 || true
        hist "lpadmin -p $CUPS_PRINTER -E -v ipp://${srv_ip}:631/printers/${CUPS_PRINTER} -m ${cli_model:-raw} && lpadmin -d $CUPS_PRINTER"

        info "Параметры добавленного принтера '${CUPS_PRINTER}' (веб-панель: http://localhost:631/printers/${CUPS_PRINTER}):"
        lpstat -p "$CUPS_PRINTER" -l 2>/dev/null | head -n 6 || true
    }

    test_print_from_cli() {
        local printer_name="$1" srv_ip="$2"
        local test_file="/tmp/hq_cli_print_test_$$.txt"
        printf 'Test print from HQ-CLI to %s (%s) at %s\n' "$printer_name" "$srv_ip" "$(date '+%F %T')" > "$test_file"

        cancel -a "$printer_name" 2>/dev/null || true
        cupsenable "$printer_name" 2>/dev/null || true
        cupsaccept "$printer_name" 2>/dev/null || true

        local job_out=""
        job_out="$(LC_ALL=C lp -d "$printer_name" -t "HQ-CLI-Test" "$test_file" 2>&1 || true)"
        hist "lp -d $printer_name $test_file && lpstat -o"
        command rm -f "$test_file" 2>/dev/null || true

        info "Результат отправки на печать: ${job_out:-нет вывода}"
        local pending_jobs="" w_p=0
        while [ "$w_p" -lt 10 ]; do
            pending_jobs="$(lpstat -o 2>/dev/null || true)"
            [ -z "$pending_jobs" ] && break
            sleep 1
            w_p=$((w_p + 1))
        done

        if [ -n "$pending_jobs" ]; then
            warn "Задание ещё в очереди на HQ-CLI (проверьте ServerAlias * и DefaultEncryption Never на HQ-SRV):"
            printf '%s\n' "$pending_jobs"
            return 1
        fi

        local remote_pdfs=""
        remote_pdfs="$(run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${srv_ip}" \
            "sudo find /var/spool/cups-pdf -type f -name '*.pdf' -mmin -5 2>/dev/null | head -n 5" 2>/dev/null || true)"

        if [ -n "$remote_pdfs" ]; then
            log "Тест печати пройден: задание ушло с HQ-CLI, на HQ-SRV сформирован PDF-файл:"
            printf '%s\n' "$remote_pdfs"
            return 0
        fi

        if echo "$job_out" | grep -qiE 'request id|id запроса|запрос|is '; then
            log "Тест печати с HQ-CLI на принтер '${printer_name}' (${srv_ip}) выполнен, очередь очищена."
            return 0
        fi
        err "Не удалось отправить тестовое задание печати на '${printer_name}' (${srv_ip})."
        return 1
    }

    test_fail2ban_from_cli() {
        local srv_ip="$1" ssh_p="$2" target_u="$3"
        srv_ip=$(ask_ip "IP-адрес HQ-SRV для теста fail2ban" "$srv_ip")
        ssh_p=$(ask_port "SSH-порт HQ-SRV для теста fail2ban" "$ssh_p")
        target_u=$(ask "Логин на HQ-SRV для тестовых неверных попыток" "$target_u")

        local my_cli_ip=""
        my_cli_ip="$(ip -o -4 route get "$srv_ip" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
        [ -z "$my_cli_ip" ] && my_cli_ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"

        info "IP-адрес клиента HQ-CLI, который должен попасть в бан на HQ-SRV: ${my_cli_ip:-не определен}"
        if [ "$(ask_yn "Выполнить с HQ-CLI (${my_cli_ip}) 4 неверные попытки входа по SSH на ${target_u}@${srv_ip}:${ssh_p}? (y/n)" "y")" != "y" ]; then
            return 2
        fi

        ensure_sshpass
        local attempt=1
        while [ "$attempt" -le 4 ]; do
            info "Попытка #${attempt} неверного входа с ${my_cli_ip} на ${target_u}@${srv_ip}:${ssh_p}..."
            if command -v sshpass >/dev/null 2>&1; then
                timeout 5 sshpass -p "WrongPass_Test_${attempt}" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                    -o ConnectTimeout=3 -o NumberOfPasswordPrompts=1 -o PubkeyAuthentication=no \
                    -o PreferredAuthentications=keyboard-interactive,password \
                    -p "$ssh_p" "${target_u}@${srv_ip}" "true" >/dev/null 2>&1 || true
            else
                timeout 5 ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                    -o ConnectTimeout=3 -o NumberOfPasswordPrompts=1 -o PubkeyAuthentication=no \
                    -o PreferredAuthentications=keyboard-interactive,password \
                    -p "$ssh_p" "${target_u}@${srv_ip}" "true" >/dev/null 2>&1 || true
            fi
            attempt=$((attempt + 1))
            sleep 1
        done

        sleep 2
        local port_blocked=0
        if ! timeout 3 bash -c "exec 3<>/dev/tcp/${srv_ip}/${ssh_p}" 2>/dev/null; then
            port_blocked=1
            log "Клиент HQ-CLI (${my_cli_ip}) ЗАБАНЕН на HQ-SRV: порт ${ssh_p} недоступен с этого IP!"
        else
            exec 3<&- 3>&- 2>/dev/null || true
        fi

        if [ "$port_blocked" -eq 1 ]; then
            info "IP ${my_cli_ip} сейчас в бане на порт ${ssh_p}, ожидаю снятие 1-минутного бана для запроса статуса и логов с HQ-SRV..."
            local elapsed=0
            while [ "$elapsed" -lt 66 ]; do
                if timeout 2 bash -c "exec 3<>/dev/tcp/${srv_ip}/${ssh_p}" 2>/dev/null; then
                    exec 3<&- 3>&- 2>/dev/null || true
                    break
                fi
                printf '\r  Ожидание разбана: %2d / 64 сек... ' "$elapsed"
                sleep 2
                elapsed=$((elapsed + 2))
            done
            printf '\r                                          \r'
        fi

        info "Запрашиваю статус fail2ban и журнал банов на HQ-SRV (${srv_ip})..."
        local f2b_status="" f2b_log=""
        f2b_status="$(run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${srv_ip}" \
            "sudo fail2ban-client status sshd 2>/dev/null || fail2ban-client status sshd 2>/dev/null || true" 2>/dev/null || true)"
        f2b_log="$(run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${srv_ip}" \
            "sudo grep -E 'Ban |Unban ' /var/log/fail2ban.log 2>/dev/null | tail -n 6 || true" 2>/dev/null || true)"

        if [ -n "$f2b_status" ]; then
            printf '%s\n' "$f2b_status"
        fi
        if [ -n "$f2b_log" ]; then
            info "Последние записи из /var/log/fail2ban.log на HQ-SRV:"
            printf '%s\n' "$f2b_log"
        fi

        if [ "$port_blocked" -eq 1 ] \
            || echo "$f2b_status" | grep -qE "Banned IP list:.*${my_cli_ip}" \
            || echo "$f2b_log" | grep -q "Ban ${my_cli_ip}"; then
            if [ -n "$my_cli_ip" ] && echo "$f2b_status" | grep -q "$my_cli_ip"; then
                if [ "$(ask_yn "Снять активный тестовый бан с IP ${my_cli_ip} на HQ-SRV? (y/n)" "y")" = "y" ]; then
                    run_ssh "$SSH_PASS" "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${srv_ip}" \
                        "sudo fail2ban-client set sshd unbanip ${my_cli_ip} 2>/dev/null || true" >/dev/null 2>&1 || true
                    log "Тестовый бан для ${my_cli_ip} снят."
                fi
            fi
            log "Проверка fail2ban завершена: IP клиента ${my_cli_ip} зафиксирован в бане на HQ-SRV."
            return 0
        fi

        warn "Бан для ${my_cli_ip} не зафиксирован (проверьте на HQ-SRV: journalctl -u sshd -n 20 и fail2ban-client status sshd)."
        return 1
    }

    # =========================================================================
    # ЗАДАНИЯ 1, 4, 6, 9 + ТЕСТЫ ПЕЧАТИ И FAIL2BAN (HQ-CLI)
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
        su -s /bin/bash - "$resolved_u" -c 'true' >/dev/null 2>&1 || true
        who_out="$(su -s /bin/bash - "$resolved_u" -c 'id -un' 2>/dev/null | grep -vi 'Creating directory' | tail -n 1 | tr -d '\r' | xargs || true)"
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
        local st_ssh="skip" st_ca="no" st_cups="no" st_ad="no" st_f2b_test="skip" st_cb="skip" st_cb_web="skip"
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
            local db c9_file
            mkdir -p /root/.pki/nssdb
            certutil -N --empty-password -d sql:/root/.pki/nssdb 2>/dev/null || true
            while read -r c9_file; do
                [ -f "$c9_file" ] || continue
                db="$(dirname "$c9_file")"
                certutil -d sql:"$db" -D -n "AU-TEAM-CA" 2>/dev/null || true
                certutil -d sql:"$db" -A -t "C,," -n "AU-TEAM-CA" -i "$ca_anchor" 2>/dev/null || true
            done < <(find /home /root -name "cert9.db" 2>/dev/null)
            while read -r db; do
                [ -d "$db" ] || continue
                certutil -d sql:"$db" -D -n "AU-TEAM-CA" 2>/dev/null || true
                certutil -d sql:"$db" -A -t "C,," -n "AU-TEAM-CA" -i "$ca_anchor" 2>/dev/null || true
            done < <(find /home /root -name "nssdb" -type d 2>/dev/null)
            st_ca="yes"
            log "Корневой сертификат добавлен в систему и базы NSS браузеров (Firefox / Chromium)."
        else
            err "Не удалось получить ca.crt с HQ-SRV!"
        fi

        # 2. Виртуальный принтер по умолчанию + модель/разблокировка + тест печати (Задание 6)
        set_ctx "HQ-CLI:TASK6-CUPS"
        configure_cli_printer "$HQ_SRV_IP"
        if lpstat -d 2>/dev/null | grep -q "$CUPS_PRINTER"; then
            if [ "$(ask_yn "Отправить тестовую печать с HQ-CLI на принтер '${CUPS_PRINTER}' (${HQ_SRV_IP})? (y/n)" "y")" = "y" ]; then
                test_print_from_cli "$CUPS_PRINTER" "$HQ_SRV_IP" && st_cups="yes(printed)" || st_cups="yes(no_print)"
            else
                st_cups="yes"
            fi
        fi

        # 3. Проверка входа импортированного доменного пользователя (Задание 1)
        set_ctx "HQ-CLI:TASK1-AD-CHECK"
        local check_u; check_u=$(ask "Логин импортированного пользователя для проверки входа" "${TEST_IMPORTED_USER:-malexander}")
        if check_ad_user_on_cli "$check_u"; then
            st_ad="yes"
            TEST_IMPORTED_USER="$check_u"
        fi

        # 4. Автоустановка Агента + Узла хранения + автонастройка веб-панели на HQ-SRV (Задание 9)
        # Выполняется ДО теста fail2ban, чтобы бан не мешал регистрации узла!
        set_ctx "HQ-CLI:TASK9-CYBERBACKUP"
        if [ "$(ask_yn "Подготовить /backup и установить Агент + Узел хранения Кибер Бэкап на HQ-CLI? (y/n)" "y")" = "y" ]; then
            clean_disk_for_cyberbackup
            BACKUP_DIR=$(ask "Каталог хранилища бэкапов" "$BACKUP_DIR")
            mkdir -p "$BACKUP_DIR" && chmod 777 "$BACKUP_DIR"
            hist "mkdir -p $BACKUP_DIR && chmod 777 $BACKUP_DIR"
            ensure_cb_firewall_and_hosts

            if is_cb_cli_active; then
                st_cb="yes"
                log "Агент и узел хранения Кибер Бэкап уже активны."
            else
                local inst; inst="$(acquire_cyberbackup_installer "HQ-CLI" || true)"
                if [ -n "$inst" ] && [ -f "$inst" ]; then
                    run_cyberbackup_auto "HQ-CLI" "$inst" && st_cb="yes" || st_cb="no"
                    command rm -rf "$CB_WORK_DIR" "$CB_RAID_WORK_DIR" 2>/dev/null || true
                else
                    st_cb="no"
                fi
            fi

            if [ "$st_cb" = "yes" ]; then
                if [ "$(ask_yn "Автоматически настроить веб-консоль Кибер Бэкап на HQ-SRV (подразделение '${CB_UNIT}', хранилище '${CB_VAULT_NAME}', план '${CB_PLAN_NAME}' и первый бэкап /etc/)? (y/n)" "y")" = "y" ]; then
                    configure_cyberbackup_web_console && st_cb_web="yes" || st_cb_web="no"
                fi
            fi
        fi

        # 5. Тест fail2ban на HQ-SRV с HQ-CLI (Задание 8) - в конце, чтобы не мешать регистрации
        set_ctx "HQ-CLI:TASK8-F2B-TEST"
        SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
        USER_HQ_SRV=$(ask "SSH-пользователь на HQ-SRV" "$USER_HQ_SRV")
        if test_fail2ban_from_cli "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV"; then
            st_f2b_test="yes"
        else
            case $? in 2) st_f2b_test="skip" ;; *) st_f2b_test="no" ;; esac
        fi

        flush_clean_history
        print_summary "HQ-CLI" "SSH=${st_ssh}" "CA_Trust=${st_ca}" "CUPS=${st_cups}" "AD_Login=${st_ad}" "CB_Node=${st_cb}" "CB_Web_Backup=${st_cb_web}" "F2B_Test=${st_f2b_test}"
        echo "Для демонстрации Задания 9 откройте в браузере: http://hq-srv.${DOMAIN}:9877 (или http://${HQ_SRV_IP}:9877)"
        echo "  Вход: root / <пароль root HQ-SRV> -> Хранилища резервных копий -> '${CB_VAULT_NAME}' -> архив 'hq-srv.${DOMAIN} - ${CB_PLAN_NAME}'"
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
                c1="$(curl --noproxy '*' -sk -m 3 -o /dev/null -w '%{http_code}' --resolve "web.${DOMAIN}:443:127.0.0.1" "https://web.${DOMAIN}" || echo 000)"
                c2="$(curl --noproxy '*' -sk -m 3 -o /dev/null -w '%{http_code}' -u "${PROXY_AUTH_USER}:${PROXY_AUTH_PASS}" --resolve "web.${DOMAIN}:443:127.0.0.1" "https://web.${DOMAIN}" || echo 000)"
                [ "$c1" = "401" ] && [ "$c2" = "200" ] && _ok "Задание 3-4: HTTPS + Basic Auth для web.${DOMAIN} (401 -> 200)" || _fail "Задание 3-4: Коды web.${DOMAIN}: $c1 / $c2 (при 502 проверьте ${WEB_BACKEND_URL})"
                c3="$(curl --noproxy '*' -sk -m 3 -o /dev/null -w '%{http_code}' --resolve "docker.${DOMAIN}:443:127.0.0.1" "https://docker.${DOMAIN}" || echo 000)"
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
                if is_cb_srv_active; then
                    local api_info api_c api_loc api_follow
                    api_info="$(curl --noproxy '*' -s -m 3 -o /dev/null -w '%{http_code}|%{redirect_url}' "http://127.0.0.1:9877/api/account_server/v2/users/me" 2>/dev/null || echo '000|')"
                    api_c="${api_info%%|*}"; api_loc="${api_info#*|}"
                    if [ "$api_c" = "000" ]; then
                        api_info="$(curl --noproxy '*' -sk -m 3 -o /dev/null -w '%{http_code}|%{redirect_url}' "https://127.0.0.1:9877/api/account_server/v2/users/me" 2>/dev/null || echo '000|')"
                        api_c="${api_info%%|*}"; api_loc="${api_info#*|}"
                    fi
                    if [[ "$api_c" =~ ^(200|401|403|405)$ ]]; then
                        _ok "Задание 9: Сервер Кибер Бэкап и API активны (порт 9877, код=${api_c})"
                    elif [[ "$api_c" =~ ^(301|302|303|307|308)$ ]]; then
                        api_follow="$(curl --noproxy '*' -sLk --max-redirs 5 -m 4 -o /dev/null -w '%{http_code}' "http://127.0.0.1:9877/api/account_server/v2/users/me" 2>/dev/null || echo 000)"
                        if [ "$api_follow" = "000" ]; then
                            api_follow="$(curl --noproxy '*' -sLk --max-redirs 5 -m 4 -o /dev/null -w '%{http_code}' "https://127.0.0.1:9877/api/account_server/v2/users/me" 2>/dev/null || echo 000)"
                        fi
                        if [[ "$api_follow" =~ ^(200|301|302|303|307|308|401|403|405)$ ]] && [[ "${api_loc,,}" != *"/error"* ]] && [[ "${api_loc,,}" != *"503"* ]]; then
                            _ok "Задание 9: Сервер Кибер Бэкап и API активны (порт 9877, код=${api_c}->${api_follow})"
                        else
                            _fail "Задание 9: Порт 9877 открыт, но редирект ${api_c} (${api_loc:-?}) ведет на код ${api_follow}"
                        fi
                    else
                        _fail "Задание 9: Порт 9877 открыт, но бэкенд acronis_asm/ams отвечает кодом ${api_c}"
                    fi
                else
                    _fail "Задание 9: Сервер Кибер Бэкап не отвечает на порту 9877"
                fi
                ;;
            HQ-CLI)
                check_ad_user_on_cli "${TEST_IMPORTED_USER:-malexander}" && _ok "Задание 1: Вход импортированного пользователя работает" || _fail "Задание 1: Ошибка входа доменного пользователя"
                curl -Is -m 3 "https://web.${DOMAIN}" >/dev/null 2>&1 && curl -Is -m 3 "https://docker.${DOMAIN}" >/dev/null 2>&1 && _ok "Задание 4: HTTPS доверие работает без предупреждений" || _fail "Задание 4: Ошибка проверки сертификата HTTPS"
                lpstat -d 2>/dev/null | grep -q "$CUPS_PRINTER" && _ok "Задание 6: Принтер по умолчанию $CUPS_PRINTER (веб-панель: http://localhost:631)" || _fail "Задание 6: Принтер по умолчанию не задан"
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
            *)
                _fail "Роль узла не определена по hostname ($(hostname -s 2>/dev/null || hostname)). Выберите нужный пункт в главном меню."
                ;;
        esac
        [ "$issues" -eq 0 ] && log "Все проверки Модуля 3 на этом узле пройдены (0 ошибок)." || err "Обнаружено проблем: $issues"
    }

    # =========================================================================
    # Точка входа
    # =========================================================================
    detect_environment; set_ctx "MENU"; clear
    echo "=================================================================="
    echo "   МОДУЛЬ 3 (ALT Linux) - Автоматическая версия v15 (без TUI)"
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
            "HQ-CLI (SSH + Доверие УЦ + CUPS + AD вход + Узел + Тест F2B)" \
            "Настроить/перенастроить принтер на HQ-CLI (CUPS + драйвер)" \
            "Автонастройка хранилища и плана Кибер Бэкап (Задание 9)" \
            "Тест печати и fail2ban с HQ-CLI" \
            "Проверка Модуля 3 на текущей машине" \
            "Выход"
        do [ -n "$choice" ] && break; done

        case "$choice" in
            "SSH-подготовка"*) ensure_local_ssh_access "${DETECTED_ROLE:-NODE}"; flush_clean_history ;;
            "HQ-SRV"*)         setup_hq_srv_mod3 ;;
            "ISP"*)            setup_isp_mod3 ;;
            "BR-SRV"*)         setup_br_srv_mod3 ;;
            "HQ-CLI"*)         setup_hq_cli_mod3 ;;
            "Настроить/перенастроить принтер"*) configure_cli_printer "$HQ_SRV_IP"; test_print_from_cli "$CUPS_PRINTER" "$HQ_SRV_IP"; flush_clean_history ;;
            "Автонастройка хранилища"*) configure_cyberbackup_web_console; flush_clean_history ;;
            "Тест печати"*)    test_print_from_cli "$CUPS_PRINTER" "$HQ_SRV_IP"; test_fail2ban_from_cli "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV"; flush_clean_history ;;
            "Проверка"*)       check_mod3_all ;;
            "Выход")           flush_clean_history; log "История команд обновлена и очищена. Выход."; break ;;
        esac
    done
}

mod3_main "$@"
