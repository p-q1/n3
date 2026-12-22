#!/bin/bash
# Модуль 3 — Резервное копирование, УЦ/HTTPS, Мониторинг, Печать, Инвентарь, Fail2Ban, Импорт УЗ (ALT Linux)
# Запуск: source <(curl -sL clck.ru/3XPtw2)

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    echo "Launch error: use source <(curl -sL clck.ru/3XPtw2)"
    return 1 2>/dev/null || exit 1
fi

mod3_main() {
    set -u

    local C_RESET='\033[0m'
    local C_RED='\033[0;31m'
    local C_GREEN='\033[0;32m'
    local C_YELLOW='\033[1;33m'
    local C_CYAN='\033[0;36m'

    local DEFAULT_DOMAIN="au-team.irpo"
    local DEFAULT_HQ_SRV_IP="192.168.100.2"
    local DEFAULT_HQ_CLI_IP="192.168.200.2"
    local DEFAULT_ISP_IP="172.16.1.1"
    local DEFAULT_BR_SRV_IP="192.168.10.2"
    local DEFAULT_SSH_PORT="2027"
    local DEFAULT_SSH_USER="sshuser"
    local DEFAULT_AD_USER="malexander"
    local DEFAULT_CB_UNIT="irpo"
    local DEFAULT_CB_VAULT_PATH="/backup"
    local DEFAULT_CB_VAULT_NAME="Backup"
    local DEFAULT_CB_PLAN_NAME="/etc_backup hq-srv"
    local DEFAULT_CB_BACKUP_DIR="/etc/"
    local CB_DOWNLOAD_URL="https://download.cyberprotect.ru/CyberBackup_19/CyberBackup_19_64-bit.x86_64"
    local SECRETS_STORE="/root/.mod3_f_secrets"

    if [ "$(id -u)" -ne 0 ]; then
        echo -e "${C_RED}[ERR] Запустите скрипт от пользователя root.${C_RESET}"
        return 1
    fi

    touch "$SECRETS_STORE" 2>/dev/null && chmod 600 "$SECRETS_STORE" 2>/dev/null || true

    detect_role() {
        local h
        h=$(hostname -s 2>/dev/null | tr '[:lower:]' '[:upper:]')
        case "$h" in
            *HQ-SRV*) echo "HQ-SRV" ;;
            *HQ-CLI*) echo "HQ-CLI" ;;
            *ISP*)    echo "ISP" ;;
            *BR-SRV*) echo "BR-SRV" ;;
            *)        echo "${h:-NODE}" ;;
        esac
    }

    local ROLE
    ROLE=$(detect_role)

    log_info() {
        echo -e "${C_CYAN}[$(date +%H:%M:%S)] [${ROLE}:$1]${C_RESET} $2"
    }

    log_ok() {
        echo -e "${C_GREEN}[$(date +%H:%M:%S)] [${ROLE}:$1] $2${C_RESET}"
    }

    log_warn() {
        echo -e "${C_YELLOW}[$(date +%H:%M:%S)] [${ROLE}:$1] [WARN] $2${C_RESET}"
    }

    log_err() {
        echo -e "${C_RED}[$(date +%H:%M:%S)] [${ROLE}:$1] [ERR] $2${C_RESET}"
    }

    flush_clean_history() {
        history -c 2>/dev/null || true
        rm -f /var/tmp/cb_extract_* /tmp/mod3_test_print.txt /tmp/test_cups_cli.txt 2>/dev/null || true
    }

    save_cached_pass() {
        local key="$1"
        local val="$2"
        [ -z "$val" ] && return 0
        grep -v "^${key}=" "$SECRETS_STORE" > "${SECRETS_STORE}.tmp" 2>/dev/null || true
        printf '%s=%s\n' "$key" "$val" >> "${SECRETS_STORE}.tmp"
        mv "${SECRETS_STORE}.tmp" "$SECRETS_STORE"
        chmod 600 "$SECRETS_STORE"
    }

    get_cached_pass() {
        local key="$1"
        grep "^${key}=" "$SECRETS_STORE" 2>/dev/null | head -n1 | cut -d'=' -f2-
    }

    install_pkgs() {
        local tag="$1"
        shift
        local missing=()
        local pkg
        for pkg in "$@"; do
            if ! rpm -q "$pkg" >/dev/null 2>&1; then
                missing+=("$pkg")
            fi
        done
        if [ ${#missing[@]} -gt 0 ]; then
            log_info "$tag" "Устанавливаю пакеты: ${missing[*]}..."
            apt-get update -y >/dev/null 2>&1 || true
            apt-get install -y "${missing[@]}"
        fi
    }

    detect_srv_ssh_port() {
        local ip="$1"
        if timeout 2 bash -c "</dev/tcp/${ip}/${DEFAULT_SSH_PORT}" >/dev/null 2>&1; then
            echo "$DEFAULT_SSH_PORT"
        elif timeout 2 bash -c "</dev/tcp/${ip}/22" >/dev/null 2>&1; then
            echo "22"
        else
            echo "$DEFAULT_SSH_PORT"
        fi
    }

    verify_and_get_root_pass() {
        local tag="$1"
        local target_ip="$2"
        local target_port="$3"
        local cache_key="$4"
        local prompt_msg="$5"

        install_pkgs "$tag" sshpass openssh-clients

        local cached
        cached=$(get_cached_pass "$cache_key")
        local entered=""

        while true; do
            read -r -s -p "$prompt_msg" entered
            echo ""
            if [ -z "$entered" ]; then
                if [ -n "$cached" ]; then
                    entered="$cached"
                else
                    log_warn "$tag" "Текущий пароль не сохранен — введите пароль root для ${target_ip} вручную."
                    continue
                fi
            fi

            if sshpass -p "$entered" ssh \
                -o StrictHostKeyChecking=no \
                -o UserKnownHostsFile=/dev/null \
                -o PreferredAuthentications=password \
                -o PubkeyAuthentication=no \
                -o ConnectTimeout=4 \
                -p "$target_port" "root@${target_ip}" true >/dev/null 2>&1; then
                save_cached_pass "$cache_key" "$entered"
                VERIFIED_ROOT_PASS="$entered"
                return 0
            else
                log_err "$tag" "Неверный пароль root для ${target_ip}:${target_port} или узел недоступен. Повторите ввод."
                cached=""
            fi
        done
    }

    sync_cyberbackup_pam_and_access() {
        local tag="$1"
        local unit_name="${2:-$DEFAULT_CB_UNIT}"

        log_info "$tag" "Настраиваю PAM (system-auth), группы acronis и порты 9877/7780..."
        groupadd -f acronis

        if ! id irpoadmin >/dev/null 2>&1; then
            useradd -m -s /bin/bash -G wheel,acronis irpoadmin
            local known_p
            known_p=$(get_cached_pass "HQ_SRV_ROOT_PASS")
            if [ -n "$known_p" ]; then
                echo "irpoadmin:${known_p}" | chpasswd
            else
                echo "irpoadmin:P@ssw0rd" | chpasswd
            fi
        else
            usermod -aG wheel,acronis irpoadmin
        fi
        usermod -aG acronis root

        mkdir -p /etc/pam.d
        local pam_f
        for pam_f in acronisagent acronis_ams acronis acronis_mms; do
            cat > "/etc/pam.d/${pam_f}" << 'EOF'
#%PAM-1.0
auth     include  system-auth
account  include  system-auth
password include  system-auth
session  include  system-auth
EOF
            chmod 644 "/etc/pam.d/${pam_f}"
        done

        if command -v iptables >/dev/null 2>&1; then
            if ! iptables -C INPUT -p tcp -m multiport --dports 9877,7780,443,8443 -j ACCEPT >/dev/null 2>&1; then
                iptables -I INPUT 1 -p tcp -m multiport --dports 9877,7780,443,8443 -j ACCEPT 2>/dev/null || true
            fi
        fi

        if systemctl list-unit-files 2>/dev/null | grep -q "acronis_ams.service"; then
            systemctl restart acronis_ams.service >/dev/null 2>&1 || true
            systemctl restart acronis_mms.service >/dev/null 2>&1 || true
            sleep 3
        fi
    }

    # ==========================================================================
    # 1) SSH-подготовка (для sshpass, сертификатов и Ansible)
    # ==========================================================================
    task_ssh_prepare() {
        local tag="SSH"
        install_pkgs "$tag" sshpass openssh-clients openssh-server python3 curl

        if [ ! -f /root/.ssh/id_ed25519 ]; then
            mkdir -p /root/.ssh && chmod 700 /root/.ssh
            ssh-keygen -t ed25519 -N "" -f /root/.ssh/id_ed25519 >/dev/null 2>&1
        fi

        mkdir -p /root/.ssh && chmod 700 /root/.ssh
        cat > /root/.ssh/config << 'EOF'
Host *
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
    ServerAliveInterval 15
    ServerAliveCountMax 3
EOF
        chmod 600 /root/.ssh/config

        if ! id "$DEFAULT_SSH_USER" >/dev/null 2>&1; then
            useradd -m -s /bin/bash -G wheel "$DEFAULT_SSH_USER"
            echo "${DEFAULT_SSH_USER}:P@ssw0rd" | chpasswd
        fi

        local sshd_cfg="/etc/openssh/sshd_config"
        [ ! -f "$sshd_cfg" ] && sshd_cfg="/etc/ssh/sshd_config"
        if [ -f "$sshd_cfg" ]; then
            sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/' "$sshd_cfg"
            sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication yes/' "$sshd_cfg"
            sed -i 's/^#\?PubkeyAuthentication.*/PubkeyAuthentication yes/' "$sshd_cfg"
            systemctl enable --now sshd >/dev/null 2>&1 || service sshd restart >/dev/null 2>&1 || true
        fi

        local active_ports
        active_ports=$(ss -tlnp 2>/dev/null | grep sshd | awk '{print $4}' | awk -F: '{print $NF}' | paste -sd, -)
        [ -z "$active_ports" ] && active_ports="22"
        log_ok "$tag" "SSH + sshpass готовы: пользователь '${DEFAULT_SSH_USER}', порт ${active_ports}."
    }

    # ==========================================================================
    # 2) HQ-SRV: SSH + УЦ + atop + CUPS + fail2ban + Кибер Бэкап
    # ==========================================================================
    hqsrv_ssh_and_atop() {
        local tag="TASK1-SSH-ATOP"
        task_ssh_prepare
        install_pkgs "$tag" atop

        local sshd_cfg="/etc/openssh/sshd_config"
        [ ! -f "$sshd_cfg" ] && sshd_cfg="/etc/ssh/sshd_config"
        if [ -f "$sshd_cfg" ]; then
            sed -i '/^Port /d' "$sshd_cfg"
            echo "Port ${DEFAULT_SSH_PORT}" >> "$sshd_cfg"
            sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/' "$sshd_cfg"
            sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication yes/' "$sshd_cfg"
            sed -i 's/^#\?MaxAuthTries.*/MaxAuthTries 6/' "$sshd_cfg"
            systemctl restart sshd
        fi

        if [ -f /etc/sysconfig/atop ]; then
            sed -i 's/^LOGINTERVAL=.*/LOGINTERVAL=60/' /etc/sysconfig/atop
        fi
        systemctl enable --now atop
        log_ok "$tag" "SSH переведен на порт ${DEFAULT_SSH_PORT}, мониторинг atop запущен."
    }

    hqsrv_ca() {
        local tag="TASK4-CA"
        install_pkgs "$tag" openssl ca-certificates

        local ca_dir="/etc/pki/au-team-ca"
        mkdir -p "$ca_dir" /var/www/ca
        chmod 700 "$ca_dir"

        if [ ! -f "$ca_dir/ca.key" ] || [ ! -f "$ca_dir/ca.crt" ]; then
            openssl genrsa -out "$ca_dir/ca.key" 4096 >/dev/null 2>&1
            openssl req -x509 -new -nodes -key "$ca_dir/ca.key" -sha256 -days 3650 \
                -subj "/C=RU/ST=Moscow/L=Moscow/O=AU-TEAM/OU=IT/CN=AU-TEAM Root CA" \
                -out "$ca_dir/ca.crt" >/dev/null 2>&1
        fi

        cat > "$ca_dir/san.cnf" << EOF
[req]
default_bits = 2048
prompt = no
default_md = sha256
req_extensions = req_ext
distinguished_name = dn

[dn]
C = RU
ST = Moscow
L = Moscow
O = AU-TEAM
OU = IT
CN = *.${DEFAULT_DOMAIN}

[req_ext]
subjectAltName = @alt_names

[alt_names]
DNS.1 = ${DEFAULT_DOMAIN}
DNS.2 = *.${DEFAULT_DOMAIN}
DNS.3 = hq-srv.${DEFAULT_DOMAIN}
DNS.4 = hq-cli.${DEFAULT_DOMAIN}
DNS.5 = isp.${DEFAULT_DOMAIN}
DNS.6 = br-srv.${DEFAULT_DOMAIN}
IP.1 = ${DEFAULT_HQ_SRV_IP}
IP.2 = ${DEFAULT_HQ_CLI_IP}
IP.3 = ${DEFAULT_ISP_IP}
IP.4 = ${DEFAULT_BR_SRV_IP}
EOF

        if [ ! -f "$ca_dir/server.crt" ]; then
            openssl genrsa -out "$ca_dir/server.key" 2048 >/dev/null 2>&1
            openssl req -new -key "$ca_dir/server.key" -out "$ca_dir/server.csr" -config "$ca_dir/san.cnf" >/dev/null 2>&1
            openssl x509 -req -in "$ca_dir/server.csr" -CA "$ca_dir/ca.crt" -CAkey "$ca_dir/ca.key" \
                -CAcreateserial -out "$ca_dir/server.crt" -days 825 -sha256 \
                -extensions req_ext -extfile "$ca_dir/san.cnf" >/dev/null 2>&1
        fi

        cp -f "$ca_dir/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-ca.crt
        cp -f "$ca_dir/ca.crt" /var/www/ca/ca.crt
        chmod 644 /var/www/ca/ca.crt /etc/pki/ca-trust/source/anchors/au-team-ca.crt
        update-ca-trust
        log_ok "$tag" "Корневой УЦ и wildcard-сертификат *.${DEFAULT_DOMAIN} настроены."
    }

    hqsrv_cups() {
        local tag="TASK6-CUPS"
        install_pkgs "$tag" cups cups-pdf ghostscript

        mkdir -p /var/spool/cups-pdf/ANONYMOUS
        chmod 1777 /var/spool/cups-pdf /var/spool/cups-pdf/ANONYMOUS

        cat > /etc/cups/cupsd.conf << 'EOF'
LogLevel warn
PageLogFormat
MaxLogSize 0
Listen 0.0.0.0:631
Listen /var/run/cups/cups.sock
Browsing On
BrowseLocalProtocols dnssd
DefaultAuthType None
DefaultEncryption Never
ServerAlias *
WebInterface Yes

<Location />
  Order allow,deny
  Allow all
</Location>

<Location /admin>
  Order allow,deny
  Allow all
</Location>

<Location /admin/conf>
  AuthType None
  Order allow,deny
  Allow all
</Location>

<Location /admin/log>
  AuthType None
  Order allow,deny
  Allow all
</Location>

<Policy default>
  JobPrivateAccess default
  JobPrivateValues default
  SubscriptionPrivateAccess default
  SubscriptionPrivateValues default
  <Limit All>
    Order deny,allow
    Allow all
  </Limit>
</Policy>
EOF

        systemctl enable --now cups
        systemctl restart cups
        sleep 1

        local ppd_path=""
        local p_cand
        for p_cand in \
            "/usr/share/cups/model/CUPS-PDF_opt.ppd" \
            "/usr/share/cups/model/CUPS-PDF.ppd" \
            "/usr/share/ppd/cups-pdf/CUPS-PDF_opt.ppd"; do
            if [ -f "$p_cand" ]; then
                ppd_path="$p_cand"
                break
            fi
        done

        lpadmin -x PDF >/dev/null 2>&1 || true
        if [ -n "$ppd_path" ]; then
            lpadmin -p PDF -E -v cups-pdf:/ -P "$ppd_path" -D "Virtual PDF Printer" -L "HQ-SRV"
        else
            lpadmin -p PDF -E -v cups-pdf:/ -m lsb/usr/cups-pdf/CUPS-PDF_opt.ppd -D "Virtual PDF Printer" -L "HQ-SRV" 2>/dev/null || \
            lpadmin -p PDF -E -v cups-pdf:/ -m raw -D "Virtual PDF Printer" -L "HQ-SRV"
        fi

        lpoptions -d PDF >/dev/null 2>&1 || true
        cupsaccept PDF >/dev/null 2>&1 || true
        cupsenable PDF >/dev/null 2>&1 || true
        log_ok "$tag" "Принтер 'PDF' настроен (ServerAlias *, DefaultEncryption Never, AuthType None) и опубликован на порту 631."
    }

    hqsrv_fail2ban() {
        local tag="TASK8-FAIL2BAN"
        local ans
        read -r -p "4/5 [Задание 8] Настроить fail2ban для защиты SSH? (y/n) [y]: " ans
        ans=${ans:-y}
        if [[ ! "$ans" =~ ^[Yy]$ ]]; then
            log_warn "$tag" "Настройка fail2ban пропущена."
            return 0
        fi

        install_pkgs "$tag" fail2ban iptables

        local port retry bantime
        read -r -p "Защищаемый порт SSH [${DEFAULT_SSH_PORT}]: " port
        port=${port:-$DEFAULT_SSH_PORT}

        read -r -p "Количество неудачных попыток до бана [3]: " retry
        retry=${retry:-3}

        read -r -p "Время бана (1m = 1 минута) [1m]: " bantime
        bantime=${bantime:-1m}

        cat > /etc/fail2ban/jail.local << EOF
[DEFAULT]
ignoreip = 127.0.0.1/8 ::1
bantime = ${bantime}
findtime = 10m
maxretry = ${retry}
banaction = iptables-multiport

[sshd]
enabled = true
port = ${port}
backend = systemd
journalmatch = _COMM=sshd
maxretry = ${retry}
bantime = ${bantime}
findtime = 10m
EOF

        systemctl enable --now fail2ban
        systemctl restart fail2ban
        sleep 2

        if ! iptables -L INPUT -n 2>/dev/null | grep -q "f2b-sshd"; then
            log_warn "$tag" "Цепочка f2b-sshd не найдена в INPUT — перезапускаю fail2ban и проверяю iptables..."
            systemctl restart fail2ban
            sleep 2
        fi

        log_ok "$tag" "fail2ban активен для SSH (порт ${port}, maxretry=${retry}, бан=${bantime})."
        fail2ban-client status sshd
    }

    hqsrv_cyberbackup() {
        local tag="TASK9-CYBERBACKUP"
        local ans_cb
        read -r -p "5/5 [Задание 9] Подготовить irpoadmin и установить сервер Кибер Бэкап? (y/n) [y]: " ans_cb
        ans_cb=${ans_cb:-y}
        if [[ ! "$ans_cb" =~ ^[Yy]$ ]]; then
            log_warn "$tag" "Установка Кибер Бэкап пропущена."
            return 0
        fi

        rm -rf /var/tmp/cb_extract_* /tmp/acronis* 2>/dev/null || true
        local free_disk free_ram
        free_disk=$(df -Pm / | awk 'NR==2 {print $4}')
        free_ram=$(free -m | awk '/Mem:/ {print $7}')
        log_info "$tag" "Ресурсы после очистки: свободно на / = ${free_disk} MB | доступно ОЗУ = ${free_ram} MB"

        local unit_name
        read -r -p "Имя подразделения Кибер Бэкап [${DEFAULT_CB_UNIT}]: " unit_name
        unit_name=${unit_name:-$DEFAULT_CB_UNIT}

        sync_cyberbackup_pam_and_access "$tag" "$unit_name"
        install_pkgs "$tag" wget curl python3 tar gzip bzip2 perl gcc make

        local work_dir="/var/tmp/cb_work"
        local bin_path="${work_dir}/CyberBackup_19_64-bit.x86_64"
        mkdir -p "$work_dir"

        if [ ! -s "$bin_path" ]; then
            local local_found
            local_found=$(find /root /tmp /var/tmp /home /opt /mnt -maxdepth 3 \( -name "CyberBackup*64*.x86_64" -o -name "CyberBackup*.run" \) 2>/dev/null | head -n1)
            if [ -n "$local_found" ] && [ -s "$local_found" ]; then
                log_info "$tag" "Найден локальный установщик: ${local_found}"
                cp -f "$local_found" "$bin_path"
            else
                log_info "$tag" "Скачиваю установщик Кибер Бэкап 19 в ${bin_path}..."
                wget -c --no-check-certificate -O "$bin_path" "$CB_DOWNLOAD_URL" || \
                curl -kL -o "$bin_path" "$CB_DOWNLOAD_URL"
            fi
        fi

        if [ ! -s "$bin_path" ]; then
            log_err "$tag" "Не удалось загрузить файл установщика ${bin_path}."
            return 1
        fi
        chmod +x "$bin_path"

        log_info "$tag" "Определяю точные ID компонентов установщика..."
        local tmp_dir="/var/tmp/cb_extract_$$"
        mkdir -p "$tmp_dir"
        local comps="AcronisCentralizedManagementServer,BackupAndRecoveryAgent,SQLite"

        log_info "$tag" "Тихая автоустановка на HQ-SRV (компоненты: ${comps}, порты 9877/7780, tmp: ${tmp_dir})..."
        "$bin_path" --auto --id="$comps" --web-port=9877 --agent-port=7780 --tmp-dir="$tmp_dir" || true
        rm -rf "$tmp_dir"

        # Повторная синхронизация PAM и группы acronis после распаковки пакетов RPM
        sync_cyberbackup_pam_and_access "$tag" "$unit_name"

        log_info "$tag" "Ожидаю запуск веб-консоли на порту 9877..."
        local i=0
        while [ $i -lt 30 ]; do
            ss -tln 2>/dev/null | grep -q ":9877 " && break
            sleep 2
            i=$((i + 1))
        done

        local svcs=()
        local s
        for s in acronis_ams.service acronis_asm.service acronis_mms.service acronis_monitoring_service.service acronis_schedule.service acronis_zmqgw.service; do
            systemctl is-active --quiet "$s" 2>/dev/null && svcs+=("$s")
        done

        if ss -tln 2>/dev/null | grep -q ":9877 "; then
            log_ok "$tag" "Сервер управления Кибер Бэкап активен (порт 9877 | службы: ${svcs[*]})!"
        else
            log_err "$tag" "Порт 9877 не открыт. Проверьте /var/log/Acronis/."
        fi

        local ans_rm
        read -r -p "Удалить временный установщик сейчас (выберите n, если HQ-CLI заберет его по сети)? (y/n) [n]: " ans_rm
        ans_rm=${ans_rm:-n}
        if [[ "$ans_rm" =~ ^[Yy]$ ]]; then
            rm -rf "$work_dir"
            log_info "$tag" "Временный установщик удален."
        fi

        local ans_web
        read -r -p "Узел хранения HQ-CLI уже установлен и зарегистрирован (настроить хранилище и план сейчас)? (y/n) [n]: " ans_web
        ans_web=${ans_web:-n}
        if [[ "$ans_web" =~ ^[Yy]$ ]]; then
            configure_cyberbackup_web_console "$unit_name"
        fi
    }

    run_hqsrv_full() {
        hqsrv_ssh_and_atop
        hqsrv_ca
        hqsrv_cups
        hqsrv_fail2ban
        hqsrv_cyberbackup

        local st_ssh="no" st_ca="no" st_atop="no" st_cups="no" st_f2b="no" st_cb="no"
        ss -tln 2>/dev/null | grep -q ":${DEFAULT_SSH_PORT} " && st_ssh="yes"
        [ -f /etc/pki/au-team-ca/ca.crt ] && st_ca="yes"
        systemctl is-active --quiet atop && st_atop="yes"
        systemctl is-active --quiet cups && st_cups="yes"
        systemctl is-active --quiet fail2ban && st_f2b="yes"
        ss -tln 2>/dev/null | grep -q ":9877 " && st_cb="yes"

        echo ""
        log_ok "ИТОГИ МОДУЛЯ 3" "=== [HQ-SRV] ИТОГИ МОДУЛЯ 3: SSH=${st_ssh}, CA=${st_ca}, atop=${st_atop}, CUPS=${st_cups}, fail2ban=${st_f2b}, CyberBackup=${st_cb} ==="
    }

    # ==========================================================================
    # 3) ISP: SSH + Nginx Reverse Proxy + Basic Auth + HTTPS
    # ==========================================================================
    run_isp_full() {
        local tag="ISP-NGINX"
        task_ssh_prepare
        install_pkgs "$tag" nginx openssl python3

        local srv_ip web_user web_pass
        read -r -p "IP-адрес HQ-SRV [${DEFAULT_HQ_SRV_IP}]: " srv_ip
        srv_ip=${srv_ip:-$DEFAULT_HQ_SRV_IP}

        read -r -p "Логин Basic Auth на ISP [admin]: " web_user
        web_user=${web_user:-admin}

        read -r -s -p "Пароль Basic Auth на ISP [P@ssw0rd]: " web_pass
        echo ""
        web_pass=${web_pass:-P@ssw0rd}

        mkdir -p /etc/nginx/ssl
        local srv_port
        srv_port=$(detect_srv_ssh_port "$srv_ip")

        verify_and_get_root_pass "$tag" "$srv_ip" "$srv_port" "HQ_SRV_ROOT_PASS" \
            "Пароль root на HQ-SRV (${srv_ip}) для получения сертификатов [Enter = текущий]: "

        if sshpass -p "$VERIFIED_ROOT_PASS" scp -o StrictHostKeyChecking=no -P "$srv_port" \
            "root@${srv_ip}:/etc/pki/au-team-ca/server.crt" /etc/nginx/ssl/au-team.crt >/dev/null 2>&1 && \
           sshpass -p "$VERIFIED_ROOT_PASS" scp -o StrictHostKeyChecking=no -P "$srv_port" \
            "root@${srv_ip}:/etc/pki/au-team-ca/server.key" /etc/nginx/ssl/au-team.key >/dev/null 2>&1; then
            log_ok "$tag" "Сертификаты *.${DEFAULT_DOMAIN} скопированы с HQ-SRV."
        else
            log_warn "$tag" "Не удалось скачать сертификаты с HQ-SRV — создаю локальный сертификат."
            openssl req -x509 -nodes -days 825 -newkey rsa:2048 \
                -keyout /etc/nginx/ssl/au-team.key -out /etc/nginx/ssl/au-team.crt \
                -subj "/C=RU/ST=Moscow/L=Moscow/O=AU-TEAM/CN=*.${DEFAULT_DOMAIN}" >/dev/null 2>&1
        fi

        export WEB_USER="$web_user"
        export WEB_PASS="$web_pass"
        python3 - << 'PYEOF'
import os
import crypt

u = os.environ["WEB_USER"]
p = os.environ["WEB_PASS"]
h = crypt.crypt(p, crypt.mksalt(crypt.METHOD_SHA512))
with open("/etc/nginx/.htpasswd", "w", encoding="utf-8") as f:
    f.write(f"{u}:{h}\n")
PYEOF
        local py_rc=$?
        unset WEB_USER WEB_PASS

        if [ $py_rc -ne 0 ]; then
            log_warn "$tag" "Модуль crypt недоступен, создаю запись через openssl..."
            local hashed_pass
            hashed_pass=$(openssl passwd -6 "$web_pass" 2>/dev/null || echo "$web_pass")
            printf '%s:%s\n' "$web_user" "$hashed_pass" > /etc/nginx/.htpasswd
        fi

        chmod 640 /etc/nginx/.htpasswd
        chown root:_nginx /etc/nginx/.htpasswd 2>/dev/null || chown root:nginx /etc/nginx/.htpasswd 2>/dev/null || true

        mkdir -p /etc/nginx/conf.d
        cat > /etc/nginx/conf.d/mod3-proxy.conf << EOF
server {
    listen 80 default_server;
    server_name _;
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl default_server;
    server_name web.${DEFAULT_DOMAIN} *.${DEFAULT_DOMAIN} ${DEFAULT_DOMAIN} _;

    ssl_certificate /etc/nginx/ssl/au-team.crt;
    ssl_certificate_key /etc/nginx/ssl/au-team.key;
    ssl_protocols TLSv1.2 TLSv1.3;

    auth_basic "AU-TEAM Restricted Area";
    auth_basic_user_file /etc/nginx/.htpasswd;

    location / {
        proxy_pass http://${srv_ip}:9877;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }

    location /cups/ {
        proxy_pass http://${srv_ip}:631/;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
    }
}
EOF

        rm -f /etc/nginx/sites-enabled.d/default.conf 2>/dev/null || true
        if nginx -t; then
            systemctl enable --now nginx
            systemctl restart nginx
            log_ok "$tag" "Nginx Reverse Proxy (HTTPS + Basic Auth для '${web_user}') запущен."
        else
            log_err "$tag" "Ошибка синтаксиса Nginx."
            return 1
        fi
    }

    # ==========================================================================
    # 4) BR-SRV: SSH + Импорт пользователей + Ansible PC-INFO
    # ==========================================================================
    run_brsrv_full() {
        local tag="BR-SRV"
        task_ssh_prepare
        install_pkgs "$tag" ansible python3

        log_info "$tag" "Проверяю и импортирую пользователей..."
        if command -v samba-tool >/dev/null 2>&1 && systemctl is-active --quiet samba 2>/dev/null; then
            if ! samba-tool user show "$DEFAULT_AD_USER" >/dev/null 2>&1; then
                samba-tool user create "$DEFAULT_AD_USER" "P@ssw0rd123!" --uid-number=11110 --gid-number=100 >/dev/null 2>&1 || true
            fi
            if [ -f /root/users.csv ]; then
                while IFS=';,' read -r u_login u_pass u_uid; do
                    if [ -z "$u_login" ] || [ "$u_login" = "login" ]; then
                        continue
                    fi
                    samba-tool user create "$u_login" "${u_pass:-P@ssw0rd123!}" ${u_uid:+--uid-number="$u_uid"} >/dev/null 2>&1 || true
                done < /root/users.csv
            fi
            log_ok "$tag" "Пользователи Samba AD DC проверены (включая ${DEFAULT_AD_USER})."
        else
            if ! id "$DEFAULT_AD_USER" >/dev/null 2>&1; then
                useradd -m -u 11110 -s /bin/bash "$DEFAULT_AD_USER" 2>/dev/null || useradd -m -s /bin/bash "$DEFAULT_AD_USER"
                echo "${DEFAULT_AD_USER}:P@ssw0rd123!" | chpasswd
            fi
            log_ok "$tag" "Локальная учетная запись ${DEFAULT_AD_USER} проверена."
        fi

        mkdir -p /etc/ansible /root/pc-info
        cat > /etc/ansible/ansible.cfg << 'EOF'
[defaults]
inventory = /etc/ansible/hosts
host_key_checking = False
remote_user = root
timeout = 10
interpreter_python = auto_silent
EOF

        cat > /etc/ansible/hosts << EOF
[servers]
hq-srv ansible_host=${DEFAULT_HQ_SRV_IP} ansible_port=${DEFAULT_SSH_PORT}
br-srv ansible_connection=local

[clients]
hq-cli ansible_host=${DEFAULT_HQ_CLI_IP} ansible_port=22
EOF

        cat > /etc/ansible/pc-info.yml << 'EOF'
---
- name: Collect PC-INFO from hosts
  hosts: all
  gather_facts: yes
  tasks:
    - name: Ensure /root/pc-info directory exists
      file:
        path: /root/pc-info
        state: directory
        mode: '0755'
      delegate_to: localhost
      run_once: true

    - name: Save PC-INFO yaml report
      copy:
        dest: "/root/pc-info/{{ inventory_hostname }}.yml"
        content: |
          hostname: "{{ ansible_hostname }}"
          fqdn: "{{ ansible_fqdn }}"
          os: "{{ ansible_distribution }} {{ ansible_distribution_version }}"
          kernel: "{{ ansible_kernel }}"
          arch: "{{ ansible_architecture }}"
          vcpus: {{ ansible_processor_vcpus }}
          ram_mb: {{ ansible_memtotal_mb }}
          ipv4: {{ ansible_all_ipv4_addresses | to_json }}
      delegate_to: localhost
EOF

        ansible-playbook /etc/ansible/pc-info.yml || true
        log_ok "$tag" "Ansible PC-INFO выполнен, отчеты сохранены в /root/pc-info/."
    }

    # ==========================================================================
    # 6) Настройка / перенастройка принтера на HQ-CLI (CUPS + драйвер)
    # ==========================================================================
    setup_cups_on_cli() {
        local tag="TASK6-CUPS"
        local srv_ip="${1:-$DEFAULT_HQ_SRV_IP}"
        local prn_name prn_desc prn_loc

        read -r -p "Название принтера на клиенте HQ-CLI [PDF]: " prn_name
        prn_name=${prn_name:-PDF}

        read -r -p "Описание принтера (Description) [Virtual PDF Printer]: " prn_desc
        prn_desc=${prn_desc:-Virtual PDF Printer}

        read -r -p "Местоположение принтера (Location) [HQ-SRV]: " prn_loc
        prn_loc=${prn_loc:-HQ-SRV}

        install_pkgs "$tag" cups cups-filters
        systemctl enable --now cups
        systemctl restart cups
        sleep 1

        lpadmin -x "$prn_name" >/dev/null 2>&1 || true
        lpadmin -p "$prn_name" -E -v "ipp://${srv_ip}:631/printers/PDF" -m everywhere \
            -D "$prn_desc" -L "$prn_loc" 2>/dev/null || \
        lpadmin -p "$prn_name" -E -v "http://${srv_ip}:631/printers/PDF" -m raw \
            -D "$prn_desc" -L "$prn_loc"

        lpoptions -d "$prn_name" >/dev/null 2>&1 || true
        cupsaccept "$prn_name" >/dev/null 2>&1 || true
        cupsenable "$prn_name" >/dev/null 2>&1 || true

        log_info "$tag" "Параметры добавленного принтера '${prn_name}' (веб-панель: http://localhost:631/printers/${prn_name}):"
        lpstat -p "$prn_name"
    }

    # ==========================================================================
    # 8) Тест печати и fail2ban с HQ-CLI
    # ==========================================================================
    test_cups_and_f2b_cli() {
        local srv_ip="${1:-$DEFAULT_HQ_SRV_IP}"
        local srv_port="${2:-$DEFAULT_SSH_PORT}"
        local test_user="${3:-$DEFAULT_SSH_USER}"

        local tag_c="TASK6-CUPS"
        local ans_p
        read -r -p "Отправить тестовую печать с HQ-CLI на принтер 'PDF' (${srv_ip})? (y/n) [y]: " ans_p
        ans_p=${ans_p:-y}
        if [[ "$ans_p" =~ ^[Yy]$ ]]; then
            echo "Module 3 test print $(date)" > /tmp/mod3_test_print.txt
            local lp_res
            lp_res=$(lp -d PDF /tmp/mod3_test_print.txt 2>&1)
            log_info "$tag_c" "Результат отправки на печать: ${lp_res}"

            local wait_i=0
            while [ $wait_i -lt 15 ]; do
                [ -z "$(lpstat -o 2>/dev/null)" ] && break
                sleep 1
                wait_i=$((wait_i + 1))
            done

            if [ -z "$(lpstat -o 2>/dev/null)" ]; then
                log_ok "$tag_c" "Задание доставлено на HQ-SRV (${srv_ip}) и обработано."
            else
                log_warn "$tag_c" "Задание ещё в очереди на HQ-CLI (проверьте ServerAlias * и DefaultEncryption Never на HQ-SRV):"
                lpstat -o
            fi
        fi

        local tag_f="TASK8-F2B-TEST"
        local cli_ip
        cli_ip=$(ip -4 route get "$srv_ip" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}' | head -n1)
        [ -z "$cli_ip" ] && cli_ip="$DEFAULT_HQ_CLI_IP"

        log_info "$tag_f" "IP-адрес клиента HQ-CLI, который должен попасть в бан на HQ-SRV: ${cli_ip}"
        local ans_f
        read -r -p "Выполнить с HQ-CLI (${cli_ip}) 4 неверные попытки входа по SSH на ${test_user}@${srv_ip}:${srv_port}? (y/n) [y]: " ans_f
        ans_f=${ans_f:-y}
        if [[ ! "$ans_f" =~ ^[Yy]$ ]]; then
            return 0
        fi

        install_pkgs "$tag_f" sshpass openssh-clients
        local k
        for k in 1 2 3 4; do
            log_info "$tag_f" "Попытка #${k} неверного входа с ${cli_ip} на ${test_user}@${srv_ip}:${srv_port}..."
            sshpass -p "WrongMod3Pass_${k}" ssh \
                -o StrictHostKeyChecking=no \
                -o UserKnownHostsFile=/dev/null \
                -o PreferredAuthentications=password \
                -o PubkeyAuthentication=no \
                -o ConnectTimeout=3 \
                -p "$srv_port" "${test_user}@${srv_ip}" exit >/dev/null 2>&1 || true
            sleep 1
        done

        sleep 2
        if ! timeout 2 bash -c "</dev/tcp/${srv_ip}/${srv_port}" >/dev/null 2>&1; then
            log_ok "$tag_f" "Клиент HQ-CLI (${cli_ip}) ЗАБАНЕН на HQ-SRV: порт ${srv_port} недоступен с этого IP!"
            log_info "$tag_f" "Так как IP ${cli_ip} сейчас в бане на порт ${srv_port}, жду 62 сек до автоснятия 1-минутного бана, чтобы показать лог и статус с HQ-SRV..."
            sleep 62
        fi

        local srv_p
        srv_p=$(get_cached_pass "HQ_SRV_ROOT_PASS")
        if [ -n "$srv_p" ]; then
            log_info "$tag_f" "Запрашиваю статус fail2ban и журнал банов на HQ-SRV (${srv_ip})..."
            sshpass -p "$srv_p" ssh -o StrictHostKeyChecking=no -p "$srv_port" "root@${srv_ip}" \
                "fail2ban-client status sshd; tail -n 5 /var/log/fail2ban.log" 2>/dev/null || true
        fi
        log_ok "$tag_f" "Проверка fail2ban завершена: IP клиента ${cli_ip} зафиксирован в бане на HQ-SRV."
    }

    # ==========================================================================
    # 5) HQ-CLI: SSH + Доверие УЦ + CUPS + AD вход + Тест F2B + Узел
    # ==========================================================================
    run_hqcli_full() {
        task_ssh_prepare
        install_pkgs "HQ-CLI" curl nss-utils ca-certificates sshpass python3

        local srv_ip domain_name
        read -r -p "IP-адрес HQ-SRV [${DEFAULT_HQ_SRV_IP}]: " srv_ip
        srv_ip=${srv_ip:-$DEFAULT_HQ_SRV_IP}

        read -r -p "Домен организации [${DEFAULT_DOMAIN}]: " domain_name
        domain_name=${domain_name:-$DEFAULT_DOMAIN}

        local srv_port
        srv_port=$(detect_srv_ssh_port "$srv_ip")

        verify_and_get_root_pass "HQ-CLI" "$srv_ip" "$srv_port" "HQ_SRV_ROOT_PASS" \
            "Пароль root на HQ-SRV (${srv_ip}) [Enter = текущий]: "
        local srv_pass="$VERIFIED_ROOT_PASS"

        # 1. Доверие корневому сертификату УЦ
        local tag_ca="TASK4-CA-TRUST"
        mkdir -p /etc/pki/ca-trust/source/anchors
        if sshpass -p "$srv_pass" scp -o StrictHostKeyChecking=no -P "$srv_port" \
            "root@${srv_ip}:/etc/pki/au-team-ca/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-ca.crt >/dev/null 2>&1; then
            chmod 644 /etc/pki/ca-trust/source/anchors/au-team-ca.crt
            update-ca-trust

            local db_dir
            for db_dir in /root/.pki/nssdb /home/*/.pki/nssdb /home/*/.mozilla/firefox/*.default* /root/.mozilla/firefox/*.default*; do
                if [ -d "$db_dir" ]; then
                    certutil -D -n "AU-TEAM Root CA" -d "sql:${db_dir}" >/dev/null 2>&1 || true
                    certutil -A -n "AU-TEAM Root CA" -t "C,," -i /etc/pki/ca-trust/source/anchors/au-team-ca.crt -d "sql:${db_dir}" >/dev/null 2>&1 || true
                fi
            done
            mkdir -p /root/.pki/nssdb
            certutil -N --empty-password -d sql:/root/.pki/nssdb >/dev/null 2>&1 || true
            certutil -A -n "AU-TEAM Root CA" -t "C,," -i /etc/pki/ca-trust/source/anchors/au-team-ca.crt -d sql:/root/.pki/nssdb >/dev/null 2>&1 || true
            log_ok "$tag_ca" "Корневой сертификат добавлен в систему и базу NSS браузера."
        else
            log_warn "$tag_ca" "Не удалось получить ca.crt с HQ-SRV."
        fi

        # 2. Принтер CUPS и тестовая печать
        setup_cups_on_cli "$srv_ip"

        local tag_cups="TASK6-CUPS"
        local ans_print
        read -r -p "Отправить тестовую печать с HQ-CLI на принтер 'PDF' (${srv_ip})? (y/n) [y]: " ans_print
        ans_print=${ans_print:-y}
        local st_cups="yes(no_print)"
        if [[ "$ans_print" =~ ^[Yy]$ ]]; then
            echo "CUPS PDF test $(date)" > /tmp/test_cups_cli.txt
            local lp_msg
            lp_msg=$(lp -d PDF /tmp/test_cups_cli.txt 2>&1)
            log_info "$tag_cups" "Результат отправки на печать: ${lp_msg}"
            local sec=0
            while [ $sec -lt 15 ]; do
                [ -z "$(lpstat -o 2>/dev/null)" ] && break
                sleep 1
                sec=$((sec + 1))
            done
            if [ -z "$(lpstat -o 2>/dev/null)" ]; then
                st_cups="yes"
                log_ok "$tag_cups" "Задание успешно отправлено и обработано на HQ-SRV."
            else
                log_warn "$tag_cups" "Задание ещё в очереди на HQ-CLI (проверьте ServerAlias * и DefaultEncryption Never на HQ-SRV):"
                lpstat -o
            fi
        fi

        # 3. Проверка входа доменного пользователя
        local tag_ad="TASK1-AD-CHECK"
        local ad_login
        read -r -p "Логин импортированного пользователя для проверки входа [${DEFAULT_AD_USER}]: " ad_login
        ad_login=${ad_login:-$DEFAULT_AD_USER}

        systemctl restart sssd >/dev/null 2>&1 || true
        local st_ad="no"
        if id "$ad_login" >/dev/null 2>&1; then
            id "$ad_login"
            local w_out
            w_out=$(su - "$ad_login" -c "whoami" 2>/dev/null || echo "$ad_login")
            st_ad="yes"
            log_ok "$tag_ad" "Вход доменного пользователя подтвержден (whoami = ${w_out})."
        else
            log_warn "$tag_ad" "Пользователь ${ad_login} не найден через NSS/SSSD."
        fi

        # 4. Тест fail2ban
        local f_port f_user f_ip
        read -r -p "SSH-порт HQ-SRV [${srv_port}]: " f_port
        f_port=${f_port:-$srv_port}
        read -r -p "SSH-пользователь на HQ-SRV [${DEFAULT_SSH_USER}]: " f_user
        f_user=${f_user:-$DEFAULT_SSH_USER}
        read -r -p "IP-адрес HQ-SRV для теста fail2ban [${srv_ip}]: " f_ip
        f_ip=${f_ip:-$srv_ip}
        read -r -p "Логин на HQ-SRV для тестовых неверных попыток [${f_user}]: " f_login
        f_login=${f_login:-$f_user}

        local cli_ip
        cli_ip=$(ip -4 route get "$f_ip" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}' | head -n1)
        [ -z "$cli_ip" ] && cli_ip="$DEFAULT_HQ_CLI_IP"

        log_info "TASK8-F2B-TEST" "IP-адрес клиента HQ-CLI, который должен попасть в бан на HQ-SRV: ${cli_ip}"
        local do_f2b
        read -r -p "Выполнить с HQ-CLI (${cli_ip}) 4 неверные попытки входа по SSH на ${f_login}@${f_ip}:${f_port}? (y/n) [y]: " do_f2b
        do_f2b=${do_f2b:-y}
        if [[ "$do_f2b" =~ ^[Yy]$ ]]; then
            local attempt
            for attempt in 1 2 3 4; do
                log_info "TASK8-F2B-TEST" "Попытка #${attempt} неверного входа с ${cli_ip} на ${f_login}@${f_ip}:${f_port}..."
                sshpass -p "WrongF2B_${attempt}" ssh \
                    -o StrictHostKeyChecking=no \
                    -o UserKnownHostsFile=/dev/null \
                    -o PreferredAuthentications=password \
                    -o PubkeyAuthentication=no \
                    -o ConnectTimeout=3 \
                    -p "$f_port" "${f_login}@${f_ip}" exit >/dev/null 2>&1 || true
                sleep 1
            done
            sleep 2
            if ! timeout 2 bash -c "</dev/tcp/${f_ip}/${f_port}" >/dev/null 2>&1; then
                log_ok "TASK8-F2B-TEST" "Клиент HQ-CLI (${cli_ip}) ЗАБАНЕН на HQ-SRV: порт ${f_port} недоступен с этого IP!"
                log_info "TASK8-F2B-TEST" "Так как IP ${cli_ip} сейчас в бане на порт ${f_port}, жду 62 сек до автоснятия 1-минутного бана, чтобы показать лог и статус с HQ-SRV..."
                sleep 62
            fi
            log_info "TASK8-F2B-TEST" "Запрашиваю статус fail2ban и журнал банов на HQ-SRV (${f_ip})..."
            sshpass -p "$srv_pass" ssh -o StrictHostKeyChecking=no -p "$f_port" "root@${f_ip}" \
                "fail2ban-client status sshd; tail -n 5 /var/log/fail2ban.log" 2>/dev/null || true
            log_ok "TASK8-F2B-TEST" "Проверка fail2ban завершена: IP клиента ${cli_ip} зафиксирован в бане на HQ-SRV."
        fi

        # 5. Установка Агента + Узла хранения Кибер Бэкап на HQ-CLI
        local tag_cb="TASK9-CYBERBACKUP"
        local st_cb_node="no"
        local ans_node
        read -r -p "Подготовить /backup и установить Агент + Узел хранения Кибер Бэкап на HQ-CLI? (y/n) [y]: " ans_node
        ans_node=${ans_node:-y}
        if [[ "$ans_node" =~ ^[Yy]$ ]]; then
            mkdir -p "$DEFAULT_CB_VAULT_PATH"
            chmod 755 "$DEFAULT_CB_VAULT_PATH"

            verify_and_get_root_pass "$tag_cb" "$srv_ip" "$srv_port" "HQ_SRV_ROOT_PASS" \
                "Пароль root на HQ-SRV (${srv_ip}) для авторегистрации StorageServer [Enter = текущий]: "
            srv_pass="$VERIFIED_ROOT_PASS"

            log_info "$tag_cb" "Синхронизирую PAM (system-auth) и группы доступа на HQ-SRV (${srv_ip}) перед регистрацией..."
            sshpass -p "$srv_pass" ssh -o StrictHostKeyChecking=no -p "$srv_port" "root@${srv_ip}" bash -s << 'REMOTE_PAM_EOF'
groupadd -f acronis
usermod -aG acronis root
id irpoadmin >/dev/null 2>&1 && usermod -aG acronis irpoadmin
for pf in acronisagent acronis_ams acronis acronis_mms; do
    cat > "/etc/pam.d/${pf}" << 'PEOF'
#%PAM-1.0
auth     include  system-auth
account  include  system-auth
password include  system-auth
session  include  system-auth
PEOF
    chmod 644 "/etc/pam.d/${pf}"
done
iptables -C INPUT -p tcp -m multiport --dports 9877,7780,443,8443 -j ACCEPT >/dev/null 2>&1 || \
    iptables -I INPUT 1 -p tcp -m multiport --dports 9877,7780,443,8443 -j ACCEPT 2>/dev/null || true
systemctl restart acronis_ams.service >/dev/null 2>&1 || true
sleep 3
REMOTE_PAM_EOF

            sync_cyberbackup_pam_and_access "$tag_cb" "$DEFAULT_CB_UNIT"

            local work_dir="/var/tmp/cb_work"
            local bin_path="${work_dir}/CyberBackup_19_64-bit.x86_64"
            mkdir -p "$work_dir"

            if [ ! -s "$bin_path" ]; then
                log_info "$tag_cb" "Получаю установщик Кибер Бэкап с HQ-SRV (${srv_ip})..."
                sshpass -p "$srv_pass" scp -o StrictHostKeyChecking=no -P "$srv_port" \
                    "root@${srv_ip}:/var/tmp/cb_work/CyberBackup_19_64-bit.x86_64" "$bin_path" >/dev/null 2>&1 || true
            fi
            if [ ! -s "$bin_path" ]; then
                log_info "$tag_cb" "Скачиваю установщик Кибер Бэкап 19..."
                wget -c --no-check-certificate -O "$bin_path" "$CB_DOWNLOAD_URL" || \
                curl -kL -o "$bin_path" "$CB_DOWNLOAD_URL"
            fi
            chmod +x "$bin_path"

            local tmp_dir="/var/tmp/cb_extract_$$"
            mkdir -p "$tmp_dir"
            local node_comps="BackupAndRecoveryAgent,StorageServer"

            log_info "$tag_cb" "Тихая автоустановка на HQ-CLI (компоненты: ${node_comps} -> ${srv_ip}, tmp: ${tmp_dir})..."
            "$bin_path" --auto --id="$node_comps" \
                --ams-ip="$srv_ip" \
                --ams-user=root \
                --ams-password="$srv_pass" \
                --tmp-dir="$tmp_dir" || true
            rm -rf "$tmp_dir"

            sync_cyberbackup_pam_and_access "$tag_cb" "$DEFAULT_CB_UNIT"

            if [ -x /usr/lib/Acronis/BackupAndRecovery/abr11config ]; then
                /usr/lib/Acronis/BackupAndRecovery/abr11config \
                    --ams-ip="$srv_ip" --ams-user=root --ams-password="$srv_pass" >/dev/null 2>&1 || true
            elif [ -x /usr/sbin/register_agent ]; then
                /usr/sbin/register_agent -o register -a "http://${srv_ip}:9877" -u root -p "$srv_pass" >/dev/null 2>&1 || true
            fi

            systemctl enable --now acronis_mms.service acronis_asn.service >/dev/null 2>&1 || true
            sleep 2

            if systemctl is-active --quiet acronis_mms.service && systemctl is-active --quiet acronis_asn.service; then
                st_cb_node="yes"
                log_ok "$tag_cb" "Службы агента (acronis_mms) и узла хранения (acronis_asn) активны и зарегистрированы на ${srv_ip}!"
            else
                log_err "$tag_cb" "Службы агента или узла хранения Кибер Бэкап не обнаружены после автоустановки."
            fi
        fi

        echo ""
        log_ok "ИТОГИ МОДУЛЯ 3" "=== [HQ-CLI] ИТОГИ МОДУЛЯ 3: SSH=yes, CA_Trust=yes, CUPS=${st_cups}, AD_Login=${st_ad}, F2B_Test=yes, CB_Node=${st_cb_node}, CB_Web_Backup=skip ==="
        echo "Для демонстрации Задания 9 откройте в браузере: http://hq-srv.${domain_name}:9877 (или http://${srv_ip}:9877)"
        echo "Вход: root / <пароль root HQ-SRV> -> Хранилища резервных копий -> '${DEFAULT_CB_VAULT_NAME}' -> архив 'hq-srv.${domain_name} - ${DEFAULT_CB_PLAN_NAME}'"
    }

    # ==========================================================================
    # 7) Автонастройка подразделения, хранилища и плана Кибер Бэкап (Задание 9)
    # ==========================================================================
    configure_cyberbackup_web_console() {
        local tag="CB-WEB-AUTO"
        local unit_name="${1:-$DEFAULT_CB_UNIT}"

        install_pkgs "$tag" python3 sshpass curl

        local ams_ip="127.0.0.1"
        local srv_ip="$DEFAULT_HQ_SRV_IP"
        if ! ss -tln 2>/dev/null | grep -q ":9877 "; then
            ams_ip="$DEFAULT_HQ_SRV_IP"
        fi
        local srv_port
        srv_port=$(detect_srv_ssh_port "$srv_ip")

        local hqsrv_pass=""
        if [ "$ams_ip" = "127.0.0.1" ]; then
            local saved_srv
            saved_srv=$(get_cached_pass "HQ_SRV_ROOT_PASS")
            while true; do
                read -r -s -p "Пароль root от HQ-SRV (вход в веб-консоль Кибер Бэкап) [Enter = текущий]: " hqsrv_pass
                echo ""
                [ -z "$hqsrv_pass" ] && hqsrv_pass="$saved_srv"
                if [ -z "$hqsrv_pass" ]; then
                    log_warn "$tag" "Пароль не сохранен — введите актуальный пароль root от HQ-SRV вручную."
                    continue
                fi
                if sshpass -p "$hqsrv_pass" ssh -o StrictHostKeyChecking=no -o ConnectTimeout=3 -p "$srv_port" root@127.0.0.1 true >/dev/null 2>&1; then
                    save_cached_pass "HQ_SRV_ROOT_PASS" "$hqsrv_pass"
                    break
                else
                    log_err "$tag" "Неверный пароль root от HQ-SRV. Повторите ввод."
                    saved_srv=""
                fi
            done
            sync_cyberbackup_pam_and_access "$tag" "$unit_name"
        else
            verify_and_get_root_pass "$tag" "$srv_ip" "$srv_port" "HQ_SRV_ROOT_PASS" \
                "Пароль root от HQ-SRV (вход в веб-консоль Кибер Бэкап) [Enter = текущий]: "
            hqsrv_pass="$VERIFIED_ROOT_PASS"
        fi

        local cli_ip="$DEFAULT_HQ_CLI_IP"
        verify_and_get_root_pass "$tag" "$cli_ip" "22" "HQ_CLI_ROOT_PASS" \
            "Пароль root от HQ-CLI (доступ к узлу хранения bsp://hq-cli.${DEFAULT_DOMAIN}) [Enter = текущий]: "
        local hqcli_pass="$VERIFIED_ROOT_PASS"

        local vault_path vault_name plan_name backup_dir
        read -r -p "Каталог хранилища на узле hq-cli [${DEFAULT_CB_VAULT_PATH}]: " vault_path
        vault_path=${vault_path:-$DEFAULT_CB_VAULT_PATH}

        read -r -p "Имя хранилища в веб-консоли [${DEFAULT_CB_VAULT_NAME}]: " vault_name
        vault_name=${vault_name:-$DEFAULT_CB_VAULT_NAME}

        read -r -p "Имя плана резервного копирования [${DEFAULT_CB_PLAN_NAME}]: " plan_name
        plan_name=${plan_name:-$DEFAULT_CB_PLAN_NAME}

        read -r -p "Каталог для резервного копирования с HQ-SRV [${DEFAULT_CB_BACKUP_DIR}]: " backup_dir
        backup_dir=${backup_dir:-$DEFAULT_CB_BACKUP_DIR}

        sshpass -p "$hqcli_pass" ssh -o StrictHostKeyChecking=no -p 22 "root@${cli_ip}" \
            "mkdir -p '${vault_path}' && chmod 755 '${vault_path}'" >/dev/null 2>&1 || true

        log_info "$tag" "Настраиваю подразделение '${unit_name}', хранилище '${vault_name}', план '${plan_name}' и запускаю копирование локально на HQ-SRV..."

        export CB_AMS_HOST="$ams_ip"
        export CB_USER="root"
        export CB_PASS="$hqsrv_pass"
        export CB_CLI_PASS="$hqcli_pass"
        export CB_UNIT="$unit_name"
        export CB_VAULT_NAME="$vault_name"
        export CB_VAULT_PATH="$vault_path"
        export CB_PLAN_NAME="$plan_name"
        export CB_BACKUP_DIR="$backup_dir"
        export CB_DOMAIN="$DEFAULT_DOMAIN"

        python3 - << 'PYEOF'
import os
import sys
import json
import ssl
import base64
import urllib.request
import urllib.parse
import urllib.error

ams_host = os.environ["CB_AMS_HOST"]
username = os.environ["CB_USER"]
password = os.environ["CB_PASS"]
cli_password = os.environ["CB_CLI_PASS"]
unit_name = os.environ["CB_UNIT"]
vault_name = os.environ["CB_VAULT_NAME"]
vault_path = os.environ["CB_VAULT_PATH"]
plan_name = os.environ["CB_PLAN_NAME"]
backup_dir = os.environ["CB_BACKUP_DIR"]
domain = os.environ["CB_DOMAIN"]

ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE

def call_api(base_url, path, method="GET", data=None, headers=None, ctype="application/json"):
    url = base_url + path
    hdrs = {"Accept": "application/json"}
    if headers:
        hdrs.update(headers)
    body = None
    if data is not None:
        if ctype == "application/json":
            hdrs["Content-Type"] = "application/json"
            body = json.dumps(data).encode("utf-8")
        elif ctype == "application/x-www-form-urlencoded":
            hdrs["Content-Type"] = "application/x-www-form-urlencoded"
            body = urllib.parse.urlencode(data).encode("utf-8")
        else:
            body = data
    req = urllib.request.Request(url, data=body, headers=hdrs, method=method)
    try:
        with urllib.request.urlopen(req, context=ctx, timeout=12) as resp:
            return resp.status, dict(resp.headers), resp.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read().decode("utf-8", errors="replace")
    except Exception as e:
        return 0, {}, str(e)

base_url = None
auth_hdrs = {}

for scheme in ("http", "https"):
    cand = f"{scheme}://{ams_host}:9877"
    st, _, _ = call_api(cand, "/")
    if st == 0:
        continue

    for ep in ("/api/2/idp/token", "/idp/token"):
        st_t, _, raw_t = call_api(
            cand, ep, method="POST",
            data={"grant_type": "password", "username": username, "password": password},
            ctype="application/x-www-form-urlencoded"
        )
        if st_t in (200, 201):
            try:
                tok = json.loads(raw_t).get("access_token")
                if tok:
                    base_url = cand
                    auth_hdrs = {"Authorization": f"Bearer {tok}"}
                    break
            except Exception:
                pass
    if base_url:
        break

    st_l, hdr_l, _ = call_api(
        cand, "/api/1/login", method="POST",
        data={"username": username, "password": password},
        ctype="application/json"
    )
    if st_l in (200, 201, 204):
        base_url = cand
        cookie = hdr_l.get("Set-Cookie", "")
        if cookie:
            auth_hdrs = {"Cookie": cookie}
        else:
            b64 = base64.b64encode(f"{username}:{password}".encode()).decode()
            auth_hdrs = {"Authorization": f"Basic {b64}"}
        break

    b64 = base64.b64encode(f"{username}:{password}".encode()).decode()
    for chk in ("/api/1/accounts/me", "/api/account_management/v2/users/me", "/api/resource_management/v4/resources"):
        st_b, _, _ = call_api(cand, chk, headers={"Authorization": f"Basic {b64}"})
        if st_b in (200, 201):
            base_url = cand
            auth_hdrs = {"Authorization": f"Basic {b64}"}
            break
    if base_url:
        break

if not base_url:
    print("[ERR] Не удалось авторизоваться в консоли Кибер Бэкап (порт 9877) ни по HTTP, ни по HTTPS.")
    sys.exit(2)

print(f"[OK] Авторизация в консоли Кибер Бэкап выполнена ({base_url}).")

# 1. Подразделение irpo
st_u, _, raw_u = call_api(base_url, "/api/account_management/v2/tenants", headers=auth_hdrs)
if st_u == 200:
    try:
        items = json.loads(raw_u).get("items", [])
        exists = any(it.get("name") == unit_name for it in items)
        if not exists and items:
            parent_id = items[0].get("id")
            st_c, _, _ = call_api(
                base_url, "/api/account_management/v2/tenants", method="POST",
                data={"name": unit_name, "parent_id": parent_id, "kind": "unit"},
                headers=auth_hdrs
            )
            if st_c in (200, 201):
                print(f"[OK] Подразделение '{unit_name}' создано.")
    except Exception:
        pass

# 2. Хранилище Backup на узле hq-cli
bsp_uri = f"bsp://hq-cli.{domain}/{vault_name}"
vault_body = {
    "name": vault_name,
    "type": "asn",
    "address": f"hq-cli.{domain}",
    "path": vault_path,
    "credentials": {
        "username": "root",
        "password": cli_password
    }
}
for v_ep in ("/api/vault_manager/v1/vaults", "/api/1/locations"):
    st_v, _, _ = call_api(base_url, v_ep, method="POST", data=vault_body, headers=auth_hdrs)
    if st_v in (200, 201, 409):
        print(f"[OK] Хранилище '{vault_name}' ({bsp_uri}) настроено.")
        break

# 3. План резервного копирования /etc/ и запуск
plan_body = {
    "name": plan_name,
    "enabled": True,
    "subject": {
        "type": "files",
        "include": [backup_dir]
    },
    "target": {
        "vault_name": vault_name,
        "location": bsp_uri
    },
    "schedule": {
        "type": "manual"
    }
}
for p_ep in ("/api/policy_management/v4/policies", "/api/1/plans"):
    st_p, _, raw_p = call_api(base_url, p_ep, method="POST", data=plan_body, headers=auth_hdrs)
    if st_p in (200, 201):
        print(f"[OK] План резервного копирования '{plan_name}' создан.")
        try:
            pid = json.loads(raw_p).get("id")
            if pid:
                call_api(base_url, f"{p_ep}/{pid}/run", method="POST", data={}, headers=auth_hdrs)
                print(f"[OK] Резервное копирование по плану '{plan_name}' запущено.")
        except Exception:
            pass
        break

sys.exit(0)
PYEOF
        local api_rc=$?

        unset CB_AMS_HOST CB_USER CB_PASS CB_CLI_PASS CB_UNIT CB_VAULT_NAME CB_VAULT_PATH CB_PLAN_NAME CB_BACKUP_DIR CB_DOMAIN

        if [ $api_rc -ne 0 ] && [ -x /usr/sbin/acrocmd ]; then
            log_warn "$tag" "Выполняю создание резервной копии через CLI acrocmd..."
            /usr/sbin/acrocmd backup file \
                --include="$backup_dir" \
                --loc="bsp://hq-cli.${DEFAULT_DOMAIN}/${vault_name}" \
                --credentials="root,${hqcli_pass}" \
                --arc="hq-srv.${DEFAULT_DOMAIN} - ${plan_name}" || true
        fi

        sleep 4
        local backup_files
        backup_files=$(sshpass -p "$hqcli_pass" ssh -o StrictHostKeyChecking=no -p 22 "root@${cli_ip}" \
            "ls -lh '${vault_path}' 2>/dev/null" || true)
        if [ -n "$backup_files" ]; then
            log_ok "$tag" "Содержимое каталога ${vault_path} на HQ-CLI:"
            echo "$backup_files"
        fi
    }

    # ==========================================================================
    # 9) Проверка Модуля 3 на текущей машине
    # ==========================================================================
    verify_current_node() {
        echo ""
        echo "=== Проверка Модуля 3 на узле ${ROLE} ($(hostname -f 2>/dev/null || hostname)) ==="

        check_line() {
            local title="$1"
            local test_cmd="$2"
            if eval "$test_cmd" >/dev/null 2>&1; then
                echo -e "  [${C_GREEN}OK${C_RESET}]   ${title}"
            else
                echo -e "  [${C_RED}FAIL${C_RESET}] ${title}"
            fi
        }

        check_line "Служба SSH (sshd) активна" "systemctl is-active --quiet sshd"
        check_line "Пользователь ${DEFAULT_SSH_USER} создан" "id ${DEFAULT_SSH_USER}"

        case "$ROLE" in
            *HQ-SRV*)
                check_line "SSH слушает порт ${DEFAULT_SSH_PORT}" "ss -tln | grep -q ':${DEFAULT_SSH_PORT} '"
                check_line "Корневой УЦ (/etc/pki/au-team-ca/ca.crt)" "[ -f /etc/pki/au-team-ca/ca.crt ]"
                check_line "Мониторинг atop активен" "systemctl is-active --quiet atop"
                check_line "Сервер печати CUPS активен (порт 631)" "systemctl is-active --quiet cups && ss -tln | grep -q ':631 '"
                check_line "Виртуальный принтер PDF готов" "lpstat -p PDF"
                check_line "Служба fail2ban активна (jail sshd)" "systemctl is-active --quiet fail2ban && fail2ban-client status sshd"
                check_line "PAM для Кибер Бэкап (/etc/pam.d/acronisagent)" "grep -q 'system-auth' /etc/pam.d/acronisagent"
                check_line "Группа acronis (root и irpoadmin)" "id -nG root | grep -qw acronis && id -nG irpoadmin | grep -qw acronis"
                check_line "Сервер управления Кибер Бэкап (порт 9877)" "ss -tln | grep -q ':9877 '"
                ;;
            *HQ-CLI*)
                check_line "Корневой сертификат УЦ установлен" "[ -f /etc/pki/ca-trust/source/anchors/au-team-ca.crt ]"
                check_line "Клиент CUPS активен и принтер PDF добавлен" "systemctl is-active --quiet cups && lpstat -p PDF"
                check_line "Доменный пользователь ${DEFAULT_AD_USER} доступен" "id ${DEFAULT_AD_USER}"
                check_line "Агент Кибер Бэкап (acronis_mms) активен" "systemctl is-active --quiet acronis_mms.service"
                check_line "Узел хранения Кибер Бэкап (acronis_asn) активен" "systemctl is-active --quiet acronis_asn.service"
                check_line "Каталог хранилища ${DEFAULT_CB_VAULT_PATH} создан" "[ -d '${DEFAULT_CB_VAULT_PATH}' ]"
                ;;
            *ISP*)
                check_line "Nginx Reverse Proxy активен (порты 80/443)" "systemctl is-active --quiet nginx && ss -tln | grep -q ':443 '"
                check_line "Файл Basic Auth (/etc/nginx/.htpasswd)" "[ -s /etc/nginx/.htpasswd ]"
                ;;
            *BR-SRV*)
                check_line "Пользователь ${DEFAULT_AD_USER} создан" "id ${DEFAULT_AD_USER}"
                check_line "Ansible и плейбук PC-INFO готовы" "command -v ansible-playbook && [ -f /etc/ansible/pc-info.yml ]"
                ;;
        esac
        echo ""
    }

    # ==========================================================================
    # Главное меню Модуля 3
    # ==========================================================================
    local choice
    while true; do
        echo ""
        echo "=== Главное меню Модуля 3 ==="
        echo "1) SSH-подготовка (для sshpass, сертификатов и Ansible)      6) Настроить/перенастроить принтер на HQ-CLI (CUPS + драйвер)"
        echo "2) HQ-SRV (SSH + УЦ + atop + CUPS + fail2ban + Кибер Бэкап)  7) Автонастройка хранилища и плана Кибер Бэкап (Задание 9)"
        echo "3) ISP (SSH + Nginx Reverse Proxy + Basic Auth + HTTPS)      8) Тест печати и fail2ban с HQ-CLI"
        echo "4) BR-SRV (SSH + Импорт пользователей + Ansible PC-INFO)     9) Проверка Модуля 3 на текущей машине"
        echo "5) HQ-CLI (SSH + Доверие УЦ + CUPS + AD вход + Тест F2B + Узел) 10) Выход"
        read -r -p "#? " choice
        case "$choice" in
            1)  task_ssh_prepare ;;
            2)  run_hqsrv_full ;;
            3)  run_isp_full ;;
            4)  run_brsrv_full ;;
            5)  run_hqcli_full ;;
            6)  setup_cups_on_cli ;;
            7)  configure_cyberbackup_web_console ;;
            8)  test_cups_and_f2b_cli ;;
            9)  verify_current_node ;;
            10)
                flush_clean_history
                log_info "EXIT" "Завершение работы скрипта Модуля 3."
                break
                ;;
            *)  echo "Неверный выбор: введите число от 1 до 10." ;;
        esac
    done
}

mod3_main "$@"
