#!/bin/bash
# Модуль 3 — Эксплуатация объектов сетевой инфраструктуры (ALT Linux)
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
    local ENV_FILE="/root/.mod3_profile.env"
    local M2_ENV_FILE="/root/.mod2_profile.env"

    # Параметры по умолчанию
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
    local TEST_IMPORTED_USER=""

    local SSH_PORT_HQ_SRV="2027" SSH_PORT_BR_SRV="2027" SSH_PORT_CLI="22" SSH_PORT_ISP="22"
    local USER_HQ_SRV="sshuser" USER_BR_SRV="sshuser" USER_HQ_CLI="hq-cli" USER_ISP="net_admin"

    local ISO_DEV="/dev/sr0" ISO_MOUNT="/mnt/iso"
    local APT_UPDATED=0 DETECTED_ROLE="" LOG_CTX="INIT"
    local -a HIST_LOG=()
    local -A LAST_STATUS=()

    local -a PROFILE_VARS=(
        DOMAIN AD_REALM AD_DOMAIN ISP_HQ_IP ISP_BR_IP
        HQ_RTR_EXT_IP BR_RTR_EXT_IP HQ_SRV_IP BR_SRV_IP HQ_CLI_IP
        WEB_BACKEND_URL DOCKER_BACKEND_URL PROXY_AUTH_USER PROXY_AUTH_PASS
        CA_DIR CERT_DAYS ATOP_INTERVAL ATOP_GEN CUPS_PRINTER
        F2B_SSH_PORT F2B_MAXRETRY F2B_BANTIME ANSIBLE_DIR PC_INFO_DIR
        BACKUP_DIR CB_UNIT CB_ADMIN CB_PASS TEST_IMPORTED_USER
        SSH_PORT_HQ_SRV SSH_PORT_BR_SRV SSH_PORT_CLI SSH_PORT_ISP
        USER_HQ_SRV USER_BR_SRV USER_HQ_CLI USER_ISP
    )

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
        local tmp1 tmp2; tmp1="$(mktemp)"; tmp2="$(mktemp)"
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
    ask_secret() { local v=""; read -r -s -p "$1 [Enter = оставить текущее]: " v; echo "" >&2; echo "${v:-$2}"; }
    ask_yn() {
        local v=""
        while true; do
            read -r -p "$1 [$2]: " v; v="${v:-$2}"
            case "${v,,}" in
                y|yes|д|да) echo "y"; return 0 ;;
                n|no|н|нет) echo "n"; return 0 ;;
                *) echo "Введите 'д' или 'н'." >&2 ;;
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

    save_profile() {
        local v
        : > "$ENV_FILE"
        for v in "${PROFILE_VARS[@]}"; do
            printf '%s=%q\n' "$v" "${!v}" >> "$ENV_FILE"
        done
        chmod 600 "$ENV_FILE"
    }

    apt_install() {
        if [ "$APT_UPDATED" -eq 0 ]; then
            info "Обновление списков пакетов (apt-get update)..."
            apt-get update -y || warn "apt-get update вернул предупреждение"
            hist "apt-get update"; APT_UPDATED=1
        fi
        hist "apt-get install -y $*"
        apt-get install -y "$@"
    }

    detect_local_ssh_port() {
        local cfg="/etc/openssh/sshd_config" p=""
        [ -f "$cfg" ] || cfg="/etc/ssh/sshd_config"
        [ -f "$cfg" ] && p="$(awk 'tolower($1)=="port"{print $2; exit}' "$cfg" 2>/dev/null || true)"
        [ -z "$p" ] && p="$(ss -tlpn 2>/dev/null | awk '/sshd/{split($4,a,":"); print a[length(a)]; exit}' || true)"
        echo "${p:-22}"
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
        # shellcheck disable=SC1090
        [ -f "$M2_ENV_FILE" ] && source "$M2_ENV_FILE" 2>/dev/null || true
        # shellcheck disable=SC1090
        [ -f "$ENV_FILE" ] && source "$ENV_FILE" 2>/dev/null || true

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

        if [ "$DETECTED_ROLE" = "HQ-SRV" ]; then
            F2B_SSH_PORT="$(detect_local_ssh_port)"
            SSH_PORT_HQ_SRV="$F2B_SSH_PORT"
        fi
        ISO_DEV="$(detect_iso_device)"
    }

    # =========================================================================
    # ЗАДАНИЕ 1 (BR-SRV): Импорт пользователей (import.sh + Fallback)
    # =========================================================================
    import_users_fallback_py() {
        local csv_file="$1"
        python3 - "$csv_file" "$DOMAIN" <<'PYEOF'
import csv, os, re, subprocess, sys

csv_path = sys.argv[1]
domain = sys.argv[2]

with open(csv_path, 'r', encoding='utf-8-sig', errors='replace') as f:
    raw_lines = [line for line in f if line.strip()]

if not raw_lines:
    print("ERR: CSV пуст")
    sys.exit(1)

sample = "\n".join(raw_lines[:5])
delim = ';' if sample.count(';') >= sample.count(',') else ','
reader = csv.reader(raw_lines, delimiter=delim)
rows = list(reader)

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

created = 0
first_user = ""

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

    if not pw:
        pw = 'P@ssw0rd1'

    if not lg:
        cf = clean_token(fn)
        cl = clean_token(ln)
        if cf and cl:
            lg = cf[0] + cl
        elif cf:
            lg = cf
        elif cl:
            lg = cl
        else:
            continue

    base_lg = lg
    suffix = 2
    while lg.lower() in existing and created > 0 and base_lg.lower() not in existing:
        lg = f"{base_lg}{suffix}"
        suffix += 1

    if not ml:
        ml = f"{lg}@{domain}"

    if lg.lower() not in existing:
        cmd = ['samba-tool', 'user', 'create', lg, pw, '--use-username-as-cn']
        if fn:
            cmd.extend(['--given-name', fn])
        if ln:
            cmd.extend(['--surname', ln])
        if dp:
            cmd.extend(['--department', dp])
        if tl:
            cmd.extend(['--job-title', tl])
        if ml:
            cmd.extend(['--mail-address', ml])
        proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if proc.returncode == 0:
            subprocess.run(['samba-tool', 'user', 'enable', lg], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(['samba-tool', 'user', 'setexpiry', lg, '--noexpiry'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            existing.add(lg.lower())
            created += 1
            if not first_user:
                first_user = lg
        else:
            print(f"WARN {lg}: {proc.stderr.strip()}", file=sys.stderr)
    else:
        if not first_user:
            first_user = lg

print(f"IMPORTED={created}")
print(f"SAMPLE_USER={first_user}")
PYEOF
    }

    task1_import_users_br_srv() {
        set_ctx "BR-SRV:TASK1-IMPORT"
        if [ ! -f /var/lib/samba/private/sam.ldb ]; then
            err "Контроллер домена Samba DC не развёрнут на BR-SRV!"
            return 1
        fi

        while true; do
            if ! mountpoint -q "$ISO_MOUNT"; then
                lsblk -o NAME,SIZE,TYPE,LABEL,MOUNTPOINTS 2>/dev/null || lsblk
                ISO_DEV=$(ask "Устройство (/dev/sr*) или путь к Additional.iso" "$ISO_DEV")
                if ! mount_iso_source "$ISO_DEV"; then
                    err "Не удалось смонтировать '$ISO_DEV'"
                    [ "$(ask_yn "Повторить выбор образа? (д/н)" "д")" = "y" ] && continue
                    return 1
                fi
            fi

            local found_csv="" found_sh=""
            found_csv="$(find "$ISO_MOUNT" -maxdepth 4 -type f -iname 'users.csv' 2>/dev/null | head -n 1 || true)"
            found_sh="$(find "$ISO_MOUNT" -maxdepth 4 -type f -iname 'import.sh' 2>/dev/null | head -n 1 || true)"

            if [ -z "$found_csv" ]; then
                err "Файл users.csv не найден в $ISO_MOUNT!"
                umount "$ISO_MOUNT" 2>/dev/null || true
                [ "$(ask_yn "Указать другой образ Additional.iso? (д/н)" "д")" = "y" ] && continue
                return 1
            fi

            mkdir -p /root/iso_import
            command cp -f "$found_csv" /root/iso_import/users.csv
            sed -i 's/\r$//' /root/iso_import/users.csv
            hist "cp -r $ISO_MOUNT /root/iso_import && cd /root/iso_import"

            local before_cnt after_cnt diff_cnt
            before_cnt="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
            local script_ok=0

            if [ -n "$found_sh" ]; then
                info "Найден штатный скрипт $found_sh — запускаю..."
                command cp -f "$found_sh" /root/iso_import/import.sh
                sed -i 's/\r$//' /root/iso_import/import.sh
                chmod +x /root/iso_import/import.sh
                hist "sed -i 's/\r$//' import.sh && chmod +x import.sh && ./import.sh"
                (
                    cd /root/iso_import || exit 1
                    printf 'users.csv\n' | ./import.sh 2>&1 || ./import.sh users.csv 2>&1 || true
                )
                after_cnt="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
                diff_cnt=$((after_cnt - before_cnt))
                if [ "$diff_cnt" -gt 0 ]; then
                    log "Штатный import.sh успешно импортировал пользователей: +${diff_cnt} (всего в домене: ${after_cnt})"
                    script_ok=1
                else
                    warn "Штатный import.sh не добавил новых пользователей (возможно, уже импортированы или формат скрипта несовместим). Запускаю fallback-импортер..."
                fi
            else
                warn "Скрипт import.sh отсутствует в образе Additional.iso — активирую встроенный fallback-импортер для users.csv..."
            fi

            if [ "$script_ok" -eq 0 ]; then
                local py_res imp_c samp_u
                py_res="$(import_users_fallback_py /root/iso_import/users.csv)"
                printf '%s\n' "$py_res"
                imp_c="$(awk -F'=' '/^IMPORTED=/{print $2}' <<< "$py_res")"
                samp_u="$(awk -F'=' '/^SAMPLE_USER=/{print $2}' <<< "$py_res")"
                [ -n "$samp_u" ] && TEST_IMPORTED_USER="$samp_u"
                hist "samba-tool user list | wc -l"
            fi

            after_cnt="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
            if [ -z "$TEST_IMPORTED_USER" ]; then
                TEST_IMPORTED_USER="$(samba-tool user list 2>/dev/null | grep -Ev '^(Administrator|Guest|krbtgt|hquser[0-9]+)$' | head -n 1 || true)"
            fi
            info "Всего учётных записей в домене ${DOMAIN}: ${after_cnt} (тестовый пользователь: ${TEST_IMPORTED_USER:-нет})"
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
        SSH_PORT_CLI="$(probe_ssh_port "$HQ_CLI_IP" "$SSH_PORT_CLI")"
        SSH_PORT_CLI=$(ask_port "SSH-порт HQ-CLI" "$SSH_PORT_CLI")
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
hq-cli ansible_host=${HQ_CLI_IP} ansible_user=${USER_HQ_CLI} ansible_port=${SSH_PORT_CLI}

[all:vars]
ansible_python_interpreter=/usr/bin/python3
ansible_ssh_private_key_file=${key_file}
EOF
            hist "nano ${ANSIBLE_DIR}/hosts"
        fi

        if ! (cd "$ANSIBLE_DIR" && ansible -o hq-srv:hq-cli -m ping >/dev/null 2>&1); then
            warn "Нет беспарольного доступа к hq-srv / hq-cli — копирую SSH-ключ..."
            local spass; spass=$(ask_secret "Пароль SSH для ${USER_HQ_SRV} / ${USER_HQ_CLI}" "P@ssw0rd")
            sshpass -p "$spass" ssh-copy-id -o StrictHostKeyChecking=no -i "${key_file}.pub" -p "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" 2>/dev/null || true
            sshpass -p "$spass" ssh-copy-id -o StrictHostKeyChecking=no -i "${key_file}.pub" -p "$SSH_PORT_CLI" "${USER_HQ_CLI}@${HQ_CLI_IP}" 2>/dev/null || true
        fi

        # Ищем плейбук в Additional.iso
        mountpoint -q "$ISO_MOUNT" || mount_iso_source "$ISO_DEV" 2>/dev/null || true
        local iso_pb=""
        [ -d "$ISO_MOUNT" ] && iso_pb="$(find "$ISO_MOUNT" -maxdepth 4 -type f \( -iname 'get_hostname_address.yml' -o -iname '*.yml' \) 2>/dev/null | grep -i 'playbook' | head -n 1 || true)"
        [ -z "$iso_pb" ] && [ -d "$ISO_MOUNT" ] && iso_pb="$(find "$ISO_MOUNT" -maxdepth 4 -type f -iname 'get_hostname_address.yml' 2>/dev/null | head -n 1 || true)"

        local pb_dest="${ANSIBLE_DIR}/get_hostname_address.yml"
        if [ -n "$iso_pb" ]; then
            command cp -f "$iso_pb" "$pb_dest"
            sed -i 's/\r$//' "$pb_dest"
            hist "cp $iso_pb $pb_dest"
        fi

        # Если файл из ISO содержит только фрагмент задачи без hosts/tasks или отсутствует — формируем полный плейбук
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
            # Направляем выходной путь плейбука из ISO в /etc/ansible/PC-INFO/{{ ansible_hostname }}.yml
            sed -i -E "s|dest:[[:space:]]*.*|dest: ${PC_INFO_DIR}/{{ ansible_hostname }}.yml|g" "$pb_dest"
        fi

        (cd "$ANSIBLE_DIR" && ansible-playbook "$pb_dest")
        hist "cd $ANSIBLE_DIR && ansible-playbook get_hostname_address.yml"

        if [ -s "${PC_INFO_DIR}/hq-srv.yml" ] && [ -s "${PC_INFO_DIR}/hq-cli.yml" ]; then
            log "Отчёты Ansible успешно созданы в ${PC_INFO_DIR}:"
            head -n 10 "${PC_INFO_DIR}/"*.yml
            return 0
        fi
        err "Не найдены отчёты в ${PC_INFO_DIR}"
        return 1
    }

    # =========================================================================
    # ЗАДАНИЕ 4, 5, 6, 8, 9 (HQ-SRV): УЦ, atop, CUPS, fail2ban, Кибер Бэкап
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

        # Публикуем ca.crt локально и через Apache (если установлен) для удобного забора на HQ-CLI
        command cp -f "${CA_DIR}/ca.crt" /tmp/au-team-ca.crt && chmod 644 /tmp/au-team-ca.crt
        if [ -d /var/www/html ]; then
            command cp -f "${CA_DIR}/ca.crt" /var/www/html/au-team-ca.crt && chmod 644 /var/www/html/au-team-ca.crt
        fi

        openssl x509 -in "${CA_DIR}/web.crt" -noout -subject -dates -ext subjectAltName
        openssl x509 -in "${CA_DIR}/docker.crt" -noout -subject -dates -ext subjectAltName

        if [ "$(ask_yn "Отправить выпущенные сертификаты на ISP (${ISP_HQ_IP}) по SCP сейчас? (д/н)" "д")" = "y" ]; then
            ISP_HQ_IP=$(ask_ip "IP-адрес ISP" "$ISP_HQ_IP")
            local isp_u; isp_u=$(ask "Пользователь SSH на ISP (root или net_admin)" "root")
            SSH_PORT_ISP=$(ask_port "Порт SSH на ISP" "$SSH_PORT_ISP")
            if [ "$isp_u" = "root" ]; then
                ssh -o StrictHostKeyChecking=no -p "$SSH_PORT_ISP" "root@${ISP_HQ_IP}" "mkdir -p /etc/nginx/ssl" && \
                scp -o StrictHostKeyChecking=no -P "$SSH_PORT_ISP" \
                    "${CA_DIR}/web.crt" "${CA_DIR}/web.key" "${CA_DIR}/docker.crt" "${CA_DIR}/docker.key" \
                    "root@${ISP_HQ_IP}:/etc/nginx/ssl/" && \
                log "Сертификаты доставлены на ISP:/etc/nginx/ssl/" || warn "Не удалось передать по SCP (можно забрать с ISP при настройке ISP)"
            else
                scp -o StrictHostKeyChecking=no -P "$SSH_PORT_ISP" \
                    "${CA_DIR}/web.crt" "${CA_DIR}/web.key" "${CA_DIR}/docker.crt" "${CA_DIR}/docker.key" \
                    "${isp_u}@${ISP_HQ_IP}:/tmp/" && \
                ssh -t -o StrictHostKeyChecking=no -p "$SSH_PORT_ISP" "${isp_u}@${ISP_HQ_IP}" \
                    "sudo mkdir -p /etc/nginx/ssl && sudo mv /tmp/web.* /tmp/docker.* /etc/nginx/ssl/ && sudo chmod 600 /etc/nginx/ssl/*.key" && \
                log "Сертификаты доставлены на ISP:/etc/nginx/ssl/" || warn "Не удалось передать по SCP"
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
        err "atop не запустился или не применил интервал ${ATOP_INTERVAL}"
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

        if lpstat -p "$CUPS_PRINTER" >/dev/null 2>&1; then
            log "Виртуальный принтер '$CUPS_PRINTER' опубликован и готов."
            return 0
        fi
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

    install_kernel_build_deps() {
        local flv
        flv="$(uname -r | sed -E 's/^[0-9.]+-(.*)-alt[0-9]+$/\1/')"
        apt_install gcc make perl rpm-build "kernel-headers-modules-${flv}" 2>/dev/null || apt_install gcc make perl rpm-build || true
    }

    find_cyberbackup_installer() {
        local f=""
        f="$(find "$ISO_MOUNT" /root /tmp /home /opt -maxdepth 3 -type f \( -iname 'CyberBackup*.x86_64' -o -iname 'CyberBackup*.bin' \) 2>/dev/null | head -n 1 || true)"
        if [ -z "$f" ] && [ -b "$ISO_DEV" ]; then
            mount_iso_source "$ISO_DEV" 2>/dev/null || true
            f="$(find "$ISO_MOUNT" -maxdepth 3 -type f \( -iname 'CyberBackup*.x86_64' -o -iname 'CyberBackup*.bin' \) 2>/dev/null | head -n 1 || true)"
        fi
        echo "$f"
    }

    task9_cyberbackup_hq_srv() {
        set_ctx "HQ-SRV:TASK9-CYBERBACKUP"
        CB_UNIT=$(ask "Имя подразделения Кибер Бэкап" "$CB_UNIT")
        CB_ADMIN=$(ask "Логин администратора подразделения" "$CB_ADMIN")
        CB_PASS=$(ask_secret "Пароль администратора (${CB_ADMIN})" "$CB_PASS")

        if ! id "$CB_ADMIN" >/dev/null 2>&1; then
            useradd -m -s /bin/bash "$CB_ADMIN"
            hist "useradd -m $CB_ADMIN"
        fi
        echo "${CB_ADMIN}:${CB_PASS}" | chpasswd
        hist "passwd $CB_ADMIN"

        iptables -C INPUT -p tcp -m multiport --dports 9877,7780,9850 -j ACCEPT 2>/dev/null || \
            iptables -I INPUT -p tcp -m multiport --dports 9877,7780,9850 -j ACCEPT 2>/dev/null || true

        if systemctl is-active --quiet acronis_mms 2>/dev/null; then
            log "Сервер управления Кибер Бэкап (acronis_mms) уже запущен."
            return 0
        fi

        install_kernel_build_deps
        local inst; inst="$(find_cyberbackup_installer)"
        if [ -z "$inst" ]; then
            lsblk -o NAME,SIZE,TYPE,LABEL,MOUNTPOINTS 2>/dev/null || lsblk
            inst=$(ask "Путь к установщику CyberBackup_*.x86_64 (или ISO-устройству)" "")
            if [ -b "$inst" ] || [[ "$inst" == *.iso ]]; then
                mount_iso_source "$inst" 2>/dev/null || true
                inst="$(find_cyberbackup_installer)"
            fi
        fi

        if [ -n "$inst" ] && [ -f "$inst" ]; then
            local local_inst="/tmp/$(basename "$inst")"
            [ "$inst" != "$local_inst" ] && command cp -f "$inst" "$local_inst"
            chmod +x "$local_inst"
            info "Запускаю установщик Кибер Бэкап. Выберите: [X] Management Server и [X] Agent for Linux."
            "$local_inst"
            hist "./$(basename "$local_inst")"
            command rm -f "$local_inst" 2>/dev/null || true
        else
            warn "Файл установщика не найден. Установите Кибер Бэкап вручную."
            return 1
        fi

        systemctl is-active --quiet acronis_mms 2>/dev/null && { log "acronis_mms активен (порт 9877)."; return 0; }
        err "Служба acronis_mms не запущена"
        return 1
    }

    # =========================================================================
    # ЗАДАНИЕ 2, 3, 4 (ISP): Nginx Reverse Proxy + Basic Auth + HTTPS
    # =========================================================================
    setup_isp_mod3() {
        set_ctx "ISP:MOD3"
        DOMAIN=$(ask "Домен сайтов" "$DOMAIN")
        PROXY_AUTH_USER=$(ask "Логин Basic Auth для web.${DOMAIN}" "$PROXY_AUTH_USER")
        PROXY_AUTH_PASS=$(ask_secret "Пароль Basic Auth (${PROXY_AUTH_USER})" "$PROXY_AUTH_PASS")

        # Автодетект бэкендов (DNAT на роутерах или прямой доступ)
        if ! curl -fsS -m 2 "$WEB_BACKEND_URL" >/dev/null 2>&1; then
            curl -fsS -m 2 "http://${HQ_SRV_IP}:80" >/dev/null 2>&1 && WEB_BACKEND_URL="http://${HQ_SRV_IP}:80"
        fi
        if ! curl -fsS -m 2 "$DOCKER_BACKEND_URL" >/dev/null 2>&1; then
            curl -fsS -m 2 "http://${BR_SRV_IP}:8080" >/dev/null 2>&1 && DOCKER_BACKEND_URL="http://${BR_SRV_IP}:8080"
        fi
        WEB_BACKEND_URL=$(ask "Backend URL для web.${DOMAIN}" "$WEB_BACKEND_URL")
        DOCKER_BACKEND_URL=$(ask "Backend URL для docker.${DOMAIN}" "$DOCKER_BACKEND_URL")

        apt_install nginx openssl apache2-htpasswd || apt_install nginx openssl || return 1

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
            info "Сертификаты в /etc/nginx/ssl не найдены — пробую забрать с HQ-SRV (${HQ_SRV_IP})..."
            HQ_SRV_IP=$(ask_ip "IP-адрес HQ-SRV" "$HQ_SRV_IP")
            SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
            USER_HQ_SRV=$(ask "Пользователь SSH на HQ-SRV" "$USER_HQ_SRV")
            ssh -t -o StrictHostKeyChecking=no -p "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" \
                "sudo cp /root/ca/web.crt /root/ca/web.key /root/ca/docker.crt /root/ca/docker.key /tmp/ && sudo chmod 644 /tmp/web.* /tmp/docker.*" 2>/dev/null || true
            scp -o StrictHostKeyChecking=no -P "$SSH_PORT_HQ_SRV" \
                "${USER_HQ_SRV}@${HQ_SRV_IP}:/tmp/web.crt" "${USER_HQ_SRV}@${HQ_SRV_IP}:/tmp/web.key" \
                "${USER_HQ_SRV}@${HQ_SRV_IP}:/tmp/docker.crt" "${USER_HQ_SRV}@${HQ_SRV_IP}:/tmp/docker.key" \
                /etc/nginx/ssl/ 2>/dev/null || true
            ssh -t -o StrictHostKeyChecking=no -p "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" \
                "sudo rm -f /tmp/web.crt /tmp/web.key /tmp/docker.crt /tmp/docker.key" 2>/dev/null || true
        fi

        if [ ! -f /etc/nginx/ssl/web.crt ] || [ ! -f /etc/nginx/ssl/docker.crt ]; then
            err "Файлы /etc/nginx/ssl/web.crt и docker.crt отсутствуют! Сначала выполните шаг на HQ-SRV."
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
            save_profile; flush_clean_history
            print_summary "ISP" "Nginx_HTTPS=yes" "BasicAuth=${PROXY_AUTH_USER}"
            return 0
        fi
        err "Ошибка синтаксиса nginx -t"
        return 1
    }

    # =========================================================================
    # ЗАДАНИЕ 1, 4, 6, 9 (HQ-CLI): Доверие УЦ, CUPS, AD-вход, Кибер Бэкап
    # =========================================================================
    setup_hq_cli_mod3() {
        set_ctx "HQ-CLI:MOD3"
        local st_ca="no" st_cups="no" st_ad="no" st_cb="skip"
        HQ_SRV_IP=$(ask_ip "IP-адрес HQ-SRV" "$HQ_SRV_IP")
        DOMAIN=$(ask "Домен организации" "$DOMAIN")

        # 1. Доверие сертификату УЦ (Задание 4)
        set_ctx "HQ-CLI:TASK4-CA-TRUST"
        apt_install nss-utils ca-certificates >/dev/null 2>&1 || true
        mkdir -p /etc/pki/ca-trust/source/anchors
        local ca_anchor="/etc/pki/ca-trust/source/anchors/au-team-ca.crt"

        if [ ! -f "$ca_anchor" ]; then
            curl -fsS -m 5 "http://${HQ_SRV_IP}/au-team-ca.crt" -o "$ca_anchor" 2>/dev/null || true
        fi
        if [ ! -s "$ca_anchor" ]; then
            SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV для копирования ca.crt" "$SSH_PORT_HQ_SRV")
            USER_HQ_SRV=$(ask "Пользователь SSH на HQ-SRV" "$USER_HQ_SRV")
            scp -o StrictHostKeyChecking=no -P "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}:/tmp/au-team-ca.crt" "$ca_anchor" 2>/dev/null || true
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
            log "Корневой сертификат добавлен в систему и хранилище браузера."
        else
            err "Не удалось получить ca.crt с HQ-SRV!"
        fi

        # 2. Подключение виртуального принтера по умолчанию (Задание 6)
        set_ctx "HQ-CLI:TASK6-CUPS"
        CUPS_PRINTER=$(ask "Имя виртуального принтера на HQ-SRV" "$CUPS_PRINTER")
        apt_install cups >/dev/null 2>&1 || true
        systemctl enable --now cups >/dev/null 2>&1 || true
        lpadmin -p "$CUPS_PRINTER" -E -v "ipp://${HQ_SRV_IP}:631/printers/${CUPS_PRINTER}"
        lpadmin -d "$CUPS_PRINTER"
        lpoptions -d "$CUPS_PRINTER" >/dev/null 2>&1 || true
        hist "lpadmin -p $CUPS_PRINTER -E -v ipp://${HQ_SRV_IP}:631/printers/${CUPS_PRINTER} && lpadmin -d $CUPS_PRINTER"
        if lpstat -d 2>/dev/null | grep -q "$CUPS_PRINTER"; then
            st_cups="yes"
            log "Принтер по умолчанию установлен: $CUPS_PRINTER"
        fi

        # 3. Проверка входа импортированных доменных пользователей (Задание 1)
        set_ctx "HQ-CLI:TASK1-AD-CHECK"
        if [ -f /etc/sssd/sssd.conf ]; then
            sed -i 's/use_fully_qualified_names = True/use_fully_qualified_names = False/g' /etc/sssd/sssd.conf
            systemctl restart sssd 2>/dev/null || true
        fi
        local check_u; check_u=$(ask "Логин импортированного пользователя для проверки входа" "${TEST_IMPORTED_USER:-malexander}")
        if id "$check_u" >/dev/null 2>&1 && [ "$(su - "$check_u" -c 'whoami' 2>/dev/null || true)" = "$check_u" ]; then
            st_ad="yes"
            log "Доменный пользователь '$check_u' успешно входит на HQ-CLI!"
        else
            warn "Пользователь '$check_u' пока не найден (убедитесь, что импорт на BR-SRV выполнен, или введите другой логин из users.csv)."
        fi

        # 4. Установка Агента + Узла хранения Кибер Бэкап (Задание 9)
        set_ctx "HQ-CLI:TASK9-CYBERBACKUP"
        if [ "$(ask_yn "Подготовить /backup и установить Агент + Узел хранения Кибер Бэкап на HQ-CLI? (д/н)" "д")" = "y" ]; then
            BACKUP_DIR=$(ask "Каталог хранилища бэкапов" "$BACKUP_DIR")
            mkdir -p "$BACKUP_DIR" && chmod 755 "$BACKUP_DIR"
            hist "mkdir -p $BACKUP_DIR && chmod 755 $BACKUP_DIR"
            iptables -C INPUT -p tcp -m multiport --dports 9877,7780,9850 -j ACCEPT 2>/dev/null || \
                iptables -I INPUT -p tcp -m multiport --dports 9877,7780,9850 -j ACCEPT 2>/dev/null || true

            if systemctl is-active --quiet acronis_asn 2>/dev/null; then
                st_cb="yes"
                log "Агент и узел хранения Кибер Бэкап уже запущены."
            else
                install_kernel_build_deps
                local inst; inst="$(find_cyberbackup_installer)"
                if [ -z "$inst" ]; then
                    info "Копирую установщик с HQ-SRV (${HQ_SRV_IP})..."
                    SSH_PORT_HQ_SRV=$(ask_port "SSH-порт HQ-SRV" "$SSH_PORT_HQ_SRV")
                    USER_HQ_SRV=$(ask "Пользователь SSH на HQ-SRV" "$USER_HQ_SRV")
                    ssh -t -o StrictHostKeyChecking=no -p "$SSH_PORT_HQ_SRV" "${USER_HQ_SRV}@${HQ_SRV_IP}" \
                        "sudo mkdir -p /mnt/iso && sudo mount -o ro /dev/sr0 /mnt/iso 2>/dev/null || true" 2>/dev/null || true
                    scp -o StrictHostKeyChecking=no -P "$SSH_PORT_HQ_SRV" \
                        "${USER_HQ_SRV}@${HQ_SRV_IP}:/mnt/iso/CyberBackup*.x86_64" /tmp/ 2>/dev/null || true
                    inst="$(find_cyberbackup_installer)"
                fi

                if [ -n "$inst" ] && [ -f "$inst" ]; then
                    local local_inst="/tmp/$(basename "$inst")"
                    [ "$inst" != "$local_inst" ] && command cp -f "$inst" "$local_inst"
                    chmod +x "$local_inst"
                    info "В установщике выберите: [X] Storage Node и [X] Agent for Linux."
                    info "Регистрация на сервере: ${HQ_SRV_IP}, учётная запись: root (пароль root от HQ-SRV)."
                    "$local_inst"
                    hist "./$(basename "$local_inst")"
                    command rm -f "$local_inst" 2>/dev/null || true
                    systemctl is-active --quiet acronis_asn 2>/dev/null && st_cb="yes" || st_cb="no"
                else
                    warn "Установщик не найден. Скопируйте CyberBackup_*.x86_64 в /tmp и запустите."
                    st_cb="no"
                fi
            fi
        fi

        save_profile; flush_clean_history
        print_summary "HQ-CLI" "CA_Trust=${st_ca}" "CUPS=${st_cups}" "AD_Login=${st_ad}" "CyberBackup_Node=${st_cb}"
        echo "Для завершения Задания 9 откройте в браузере: https://hq-srv.${DOMAIN}:9877"
        echo "  1) Создайте подразделение '${CB_UNIT}' и добавьте администратора '${CB_ADMIN}' (пароль '${CB_PASS}')"
        echo "  2) Перезайдите под '${CB_ADMIN}', добавьте хранилище '${BACKUP_DIR}' на узле 'hq-cli'"
        echo "  3) Создайте и запустите план резервного копирования '/etc' для машины 'hq-srv'"
    }

    # =========================================================================
    # Сборка по ролям
    # =========================================================================
    setup_hq_srv_mod3() {
        local s4="no" s5="no" s6="no" s8="no" s9="skip"
        [ "$(ask_yn "1/5 [Задание 4] Настроить УЦ и выпустить сертификаты на 30 дней? (д/н)" "д")" = "y" ] && { task4_ca_hq_srv && s4="yes"; }
        [ "$(ask_yn "2/5 [Задание 5] Настроить atop (интервал 420 сек)? (д/н)" "д")" = "y" ] && { task5_atop_hq_srv && s5="yes"; }
        [ "$(ask_yn "3/5 [Задание 6] Настроить CUPS и общий PDF-принтер? (д/н)" "д")" = "y" ] && { task6_cups_hq_srv && s6="yes"; }
        [ "$(ask_yn "4/5 [Задание 8] Настроить fail2ban для защиты SSH? (д/н)" "д")" = "y" ] && { task8_fail2ban_hq_srv && s8="yes"; }
        [ "$(ask_yn "5/5 [Задание 9] Подготовить irpoadmin и установить сервер Кибер Бэкап? (д/н)" "д")" = "y" ] && { task9_cyberbackup_hq_srv && s9="yes" || s9="no"; }
        save_profile; flush_clean_history
        print_summary "HQ-SRV" "CA=${s4}" "atop=${s5}" "CUPS=${s6}" "fail2ban=${s8}" "CyberBackup=${s9}"
    }

    setup_br_srv_mod3() {
        local s1="no" s7="no"
        [ "$(ask_yn "1/2 [Задание 1] Импортировать пользователей из users.csv (import.sh / fallback)? (д/н)" "д")" = "y" ] && { task1_import_users_br_srv && s1="yes"; }
        [ "$(ask_yn "2/2 [Задание 7] Настроить и запустить плейбук Ansible PC-INFO? (д/н)" "д")" = "y" ] && { task7_ansible_inventory_br_srv && s7="yes"; }
        save_profile; flush_clean_history
        print_summary "BR-SRV" "Import_Users=${s1}" "Ansible_PC_INFO=${s7}"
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
                [ "$uc" -gt 10 ] && _ok "Задание 1: Пользователи в домене (${uc} учётных записей)" || _fail "Задание 1: Мало пользователей в домене ($uc)"
                [ -s "${PC_INFO_DIR}/hq-srv.yml" ] && [ -s "${PC_INFO_DIR}/hq-cli.yml" ] && _ok "Задание 7: Отчёты Ansible в ${PC_INFO_DIR} созданы" || _fail "Задание 7: Отчёты в ${PC_INFO_DIR} отсутствуют"
                ;;
            ISP)
                systemctl is-active --quiet nginx && _ok "Задание 2: Nginx активен" || _fail "Задание 2: Nginx не запущен"
                local c1 c2
                c1="$(curl -sk -o /dev/null -w '%{http_code}' -H "Host: web.${DOMAIN}" https://127.0.0.1 || echo 000)"
                c2="$(curl -sk -o /dev/null -w '%{http_code}' -u "${PROXY_AUTH_USER}:${PROXY_AUTH_PASS}" -H "Host: web.${DOMAIN}" https://127.0.0.1 || echo 000)"
                [ "$c1" = "401" ] && [ "$c2" = "200" ] && _ok "Задание 3-4: HTTPS + Basic Auth для web.${DOMAIN} (401 -> 200)" || _fail "Задание 3-4: Коды web.${DOMAIN}: $c1 / $c2"
                local c3
                c3="$(curl -sk -o /dev/null -w '%{http_code}' -H "Host: docker.${DOMAIN}" https://127.0.0.1 || echo 000)"
                [ "$c3" = "200" ] && _ok "Задание 2-4: HTTPS docker.${DOMAIN} (200 OK)" || _fail "Задание 2-4: Код docker.${DOMAIN}: $c3"
                ;;
            HQ-SRV)
                [ -s "${CA_DIR}/ca.crt" ] && [ -s "${CA_DIR}/web.crt" ] && [ -s "${CA_DIR}/docker.crt" ] && _ok "Задание 4: Сертификаты УЦ и серверов в ${CA_DIR}" || _fail "Задание 4: Сертификаты в ${CA_DIR} не найдены"
                systemctl is-active --quiet atop && ps -C atop -o args= | grep -q "${ATOP_INTERVAL}" && _ok "Задание 5: atop активен (интервал ${ATOP_INTERVAL}с)" || _fail "Задание 5: atop не настроен на ${ATOP_INTERVAL}с"
                systemctl is-active --quiet cups && lpstat -p "$CUPS_PRINTER" >/dev/null 2>&1 && _ok "Задание 6: CUPS и принтер $CUPS_PRINTER активны" || _fail "Задание 6: CUPS / $CUPS_PRINTER не готовы"
                fail2ban-client status sshd >/dev/null 2>&1 && _ok "Задание 8: fail2ban джейл sshd активен" || _fail "Задание 8: fail2ban не работает"
                systemctl is-active --quiet acronis_mms && _ok "Задание 9: Сервер Кибер Бэкап (acronis_mms) активен" || _fail "Задание 9: acronis_mms не запущен"
                ;;
            HQ-CLI)
                curl -Is "https://web.${DOMAIN}" >/dev/null 2>&1 && curl -Is "https://docker.${DOMAIN}" >/dev/null 2>&1 && _ok "Задание 4: HTTPS доверие работает без предупреждений" || _fail "Задание 4: Ошибка проверки сертификата HTTPS"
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
    echo "   МОДУЛЬ 3 (ALT Linux) — Автоматизация + Fallback import.sh"
    echo "   Порядок: 1. HQ-SRV -> 2. ISP -> 3. BR-SRV -> 4. HQ-CLI"
    echo "=================================================================="
    info "Хост: $(hostname -f 2>/dev/null || hostname) | Роль: ${DETECTED_ROLE:-не определена} | Домен: $DOMAIN"
    echo ""

    case "$DETECTED_ROLE" in
        HQ-SRV) [ "$(ask_yn "Запустить настройку Модуля 3 для HQ-SRV? (д/н)" "д")" = "y" ] && setup_hq_srv_mod3 ;;
        ISP)    [ "$(ask_yn "Запустить настройку Модуля 3 для ISP? (д/н)" "д")" = "y" ] && setup_isp_mod3 ;;
        BR-SRV) [ "$(ask_yn "Запустить настройку Модуля 3 для BR-SRV? (д/н)" "д")" = "y" ] && setup_br_srv_mod3 ;;
        HQ-CLI) [ "$(ask_yn "Запустить настройку Модуля 3 для HQ-CLI? (д/н)" "д")" = "y" ] && setup_hq_cli_mod3 ;;
    esac

    while true; do
        set_ctx "MENU"
        echo "=== Главное меню Модуля 3 ==="
        local choice=""
        select choice in \
            "HQ-SRV (УЦ + atop + CUPS + fail2ban + Кибер Бэкап)" \
            "ISP (Nginx Reverse Proxy + Basic Auth + HTTPS)" \
            "BR-SRV (Импорт пользователей + Ansible PC-INFO)" \
            "HQ-CLI (Доверие УЦ + CUPS + AD вход + Узел хранения)" \
            "Проверка Модуля 3 на текущей машине" \
            "Выход"
        do [ -n "$choice" ] && break; done

        case "$choice" in
            "HQ-SRV"*) setup_hq_srv_mod3 ;;
            "ISP"*)    setup_isp_mod3 ;;
            "BR-SRV"*) setup_br_srv_mod3 ;;
            "HQ-CLI"*) setup_hq_cli_mod3 ;;
            "Проверка"*) check_mod3_all ;;
            "Выход") flush_clean_history; log "История команд обновлена и очищена. Выход."; break ;;
        esac
    done
}

mod3_main "$@"
