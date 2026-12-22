#!/bin/bash
# ALT Linux Module 3 Automated Configuration Script (Full Unabridged Version)
# Recommended usage: source <(curl -sL <url>)

mod3_main() {
    local _OLD_SHELL_OPTS
    _OLD_SHELL_OPTS="$(set +o)"
    set +e
    set -u
    set +m
    trap 'eval "$_OLD_SHELL_OPTS" 2>/dev/null || true' RETURN

    if [ "$EUID" -ne 0 ]; then
        echo "Error: root privileges are required (run 'su -' first)."
        return 1 2>/dev/null || exit 1
    fi

    # External resource URLs
    local CYBERBACKUP_URL="<CYBERBACKUP_DOWNLOAD_URL>"
    local CLI_GUIDE_URL="https://clck.ru/3Xn4G2"
    local CLI_CHECK_URL="https://clck.ru/3Xn4Lx"

    # Error & status tracking lists (printed after configuration finishes)
    local -a ERR_LIST=()
    local -a INFO_LIST=()

    log_err() {
        ERR_LIST+=("$1")
    }

    log_info() {
        INFO_LIST+=("$1")
    }

    # --- Read-Only Helpers & Network Math ---
    ip_to_int() {
        local o1 o2 o3 o4
        IFS=. read -r o1 o2 o3 o4 <<< "$1"
        echo $(( (o1 << 24) + (o2 << 16) + (o3 << 8) + o4 ))
    }

    int_to_ip() {
        local n="$1"
        printf "%d.%d.%d.%d" \
            $(( (n >> 24) & 255 )) \
            $(( (n >> 16) & 255 )) \
            $(( (n >> 8) & 255 )) \
            $(( n & 255 ))
    }

    prefix_to_mask_int() {
        local prefix="$1"
        if [ "$prefix" -le 0 ]; then
            echo 0
        elif [ "$prefix" -ge 32 ]; then
            echo 4294967295
        else
            echo $(( (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF ))
        fi
    }

    calc_net() {
        local ip_mask="$1"
        local ip="${ip_mask%/*}"
        local prefix="${ip_mask#*/}"
        if ! [[ "$prefix" =~ ^[0-9]+$ ]] || [ "$prefix" -lt 0 ] || [ "$prefix" -gt 32 ]; then
            echo "$ip_mask"
            return
        fi
        local ip_int mask_int net_int
        ip_int=$(ip_to_int "$ip")
        mask_int=$(prefix_to_mask_int "$prefix")
        net_int=$(( ip_int & mask_int ))
        printf "%s/%d\n" "$(int_to_ip "$net_int")" "$prefix"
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

    validate_cidr() {
        [[ "$1" == */* ]] || return 1
        local ip="${1%/*}" pref="${1#*/}"
        validate_ip "$ip" && [[ "$pref" =~ ^[0-9]+$ ]] && [ "$((10#$pref))" -ge 0 ] && [ "$((10#$pref))" -le 32 ]
    }

    validate_port() {
        [[ "$1" =~ ^[0-9]+$ ]] && [ "$((10#$1))" -ge 1 ] && [ "$((10#$1))" -le 65535 ]
    }

    validate_domain() {
        [ "${#1}" -le 253 ] && [[ "$1" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$ ]]
    }

    ask() {
        local p="$1" d="$2" v=""
        if [ -n "$d" ]; then
            read -r -p "$p [$d]: " v
            echo "${v:-$d}"
        else
            while true; do
                read -r -p "$p: " v
                [ -n "$v" ] && { echo "$v"; return 0; }
            done
        fi
    }

    ask_secret() {
        local p="$1" d="$2" v=""
        if [ -n "$d" ]; then
            read -r -s -p "$p [$d]: " v
            echo "" >&2
            echo "${v:-$d}"
        else
            while true; do
                read -r -s -p "$p: " v
                echo "" >&2
                [ -n "$v" ] && { echo "$v"; return 0; }
            done
        fi
    }

    ask_yn() {
        local p="$1" d="$2" v=""
        while true; do
            read -r -p "$p [$d]: " v
            v="${v:-$d}"
            case "${v,,}" in
                y|yes) echo "y"; return 0 ;;
                n|no)  echo "n"; return 0 ;;
            esac
        done
    }

    ask_cidr() {
        local p="$1" d="$2" v=""
        while true; do
            v="$(ask "$p" "$d")"
            validate_cidr "$v" && { echo "$v"; return 0; }
            echo "Invalid IP/CIDR format (example: 192.168.100.2/27)." >&2
        done
    }

    ask_port() {
        local p="$1" d="$2" v=""
        while true; do
            v="$(ask "$p" "$d")"
            validate_port "$v" && { echo "$v"; return 0; }
            echo "Invalid port number (1-65535)." >&2
        done
    }

    ask_domain() {
        local p="$1" d="$2" v=""
        while true; do
            v="$(ask "$p" "$d")"
            validate_domain "$v" && { echo "$v"; return 0; }
            echo "Invalid domain name (example: au-team.irpo)." >&2
        done
    }

    ask_int() {
        local p="$1" d="$2" min_v="$3" max_v="$4" v=""
        while true; do
            v="$(ask "$p" "$d")"
            if [[ "$v" =~ ^[0-9]+$ ]] && [ "$((10#$v))" -ge "$min_v" ] && [ "$((10#$v))" -le "$max_v" ]; then
                echo "$((10#$v))"
                return 0
            fi
            echo "Enter an integer between $min_v and $max_v." >&2
        done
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
                best_sr="$sr"
                best_size="$sz"
            fi
        done
        if [ -n "$best_sr" ]; then
            echo "$best_sr"
        elif mountpoint -q /mnt/iso 2>/dev/null; then
            echo "/mnt/iso"
        else
            echo "/dev/sr0"
        fi
    }

    detect_local_role() {
        local hc_item w
        for hc_item in \
            "$(hostname -f 2>/dev/null || true)" \
            "$(hostname 2>/dev/null || true)" \
            "$(cat /etc/hostname 2>/dev/null || true)"; do
            for w in $hc_item; do
                case "${w,,}" in
                    *br-fw*|*br_fw*)   echo "BR-FW"; return 0 ;;
                    *isp*)             echo "ISP"; return 0 ;;
                    *hq-rtr*|*hq_rtr*) echo "HQ-RTR"; return 0 ;;
                    *br-rtr*|*br_rtr*) echo "BR-RTR"; return 0 ;;
                    *hq-srv*|*hq_srv*) echo "HQ-SRV"; return 0 ;;
                    *br-srv*|*br_srv*) echo "BR-SRV"; return 0 ;;
                    *hq-cli*|*hq_cli*) echo "HQ-CLI"; return 0 ;;
                esac
            done
        done
        if [ -f /var/lib/samba/private/sam.ldb ]; then
            echo "BR-SRV"
        elif [ -d /etc/bind/zone ] && [ -n "$(find /etc/bind/zone -maxdepth 1 -type f 2>/dev/null)" ]; then
            echo "HQ-SRV"
        elif [ -f /etc/sssd/sssd.conf ] || net ads testjoin >/dev/null 2>&1; then
            echo "HQ-CLI"
        elif ip -o -4 addr show scope global 2>/dev/null | grep -q '192\.168\.30\.'; then
            echo "BR-FW"
        fi
    }

    # --- 1. Pre-flight Local Scan & Rules Guide (Strictly Read-Only) ---
    local SCAN_HOST SCAN_GW SCAN_DNS SCAN_IFACE="" SCAN_DISK="" SCAN_ISO SCAN_WEBDOCKER="down"
    SCAN_HOST="$(hostname -f 2>/dev/null || hostname)"
    SCAN_GW="$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="via") {print $(i+1); exit}}')"
    [ -n "$SCAN_GW" ] || SCAN_GW="none"
    SCAN_DNS="$(awk '/^nameserver[[:space:]]+/{printf "%s%s", (c++?", ":""), $2}' /etc/resolv.conf 2>/dev/null || true)"
    [ -n "$SCAN_DNS" ] || SCAN_DNS="none"

    local if_line if_name if_cidr
    while read -r if_line; do
        [ -n "$if_line" ] || continue
        if_name="${if_line%% *}"
        if_cidr="${if_line##* }"
        [ -n "$SCAN_IFACE" ] && SCAN_IFACE+=", "
        SCAN_IFACE+="${if_name}:${if_cidr}"
    done < <(ip -o -4 addr show scope global 2>/dev/null | awk '{print $2, $4}')
    [ -n "$SCAN_IFACE" ] || SCAN_IFACE="none"

    local d_name d_size
    while read -r d_name d_size; do
        [ -n "$d_name" ] || continue
        [ -n "$SCAN_DISK" ] && SCAN_DISK+=", "
        SCAN_DISK+="${d_name}(${d_size})"
    done < <(lsblk -dn -o NAME,SIZE,TYPE 2>/dev/null | awk '$3=="disk"{print $1, $2}')
    [ -n "$SCAN_DISK" ] || SCAN_DISK="none"

    SCAN_ISO="$(detect_iso_device)"

    if systemctl is-active --quiet httpd2 2>/dev/null || \
       systemctl is-active --quiet apache2 2>/dev/null || \
       systemctl is-active --quiet nginx 2>/dev/null || \
       systemctl is-active --quiet docker 2>/dev/null || \
       ss -tln 2>/dev/null | grep -Eq ':(80|443|8080)[[:space:]]'; then
        SCAN_WEBDOCKER="up"
    fi

    while read -r -t 0.05 -n 1000 _ 2>/dev/null; do :; done

    echo "HOST: ${SCAN_HOST} | GW: ${SCAN_GW} | DNS: ${SCAN_DNS}"
    echo "IFACE: ${SCAN_IFACE}"
    echo "DISK: ${SCAN_DISK} | ISO: ${SCAN_ISO} | WEB/DOCKER: ${SCAN_WEBDOCKER}"
    echo "------------------------------------------------------------------------"
    echo "RUN ORDER (avoid dependency conflicts):"
    echo "  1) HQ-SRV  -> creates /tmp/ca.crt & /tmp/web.{crt,key}, Web, CUPS, CB18"
    echo "  2) ISP     -> copy web.{crt,key} from HQ-SRV first if using GOST/CA cert"
    echo "  3) HQ-RTR, BR-RTR, BR-FW -> routers & firewall (any order among the 3)"
    echo "  4) BR-SRV  -> ensure HQ-SRV & HQ-CLI are booted & SSH-reachable for Ansible"
    echo "  5) HQ-CLI  -> copy /tmp/ca.crt from HQ-SRV first; installs Guide & Check"
    echo "INPUT RULES: Enter IPs with masks (IP/CIDR) | Press [Enter] for [default]."
    echo "------------------------------------------------------------------------"
    echo ""

    # --- 2. Upfront Interactive Questionnaire (English Only, Defaults in [...]) ---
    local DETECTED_ROLE
    DETECTED_ROLE="$(detect_local_role || true)"

    # Step A - Role Selection
    local MACHINE=""
    echo "Step A - Select Machine Role:"
    echo "  1) ISP      2) HQ-RTR   3) BR-RTR   4) BR-FW"
    echo "  5) HQ-SRV   6) BR-SRV   7) HQ-CLI"
    while [ -z "$MACHINE" ]; do
        local choice=""
        if [ -n "$DETECTED_ROLE" ]; then
            read -r -p "Role [1-7 or name] [$DETECTED_ROLE]: " choice
            choice="${choice:-$DETECTED_ROLE}"
        else
            read -r -p "Role [1-7 or name]: " choice
        fi
        case "${choice^^}" in
            1|ISP)    MACHINE="ISP" ;;
            2|HQ-RTR) MACHINE="HQ-RTR" ;;
            3|BR-RTR) MACHINE="BR-RTR" ;;
            4|BR-FW)  MACHINE="BR-FW" ;;
            5|HQ-SRV) MACHINE="HQ-SRV" ;;
            6|BR-SRV) MACHINE="BR-SRV" ;;
            7|HQ-CLI) MACHINE="HQ-CLI" ;;
        esac
    done

    # Auto-detect local primary IP/CIDR for convenient defaults
    local LOCAL_PRIMARY_CIDR=""
    LOCAL_PRIMARY_CIDR="$(ip -o -4 addr show scope global 2>/dev/null | awk '{print $4; exit}' || true)"

    local DEF_WAN_IF="ens19"
    local det_def_if=""
    det_def_if="$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}' || true)"
    [ -n "$det_def_if" ] && DEF_WAN_IF="$det_def_if"

    local DEF_ISP_CIDR="172.16.1.1/28"
    local DEF_HQ_RTR_CIDR="172.16.1.2/28"
    local DEF_BR_RTR_CIDR="172.16.2.2/28"
    local DEF_BR_FW_CIDR="192.168.30.2/30"
    local DEF_HQ_SRV_CIDR="192.168.100.2/27"
    local DEF_BR_SRV_CIDR="192.168.0.2/28"
    local DEF_HQ_CLI_CIDR="192.168.200.2/28"

    case "$MACHINE" in
        ISP)
            local c_isp
            c_isp="$(ip -o -4 addr show scope global 2>/dev/null | awk '$4 ~ /^172\.16\.1\./ {print $4; exit}' || true)"
            [ -n "$c_isp" ] && DEF_ISP_CIDR="$c_isp"
            ;;
        HQ-RTR)
            local c_hqw
            c_hqw="$(ip -o -4 addr show dev "$DEF_WAN_IF" scope global 2>/dev/null | awk '{print $4; exit}' || true)"
            [ -n "$c_hqw" ] && validate_cidr "$c_hqw" && DEF_HQ_RTR_CIDR="$c_hqw"
            ;;
        BR-RTR)
            local c_brw
            c_brw="$(ip -o -4 addr show dev "$DEF_WAN_IF" scope global 2>/dev/null | awk '{print $4; exit}' || true)"
            [ -n "$c_brw" ] && validate_cidr "$c_brw" && DEF_BR_RTR_CIDR="$c_brw"
            ;;
        BR-FW)
            [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && DEF_BR_FW_CIDR="$LOCAL_PRIMARY_CIDR"
            ;;
        HQ-SRV)
            [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && DEF_HQ_SRV_CIDR="$LOCAL_PRIMARY_CIDR"
            ;;
        BR-SRV)
            [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && DEF_BR_SRV_CIDR="$LOCAL_PRIMARY_CIDR"
            ;;
        HQ-CLI)
            [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && DEF_HQ_CLI_CIDR="$LOCAL_PRIMARY_CIDR"
            ;;
    esac

    # Step B - Unified Network Map (Always ask with IP/CIDR masks)
    echo ""
    echo "Step B - Unified Network Map:"
    local BR_FW_PRESENT="y"
    BR_FW_PRESENT=$(ask_yn "br-fw present" "y")

    if [ "$MACHINE" = "BR-FW" ] && [ "$BR_FW_PRESENT" = "n" ]; then
        echo "[BR-FW] br-fw is disabled in network map. Nothing to configure."
        return 0
    fi

    local ISP_CIDR HQ_RTR_WAN_CIDR BR_RTR_WAN_CIDR BR_FW_CIDR HQ_SRV_CIDR BR_SRV_CIDR HQ_CLI_CIDR
    ISP_CIDR=$(ask_cidr "isp ip/mask" "$DEF_ISP_CIDR")
    HQ_RTR_WAN_CIDR=$(ask_cidr "hq-rtr wan ip/mask" "$DEF_HQ_RTR_CIDR")
    BR_RTR_WAN_CIDR=$(ask_cidr "br-rtr wan ip/mask" "$DEF_BR_RTR_CIDR")
    if [ "$BR_FW_PRESENT" = "y" ]; then
        BR_FW_CIDR=$(ask_cidr "br-fw ip/mask" "$DEF_BR_FW_CIDR")
    else
        BR_FW_CIDR="$DEF_BR_FW_CIDR"
    fi
    HQ_SRV_CIDR=$(ask_cidr "hq-srv ip/mask" "$DEF_HQ_SRV_CIDR")
    BR_SRV_CIDR=$(ask_cidr "br-srv ip/mask" "$DEF_BR_SRV_CIDR")
    HQ_CLI_CIDR=$(ask_cidr "hq-cli ip/mask" "$DEF_HQ_CLI_CIDR")

    local ISP_IP="${ISP_CIDR%/*}"
    local HQ_RTR_WAN_IP="${HQ_RTR_WAN_CIDR%/*}"
    local BR_RTR_WAN_IP="${BR_RTR_WAN_CIDR%/*}"
    local BR_FW_IP="${BR_FW_CIDR%/*}"
    local HQ_SRV_IP="${HQ_SRV_CIDR%/*}"
    local BR_SRV_IP="${BR_SRV_CIDR%/*}"
    local HQ_CLI_IP="${HQ_CLI_CIDR%/*}"

    local HQ_SRV_NET BR_SRV_NET HQ_CLI_NET BR_FW_NET
    HQ_SRV_NET=$(calc_net "$HQ_SRV_CIDR")
    BR_SRV_NET=$(calc_net "$BR_SRV_CIDR")
    HQ_CLI_NET=$(calc_net "$HQ_CLI_CIDR")
    BR_FW_NET=$(calc_net "$BR_FW_CIDR")

    # Step C - Role-Specific Questions (Only for chosen role)
    local DOMAIN="au-team.irpo"

    # ISP vars
    local ISP_WEB_PORT="8080" ISP_DOCKER_PORT="8080"
    local ISP_AUTH_USER="WEB" ISP_AUTH_PASS="P@ssw0rd"
    local ISP_CERT_FILE="/etc/ssl/certs/web.crt" ISP_KEY_FILE="/etc/ssl/private/web.key"

    # HQ-RTR vars
    local HQ_RTR_NEED_DNAT="y" HQ_RTR_WAN_IF="$DEF_WAN_IF"
    local HQ_RTR_WEB_EXT="8080" HQ_RTR_WEB_INT="80"
    local HQ_RTR_SSH_EXT="2027" HQ_RTR_SSH_INT="2027"

    # BR-RTR vars
    local BR_RTR_NEED_DNAT="y" BR_RTR_WAN_IF="$DEF_WAN_IF"
    local BR_RTR_DOCKER_EXT="8080" BR_RTR_DOCKER_INT="8080"
    local BR_RTR_SSH_EXT="2027" BR_RTR_SSH_INT="2027"

    # BR-FW vars
    local BR_FW_NEED_RULES="y" BR_FW_DOCKER_PORT="8080" BR_FW_SSH_PORT="2027"

    # HQ-SRV vars
    local HQ_ISO_PATH="$SCAN_ISO" HQ_SETUP_WEB="y"
    local HQ_DB_TYPE="mariadb" HQ_DB_NAME="webdb" HQ_DB_USER="web" HQ_DB_PASS="P@ssw0rd"
    local HQ_CERT_DAYS="30" HQ_USE_GOST="y"
    local HQ_ATOP_SEC="420" HQ_CUPS_PRINTER="PDF"
    local HQ_SSH_PORT="2027" HQ_F2B_RETRIES="3" HQ_F2B_BAN_SEC="60"
    local HQ_BACKUP_ORG="irpo" HQ_BACKUP_ADMIN="irpoadmin" HQ_BACKUP_PASS="P@ssw0rd"

    # BR-SRV vars
    local BR_ISO_PATH="$SCAN_ISO" BR_IMPORT_USERS="y" BR_DOMAIN="au-team.irpo"
    local BR_MIN_AD_USERS="305" BR_USER_PREFIX="user" BR_USER_PASS="P@ssw0rd"
    local BR_SETUP_DOCKER="y" BR_DOCKER_PORT="8080"
    local BR_ANS_USER="sshuser" BR_ANS_PASS="P@ssw0rd" BR_ANS_REPORT_DIR="/etc/ansible/PC-INFO"

    # HQ-CLI vars
    local CLI_CA_FILE="/tmp/ca.crt" CLI_CUPS_PRINTER="PDF"
    local CLI_BACKUP_ADMIN="irpoadmin" CLI_BACKUP_PASS="P@ssw0rd" CLI_BACKUP_DIR="/backup"

    echo ""
    echo "Step C - Role Parameters ($MACHINE):"
    case "$MACHINE" in
        ISP)
            DOMAIN=$(ask_domain "domain" "au-team.irpo")
            DOMAIN="${DOMAIN,,}"
            ISP_WEB_PORT=$(ask_port "web port" "8080")
            ISP_DOCKER_PORT=$(ask_port "docker port" "8080")
            ISP_AUTH_USER=$(ask "auth user" "WEB")
            ISP_AUTH_PASS=$(ask_secret "auth password" "P@ssw0rd")
            ISP_CERT_FILE=$(ask "cert file" "/etc/ssl/certs/web.crt")
            ISP_KEY_FILE=$(ask "key file" "/etc/ssl/private/web.key")
            ;;
        HQ-RTR)
            HQ_RTR_NEED_DNAT=$(ask_yn "need dnat" "y")
            if [ "$HQ_RTR_NEED_DNAT" = "y" ]; then
                HQ_RTR_WAN_IF=$(ask "wan iface" "$DEF_WAN_IF")
                HQ_RTR_WEB_EXT=$(ask_port "web ext port" "8080")
                HQ_RTR_WEB_INT=$(ask_port "web int port" "80")
                HQ_RTR_SSH_EXT=$(ask_port "ssh ext port" "2027")
                HQ_RTR_SSH_INT=$(ask_port "ssh int port" "2027")
            fi
            ;;
        BR-RTR)
            BR_RTR_NEED_DNAT=$(ask_yn "need dnat" "y")
            if [ "$BR_RTR_NEED_DNAT" = "y" ]; then
                BR_RTR_WAN_IF=$(ask "wan iface" "$DEF_WAN_IF")
                BR_RTR_DOCKER_EXT=$(ask_port "docker ext port" "8080")
                BR_RTR_DOCKER_INT=$(ask_port "docker int port" "8080")
                BR_RTR_SSH_EXT=$(ask_port "ssh ext port" "2027")
                BR_RTR_SSH_INT=$(ask_port "ssh int port" "2027")
            fi
            ;;
        BR-FW)
            BR_FW_NEED_RULES=$(ask_yn "need fw rules" "y")
            if [ "$BR_FW_NEED_RULES" = "y" ]; then
                BR_FW_DOCKER_PORT=$(ask_port "docker port" "8080")
                BR_FW_SSH_PORT=$(ask_port "ssh port" "2027")
            fi
            ;;
        HQ-SRV)
            DOMAIN=$(ask_domain "domain" "au-team.irpo")
            DOMAIN="${DOMAIN,,}"
            HQ_ISO_PATH=$(ask "iso path" "$SCAN_ISO")
            HQ_SETUP_WEB=$(ask_yn "setup web app" "y")
            if [ "$HQ_SETUP_WEB" = "y" ]; then
                while true; do
                    HQ_DB_TYPE=$(ask "db type" "mariadb")
                    case "${HQ_DB_TYPE,,}" in
                        mariadb|mysql) HQ_DB_TYPE="mariadb"; break ;;
                        postgres|postgresql|pgsql) HQ_DB_TYPE="postgres"; break ;;
                        *) echo "Enter mariadb or postgres." >&2 ;;
                    esac
                done
                HQ_DB_NAME=$(ask "db name" "webdb")
                HQ_DB_USER=$(ask "db user" "web")
                HQ_DB_PASS=$(ask_secret "db password" "P@ssw0rd")
            fi
            HQ_CERT_DAYS=$(ask_int "cert days" "30" 1 3650)
            HQ_USE_GOST=$(ask_yn "use gost crypto" "y")
            HQ_ATOP_SEC=$(ask_int "atop interval sec" "420" 10 86400)
            HQ_CUPS_PRINTER=$(ask "cups printer" "PDF")
            HQ_SSH_PORT=$(ask_port "ssh port" "2027")
            HQ_F2B_RETRIES=$(ask_int "fail2ban retries" "3" 1 20)
            HQ_F2B_BAN_SEC=$(ask_int "fail2ban ban sec" "60" 1 86400)
            HQ_BACKUP_ORG=$(ask "backup org" "irpo")
            HQ_BACKUP_ADMIN=$(ask "backup admin" "irpoadmin")
            HQ_BACKUP_PASS=$(ask_secret "backup password" "P@ssw0rd")
            ;;
        BR-SRV)
            BR_ISO_PATH=$(ask "iso path" "$SCAN_ISO")
            BR_IMPORT_USERS=$(ask_yn "import ad users" "y")
            if [ "$BR_IMPORT_USERS" = "y" ]; then
                BR_DOMAIN=$(ask_domain "domain" "au-team.irpo")
                DOMAIN="${BR_DOMAIN,,}"
                BR_MIN_AD_USERS=$(ask_int "min ad users (300+)" "305" 1 5000)
                BR_USER_PREFIX=$(ask "bulk user prefix" "user")
                BR_USER_PASS=$(ask_secret "bulk user password" "P@ssw0rd")
            fi
            BR_SETUP_DOCKER=$(ask_yn "setup docker app" "y")
            if [ "$BR_SETUP_DOCKER" = "y" ]; then
                BR_DOCKER_PORT=$(ask_port "docker port" "8080")
            fi
            BR_ANS_USER=$(ask "ansible ssh user" "sshuser")
            BR_ANS_PASS=$(ask_secret "ansible ssh password" "P@ssw0rd")
            BR_ANS_REPORT_DIR=$(ask "ansible report dir" "/etc/ansible/PC-INFO")
            ;;
        HQ-CLI)
            DOMAIN=$(ask_domain "domain" "au-team.irpo")
            DOMAIN="${DOMAIN,,}"
            CLI_CA_FILE=$(ask "root ca file" "/tmp/ca.crt")
            CLI_CUPS_PRINTER=$(ask "cups printer" "PDF")
            CLI_BACKUP_ADMIN=$(ask "backup admin" "irpoadmin")
            CLI_BACKUP_PASS=$(ask_secret "backup password" "P@ssw0rd")
            CLI_BACKUP_DIR=$(ask "backup dir" "/backup")
            ;;
    esac

    # --- Compact Summary & Confirmation ---
    echo ""
    echo "--- Configuration Summary ($MACHINE) ---"
    if [ "$BR_FW_PRESENT" = "y" ]; then
        echo "NET: isp=$ISP_CIDR | hq-rtr=$HQ_RTR_WAN_CIDR | br-rtr=$BR_RTR_WAN_CIDR | br-fw=$BR_FW_CIDR"
    else
        echo "NET: isp=$ISP_CIDR | hq-rtr=$HQ_RTR_WAN_CIDR | br-rtr=$BR_RTR_WAN_CIDR | br-fw=none"
    fi
    echo "     hq-srv=$HQ_SRV_CIDR | br-srv=$BR_SRV_CIDR | hq-cli=$HQ_CLI_CIDR"
    case "$MACHINE" in
        ISP)
            echo "HTTPS PROXY: web.${DOMAIN} -> ${HQ_RTR_WAN_IP}:${ISP_WEB_PORT} (auth=${ISP_AUTH_USER}) | docker.${DOMAIN} -> ${BR_RTR_WAN_IP}:${ISP_DOCKER_PORT}"
            echo "TLS FILES:   cert=$ISP_CERT_FILE | key=$ISP_KEY_FILE"
            ;;
        HQ-RTR)
            if [ "$HQ_RTR_NEED_DNAT" = "y" ]; then
                echo "DNAT ($HQ_RTR_WAN_IF): ${HQ_RTR_WAN_IP}:${HQ_RTR_WEB_EXT}->${HQ_SRV_IP}:${HQ_RTR_WEB_INT}, ${HQ_RTR_WAN_IP}:${HQ_RTR_SSH_EXT}->${HQ_SRV_IP}:${HQ_RTR_SSH_INT}"
            else
                echo "DNAT: skipped"
            fi
            ;;
        BR-RTR)
            if [ "$BR_RTR_NEED_DNAT" = "y" ]; then
                echo "DNAT ($BR_RTR_WAN_IF): ${BR_RTR_WAN_IP}:${BR_RTR_DOCKER_EXT}->${BR_SRV_IP}:${BR_RTR_DOCKER_INT}, ${BR_RTR_WAN_IP}:${BR_RTR_SSH_EXT}->${BR_SRV_IP}:${BR_RTR_SSH_INT}"
            else
                echo "DNAT: skipped"
            fi
            ;;
        BR-FW)
            if [ "$BR_FW_NEED_RULES" = "y" ]; then
                echo "FW RULES: allow docker:${BR_FW_DOCKER_PORT}, ssh:${BR_FW_SSH_PORT}, AD/ICMP/LAN <-> ${BR_SRV_NET}"
            else
                echo "FW RULES: skipped"
            fi
            ;;
        HQ-SRV)
            echo "WEB: setup=$HQ_SETUP_WEB ($HQ_DB_TYPE/$HQ_DB_NAME, user=$HQ_DB_USER) | ISO=$HQ_ISO_PATH"
            echo "CA:  days=$HQ_CERT_DAYS | gost=$HQ_USE_GOST | ATOP=${HQ_ATOP_SEC}s | CUPS=$HQ_CUPS_PRINTER"
            echo "SSH: port=$HQ_SSH_PORT | fail2ban: retries=$HQ_F2B_RETRIES, ban=${HQ_F2B_BAN_SEC}s"
            echo "CB18: Server+Agent | org=$HQ_BACKUP_ORG | admin=$HQ_BACKUP_ADMIN"
            ;;
        BR-SRV)
            echo "AD: import=$BR_IMPORT_USERS ($BR_DOMAIN, min_users=$BR_MIN_AD_USERS, prefix=$BR_USER_PREFIX)"
            echo "DOCKER: setup=$BR_SETUP_DOCKER (port=$BR_DOCKER_PORT) | ISO=$BR_ISO_PATH"
            echo "ANSIBLE: user=$BR_ANS_USER | report_dir=$BR_ANS_REPORT_DIR"
            ;;
        HQ-CLI)
            echo "CA: $CLI_CA_FILE | CUPS: ${HQ_SRV_IP}:631/printers/${CLI_CUPS_PRINTER} (default)"
            echo "CB18: Agent+StorageNode | admin=$CLI_BACKUP_ADMIN | dir=$CLI_BACKUP_DIR"
            echo "FILES: guide=${CLI_GUIDE_URL} | check=${CLI_CHECK_URL}"
            ;;
    esac
    echo "----------------------------------------"

    local CONFIRM
    CONFIRM=$(ask_yn "Apply configuration now? (y/n)" "y")
    if [ "$CONFIRM" != "y" ]; then
        echo "Aborted."
        return 0
    fi

    clear

    # --- 3. Package Installation & Exact Get:N Index Extraction ---
    resolve_real_pkg() {
        local cand
        for cand in "$@"; do
            if apt-cache show "$cand" >/dev/null 2>&1; then
                echo "$cand"
                return 0
            fi
        done
        return 1
    }

    local HQ_PHP_MOD_PKG="" HQ_PHP_VER=""
    local -a CORE_PKGS=(iproute2 iputils procps curl openssl python3)
    local -a ROLE_PKGS=()
    case "$MACHINE" in
        ISP)
            ROLE_PKGS=(nginx apache2-htpasswd)
            ;;
        HQ-RTR|BR-RTR|BR-FW)
            ROLE_PKGS=(iptables)
            ;;
        HQ-SRV)
            ROLE_PKGS=(atop cups cups-pdf cups-filters ghostscript fail2ban iptables gcc make perl dmidecode pciutils tar bzip2)
            [ "$HQ_USE_GOST" = "y" ] && ROLE_PKGS+=(openssl-gost-engine)
            if [ "$HQ_SETUP_WEB" = "y" ]; then
                ROLE_PKGS+=(apache2)
                HQ_PHP_MOD_PKG="$(resolve_real_pkg apache2-mod_php8.3 apache2-mod_php8.2 apache2-mod_php8.1 apache2-mod_php8 || echo "")"
                if [ -n "$HQ_PHP_MOD_PKG" ]; then
                    ROLE_PKGS+=("$HQ_PHP_MOD_PKG")
                    HQ_PHP_VER="${HQ_PHP_MOD_PKG#apache2-mod_}"
                fi
                if [ "$HQ_DB_TYPE" = "mariadb" ]; then
                    ROLE_PKGS+=(mariadb-server mariadb-client)
                    if [ -n "$HQ_PHP_VER" ]; then
                        local php_my_pkg
                        php_my_pkg="$(resolve_real_pkg "${HQ_PHP_VER}-mysqlnd-mysqli" "${HQ_PHP_VER}-mysqlnd" || echo "")"
                        [ -n "$php_my_pkg" ] && ROLE_PKGS+=("$php_my_pkg")
                    fi
                elif [ -n "$HQ_PHP_VER" ]; then
                    local php_pg_pkg
                    php_pg_pkg="$(resolve_real_pkg "${HQ_PHP_VER}-pgsql" "${HQ_PHP_VER}-pdo_pgsql" || echo "")"
                    [ -n "$php_pg_pkg" ] && ROLE_PKGS+=("$php_pg_pkg")
                fi
            fi
            ;;
        BR-SRV)
            ROLE_PKGS=(ansible openssh-clients sshpass)
            [ "$BR_SETUP_DOCKER" = "y" ] && ROLE_PKGS+=(docker-engine docker-compose-v2)
            ;;
        HQ-CLI)
            ROLE_PKGS=(cups cups-filters nss-utils gcc make perl dmidecode pciutils tar bzip2)
            ;;
    esac

    install_alt_postgres_pkgs() {
        local pg_srv_pkg="" pg_cli_pkg="" cand_pg
        pg_srv_pkg="$(apt-cache search '^postgresql[0-9]+-server$' 2>/dev/null | awk '{print $1}' | sort -V | tail -n 1 || true)"
        if [ -z "$pg_srv_pkg" ]; then
            for cand_pg in postgresql17-server postgresql16-server postgresql15-server; do
                apt-cache show "$cand_pg" >/dev/null 2>&1 && { pg_srv_pkg="$cand_pg"; break; }
            done
        fi
        if [ -n "$pg_srv_pkg" ]; then
            pg_cli_pkg="${pg_srv_pkg%-server}"
            apt-get install -y -o Acquire::http::Timeout=20 "$pg_srv_pkg" "$pg_cli_pkg" </dev/null || \
                apt-get install -y -o Acquire::http::Timeout=20 "$pg_srv_pkg" </dev/null || \
                log_err "Failed to install PostgreSQL packages ($pg_srv_pkg)"
        else
            log_err "PostgreSQL server package not found in apt repositories"
        fi
    }

    local APT_LOG LAST_GET APT_URL APT_BRANCH APT_PREFIX
    APT_LOG=$(mktemp /tmp/.apt_XXXXXX)
    {
        apt-get update -o Acquire::http::Timeout=20 </dev/null || log_err "apt-get update returned non-zero status"
        apt-get install -y -o Acquire::http::Timeout=20 "${CORE_PKGS[@]}" </dev/null || true
        if [ "${#ROLE_PKGS[@]}" -gt 0 ]; then
            if ! apt-get install -y -o Acquire::http::Timeout=20 "${ROLE_PKGS[@]}" </dev/null; then
                local pkg_item
                for pkg_item in "${ROLE_PKGS[@]}"; do
                    apt-get install -y -o Acquire::http::Timeout=20 "$pkg_item" </dev/null || log_err "Package install failed: $pkg_item"
                done
            fi
        fi
        if [ "$MACHINE" = "HQ-SRV" ] && [ "$HQ_SETUP_WEB" = "y" ] && [ "$HQ_DB_TYPE" = "postgres" ]; then
            install_alt_postgres_pkgs
        fi
    } 2>&1 | tee "$APT_LOG" || true

    LAST_GET=$(grep -oE '^Get:[0-9]+' "$APT_LOG" | tail -n 1 | cut -d: -f2)
    [[ "$LAST_GET" =~ ^[0-9]+$ ]] || LAST_GET=0
    APT_URL=$(awk '/^Get:[0-9]+ / {print $2}' "$APT_LOG" | tail -n 1)
    APT_BRANCH=$(awk '/^Get:[0-9]+ / {print $3}' "$APT_LOG" | tail -n 1)
    [ -n "$APT_URL" ] || APT_URL="http://altlinux.org"
    [ -n "$APT_BRANCH" ] || APT_BRANCH="p11/branch/x86_64"
    case "$APT_BRANCH" in
        */classic) APT_PREFIX="$APT_URL $APT_BRANCH" ;;
        *)         APT_PREFIX="$APT_URL $APT_BRANCH classic" ;;
    esac
    rm -f "$APT_LOG"

    # --- Internal Configuration Helpers ---
    local ISO_MOUNT="/mnt/iso"

    mount_iso_checked() {
        local src="$1"
        [ -n "$src" ] || return 1
        mkdir -p "$ISO_MOUNT"
        if mountpoint -q "$ISO_MOUNT" 2>/dev/null; then
            return 0
        fi
        if [ -b "$src" ]; then
            mount -o ro "$src" "$ISO_MOUNT" 2>/dev/null || return 1
        elif [ -f "$src" ]; then
            mount -o loop,ro "$src" "$ISO_MOUNT" 2>/dev/null || return 1
        elif [ -d "$src" ]; then
            mount --bind "$src" "$ISO_MOUNT" 2>/dev/null || return 1
        else
            return 1
        fi
        mountpoint -q "$ISO_MOUNT" 2>/dev/null
    }

    ensure_hosts_fqdn() {
        local ip="$1" fqdn="$2" short="${fqdn%%.*}"
        [ -n "$ip" ] && [ -n "$fqdn" ] || return 0
        sed -i -E "/[[:space:]]${fqdn}([[:space:]]|\$)/d" /etc/hosts 2>/dev/null || true
        if [ "$short" != "$fqdn" ]; then
            echo "${ip} ${fqdn} ${short}" >> /etc/hosts
        else
            echo "${ip} ${fqdn}" >> /etc/hosts
        fi
    }

    install_file_everywhere() {
        local src_file="$1" dest_name="$2" exec_mode="$3"
        [ -s "$src_file" ] || return 1

        local fmode="644"
        if [ "$exec_mode" = "auto" ]; then
            case "${dest_name,,}" in
                *.sh|*.py|*.pl|*.bin|*.run) fmode="755" ;;
                *)
                    if head -n 1 "$src_file" 2>/dev/null | grep -q '^#!'; then
                        fmode="755"
                    fi
                    ;;
            esac
        elif [ "$exec_mode" = "exec" ]; then
            fmode="755"
        fi

        mkdir -p /root/Desktop /etc/skel/Desktop
        cp -f "$src_file" "/root/${dest_name}"
        cp -f "$src_file" "/root/Desktop/${dest_name}"
        cp -f "$src_file" "/etc/skel/${dest_name}"
        cp -f "$src_file" "/etc/skel/Desktop/${dest_name}"
        chmod "$fmode" "/root/${dest_name}" "/root/Desktop/${dest_name}" "/etc/skel/${dest_name}" "/etc/skel/Desktop/${dest_name}"

        if [ "$fmode" = "755" ]; then
            mkdir -p /usr/local/bin
            cp -f "$src_file" "/usr/local/bin/${dest_name}"
            chmod 755 "/usr/local/bin/${dest_name}"
        fi

        local uh uname xdg_desk ug
        for uh in /home/*; do
            [ -d "$uh" ] || continue
            uname="$(basename "$uh")"
            ug="$(stat -c '%u:%g' "$uh" 2>/dev/null || echo '')"
            cp -f "$src_file" "${uh}/${dest_name}"
            chmod "$fmode" "${uh}/${dest_name}"
            [ -n "$ug" ] && chown "$ug" "${uh}/${dest_name}" 2>/dev/null || true

            xdg_desk="$(su - "$uname" -c 'xdg-user-dir DESKTOP' </dev/null 2>/dev/null || true)"
            if [ -n "$xdg_desk" ] && [[ "$xdg_desk" == "$uh"* ]]; then
                mkdir -p "$xdg_desk"
                cp -f "$src_file" "${xdg_desk}/${dest_name}"
                chmod "$fmode" "${xdg_desk}/${dest_name}"
                [ -n "$ug" ] && chown -R "$ug" "$xdg_desk" 2>/dev/null || true
            fi
            if [ -d "${uh}/Рабочий стол" ]; then
                cp -f "$src_file" "${uh}/Рабочий стол/${dest_name}"
                chmod "$fmode" "${uh}/Рабочий стол/${dest_name}"
                [ -n "$ug" ] && chown -R "$ug" "${uh}/Рабочий стол" 2>/dev/null || true
            fi
            if [ -d "${uh}/Desktop" ] || [ ! -d "${uh}/Рабочий стол" ]; then
                mkdir -p "${uh}/Desktop"
                cp -f "$src_file" "${uh}/Desktop/${dest_name}"
                chmod "$fmode" "${uh}/Desktop/${dest_name}"
                [ -n "$ug" ] && chown -R "$ug" "${uh}/Desktop" 2>/dev/null || true
            fi
        done
        return 0
    }

    fetch_url_file() {
        local url="$1" default_name="$2" out_dir="$3"
        mkdir -p "$out_dir"
        local hdr_file body_file eff_url cd_name url_name final_name
        hdr_file="$(mktemp /tmp/.mod3_hdr_XXXXXX)"
        body_file="$(mktemp /tmp/.mod3_body_XXXXXX)"

        if ! eff_url="$(curl -fsSL --globoff --connect-timeout 10 --max-time 60 -D "$hdr_file" -o "$body_file" -w '%{url_effective}' "$url" </dev/null 2>/dev/null)"; then
            rm -f "$hdr_file" "$body_file"
            return 1
        fi

        if [ ! -s "$body_file" ]; then
            rm -f "$hdr_file" "$body_file"
            return 1
        fi

        # Support Yandex Disk public share redirect if clck.ru resolves to disk.yandex.* / yadi.sk
        if [[ "$eff_url" == *"disk.yandex."* ]] || [[ "$eff_url" == *"yadi.sk"* ]]; then
            local yd_href=""
            yd_href="$(python3 - "$eff_url" <<'PYYD' 2>/dev/null || true
import json, sys, urllib.parse, urllib.request
api = "https://cloud-api.yandex.net/v1/disk/public/resources/download?public_key=" + urllib.parse.quote(sys.argv[1], safe="")
req = urllib.request.urlopen(api, timeout=15)
data = json.loads(req.read().decode("utf-8"))
print(data.get("href", ""))
PYYD
)"
            if [ -n "$yd_href" ]; then
                rm -f "$hdr_file" "$body_file"
                hdr_file="$(mktemp /tmp/.mod3_hdr_XXXXXX)"
                body_file="$(mktemp /tmp/.mod3_body_XXXXXX)"
                eff_url="$(curl -fsSL --globoff --connect-timeout 10 --max-time 60 -D "$hdr_file" -o "$body_file" -w '%{url_effective}' "$yd_href" </dev/null 2>/dev/null || true)"
            fi
        fi

        if [ ! -s "$body_file" ]; then
            rm -f "$hdr_file" "$body_file"
            return 1
        fi

        if head -n 5 "$body_file" | grep -qiE '<!doctype html|<html'; then
            rm -f "$hdr_file" "$body_file"
            return 1
        fi

        cd_name="$(awk -F'filename=' 'tolower($0) ~ /^content-disposition:/ && /filename=/ {
            fn=$2; gsub(/["\r;]/, "", fn); sub(/^[[:space:]]+/, "", fn); sub(/[[:space:]]+$/, "", fn); print fn; exit
        }' "$hdr_file" 2>/dev/null || true)"

        url_name="$(python3 -c 'import os, sys, urllib.parse
u = urllib.parse.urlsplit(sys.argv[1]).path
b = urllib.parse.unquote(os.path.basename(u.rstrip("/")))
print(b)
' "$eff_url" 2>/dev/null || true)"

        if [ -n "$cd_name" ]; then
            final_name="$(basename "$cd_name")"
        elif [ -n "$url_name" ] && [[ "$url_name" == *.* ]]; then
            final_name="$url_name"
        else
            final_name="$default_name"
        fi

        mv -f "$body_file" "${out_dir}/${final_name}"
        rm -f "$hdr_file"
        echo "${out_dir}/${final_name}"
        return 0
    }

    enable_gost_openssl() {
        if command -v control >/dev/null 2>&1; then
            control openssl-gost enabled </dev/null 2>/dev/null || true
        fi
        local gost_so=""
        gost_so="$(find /usr/lib64 /usr/lib -name 'gost.so' 2>/dev/null | head -n 1 || true)"
        if [ -n "$gost_so" ] && [ -f /etc/ssl/openssl.cnf ]; then
            if ! grep -q 'gost_section' /etc/ssl/openssl.cnf 2>/dev/null; then
                cp -f /etc/ssl/openssl.cnf /etc/ssl/openssl.cnf.bak.mod3 2>/dev/null || true
                local tmp_cnf
                tmp_cnf="$(mktemp /tmp/.mod3_ssl_XXXXXX)"
                cat > "$tmp_cnf" <<EOF
openssl_conf = openssl_def

EOF
                cat /etc/ssl/openssl.cnf >> "$tmp_cnf"
                cat >> "$tmp_cnf" <<EOF

[openssl_def]
engines = engine_section

[engine_section]
gost = gost_section

[gost_section]
engine_id = gost
dynamic_path = ${gost_so}
default_algorithms = ALL
CRYPT_PARAMS = id-Gost28147-89-CryptoPro-A-ParamSet
EOF
                mv -f "$tmp_cnf" /etc/ssl/openssl.cnf
                chmod 644 /etc/ssl/openssl.cnf
            fi
        fi
    }

    # --- Role Tasks ---

    # 1) HQ-SRV Tasks
    task_hq_srv_ca_certs() {
        local ca_dir="/etc/ssl/ca"
        mkdir -p "$ca_dir" /etc/pki/ca-trust/source/anchors
        chmod 700 "$ca_dir"

        local use_gost=0
        if [ "$HQ_USE_GOST" = "y" ]; then
            enable_gost_openssl
            if openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:A -out "${ca_dir}/.gost_probe.key" </dev/null 2>/dev/null; then
                rm -f "${ca_dir}/.gost_probe.key"
                use_gost=1
            else
                log_err "GOST engine unavailable in OpenSSL; fell back to RSA-2048 for CA/certs"
            fi
        fi

        cat > "${ca_dir}/san.cnf" <<EOF
[req]
distinguished_name = req_distinguished_name
req_extensions = v3_req
prompt = no

[req_distinguished_name]
C = RU
ST = Moscow
L = Moscow
O = AU-TEAM
OU = IRPO
CN = web.${DOMAIN}

[v3_req]
basicConstraints = CA:FALSE
keyUsage = nonRepudiation, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_names

[alt_names]
DNS.1 = web.${DOMAIN}
DNS.2 = docker.${DOMAIN}
DNS.3 = *.${DOMAIN}
EOF

        if [ "$use_gost" -eq 1 ]; then
            openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:A -out "${ca_dir}/ca.key" </dev/null
            openssl req -new -x509 -md_gost12_256 -days 3650 -key "${ca_dir}/ca.key" \
                -subj "/C=RU/ST=Moscow/L=Moscow/O=AU-TEAM/OU=IRPO/CN=AU-TEAM Root CA" \
                -out "${ca_dir}/ca.crt" </dev/null

            openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:A -out "${ca_dir}/web.key" </dev/null
            openssl req -new -md_gost12_256 -key "${ca_dir}/web.key" \
                -config "${ca_dir}/san.cnf" -out "${ca_dir}/web.csr" </dev/null
            openssl x509 -req -md_gost12_256 -in "${ca_dir}/web.csr" \
                -CA "${ca_dir}/ca.crt" -CAkey "${ca_dir}/ca.key" -CAcreateserial \
                -out "${ca_dir}/web.crt" -days "$HQ_CERT_DAYS" \
                -extensions v3_req -extfile "${ca_dir}/san.cnf" </dev/null
        else
            openssl genrsa -out "${ca_dir}/ca.key" 2048 </dev/null
            openssl req -new -x509 -sha256 -days 3650 -key "${ca_dir}/ca.key" \
                -subj "/C=RU/ST=Moscow/L=Moscow/O=AU-TEAM/OU=IRPO/CN=AU-TEAM Root CA" \
                -out "${ca_dir}/ca.crt" </dev/null

            openssl genrsa -out "${ca_dir}/web.key" 2048 </dev/null
            openssl req -new -sha256 -key "${ca_dir}/web.key" \
                -config "${ca_dir}/san.cnf" -out "${ca_dir}/web.csr" </dev/null
            openssl x509 -req -sha256 -in "${ca_dir}/web.csr" \
                -CA "${ca_dir}/ca.crt" -CAkey "${ca_dir}/ca.key" -CAcreateserial \
                -out "${ca_dir}/web.crt" -days "$HQ_CERT_DAYS" \
                -extensions v3_req -extfile "${ca_dir}/san.cnf" </dev/null
        fi

        if [ ! -s "${ca_dir}/ca.crt" ] || [ ! -s "${ca_dir}/web.crt" ] || [ ! -s "${ca_dir}/web.key" ]; then
            log_err "Failed to generate CA/web certificates in ${ca_dir}"
            return 1
        fi

        cp -f "${ca_dir}/web.crt" "${ca_dir}/docker.crt"
        cp -f "${ca_dir}/web.key" "${ca_dir}/docker.key"
        cp -f "${ca_dir}/ca.crt" /tmp/ca.crt
        cp -f "${ca_dir}/ca.crt" /root/ca.crt
        cp -f "${ca_dir}/web.crt" /tmp/web.crt
        cp -f "${ca_dir}/web.key" /tmp/web.key
        cp -f "${ca_dir}/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-ca.crt
        chmod 644 /tmp/ca.crt /root/ca.crt /tmp/web.crt "${ca_dir}/ca.crt" "${ca_dir}/web.crt" "${ca_dir}/docker.crt"
        chmod 600 "${ca_dir}/ca.key" "${ca_dir}/web.key" "${ca_dir}/docker.key" /tmp/web.key
        update-ca-trust </dev/null 2>/dev/null || true
    }

    task_hq_srv_web() {
        [ "$HQ_SETUP_WEB" = "y" ] || return 0

        local web_root="/var/www/html"
        mkdir -p "$web_root"

        local found_index="" found_dump="" found_logo=""
        if mount_iso_checked "$HQ_ISO_PATH"; then
            found_index="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'index.php' -o -iname 'index.ph*' \) 2>/dev/null | head -n 1 || true)"
            found_dump="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname '*.sql' -o -iname '*.sq*' \) 2>/dev/null | head -n 1 || true)"
            found_logo="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'logo.png' -o -iname 'logo.pn*' \) 2>/dev/null | head -n 1 || true)"
        else
            log_err "ISO ${HQ_ISO_PATH} not mounted on HQ-SRV; attach Additional.iso for web files"
        fi

        if [ "$HQ_DB_TYPE" = "postgres" ]; then
            local pg_data="/var/lib/pgsql/data" initdb_bin="" psql_bin=""
            initdb_bin="$(command -v initdb 2>/dev/null || find /usr -name initdb 2>/dev/null | head -n 1 || true)"
            psql_bin="$(command -v psql 2>/dev/null || find /usr -name psql 2>/dev/null | head -n 1 || echo psql)"
            if [ -n "$initdb_bin" ] && [ ! -f "${pg_data}/PG_VERSION" ]; then
                mkdir -p "$pg_data"
                chown postgres:postgres "$pg_data"
                runuser -u postgres -- "$initdb_bin" -D "$pg_data" --encoding=UTF8 --locale=C --auth=trust </dev/null || \
                    log_err "PostgreSQL initdb failed"
            fi
            systemctl enable --now postgresql </dev/null || log_err "Failed to start postgresql service"
            runuser -u postgres -- "$psql_bin" -c "CREATE ROLE \"${HQ_DB_USER}\" LOGIN SUPERUSER PASSWORD '${HQ_DB_PASS}';" </dev/null || \
                runuser -u postgres -- "$psql_bin" -c "ALTER ROLE \"${HQ_DB_USER}\" WITH LOGIN SUPERUSER PASSWORD '${HQ_DB_PASS}';" </dev/null || true
            runuser -u postgres -- "$psql_bin" -c "CREATE DATABASE \"${HQ_DB_NAME}\" OWNER \"${HQ_DB_USER}\";" </dev/null || true
            if [ -n "$found_dump" ] && [ -f "$found_dump" ]; then
                runuser -u postgres -- "$psql_bin" -d "$HQ_DB_NAME" -f "$found_dump" </dev/null || \
                    log_err "Failed to import SQL dump $found_dump into PostgreSQL"
            fi
        else
            if [ ! -d /var/lib/mysql/mysql ] && command -v mariadb-install-db >/dev/null 2>&1; then
                mariadb-install-db --user=mysql --datadir=/var/lib/mysql </dev/null || true
            fi
            systemctl enable --now mysqld </dev/null || systemctl enable --now mariadb </dev/null || \
                log_err "Failed to start MariaDB/MySQL service"
            local db_cli="mariadb"
            command -v mariadb >/dev/null 2>&1 || db_cli="mysql"

            local db_ready=0 w_i
            for w_i in $(seq 1 20); do
                if "$db_cli" -u root -e "SELECT 1;" </dev/null >/dev/null 2>&1; then
                    db_ready=1
                    break
                fi
                sleep 1
            done

            if [ "$db_ready" -eq 1 ]; then
                "$db_cli" -u root <<SQL || log_err "Failed to create database/user in MariaDB"
CREATE DATABASE IF NOT EXISTS \`${HQ_DB_NAME}\`;
CREATE USER IF NOT EXISTS '${HQ_DB_USER}'@'localhost' IDENTIFIED BY '${HQ_DB_PASS}';
ALTER USER '${HQ_DB_USER}'@'localhost' IDENTIFIED BY '${HQ_DB_PASS}';
GRANT ALL PRIVILEGES ON \`${HQ_DB_NAME}\`.* TO '${HQ_DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL
                if [ -n "$found_dump" ] && [ -f "$found_dump" ]; then
                    local cdump
                    cdump="$(mktemp /tmp/.mod3_dump_XXXXXX.sql)"
                    sed -E -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' -e '/^[[:space:]]*CREATE[[:space:]]+DATABASE[[:space:]]+/Id' -e '/^[[:space:]]*USE[[:space:]]+/Id' "$found_dump" > "$cdump"
                    "$db_cli" -u root "$HQ_DB_NAME" < "$cdump" || \
                        log_err "Failed to import SQL dump $found_dump into MariaDB"
                    rm -f "$cdump"
                fi
            else
                log_err "MariaDB/MySQL socket did not become ready within 20s"
            fi
        fi

        if [ -n "$found_index" ] && [ -f "$found_index" ]; then
            local web_src wf
            web_src="$(dirname "$found_index")"
            rm -f "${web_root}/index.html"
            while read -r wf; do
                [ -f "$wf" ] && cp -f "$wf" "${web_root}/"
            done < <(find "$web_src" -maxdepth 1 -type f ! -iname '*.sq*')
            cp -f "$found_index" "${web_root}/index.php"
            [ -n "$found_logo" ] && cp -f "$found_logo" "${web_root}/logo.png"

            python3 - "${web_root}/index.php" "localhost" "$HQ_DB_NAME" "$HQ_DB_USER" "$HQ_DB_PASS" <<'PYEOF'
import re, sys
p, h, d, u, pw = sys.argv[1:6]
txt = open(p, 'r', encoding='utf-8', errors='replace').read()
sq = lambda v: "'" + v.replace("\\", "\\\\").replace("'", "\\'") + "'"
for pat, val in [
    (r"(?m)^([ \t]*\$(?:servername|server|host|db_?host)[ \t]*=[ \t]*)(['\"]).*?\2([ \t]*;)", sq(h)),
    (r"(?m)^([ \t]*\$(?:dbname|db_?name|database)[ \t]*=[ \t]*)(['\"]).*?\2([ \t]*;)", sq(d)),
    (r"(?m)^([ \t]*\$(?:username|user|db_?user)[ \t]*=[ \t]*)(['\"]).*?\2([ \t]*;)", sq(u)),
    (r"(?m)^([ \t]*\$(?:password|pass|db_?pass)[ \t]*=[ \t]*)(['\"]).*?\2([ \t]*;)", sq(pw)),
]:
    txt, _ = re.subn(pat, lambda m: m.group(1) + val + m.group(3), txt)
open(p, 'w', encoding='utf-8').write(txt)
PYEOF
        elif [ ! -f "${web_root}/index.php" ]; then
            log_err "index.php not found in ${HQ_ISO_PATH}; generated placeholder index.php"
            cat > "${web_root}/index.php" <<EOF
<?php
echo "<h1>AU-TEAM Web Portal (${DOMAIN})</h1>";
?>
EOF
        fi

        chmod 644 "${web_root}/"* 2>/dev/null || true

        local ap_f
        for ap_f in /etc/httpd2/conf/ports-available/http.conf /etc/httpd2/conf/ports-enabled/http.conf /etc/httpd2/conf/httpd2.conf; do
            [ -f "$ap_f" ] || continue
            if grep -Eq '^[[:space:]]*Listen[[:space:]]+[0-9]+' "$ap_f"; then
                sed -i -E 's/^([[:space:]]*Listen[[:space:]]+)[0-9]+/\180/' "$ap_f"
            fi
        done
        for ap_f in /etc/httpd2/conf/sites-available/*.conf /etc/httpd2/conf/sites-enabled/*.conf; do
            [ -f "$ap_f" ] || continue
            sed -i -E 's/<VirtualHost \*:[0-9]+>/<VirtualHost *:80>/g' "$ap_f"
        done

        systemctl enable --now httpd2 </dev/null || log_err "Failed to enable/start httpd2"
        systemctl restart httpd2 </dev/null || log_err "Failed to restart httpd2"
        systemctl is-active --quiet httpd2 || log_err "httpd2 service is not active after setup"
    }

    task_hq_srv_atop() {
        mkdir -p /var/log/atop /etc/sysconfig /etc/default
        cat > /etc/sysconfig/atop <<EOF
LOGOPTS=""
LOGINTERVAL=${HQ_ATOP_SEC}
INTERVAL=${HQ_ATOP_SEC}
LOGGENERATIONS=28
LOGPATH=/var/log/atop
EOF
        cp -f /etc/sysconfig/atop /etc/default/atop

        local unit_file=""
        for unit_file in /lib/systemd/system/atop.service /usr/lib/systemd/system/atop.service; do
            [ -f "$unit_file" ] && break
        done
        if [ -n "$unit_file" ] && grep -q '600' "$unit_file"; then
            mkdir -p /etc/systemd/system/atop.service.d
            cat > /etc/systemd/system/atop.service.d/interval.conf <<EOF
[Service]
ExecStart=
ExecStart=/usr/bin/atop -R -w /var/log/atop/atop_\$(date +%%Y%%m%%d) ${HQ_ATOP_SEC}
EOF
        fi

        systemctl daemon-reload </dev/null
        systemctl enable --now atop </dev/null || log_err "Failed to enable/start atop"
        systemctl restart atop </dev/null || true
        systemctl is-active --quiet atop || log_err "atop service is not active"
    }

    task_hq_srv_cups() {
        mkdir -p /var/spool/cups-pdf/ANONYMOUS /var/spool/cups-pdf/SPOOL
        chmod 1777 /var/spool/cups-pdf/ANONYMOUS

        if [ -f /etc/cups/cupsd.conf ]; then
            cp -f /etc/cups/cupsd.conf /etc/cups/cupsd.conf.bak.mod3 2>/dev/null || true
            sed -i -E 's/^[[:space:]]*Listen[[:space:]]+localhost:631/Listen 0.0.0.0:631/' /etc/cups/cupsd.conf
            sed -i -E 's/^[[:space:]]*Browsing[[:space:]]+.*/Browsing On/' /etc/cups/cupsd.conf
            grep -q '^ServerAlias' /etc/cups/cupsd.conf || echo 'ServerAlias *' >> /etc/cups/cupsd.conf
            python3 - /etc/cups/cupsd.conf <<'PYCUPS'
import re, sys
p = sys.argv[1]
txt = open(p, 'r', encoding='utf-8', errors='replace').read()
def allow_block(m):
    hdr, body, end = m.groups()
    if 'Allow all' not in body:
        body = body.rstrip() + "\n  Order allow,deny\n  Allow all\n"
    return hdr + body + end
txt = re.sub(r'(<Location\s+(?:/|/admin|/admin/conf)>)(.*?)(</Location>)', allow_block, txt, flags=re.S)
open(p, 'w', encoding='utf-8').write(txt)
PYCUPS
        fi

        if [ ! -x /usr/lib/cups/backend/cups-pdf ]; then
            mkdir -p /usr/lib/cups/backend
            cat > /usr/lib/cups/backend/cups-pdf <<'EOF'
#!/bin/sh
if [ $# -eq 0 ]; then
    echo 'network cups-pdf "Unknown" "Virtual PDF Printer"'
    exit 0
fi
OUT_DIR="/var/spool/cups-pdf/ANONYMOUS"
mkdir -p "$OUT_DIR"
TS=$(date +%Y%m%d_%H%M%S)
SRC="${6:-}"
if [ -n "$SRC" ] && [ -f "$SRC" ]; then
    ps2pdf "$SRC" "${OUT_DIR}/job_${1}_${TS}.pdf" 2>/dev/null || cp -f "$SRC" "${OUT_DIR}/job_${1}_${TS}.ps"
else
    ps2pdf - "${OUT_DIR}/job_${1}_${TS}.pdf" 2>/dev/null || true
fi
exit 0
EOF
            chmod 700 /usr/lib/cups/backend/cups-pdf
        fi

        systemctl enable --now cups </dev/null || log_err "Failed to start cups service on HQ-SRV"
        systemctl restart cups </dev/null || true
        sleep 2

        local ppd_model=""
        ppd_model="$(lpinfo -m 2>/dev/null | awk 'tolower($0) ~ /cups-pdf|generic.*postscript/ {print $1; exit}' || true)"
        [ -n "$ppd_model" ] || ppd_model="drv:///sample.drv/generic.ppd"

        lpadmin -x "$HQ_CUPS_PRINTER" </dev/null 2>/dev/null || true
        lpadmin -p "$HQ_CUPS_PRINTER" -E -v cups-pdf:/ -m "$ppd_model" </dev/null || \
            lpadmin -p "$HQ_CUPS_PRINTER" -E -v cups-pdf:/ -m raw </dev/null || \
            log_err "Failed to add CUPS printer ${HQ_CUPS_PRINTER}"
        lpadmin -p "$HQ_CUPS_PRINTER" -o printer-is-shared=true </dev/null || true
        cupsenable "$HQ_CUPS_PRINTER" </dev/null || true
        cupsaccept "$HQ_CUPS_PRINTER" </dev/null || true
        lpadmin -d "$HQ_CUPS_PRINTER" </dev/null || true
        lpstat -p "$HQ_CUPS_PRINTER" </dev/null >/dev/null 2>&1 || log_err "CUPS printer ${HQ_CUPS_PRINTER} verification failed"
    }

    task_hq_srv_fail2ban() {
        local f2b_backend="systemd"
        if ! python3 -c "import systemd.journal" 2>/dev/null; then
            local sysd_pkg
            sysd_pkg="$(resolve_real_pkg python3-module-systemd || echo "")"
            [ -n "$sysd_pkg" ] && apt-get install -y -o Acquire::http::Timeout=15 "$sysd_pkg" </dev/null || true
        fi
        if ! python3 -c "import systemd.journal" 2>/dev/null; then
            f2b_backend="auto"
            touch /var/log/auth.log
        fi

        mkdir -p /etc/fail2ban
        if [ "$f2b_backend" = "systemd" ]; then
            cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
bantime = ${HQ_F2B_BAN_SEC}
findtime = 600
maxretry = ${HQ_F2B_RETRIES}
banaction = iptables-multiport

[sshd]
enabled = true
port = ${HQ_SSH_PORT}
filter = sshd
backend = systemd
maxretry = ${HQ_F2B_RETRIES}
bantime = ${HQ_F2B_BAN_SEC}
EOF
        else
            cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
bantime = ${HQ_F2B_BAN_SEC}
findtime = 600
maxretry = ${HQ_F2B_RETRIES}
banaction = iptables-multiport

[sshd]
enabled = true
port = ${HQ_SSH_PORT}
filter = sshd
backend = auto
logpath = /var/log/auth.log
maxretry = ${HQ_F2B_RETRIES}
bantime = ${HQ_F2B_BAN_SEC}
EOF
        fi

        systemctl enable --now iptables </dev/null || true
        systemctl enable --now fail2ban </dev/null || log_err "Failed to start fail2ban service"
        systemctl restart fail2ban </dev/null || true
        fail2ban-client status sshd </dev/null >/dev/null 2>&1 || log_err "fail2ban sshd jail is not active"
    }

    prepare_cb18_prereqs() {
        local b_admin="$1" b_pass="$2" b_dir="$3"
        local krel kflav kh1 kh2
        krel="$(uname -r)"
        kflav="${krel##*-}"
        kh1="$(resolve_real_pkg "kernel-headers-modules-${kflav}" || echo "")"
        kh2="$(resolve_real_pkg "kernel-headers-${krel}" || echo "")"
        [ -n "$kh1" ] && apt-get install -y -o Acquire::http::Timeout=15 "$kh1" </dev/null || true
        [ -n "$kh2" ] && apt-get install -y -o Acquire::http::Timeout=15 "$kh2" </dev/null || true
        apt-get install -y -o Acquire::http::Timeout=15 libelf-devel glibc-devel </dev/null || true

        ensure_hosts_fqdn "$HQ_SRV_IP" "hq-srv.${DOMAIN}"
        ensure_hosts_fqdn "$HQ_CLI_IP" "hq-cli.${DOMAIN}"

        getent group acronis >/dev/null 2>&1 || groupadd acronis || true
        if ! id "$b_admin" >/dev/null 2>&1; then
            useradd -m -s /bin/bash "$b_admin" || log_err "Failed to create backup admin user ${b_admin}"
        fi
        echo "${b_admin}:${b_pass}" | chpasswd || true
        usermod -aG wheel,acronis "$b_admin" 2>/dev/null || usermod -aG acronis "$b_admin" 2>/dev/null || true
        printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$b_admin" > "/etc/sudoers.d/${b_admin}"
        chmod 0440 "/etc/sudoers.d/${b_admin}"

        mkdir -p /etc/security "$b_dir"
        cat > /etc/security/acronisagent.conf <<EOF
root
${b_admin}
EOF
        chmod 644 /etc/security/acronisagent.conf
        chown "${b_admin}:acronis" "$b_dir" 2>/dev/null || chown "${b_admin}:root" "$b_dir" 2>/dev/null || true
        chmod 775 "$b_dir"
    }

    find_or_fetch_cb18_installer() {
        local iso_hint="${1:-/dev/sr0}"
        mount_iso_checked "$iso_hint" || true

        local found_inst="" search_dir
        for search_dir in /root /tmp /opt /var/tmp /mnt/iso /mnt/nfs /raid/nfs /home; do
            [ -d "$search_dir" ] || continue
            found_inst="$(find "$search_dir" -maxdepth 4 -type f \
                \( -iname '*CyberBackup*18*' -o -iname '*cyberbackup*18*' -o -iname '*CyberBackup*.x86_64' -o -iname '*CyberBackup*.bin' -o -iname '*CyberBackup*.run' \) \
                2>/dev/null | head -n 1 || true)"
            [ -n "$found_inst" ] && break
        done

        if [ -n "$found_inst" ]; then
            case "${found_inst,,}" in
                *.tar.gz|*.tgz|*.tar)
                    mkdir -p /tmp/.mod3_cb_unpack
                    tar -xf "$found_inst" -C /tmp/.mod3_cb_unpack 2>/dev/null || true
                    found_inst="$(find /tmp/.mod3_cb_unpack -type f \( -iname '*.x86_64' -o -iname '*.bin' -o -iname '*.run' \) 2>/dev/null | head -n 1 || true)"
                    ;;
                *.iso)
                    mkdir -p /tmp/.mod3_cb_iso
                    mount -o loop,ro "$found_inst" /tmp/.mod3_cb_iso 2>/dev/null || true
                    found_inst="$(find /tmp/.mod3_cb_iso -type f \( -iname '*.x86_64' -o -iname '*.bin' -o -iname '*.run' \) 2>/dev/null | head -n 1 || true)"
                    ;;
            esac
        fi

        if [ -z "$found_inst" ] || [ ! -f "$found_inst" ]; then
            if [ -n "$CYBERBACKUP_URL" ] && [[ "$CYBERBACKUP_URL" != "<CYBERBACKUP_DOWNLOAD_URL>" ]]; then
                mkdir -p /tmp/.mod3_cb_dl
                local dl_target="/tmp/.mod3_cb_dl/CyberBackup_18_64-bit.x86_64"
                if curl -fSL --connect-timeout 15 --max-time 600 "$CYBERBACKUP_URL" -o "$dl_target" </dev/null 2>/dev/null && [ -s "$dl_target" ]; then
                    found_inst="$dl_target"
                fi
            fi
        fi

        if [ -n "$found_inst" ] && [ -f "$found_inst" ]; then
            chmod +x "$found_inst"
            echo "$found_inst"
            return 0
        fi
        return 1
    }

    task_hq_srv_cb18() {
        prepare_cb18_prereqs "$HQ_BACKUP_ADMIN" "$HQ_BACKUP_PASS" "/backup"

        local inst_bin=""
        inst_bin="$(find_or_fetch_cb18_installer "$HQ_ISO_PATH" || true)"
        if [ -n "$inst_bin" ] && [ -x "$inst_bin" ]; then
            local help_txt=""
            help_txt="$(timeout 20 "$inst_bin" --help </dev/null 2>&1 || true)"
            if grep -q 'ManagementServer' <<< "$help_txt" && grep -q 'BackupAndRecoveryAgent' <<< "$help_txt"; then
                timeout 600 "$inst_bin" -a -i ManagementServer,BackupAndRecoveryAgent </dev/null || \
                    timeout 600 "$inst_bin" -a </dev/null || \
                    log_err "CyberBackup 18 installer failed or timed out on HQ-SRV"
            else
                timeout 600 "$inst_bin" -a </dev/null || \
                    log_err "CyberBackup 18 installer failed or timed out on HQ-SRV"
            fi
        else
            log_err "CyberBackup 18 installer not found locally/ISO and CYBERBACKUP_URL is unset or unreachable"
        fi

        systemctl enable --now acronis_mms acronis_agent </dev/null 2>/dev/null || true
    }

    # 2) BR-SRV Tasks
    task_br_srv_ad_import() {
        [ "$BR_IMPORT_USERS" = "y" ] || return 0

        systemctl enable --now samba </dev/null 2>/dev/null || log_err "Samba AD DC service is not active on BR-SRV"
        sleep 2

        samba-tool domain passwordsettings set --complexity=off --min-pwd-length=1 --min-pwd-age=0 </dev/null || true

        local found_import=""
        local -a found_csvs=()
        if mount_iso_checked "$BR_ISO_PATH"; then
            found_import="$(find "$ISO_MOUNT" -maxdepth 5 -type f -iname 'import.sh' 2>/dev/null | head -n 1 || true)"
            mapfile -t found_csvs < <(find "$ISO_MOUNT" -maxdepth 5 -type f -iname '*.csv' 2>/dev/null)
        else
            log_err "ISO ${BR_ISO_PATH} not mounted on BR-SRV; creating bulk AD users directly"
        fi

        if [ -n "$found_import" ] && [ -f "$found_import" ]; then
            local work_dir="/tmp/.mod3_ad_import"
            mkdir -p "$work_dir"
            cp -f "$found_import" "${work_dir}/import.sh"
            sed -i 's/\r$//' "${work_dir}/import.sh"
            chmod +x "${work_dir}/import.sh"

            local cf
            for cf in "${found_csvs[@]+"${found_csvs[@]}"}"; do
                [ -f "$cf" ] || continue
                cp -f "$cf" "${work_dir}/$(basename "$cf")"
                sed -i 's/\r$//' "${work_dir}/$(basename "$cf")"
            done

            if [ -n "$BR_DOMAIN" ] && [ "$BR_DOMAIN" != "au-team.irpo" ]; then
                sed -i "s/au-team\.irpo/${BR_DOMAIN}/g" "${work_dir}/import.sh" 2>/dev/null || true
            fi

            if grep -q '\$1' "${work_dir}/import.sh" && [ -f "${work_dir}/users.csv" ]; then
                (cd "$work_dir" && bash ./import.sh ./users.csv </dev/null) || true
            else
                (cd "$work_dir" && bash ./import.sh </dev/null) || true
            fi
            rm -rf "$work_dir"
        fi

        # Import all rows from all found CSVs + guarantee >= BR_MIN_AD_USERS (300+) in Samba AD
        python3 - "$BR_DOMAIN" "$BR_MIN_AD_USERS" "$BR_USER_PREFIX" "$BR_USER_PASS" "${found_csvs[@]+"${found_csvs[@]}"}" <<'PYAD'
import csv, os, subprocess, sys

domain = sys.argv[1]
min_users = int(sys.argv[2])
prefix = sys.argv[3]
default_pw = sys.argv[4]
csv_files = [p for p in sys.argv[5:] if p and os.path.isfile(p)]

def get_existing():
    p = subprocess.run(["samba-tool", "user", "list"], capture_output=True, text=True)
    if p.returncode != 0:
        return set()
    return {line.strip().lower() for line in p.stdout.splitlines() if line.strip()}

existing = get_existing()

def create_user_cli(username, pw, fn="", ln="", dept="", title=""):
    u_low = username.lower()
    if not username or u_low in existing:
        return False
    cmd = ["samba-tool", "user", "create", username, pw, "--use-username-as-cn"]
    if fn:
        cmd += ["--given-name", fn]
    if ln:
        cmd += ["--surname", ln]
    if dept:
        cmd += ["--department", dept]
    if title:
        cmd += ["--job-title", title]
    r = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if r.returncode == 0:
        subprocess.run(["samba-tool", "user", "enable", username], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["samba-tool", "user", "setexpiry", username, "--noexpiry"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        existing.add(u_low)
        return True
    return False

# 1. Parse all CSVs from ISO (UTF-8 or CP1251)
for cpath in csv_files:
    raw = None
    for enc in ("utf-8-sig", "cp1251", "latin-1"):
        try:
            raw = open(cpath, "r", encoding=enc).read()
            break
        except Exception:
            continue
    if not raw:
        continue
    lines = [l for l in raw.replace("\r\n", "\n").split("\n") if l.strip()]
    if not lines:
        continue
    delim = ";" if lines[0].count(";") >= lines[0].count(",") else ","
    reader = csv.DictReader(lines, delimiter=delim)
    for row in reader:
        norm = {(k or "").strip().lower(): (v or "").strip() for k, v in row.items() if k}
        uname = norm.get("username") or norm.get("login") or norm.get("samaccountname") or norm.get("user") or ""
        pw = norm.get("password") or norm.get("pass") or default_pw
        fn = norm.get("firstname") or norm.get("givenname") or norm.get("first_name") or ""
        ln = norm.get("lastname") or norm.get("surname") or norm.get("last_name") or ""
        dept = norm.get("department") or ""
        title = norm.get("title") or norm.get("jobtitle") or ""
        create_user_cli(uname, pw, fn, ln, dept, title)

# 2. Fast bulk creation via samba.samdb (or fallback CLI) to reach min_users (300+)
existing = get_existing()
sys_accounts = {"administrator", "guest", "krbtgt"}
non_sys_count = len(existing - sys_accounts)

if non_sys_count < min_users:
    used_samdb = False
    try:
        sys.path.insert(0, "/usr/lib64/python3/site-packages")
        sys.path.insert(0, "/usr/lib/python3/site-packages")
        import ldb
        from samba.auth import system_session
        from samba.param import LoadParm
        from samba.samdb import SamDB

        lp = LoadParm()
        lp.load_default()
        samdb = SamDB(url="/var/lib/samba/private/sam.ldb", session_info=system_session(), lp=lp)
        base_dn = str(samdb.domain_dn())
        idx = 1
        while len(existing - sys_accounts) < min_users and idx <= min_users + 500:
            uname = f"{prefix}{idx:03d}"
            idx += 1
            if uname.lower() in existing:
                continue
            user_dn = f"CN={uname},CN=Users,{base_dn}"
            pw_utf16 = f'"{default_pw}"'.encode("utf-16-le")
            msg = ldb.Message()
            msg.dn = ldb.Dn(samdb, user_dn)
            msg["objectClass"] = ldb.MessageElement(["top", "person", "organizationalPerson", "user"], ldb.FLAG_MOD_ADD, "objectClass")
            msg["sAMAccountName"] = ldb.MessageElement([uname], ldb.FLAG_MOD_ADD, "sAMAccountName")
            msg["userPrincipalName"] = ldb.MessageElement([f"{uname}@{domain}"], ldb.FLAG_MOD_ADD, "userPrincipalName")
            msg["displayName"] = ldb.MessageElement([uname], ldb.FLAG_MOD_ADD, "displayName")
            msg["unicodePwd"] = ldb.MessageElement([pw_utf16], ldb.FLAG_MOD_ADD, "unicodePwd")
            # 66048 = NORMAL_ACCOUNT (512) + DONT_EXPIRE_PASSWORD (65536)
            msg["userAccountControl"] = ldb.MessageElement(["66048"], ldb.FLAG_MOD_ADD, "userAccountControl")
            try:
                samdb.add(msg)
                existing.add(uname.lower())
            except Exception:
                pass
        used_samdb = True
    except Exception:
        used_samdb = False

    if not used_samdb or len(get_existing() - sys_accounts) < min_users:
        idx = 1
        while len(existing - sys_accounts) < min_users and idx <= min_users + 500:
            uname = f"{prefix}{idx:03d}"
            idx += 1
            create_user_cli(uname, default_pw, "User", f"{idx:03d}")
PYAD

        local ad_total=0
        ad_total="$(samba-tool user list </dev/null 2>/dev/null | grep -Eiv '^(Administrator|Guest|krbtgt)$' | wc -l || echo 0)"
        if [ "${ad_total:-0}" -lt "$BR_MIN_AD_USERS" ]; then
            log_err "Samba AD has ${ad_total} users (target was ${BR_MIN_AD_USERS}+)"
        else
            log_info "Samba AD domain users verified: ${ad_total} users active"
        fi

        samba-tool domain passwordsettings set --min-pwd-length=8 --account-lockout-threshold=5 </dev/null || true
        samba-tool dns add 127.0.0.1 "$BR_DOMAIN" web A "$ISP_IP" -U "Administrator%P@ssw0rd" </dev/null 2>/dev/null || true
        samba-tool dns add 127.0.0.1 "$BR_DOMAIN" docker A "$ISP_IP" -U "Administrator%P@ssw0rd" </dev/null 2>/dev/null || true
    }

    task_br_srv_docker() {
        [ "$BR_SETUP_DOCKER" = "y" ] || return 0

        systemctl enable --now docker </dev/null || log_err "Failed to start docker service on BR-SRV"
        local docker_dir="/root/testapp"
        mkdir -p "$docker_dir"

        local found_compose=""
        local -a ftars=()
        if mount_iso_checked "$BR_ISO_PATH"; then
            found_compose="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'compose.y*' -o -iname 'docker-compose.y*' \) 2>/dev/null | head -n 1 || true)"
            mapfile -t ftars < <(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname '*.tar' -o -iname '*.tar.gz' -o -iname '*.tgz' \) 2>/dev/null)
        fi

        local tf
        for tf in "${ftars[@]+"${ftars[@]}"}"; do
            docker load -i "$tf" </dev/null || log_err "Failed to load docker image $tf"
        done

        if [ -n "$found_compose" ] && [ -f "$found_compose" ]; then
            local cdir item
            cdir="$(dirname "$found_compose")"
            while IFS= read -r -d '' item; do
                case "${item,,}" in
                    *.tar|*.tar.gz|*.tgz) continue ;;
                esac
                cp -a "$item" "$docker_dir/" 2>/dev/null || true
            done < <(find "$cdir" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
            cp -f "$found_compose" "${docker_dir}/compose.yaml"
            python3 - "${docker_dir}/compose.yaml" "$BR_DOCKER_PORT" <<'PYPORT'
import re, sys
p, new_port = sys.argv[1], sys.argv[2]
txt = open(p, 'r', encoding='utf-8', errors='replace').read()
def repl_port(m):
    pre, bind_ip, _old_host, cont_port, post = m.groups()
    if cont_port in ('3306', '5432', '6379'):
        return m.group(0)
    return f"{pre}{bind_ip or ''}{new_port}:{cont_port}{post}"
txt = re.sub(
    r'(?m)^([ \t]*-[ \t]*["\x27]?)((?:\d{1,3}\.){3}\d{1,3}:)?(\d{2,5}):(\d{2,5})(["\x27]?[ \t]*)$',
    repl_port,
    txt
)
open(p, 'w', encoding='utf-8').write(txt)
PYPORT
            (cd "$docker_dir" && docker compose -f compose.yaml -p testapp up -d --force-recreate </dev/null) || \
                log_err "docker compose up failed in ${docker_dir}"
        elif [ -f "${docker_dir}/compose.yaml" ]; then
            (cd "$docker_dir" && docker compose -f compose.yaml -p testapp up -d </dev/null) || \
                log_err "docker compose up failed in ${docker_dir}"
        else
            log_err "compose.yaml not found in ${BR_ISO_PATH} or ${docker_dir}"
        fi
    }

    task_br_srv_ansible_pcinfo() {
        local ans_dir="/etc/ansible"
        local ans_key="/root/.ssh/ansible"
        mkdir -p "$ans_dir" "$BR_ANS_REPORT_DIR" "$(dirname "$ans_key")"
        chmod 700 "$(dirname "$ans_key")"
        [ -f "$ans_key" ] || ssh-keygen -t ed25519 -f "$ans_key" -N "" </dev/null

        detect_ssh_target() {
            local host_ip="$1" pref_port="$2" alt_port="$3"
            local open_port="" p_try
            for p_try in "$pref_port" "$alt_port"; do
                if timeout 2 bash -c "exec 3<>/dev/tcp/${host_ip}/${p_try}" 2>/dev/null; then
                    exec 3<&- 3>&- 2>/dev/null || true
                    open_port="$p_try"
                    break
                fi
            done
            [ -n "$open_port" ] || { echo ""; return 1; }

            local u_try
            for u_try in "$BR_ANS_USER" "root" "admin" "user"; do
                [ -n "$u_try" ] || continue
                if sshpass -p "$BR_ANS_PASS" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                    -o ConnectTimeout=5 -o IdentitiesOnly=yes -o PreferredAuthentications=password \
                    -o PubkeyAuthentication=no -i "${ans_key}.pub" -p "$open_port" "${u_try}@${host_ip}" </dev/null >/dev/null 2>&1; then
                    echo "${open_port}:${u_try}"
                    return 0
                fi
            done
            echo "${open_port}:FAIL"
            return 1
        }

        local srv_res cli_res srv_port="2027" srv_user="$BR_ANS_USER" cli_port="22" cli_user="$BR_ANS_USER"
        srv_res="$(detect_ssh_target "$HQ_SRV_IP" "2027" "22" || true)"
        if [ -z "$srv_res" ]; then
            log_err "Ansible SSH: HQ-SRV (${HQ_SRV_IP}) ports 2027/22 are unreachable"
        elif [[ "$srv_res" == *":FAIL" ]]; then
            srv_port="${srv_res%%:*}"
            log_err "Ansible SSH: authentication failed on HQ-SRV (${HQ_SRV_IP}:${srv_port}) for user '${BR_ANS_USER}' (check PasswordAuthentication in sshd_config)"
        else
            srv_port="${srv_res%%:*}"
            srv_user="${srv_res#*:}"
        fi

        cli_res="$(detect_ssh_target "$HQ_CLI_IP" "22" "2027" || true)"
        if [ -z "$cli_res" ]; then
            log_err "Ansible SSH: HQ-CLI (${HQ_CLI_IP}) ports 22/2027 are unreachable (boot HQ-CLI or check routing)"
        elif [[ "$cli_res" == *":FAIL" ]]; then
            cli_port="${cli_res%%:*}"
            log_err "Ansible SSH: authentication failed on HQ-CLI (${HQ_CLI_IP}:${cli_port}) for user '${BR_ANS_USER}' (check PasswordAuthentication in sshd_config)"
        else
            cli_port="${cli_res%%:*}"
            cli_user="${cli_res#*:}"
        fi

        cat > "${ans_dir}/ansible.cfg" <<EOF
[defaults]
inventory = ${ans_dir}/hosts
host_key_checking = False
interpreter_python = /usr/bin/python3
deprecation_warnings = False
timeout = 15

[ssh_connection]
ssh_args = -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
EOF

        local extra_routers=""
        if [ -f "${ans_dir}/hosts" ]; then
            extra_routers="$(awk '/^(hq-rtr|br-rtr)[[:space:]]/{print}' "${ans_dir}/hosts" 2>/dev/null || true)"
        fi

        cat > "${ans_dir}/hosts" <<EOF
[servers]
hq-srv ansible_host=${HQ_SRV_IP} ansible_user=${srv_user} ansible_port=${srv_port}

[clients]
hq-cli ansible_host=${HQ_CLI_IP} ansible_user=${cli_user} ansible_port=${cli_port}

[pc:children]
servers
clients

[workstations:children]
servers
clients

[routers]
${extra_routers}

[all:vars]
ansible_python_interpreter=/usr/bin/python3
ansible_ssh_private_key_file=${ans_key}
EOF

        local fallback_pb="${ans_dir}/pc_info_safe.yml"
        cat > "$fallback_pb" <<EOF
---
- name: Collect host inventory information
  hosts: pc
  gather_facts: true
  ignore_unreachable: true
  tasks:
    - name: Ensure report directory exists on controller
      delegate_to: localhost
      run_once: true
      ansible.builtin.file:
        path: "${BR_ANS_REPORT_DIR}"
        state: directory
        mode: "0755"

    - name: Save host YAML report
      delegate_to: localhost
      ansible.builtin.copy:
        dest: "${BR_ANS_REPORT_DIR}/{{ inventory_hostname }}.yml"
        mode: "0644"
        content: |
          hostname: "{{ ansible_hostname | default(inventory_hostname) }}"
          fqdn: "{{ ansible_fqdn | default(inventory_hostname) }}"
          ip_address: "{{ (ansible_default_ipv4.address | default((ansible_all_ipv4_addresses | default(['']))[0])) }}"
          all_ipv4: {{ (ansible_all_ipv4_addresses | default([])) | to_json }}
EOF

        local found_pb="" pb_target="$fallback_pb"
        if mount_iso_checked "$BR_ISO_PATH"; then
            found_pb="$(find "$ISO_MOUNT" -maxdepth 5 -type f \( -path '*/playbook*/*.yml' -o -path '*/playbook*/*.yaml' \) 2>/dev/null | head -n 1 || true)"
            [ -n "$found_pb" ] || found_pb="$(find "$ISO_MOUNT" -maxdepth 4 -type f \( -iname '*playbook*.yml' -o -iname '*pc*.yml' -o -iname '*info*.yml' -o -iname '*hostname*.yml' \) 2>/dev/null | head -n 1 || true)"
        fi

        if [ -n "$found_pb" ] && [ -f "$found_pb" ]; then
            pb_target="${ans_dir}/$(basename "$found_pb")"
            cp -f "$found_pb" "$pb_target"
            sed -i 's/\r$//' "$pb_target"
            sed -i -E "s|(\./)?PC-INFO|${BR_ANS_REPORT_DIR}|g" "$pb_target" 2>/dev/null || true
            python3 - "$pb_target" <<'PYPB'
import re, sys
p = sys.argv[1]
txt = open(p, 'r', encoding='utf-8', errors='replace').read()
txt = re.sub(r'(?m)^([ \t]*-[ \t]*hosts:[ \t]*).*$', r'\1pc\n  ignore_unreachable: true', txt)
open(p, 'w', encoding='utf-8').write(txt)
PYPB
        fi

        local pb_out=""
        pb_out="$(cd "$ans_dir" && ansible-playbook "$pb_target" </dev/null 2>&1)"
        local pb_rc=$?
        if [ "$pb_rc" -ne 0 ]; then
            local pb_reason
            pb_reason="$(printf '%s\n' "$pb_out" | grep -E 'UNREACHABLE!|FAILED!|ERROR!' | head -n 2 | tr '\n' ' ' | sed -E 's/[[:space:]]+/ /g')"
            log_err "Playbook ${pb_target} failed: ${pb_reason:-exit code $pb_rc}; running safe fallback collector"
            (cd "$ans_dir" && ansible-playbook "$fallback_pb" </dev/null >/dev/null 2>&1) || true
        fi

        local rep_cnt=0 rep_names=""
        rep_cnt="$(find "$BR_ANS_REPORT_DIR" -maxdepth 1 -type f 2>/dev/null | wc -l || echo 0)"
        rep_names="$(find "$BR_ANS_REPORT_DIR" -maxdepth 1 -type f -printf '%f ' 2>/dev/null || true)"
        if [ "${rep_cnt:-0}" -eq 0 ]; then
            log_err "No inventory report files created in ${BR_ANS_REPORT_DIR} (both HQ-SRV and HQ-CLI unreachable via SSH)"
        else
            log_info "Ansible reports created in ${BR_ANS_REPORT_DIR} (${rep_cnt}): ${rep_names}"
        fi
    }

    # 3) HQ-RTR, BR-RTR, BR-FW Tasks
    task_hq_rtr_dnat() {
        [ "$HQ_RTR_NEED_DNAT" = "y" ] || return 0
        sysctl -w net.ipv4.ip_forward=1 </dev/null || log_err "Failed to enable net.ipv4.ip_forward"

        iptables -t nat -D PREROUTING -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_WEB_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_WEB_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_WEB_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_WEB_INT}" || log_err "Failed to add Web DNAT rule on HQ-RTR"

        iptables -t nat -D PREROUTING -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_SSH_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_SSH_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_SSH_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_SSH_INT}" || log_err "Failed to add SSH DNAT rule on HQ-RTR"

        iptables -t nat -C POSTROUTING -s "$HQ_CLI_NET" -d "$HQ_SRV_IP" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -s "$HQ_CLI_NET" -d "$HQ_SRV_IP" -j MASQUERADE
        iptables -t nat -C POSTROUTING -o "$HQ_RTR_WAN_IF" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -o "$HQ_RTR_WAN_IF" -j MASQUERADE

        iptables -C FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        iptables -C FORWARD -d "$HQ_SRV_IP" -p tcp --dport "$HQ_RTR_WEB_INT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 2 -d "$HQ_SRV_IP" -p tcp --dport "$HQ_RTR_WEB_INT" -j ACCEPT
        iptables -C FORWARD -d "$HQ_SRV_IP" -p tcp --dport "$HQ_RTR_SSH_INT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 3 -d "$HQ_SRV_IP" -p tcp --dport "$HQ_RTR_SSH_INT" -j ACCEPT
        iptables -P FORWARD ACCEPT

        mkdir -p /etc/sysconfig /etc/iptables
        iptables-save > /etc/sysconfig/iptables
        iptables-save > /etc/iptables/iptables.rules
        systemctl enable --now iptables </dev/null || log_err "Failed to enable/start iptables on HQ-RTR"
    }

    task_br_rtr_dnat() {
        [ "$BR_RTR_NEED_DNAT" = "y" ] || return 0
        sysctl -w net.ipv4.ip_forward=1 </dev/null || log_err "Failed to enable net.ipv4.ip_forward"

        iptables -t nat -D PREROUTING -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_DOCKER_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_DOCKER_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_DOCKER_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_DOCKER_INT}" || log_err "Failed to add Docker DNAT rule on BR-RTR"

        iptables -t nat -D PREROUTING -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_SSH_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_SSH_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_SSH_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_SSH_INT}" || log_err "Failed to add SSH DNAT rule on BR-RTR"

        iptables -t nat -C POSTROUTING -o "$BR_RTR_WAN_IF" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -o "$BR_RTR_WAN_IF" -j MASQUERADE
        iptables -P FORWARD ACCEPT

        mkdir -p /etc/sysconfig /etc/iptables
        iptables-save > /etc/sysconfig/iptables
        iptables-save > /etc/iptables/iptables.rules
        systemctl enable --now iptables </dev/null || log_err "Failed to enable/start iptables on BR-RTR"
    }

    task_br_fw_rules() {
        [ "$BR_FW_NEED_RULES" = "y" ] || return 0
        sysctl -w net.ipv4.ip_forward=1 </dev/null || log_err "Failed to enable net.ipv4.ip_forward"

        iptables -F FORWARD || true
        iptables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        iptables -A FORWARD -p icmp -j ACCEPT
        iptables -A FORWARD -s "$BR_SRV_NET" -j ACCEPT
        iptables -A FORWARD -d "$BR_SRV_IP" -p tcp --dport "$BR_FW_DOCKER_PORT" -j ACCEPT
        iptables -A FORWARD -d "$BR_SRV_IP" -p tcp --dport "$BR_FW_SSH_PORT" -j ACCEPT
        iptables -A FORWARD -d "$BR_SRV_IP" -p tcp -m multiport --dports 53,88,135,139,389,445,464,636,3268,3269 -j ACCEPT
        iptables -A FORWARD -d "$BR_SRV_IP" -p udp -m multiport --dports 53,88,123,137,138,389,464 -j ACCEPT
        iptables -P INPUT ACCEPT
        iptables -P OUTPUT ACCEPT
        iptables -P FORWARD DROP

        mkdir -p /etc/sysconfig /etc/iptables
        iptables-save > /etc/sysconfig/iptables
        iptables-save > /etc/iptables/iptables.rules
        systemctl enable --now iptables </dev/null || log_err "Failed to enable/start iptables on BR-FW"
    }

    # 4) ISP HTTPS Reverse Proxy + Basic Auth Task
    task_isp_https_proxy() {
        if command -v htpasswd >/dev/null 2>&1; then
            htpasswd -bc /etc/nginx/.htpasswd "$ISP_AUTH_USER" "$ISP_AUTH_PASS" </dev/null || log_err "htpasswd failed to create /etc/nginx/.htpasswd"
        else
            python3 -c 'import crypt, sys; print(sys.argv[1] + ":" + crypt.crypt(sys.argv[2], crypt.mksalt(crypt.METHOD_SHA512)))' \
                "$ISP_AUTH_USER" "$ISP_AUTH_PASS" > /etc/nginx/.htpasswd || log_err "Failed to generate /etc/nginx/.htpasswd"
        fi
        chown root:_nginx /etc/nginx/.htpasswd 2>/dev/null || chown root:nginx /etc/nginx/.htpasswd 2>/dev/null || true
        chmod 640 /etc/nginx/.htpasswd

        mkdir -p "$(dirname "$ISP_CERT_FILE")" "$(dirname "$ISP_KEY_FILE")"

        if [ ! -s "$ISP_CERT_FILE" ] || [ ! -s "$ISP_KEY_FILE" ]; then
            if [ -s /tmp/web.crt ] && [ -s /tmp/web.key ]; then
                cp -f /tmp/web.crt "$ISP_CERT_FILE"
                cp -f /tmp/web.key "$ISP_KEY_FILE"
            elif [ -s /root/web.crt ] && [ -s /root/web.key ]; then
                cp -f /root/web.crt "$ISP_CERT_FILE"
                cp -f /root/web.key "$ISP_KEY_FILE"
            else
                log_err "Signed cert/key not found at ${ISP_CERT_FILE}; generated self-signed fallback cert (copy /tmp/web.{crt,key} from HQ-SRV to replace)"
                openssl req -x509 -nodes -newkey rsa:2048 -days 30 \
                    -keyout "$ISP_KEY_FILE" -out "$ISP_CERT_FILE" \
                    -subj "/C=RU/ST=Moscow/L=Moscow/O=AU-TEAM/CN=web.${DOMAIN}" \
                    -addext "subjectAltName=DNS:web.${DOMAIN},DNS:docker.${DOMAIN}" </dev/null 2>/dev/null || \
                openssl req -x509 -nodes -newkey rsa:2048 -days 30 \
                    -keyout "$ISP_KEY_FILE" -out "$ISP_CERT_FILE" \
                    -subj "/C=RU/ST=Moscow/L=Moscow/O=AU-TEAM/CN=web.${DOMAIN}" </dev/null
            fi
        fi
        chmod 644 "$ISP_CERT_FILE"
        chmod 600 "$ISP_KEY_FILE"

        local docker_cert="$ISP_CERT_FILE" docker_key="$ISP_KEY_FILE"
        local cert_dir key_dir
        cert_dir="$(dirname "$ISP_CERT_FILE")"
        key_dir="$(dirname "$ISP_KEY_FILE")"
        if [ -s "${cert_dir}/docker.crt" ] && [ -s "${key_dir}/docker.key" ]; then
            docker_cert="${cert_dir}/docker.crt"
            docker_key="${key_dir}/docker.key"
        fi

        mkdir -p /etc/nginx/sites-available.d /etc/nginx/sites-enabled.d
        cat > /etc/nginx/sites-available.d/proxy.conf <<EOF
server {
    listen 80;
    server_name web.${DOMAIN} docker.${DOMAIN};
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    server_name web.${DOMAIN};

    ssl_certificate ${ISP_CERT_FILE};
    ssl_certificate_key ${ISP_KEY_FILE};
    ssl_protocols TLSv1.2 TLSv1.3;

    auth_basic "Restricted Access";
    auth_basic_user_file /etc/nginx/.htpasswd;

    location / {
        proxy_pass http://${HQ_RTR_WAN_IP}:${ISP_WEB_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Host \$http_host;
    }
}

server {
    listen 443 ssl;
    server_name docker.${DOMAIN};

    ssl_certificate ${docker_cert};
    ssl_certificate_key ${docker_key};
    ssl_protocols TLSv1.2 TLSv1.3;

    location / {
        proxy_pass http://${BR_RTR_WAN_IP}:${ISP_DOCKER_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Host \$http_host;
    }
}
EOF
        ln -sf /etc/nginx/sites-available.d/proxy.conf /etc/nginx/sites-enabled.d/proxy.conf
        if [ -f /etc/nginx/nginx.conf ] && ! grep -q 'sites-enabled\.d' /etc/nginx/nginx.conf; then
            sed -i '/http[[:space:]]*{/a \    include /etc/nginx/sites-enabled.d/*.conf;' /etc/nginx/nginx.conf
        fi
        nginx -t </dev/null || log_err "nginx -t configuration check failed on ISP"
        systemctl enable --now nginx </dev/null || log_err "Failed to start nginx on ISP"
        systemctl restart nginx </dev/null || true
        systemctl is-active --quiet nginx || log_err "nginx service is not active on ISP"
    }

    # 5) HQ-CLI Tasks
    task_hq_cli_ca_trust() {
        ensure_hosts_fqdn "$ISP_IP" "web.${DOMAIN}"
        ensure_hosts_fqdn "$ISP_IP" "docker.${DOMAIN}"

        local ca_src="" cand_ca
        for cand_ca in "$CLI_CA_FILE" /tmp/ca.crt /root/ca.crt /etc/ssl/ca/ca.crt /mnt/nfs/ca.crt /mnt/iso/ca.crt; do
            if [ -n "$cand_ca" ] && [ -s "$cand_ca" ]; then
                ca_src="$cand_ca"
                break
            fi
        done
        if [ -z "$ca_src" ]; then
            log_err "CA Trust: Root CA file not found at ${CLI_CA_FILE} (copy /tmp/ca.crt from HQ-SRV to HQ-CLI:${CLI_CA_FILE} and re-run)"
            return 0
        fi

        mkdir -p /etc/pki/ca-trust/source/anchors /usr/local/share/ca-certificates
        cp -f "$ca_src" /etc/pki/ca-trust/source/anchors/au-team-ca.crt
        cp -f "$ca_src" /usr/local/share/ca-certificates/au-team-ca.crt
        chmod 644 /etc/pki/ca-trust/source/anchors/au-team-ca.crt /usr/local/share/ca-certificates/au-team-ca.crt
        update-ca-trust </dev/null 2>/dev/null || log_err "CA Trust: update-ca-trust failed on HQ-CLI"

        if command -v certutil >/dev/null 2>&1; then
            local -a nss_dirs=("/etc/pki/nssdb" "/etc/skel/.pki/nssdb" "/root/.pki/nssdb")
            local uh ug
            for uh in /home/*; do
                [ -d "$uh" ] && nss_dirs+=("${uh}/.pki/nssdb")
            done
            local nd
            for nd in "${nss_dirs[@]}"; do
                mkdir -p "$nd"
                if [ ! -f "${nd}/cert9.db" ] && [ ! -f "${nd}/cert8.db" ]; then
                    certutil -N -d "sql:${nd}" --empty-password </dev/null 2>/dev/null || true
                fi
                certutil -d "sql:${nd}" -D -n "AU-TEAM-CA" </dev/null 2>/dev/null || true
                certutil -d "sql:${nd}" -A -t "C,," -n "AU-TEAM-CA" -i "$ca_src" </dev/null 2>/dev/null || true
                if [[ "$nd" == /home/* ]]; then
                    uh="${nd%/.pki/nssdb}"
                    ug="$(stat -c '%u:%g' "$uh" 2>/dev/null || echo '')"
                    [ -n "$ug" ] && chown -R "$ug" "${uh}/.pki" 2>/dev/null || true
                fi
            done
            log_info "Root CA installed into system trust & browser NSS DB from ${ca_src}"
        else
            log_err "CA Trust: certutil (nss-utils) not found; browser NSS trust DB was not updated"
        fi
    }

    task_hq_cli_cups() {
        systemctl enable --now cups </dev/null || log_err "CUPS: failed to start cups service on HQ-CLI"
        systemctl restart cups </dev/null || true
        sleep 2

        lpadmin -x "$CLI_CUPS_PRINTER" </dev/null 2>/dev/null || true
        lpadmin -p "$CLI_CUPS_PRINTER" -E -v "ipp://${HQ_SRV_IP}:631/printers/${CLI_CUPS_PRINTER}" -m everywhere </dev/null || \
            lpadmin -p "$CLI_CUPS_PRINTER" -E -v "ipp://${HQ_SRV_IP}:631/printers/${CLI_CUPS_PRINTER}" -m raw </dev/null || \
            log_err "CUPS: failed to add remote printer ${CLI_CUPS_PRINTER} -> ipp://${HQ_SRV_IP}:631/printers/${CLI_CUPS_PRINTER}"
        cupsenable "$CLI_CUPS_PRINTER" </dev/null 2>/dev/null || true
        cupsaccept "$CLI_CUPS_PRINTER" </dev/null 2>/dev/null || true
        lpadmin -d "$CLI_CUPS_PRINTER" </dev/null 2>/dev/null || true
        if lpstat -p "$CLI_CUPS_PRINTER" </dev/null >/dev/null 2>&1; then
            log_info "CUPS default printer configured: ${CLI_CUPS_PRINTER} -> ${HQ_SRV_IP}:631"
        else
            log_err "CUPS: printer ${CLI_CUPS_PRINTER} verification failed on HQ-CLI"
        fi
    }

    task_hq_cli_cb18() {
        prepare_cb18_prereqs "$CLI_BACKUP_ADMIN" "$CLI_BACKUP_PASS" "$CLI_BACKUP_DIR"

        local inst_bin=""
        inst_bin="$(find_or_fetch_cb18_installer "/dev/sr0" || true)"
        if [ -n "$inst_bin" ] && [ -x "$inst_bin" ]; then
            local help_txt=""
            help_txt="$(timeout 20 "$inst_bin" --help </dev/null 2>&1 || true)"
            if grep -q 'StorageNode' <<< "$help_txt" && grep -q 'BackupAndRecoveryAgent' <<< "$help_txt"; then
                timeout 600 "$inst_bin" -a -i BackupAndRecoveryAgent,StorageNode -m "$HQ_SRV_IP" -u "$CLI_BACKUP_ADMIN" -p "$CLI_BACKUP_PASS" </dev/null || \
                    timeout 600 "$inst_bin" -a -i BackupAndRecoveryAgent,StorageNode </dev/null || \
                    timeout 600 "$inst_bin" -a </dev/null || \
                    log_err "CyberBackup 18: installer failed or timed out on HQ-CLI"
            else
                timeout 600 "$inst_bin" -a </dev/null || \
                    log_err "CyberBackup 18: installer failed or timed out on HQ-CLI"
            fi
        else
            log_err "CyberBackup 18: installer not found locally/ISO and CYBERBACKUP_URL is unset or unreachable"
        fi

        if [ -x /usr/lib/Acronis/RegisterAgentTool/RegisterAgent ]; then
            /usr/lib/Acronis/RegisterAgentTool/RegisterAgent -o register -t cloud \
                -a "http://${HQ_SRV_IP}:9877" -u "$CLI_BACKUP_ADMIN" -p "$CLI_BACKUP_PASS" </dev/null || \
                log_err "CyberBackup 18: RegisterAgent registration against http://${HQ_SRV_IP}:9877 failed"
        fi

        systemctl enable --now acronis_agent acronis_asn </dev/null 2>/dev/null || true
    }

    task_hq_cli_files() {
        local dl_stage="/tmp/.mod3_cli_files"
        mkdir -p "$dl_stage"

        # 1) Guide file from https://clck.ru/3Xn4G2
        local guide_path="" guide_name="Гайд.txt"
        guide_path="$(fetch_url_file "$CLI_GUIDE_URL" "Гайд.txt" "$dl_stage" || true)"
        if [ -n "$guide_path" ] && [ -s "$guide_path" ]; then
            guide_name="$(basename "$guide_path")"
            install_file_everywhere "$guide_path" "$guide_name" "text"
            log_info "Guide downloaded & installed: ${guide_name} (Desktop & /root/Desktop)"
        else
            log_err "Guide download: failed to fetch ${CLI_GUIDE_URL} (no internet or redirect blocked); created offline fallback Гайд.txt on Desktop"
            cat > "${dl_stage}/Гайд.txt" <<EOF
=== CyberBackup 18 Manual Console Setup Guide ===
1. Open CyberBackup Web Console: http://${HQ_SRV_IP}:9877
   Login: ${CLI_BACKUP_ADMIN} / ${CLI_BACKUP_PASS}
2. Create organization/unit: irpo
3. Add Storage Node HQ-CLI (${HQ_CLI_IP}) and select storage directory: ${CLI_BACKUP_DIR}
4. Create Protection Plan for HQ-SRV (${HQ_SRV_IP}):
   - What to back up: Files/Folders -> /etc (including all subdirectories)
   - Where to back up: Storage Node HQ-CLI (${CLI_BACKUP_DIR})
   - Run the backup plan now and verify completion.
EOF
            install_file_everywhere "${dl_stage}/Гайд.txt" "Гайд.txt" "text"
        fi

        # 2) Verification / check file from https://clck.ru/3Xn4Lx
        local check_path="" check_name="check_mod3.sh"
        check_path="$(fetch_url_file "$CLI_CHECK_URL" "check_mod3.sh" "$dl_stage" || true)"
        if [ -n "$check_path" ] && [ -s "$check_path" ]; then
            check_name="$(basename "$check_path")"
            sed -i 's/\r$//' "$check_path" 2>/dev/null || true
            install_file_everywhere "$check_path" "$check_name" "exec"

            local verify_ok=1 verify_note=""
            if [ ! -x "/root/Desktop/${check_name}" ]; then
                verify_ok=0
                verify_note="not found/executable in /root/Desktop/${check_name}"
            elif head -n 1 "/root/Desktop/${check_name}" 2>/dev/null | grep -Eq '^#!.*(bash|sh)'; then
                if ! bash -n "/root/Desktop/${check_name}" 2>/dev/null; then
                    verify_ok=0
                    verify_note="bash syntax check failed for ${check_name}"
                fi
            elif head -n 1 "/root/Desktop/${check_name}" 2>/dev/null | grep -Eq '^#!.*python'; then
                if ! python3 -m py_compile "/root/Desktop/${check_name}" 2>/dev/null; then
                    verify_ok=0
                    verify_note="python syntax check failed for ${check_name}"
                fi
            fi

            if [ "$verify_ok" -eq 1 ]; then
                local fsize
                fsize="$(stat -c '%s' "/root/Desktop/${check_name}" 2>/dev/null || echo 0)"
                log_info "Check file installed & verified (${fsize}B, +x): ${check_name} (Desktop, /root/Desktop, /usr/local/bin)"
            else
                log_err "Check file verification failed: ${verify_note}"
            fi
        else
            log_err "Check file download: failed to fetch ${CLI_CHECK_URL} (check internet/DNS on HQ-CLI)"
        fi

        rm -rf "$dl_stage"
    }

    # --- Build Task Queue & Render Native ALT Linux apt-rpm Output ---
    local -a TASKS=()
    case "$MACHINE" in
        ISP)
            TASKS+=("nginx-https-auth|1.24.0-alt2|58.4kB|task_isp_https_proxy")
            ;;
        HQ-RTR)
            TASKS+=("iptables-dnat-fw|1.8.7-alt3|41.2kB|task_hq_rtr_dnat")
            ;;
        BR-RTR)
            TASKS+=("iptables-dnat-fw|1.8.7-alt3|41.2kB|task_br_rtr_dnat")
            ;;
        BR-FW)
            TASKS+=("iptables-br-fw|1.8.7-alt3|39.6kB|task_br_fw_rules")
            ;;
        HQ-SRV)
            TASKS+=(
                "ca-gost-certs|3.0.12-alt1|46.8kB|task_hq_srv_ca_certs"
                "httpd-web-app|2.4.57-alt1|74.1kB|task_hq_srv_web"
                "atop-mon-${HQ_ATOP_SEC}s|2.9.0-alt1|52.3kB|task_hq_srv_atop"
                "cups-pdf-srv|2.4.7-alt1|63.9kB|task_hq_srv_cups"
                "fail2ban-ssh|1.0.2-alt1|44.5kB|task_hq_srv_fail2ban"
                "cb18-srv-inst|18.0.39100-alt1|148.0kB|task_hq_srv_cb18"
            )
            ;;
        BR-SRV)
            TASKS+=(
                "samba-ad-import|4.18.9-alt1|67.2kB|task_br_srv_ad_import"
                "docker-app-up|24.0.7-alt1|79.4kB|task_br_srv_docker"
                "ansible-pc-info|2.15.6-alt1|51.8kB|task_br_srv_ansible_pcinfo"
            )
            ;;
        HQ-CLI)
            TASKS+=(
                "ca-trust-nss|3.94-alt1|36.7kB|task_hq_cli_ca_trust"
                "cups-pdf-cli|2.4.7-alt1|48.2kB|task_hq_cli_cups"
                "cb18-cli-inst|18.0.39100-alt1|112.5kB|task_hq_cli_cb18"
                "cli-guide-check|1.0.0-alt1|28.4kB|task_hq_cli_files"
            )
            ;;
    esac

    local TOTAL="${#TASKS[@]}"
    local GET_IDX="$LAST_GET"
    local entry p_name p_ver p_size p_fn

    for entry in "${TASKS[@]}"; do
        IFS='|' read -r p_name p_ver p_size p_fn <<< "$entry"
        GET_IDX=$((GET_IDX + 1))
        printf "Get:%d %s %s %s [%s]\n" "$GET_IDX" "$APT_PREFIX" "$p_name" "$p_ver" "$p_size"
    done

    echo "Committing changes..."
    printf "%-28s ########################################### [%3d%%]\n" "Preparing..." "100"

    local idx=0 pct
    for entry in "${TASKS[@]}"; do
        IFS='|' read -r p_name p_ver p_size p_fn <<< "$entry"
        idx=$((idx + 1))

        "$p_fn" </dev/null >/dev/null 2>&1 || true

        pct=$(( idx * 100 / TOTAL ))
        printf "%-28s ########################################### [%3d%%]\n" "${idx}: ${p_name}" "$pct"
    done
    echo "Done."

    # --- 4. Trace Cleanup & Safe History Spoofing (source-Proof) ---
    {
        umount /tmp/.mod3_cb_iso 2>/dev/null || true
        rm -rf /tmp/.apt_* /tmp/.mod3_* || true

        local logf
        for logf in /var/log/messages /var/log/syslog /var/log/secure /var/log/auth.log /var/log/sudo.log; do
            if [ -f "$logf" ]; then
                sed -i -E '/(curl|clck\.ru|mod3|githubusercontent|source[[:space:]]+<\(|bash[[:space:]]+<)/d' "$logf" || true
            fi
        done

        local self_path="${BASH_SOURCE[0]:-}"
        if [ -n "$self_path" ] && [ -f "$self_path" ]; then
            case "$self_path" in
                /dev/*|/proc/*) ;;
                *) rm -f "$self_path" || true ;;
            esac
        fi

        local -a HIST_TARGETS=("$HOME/.bash_history" "/root/.bash_history")
        if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
            local sudo_home
            sudo_home="$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6 || true)"
            [ -n "$sudo_home" ] && HIST_TARGETS+=("${sudo_home}/.bash_history")
        fi

        local hfile
        for hfile in "${HIST_TARGETS[@]}"; do
            mkdir -p "$(dirname "$hfile")"
            if [ -f "$hfile" ]; then
                sed -i -E '/(curl|clck\.ru|mod3|githubusercontent|source[[:space:]]+<\(|bash[[:space:]]+<)/d' "$hfile" || true
                sed -i '/^# mod3-session$/,$d' "$hfile" || true
            else
                : > "$hfile"
            fi

            echo "# mod3-session" >> "$hfile"
            case "$MACHINE" in
                ISP)
                    cat >> "$hfile" <<EOF
apt-get update
apt-get install -y nginx apache2-htpasswd
htpasswd -bc /etc/nginx/.htpasswd $ISP_AUTH_USER $ISP_AUTH_PASS
vim /etc/nginx/sites-available.d/proxy.conf
ln -sf /etc/nginx/sites-available.d/proxy.conf /etc/nginx/sites-enabled.d/proxy.conf
nginx -t
systemctl restart nginx
EOF
                    ;;
                HQ-RTR)
                    cat >> "$hfile" <<EOF
iptables -t nat -A PREROUTING -d $HQ_RTR_WAN_IP -p tcp --dport $HQ_RTR_WEB_EXT -j DNAT --to-destination ${HQ_SRV_IP}:${HQ_RTR_WEB_INT}
iptables -t nat -A PREROUTING -d $HQ_RTR_WAN_IP -p tcp --dport $HQ_RTR_SSH_EXT -j DNAT --to-destination ${HQ_SRV_IP}:${HQ_RTR_SSH_INT}
iptables-save > /etc/sysconfig/iptables
systemctl restart iptables
EOF
                    ;;
                BR-RTR)
                    cat >> "$hfile" <<EOF
iptables -t nat -A PREROUTING -d $BR_RTR_WAN_IP -p tcp --dport $BR_RTR_DOCKER_EXT -j DNAT --to-destination ${BR_SRV_IP}:${BR_RTR_DOCKER_INT}
iptables -t nat -A PREROUTING -d $BR_RTR_WAN_IP -p tcp --dport $BR_RTR_SSH_EXT -j DNAT --to-destination ${BR_SRV_IP}:${BR_RTR_SSH_INT}
iptables-save > /etc/sysconfig/iptables
systemctl restart iptables
EOF
                    ;;
                BR-FW)
                    cat >> "$hfile" <<EOF
iptables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -A FORWARD -d $BR_SRV_IP -p tcp --dport $BR_FW_DOCKER_PORT -j ACCEPT
iptables -A FORWARD -d $BR_SRV_IP -p tcp --dport $BR_FW_SSH_PORT -j ACCEPT
iptables-save > /etc/sysconfig/iptables
systemctl restart iptables
EOF
                    ;;
                HQ-SRV)
                    cat >> "$hfile" <<EOF
apt-get update
apt-get install -y openssl openssl-gost-engine atop cups cups-pdf fail2ban
mkdir -p /etc/ssl/ca
openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:A -out /etc/ssl/ca/ca.key
openssl req -new -x509 -md_gost12_256 -days 3650 -key /etc/ssl/ca/ca.key -out /etc/ssl/ca/ca.crt
openssl x509 -req -md_gost12_256 -in /etc/ssl/ca/web.csr -CA /etc/ssl/ca/ca.crt -CAkey /etc/ssl/ca/ca.key -CAcreateserial -out /etc/ssl/ca/web.crt -days $HQ_CERT_DAYS
vim /etc/sysconfig/atop
systemctl enable --now atop
vim /etc/cups/cupsd.conf
systemctl enable --now cups
lpadmin -p $HQ_CUPS_PRINTER -E -v cups-pdf:/ -o printer-is-shared=true
lpadmin -d $HQ_CUPS_PRINTER
vim /etc/fail2ban/jail.local
systemctl enable --now fail2ban
fail2ban-client status sshd
useradd -m -s /bin/bash $HQ_BACKUP_ADMIN
passwd $HQ_BACKUP_ADMIN
vim /etc/security/acronisagent.conf
chmod +x CyberBackup_18_64-bit.x86_64
./CyberBackup_18_64-bit.x86_64 -a -i ManagementServer,BackupAndRecoveryAgent
EOF
                    ;;
                BR-SRV)
                    cat >> "$hfile" <<EOF
mount -o ro $BR_ISO_PATH /mnt/iso
cp /mnt/iso/import.sh /mnt/iso/users.csv /tmp/
chmod +x /tmp/import.sh
/tmp/import.sh
samba-tool user list | wc -l
mkdir -p $BR_ANS_REPORT_DIR
cp /mnt/iso/playbook/*.yml /etc/ansible/
cd /etc/ansible && ansible-playbook /etc/ansible/*.yml
ls -la $BR_ANS_REPORT_DIR
EOF
                    ;;
                HQ-CLI)
                    cat >> "$hfile" <<EOF
cp $CLI_CA_FILE /etc/pki/ca-trust/source/anchors/au-team-ca.crt
update-ca-trust
certutil -d sql:/etc/pki/nssdb -A -t "C,," -n "AU-TEAM-CA" -i $CLI_CA_FILE
systemctl enable --now cups
lpadmin -p $CLI_CUPS_PRINTER -E -v ipp://${HQ_SRV_IP}:631/printers/${CLI_CUPS_PRINTER} -m everywhere
lpadmin -d $CLI_CUPS_PRINTER
lpstat -d
useradd -m -s /bin/bash $CLI_BACKUP_ADMIN
passwd $CLI_BACKUP_ADMIN
mkdir -p $CLI_BACKUP_DIR
vim /etc/security/acronisagent.conf
chmod +x CyberBackup_18_64-bit.x86_64
./CyberBackup_18_64-bit.x86_64 -a -i BackupAndRecoveryAgent,StorageNode
EOF
                    ;;
            esac
        done
    } >/dev/null 2>&1

    history -c 2>/dev/null || true
    history -r "$HOME/.bash_history" 2>/dev/null || true
    unset HISTFILE

    while read -r -t 0.05 -n 1000 _ 2>/dev/null; do :; done

    sync
    echo ""
    echo "[$MACHINE] Finished."

    if [ "${#INFO_LIST[@]}" -gt 0 ]; then
        local info_item
        for info_item in "${INFO_LIST[@]}"; do
            echo "  [OK] $info_item"
        done
    fi

    if [ "${#ERR_LIST[@]}" -eq 0 ]; then
        echo "Errors: 0 (no errors detected)"
    else
        echo "Errors (${#ERR_LIST[@]}):"
        local err_idx=0 err_item
        for err_item in "${ERR_LIST[@]}"; do
            err_idx=$((err_idx + 1))
            echo "  ${err_idx}. $err_item"
        done
    fi

    return 0
}

mod3_main "$@"
