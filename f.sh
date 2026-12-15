#!/bin/bash
# Модуль 3 — Резервное копирование, УЦ/HTTPS, Мониторинг, Печать, Инвентарь, Fail2Ban, Импорт УЗ (ALT Linux)
# Запуск: source <(curl -sL clck.ru/3XPtw2)

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    echo "Launch error / Oshibka zapuska: use source <(curl -sL clck.ru/3XPtw2)"
    return 1 2>/dev/null || exit 1
fi

mod3_main() {
    set -u
    trap 'set +u' RETURN

    if [ "$EUID" -ne 0 ]; then
        echo "Root privileges required / Nuzhny prava root (su - / sudo -i)"
        return 1
    fi

    local LANG_STATE_FILE="/root/.twks_lang"
    local SCRIPT_LANG="en"

    check_and_setup_russian() {
        if [ -f "$LANG_STATE_FILE" ] && [ "$(cat "$LANG_STATE_FILE" 2>/dev/null)" = "ru" ]; then
            SCRIPT_LANG="ru"
            export LANG="ru_RU.UTF-8"
            export LC_ALL="ru_RU.UTF-8"
            return 0
        fi
        if locale -a 2>/dev/null | grep -qiE '^ru_RU\.(utf8|utf-8)$'; then
            SCRIPT_LANG="ru"
            export LANG="ru_RU.UTF-8"
            export LC_ALL="ru_RU.UTF-8"
            echo "ru" > "$LANG_STATE_FILE"
            return 0
        fi
        echo "Russian locale not found. Install Russian without reboot? [y/N]:"
        local ans=""
        read -r ans || true
        case "${ans,,}" in
            y|yes|д|да)
                apt-get update -y >/dev/null 2>&1 || true
                apt-get install -y glibc-locales console-scripts kbd fonts-bitmap-cyrillic >/dev/null 2>&1 || \
                apt-get install -y glibc-locales console-scripts kbd >/dev/null 2>&1 || true
                command -v localedef >/dev/null 2>&1 && localedef -c -i ru_RU -f UTF-8 ru_RU.UTF-8 >/dev/null 2>&1 || true
                mkdir -p /etc/sysconfig
                printf 'LANG=ru_RU.UTF-8\nLC_ALL=ru_RU.UTF-8\n' > /etc/locale.conf
                printf 'LANG=ru_RU.UTF-8\nSYSFONT=UniCyr_8x16\n' > /etc/sysconfig/i18n
                printf 'SYSFONT=UniCyr_8x16\nUNIMAP=koi2alt\n' > /etc/sysconfig/consolefont
                export LANG="ru_RU.UTF-8"
                export LC_ALL="ru_RU.UTF-8"
                command -v unicode_start >/dev/null 2>&1 && unicode_start >/dev/null 2>&1 || true
                local fnt=""
                for fnt in UniCyr_8x16 cyr-sun16 ter-v16n; do
                    setfont "$fnt" >/dev/null 2>&1 && break
                done
                SCRIPT_LANG="ru"
                echo "ru" > "$LANG_STATE_FILE"
                echo "Русский язык установлен без перезагрузки."
                ;;
            *)
                SCRIPT_LANG="en"
                echo "en" > "$LANG_STATE_FILE"
                echo "Using simple English mode."
                ;;
        esac
    }

    check_and_setup_russian

    local SCRIPT_SELF_PATH="${BASH_SOURCE[0]:-$0}"
    local SCRIPT_SELF_NAME=""
    [ -n "$SCRIPT_SELF_PATH" ] && SCRIPT_SELF_NAME="$(basename "$SCRIPT_SELF_PATH")"
    local INVOCATION_CMD=""
    INVOCATION_CMD="$(fc -ln -1 2>/dev/null | sed 's/^[[:space:]]*//' || true)"
    local ENV_FILE="/root/.mod2_profile.env"

    # Параметры среды (подхватываются из профиля Модуля 2 и автодетекта)
    local DOMAIN="au-team.irpo" AD_REALM="AU-TEAM.IRPO" AD_DOMAIN="AU-TEAM" DC_SHORT="br-srv"
    local AD_ADMIN_USER="Administrator" AD_ADMIN_PASS="P@ssw0rd"
    local HQ_SRV_IP="192.168.100.2" BR_SRV_IP="192.168.0.2"
    local HQ_CLI_IP="192.168.200.2" HQ_CLI_NET="192.168.200.0/28"
    local ISP_EXT_IP="172.16.1.1"
    local HQ_RTR_EXT_IP="172.16.1.2" HQ_RTR_DNAT_WEB_PORT="8080"
    local BR_RTR_EXT_IP="172.16.2.2" BR_RTR_DNAT_DOCKER_PORT="8080"

    local SSH_PORT_HQ_SRV="2027" SSH_PORT_BR_SRV="2027"
    local SSH_PORT_HQ_RTR="22" SSH_PORT_BR_RTR="22" SSH_PORT_HQ_CLI="22" SSH_PORT_ISP="22"
    local USER_HQ_SRV="sshuser" USER_BR_SRV="sshuser" USER_HQ_CLI="hq-cli"
    local USER_HQ_RTR="net_admin" USER_BR_RTR="net_admin" USER_ISP="net_admin"
    local ANSIBLE_DIR="/etc/ansible" ANSIBLE_KEY="/root/.ssh/ansible" ANSIBLE_SSH_PASS="P@ssw0rd"

    local PROXY_AUTH_ENABLED="y" PROXY_AUTH_USER="WEB" PROXY_AUTH_PASS="P@ssw0rd"
    local CA_DIR="/root/ca" CA_PASS="P@ssw0rd" CA_DAYS="3650" CERT_DAYS="825"
    local CUPS_PRINTER_NAME="PDF"
    local CB_ADMIN_USER="irpoadmin" CB_ADMIN_PASS="P@ssw0rd" CB_BACKUP_DIR="/backup" CB_VAULT_NAME="Backup"

    local ISO_DEV="/dev/sr0" ISO_MOUNT="/mnt/iso"
    local APT_UPDATED=0 DETECTED_ROLE="" LOG_CTX="INIT"
    local -a HIST_LOG=()
    local -A LAST_STATUS=()

    # --- Логирование ---
    set_ctx() { LOG_CTX="$1"; }
    log()  { printf '\n\033[1;32m[%s] [%s] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }
    info() { printf '\033[1;36m[%s] [%s] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }
    hint() { printf '\033[0;37m  -> Подсказка: %s\033[0m\n' "$*"; }
    warn() { printf '\033[1;33m[%s] [%s] [WARN] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }
    err()  { printf '\033[1;31m[%s] [%s] [ERR] %s\033[0m\n' "$(date '+%H:%M:%S')" "$LOG_CTX" "$*"; }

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

    # Подсказка пользователю в терминале по веб-интерфейсу Cyber Backup (п.7)
    print_cyberbackup_web_guide() {
        printf '\n\033[1;36m=== ПОДСКАЗКА ПО ВЕБ-ИНТЕРФЕЙСУ CYBER BACKUP (https://hq-srv.%s:9877) ===\033[0m\n' "$DOMAIN"
        echo "  1. Откройте в браузере (с HQ-CLI): https://hq-srv.${DOMAIN}:9877 (или https://${HQ_SRV_IP}:9877)"
        echo "  2. Вход в консоль управления:"
        echo "       - Локальный root (или администратор ${CB_ADMIN_USER} / ${CB_ADMIN_PASS})"
        echo "       - При первом входе примите лицензионное соглашение, если появится окно."
        echo "  3. Проверка ролей и пользователей (Настройки -> Администраторы / Подразделения):"
        echo "       - Подразделение: irpo, администратор: ${CB_ADMIN_USER} (пароль ${CB_ADMIN_PASS})"
        echo "  4. Проверка узлов (Устройства -> Все устройства):"
        echo "       - hq-srv.${DOMAIN} (Агент для Linux)"
        echo "       - hq-cli.${DOMAIN} (Узел хранения / Storage Node)"
        echo "  5. Хранилище резервных копий (Хранилище резервных копий -> Добавить местоположение):"
        echo "       - Тип: Узел хранения (Storage Node) -> адрес bsp://hq-cli.${DOMAIN}/${CB_VAULT_NAME}"
        echo "       - Имя хранилища: ${CB_VAULT_NAME}, локальный путь на HQ-CLI: ${CB_BACKUP_DIR}/"
        echo "  6. План защиты (Устройства -> hq-srv.${DOMAIN} -> Защита / Планы защиты):"
        echo "       - Имя плана: /etc_backup hq-srv"
        echo "       - Что копировать: Файлы и папки -> /etc/"
        echo "       - Куда: Хранилище '${CB_VAULT_NAME}' (bsp://hq-cli.${DOMAIN}/${CB_VAULT_NAME})"
        echo "       - Расписание: Пн-Пт в 23:00 | Хранение: Еженедельно 4 нед., Ежедневно 7 дн."
        echo "       - Нажмите 'Запустить сейчас' (Run now) и убедитесь, что статус 'Выполнено' и архив появился в хранилище."
        echo "=================================================================================\n"
    }

    hist() { [ -n "${1:-}" ] && HIST_LOG+=("$1"); }

    flush_clean_history() {
        local hist_file="${HISTFILE:-$HOME/.bash_history}"
        mkdir -p "$(dirname "$hist_file")" 2>/dev/null || true
        touch "$hist_file" 2>/dev/null || true
        history -a 2>/dev/null || true
        local tmp1 tmp2; tmp1="$(mktemp)"; tmp2="$(mktemp)"
        grep -vE '^[[:space:]]*(source|\.)[[:space:]]+|^[[:space:]]*(bash|sh)[[:space:]]+|curl[[:space:]].*\|[[:space:]]*(bash|sh)|wget[[:space:]]|clck\.ru|githubusercontent|mod2\.sh|mod3\.sh|script1for|sh\.sh|t\.sh|k\.sh|f\.sh' "$hist_file" > "$tmp1" 2>/dev/null || true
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

    ask() { local v=""; read -r -p "$1 [$2]: " v; echo "${v:-$2}"; }
    ask_secret() { local v=""; read -r -s -p "$1 [Enter = оставить текущее]: " v; echo "" >&2; echo "${v:-$2}"; }
    ask_yn() {
        local v=""
        while true; do
            read -r -p "$1 [$2]: " v; v="${v:-$2}"
            case "${v,,}" in
                y|yes|д|да) echo "y"; return 0 ;;
                n|no|н|нет) echo "n"; return 0 ;;
                *) echo "Введите 'д' (да) или 'н' (нет)." >&2 ;;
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
    validate_domain() {
        [ "${#1}" -le 253 ] && [[ "$1" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$ ]]
    }
    ask_ip() { local v; while true; do v="$(ask "$1" "$2")"; validate_ip "$v" && { echo "$v"; return 0; }; err "Некорректный IPv4: '$v'" >&2; done; }
    ask_port() { local v; while true; do v="$(ask "$1" "$2")"; validate_port "$v" && { echo "$v"; return 0; }; err "Некорректный порт: '$v'" >&2; done; }
    ask_domain() { local v; while true; do v="$(ask "$1" "$2")"; validate_domain "$v" && { echo "$v"; return 0; }; err "Некорректный домен: '$v'" >&2; done; }

    apt_install() {
        if [ "$APT_UPDATED" -eq 0 ]; then
            info "Обновление списков пакетов (apt-get update)..."
            apt-get update -y || warn "apt-get update вернул предупреждение"
            hist "apt-get update"; APT_UPDATED=1
        fi
        hist "apt-get install -y $*"
        apt-get install -y "$@"
    }

    # Установка пакетов Модуля 3 согласно п.11 (после проверки русского языка)
    install_mod3_base_packages() {
        local -a pkgs=(task-samba-dc task-auth-ad-sssd samba-winbind samba-winbind-clients mdadm e2fsprogs nfs-server nfs-utils nfs-clients rpcbind chrony ansible openssh-clients sshpass docker-engine docker-compose-v2 apache2 mariadb-server apache2-mod_php8.3 php8.3-mysqlnd-mysqli yandex-browser)
        local -a extras=(openssl atop cups cups-pdf fail2ban nss-utils ca-certificates)
        info "Проверка и установка пакетов Модуля 3..."
        if [ "$APT_UPDATED" -eq 0 ]; then
            apt-get update -y >/dev/null 2>&1 || true
            hist "apt-get update"
            APT_UPDATED=1
        fi
        if ! apt-get install -y "${pkgs[@]}" >/dev/null 2>&1; then
            local p
            for p in "${pkgs[@]}"; do
                apt-get install -y "$p" >/dev/null 2>&1 || true
            done
        fi
        local ep
        for ep in "${extras[@]}"; do
            apt-get install -y "$ep" >/dev/null 2>&1 || true
        done
        hist "apt-get install -y ${pkgs[*]}"
    }

    detect_local_ssh_port() {
        local cfg="/etc/openssh/sshd_config" p=""
        [ -f "$cfg" ] || cfg="/etc/ssh/sshd_config"
        [ -f "$cfg" ] && p="$(awk 'tolower($1)=="port"{print $2; exit}' "$cfg" 2>/dev/null || true)"
        echo "${p:-22}"
    }

    detect_local_cli_user() {
        if id hq-cli >/dev/null 2>&1; then echo "hq-cli"
        elif id user >/dev/null 2>&1; then echo "user"
        else
            local u; u="$(awk -F: '$3>=500 && $3<60000 && $7!~/nologin|false/{print $1; exit}' /etc/passwd 2>/dev/null || true)"
            echo "${u:-user}"
        fi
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
            [[ "${lbl,,}" == *additional* || "${lbl,,}" == *soft* || "${lbl,,}" == *cyber* ]] && { echo "$sr"; return 0; }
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

    detect_environment() {
        # shellcheck disable=SC1090
        [ -f "$ENV_FILE" ] && source "$ENV_FILE" 2>/dev/null || true

        local cur_fqdn cur_short
        cur_fqdn="$(hostname -f 2>/dev/null || hostname)"
        cur_short="$(hostname -s 2>/dev/null || hostname)"
        if [[ "$cur_fqdn" == *.* ]] && validate_domain "${cur_fqdn#*.}"; then
            DOMAIN="${cur_fqdn#*.}"; AD_REALM="${DOMAIN^^}"; AD_DOMAIN="${AD_REALM%%.*}"
        fi
        case "${cur_short,,}" in
            *isp*) DETECTED_ROLE="ISP" ;;
            *hq-srv*) DETECTED_ROLE="HQ-SRV" ;;
            *br-srv*) DETECTED_ROLE="BR-SRV" ;;
            *hq-cli*) DETECTED_ROLE="HQ-CLI" ;;
            *) DETECTED_ROLE="" ;;
        esac

        if [ "$DETECTED_ROLE" != "ISP" ]; then
            HQ_SRV_IP="$(resolve_host_ip "hq-srv" "$HQ_SRV_IP")"
            BR_SRV_IP="$(resolve_host_ip "br-srv" "$BR_SRV_IP")"
            HQ_CLI_IP="$(resolve_host_ip "hq-cli" "$HQ_CLI_IP")"
        else
            local ip20 ip21
            ip20="$(ip -o -4 addr show dev ens20 scope global 2>/dev/null | awk '{split($4,a,"/"); print a[1]; exit}' || true)"
            ip21="$(ip -o -4 addr show dev ens21 scope global 2>/dev/null | awk '{split($4,a,"/"); print a[1]; exit}' || true)"
            [ -n "${ip20:-}" ] && validate_ip "$ip20" && { ISP_EXT_IP="$ip20"; HQ_RTR_EXT_IP="${ip20%.*}.$((${ip20##*.}+1))"; }
            [ -n "${ip21:-}" ] && validate_ip "$ip21" && BR_RTR_EXT_IP="${ip21%.*}.$((${ip21##*.}+1))"
        fi
        [ "$DETECTED_ROLE" = "HQ-CLI" ] && USER_HQ_CLI="$(detect_local_cli_user)"
        ISO_DEV="$(detect_iso_device)"
    }

    # --- Точная проверка SSH (п.3) ---
    check_ssh_configured() {
        local ssh_user="$1" ssh_port="$2" ssh_pass="${3:-$ANSIBLE_SSH_PASS}" role="${4:-NODE}"
        local cfg="/etc/openssh/sshd_config"
        [ -f "$cfg" ] || cfg="/etc/ssh/sshd_config"
        [ -f "$cfg" ] || return 1

        grep -Eq "^[[:space:]]*Port[[:space:]]+${ssh_port}\b" "$cfg" || return 1
        if grep -Eq '^[[:space:]]*AllowUsers[[:space:]]+' "$cfg"; then
            grep -Eq "^[[:space:]]*AllowUsers[[:space:]].*\b${ssh_user}\b" "$cfg" || return 1
        fi
        id "$ssh_user" >/dev/null 2>&1 || return 1

        if [ "$role" != "HQ-CLI" ]; then
            if ! id -nG "$ssh_user" 2>/dev/null | grep -qw wheel && \
               [ ! -f "/etc/sudoers.d/${ssh_user}" ] && \
               [ ! -f "/etc/sudoers.d/90-${ssh_user}-nopasswd" ]; then
                return 1
            fi
        fi

        if command -v python3 >/dev/null 2>&1; then
            python3 - "$ssh_user" "$ssh_pass" <<'PYEOF' || return 1
import crypt, os, sys
u, pw = sys.argv[1], sys.argv[2]
for p in (f"/etc/tcb/{u}/shadow", "/etc/shadow"):
    if os.path.isfile(p):
        try:
            with open(p, "r", encoding="utf-8", errors="replace") as f:
                for line in f:
                    if line.startswith(u + ":"):
                        h = line.split(":")[1]
                        if h and h not in ("*", "!", "!!") and crypt.crypt(pw, h) == h:
                            sys.exit(0)
        except Exception:
            pass
sys.exit(1)
PYEOF
        fi

        (systemctl is-active --quiet sshd 2>/dev/null || systemctl is-active --quiet ssh 2>/dev/null) || return 1
        ss -tln 2>/dev/null | grep -Eq "[:.]${ssh_port}[[:space:]]" || return 1
        return 0
    }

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

        if check_ssh_configured "$def_user" "$def_port" "$ANSIBLE_SSH_PASS" "$role"; then
            log "[SKIP] SSH на ${role} уже настроен (Port=${def_port}, user=${def_user}, пароль=${ANSIBLE_SSH_PASS}, права и служба OK)."
            set_ctx "$prev_ctx"
            return 0
        fi

        [ "$(ask_yn "Проверить/настроить SSH-пользователя на ${role}? (д/н)" "н")" != "y" ] && { set_ctx "$prev_ctx"; return 2; }
        local ssh_user ssh_port ssh_pass
        ssh_user=$(ask "Логин SSH-пользователя" "$def_user")
        ssh_port=$(ask_port "Порт SSH" "$def_port")
        ssh_pass=$(ask_secret "Пароль SSH-пользователя '$ssh_user'" "$ANSIBLE_SSH_PASS")
        ANSIBLE_SSH_PASS="$ssh_pass"
        case "$role" in
            HQ-SRV) USER_HQ_SRV="$ssh_user"; SSH_PORT_HQ_SRV="$ssh_port" ;;
            BR-SRV) USER_BR_SRV="$ssh_user"; SSH_PORT_BR_SRV="$ssh_port" ;;
            HQ-CLI) USER_HQ_CLI="$ssh_user"; SSH_PORT_HQ_CLI="$ssh_port" ;;
            ISP)    USER_ISP="$ssh_user";    SSH_PORT_ISP="$ssh_port" ;;
        esac

        apt_install openssh-server python3 sshpass >/dev/null 2>&1 || true
        if ! id "$ssh_user" >/dev/null 2>&1; then
            if [ -n "$def_uid" ] && ! getent passwd "$def_uid" >/dev/null 2>&1; then
                useradd -u "$def_uid" -m -s /bin/bash "$ssh_user"
            else
                useradd -m -s /bin/bash "$ssh_user"
            fi
        fi
        echo "${ssh_user}:${ssh_pass}" | chpasswd
        local u_home; u_home="$(getent passwd "$ssh_user" | cut -d: -f6)"; [ -z "$u_home" ] && u_home="/home/${ssh_user}"
        mkdir -p "${u_home}/.ssh" && chmod 700 "${u_home}/.ssh"
        touch "${u_home}/.ssh/authorized_keys" && chmod 600 "${u_home}/.ssh/authorized_keys"
        chown -R "${ssh_user}:${ssh_user}" "${u_home}/.ssh" 2>/dev/null || true

        if [ "$role" != "HQ-CLI" ]; then
            getent group wheel >/dev/null 2>&1 && usermod -aG wheel "$ssh_user" 2>/dev/null || true
            printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$ssh_user" > "/etc/sudoers.d/90-${ssh_user}-nopasswd"
            chmod 0440 "/etc/sudoers.d/90-${ssh_user}-nopasswd"
        fi

        local sshd_cfg="/etc/openssh/sshd_config"; [ -f "$sshd_cfg" ] || sshd_cfg="/etc/ssh/sshd_config"
        if [ -f "$sshd_cfg" ]; then
            grep -Eq '^[[:space:]]*#?[[:space:]]*Port[[:space:]]+' "$sshd_cfg" \
                && sed -i -E "s/^[[:space:]]*#?[[:space:]]*Port[[:space:]].*/Port ${ssh_port}/" "$sshd_cfg" \
                || echo "Port ${ssh_port}" >> "$sshd_cfg"
            grep -Eq '^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]]+' "$sshd_cfg" \
                && sed -i -E 's/^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]].*/PasswordAuthentication yes/' "$sshd_cfg" \
                || echo "PasswordAuthentication yes" >> "$sshd_cfg"
            if grep -Eq '^[[:space:]]*AllowUsers[[:space:]]+' "$sshd_cfg" && ! grep -Eq "^[[:space:]]*AllowUsers[[:space:]].*\b${ssh_user}\b" "$sshd_cfg"; then
                sed -i -E "s/^([[:space:]]*AllowUsers[[:space:]]+.*)/\1 ${ssh_user}/" "$sshd_cfg"
            fi
        fi
        sshd -t 2>/dev/null && { systemctl enable --now sshd 2>/dev/null || systemctl enable --now ssh 2>/dev/null || true; systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true; }
        log "SSH готов: ${ssh_user} (порт ${ssh_port})."
        set_ctx "$prev_ctx"
        return 0
    }

    # --- Монтирование ISO ---
    mount_iso_source() {
        local src="$1"
        mkdir -p "$ISO_MOUNT"
        mountpoint -q "$ISO_MOUNT" && umount "$ISO_MOUNT" 2>/dev/null || true
        if [ -b "$src" ]; then
            mount -o ro "$src" "$ISO_MOUNT" 2>/dev/null || return 1
        elif [ -f "$src" ]; then
            mount -o loop,ro "$src" "$ISO_MOUNT" 2>/dev/null || return 1
        elif [ -d "$src" ]; then
            mount --bind "$src" "$ISO_MOUNT" 2>/dev/null || return 1
        else
            return 1
        fi
        mountpoint -q "$ISO_MOUNT"
    }

    # --- Вспомогательные функции sshpass / scp по SSH ---
    remote_exec() {
        local host="$1" port="$2" user="$3" pass="$4" cmd="$5"
        if ! command -v sshpass >/dev/null 2>&1; then
            apt_install sshpass >/dev/null 2>&1 || true
        fi
        sshpass -p "$pass" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=6 -p "$port" "${user}@${host}" "$cmd"
    }

    remote_copy_from() {
        local host="$1" port="$2" user="$3" pass="$4" rpath="$5" lpath="$6"
        if ! command -v sshpass >/dev/null 2>&1; then
            apt_install sshpass >/dev/null 2>&1 || true
        fi
        sshpass -p "$pass" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=6 -P "$port" "${user}@${host}:${rpath}" "$lpath"
    }

    remote_copy_to() {
        local host="$1" port="$2" user="$3" pass="$4" lpath="$5" rpath="$6"
        if ! command -v sshpass >/dev/null 2>&1; then
            apt_install sshpass >/dev/null 2>&1 || true
        fi
        sshpass -p "$pass" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=6 -P "$port" "$lpath" "${user}@${host}:${rpath}"
    }

    # =========================================================================
    # ЗАДАНИЕ 1 (BR-SRV): Импорт пользователей из users.csv в AD + ФОЛЛБЭК
    # =========================================================================
    import_users_fallback_py() {
        local csv_file="$1"
        python3 - "$csv_file" "$DOMAIN" <<'PYEOF'
import csv, os, re, subprocess, sys

csv_path = sys.argv[1]
domain = sys.argv[2]

translit_map = {
    'а':'a','б':'b','в':'v','г':'g','д':'d','е':'e','ё':'e','ж':'zh','з':'z',
    'и':'i','й':'y','к':'k','л':'l','м':'m','н':'n','о':'o','п':'p','р':'r',
    'с':'s','т':'t','у':'u','ф':'f','х':'kh','ц':'ts','ч':'ch','ш':'sh','щ':'shch',
    'ъ':'','ы':'y','ь':'','э':'e','ю':'yu','я':'ya'
}

def tr(s):
    res = []
    for ch in s.strip().lower():
        if ch in translit_map:
            res.append(translit_map[ch])
        elif re.match(r'[a-z0-9]', ch):
            res.append(ch)
    return ''.join(res)

with open(csv_path, 'rb') as fb:
    raw = fb.read()

for enc in ('utf-8-sig', 'cp1251', 'latin-1'):
    try:
        text = raw.decode(enc)
        break
    except Exception:
        continue

lines = [l for l in text.splitlines() if l.strip()]
delim = ';' if lines[0].count(';') >= lines[0].count(',') else ','
reader = csv.reader(lines, delimiter=delim)

created_ous = set()
def ensure_ou(ou_name):
    if not ou_name or ou_name in created_ous:
        return
    created_ous.add(ou_name)
    dn_base = ",".join(f"DC={p}" for p in domain.split("."))
    ou_dn = f"OU={ou_name},{dn_base}"
    subprocess.run(["samba-tool", "ou", "create", ou_dn], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

header = next(reader, None)
count_ok = 0
for row in reader:
    if len(row) < 2:
        continue
    row = [c.strip() for c in row]
    fio = row[0]
    parts = fio.split()
    if len(parts) < 2:
        continue
    surname, name = parts[0], parts[1]
    patronymic = parts[2] if len(parts) > 2 else ""

    ou = ""
    role = ""
    phone = ""
    password = ""
    for val in row[1:]:
        if not val:
            continue
        if re.match(r'^[\+\d\-\(\) ]{6,}$', val):
            phone = val
        elif re.search(r'[A-Za-z]', val) and re.search(r'\d', val) and len(val) >= 6 and ' ' not in val:
            password = val
        elif not ou:
            ou = val
        elif not role:
            role = val

    if not password:
        password = row[-1] if row[-1] else "P@ssw0rd1!"

    s_lat = tr(surname)
    n_lat = tr(name)
    if not s_lat or not n_lat:
        continue
    login = f"{s_lat[0]}{n_lat}"

    if ou:
        ensure_ou(ou)

    dn_base = ",".join(f"DC={p}" for p in domain.split("."))
    cmd = ["samba-tool", "user", "create", login, password,
           f"--surname={surname}", f"--given-name={name}",
           f"--mail-address={login}@{domain}"]
    if ou:
        cmd.append(f"--userou=OU={ou}")
    if role:
        cmd.append(f"--job-title={role}")
    if phone:
        cmd.append(f"--telephone-number={phone}")

    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if r.returncode != 0 and "already exists" not in r.stderr:
        cmd_no_ou = [c for c in cmd if not c.startswith("--userou=")]
        r = subprocess.run(cmd_no_ou, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    subprocess.run(["samba-tool", "user", "enable", login], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["samba-tool", "user", "setexpiry", login, "--noexpiry"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    count_ok += 1

print(f"FALLBACK_IMPORTED={count_ok}")
PYEOF
    }

    task1_import_users_br_srv() {
        set_ctx "BR-SRV:TASK1-USERS"
        if [ ! -f /var/lib/samba/private/sam.ldb ]; then
            err "Samba DC не развёрнут (/var/lib/samba/private/sam.ldb не найден). Сначала настройте Samba DC в Модуле 2!"
            return 1
        fi

        local cur_ucnt
        cur_ucnt="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
        if [ "${cur_ucnt:-0}" -ge 15 ] && samba-tool user show malexander >/dev/null 2>&1; then
            log "[SKIP] Пользователи из users.csv уже импортированы в AD (всего УЗ: ${cur_ucnt}, malexander найден)."
            return 0
        fi

        if ! mountpoint -q "$ISO_MOUNT"; then
            lsblk -o NAME,SIZE,TYPE,LABEL,MOUNTPOINTS 2>/dev/null || lsblk
            ISO_DEV=$(ask "Устройство (/dev/sr*) или путь к Additional.iso" "$ISO_DEV")
            mount_iso_source "$ISO_DEV" || { err "Не удалось смонтировать $ISO_DEV"; return 1; }
        fi

        local csv_file imp_script
        csv_file="$(find "$ISO_MOUNT" -maxdepth 5 -type f -iname 'users.csv' 2>/dev/null | head -n 1 || true)"
        imp_script="$(find "$ISO_MOUNT" -maxdepth 5 -type f -iname 'import*.sh' 2>/dev/null | head -n 1 || true)"

        if [ -z "$csv_file" ]; then
            err "Файл users.csv не найден в $ISO_MOUNT!"
            return 1
        fi

        info "Найден CSV: $csv_file"
        local work_dir="/var/tmp/imp_$$"
        mkdir -p "$work_dir"
        command cp -f "$csv_file" "$work_dir/users.csv"

        local native_ok=0
        if [ -n "$imp_script" ]; then
            info "Найден штатный скрипт импорта: $imp_script — пробую запустить..."
            command cp -f "$imp_script" "$work_dir/import.sh"
            chmod +x "$work_dir/import.sh"
            sed -i 's/\r$//' "$work_dir/import.sh"
            if (cd "$work_dir" && bash ./import.sh); then
                native_ok=1
                hist "bash import.sh"
            else
                warn "Штатный import.sh завершился с ошибкой — запускаю встроенный Python-фоллбэк..."
            fi
        else
            warn "Скрипт import.sh не найден в ISO — запускаю встроенный Python-фоллбэк..."
        fi

        if [ "$native_ok" -eq 0 ]; then
            import_users_fallback_py "$work_dir/users.csv"
            hist "python3 import_users.py users.csv"
        fi

        command rm -rf "$work_dir"

        local u_cnt
        u_cnt="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
        log "Всего пользователей в домене AD: $u_cnt"
        samba-tool user list 2>/dev/null | head -n 20
        hist "samba-tool user list"
        [ "$u_cnt" -ge 10 ]
    }

    # =========================================================================
    # ЗАДАНИЕ 4 (HQ-SRV): Локальный УЦ, выпуск и подпись сертификатов web & docker
    # =========================================================================
    task4_ca_hq_srv() {
        set_ctx "HQ-SRV:TASK4-CA"
        apt_install openssl ca-certificates >/dev/null 2>&1 || true

        if [ -s "${CA_DIR}/ca.crt" ] && [ -s "${CA_DIR}/web.crt" ] && [ -s "${CA_DIR}/docker.crt" ] && \
           openssl verify -CAfile "${CA_DIR}/ca.crt" "${CA_DIR}/web.crt" >/dev/null 2>&1 && \
           openssl verify -CAfile "${CA_DIR}/ca.crt" "${CA_DIR}/docker.crt" >/dev/null 2>&1; then
            log "[SKIP] Локальный УЦ и сертификаты web.${DOMAIN}, docker.${DOMAIN} уже выпущены и валидны."
            return 0
        fi

        DOMAIN=$(ask_domain "Домен организации" "$DOMAIN")
        CA_DIR=$(ask "Каталог УЦ на HQ-SRV" "$CA_DIR")
        CA_PASS=$(ask_secret "Пароль закрытого ключа УЦ (ca.key)" "$CA_PASS")

        mkdir -p "${CA_DIR}/certs" "${CA_DIR}/newcerts" "${CA_DIR}/private" "${CA_DIR}/csr"
        chmod 700 "${CA_DIR}/private"
        [ -f "${CA_DIR}/index.txt" ] || : > "${CA_DIR}/index.txt"
        [ -f "${CA_DIR}/serial" ] || echo "1000" > "${CA_DIR}/serial"

        cat > "${CA_DIR}/openssl.cnf" <<EOF
[ ca ]
default_ca = CA_default

[ CA_default ]
dir               = ${CA_DIR}
certs             = \$dir/certs
new_certs_dir     = \$dir/newcerts
database          = \$dir/index.txt
serial            = \$dir/serial
private_key       = \$dir/private/ca.key
certificate       = \$dir/ca.crt
default_days      = ${CERT_DAYS}
default_md        = sha256
preserve          = no
policy            = policy_loose
copy_extensions   = copy

[ policy_loose ]
countryName             = optional
stateOrProvinceName     = optional
localityName            = optional
organizationName        = optional
organizationalUnitName  = optional
commonName              = supplied
emailAddress            = optional

[ req ]
default_bits        = 2048
distinguished_name  = req_distinguished_name
string_mask         = utf8only
default_md          = sha256
x509_extensions     = v3_ca

[ req_distinguished_name ]
countryName                     = Country Name (2 letter code)
stateOrProvinceName             = State or Province Name
localityName                    = Locality Name
0.organizationName              = Organization Name
commonName                      = Common Name

[ v3_ca ]
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always,issuer
basicConstraints = critical, CA:true
keyUsage = critical, digitalSignature, cRLSign, keyCertSign
EOF

        if [ ! -f "${CA_DIR}/ca.crt" ] || [ ! -f "${CA_DIR}/private/ca.key" ]; then
            info "Генерация корневого ключа и сертификата УЦ..."
            openssl genrsa -aes256 -passout "pass:${CA_PASS}" -out "${CA_DIR}/private/ca.key" 4096
            chmod 400 "${CA_DIR}/private/ca.key"
            openssl req -config "${CA_DIR}/openssl.cnf" -key "${CA_DIR}/private/ca.key" -passin "pass:${CA_PASS}" \
                -new -x509 -days "$CA_DAYS" -sha256 -extensions v3_ca \
                -subj "/C=RU/ST=Moscow/L=Moscow/O=AU-TEAM/CN=AU-TEAM Root CA" \
                -out "${CA_DIR}/ca.crt"
            chmod 444 "${CA_DIR}/ca.crt"
            hist "openssl genrsa -aes256 -out ${CA_DIR}/private/ca.key 4096"
            hist "openssl req -x509 -new -key ${CA_DIR}/private/ca.key -days $CA_DAYS -out ${CA_DIR}/ca.crt"
        else
            info "Корневой УЦ уже существует (${CA_DIR}/ca.crt)."
        fi

        local srv
        for srv in web docker; do
            info "Выпуск и подпись сертификата для ${srv}.${DOMAIN}..."
            cat > "${CA_DIR}/${srv}_ext.cnf" <<EOF
basicConstraints = CA:FALSE
nsCertType = server
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer:always
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:${srv}.${DOMAIN},DNS:${srv}
EOF
            openssl genrsa -out "${CA_DIR}/private/${srv}.key" 2048
            chmod 400 "${CA_DIR}/private/${srv}.key"
            openssl req -new -key "${CA_DIR}/private/${srv}.key" \
                -subj "/C=RU/ST=Moscow/L=Moscow/O=AU-TEAM/CN=${srv}.${DOMAIN}" \
                -out "${CA_DIR}/csr/${srv}.csr"
            openssl ca -batch -config "${CA_DIR}/openssl.cnf" -passin "pass:${CA_PASS}" \
                -extfile "${CA_DIR}/${srv}_ext.cnf" \
                -in "${CA_DIR}/csr/${srv}.csr" -out "${CA_DIR}/certs/${srv}.crt"
            command cp -f "${CA_DIR}/certs/${srv}.crt" "${CA_DIR}/${srv}.crt"
            command cp -f "${CA_DIR}/private/${srv}.key" "${CA_DIR}/${srv}.key"
            chmod 444 "${CA_DIR}/${srv}.crt"
            chmod 400 "${CA_DIR}/${srv}.key"
            hist "openssl req -new -key ${CA_DIR}/${srv}.key -out ${CA_DIR}/csr/${srv}.csr"
            hist "openssl ca -config ${CA_DIR}/openssl.cnf -in ${CA_DIR}/csr/${srv}.csr -out ${CA_DIR}/${srv}.crt"
        done

        # Добавляем корневой CA в доверенные на самом HQ-SRV
        mkdir -p /etc/pki/ca-trust/source/anchors /usr/local/share/ca-certificates
        command cp -f "${CA_DIR}/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-ca.crt 2>/dev/null || true
        command cp -f "${CA_DIR}/ca.crt" /usr/local/share/ca-certificates/au-team-ca.crt 2>/dev/null || true
        update-ca-trust 2>/dev/null || update-ca-certificates 2>/dev/null || true

        if openssl verify -CAfile "${CA_DIR}/ca.crt" "${CA_DIR}/web.crt" >/dev/null 2>&1 && \
           openssl verify -CAfile "${CA_DIR}/ca.crt" "${CA_DIR}/docker.crt" >/dev/null 2>&1; then
            log "Сертификаты web.${DOMAIN} и docker.${DOMAIN} успешно подписаны и проверены!"
        else
            err "Ошибка проверки цепочки сертификатов!"
            return 1
        fi

        # Опциональная автоотправка сертификатов на ISP по SSH
        if [ "$(ask_yn "Отправить выпущенные сертификаты на ISP по SSH прямо сейчас? (д/н)" "д")" = "y" ]; then
            ISP_EXT_IP=$(ask_ip "IP адрес ISP (доступный с HQ-SRV, напр. 172.16.1.1)" "$ISP_EXT_IP")
            USER_ISP=$(ask "SSH-пользователь на ISP" "$USER_ISP")
            SSH_PORT_ISP=$(ask_port "SSH-порт на ISP" "$SSH_PORT_ISP")
            ANSIBLE_SSH_PASS=$(ask_secret "SSH-пароль пользователя $USER_ISP на ISP" "$ANSIBLE_SSH_PASS")
            if remote_copy_to "$ISP_EXT_IP" "$SSH_PORT_ISP" "$USER_ISP" "$ANSIBLE_SSH_PASS" "${CA_DIR}/web.crt" "/tmp/web.crt" && \
               remote_copy_to "$ISP_EXT_IP" "$SSH_PORT_ISP" "$USER_ISP" "$ANSIBLE_SSH_PASS" "${CA_DIR}/web.key" "/tmp/web.key" && \
               remote_copy_to "$ISP_EXT_IP" "$SSH_PORT_ISP" "$USER_ISP" "$ANSIBLE_SSH_PASS" "${CA_DIR}/docker.crt" "/tmp/docker.crt" && \
               remote_copy_to "$ISP_EXT_IP" "$SSH_PORT_ISP" "$USER_ISP" "$ANSIBLE_SSH_PASS" "${CA_DIR}/docker.key" "/tmp/docker.key" && \
               remote_copy_to "$ISP_EXT_IP" "$SSH_PORT_ISP" "$USER_ISP" "$ANSIBLE_SSH_PASS" "${CA_DIR}/ca.crt" "/tmp/au-team-ca.crt"; then
                remote_exec "$ISP_EXT_IP" "$SSH_PORT_ISP" "$USER_ISP" "$ANSIBLE_SSH_PASS" \
                    "sudo mkdir -p /etc/nginx/ssl && sudo mv -f /tmp/web.crt /tmp/web.key /tmp/docker.crt /tmp/docker.key /tmp/au-team-ca.crt /etc/nginx/ssl/ && sudo chmod 600 /etc/nginx/ssl/*.key && sudo chmod 644 /etc/nginx/ssl/*.crt" || true
                log "Сертификаты скопированы на ISP в /etc/nginx/ssl/."
                hist "scp ${CA_DIR}/{web,docker}.{crt,key} ${USER_ISP}@${ISP_EXT_IP}:/etc/nginx/ssl/"
            else
                warn "Не удалось скопировать по SSH — скрипт на ISP сам заберёт их при запуске."
            fi
        fi
        return 0
    }

    # =========================================================================
    # ЗАДАНИЕ 5 (HQ-SRV): Мониторинг atop
    # =========================================================================
    task5_atop_hq_srv() {
        set_ctx "HQ-SRV:TASK5-ATOP"
        if systemctl is-active --quiet atop 2>/dev/null && \
           ps -C atop -o args= 2>/dev/null | grep -qE '(^|[[:space:]])5($|[[:space:]])'; then
            log "[SKIP] Служба atop уже активна с интервалом 5 сек."
            return 0
        fi
        apt_install atop || { err "Не удалось установить atop"; return 1; }

        local atop_bin
        atop_bin="$(type -P atop 2>/dev/null || echo /usr/bin/atop)"
        mkdir -p /var/log/atop

        for f in /etc/sysconfig/atop /etc/default/atop; do
            if [ -f "$f" ]; then
                grep -Eq '^LOGINTERVAL=' "$f" && sed -i -E 's/^LOGINTERVAL=.*/LOGINTERVAL=5/' "$f" || echo "LOGINTERVAL=5" >> "$f"
                grep -Eq '^INTERVAL=' "$f" && sed -i -E 's/^INTERVAL=.*/INTERVAL=5/' "$f" || echo "INTERVAL=5" >> "$f"
            fi
        done

        mkdir -p /etc/systemd/system/atop.service.d
        cat > /etc/systemd/system/atop.service.d/override.conf <<EOF
[Service]
ExecStart=
ExecStart=${atop_bin} -w /var/log/atop/atop.log 5
Restart=always
EOF
        systemctl daemon-reload
        systemctl enable --now atop
        systemctl restart atop
        hist "systemctl enable --now atop"
        sleep 2

        if systemctl is-active --quiet atop && ps -C atop -o args= | grep -qE '(^|[[:space:]])5($|[[:space:]])'; then
            log "Служба atop активна, интервал записи = 5 сек."
            return 0
        else
            err "Служба atop не запустилась с интервалом 5 сек."
            return 1
        fi
    }

    # =========================================================================
    # ЗАДАНИЕ 6 (HQ-SRV): Сетевой сервер печати CUPS + виртуальный PDF-принтер
    # =========================================================================
    task6_cups_hq_srv() {
        set_ctx "HQ-SRV:TASK6-CUPS"
        if systemctl is-active --quiet cups 2>/dev/null && \
           ss -tln 2>/dev/null | grep -Eq '[:.]631[[:space:]]' && \
           lpstat -p "$CUPS_PRINTER_NAME" 2>/dev/null | grep -q "$CUPS_PRINTER_NAME"; then
            log "[SKIP] Сервер печати CUPS (порт 631) и принтер ${CUPS_PRINTER_NAME} уже настроены."
            return 0
        fi
        apt_install cups cups-pdf || apt_install cups || { err "Не удалось установить cups"; return 1; }

        local cups_cfg="/etc/cups/cupsd.conf"
        if [ -f "$cups_cfg" ]; then
            command cp -f "$cups_cfg" "${cups_cfg}.bak"
            sed -i -E 's/^[[:space:]]*Listen[[:space:]]+localhost:631/Listen 0.0.0.0:631/' "$cups_cfg"
            grep -Eq '^[[:space:]]*(Listen|Port)[[:space:]]+.*631' "$cups_cfg" || sed -i '1i Listen 0.0.0.0:631' "$cups_cfg"
            sed -i -E 's/^[[:space:]]*Browsing[[:space:]]+.*/Browsing Yes/' "$cups_cfg"
            sed -i -E 's/^[[:space:]]*DefaultAuthType[[:space:]]+.*/DefaultAuthType Basic/' "$cups_cfg"

            python3 - "$cups_cfg" <<'PYEOF'
import re, sys
p = sys.argv[1]
txt = open(p, 'r', encoding='utf-8', errors='replace').read()
def allow_all(m):
    blk = m.group(0)
    if 'Allow all' not in blk:
        blk = re.sub(r'(Order\s+allow,deny)', r'\1\n  Allow all', blk)
    return blk
txt = re.sub(r'<Location\s+/(?:admin|admin/conf|admin/log)?\s*>.*?</Location>', allow_all, txt, flags=re.S)
if 'ServerAlias *' not in txt:
    txt = 'ServerAlias *\n' + txt
open(p, 'w', encoding='utf-8').write(txt)
PYEOF
            hist "nano /etc/cups/cupsd.conf"
        fi

        getent group lpadmin >/dev/null 2>&1 || groupadd lpadmin
        usermod -aG lpadmin root 2>/dev/null || true
        id "$USER_HQ_SRV" >/dev/null 2>&1 && usermod -aG lpadmin "$USER_HQ_SRV" 2>/dev/null || true

        systemctl enable --now cups
        systemctl restart cups
        hist "systemctl enable --now cups"
        sleep 2

        local pdf_uri
        pdf_uri="$(lpinfo -v 2>/dev/null | awk '/cups-pdf:/{print $2; exit}' || true)"
        [ -z "$pdf_uri" ] && pdf_uri="cups-pdf:/"

        local ppd_file
        ppd_file="$(find /usr/share/cups/model /usr/share/ppd -type f -iname '*CUPS-PDF*' 2>/dev/null | head -n 1 || true)"

        if [ -n "$ppd_file" ]; then
            lpadmin -p "$CUPS_PRINTER_NAME" -E -v "$pdf_uri" -P "$ppd_file" -o printer-is-shared=true
        else
            lpadmin -p "$CUPS_PRINTER_NAME" -E -v "$pdf_uri" -m everywhere -o printer-is-shared=true 2>/dev/null || \
            lpadmin -p "$CUPS_PRINTER_NAME" -E -v "$pdf_uri" -o printer-is-shared=true
        fi
        lpadmin -d "$CUPS_PRINTER_NAME" 2>/dev/null || true
        cupsenable "$CUPS_PRINTER_NAME" 2>/dev/null || true
        cupsaccept "$CUPS_PRINTER_NAME" 2>/dev/null || true
        hist "lpadmin -p $CUPS_PRINTER_NAME -E -v $pdf_uri -o printer-is-shared=true"

        if systemctl is-active --quiet cups && ss -tln 2>/dev/null | grep -Eq '[:.]631[[:space:]]' && lpstat -p "$CUPS_PRINTER_NAME" >/dev/null 2>&1; then
            log "CUPS активен на :631, сетевой PDF-принтер '$CUPS_PRINTER_NAME' опубликован!"
            lpstat -p "$CUPS_PRINTER_NAME" -v
            return 0
        else
            err "Ошибка настройки CUPS или принтера $CUPS_PRINTER_NAME"
            return 1
        fi
    }

    # =========================================================================
    # ЗАДАНИЕ 7 (BR-SRV): Сбор информации о системах через Ansible -> /etc/ansible/PC-INFO
    # =========================================================================
    task7_ansible_inventory_br_srv() {
        set_ctx "BR-SRV:TASK7-ANSIBLE"
        if [ -d "${ANSIBLE_DIR}/PC-INFO" ] && [ "$(find "${ANSIBLE_DIR}/PC-INFO" -maxdepth 1 -type f 2>/dev/null | wc -l)" -ge 2 ]; then
            log "[SKIP] Инвентарная информация Ansible уже собрана в ${ANSIBLE_DIR}/PC-INFO/."
            ls -la "${ANSIBLE_DIR}/PC-INFO/"
            return 0
        fi
        apt_install ansible openssh-clients >/dev/null 2>&1 || true

        ANSIBLE_DIR=$(ask "Каталог Ansible" "$ANSIBLE_DIR")
        if [ ! -f "${ANSIBLE_DIR}/hosts" ]; then
            err "Файл ${ANSIBLE_DIR}/hosts не найден! Сначала выполните настройку Ansible из Модуля 2."
            return 1
        fi

        local out_dir="${ANSIBLE_DIR}/PC-INFO"
        mkdir -p "$out_dir"

        local iso_pb=""
        if mountpoint -q "$ISO_MOUNT" || mount_iso_source "$ISO_DEV" 2>/dev/null; then
            iso_pb="$(find "$ISO_MOUNT" -maxdepth 5 -type f \( -iname '*pc*info*.yml' -o -iname '*pc*info*.yaml' -o -iname '*inventory*.yml' \) 2>/dev/null | head -n 1 || true)"
        fi

        local pb_file="${ANSIBLE_DIR}/pc_info.yml"
        if [ -n "$iso_pb" ]; then
            info "Найден готовый плейбук в ISO: $iso_pb"
            command cp -f "$iso_pb" "$pb_file"
            sed -i "s|/etc/ansible/PC-INFO|${out_dir}|g" "$pb_file"
        else
            cat > "$pb_file" <<EOF
---
- name: Collect PC hardware and OS inventory
  hosts: servers:clients
  gather_facts: yes
  tasks:
    - name: Ensure PC-INFO directory exists on controller
      ansible.builtin.file:
        path: "${out_dir}"
        state: directory
        mode: '0755'
      delegate_to: localhost
      run_once: true

    - name: Gather disk total size in GB
      ansible.builtin.set_fact:
        total_disk_gb: "{{ (ansible_devices.values() | rejectattr('partitions', 'undefined') | map(attribute='size') | list | join(', ')) }}"

    - name: Write PC-INFO report file per host
      ansible.builtin.copy:
        dest: "${out_dir}/{{ inventory_hostname }}.yml"
        mode: '0644'
        content: |
          hostname: "{{ ansible_fqdn | default(inventory_hostname) }}"
          short_name: "{{ inventory_hostname }}"
          os_distribution: "{{ ansible_distribution }} {{ ansible_distribution_version }}"
          kernel: "{{ ansible_kernel }}"
          architecture: "{{ ansible_architecture }}"
          cpu_model: "{{ ansible_processor[2] | default(ansible_processor[-1] | default('unknown')) }}"
          cpu_cores: "{{ ansible_processor_vcpus | default(ansible_processor_count) }}"
          ram_total_mb: "{{ ansible_memtotal_mb }}"
          ip_addresses: "{{ ansible_all_ipv4_addresses | join(', ') }}"
          default_ipv4: "{{ ansible_default_ipv4.address | default('N/A') }}"
          mac_address: "{{ ansible_default_ipv4.macaddress | default('N/A') }}"
          disks: "{{ total_disk_gb }}"
      delegate_to: localhost
EOF
        fi

        hist "nano $pb_file"
        if (cd "$ANSIBLE_DIR" && ansible-playbook -i hosts "$pb_file"); then
            hist "cd $ANSIBLE_DIR && ansible-playbook pc_info.yml"
            log "Файлы инвентаризации успешно созданы в ${out_dir}:"
            ls -la "$out_dir"
            head -n 30 "${out_dir}/"*.yml 2>/dev/null || true
            return 0
        else
            err "Ошибка выполнения ansible-playbook $pb_file"
            return 1
        fi
    }

    # =========================================================================
    # ЗАДАНИЕ 8 (HQ-SRV): Защита SSH от брутфорса через fail2ban
    # =========================================================================
    task8_fail2ban_hq_srv() {
        set_ctx "HQ-SRV:TASK8-FAIL2BAN"
        local ssh_p
        ssh_p="$(detect_local_ssh_port)"
        if systemctl is-active --quiet fail2ban 2>/dev/null && \
           fail2ban-client status sshd >/dev/null 2>&1; then
            log "[SKIP] Fail2ban уже активен и защищает jail sshd (порт ${ssh_p})."
            fail2ban-client status sshd
            return 0
        fi
        apt_install fail2ban || { err "Не удалось установить fail2ban"; return 1; }

        local sshd_cfg="/etc/openssh/sshd_config"; [ -f "$sshd_cfg" ] || sshd_cfg="/etc/ssh/sshd_config"
        if [ -f "$sshd_cfg" ]; then
            sed -i -E 's/^[[:space:]]*MaxAuthTries[[:space:]]+.*/MaxAuthTries 6/' "$sshd_cfg"
            systemctl restart sshd 2>/dev/null || systemctl restart ssh 2>/dev/null || true
        fi

        mkdir -p /etc/fail2ban/jail.d
        local log_backend="systemd"
        [ -f /var/log/auth.log ] && log_backend="auto"

        cat > /etc/fail2ban/jail.d/sshd.local <<EOF
[DEFAULT]
ignoreip = 127.0.0.1/8 ::1 ${BR_SRV_IP}

[sshd]
enabled = true
port = ${ssh_p}
filter = sshd
backend = ${log_backend}
maxretry = 3
findtime = 60
bantime = 600
action = iptables-multiport[name=sshd, port="${ssh_p}", protocol=tcp]
EOF
        hist "nano /etc/fail2ban/jail.d/sshd.local"

        systemctl enable --now fail2ban
        systemctl restart fail2ban
        hist "systemctl enable --now fail2ban"
        sleep 2

        if systemctl is-active --quiet fail2ban && fail2ban-client status sshd >/dev/null 2>&1; then
            log "Fail2ban активен и защищает SSH (порт ${ssh_p}, maxretry=3, bantime=600s)!"
            fail2ban-client status sshd
            hist "fail2ban-client status sshd"
            return 0
        else
            err "Fail2ban jail sshd не запустился"
            journalctl -u fail2ban -n 15 --no-pager 2>/dev/null || true
            return 1
        fi
    }

    # =========================================================================
    # ЗАДАНИЕ 9: Кибер Бэкап (HQ-SRV: Сервер+Агент, HQ-CLI: Узел хранения+Агент)
    # =========================================================================
    scan_cyberbackup_local() {
        local dir="$1"
        find "$dir" -maxdepth 6 -type f \( \
            -iname '*CyberBackup*' -o -iname '*Cyber_Backup*' -o -iname '*Acronis*' -o \
            -iname '*Backup*Linux*.bin' -o -iname '*Backup*Linux*.run' -o -iname '*Backup*Linux*.sh' -o \
            -iname '*Backup*Linux*.x86_64' -o -iname '*Backup*.tar*' -o -iname '*Backup*.zip' -o \
            -iname '*Backup*.rpm' -o -iname '*Backup*.iso' \
        \) 2>/dev/null | head -n 1 || true
    }

    resolve_cb_component_ids() {
        local inst_bin="$1" role="$2"
        local help_out=""
        help_out="$("$inst_bin" --help 2>&1 || true)"

        local id_srv="" id_agt="" id_sn="" id_cmd=""
        id_srv="$(grep -oE 'BackupAndRecoveryServer|ManagementServer' <<< "$help_out" | head -n 1 || true)"
        id_agt="$(grep -oE 'BackupAndRecoveryAgent|AgentForLinux' <<< "$help_out" | head -n 1 || true)"
        id_sn="$(grep -oE 'StorageNode' <<< "$help_out" | head -n 1 || true)"
        id_cmd="$(grep -oE 'CommandLineTool' <<< "$help_out" | head -n 1 || true)"

        [ -z "$id_srv" ] && id_srv="BackupAndRecoveryServer"
        [ -z "$id_agt" ] && id_agt="BackupAndRecoveryAgent"
        [ -z "$id_sn" ]  && id_sn="StorageNode"
        [ -z "$id_cmd" ] && id_cmd="CommandLineTool"

        if [ "$role" = "HQ-SRV" ]; then
            echo "${id_srv},${id_agt},${id_cmd}"
        else
            echo "${id_sn},${id_agt}"
        fi
    }

    configure_cyberbackup_web_console() {
        local prev_ctx="$LOG_CTX"
        set_ctx "HQ-SRV:CB-WEB-AUTO"

        info "Ожидание запуска веб-консоли Кибер Бэкапа на 127.0.0.1:9877..."
        local w=0 web_ready=0
        while [ "$w" -lt 45 ]; do
            if ss -tln 2>/dev/null | grep -Eq '[:.]9877[[:space:]]'; then
                web_ready=1; break
            fi
            sleep 2; w=$((w + 2))
        done

        if [ "$web_ready" -eq 0 ]; then
            warn "Порт 9877 не открылся за 45 сек — проверяю службу acronis_mms..."
            systemctl restart acronis_mms 2>/dev/null || true
            sleep 5
            ss -tln 2>/dev/null | grep -Eq '[:.]9877[[:space:]]' && web_ready=1
        fi

        if [ "$web_ready" -eq 0 ]; then
            err "Веб-сервер Кибер Бэкапа (:9877) не отвечает."
            print_cyberbackup_web_guide
            set_ctx "$prev_ctx"; return 1
        fi

        local root_cb_pass
        root_cb_pass=$(ask_secret "Пароль локального root на HQ-SRV (для входа в веб-консоль :9877)" "P@ssw0rd")
        CB_ADMIN_USER=$(ask "Имя администратора подразделения irpo" "$CB_ADMIN_USER")
        CB_ADMIN_PASS=$(ask_secret "Пароль администратора $CB_ADMIN_USER" "$CB_ADMIN_PASS")
        CB_VAULT_NAME=$(ask "Имя хранилища резервных копий" "$CB_VAULT_NAME")
        CB_BACKUP_DIR=$(ask "Каталог хранилища на HQ-CLI" "$CB_BACKUP_DIR")

        info "Автонастройка Кибер Бэкапа (аналог действий в веб-интерфейсе :9877)..."
        python3 - "$HQ_SRV_IP" "$HQ_CLI_IP" "$DOMAIN" "$root_cb_pass" "$CB_ADMIN_USER" "$CB_ADMIN_PASS" "$CB_VAULT_NAME" "$CB_BACKUP_DIR" <<'PYEOF'
import json, ssl, sys, time, urllib.parse, urllib.request

hq_srv_ip, hq_cli_ip, domain, root_pass, irpo_user, irpo_pass, vault_name, backup_dir = sys.argv[1:9]

ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE

cj = urllib.request.HTTPCookieProcessor()
opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ctx), cj)

BASE = "https://127.0.0.1:9877"

def req(method, path, data=None, headers=None, is_form=False):
    url = BASE + path
    hdrs = {"Accept": "application/json"}
    if headers:
        hdrs.update(headers)
    body = None
    if data is not None:
        if is_form:
            body = urllib.parse.urlencode(data).encode("utf-8")
            hdrs["Content-Type"] = "application/x-www-form-urlencoded"
        elif isinstance(data, (dict, list)):
            body = json.dumps(data).encode("utf-8")
            hdrs["Content-Type"] = "application/json"
        else:
            body = data.encode("utf-8")
    r = urllib.request.Request(url, data=body, headers=hdrs, method=method)
    try:
        with opener.open(r, timeout=20) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            try:
                return resp.status, json.loads(raw) if raw else {}
            except Exception:
                return resp.status, raw
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        try:
            return e.code, json.loads(raw) if raw else {}
        except Exception:
            return e.code, raw
    except Exception as e:
        return 0, str(e)

# 1. Аутентификация в веб-консоли :9877
token = None
for login_user, login_pw in [("root", root_pass), (irpo_user, irpo_pass)]:
    st, res = req("POST", "/api/2/idp/token", {
        "grant_type": "password",
        "username": login_user,
        "password": login_pw
    }, is_form=True)
    if st in (200, 201) and isinstance(res, dict) and res.get("access_token"):
        token = res["access_token"]
        print(f"[CB-API] Успешный вход под {login_user} (OIDC token)")
        break
    st2, res2 = req("POST", "/api/1/login", {"username": login_user, "password": login_pw})
    if st2 in (200, 201, 204):
        print(f"[CB-API] Успешный вход под {login_user} (session cookie)")
        token = "cookie"
        break

if not token:
    print("[CB-API] WARN: Не удалось авторизоваться через API :9877 (проверьте пароль root).")
    sys.exit(2)

auth_hdr = {"Authorization": f"Bearer {token}"} if token != "cookie" else {}

req("POST", "/api/2/eula/accept", {}, headers=auth_hdr)
req("PUT", "/api/1/eula", {"accepted": True}, headers=auth_hdr)

# 2. Поиск зарегистрированных агентов и узлов хранения
st_ag, agents = req("GET", "/api/ams/agents", headers=auth_hdr)
st_sn, snodes = req("GET", "/api/ams/storage_nodes", headers=auth_hdr)

hq_srv_agent_id = None
hq_cli_sn_id = None
hq_cli_host = f"hq-cli.{domain}"

if isinstance(agents, dict):
    items = agents.get("items") or agents.get("agents") or []
    for a in items:
        h = str(a.get("hostname") or a.get("name") or "").lower()
        if "hq-srv" in h:
            hq_srv_agent_id = a.get("id") or a.get("agent_id")
        if "hq-cli" in h:
            hq_cli_host = a.get("hostname") or hq_cli_host

if isinstance(snodes, dict):
    items = snodes.get("items") or snodes.get("storage_nodes") or []
    for s in items:
        h = str(s.get("hostname") or s.get("name") or s.get("address") or "").lower()
        if "hq-cli" in h or hq_cli_ip in h:
            hq_cli_sn_id = s.get("id")
            hq_cli_host = s.get("hostname") or hq_cli_host

print(f"[CB-API] HQ-SRV agent_id={hq_srv_agent_id}, HQ-CLI storage_node_id={hq_cli_sn_id} ({hq_cli_host})")

# 3. Создание управляемого хранилища Backup на узле хранения hq-cli (/backup/)
vault_uri = f"bsp://{hq_cli_host}/{vault_name}"
vault_id = None

st_v, vaults = req("GET", "/api/ams/vaults", headers=auth_hdr)
if isinstance(vaults, dict):
    for v in (vaults.get("items") or vaults.get("vaults") or []):
        if str(v.get("name", "")).lower() == vault_name.lower() or vault_name.lower() in str(v.get("uri", "")).lower():
            vault_id = v.get("id")
            vault_uri = v.get("uri") or vault_uri
            print(f"[CB-API] Хранилище '{vault_name}' уже существует (id={vault_id}, uri={vault_uri})")
            break

if not vault_id:
    vault_payload = {
        "name": vault_name,
        "type": "asn",
        "uri": vault_uri,
        "path": backup_dir + "/",
        "storage_node_id": hq_cli_sn_id,
        "credentials": {"username": "root", "password": root_pass}
    }
    st_cv, res_cv = req("POST", "/api/ams/vaults", vault_payload, headers=auth_hdr)
    if st_cv in (200, 201, 202) and isinstance(res_cv, dict):
        vault_id = res_cv.get("id")
        vault_uri = res_cv.get("uri") or vault_uri
        print(f"[CB-API] Создано хранилище '{vault_name}' -> {vault_uri} (id={vault_id})")
    else:
        print(f"[CB-API] Ответ создания хранилища ({st_cv}): {res_cv}")

# 4. Создание плана защиты '/etc_backup hq-srv' для каталога /etc/
plan_name = "/etc_backup hq-srv"
plan_id = None
st_p, plans = req("GET", "/api/ams/plans", headers=auth_hdr)
if isinstance(plans, dict):
    for p in (plans.get("items") or plans.get("plans") or []):
        if p.get("name") == plan_name:
            plan_id = p.get("id")
            print(f"[CB-API] План защиты '{plan_name}' уже существует (id={plan_id})")
            break

if not plan_id:
    plan_payload = {
        "name": plan_name,
        "enabled": True,
        "agents": [hq_srv_agent_id] if hq_srv_agent_id else [],
        "backup": {
            "enabled": True,
            "source": {
                "type": "files",
                "include": ["/etc/"]
            },
            "destination": {
                "vault_id": vault_id,
                "uri": vault_uri,
                "archive_name": "etc_backup_hq_srv"
            },
            "schedule": {
                "type": "weekly",
                "days": ["mon", "tue", "wed", "thu", "fri"],
                "time": "23:00"
            },
            "retention": {
                "enabled": True,
                "rules": [
                    {"period": "weekly", "keep": 4},
                    {"period": "daily", "keep": 7}
                ]
            }
        }
    }
    st_cp, res_cp = req("POST", "/api/ams/plans", plan_payload, headers=auth_hdr)
    if st_cp in (200, 201, 202) and isinstance(res_cp, dict):
        plan_id = res_cp.get("id")
        print(f"[CB-API] Создан план защиты '{plan_name}' (id={plan_id})")
    else:
        print(f"[CB-API] Ответ создания плана ({st_cp}): {res_cp}")

# 5. Принудительный запуск резервного копирования сейчас
if plan_id:
    st_run, res_run = req("POST", f"/api/ams/plans/{plan_id}/run", {}, headers=auth_hdr)
    print(f"[CB-API] Запуск плана '{plan_name}' (HTTP {st_run})...")
    for _ in range(25):
        time.sleep(3)
        st_a, archs = req("GET", "/api/ams/archives", headers=auth_hdr)
        if isinstance(archs, dict) and len(archs.get("items") or archs.get("archives") or []) > 0:
            print("[CB-API] Архив резервной копии подтверждён в хранилище!")
            sys.exit(0)
sys.exit(0)
PYEOF
        local py_rc=$?

        # Фоллбэк через acrocmd
        if command -v acrocmd >/dev/null 2>&1; then
            if ! ls "${CB_BACKUP_DIR}"/*.tib* >/dev/null 2>&1; then
                info "Проверяю/создаю хранилище и бэкап /etc через CLI acrocmd..."
                acrocmd create vault --name="$CB_VAULT_NAME" --loc="bsp://hq-cli.${DOMAIN}/${CB_VAULT_NAME}" --path="${CB_BACKUP_DIR}/" >/dev/null 2>&1 || true
                acrocmd backup file --include=/etc/ --loc="bsp://hq-cli.${DOMAIN}/${CB_VAULT_NAME}" --arc="etc_backup_hq_srv" >/dev/null 2>&1 || true
                hist "acrocmd backup file --include=/etc/ --loc=bsp://hq-cli.${DOMAIN}/${CB_VAULT_NAME}"
            fi
        fi

        # Всегда выводим подробную подсказку по веб-интерфейсу Кибер Бэкапа (п.7)
        print_cyberbackup_web_guide

        set_ctx "$prev_ctx"
        return "$py_rc"
    }

    run_cyberbackup_auto() {
        local role="$1"
        set_ctx "${role}:TASK9-CYBERBACKUP"

        if [ "$role" = "HQ-SRV" ] && ss -tln 2>/dev/null | grep -Eq '[:.]9877[[:space:]]'; then
            log "[SKIP] Сервер Кибер Бэкап уже установлен и слушает :9877."
            if [ "$(ask_yn "Запустить автонастройку хранилища и плана /etc_backup hq-srv в веб-консоли :9877? (д/н)" "д")" = "y" ]; then
                configure_cyberbackup_web_console || true
            else
                print_cyberbackup_web_guide
            fi
            return 0
        fi
        if [ "$role" = "HQ-CLI" ] && ps aux 2>/dev/null | grep -qiE 'acronis|cyber.*storage|mms'; then
            log "[SKIP] Агент / Узел хранения Кибер Бэкап уже установлен и запущен на HQ-CLI."
            return 0
        fi

        # Подготовка рабочей папки на разделе с максимальным свободным местом
        local work_base="/var/tmp/cb_work"
        local free_root free_raid=0
        free_root="$(df -Pk /var/tmp | awk 'NR==2{print $4}')"
        if mountpoint -q /raid 2>/dev/null; then
            free_raid="$(df -Pk /raid | awk 'NR==2{print $4}')"
        fi
        if [ "${free_raid:-0}" -gt "${free_root:-0}" ]; then
            work_base="/raid/.cb_work"
        fi
        mkdir -p "$work_base"

        if [ "$role" = "HQ-CLI" ]; then
            CB_BACKUP_DIR=$(ask "Каталог для хранения резервных копий на HQ-CLI" "$CB_BACKUP_DIR")
            mkdir -p "$CB_BACKUP_DIR"
            chmod 777 "$CB_BACKUP_DIR"
            hist "mkdir -p $CB_BACKUP_DIR && chmod 777 $CB_BACKUP_DIR"
        fi

        local found_pkg=""
        info "Этап 1/4: Автоматический поиск дистрибутива Кибер Бэкап на локальных дисках и ISO..."

        local search_dirs=("/root" "/tmp" "/var/tmp" "/mnt" "/opt" "/home" "$ISO_MOUNT")
        [ -d /raid ] && search_dirs+=("/raid")
        local d
        for d in "${search_dirs[@]}"; do
            [ -d "$d" ] || continue
            found_pkg="$(scan_cyberbackup_local "$d")"
            [ -n "$found_pkg" ] && break
        done

        if [ -z "$found_pkg" ]; then
            local dev_cand
            for dev_cand in /dev/sr* /dev/sd* /dev/vd* /dev/nvme*; do
                [ -b "$dev_cand" ] || continue
                lsblk -no MOUNTPOINT "$dev_cand" 2>/dev/null | grep -qE '^/$|^/boot' && continue
                local tmp_mnt="/mnt/cb_probe_$$"
                mkdir -p "$tmp_mnt"
                if mount -o ro "$dev_cand" "$tmp_mnt" 2>/dev/null; then
                    found_pkg="$(scan_cyberbackup_local "$tmp_mnt")"
                    if [ -n "$found_pkg" ]; then
                        info "Найден дистрибутив на устройстве $dev_cand: $(basename "$found_pkg")"
                        command cp -f "$found_pkg" "${work_base}/$(basename "$found_pkg")"
                        found_pkg="${work_base}/$(basename "$found_pkg")"
                        umount "$tmp_mnt" 2>/dev/null || true
                        rmdir "$tmp_mnt" 2>/dev/null || true
                        break
                    fi
                    umount "$tmp_mnt" 2>/dev/null || true
                fi
                rmdir "$tmp_mnt" 2>/dev/null || true
            done
        fi

        if [ -z "$found_pkg" ]; then
            local iso_f
            while read -r iso_f; do
                [ -f "$iso_f" ] || continue
                local tmp_imnt="/mnt/cb_iso_$$"
                mkdir -p "$tmp_imnt"
                if mount -o loop,ro "$iso_f" "$tmp_imnt" 2>/dev/null; then
                    found_pkg="$(scan_cyberbackup_local "$tmp_imnt")"
                    if [ -n "$found_pkg" ]; then
                        info "Найден дистрибутив внутри образа $iso_f: $(basename "$found_pkg")"
                        command cp -f "$found_pkg" "${work_base}/$(basename "$found_pkg")"
                        found_pkg="${work_base}/$(basename "$found_pkg")"
                        umount "$tmp_imnt" 2>/dev/null || true
                        rmdir "$tmp_imnt" 2>/dev/null || true
                        break
                    fi
                    umount "$tmp_imnt" 2>/dev/null || true
                fi
                rmdir "$tmp_imnt" 2>/dev/null || true
            done < <(find /root /home /tmp /var/tmp /mnt /opt /raid -maxdepth 4 -type f -iname '*.iso' 2>/dev/null)
        fi

        # Этап 2/4: Поиск по сети с HQ-SRV (если запускаем на HQ-CLI)
        if [ -z "$found_pkg" ] && [ "$role" != "HQ-SRV" ]; then
            info "Этап 2/4: Дистрибутив не найден локально — ищу на HQ-SRV (${HQ_SRV_IP}) по SSH..."
            local rem_file=""
            rem_file="$(remote_exec "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$ANSIBLE_SSH_PASS" \
                "find /root /tmp /var/tmp /mnt /opt /raid -maxdepth 5 -type f \( -iname '*CyberBackup*' -o -iname '*Acronis*' -o -iname '*Backup*Linux*' \) 2>/dev/null | head -n 1" 2>/dev/null || true)"
            if [ -n "$rem_file" ]; then
                info "Найден на HQ-SRV: $rem_file — скачиваю на $role..."
                local bname; bname="$(basename "$rem_file")"
                if remote_copy_from "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$ANSIBLE_SSH_PASS" "$rem_file" "${work_base}/${bname}"; then
                    found_pkg="${work_base}/${bname}"
                fi
            fi
        fi

        # Этап 3/4: Автоматическое скачивание из интернета (если нет ни локально, ни по сети)
        if [ -z "$found_pkg" ]; then
            warn "Этап 3/4: Дистрибутив не найден ни в ISO, ни по сети — пробую скачать из интернета..."
            apt_install curl wget >/dev/null 2>&1 || true
            local dl_url=""
            local -a candidate_urls=(
                "https://dl.cyberprotect.ru/CyberBackup_16_64-bit.x86_64"
                "https://dl.cyberprotect.ru/CyberBackup_15_64-bit.x86_64"
            )
            local u
            for u in "${candidate_urls[@]}"; do
                if curl -fsIL -m 10 "$u" >/dev/null 2>&1; then
                    dl_url="$u"; break
                fi
            done
            if [ -z "$dl_url" ]; then
                dl_url=$(ask "Автоссылка недоступна. Введите прямую URL-ссылку на дистрибутив Кибер Бэкап (или Enter для пропуска)" "")
            fi
            if [ -n "$dl_url" ]; then
                local dl_name; dl_name="$(basename "${dl_url%%\?*}")"
                [ -z "$dl_name" ] && dl_name="CyberBackup_Linux_x86_64.bin"
                info "Скачивание ${dl_url} -> ${work_base}/${dl_name}..."
                if curl -fL --progress-bar "$dl_url" -o "${work_base}/${dl_name}"; then
                    found_pkg="${work_base}/${dl_name}"
                    hist "curl -fL $dl_url -o ${work_base}/${dl_name}"
                else
                    err "Не удалось скачать дистрибутив по ссылке: $dl_url"
                fi
            fi
        fi

        if [ -z "$found_pkg" ] || [ ! -f "$found_pkg" ]; then
            err "Дистрибутив Кибер Бэкап не найден ни одним из способов (ISO / локальные диски / сеть / интернет)."
            print_cyberbackup_web_guide
            return 1
        fi

        # Этап 4/4: Распаковка и автоматическая тихая установка
        info "Этап 4/4: Подготовка и тихая установка из $found_pkg..."
        local ext_dir="${work_base}/unpacked"
        mkdir -p "$ext_dir"
        local inst_bin=""

        case "${found_pkg,,}" in
            *.iso)
                local im="/mnt/cb_pkg_$$"; mkdir -p "$im"
                mount -o loop,ro "$found_pkg" "$im"
                inst_bin="$(find "$im" -maxdepth 4 -type f \( -iname '*.bin' -o -iname '*.run' -o -iname '*.x86_64' -o -iname 'setup*' \) 2>/dev/null | head -n 1 || true)"
                [ -n "$inst_bin" ] && { command cp -f "$inst_bin" "${ext_dir}/installer.bin"; inst_bin="${ext_dir}/installer.bin"; }
                umount "$im" 2>/dev/null || true; rmdir "$im" 2>/dev/null || true
                ;;
            *.tar.gz|*.tgz)
                tar -xzf "$found_pkg" -C "$ext_dir"
                inst_bin="$(find "$ext_dir" -maxdepth 4 -type f \( -iname '*.bin' -o -iname '*.run' -o -iname '*.x86_64' -o -iname 'setup*' -o -iname '*.sh' \) 2>/dev/null | head -n 1 || true)"
                ;;
            *.tar)
                tar -xf "$found_pkg" -C "$ext_dir"
                inst_bin="$(find "$ext_dir" -maxdepth 4 -type f \( -iname '*.bin' -o -iname '*.run' -o -iname '*.x86_64' -o -iname 'setup*' -o -iname '*.sh' \) 2>/dev/null | head -n 1 || true)"
                ;;
            *.zip)
                apt_install unzip >/dev/null 2>&1 || true
                unzip -q -o "$found_pkg" -d "$ext_dir"
                inst_bin="$(find "$ext_dir" -maxdepth 4 -type f \( -iname '*.bin' -o -iname '*.run' -o -iname '*.x86_64' -o -iname 'setup*' -o -iname '*.sh' \) 2>/dev/null | head -n 1 || true)"
                ;;
            *.rpm)
                rpm -Uvh --nodeps "$found_pkg" || true
                inst_bin="RPM_INSTALLED"
                ;;
            *)
                command cp -f "$found_pkg" "${ext_dir}/installer.bin"
                inst_bin="${ext_dir}/installer.bin"
                ;;
        esac

        if [ -z "$inst_bin" ]; then
            err "Внутри дистрибутива не найден исполняемый установщик."
            return 1
        fi

        if [ "$inst_bin" != "RPM_INSTALLED" ]; then
            chmod +x "$inst_bin"
            apt_install gcc make perl kernel-headers-modules-un-def 2>/dev/null || apt_install gcc make perl 2>/dev/null || true

            local comp_ids
            comp_ids="$(resolve_cb_component_ids "$inst_bin" "$role")"
            info "Запуск установщика Кибер Бэкап (компоненты: $comp_ids)..."

            local inst_ok=0
            if [ "$role" = "HQ-SRV" ]; then
                if "$inst_bin" -a -i "$comp_ids" --rain-port=9877 2>&1 | tee "${work_base}/install.log"; then
                    inst_ok=1
                elif "$inst_bin" -a -i "$comp_ids" 2>&1 | tee -a "${work_base}/install.log"; then
                    inst_ok=1
                elif "$inst_bin" -a 2>&1 | tee -a "${work_base}/install.log"; then
                    inst_ok=1
                fi
                hist "${inst_bin} -a -i ${comp_ids}"
            else
                HQ_SRV_IP=$(ask_ip "IP сервера управления Кибер Бэкап (HQ-SRV)" "$HQ_SRV_IP")
                local srv_root_pass
                srv_root_pass=$(ask_secret "Пароль root на HQ-SRV (для регистрации узла хранения)" "P@ssw0rd")
                if "$inst_bin" -a -i "$comp_ids" -C "$HQ_SRV_IP" -g root -w "$srv_root_pass" 2>&1 | tee "${work_base}/install.log"; then
                    inst_ok=1
                elif "$inst_bin" -a -i "$comp_ids" --management-server="$HQ_SRV_IP" --login=root --password="$srv_root_pass" 2>&1 | tee -a "${work_base}/install.log"; then
                    inst_ok=1
                elif "$inst_bin" -a 2>&1 | tee -a "${work_base}/install.log"; then
                    inst_ok=1
                fi
                hist "${inst_bin} -a -i ${comp_ids} -C ${HQ_SRV_IP}"
            fi

            if [ "$inst_ok" -eq 0 ]; then
                err "Установщик завершился с ошибкой. Лог: ${work_base}/install.log"
                tail -n 20 "${work_base}/install.log" 2>/dev/null || true
                return 1
            fi
        fi

        # Если устанавливали на HQ-SRV — сразу выполняем автонастройку веб-консоли :9877 и выводим подсказку
        if [ "$role" = "HQ-SRV" ]; then
            configure_cyberbackup_web_console || true
            if ss -tln 2>/dev/null | grep -Eq '[:.]9877[[:space:]]'; then
                log "Сервер Кибер Бэкап запущен (веб-интерфейс https://hq-srv.${DOMAIN}:9877)."
                return 0
            else
                err "Порт 9877 не слушается после установки!"
                return 1
            fi
        else
            if ps aux | grep -qiE 'acronis|cyber.*storage|mms'; then
                log "Агент и Узел хранения Кибер Бэкап запущены на HQ-CLI (каталог ${CB_BACKUP_DIR})."
                return 0
            else
                err "Службы Кибер Бэкап не обнаружены в процессах HQ-CLI!"
                return 1
            fi
        fi
    }

    # =========================================================================
    # РОЛЬ 1: HQ-SRV (Задания 4, 5, 6, 8, 9)
    # =========================================================================
    setup_hq_srv_mod3() {
        local sub="${1:-0}"
        set_ctx "HQ-SRV"
        local st_ssh="skip" st_ca="skip" st_atop="skip" st_cups="skip" st_f2b="skip" st_cb="skip"

        if [ "$sub" = "0" ] || [ "$sub" = "1" ]; then
            ensure_local_ssh_access "HQ-SRV"; case $? in 0) st_ssh="yes" ;; 1) st_ssh="no" ;; esac
        fi

        if [ "$sub" = "0" ] || [ "$sub" = "2" ]; then
            if [ "$sub" = "2" ] || [ "$(ask_yn "Задание 4: Развернуть локальный УЦ и подписать сертификаты web/docker? (д/н)" "д")" = "y" ]; then
                task4_ca_hq_srv && st_ca="yes" || st_ca="no"
            fi
        fi

        if [ "$sub" = "0" ] || [ "$sub" = "3" ]; then
            if [ "$sub" = "3" ] || [ "$(ask_yn "Задание 5: Настроить мониторинг atop (интервал 5 сек)? (д/н)" "д")" = "y" ]; then
                task5_atop_hq_srv && st_atop="yes" || st_atop="no"
            fi
        fi

        if [ "$sub" = "0" ] || [ "$sub" = "4" ]; then
            if [ "$sub" = "4" ] || [ "$(ask_yn "Задание 6: Настроить сетевой сервер печати CUPS (порт 631 + PDF)? (д/н)" "д")" = "y" ]; then
                task6_cups_hq_srv && st_cups="yes" || st_cups="no"
            fi
        fi

        if [ "$sub" = "0" ] || [ "$sub" = "5" ]; then
            if [ "$sub" = "5" ] || [ "$(ask_yn "Задание 8: Настроить защиту SSH через fail2ban? (д/н)" "д")" = "y" ]; then
                task8_fail2ban_hq_srv && st_f2b="yes" || st_f2b="no"
            fi
        fi

        if [ "$sub" = "0" ] || [ "$sub" = "6" ]; then
            if [ "$sub" = "6" ] || [ "$(ask_yn "Задание 9: Установить и настроить сервер Кибер Бэкап? (д/н)" "д")" = "y" ]; then
                run_cyberbackup_auto "HQ-SRV" && st_cb="yes" || st_cb="no"
            fi
        fi

        flush_clean_history
        print_summary "HQ-SRV" "SSH=${st_ssh}" "CA=${st_ca}" "atop=${st_atop}" "CUPS=${st_cups}" "fail2ban=${st_f2b}" "CyberBackup=${st_cb}"
    }

    # =========================================================================
    # РОЛЬ 2: ISP (Задания 2, 3, 4 — Nginx HTTPS + Basic Auth + HTTP->HTTPS)
    # =========================================================================
    setup_isp_mod3() {
        local sub="${1:-0}"
        set_ctx "ISP"
        local st_ssh="skip" st_https="skip"

        if [ "$sub" = "0" ] || [ "$sub" = "1" ]; then
            ensure_local_ssh_access "ISP"; case $? in 0) st_ssh="yes" ;; 1) st_ssh="no" ;; esac
        fi

        if [ "$sub" = "0" ] || [ "$sub" = "2" ]; then
            set_ctx "ISP:HTTPS"
            if systemctl is-active --quiet httpd2 2>/dev/null; then
                warn "Останавливаю httpd2 на ISP во избежание конфликта с Nginx на портах 80/443."
                systemctl disable --now httpd2 2>/dev/null || true
            fi

            DOMAIN=$(ask_domain "Домен сайтов" "$DOMAIN")
            HQ_RTR_EXT_IP=$(ask_ip "Внешний IP HQ-RTR (для web.${DOMAIN})" "$HQ_RTR_EXT_IP")
            HQ_RTR_DNAT_WEB_PORT=$(ask_port "DNAT-порт веб-сайта на HQ-RTR" "$HQ_RTR_DNAT_WEB_PORT")
            BR_RTR_EXT_IP=$(ask_ip "Внешний IP BR-RTR (для docker.${DOMAIN})" "$BR_RTR_EXT_IP")
            BR_RTR_DNAT_DOCKER_PORT=$(ask_port "DNAT-порт Docker на BR-RTR" "$BR_RTR_DNAT_DOCKER_PORT")
            PROXY_AUTH_USER=$(ask "Логин Basic Auth для web.${DOMAIN}" "$PROXY_AUTH_USER")
            PROXY_AUTH_PASS=$(ask_secret "Пароль Basic Auth для ${PROXY_AUTH_USER}" "$PROXY_AUTH_PASS")

            apt_install nginx openssl apache2-htpasswd >/dev/null 2>&1 || apt_install nginx openssl || { err "Ошибка установки nginx"; return 1; }
            mkdir -p /etc/nginx/ssl /etc/nginx/sites-available.d /etc/nginx/sites-enabled.d

            # Проверяем наличие сертификатов
            if [ ! -s /etc/nginx/ssl/web.crt ] || [ ! -s /etc/nginx/ssl/docker.crt ]; then
                info "Сертификаты в /etc/nginx/ssl не найдены — забираю с HQ-SRV (${HQ_SRV_IP}) по SSH..."
                HQ_SRV_IP=$(ask_ip "IP адрес HQ-SRV" "$HQ_SRV_IP")
                USER_HQ_SRV=$(ask "SSH-пользователь на HQ-SRV" "$USER_HQ_SRV")
                SSH_PORT_HQ_SRV=$(ask_port "SSH-порт на HQ-SRV" "$SSH_PORT_HQ_SRV")
                ANSIBLE_SSH_PASS=$(ask_secret "SSH-пароль пользователя $USER_HQ_SRV на HQ-SRV" "$ANSIBLE_SSH_PASS")

                if remote_copy_from "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$ANSIBLE_SSH_PASS" "${CA_DIR}/web.crt" "/etc/nginx/ssl/web.crt" && \
                   remote_copy_from "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$ANSIBLE_SSH_PASS" "${CA_DIR}/web.key" "/etc/nginx/ssl/web.key" && \
                   remote_copy_from "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$ANSIBLE_SSH_PASS" "${CA_DIR}/docker.crt" "/etc/nginx/ssl/docker.crt" && \
                   remote_copy_from "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$ANSIBLE_SSH_PASS" "${CA_DIR}/docker.key" "/etc/nginx/ssl/docker.key"; then
                    remote_copy_from "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$ANSIBLE_SSH_PASS" "${CA_DIR}/ca.crt" "/etc/nginx/ssl/au-team-ca.crt" 2>/dev/null || true
                    log "Сертификаты успешно загружены с HQ-SRV!"
                    hist "scp ${USER_HQ_SRV}@${HQ_SRV_IP}:${CA_DIR}/{web,docker}.{crt,key} /etc/nginx/ssl/"
                else
                    warn "Не удалось забрать сертификаты с HQ-SRV — генерирую локальные самоподписанные..."
                    openssl req -x509 -nodes -days 825 -newkey rsa:2048 -keyout /etc/nginx/ssl/web.key -out /etc/nginx/ssl/web.crt -subj "/CN=web.${DOMAIN}"
                    openssl req -x509 -nodes -days 825 -newkey rsa:2048 -keyout /etc/nginx/ssl/docker.key -out /etc/nginx/ssl/docker.crt -subj "/CN=docker.${DOMAIN}"
                fi
            fi

            chmod 600 /etc/nginx/ssl/*.key 2>/dev/null || true
            chmod 644 /etc/nginx/ssl/*.crt 2>/dev/null || true

            # Basic Auth (WEB / P@ssw0rd)
            if command -v htpasswd >/dev/null 2>&1; then
                htpasswd -bc /etc/nginx/.htpasswd "$PROXY_AUTH_USER" "$PROXY_AUTH_PASS" >/dev/null 2>&1
            else
                python3 -c 'import crypt, sys; print(sys.argv[1] + ":" + crypt.crypt(sys.argv[2], crypt.mksalt(crypt.METHOD_SHA512)))' "$PROXY_AUTH_USER" "$PROXY_AUTH_PASS" > /etc/nginx/.htpasswd
            fi
            chown root:_nginx /etc/nginx/.htpasswd 2>/dev/null || chown root:nginx /etc/nginx/.htpasswd 2>/dev/null || true
            chmod 640 /etc/nginx/.htpasswd
            hist "htpasswd -c /etc/nginx/.htpasswd $PROXY_AUTH_USER"

            cat > /etc/nginx/sites-available.d/proxy.conf <<EOF
server {
    listen 80;
    server_name web.${DOMAIN} docker.${DOMAIN};
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    server_name web.${DOMAIN};

    ssl_certificate     /etc/nginx/ssl/web.crt;
    ssl_certificate_key /etc/nginx/ssl/web.key;
    ssl_protocols       TLSv1.2 TLSv1.3;

    auth_basic "Restricted Access";
    auth_basic_user_file /etc/nginx/.htpasswd;

    location / {
        proxy_pass http://${HQ_RTR_EXT_IP}:${HQ_RTR_DNAT_WEB_PORT};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}

server {
    listen 443 ssl;
    server_name docker.${DOMAIN};

    ssl_certificate     /etc/nginx/ssl/docker.crt;
    ssl_certificate_key /etc/nginx/ssl/docker.key;
    ssl_protocols       TLSv1.2 TLSv1.3;

    location / {
        proxy_pass http://${BR_RTR_EXT_IP}:${BR_RTR_DNAT_DOCKER_PORT};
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
                systemctl enable --now nginx
                systemctl restart nginx
                hist "nginx -t && systemctl restart nginx"
                sleep 1
                local c_http c_noauth c_auth c_dock
                c_http="$(curl -sk -o /dev/null -w '%{http_code}' -H "Host: web.${DOMAIN}" http://127.0.0.1 || echo 000)"
                c_noauth="$(curl -sk -o /dev/null -w '%{http_code}' -H "Host: web.${DOMAIN}" https://127.0.0.1 || echo 000)"
                c_auth="$(curl -sk -o /dev/null -w '%{http_code}' -u "${PROXY_AUTH_USER}:${PROXY_AUTH_PASS}" -H "Host: web.${DOMAIN}" https://127.0.0.1 || echo 000)"
                c_dock="$(curl -sk -o /dev/null -w '%{http_code}' -H "Host: docker.${DOMAIN}" https://127.0.0.1 || echo 000)"
                info "Проверка Nginx: HTTP->HTTPS=${c_http}, web без пароля=${c_noauth}, web с ${PROXY_AUTH_USER}=${c_auth}, docker=${c_dock}"
                if [ "$c_http" = "301" ] && [ "$c_noauth" = "401" ] && [ "$c_auth" != "401" ] && [ "$c_auth" != "500" ]; then
                    log "Nginx HTTPS + Basic Auth на ISP полностью работает!"
                    st_https="yes"
                else
                    err "Проверьте ответы бэкендов (web=${c_auth}, docker=${c_dock})"
                    st_https="warn"
                fi
            else
                err "Ошибка синтаксиса nginx -t"
                st_https="no"
            fi
        fi

        flush_clean_history
        print_summary "ISP" "SSH=${st_ssh}" "HTTPS+Auth=${st_https}"
    }

    # =========================================================================
    # РОЛЬ 3: BR-SRV (Задания 1 и 7)
    # =========================================================================
    setup_br_srv_mod3() {
        local sub="${1:-0}"
        set_ctx "BR-SRV"
        local st_ssh="skip" st_users="skip" st_ans="skip"

        if [ "$sub" = "0" ] || [ "$sub" = "1" ]; then
            ensure_local_ssh_access "BR-SRV"; case $? in 0) st_ssh="yes" ;; 1) st_ssh="no" ;; esac
        fi

        if [ "$sub" = "0" ] || [ "$sub" = "2" ]; then
            if [ "$sub" = "2" ] || [ "$(ask_yn "Задание 1: Импортировать пользователей из users.csv в AD? (д/н)" "д")" = "y" ]; then
                task1_import_users_br_srv && st_users="yes" || st_users="no"
            fi
        fi

        if [ "$sub" = "0" ] || [ "$sub" = "3" ]; then
            if [ "$sub" = "3" ] || [ "$(ask_yn "Задание 7: Собрать информацию о машинах через Ansible в /etc/ansible/PC-INFO? (д/н)" "д")" = "y" ]; then
                task7_ansible_inventory_br_srv && st_ans="yes" || st_ans="no"
            fi
        fi

        flush_clean_history
        print_summary "BR-SRV" "SSH=${st_ssh}" "AD_Import=${st_users}" "Ansible_PC_INFO=${st_ans}"
    }

    # =========================================================================
    # РОЛЬ 4: HQ-CLI (Доверие УЦ, Сетевой принтер CUPS, Проверка AD УЗ, CyberBackup)
    # =========================================================================
    setup_hq_cli_mod3() {
        local sub="${1:-0}"
        set_ctx "HQ-CLI"
        local st_ssh="skip" st_ca="skip" st_cups="skip" st_ad="skip" st_cb="skip"

        if [ "$sub" = "0" ] || [ "$sub" = "1" ]; then
            ensure_local_ssh_access "HQ-CLI"; case $? in 0) st_ssh="yes" ;; 1) st_ssh="no" ;; esac
        fi

        DOMAIN=$(ask_domain "Домен организации" "$DOMAIN")
        HQ_SRV_IP=$(ask_ip "IP адрес HQ-SRV" "$HQ_SRV_IP")

        # 1. Доверие корневому сертификату УЦ (включая базу NSS Яндекс.Браузера)
        if [ "$sub" = "0" ] || [ "$sub" = "2" ]; then
            set_ctx "HQ-CLI:TRUST-CA"
            if [ -s /etc/pki/ca-trust/source/anchors/au-team-ca.crt ] && \
               curl -fsS -m 4 "https://docker.${DOMAIN}" >/dev/null 2>&1; then
                log "[SKIP] Корневой сертификат УЦ уже установлен и HTTPS доверен."
                st_ca="yes"
            elif [ "$sub" = "2" ] || [ "$(ask_yn "Импортировать корневой сертификат УЦ с HQ-SRV (для HTTPS без предупреждений)? (д/н)" "д")" = "y" ]; then
                USER_HQ_SRV=$(ask "SSH-пользователь на HQ-SRV" "$USER_HQ_SRV")
                SSH_PORT_HQ_SRV=$(ask_port "SSH-порт на HQ-SRV" "$SSH_PORT_HQ_SRV")
                ANSIBLE_SSH_PASS=$(ask_secret "SSH-пароль пользователя $USER_HQ_SRV на HQ-SRV" "$ANSIBLE_SSH_PASS")

                mkdir -p /etc/pki/ca-trust/source/anchors /usr/local/share/ca-certificates
                if remote_copy_from "$HQ_SRV_IP" "$SSH_PORT_HQ_SRV" "$USER_HQ_SRV" "$ANSIBLE_SSH_PASS" "${CA_DIR}/ca.crt" "/etc/pki/ca-trust/source/anchors/au-team-ca.crt"; then
                    command cp -f /etc/pki/ca-trust/source/anchors/au-team-ca.crt /usr/local/share/ca-certificates/au-team-ca.crt
                    update-ca-trust 2>/dev/null || update-ca-certificates 2>/dev/null || true
                    hist "scp ${USER_HQ_SRV}@${HQ_SRV_IP}:${CA_DIR}/ca.crt /etc/pki/ca-trust/source/anchors/ && update-ca-trust"

                    apt_install nss-utils >/dev/null 2>&1 || true
                    if command -v certutil >/dev/null 2>&1; then
                        local nss_dir
                        while read -r nss_dir; do
                            [ -d "$nss_dir" ] || continue
                            certutil -d "sql:${nss_dir}" -A -t "C,," -n "AU-TEAM Root CA" -i /etc/pki/ca-trust/source/anchors/au-team-ca.crt 2>/dev/null || true
                        done < <(find /home /root /etc/skel -maxdepth 4 -type d -name 'nssdb' 2>/dev/null)
                    fi
                    log "Корневой сертификат УЦ установлен в систему и хранилище браузера!"
                    st_ca="yes"
                else
                    err "Не удалось скачать ca.crt с HQ-SRV"
                    st_ca="no"
                fi
            fi
        fi

        # 2. Подключение сетевого принтера CUPS с HQ-SRV (Задание 6)
        if [ "$sub" = "0" ] || [ "$sub" = "3" ]; then
            set_ctx "HQ-CLI:CUPS-CLIENT"
            if lpstat -d 2>/dev/null | grep -q "$CUPS_PRINTER_NAME"; then
                log "[SKIP] Сетевой принтер ${CUPS_PRINTER_NAME} уже подключён по умолчанию."
                st_cups="yes"
            elif [ "$sub" = "3" ] || [ "$(ask_yn "Задание 6: Подключить сетевой принтер CUPS с HQ-SRV? (д/н)" "д")" = "y" ]; then
                apt_install cups cups-client 2>/dev/null || apt_install cups || true
                systemctl enable --now cups 2>/dev/null || true
                local ipp_uri="ipp://hq-srv.${DOMAIN}:631/printers/${CUPS_PRINTER_NAME}"
                lpadmin -x "$CUPS_PRINTER_NAME" 2>/dev/null || true
                if lpadmin -p "$CUPS_PRINTER_NAME" -E -v "$ipp_uri" -m everywhere 2>/dev/null || \
                   lpadmin -p "$CUPS_PRINTER_NAME" -E -v "$ipp_uri"; then
                    lpadmin -d "$CUPS_PRINTER_NAME"
                    cupsenable "$CUPS_PRINTER_NAME" 2>/dev/null || true
                    cupsaccept "$CUPS_PRINTER_NAME" 2>/dev/null || true
                    hist "lpadmin -p $CUPS_PRINTER_NAME -E -v $ipp_uri && lpadmin -d $CUPS_PRINTER_NAME"
                    log "Сетевой принтер '$CUPS_PRINTER_NAME' ($ipp_uri) подключён по умолчанию!"
                    st_cups="yes"
                else
                    err "Не удалось подключить сетевой принтер $ipp_uri"
                    st_cups="no"
                fi
            fi
        fi

        # 3. Проверка импортированных пользователей AD (Задание 1)
        if [ "$sub" = "0" ] || [ "$sub" = "4" ]; then
            set_ctx "HQ-CLI:AD-CHECK"
            if id malexander >/dev/null 2>&1; then
                log "Импортированный доменный пользователь 'malexander' виден на HQ-CLI (UID=$(id -u malexander))!"
                st_ad="yes"
            else
                warn "Пользователь 'malexander' не виден — обновляю кэш SSSD/Winbind..."
                systemctl restart sssd 2>/dev/null || systemctl restart winbind 2>/dev/null || true
                sleep 2
                id malexander >/dev/null 2>&1 && { log "Теперь 'malexander' виден!"; st_ad="yes"; } || st_ad="warn"
            fi
        fi

        # 4. Установка Узла хранения + Агента Кибер Бэкап на HQ-CLI (Задание 9)
        if [ "$sub" = "0" ] || [ "$sub" = "5" ]; then
            if [ "$sub" = "5" ] || [ "$(ask_yn "Задание 9: Установить Агент и Узел хранения Кибер Бэкап (/backup)? (д/н)" "д")" = "y" ]; then
                run_cyberbackup_auto "HQ-CLI" && st_cb="yes" || st_cb="no"
            fi
        fi

        flush_clean_history
        print_summary "HQ-CLI" "SSH=${st_ssh}" "CA_Trust=${st_ca}" "CUPS=${st_cups}" "AD_Users=${st_ad}" "CyberBackup=${st_cb}"
    }

    # =========================================================================
    # ТЕСТЫ И ПРОВЕРКИ МОДУЛЯ 3
    # =========================================================================
    test_print_from_cli() {
        set_ctx "TEST-PRINT"
        local tf="/tmp/hq_cli_print_test_$$.txt"
        printf 'Test print from HQ-CLI at %s\n' "$(date)" > "$tf"
        if lp -d "$CUPS_PRINTER_NAME" "$tf"; then
            hist "lp -d $CUPS_PRINTER_NAME test.txt"
            log "Тестовое задание отправлено на принтер '$CUPS_PRINTER_NAME'!"
            lpstat -o 2>/dev/null || true
        else
            err "Ошибка отправки на печать!"
        fi
        command rm -f "$tf"
    }

    test_fail2ban_from_cli() {
        set_ctx "TEST-FAIL2BAN"
        apt_install sshpass >/dev/null 2>&1 || true
        HQ_SRV_IP=$(ask_ip "IP HQ-SRV для теста блокировки" "$HQ_SRV_IP")
        SSH_PORT_HQ_SRV=$(ask_port "Порт SSH на HQ-SRV" "$SSH_PORT_HQ_SRV")
        warn "Выполняю 4 неудачные попытки входа на ${HQ_SRV_IP}:${SSH_PORT_HQ_SRV} для проверки бана..."
        local i
        for i in 1 2 3 4; do
            sshpass -p "WrongPass_${i}" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=3 -o NumberOfPasswordPrompts=1 -p "$SSH_PORT_HQ_SRV" "baduser@${HQ_SRV_IP}" "exit" >/dev/null 2>&1 || true
            printf '  Попытка %d/4 завершена\n' "$i"
        done
        if ! timeout 3 bash -c "exec 3<>/dev/tcp/${HQ_SRV_IP}/${SSH_PORT_HQ_SRV}" 2>/dev/null; then
            log "УСПЕХ! IP заблокирован фаерволом fail2ban на HQ-SRV!"
        else
            exec 3<&- 3>&- 2>/dev/null || true
            warn "Порт пока отвечает (проверьте 'fail2ban-client status sshd' на HQ-SRV)."
        fi
    }

    check_mod3_all() {
        set_ctx "CHECK-MOD3"
        _ok()   { printf '  \033[1;32m[ OK ]\033[0m %s\n' "$*"; }
        _fail() { printf '  \033[1;31m[FAIL]\033[0m %s\n' "$*"; }
        _inf()  { printf '  \033[1;33m[INFO]\033[0m %s\n' "$*"; }

        printf '\n\033[1;36m=== Проверка Модуля 3 (%s) ===\033[0m\n' "${DETECTED_ROLE:-UNKNOWN}"
        case "$DETECTED_ROLE" in
            HQ-SRV)
                [ -f "${CA_DIR}/web.crt" ] && [ -f "${CA_DIR}/docker.crt" ] && _ok "Сертификаты УЦ web.crt и docker.crt выпущены" || _fail "Нет сертификатов в ${CA_DIR}"
                systemctl is-active --quiet atop && ps -C atop -o args= | grep -qE '(^|[[:space:]])5($|[[:space:]])' && _ok "atop активен (интервал 5с)" || _fail "atop не настроен"
                systemctl is-active --quiet cups && ss -tln 2>/dev/null | grep -Eq '[:.]631[[:space:]]' && lpstat -p "$CUPS_PRINTER_NAME" >/dev/null 2>&1 && _ok "CUPS :631 + принтер $CUPS_PRINTER_NAME OK" || _fail "CUPS не готов"
                systemctl is-active --quiet fail2ban && fail2ban-client status sshd >/dev/null 2>&1 && _ok "fail2ban (jail sshd) активен" || _fail "fail2ban не активен"
                ss -tln 2>/dev/null | grep -Eq '[:.]9877[[:space:]]' && _ok "Кибер Бэкап веб-сервер :9877 слушается" || _fail "Кибер Бэкап :9877 не запущен"
                ;;
            ISP)
                nginx -t >/dev/null 2>&1 && systemctl is-active --quiet nginx && _ok "Nginx конфиг валиден и активен" || _fail "Nginx ошибка"
                local c1 c2 c3
                c1="$(curl -sk -o /dev/null -w '%{http_code}' -H "Host: web.${DOMAIN}" https://127.0.0.1 || echo 000)"
                c2="$(curl -sk -o /dev/null -w '%{http_code}' -u "${PROXY_AUTH_USER}:${PROXY_AUTH_PASS}" -H "Host: web.${DOMAIN}" https://127.0.0.1 || echo 000)"
                c3="$(curl -sk -o /dev/null -w '%{http_code}' -H "Host: docker.${DOMAIN}" https://127.0.0.1 || echo 000)"
                [ "$c1" = "401" ] && [ "$c2" = "200" ] && _ok "HTTPS web.${DOMAIN} (401 -> 200) OK" || _fail "HTTPS web.${DOMAIN} ($c1 / $c2)"
                [ "$c3" = "200" ] && _ok "HTTPS docker.${DOMAIN} (200) OK" || _inf "HTTPS docker.${DOMAIN} код=$c3"
                ;;
            BR-SRV)
                local uc; uc="$(samba-tool user list 2>/dev/null | wc -l || echo 0)"
                [ "$uc" -ge 15 ] && _ok "Импорт УЗ в AD выполнен (всего УЗ: $uc)" || _fail "Мало УЗ в AD ($uc)"
                [ -d "${ANSIBLE_DIR}/PC-INFO" ] && [ "$(ls -1 "${ANSIBLE_DIR}/PC-INFO" 2>/dev/null | wc -l)" -ge 2 ] && _ok "Ansible PC-INFO отчёты собраны" || _fail "Нет отчётов в ${ANSIBLE_DIR}/PC-INFO"
                ;;
            HQ-CLI)
                curl -fsS -m 4 "https://docker.${DOMAIN}" >/dev/null 2>&1 && _ok "HTTPS https://docker.${DOMAIN} доверен и открывается" || _fail "HTTPS docker.${DOMAIN} ошибка доверия/доступа"
                local wc; wc="$(curl -s -m 4 -o /dev/null -w '%{http_code}' -u "${PROXY_AUTH_USER}:${PROXY_AUTH_PASS}" "https://web.${DOMAIN}" || echo 000)"
                [ "$wc" = "200" ] && _ok "HTTPS https://web.${DOMAIN} с Basic Auth (200) OK" || _fail "HTTPS web.${DOMAIN} код=$wc"
                lpstat -d 2>/dev/null | grep -q "$CUPS_PRINTER_NAME" && _ok "Принтер по умолчанию: $CUPS_PRINTER_NAME" || _fail "Сетевой принтер не назначен"
                id malexander >/dev/null 2>&1 && _ok "Импортированные УЗ AD видны (malexander)" || _fail "Не виден malexander"
                [ -d "$CB_BACKUP_DIR" ] && ps aux | grep -qiE 'acronis|cyber.*storage|mms' && _ok "Кибер Бэкап Storage Node + каталог $CB_BACKUP_DIR OK" || _fail "Кибер Бэкап на HQ-CLI не запущен"
                ;;
        esac
    }

    select_mod3_subtask() {
        local m="$1" sub="0"
        echo ""
        printf '\033[1;36mВыберите задание/сервис Модуля 3 для %s:\033[0m\n' "$m"
        case "$m" in
            HQ-SRV)
                echo "  0 - Все задания HQ-SRV (SSH + УЦ/сертификаты + atop + CUPS + fail2ban + Кибер Бэкап)"
                echo "  1 - Только SSH-доступ"
                echo "  2 - Только Задание 4: Локальный УЦ и сертификаты web/docker"
                echo "  3 - Только Задание 5: Мониторинг atop (5 сек)"
                echo "  4 - Только Задание 6: Сетевой сервер печати CUPS (порт 631 + PDF)"
                echo "  5 - Только Задание 8: Защита SSH через fail2ban"
                echo "  6 - Только Задание 9: Сервер Кибер Бэкап + автонастройка :9877"
                ;;
            ISP)
                echo "  0 - Все задания ISP (SSH + Nginx HTTPS + Basic Auth + HTTP->HTTPS)"
                echo "  1 - Только SSH-доступ"
                echo "  2 - Только Задания 2-4: Nginx HTTPS + Basic Auth"
                ;;
            BR-SRV)
                echo "  0 - Все задания BR-SRV (SSH + Импорт пользователей CSV + Ansible PC-INFO)"
                echo "  1 - Только SSH-доступ"
                echo "  2 - Только Задание 1: Импорт пользователей из users.csv в AD"
                echo "  3 - Только Задание 7: Сбор информации Ansible в /etc/ansible/PC-INFO"
                ;;
            HQ-CLI)
                echo "  0 - Все задания HQ-CLI (SSH + Доверие УЦ + CUPS + Проверка AD + Кибер Бэкап)"
                echo "  1 - Только SSH-доступ"
                echo "  2 - Только Доверие корневому сертификату УЦ"
                echo "  3 - Только Задание 6: Подключение сетевого принтера CUPS"
                echo "  4 - Только Проверка импортированных УЗ AD"
                echo "  5 - Только Задание 9: Агент и Узел хранения Кибер Бэкап (/backup)"
                ;;
            *) echo "0"; return 0 ;;
        esac
        sub=$(ask "Номер задания/сервиса" "0")
        echo "$sub"
    }

    cleanup_mod3_junk() {
        command rm -rf /var/tmp/cb_work /var/tmp/cb_extract_* /var/tmp/imp_* /raid/.cb_work /raid/.cb_extract_* 2>/dev/null || true
        command rm -f /root/report_*.txt /tmp/hq_cli_print_test_* /tmp/web.crt /tmp/web.key /tmp/docker.crt /tmp/docker.key /tmp/au-team-ca.crt 2>/dev/null || true
        apt-get clean >/dev/null 2>&1 || true
    }

    # --- Точка входа ---
    detect_environment
    install_mod3_base_packages
    set_ctx "MENU"; clear
    echo "================================================================"
    echo "   МОДУЛЬ 3 (ALT Linux) — финальный адаптивный скрипт"
    echo "   Порядок: 1.HQ-SRV -> 2.ISP -> 3.BR-SRV -> 4.HQ-CLI -> 5.Тесты"
    echo "================================================================"
    info "Хост: $(hostname -f 2>/dev/null || hostname) | Домен: $DOMAIN | Роль: ${DETECTED_ROLE:-не определена}"
    info "Узлы: HQ-SRV=$HQ_SRV_IP | BR-SRV=$BR_SRV_IP | HQ-CLI=$HQ_CLI_IP | ISP=$ISP_EXT_IP"
    echo ""

    if [ -n "$DETECTED_ROLE" ] && [ "$(ask_yn "Запустить настройку Модуля 3 для роли '$DETECTED_ROLE'? (д/н)" "д")" = "y" ]; then
        local auto_sub
        auto_sub="$(select_mod3_subtask "$DETECTED_ROLE")"
        case "$DETECTED_ROLE" in
            HQ-SRV) setup_hq_srv_mod3 "$auto_sub" ;;
            ISP)    setup_isp_mod3 "$auto_sub" ;;
            BR-SRV) setup_br_srv_mod3 "$auto_sub" ;;
            HQ-CLI) setup_hq_cli_mod3 "$auto_sub" ;;
        esac
    fi

    while true; do
        set_ctx "MENU"
        echo "=== Главное меню Модуля 3 ==="
        local choice="" sub_c="0"
        select choice in \
            "HQ-SRV (УЦ + atop + CUPS + fail2ban + Кибер Бэкап)" \
            "ISP (Nginx HTTPS + Basic Auth + 301)" \
            "BR-SRV (Импорт пользователей CSV + Ansible PC-INFO)" \
            "HQ-CLI (Доверие УЦ + Принтер CUPS + Проверка AD + Кибер Бэкап)" \
            "Повторная автонастройка Кибер Бэкап (веб-консоль :9877)" \
            "Подсказка по веб-интерфейсу Кибер Бэкап" \
            "Тест печати с HQ-CLI" \
            "Тест блокировки fail2ban с HQ-CLI" \
            "Проверка всех сервисов Модуля 3" \
            "Выход"
        do [ -n "$choice" ] && break; done

        case "$choice" in
            "HQ-SRV"*) sub_c="$(select_mod3_subtask "HQ-SRV")"; setup_hq_srv_mod3 "$sub_c" ;;
            "ISP"*)    sub_c="$(select_mod3_subtask "ISP")";    setup_isp_mod3 "$sub_c" ;;
            "BR-SRV"*) sub_c="$(select_mod3_subtask "BR-SRV")"; setup_br_srv_mod3 "$sub_c" ;;
            "HQ-CLI"*) sub_c="$(select_mod3_subtask "HQ-CLI")"; setup_hq_cli_mod3 "$sub_c" ;;
            "Повторная автонастройка Кибер Бэкап"*) configure_cyberbackup_web_console; flush_clean_history ;;
            "Подсказка по веб-интерфейсу Кибер Бэкап") print_cyberbackup_web_guide ;;
            "Тест печати с HQ-CLI") test_print_from_cli; flush_clean_history ;;
            "Тест блокировки fail2ban с HQ-CLI") test_fail2ban_from_cli; flush_clean_history ;;
            "Проверка всех сервисов Модуля 3") check_mod3_all ;;
            "Выход")
                cleanup_mod3_junk
                flush_clean_history
                log "Временные папки/логи удалены, история обновлена. Для ручной проверки: ls -la /root /tmp /var/tmp && history | tail -n 20"
                break
                ;;
        esac
    done
}

mod3_main "$@"
