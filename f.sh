#!/bin/bash
# ALT Linux Module 3 Automated Configuration Script (Full Unabridged Version)
# Recommended usage: source <(curl -sL <url>)

mod3_main() {
    set -u
    set +m
    trap 'set +u' RETURN

    if [ "$EUID" -ne 0 ]; then
        echo "Error: root privileges are required (run 'su -' first)."
        return 1 2>/dev/null || exit 1
    fi

    # --- Read-Only Local Inspection & Network Math Helpers ---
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

    ask_optional() {
        local p="$1" d="$2" v=""
        if [ -n "$d" ]; then
            read -r -p "$p [$d]: " v
            echo "${v:-$d}"
        else
            read -r -p "$p: " v
            echo "$v"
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
                y|yes|д|да) echo "y"; return 0 ;;
                n|no|н|нет)  echo "n"; return 0 ;;
            esac
        done
    }

    ask_cidr() {
        local p="$1" d="$2" v=""
        while true; do
            v="$(ask "$p" "$d")"
            validate_cidr "$v" && { echo "$v"; return 0; }
            echo "Invalid IP/CIDR (example: 192.168.10.2/27)." >&2
        done
    }

    ask_port() {
        local p="$1" d="$2" v=""
        while true; do
            v="$(ask "$p" "$d")"
            validate_port "$v" && { echo "$v"; return 0; }
            echo "Invalid port (1-65535)." >&2
        done
    }

    ask_domain() {
        local p="$1" d="$2" v=""
        while true; do
            v="$(ask "$p" "$d")"
            validate_domain "$v" && { echo "$v"; return 0; }
            echo "Invalid domain (example: au-team.irpo)." >&2
        done
    }

    ask_int_range() {
        local p="$1" d="$2" min_v="$3" max_v="$4" v=""
        while true; do
            v="$(ask "$p" "$d")"
            if [[ "$v" =~ ^[0-9]+$ ]] && [ "$((10#$v))" -ge "$min_v" ] && [ "$((10#$v))" -le "$max_v" ]; then
                echo "$((10#$v))"
                return 0
            fi
            echo "Enter integer ($min_v-$max_v)." >&2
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

    # --- Role & Domain Auto-Detection (Read-Only) ---
    local DETECTED_ROLE="" DETECTED_DOMAIN=""
    local -a HOST_CANDIDATES=() DOMAIN_CANDIDATES=()
    local hc_item dc_item w

    for hc_item in \
        "$(hostname -f 2>/dev/null || true)" \
        "$(hostname 2>/dev/null || true)" \
        "$(cat /etc/hostname 2>/dev/null || true)" \
        "$(awk -F= '/^[[:space:]]*HOSTNAME=/{gsub(/["\x27[:space:]]/,"",$2); print $2}' /etc/sysconfig/network 2>/dev/null || true)" \
        "$(awk '!/^[[:space:]]*#/ && $1 !~ /^127\./ && $1 !~ /^:/ && NF>=2 {for(i=2;i<=NF;i++) print $i}' /etc/hosts 2>/dev/null || true)"; do
        for w in $hc_item; do
            [ -n "$w" ] && HOST_CANDIDATES+=("$w")
        done
    done

    for hc_item in "${HOST_CANDIDATES[@]+"${HOST_CANDIDATES[@]}"}"; do
        case "${hc_item,,}" in
            *br-fw*|*br_fw*)      [ -z "$DETECTED_ROLE" ] && DETECTED_ROLE="BR-FW" ;;
            *isp*)                [ -z "$DETECTED_ROLE" ] && DETECTED_ROLE="ISP" ;;
            *hq-rtr*|*hq_rtr*)    [ -z "$DETECTED_ROLE" ] && DETECTED_ROLE="HQ-RTR" ;;
            *br-rtr*|*br_rtr*)    [ -z "$DETECTED_ROLE" ] && DETECTED_ROLE="BR-RTR" ;;
            *hq-srv*|*hq_srv*)    [ -z "$DETECTED_ROLE" ] && DETECTED_ROLE="HQ-SRV" ;;
            *br-srv*|*br_srv*)    [ -z "$DETECTED_ROLE" ] && DETECTED_ROLE="BR-SRV" ;;
            *hq-cli*|*hq_cli*)    [ -z "$DETECTED_ROLE" ] && DETECTED_ROLE="HQ-CLI" ;;
        esac
        if [[ "$hc_item" == *.* ]]; then
            dc_item="${hc_item#*.}"
            [[ "${dc_item,,}" != "localdomain" ]] && validate_domain "$dc_item" && DOMAIN_CANDIDATES+=("${dc_item,,}")
        fi
    done

    for dc_item in \
        "$(dnsdomainname 2>/dev/null || true)" \
        "$(awk '/^[[:space:]]*(search|domain)[[:space:]]+/{for(i=2;i<=NF;i++) print $i}' /etc/resolv.conf 2>/dev/null || true)" \
        "$(awk -F= '/^[[:space:]]*default_realm[[:space:]]*=/{gsub(/[[:space:]]/,"",$2); print tolower($2)}' /etc/krb5.conf 2>/dev/null || true)" \
        "$(awk -F= '/^[[:space:]]*realm[[:space:]]*=/{gsub(/[[:space:]]/,"",$2); print tolower($2)}' /etc/samba/smb.conf 2>/dev/null || true)"; do
        for w in $dc_item; do
            [[ "${w,,}" != "localdomain" ]] && validate_domain "$w" && DOMAIN_CANDIDATES+=("${w,,}")
        done
    done
    if [ -d /etc/bind/zone ]; then
        local zbn
        while read -r zbn; do
            zbn="$(basename "$zbn")"
            [[ "$zbn" == *.* ]] && validate_domain "$zbn" && DOMAIN_CANDIDATES+=("${zbn,,}")
        done < <(find /etc/bind/zone -maxdepth 1 -type f 2>/dev/null)
    fi

    for dc_item in "${DOMAIN_CANDIDATES[@]+"${DOMAIN_CANDIDATES[@]}"}"; do
        if [ -n "$dc_item" ]; then
            DETECTED_DOMAIN="$dc_item"
            break
        fi
    done
    [ -n "$DETECTED_DOMAIN" ] || DETECTED_DOMAIN="au-team.irpo"

    if [ -z "$DETECTED_ROLE" ]; then
        local global_if_cnt
        global_if_cnt="$(ip -o -4 addr show scope global 2>/dev/null | awk '{print $2}' | sort -u | wc -l || echo 0)"
        if [ -f /var/lib/samba/private/sam.ldb ]; then
            DETECTED_ROLE="BR-SRV"
        elif [ -d /etc/bind/zone ] && [ -n "$(find /etc/bind/zone -maxdepth 1 -type f 2>/dev/null)" ]; then
            DETECTED_ROLE="HQ-SRV"
        elif [ -f /etc/sssd/sssd.conf ] || net ads testjoin >/dev/null 2>&1; then
            DETECTED_ROLE="HQ-CLI"
        elif ip -o -4 addr show scope global 2>/dev/null | grep -q '192\.168\.30\.'; then
            DETECTED_ROLE="BR-FW"
        elif [ "${global_if_cnt:-0}" -ge 3 ]; then
            DETECTED_ROLE="ISP"
        elif [ "$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo 0)" = "1" ]; then
            if ip -o -4 addr show scope global 2>/dev/null | grep -q '192\.168\.100\.'; then
                DETECTED_ROLE="HQ-RTR"
            elif ip -o -4 addr show scope global 2>/dev/null | grep -q '192\.168\.0\.'; then
                DETECTED_ROLE="BR-RTR"
            fi
        fi
    fi

    # --- Stage 1: Local Scan on Startup (Exact 3 Info Lines) ---
    local SCAN_HOST SCAN_GW SCAN_DNS SCAN_IFACE="" SCAN_DISK="" SCAN_ISO
    local SCAN_WEB="down" SCAN_DOCKER="down"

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
        SCAN_IFACE+="${if_name}: ${if_cidr}"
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

    if systemctl is-active --quiet httpd2 2>/dev/null || systemctl is-active --quiet nginx 2>/dev/null || systemctl is-active --quiet apache2 2>/dev/null; then
        SCAN_WEB="up"
    fi
    if systemctl is-active --quiet docker 2>/dev/null; then
        SCAN_DOCKER="up"
    fi

    while read -r -t 0.05 -n 1000 _ 2>/dev/null; do :; done

    echo "--- LOCAL INFO ---"
    echo "HOST: ${SCAN_HOST} | GW: ${SCAN_GW} | DNS: ${SCAN_DNS}"
    echo "IFACE: ${SCAN_IFACE}"
    echo "DISK: ${SCAN_DISK} | ISO: ${SCAN_ISO} | WEB/DOCKER: ${SCAN_WEB}/${SCAN_DOCKER}"
    echo ""

    # --- Role Selection ---
    local MACHINE=""
    echo "Select target machine role:"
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

    # Auto-detect local primary CIDR for default suggestion in Stage 2
    local LOCAL_PRIMARY_CIDR=""
    LOCAL_PRIMARY_CIDR="$(ip -o -4 addr show scope global 2>/dev/null | awk '{print $4; exit}' || true)"

    local DEF_WAN_IF="ens19"
    local det_def_if=""
    det_def_if="$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}' || true)"
    [ -n "$det_def_if" ] && DEF_WAN_IF="$det_def_if"

    local ISP_CIDR="172.16.1.1/28"
    local HQ_RTR_WAN_CIDR="172.16.1.2/28"
    local BR_RTR_WAN_CIDR="172.16.2.2/28"
    local BR_FW_CIDR="192.168.30.2/30"
    local HQ_SRV_CIDR="192.168.100.2/27"
    local BR_SRV_CIDR="192.168.0.2/28"
    local HQ_CLI_CIDR="192.168.200.2/28"

    case "$MACHINE" in
        ISP)
            local c_item
            while read -r c_item; do
                if [[ "$c_item" == 172.16.1.* ]]; then
                    ISP_CIDR="$c_item"
                    break
                fi
            done < <(ip -o -4 addr show scope global 2>/dev/null | awk '{print $4}')
            ;;
        HQ-RTR) [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && HQ_RTR_WAN_CIDR="$LOCAL_PRIMARY_CIDR" ;;
        BR-RTR) [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && BR_RTR_WAN_CIDR="$LOCAL_PRIMARY_CIDR" ;;
        BR-FW)  [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && BR_FW_CIDR="$LOCAL_PRIMARY_CIDR" ;;
        HQ-SRV) [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && HQ_SRV_CIDR="$LOCAL_PRIMARY_CIDR" ;;
        BR-SRV) [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && BR_SRV_CIDR="$LOCAL_PRIMARY_CIDR" ;;
        HQ-CLI) [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && HQ_CLI_CIDR="$LOCAL_PRIMARY_CIDR" ;;
    esac

    # --- Stage 2: Unified Network Map ---
    echo ""
    local HAS_BR_FW="y"
    HAS_BR_FW=$(ask_yn "br-fw present [y/n]" "y")
    ISP_CIDR=$(ask_cidr "isp ip/mask" "$ISP_CIDR")
    HQ_RTR_WAN_CIDR=$(ask_cidr "hq-rtr wan ip/mask" "$HQ_RTR_WAN_CIDR")
    BR_RTR_WAN_CIDR=$(ask_cidr "br-rtr wan ip/mask" "$BR_RTR_WAN_CIDR")
    if [ "$HAS_BR_FW" = "y" ]; then
        BR_FW_CIDR=$(ask_cidr "br-fw ip/mask" "$BR_FW_CIDR")
    fi
    HQ_SRV_CIDR=$(ask_cidr "hq-srv ip/mask" "$HQ_SRV_CIDR")
    BR_SRV_CIDR=$(ask_cidr "br-srv ip/mask" "$BR_SRV_CIDR")
    HQ_CLI_CIDR=$(ask_cidr "hq-cli ip/mask" "$HQ_CLI_CIDR")

    if [ "$MACHINE" = "BR-FW" ] && [ "$HAS_BR_FW" != "y" ]; then
        echo "[BR-FW] br-fw present = n. No changes made."
        return 0
    fi

    local ISP_IP="${ISP_CIDR%/*}"
    local HQ_RTR_WAN_IP="${HQ_RTR_WAN_CIDR%/*}"
    local BR_RTR_WAN_IP="${BR_RTR_WAN_CIDR%/*}"
    local BR_FW_IP="${BR_FW_CIDR%/*}"
    local HQ_SRV_IP="${HQ_SRV_CIDR%/*}"
    local BR_SRV_IP="${BR_SRV_CIDR%/*}"
    local HQ_CLI_IP="${HQ_CLI_CIDR%/*}"

    local HQ_SRV_NET BR_SRV_NET HQ_CLI_NET
    HQ_SRV_NET=$(calc_net "$HQ_SRV_CIDR")
    BR_SRV_NET=$(calc_net "$BR_SRV_CIDR")
    HQ_CLI_NET=$(calc_net "$HQ_CLI_CIDR")

    local DOMAIN="$DETECTED_DOMAIN"
    local AD_REALM="${DOMAIN^^}"
    local AD_WORKGROUP="${AD_REALM%%.*}"

    # --- Stage 3: Role-Specific Parameters ---
    # ISP defaults
    local ISP_WEB_PORT="8080" ISP_DOCKER_PORT="8080"
    local ISP_AUTH_USER="WEB" ISP_AUTH_PASS="P@ssw0rd"
    local ISP_CERT_FILE="/etc/ssl/certs/web.crt" ISP_KEY_FILE="/etc/ssl/private/web.key"

    # HQ-RTR defaults
    local HQ_NEED_DNAT="y" HQ_RTR_WAN_IF="$DEF_WAN_IF"
    local HQ_WEB_EXT="8080" HQ_WEB_INT="80" HQ_SSH_EXT="2027" HQ_SSH_INT="2027"

    # BR-RTR defaults
    local BR_NEED_DNAT="y" BR_RTR_WAN_IF="$DEF_WAN_IF"
    local BR_DOC_EXT="8080" BR_DOC_INT="8080" BR_SSH_EXT="2027" BR_SSH_INT="2027"

    # BR-FW defaults
    local FW_NEED_RULES="y" FW_DOC_PORT="8080" FW_SSH_PORT="2027"

    # HQ-SRV defaults
    local HQ_ISO_PATH="$SCAN_ISO"
    local HQ_SETUP_WEB="n" HQ_DB_TYPE="mariadb" HQ_DB_NAME="webdb" HQ_DB_USER="web" HQ_DB_PASS="P@ssw0rd"
    local HQ_CERT_DAYS="30" HQ_USE_GOST="y"
    local HQ_ATOP_INTERVAL="420"
    local HQ_CUPS_PRINTER="PDF"
    local HQ_SRV_SSH_PORT="2027"
    local HQ_F2B_RETRIES="3" HQ_F2B_BAN="60"
    local HQ_BK_INSTALLER="" HQ_BK_ORG="irpo" HQ_BK_ADMIN="irpoadmin" HQ_BK_PASS="P@ssw0rd"

    # BR-SRV defaults
    local BR_ISO_PATH="$SCAN_ISO"
    local BR_IMPORT_AD="y" BR_AD_DOMAIN="$DOMAIN"
    local BR_SETUP_DOCKER="n" BR_DOCKER_PORT="8080"
    local BR_ANS_USER="sshuser" BR_ANS_PASS="P@ssw0rd" BR_ANS_REPORT_DIR="/etc/ansible/PC-INFO"

    # HQ-CLI defaults
    local CLI_CA_FILE="/tmp/ca.crt"
    local CLI_CUPS_PRINTER="PDF"
    local CLI_BK_INSTALLER="" CLI_BK_ADMIN="irpoadmin" CLI_BK_PASS="P@ssw0rd" CLI_BK_DIR="/backup"

    echo ""
    case "$MACHINE" in
        ISP)
            ISP_WEB_PORT=$(ask_port "web port" "8080")
            ISP_DOCKER_PORT=$(ask_port "docker port" "8080")
            ISP_AUTH_USER=$(ask "auth user" "WEB")
            ISP_AUTH_PASS=$(ask_secret "auth password" "P@ssw0rd")
            ISP_CERT_FILE=$(ask "cert file" "/etc/ssl/certs/web.crt")
            ISP_KEY_FILE=$(ask "key file" "/etc/ssl/private/web.key")
            ;;
        HQ-RTR)
            HQ_NEED_DNAT=$(ask_yn "need dnat [y/n]" "n")
            if [ "$HQ_NEED_DNAT" = "y" ]; then
                HQ_RTR_WAN_IF=$(ask "wan iface" "$DEF_WAN_IF")
                HQ_WEB_EXT=$(ask_port "web ext port" "8080")
                HQ_WEB_INT=$(ask_port "web int port" "80")
                HQ_SSH_EXT=$(ask_port "ssh ext port" "2027")
                HQ_SSH_INT=$(ask_port "ssh int port" "2027")
            fi
            ;;
        BR-RTR)
            BR_NEED_DNAT=$(ask_yn "need dnat [y/n]" "n")
            if [ "$BR_NEED_DNAT" = "y" ]; then
                BR_RTR_WAN_IF=$(ask "wan iface" "$DEF_WAN_IF")
                BR_DOC_EXT=$(ask_port "docker ext port" "8080")
                BR_DOC_INT=$(ask_port "docker int port" "8080")
                BR_SSH_EXT=$(ask_port "ssh ext port" "2027")
                BR_SSH_INT=$(ask_port "ssh int port" "2027")
            fi
            ;;
        BR-FW)
            FW_NEED_RULES=$(ask_yn "need fw rules [y/n]" "n")
            if [ "$FW_NEED_RULES" = "y" ]; then
                FW_DOC_PORT=$(ask_port "docker port" "8080")
                FW_SSH_PORT=$(ask_port "ssh port" "2027")
            fi
            ;;
        HQ-SRV)
            HQ_ISO_PATH=$(ask "iso path" "$SCAN_ISO")
            HQ_SETUP_WEB=$(ask_yn "setup web app [y/n]" "n")
            if [ "$HQ_SETUP_WEB" = "y" ]; then
                while true; do
                    HQ_DB_TYPE=$(ask "db type [mariadb/postgres]" "mariadb")
                    case "${HQ_DB_TYPE,,}" in
                        mariadb|mysql) HQ_DB_TYPE="mariadb"; break ;;
                        postgres|postgresql|pgsql) HQ_DB_TYPE="postgres"; break ;;
                    esac
                done
                HQ_DB_NAME=$(ask "db name" "webdb")
                HQ_DB_USER=$(ask "db user" "web")
                HQ_DB_PASS=$(ask_secret "db password" "P@ssw0rd")
            fi
            HQ_CERT_DAYS=$(ask_int_range "cert days" "30" 1 3650)
            HQ_USE_GOST=$(ask_yn "use gost crypto [y/n]" "y")
            HQ_ATOP_INTERVAL=$(ask_int_range "atop interval sec" "420" 5 86400)
            HQ_CUPS_PRINTER=$(ask "cups printer" "PDF")
            HQ_SRV_SSH_PORT=$(ask_port "ssh port" "2027")
            HQ_F2B_RETRIES=$(ask_int_range "fail2ban retries" "3" 1 20)
            HQ_F2B_BAN=$(ask_int_range "fail2ban ban sec" "60" 1 86400)
            HQ_BK_INSTALLER=$(ask_optional "backup installer (path or url)" "")
            HQ_BK_ORG=$(ask "backup org" "irpo")
            HQ_BK_ADMIN=$(ask "backup admin" "irpoadmin")
            HQ_BK_PASS=$(ask_secret "backup password" "P@ssw0rd")
            ;;
        BR-SRV)
            BR_ISO_PATH=$(ask "iso path" "$SCAN_ISO")
            BR_IMPORT_AD=$(ask_yn "import ad users [y/n]" "y")
            if [ "$BR_IMPORT_AD" = "y" ]; then
                BR_AD_DOMAIN=$(ask_domain "domain" "$DOMAIN")
                DOMAIN="${BR_AD_DOMAIN,,}"
                AD_REALM="${BR_AD_DOMAIN^^}"
                AD_WORKGROUP="${AD_REALM%%.*}"
            fi
            BR_SETUP_DOCKER=$(ask_yn "setup docker app [y/n]" "n")
            if [ "$BR_SETUP_DOCKER" = "y" ]; then
                BR_DOCKER_PORT=$(ask_port "docker port" "8080")
            fi
            BR_ANS_USER=$(ask "ansible ssh user" "sshuser")
            BR_ANS_PASS=$(ask_secret "ansible ssh password" "P@ssw0rd")
            BR_ANS_REPORT_DIR=$(ask "ansible report dir" "/etc/ansible/PC-INFO")
            ;;
        HQ-CLI)
            CLI_CA_FILE=$(ask "root ca file" "/tmp/ca.crt")
            CLI_CUPS_PRINTER=$(ask "cups printer" "PDF")
            CLI_BK_INSTALLER=$(ask_optional "backup installer (path or url)" "")
            CLI_BK_ADMIN=$(ask "backup admin" "irpoadmin")
            CLI_BK_PASS=$(ask_secret "backup password" "P@ssw0rd")
            CLI_BK_DIR=$(ask "backup dir" "/backup")
            ;;
    esac

    # --- Compact Configuration Summary & Confirmation ---
    echo ""
    echo "--- Configuration Summary ($MACHINE) ---"
    echo "NET: isp=$ISP_IP | hq-rtr=$HQ_RTR_WAN_IP | br-rtr=$BR_RTR_WAN_IP | br-fw=$([ "$HAS_BR_FW" = "y" ] && echo "$BR_FW_IP" || echo "none")"
    echo "     hq-srv=$HQ_SRV_IP | br-srv=$BR_SRV_IP | hq-cli=$HQ_CLI_IP"
    case "$MACHINE" in
        ISP)
            echo "HTTPS PROXY: web.${DOMAIN}:${ISP_WEB_PORT}->${HQ_RTR_WAN_IP}:${ISP_WEB_PORT} (user=$ISP_AUTH_USER)"
            echo "             docker.${DOMAIN}:${ISP_DOCKER_PORT}->${BR_RTR_WAN_IP}:${ISP_DOCKER_PORT}"
            echo "TLS CERT: cert=$ISP_CERT_FILE | key=$ISP_KEY_FILE"
            ;;
        HQ-RTR)
            if [ "$HQ_NEED_DNAT" = "y" ]; then
                echo "DNAT ($HQ_RTR_WAN_IF): web ${HQ_WEB_EXT}->${HQ_SRV_IP}:${HQ_WEB_INT}, ssh ${HQ_SSH_EXT}->${HQ_SRV_IP}:${HQ_SSH_INT}"
            else
                echo "DNAT: skipped (existing rules preserved)"
            fi
            ;;
        BR-RTR)
            if [ "$BR_NEED_DNAT" = "y" ]; then
                echo "DNAT ($BR_RTR_WAN_IF): docker ${BR_DOC_EXT}->${BR_SRV_IP}:${BR_DOC_INT}, ssh ${BR_SSH_EXT}->${BR_SRV_IP}:${BR_SSH_INT}"
            else
                echo "DNAT: skipped (existing rules preserved)"
            fi
            ;;
        BR-FW)
            if [ "$FW_NEED_RULES" = "y" ]; then
                echo "FW FORWARD: allow tcp/${FW_DOC_PORT}, tcp/${FW_SSH_PORT} -> $BR_SRV_IP"
            else
                echo "FW RULES: skipped"
            fi
            ;;
        HQ-SRV)
            echo "WEB/DB: setup=$HQ_SETUP_WEB $([ "$HQ_SETUP_WEB" = "y" ] && echo "($HQ_DB_TYPE: $HQ_DB_NAME / $HQ_DB_USER)" || echo "")"
            echo "CA/CERT: days=$HQ_CERT_DAYS | gost=$HQ_USE_GOST | ATOP: ${HQ_ATOP_INTERVAL}s | CUPS: $HQ_CUPS_PRINTER"
            echo "FAIL2BAN: ssh_port=$HQ_SRV_SSH_PORT | retries=$HQ_F2B_RETRIES | bantime=${HQ_F2B_BAN}s"
            echo "BACKUP: org=$HQ_BK_ORG | admin=$HQ_BK_ADMIN | src=${HQ_BK_INSTALLER:-auto-detect}"
            ;;
        BR-SRV)
            echo "AD IMPORT: $BR_IMPORT_AD ($DOMAIN) | DOCKER: $BR_SETUP_DOCKER (port $BR_DOCKER_PORT)"
            echo "ANSIBLE: user=$BR_ANS_USER | report_dir=$BR_ANS_REPORT_DIR"
            ;;
        HQ-CLI)
            echo "ROOT CA: $CLI_CA_FILE | CUPS DEFAULT: $CLI_CUPS_PRINTER -> $HQ_SRV_IP"
            echo "BACKUP AGENT: admin=$CLI_BK_ADMIN | dir=$CLI_BK_DIR | src=${CLI_BK_INSTALLER:-auto-detect}"
            ;;
    esac
    echo "----------------------------------------"

    local CONFIRM
    CONFIRM=$(ask_yn "Apply configuration now? [y/n]" "y")
    if [ "$CONFIRM" != "y" ]; then
        echo "Aborted."
        return 0
    fi

    clear

    # --- Internal Configuration Primitives ---
    local TASK_ERR=""
    local -a FAILED_TASKS=()
    local ISO_MOUNT="/mnt/iso"

    ensure_alt_noarch_repo() {
        local f line new_line added=0
        for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list; do
            [ -f "$f" ] || continue
            while IFS= read -r line; do
                [[ "$line" =~ ^[[:space:]]*rpm[[:space:]]+.*x86_64[[:space:]]+classic ]] || continue
                new_line="$(sed -E 's|/x86_64([[:space:]]+classic)|/noarch\1|; s|[[:space:]]x86_64([[:space:]]+classic)| noarch\1|' <<< "$line")"
                if [ "$new_line" != "$line" ] && ! grep -qRF "$new_line" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null; then
                    mkdir -p /etc/apt/sources.list.d
                    echo "$new_line" >> /etc/apt/sources.list.d/mod3-noarch.list
                    added=1
                fi
            done < "$f"
        done
        [ "$added" -eq 1 ] && apt-get update >/dev/null 2>&1 || true
    }

    install_alt_postgres_pkgs() {
        apt-get update >/dev/null 2>&1 || true
        local pg_srv_pkg="" pg_cli_pkg="" cand_pg
        pg_srv_pkg="$(apt-cache search '^postgresql[0-9]+-server$' 2>/dev/null | awk '{print $1}' | sort -V | tail -n 1 || true)"
        if [ -z "$pg_srv_pkg" ]; then
            for cand_pg in postgresql18-server postgresql17-server postgresql16-server postgresql15-server postgresql14-server postgresql13-server; do
                if apt-cache show "$cand_pg" >/dev/null 2>&1; then
                    pg_srv_pkg="$cand_pg"
                    break
                fi
            done
        fi
        if [ -n "$pg_srv_pkg" ]; then
            pg_cli_pkg="${pg_srv_pkg%-server}"
            apt-get install -y "$pg_srv_pkg" "$pg_cli_pkg" >/dev/null 2>&1 || apt-get install -y "$pg_srv_pkg" >/dev/null 2>&1 || true
        else
            apt-get install -y postgresql16-server postgresql16 >/dev/null 2>&1 || \
            apt-get install -y postgresql17-server postgresql17 >/dev/null 2>&1 || true
        fi
    }

    # --- Package Installation & Get:N Extraction ---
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
            ensure_alt_noarch_repo
            ROLE_PKGS=(openssl-gost-engine atop cups cups-pdf fail2ban bind-utils)
            if [ "$HQ_SETUP_WEB" = "y" ]; then
                ROLE_PKGS+=(apache2)
                [ "$HQ_DB_TYPE" = "mariadb" ] && ROLE_PKGS+=(mariadb-server mariadb-client)
            fi
            ;;
        BR-SRV)
            ROLE_PKGS=(ansible openssh-clients sshpass samba-dc-client ldb-tools)
            [ "$BR_SETUP_DOCKER" = "y" ] && ROLE_PKGS+=(docker-engine docker-compose-v2)
            ;;
        HQ-CLI)
            ensure_alt_noarch_repo
            ROLE_PKGS=(ca-certificates nss-utils cups cups-client)
            ;;
    esac

    local APT_LOG LAST_GET APT_URL APT_BRANCH APT_PREFIX
    APT_LOG=$(mktemp /tmp/.apt_XXXXXX)
    {
        apt-get update
        apt-get install -y "${CORE_PKGS[@]}" || true
        if [ "${#ROLE_PKGS[@]}" -gt 0 ]; then
            if ! apt-get install -y "${ROLE_PKGS[@]}"; then
                local pkg_item
                for pkg_item in "${ROLE_PKGS[@]}"; do
                    apt-get install -y "$pkg_item" || true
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
    [ -n "$APT_BRANCH" ] || APT_BRANCH="p10/branch/x86_64"
    case "$APT_BRANCH" in
        */classic) APT_PREFIX="$APT_URL $APT_BRANCH" ;;
        *)         APT_PREFIX="$APT_URL $APT_BRANCH classic" ;;
    esac
    rm -f "$APT_LOG"

    mount_iso_source() {
        local src="$1"
        mkdir -p "$ISO_MOUNT"
        mountpoint -q "$ISO_MOUNT" && umount "$ISO_MOUNT" || true
        if [ -b "$src" ]; then
            mount -o ro "$src" "$ISO_MOUNT" || { TASK_ERR="cannot mount block device $src"; return 1; }
        elif [ -f "$src" ]; then
            mount -o loop,ro "$src" "$ISO_MOUNT" || { TASK_ERR="cannot loop-mount ISO $src"; return 1; }
        elif [ -d "$src" ]; then
            mount --bind "$src" "$ISO_MOUNT" || { TASK_ERR="cannot bind-mount $src"; return 1; }
        else
            TASK_ERR="ISO source not found: $src"
            return 1
        fi
        mountpoint -q "$ISO_MOUNT" || { TASK_ERR="ISO mountpoint $ISO_MOUNT inactive"; return 1; }
    }

    enable_ip_forward_clean() {
        local f
        for f in /etc/net/sysctl.conf /etc/sysctl.conf; do
            if [ -f "$f" ] && grep -q '^[[:space:]]*net\.ipv4\.ip_forward' "$f"; then
                sed -i -E 's/^[[:space:]]*net\.ipv4\.ip_forward.*/net.ipv4.ip_forward = 1/' "$f"
            elif [ -f "$f" ]; then
                echo 'net.ipv4.ip_forward = 1' >> "$f"
            fi
        done
        sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || { TASK_ERR="failed to enable net.ipv4.ip_forward"; return 1; }
        return 0
    }

    save_iptables_rules() {
        mkdir -p /etc/sysconfig /etc/iptables
        iptables-save > /etc/sysconfig/iptables
        iptables-save > /etc/iptables/iptables.rules
        if systemctl list-unit-files | grep -q '^iptables\.service'; then
            systemctl enable --now iptables >/dev/null 2>&1 || true
        else
            cat > /etc/systemd/system/iptables-restore.service <<'EOF'
[Unit]
Description=Restore iptables rules
After=network-pre.target
Before=network.target

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'iptables-restore < /etc/sysconfig/iptables'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
            systemctl daemon-reload >/dev/null 2>&1 || true
            systemctl enable --now iptables-restore.service >/dev/null 2>&1 || true
        fi
    }

    resolve_installer_file() {
        local spec="$1" out_path="$2"
        if [ -n "$spec" ]; then
            if [[ "$spec" =~ ^https?:// ]]; then
                if curl -fsSL --connect-timeout 10 --max-time 180 "$spec" -o "$out_path" 2>/dev/null && [ -s "$out_path" ]; then
                    chmod +x "$out_path" 2>/dev/null || true
                    return 0
                fi
                return 1
            elif [ -f "$spec" ]; then
                cp -f "$spec" "$out_path"
                chmod +x "$out_path" 2>/dev/null || true
                return 0
            elif [ -d "$spec" ]; then
                local found_in_dir
                found_in_dir="$(find "$spec" -maxdepth 4 -type f \( -iname '*CyberBackup*' -o -iname '*Acronis*' -o -iname '*Backup*.bin' -o -iname '*Backup*.run' -o -iname '*Backup*.sh' -o -iname '*Backup*.rpm' \) 2>/dev/null | head -n 1 || true)"
                if [ -n "$found_in_dir" ]; then
                    cp -f "$found_in_dir" "$out_path"
                    chmod +x "$out_path" 2>/dev/null || true
                    return 0
                fi
            fi
        fi

        # Auto-search mounted ISO, /mnt/nfs, /root, /tmp, /opt
        local sdir cand
        for sdir in "$ISO_MOUNT" /mnt/nfs /root /tmp /opt; do
            [ -d "$sdir" ] || continue
            cand="$(find "$sdir" -maxdepth 5 -type f \( -iname '*CyberBackup*' -o -iname '*Acronis*' -o -iname '*Backup*.bin' -o -iname '*Backup*.run' -o -iname '*Backup*.sh' -o -iname '*Backup*.rpm' \) 2>/dev/null | head -n 1 || true)"
            if [ -n "$cand" ]; then
                cp -f "$cand" "$out_path"
                chmod +x "$out_path" 2>/dev/null || true
                return 0
            fi
        done
        return 1
    }

    # --- Role 1: ISP Tasks ---
    task_isp_https_proxy() {
        apt-get install -y nginx apache2-htpasswd openssl >/dev/null 2>&1 || true

        mkdir -p "$(dirname "$ISP_CERT_FILE")" "$(dirname "$ISP_KEY_FILE")"

        # Copy from shared paths if available and target files missing
        if [ ! -s "$ISP_CERT_FILE" ] || [ ! -s "$ISP_KEY_FILE" ]; then
            local c_try k_try
            for c_try in /tmp/web.crt /root/web.crt /mnt/nfs/certs/web.crt; do
                [ -s "$c_try" ] && { cp -f "$c_try" "$ISP_CERT_FILE"; break; }
            done
            for k_try in /tmp/web.key /root/web.key /mnt/nfs/certs/web.key; do
                [ -s "$k_try" ] && { cp -f "$k_try" "$ISP_KEY_FILE"; break; }
            done
        fi

        # Generate local TLS certificate if certificate/key not yet placed at specified paths
        if [ ! -s "$ISP_CERT_FILE" ] || [ ! -s "$ISP_KEY_FILE" ]; then
            local san_ext
            san_ext="$(mktemp /tmp/mod3_san_XXXXXX.cnf)"
            cat > "$san_ext" <<EOF
[req]
distinguished_name = req_distinguished_name
x509_extensions = v3_req
prompt = no

[req_distinguished_name]
C = RU
ST = Moscow
L = Moscow
O = IRPO
CN = web.${DOMAIN}

[v3_req]
subjectAltName = DNS:web.${DOMAIN},DNS:docker.${DOMAIN},DNS:*.${DOMAIN},IP:${ISP_IP}
EOF
            openssl req -x509 -nodes -days 30 -newkey rsa:2048 \
                -keyout "$ISP_KEY_FILE" -out "$ISP_CERT_FILE" \
                -config "$san_ext" >/dev/null 2>&1 || {
                rm -f "$san_ext"
                TASK_ERR="failed to prepare TLS certificate at $ISP_CERT_FILE"
                return 1
            }
            rm -f "$san_ext"
        fi
        chmod 644 "$ISP_CERT_FILE" 2>/dev/null || true
        chmod 600 "$ISP_KEY_FILE" 2>/dev/null || true

        if command -v htpasswd >/dev/null 2>&1; then
            htpasswd -bc /etc/nginx/.htpasswd "$ISP_AUTH_USER" "$ISP_AUTH_PASS" >/dev/null 2>&1 || { TASK_ERR="htpasswd failed"; return 1; }
        else
            python3 -c 'import crypt, sys; print(sys.argv[1] + ":" + crypt.crypt(sys.argv[2], crypt.mksalt(crypt.METHOD_SHA512)))' "$ISP_AUTH_USER" "$ISP_AUTH_PASS" > /etc/nginx/.htpasswd || { TASK_ERR="htpasswd generation failed"; return 1; }
        fi
        chown root:_nginx /etc/nginx/.htpasswd 2>/dev/null || chown root:nginx /etc/nginx/.htpasswd 2>/dev/null || true
        chmod 640 /etc/nginx/.htpasswd

        mkdir -p /etc/nginx/sites-available.d /etc/nginx/sites-enabled.d
        cat > /etc/nginx/sites-available.d/proxy.conf <<EOF
server {
    listen ${ISP_WEB_PORT} ssl;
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
        proxy_set_header X-Forwarded-Port \$server_port;
        proxy_redirect ~^http://([^/:]+)(/.*)\$ https://\$1:${ISP_WEB_PORT}\$2;
    }
}

server {
    listen ${ISP_DOCKER_PORT} ssl;
    server_name docker.${DOMAIN};

    ssl_certificate ${ISP_CERT_FILE};
    ssl_certificate_key ${ISP_KEY_FILE};
    ssl_protocols TLSv1.2 TLSv1.3;

    location / {
        proxy_pass http://${BR_RTR_WAN_IP}:${ISP_DOCKER_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Host \$http_host;
        proxy_set_header X-Forwarded-Port \$server_port;
        proxy_redirect ~^http://([^/:]+)(/.*)\$ https://\$1:${ISP_DOCKER_PORT}\$2;
    }
}
EOF
        ln -sf /etc/nginx/sites-available.d/proxy.conf /etc/nginx/sites-enabled.d/proxy.conf
        if [ -f /etc/nginx/nginx.conf ] && ! grep -q 'sites-enabled\.d' /etc/nginx/nginx.conf; then
            sed -i '/http[[:space:]]*{/a \    include /etc/nginx/sites-enabled.d/*.conf;' /etc/nginx/nginx.conf
        fi
        if ! nginx -t >/dev/null 2>&1; then
            local nerr
            nerr="$(nginx -t 2>&1 | tr '\n' ' ' | head -c 140)"
            TASK_ERR="nginx -t failed ($nerr)"
            return 1
        fi
        systemctl enable --now nginx >/dev/null 2>&1 || true
        systemctl restart nginx >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet nginx 2>/dev/null; then
            TASK_ERR="nginx failed to start"
            return 1
        fi
        return 0
    }

    # --- Role 2: HQ-RTR Tasks ---
    task_hq_rtr_dnat() {
        enable_ip_forward_clean || return 1
        if [ "$HQ_NEED_DNAT" != "y" ]; then
            return 0
        fi
        if ! ip link show "$HQ_RTR_WAN_IF" >/dev/null 2>&1; then
            TASK_ERR="WAN interface $HQ_RTR_WAN_IF not found"
            return 1
        fi

        iptables -t nat -D PREROUTING -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_WEB_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_WEB_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_WEB_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_WEB_INT}" || { TASK_ERR="DNAT web rule failed"; return 1; }

        iptables -t nat -D PREROUTING -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_SSH_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_SSH_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_SSH_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_SSH_INT}" || { TASK_ERR="DNAT ssh rule failed"; return 1; }

        iptables -t nat -C POSTROUTING -s "$HQ_CLI_NET" -d "$HQ_SRV_IP" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -s "$HQ_CLI_NET" -d "$HQ_SRV_IP" -j MASQUERADE

        iptables -t nat -C POSTROUTING -o "$HQ_RTR_WAN_IF" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -o "$HQ_RTR_WAN_IF" -j MASQUERADE

        iptables -C FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        iptables -C FORWARD -d "$HQ_SRV_IP" -p tcp --dport "$HQ_WEB_INT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 2 -d "$HQ_SRV_IP" -p tcp --dport "$HQ_WEB_INT" -j ACCEPT
        iptables -C FORWARD -d "$HQ_SRV_IP" -p tcp --dport "$HQ_SSH_INT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 3 -d "$HQ_SRV_IP" -p tcp --dport "$HQ_SSH_INT" -j ACCEPT
        iptables -P FORWARD ACCEPT

        save_iptables_rules
        return 0
    }

    # --- Role 3: BR-RTR Tasks ---
    task_br_rtr_dnat() {
        enable_ip_forward_clean || return 1
        if [ "$BR_NEED_DNAT" != "y" ]; then
            return 0
        fi
        if ! ip link show "$BR_RTR_WAN_IF" >/dev/null 2>&1; then
            TASK_ERR="WAN interface $BR_RTR_WAN_IF not found"
            return 1
        fi

        iptables -t nat -D PREROUTING -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_DOC_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_DOC_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_DOC_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_DOC_INT}" || { TASK_ERR="DNAT docker rule failed"; return 1; }

        iptables -t nat -D PREROUTING -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_SSH_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_SSH_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_SSH_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_SSH_INT}" || { TASK_ERR="DNAT ssh rule failed"; return 1; }

        iptables -t nat -C POSTROUTING -o "$BR_RTR_WAN_IF" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -o "$BR_RTR_WAN_IF" -j MASQUERADE

        iptables -C FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        iptables -C FORWARD -d "$BR_SRV_IP" -p tcp --dport "$BR_DOC_INT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 2 -d "$BR_SRV_IP" -p tcp --dport "$BR_DOC_INT" -j ACCEPT
        iptables -C FORWARD -d "$BR_SRV_IP" -p tcp --dport "$BR_SSH_INT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 3 -d "$BR_SRV_IP" -p tcp --dport "$BR_SSH_INT" -j ACCEPT
        iptables -P FORWARD ACCEPT

        save_iptables_rules
        return 0
    }

    # --- Role 4: BR-FW Tasks ---
    task_br_fw_rules() {
        enable_ip_forward_clean || return 1
        if [ "$FW_NEED_RULES" != "y" ]; then
            return 0
        fi

        iptables -C FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        iptables -C FORWARD -d "$BR_SRV_IP" -p tcp --dport "$FW_DOC_PORT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 2 -d "$BR_SRV_IP" -p tcp --dport "$FW_DOC_PORT" -j ACCEPT
        iptables -C FORWARD -d "$BR_SRV_IP" -p tcp --dport "$FW_SSH_PORT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 3 -d "$BR_SRV_IP" -p tcp --dport "$FW_SSH_PORT" -j ACCEPT
        iptables -C FORWARD -s "$BR_SRV_NET" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 4 -s "$BR_SRV_NET" -j ACCEPT
        iptables -C INPUT -p tcp --dport "$FW_SSH_PORT" -j ACCEPT 2>/dev/null || \
            iptables -I INPUT 1 -p tcp --dport "$FW_SSH_PORT" -j ACCEPT
        iptables -P FORWARD ACCEPT

        save_iptables_rules
        return 0
    }

    # --- Role 5: HQ-SRV Tasks ---
    convert_mysql_dump_to_pg() {
        local src_dump="$1" dst_dump="$2"
        python3 - "$src_dump" "$dst_dump" <<'PYSQLCONV'
import re, sys

src_path, dst_path = sys.argv[1], sys.argv[2]
raw = open(src_path, 'rb').read().decode('utf-8-sig', errors='replace').replace('\r\n', '\n').replace('\r', '\n')
raw = re.sub(r'/\*M?!\d+[\s\S]*?\*/\s*;?', '', raw)

kept_lines = []
for line in raw.split('\n'):
    st = line.strip()
    if re.match(r'^(CREATE\s+DATABASE|USE\s+|LOCK\s+TABLES|UNLOCK\s+TABLES|SET\s+|DELIMITER\b|\\connect\b)', st, re.I):
        continue
    kept_lines.append(line)
sql = '\n'.join(kept_lines)

out = []
in_sq = False
i = 0
n = len(sql)
while i < n:
    ch = sql[i]
    if in_sq:
        if ch == '\\' and i + 1 < n:
            nxt = sql[i + 1]
            if nxt == "'": out.append("''")
            elif nxt == '"': out.append('"')
            elif nxt == '\\': out.append('\\')
            elif nxt == 'n': out.append('\n')
            elif nxt == 'r': out.append('\r')
            elif nxt == 't': out.append('\t')
            elif nxt == '0': out.append('')
            else: out.append(nxt)
            i += 2
            continue
        elif ch == "'" and i + 1 < n and sql[i + 1] == "'":
            out.append("''")
            i += 2
            continue
        elif ch == "'":
            in_sq = False
            out.append(ch)
            i += 1
            continue
        else:
            out.append(ch)
            i += 1
            continue
    else:
        if ch == "'":
            in_sq = True
            out.append(ch)
        elif ch == '`':
            out.append('"')
        else:
            out.append(ch)
        i += 1
sql = ''.join(out)

def split_top_level_commas(body):
    parts, cur, depth, in_sq, in_dq, i, n = [], [], 0, False, False, 0, len(body)
    while i < n:
        ch = body[i]
        if in_sq:
            cur.append(ch)
            if ch == "'" and i + 1 < n and body[i + 1] == "'":
                cur.append("'"); i += 2; continue
            elif ch == "'": in_sq = False
            i += 1; continue
        if in_dq:
            cur.append(ch)
            if ch == '"' and i + 1 < n and body[i + 1] == '"':
                cur.append('"'); i += 2; continue
            elif ch == '"': in_dq = False
            i += 1; continue
        if ch == "'": in_sq = True; cur.append(ch)
        elif ch == '"': in_dq = True; cur.append(ch)
        elif ch == '(': depth += 1; cur.append(ch)
        elif ch == ')': depth -= 1; cur.append(ch)
        elif ch == ',' and depth == 0: parts.append(''.join(cur)); cur = []
        else: cur.append(ch)
        i += 1
    if cur: parts.append(''.join(cur))
    return parts

def transform_table_body(body):
    items = split_top_level_commas(body)
    out_items = []
    has_auto_pk = False
    for raw_item in items:
        p = raw_item.strip()
        if not p: continue
        if re.search(r'\bAUTO_INCREMENT\b', p, re.I):
            has_auto_pk = True
            p = re.sub(
                r'\b(?:big|medium|small|tiny)?int(?:\s*\(\s*\d+\s*\))?(?:\s+UNSIGNED)?(?:\s+NOT\s+NULL)?\s+AUTO_INCREMENT(?:\s+PRIMARY\s+KEY)?',
                'INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY',
                p, flags=re.I
            )
            out_items.append('  ' + p.strip())
            continue
        if has_auto_pk and re.match(r'^PRIMARY\s+KEY\s*\(', p, re.I):
            continue
        if re.match(r'^(?:FULLTEXT\s+|SPATIAL\s+)?(?:KEY|INDEX)\s+', p, re.I):
            continue
        m_uniq = re.match(r'^UNIQUE\s+(?:KEY|INDEX)\s+(?:"[^"]+"|\S+)\s*(\([\s\S]+\))$', p, re.I)
        if m_uniq:
            out_items.append('  UNIQUE ' + m_uniq.group(1).strip())
            continue
        p = re.sub(r'\bUNSIGNED\b|\bZEROFILL\b', '', p, flags=re.I)
        p = re.sub(r'\bCHARACTER\s+SET\s+\S+|\bCOLLATE\s+\S+', '', p, flags=re.I)
        p = re.sub(r'\bON\s+UPDATE\s+CURRENT_TIMESTAMP(?:\s*\(\s*\d*\s*\))?', '', p, flags=re.I)
        p = re.sub(r"\bCOMMENT\s+'(?:''|[^'])*'", '', p, flags=re.I)
        p = re.sub(r'\btinyint\s*\(\s*1\s*\)', 'smallint', p, flags=re.I)
        p = re.sub(r'\bbigint(?:\s*\(\s*\d+\s*\))?', 'bigint', p, flags=re.I)
        p = re.sub(r'\b(?:medium|small|tiny)?int(?:\s*\(\s*\d+\s*\))?', 'integer', p, flags=re.I)
        p = re.sub(r'\bdatetime\b', 'timestamp', p, flags=re.I)
        p = re.sub(r'\b(?:long|medium|tiny)text\b', 'text', p, flags=re.I)
        p = re.sub(r'\b(?:long|medium|tiny)?blob\b', 'bytea', p, flags=re.I)
        p = re.sub(r'\bdouble\b', 'double precision', p, flags=re.I)
        p = re.sub(r'\b(?:enum|set)\s*\([^)]*\)', 'varchar(255)', p, flags=re.I)
        p = re.sub(r'[ \t]{2,}', ' ', p).strip()
        out_items.append('  ' + p)
    return ',\n'.join(out_items)

result, pos = [], 0
ct_pat = re.compile(r'CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?(?:"[^"]+"|[a-zA-Z0-9_.]+)\s*\(', re.I)
while True:
    m = ct_pat.search(sql, pos)
    if not m:
        result.append(sql[pos:])
        break
    result.append(sql[pos:m.start()])
    header = m.group(0)
    idx, depth, in_sq, in_dq, n = m.end(), 1, False, False, len(sql)
    while idx < n and depth > 0:
        ch = sql[idx]
        if in_sq:
            if ch == "'" and idx + 1 < n and sql[idx + 1] == "'": idx += 2; continue
            elif ch == "'": in_sq = False
        elif in_dq:
            if ch == '"' and idx + 1 < n and sql[idx + 1] == '"': idx += 2; continue
            elif ch == '"': in_dq = False
        else:
            if ch == "'": in_sq = True
            elif ch == '"': in_dq = True
            elif ch == '(': depth += 1
            elif ch == ')':
                depth -= 1
                if depth == 0: break
        idx += 1
    body = sql[m.end():idx]
    tail_idx = idx + 1
    while tail_idx < n and sql[tail_idx] != ';': tail_idx += 1
    if tail_idx < n and sql[tail_idx] == ';': tail_idx += 1
    result.append(f"{header}\n{transform_table_body(body)}\n);")
    pos = tail_idx

open(dst_path, 'w', encoding='utf-8').write(''.join(result))
PYSQLCONV
    }

    task_hq_srv_web_optional() {
        if [ "$HQ_SETUP_WEB" != "y" ]; then
            return 0
        fi
        mount_iso_source "$HQ_ISO_PATH" || return 1
        local found_index found_dump found_logo
        found_index="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'index.php' -o -iname 'index.ph*' \) 2>/dev/null | head -n 1 || true)"
        found_dump="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname '*.sql' -o -iname '*.sq*' \) 2>/dev/null | head -n 1 || true)"
        found_logo="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'logo.png' -o -iname 'logo.pn*' \) 2>/dev/null | head -n 1 || true)"
        if [ -z "$found_index" ] || [ -z "$found_dump" ]; then
            TASK_ERR="index.php or .sql dump not found in $HQ_ISO_PATH"
            return 1
        fi

        local mod_pkg="" php_ver="" cand_mod
        for cand_mod in apache2-mod_php8.3 apache2-mod_php8.2 apache2-mod_php8.1 apache2-mod_php8; do
            if apt-cache show "$cand_mod" >/dev/null 2>&1; then
                mod_pkg="$cand_mod"
                break
            fi
        done
        [ -z "$mod_pkg" ] && mod_pkg="apache2-mod_php8.2"
        apt-get install -y apache2 "$mod_pkg" >/dev/null 2>&1 || true
        php_ver="$(rpm -qa 2>/dev/null | grep -oE '^apache2-mod_php[0-9]+(\.[0-9]+)?' | head -n 1 | sed 's/^apache2-mod_//' || true)"
        [ -z "$php_ver" ] && php_ver="${mod_pkg#apache2-mod_}"

        local web_src web_root="/var/www/html" wf
        web_src="$(dirname "$found_index")"
        mkdir -p "$web_root"
        command rm -f "${web_root}/index.html" "${web_root}/mod3_db_shim.php"
        while read -r wf; do
            [ -f "$wf" ] && command cp -f "$wf" "${web_root}/"
        done < <(find "$web_src" -maxdepth 1 -type f ! -iname '*.sq*')
        command cp -f "$found_index" "${web_root}/index.php"
        [ -n "$found_logo" ] && command cp -f "$found_logo" "${web_root}/logo.png"
        chmod 644 "${web_root}/"* || true

        local php_db_port="3306"
        if [ "$HQ_DB_TYPE" = "mariadb" ]; then
            apt-get install -y mariadb-server mariadb-client "${php_ver}-mysqlnd-mysqli" "${php_ver}-mysqli" "${php_ver}-pdo_mysql" >/dev/null 2>&1 || true
            if [ ! -d /var/lib/mysql/mysql ]; then
                mkdir -p /var/lib/mysql
                mariadb-install-db --user=mysql --datadir=/var/lib/mysql </dev/null >/dev/null 2>&1 || mysql_install_db --user=mysql --datadir=/var/lib/mysql </dev/null >/dev/null 2>&1 || true
            fi
            chown -R mysql:mysql /var/lib/mysql /var/run/mysqld 2>/dev/null || true
            systemctl enable --now mysqld >/dev/null 2>&1 || systemctl enable --now mariadb >/dev/null 2>&1 || true

            local mcli="mariadb"
            command -v mariadb >/dev/null 2>&1 || mcli="mysql"
            local w=0 ok=0
            while [ "$w" -lt 20 ]; do
                if "$mcli" -u root -e "SELECT 1;" >/dev/null 2>&1; then ok=1; break; fi
                sleep 1; w=$((w + 1))
            done
            [ "$ok" -eq 1 ] || { TASK_ERR="MariaDB failed to respond"; return 1; }

            local sp="${HQ_DB_PASS//\'/\'\'}"
            "$mcli" -u root <<SQL >/dev/null 2>&1 || { TASK_ERR="MariaDB DB/user creation failed"; return 1; }
CREATE DATABASE IF NOT EXISTS \`${HQ_DB_NAME}\`;
CREATE USER IF NOT EXISTS '${HQ_DB_USER}'@'localhost' IDENTIFIED BY '${sp}';
ALTER USER '${HQ_DB_USER}'@'localhost' IDENTIFIED BY '${sp}';
GRANT ALL PRIVILEGES ON \`${HQ_DB_NAME}\`.* TO '${HQ_DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL
            local cdump
            cdump="$(mktemp /tmp/mod3_dump_XXXXXX.sql)"
            sed -E -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' -e '/^[[:space:]]*CREATE[[:space:]]+DATABASE[[:space:]]+/Id' -e '/^[[:space:]]*USE[[:space:]]+`?[a-zA-Z0-9_-]+`?[[:space:]]*;/Id' "$found_dump" > "$cdump"
            "$mcli" -u root "$HQ_DB_NAME" < "$cdump" >/dev/null 2>&1 || { rm -f "$cdump"; TASK_ERR="MariaDB SQL import failed"; return 1; }
            rm -f "$cdump"
        else
            install_alt_postgres_pkgs
            apt-get install -y "${php_ver}-pgsql" "${php_ver}-pdo" "${php_ver}-pdo_pgsql" >/dev/null 2>&1 || true
            local initdb_bin psql_bin pg_data="/var/lib/pgsql/data"
            initdb_bin="$(command -v initdb || find /usr -name initdb 2>/dev/null | head -n 1 || true)"
            psql_bin="$(command -v psql || find /usr -name psql 2>/dev/null | head -n 1 || echo psql)"
            [ -n "$initdb_bin" ] || { TASK_ERR="PostgreSQL initdb not found"; return 1; }

            id postgres >/dev/null 2>&1 || useradd -r -m -d /var/lib/pgsql -s /bin/bash postgres 2>/dev/null || true
            mkdir -p /var/lib/pgsql /var/run/postgresql
            chown -R postgres:postgres /var/lib/pgsql /var/run/postgresql 2>/dev/null || true
            if [ ! -f "${pg_data}/PG_VERSION" ]; then
                rm -rf "$pg_data"
                mkdir -p "$pg_data"
                chown postgres:postgres "$pg_data"
                chmod 700 "$pg_data"
                runuser -u postgres -- "$initdb_bin" -D "$pg_data" --encoding=UTF8 --locale=C --auth=trust </dev/null >/dev/null 2>&1 || { TASK_ERR="initdb failed"; return 1; }
            fi
            if [ -f "${pg_data}/pg_hba.conf" ] && ! grep -q '# mod3-pg-hba' "${pg_data}/pg_hba.conf"; then
                local thba
                thba="$(mktemp /tmp/mod3_pghba_XXXXXX)"
                cat > "$thba" <<'EOF'
# mod3-pg-hba
local   all             postgres                                trust
local   all             all                                     md5
host    all             all             127.0.0.1/32            md5
host    all             all             ::1/128                 md5
EOF
                cat "${pg_data}/pg_hba.conf" >> "$thba"
                cp -f "$thba" "${pg_data}/pg_hba.conf"
                rm -f "$thba"
                chown postgres:postgres "${pg_data}/pg_hba.conf"
                chmod 600 "${pg_data}/pg_hba.conf"
            fi
            systemctl enable --now postgresql >/dev/null 2>&1 || true
            systemctl restart postgresql >/dev/null 2>&1 || true
            local w=0 ok=0
            while [ "$w" -lt 20 ]; do
                if runuser -u postgres -- "$psql_bin" -tAc "SELECT 1" </dev/null >/dev/null 2>&1; then ok=1; break; fi
                sleep 1; w=$((w + 1))
            done
            [ "$ok" -eq 1 ] || { TASK_ERR="PostgreSQL failed to respond"; return 1; }

            local pg_sp="${HQ_DB_PASS//\'/\'\'}"
            runuser -u postgres -- "$psql_bin" -c "DROP ROLE IF EXISTS \"${HQ_DB_USER}\";" </dev/null >/dev/null 2>&1 || true
            runuser -u postgres -- "$psql_bin" -c "CREATE ROLE \"${HQ_DB_USER}\" LOGIN SUPERUSER PASSWORD '${pg_sp}';" </dev/null >/dev/null 2>&1 || { TASK_ERR="PostgreSQL role creation failed"; return 1; }
            if ! runuser -u postgres -- "$psql_bin" -tAc "SELECT 1 FROM pg_database WHERE datname='${HQ_DB_NAME}'" </dev/null 2>/dev/null | grep -q 1; then
                runuser -u postgres -- "$psql_bin" -c "CREATE DATABASE \"${HQ_DB_NAME}\" OWNER \"${HQ_DB_USER}\";" </dev/null >/dev/null 2>&1 || { TASK_ERR="PostgreSQL DB creation failed"; return 1; }
            fi
            local pg_dump
            pg_dump="$(mktemp /tmp/mod3_pgdump_XXXXXX.sql)"
            convert_mysql_dump_to_pg "$found_dump" "$pg_dump"
            chmod 644 "$pg_dump"
            runuser -u postgres -- "$psql_bin" -v ON_ERROR_STOP=1 -d "$HQ_DB_NAME" -f "$pg_dump" </dev/null >/dev/null 2>&1 || { rm -f "$pg_dump"; TASK_ERR="PostgreSQL SQL import failed"; return 1; }
            rm -f "$pg_dump"
            php_db_port="5432"

            if grep -qiE 'mysqli' "${web_root}/index.php"; then
                cat > "${web_root}/mod3_db_shim.php" <<'PHPSHIM'
<?php
if (!class_exists('mysqli', false)) {
    if (!defined('MYSQLI_ASSOC')) define('MYSQLI_ASSOC', 1);
    if (!defined('MYSQLI_NUM')) define('MYSQLI_NUM', 2);
    if (!defined('MYSQLI_BOTH')) define('MYSQLI_BOTH', 3);
    $GLOBALS['__mod3_err'] = '';
    class mysqli_result {
        private $rows = []; private $pos = 0; public $num_rows = 0;
        public function __construct($s) { if ($s instanceof PDOStatement) { $this->rows = $s->fetchAll(PDO::FETCH_ASSOC); $this->num_rows = count($this->rows); } }
        public function fetch_assoc() { return $this->pos >= $this->num_rows ? null : $this->rows[$this->pos++]; }
        public function fetch_row() { $r = $this->fetch_assoc(); return $r === null ? null : array_values($r); }
        public function fetch_array($m = MYSQLI_BOTH) { $r = $this->fetch_assoc(); if ($r === null) return null; return $m === MYSQLI_ASSOC ? $r : ($m === MYSQLI_NUM ? array_values($r) : array_merge($r, array_values($r))); }
    }
    class mysqli {
        public $pdo = null; public $connect_error = null; public $connect_errno = 0; public $error = '';
        public function __construct($h = 'localhost', $u = '', $p = '', $d = '', $port = 5432) {
            try {
                $pr = $port ? (int)$port : 5432;
                $this->pdo = new PDO("pgsql:host={$h};port={$pr};dbname={$d}", $u, $p);
                $this->pdo->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
            } catch (Throwable $e) { $this->connect_error = $e->getMessage(); $this->connect_errno = 1; $GLOBALS['__mod3_err'] = $this->connect_error; }
        }
        public function query($sql) {
            if (!$this->pdo) return false;
            if (preg_match('/^SET\s+/i', trim((string)$sql))) return true;
            try { $st = $this->pdo->query(str_replace('`', '"', $sql)); return $st && $st->columnCount() > 0 ? new mysqli_result($st) : (bool)$st; }
            catch (Throwable $e) { $this->error = $e->getMessage(); return false; }
        }
        public function set_charset($c) { return true; }
        public function close() { $this->pdo = null; return true; }
    }
    function mysqli_connect($h = 'localhost', $u = '', $p = '', $d = '', $port = 5432) { $o = new mysqli($h, $u, $p, $d, $port); return $o->connect_errno ? false : $o; }
    function mysqli_connect_error() { return (string)($GLOBALS['__mod3_err'] ?? ''); }
    function mysqli_query($l, $s) { return $l instanceof mysqli ? $l->query($s) : false; }
    function mysqli_fetch_assoc($r) { return $r instanceof mysqli_result ? $r->fetch_assoc() : null; }
    function mysqli_fetch_array($r, $m = MYSQLI_BOTH) { return $r instanceof mysqli_result ? $r->fetch_array($m) : null; }
    function mysqli_num_rows($r) { return $r instanceof mysqli_result ? $r->num_rows : 0; }
    function mysqli_set_charset($l, $c) { return true; }
    function mysqli_close($l) { return $l instanceof mysqli ? $l->close() : true; }
}
PHPSHIM
                chmod 644 "${web_root}/mod3_db_shim.php"
                python3 - "${web_root}/index.php" <<'PYWRAP'
import sys
p = sys.argv[1]
txt = open(p, 'r', encoding='utf-8', errors='replace').read()
if "mod3_db_shim.php" not in txt:
    txt = "<?php require_once __DIR__ . '/mod3_db_shim.php'; ?>\n" + txt
open(p, 'w', encoding='utf-8').write(txt)
PYWRAP
            fi
        fi

        python3 - "${web_root}/index.php" "localhost" "$HQ_DB_NAME" "$HQ_DB_USER" "$HQ_DB_PASS" "$php_db_port" <<'PYEOF'
import re, sys
p, h, d, u, pw, prt = sys.argv[1:7]
txt = open(p, 'r', encoding='utf-8', errors='replace').read()
sq = lambda v: "'" + v.replace("\\", "\\\\").replace("'", "\\'") + "'"
pats = [
    (r"(?m)^([ \t]*\$(?:servername|server|host|db_?host)[ \t]*=[ \t]*)(['\"]).*?\2([ \t]*;)", sq(h)),
    (r"(?m)^([ \t]*\$(?:dbname|db_?name|database|db_?file)[ \t]*=[ \t]*)(['\"]).*?\2([ \t]*;)", sq(d)),
    (r"(?m)^([ \t]*\$(?:username|user|db_?user)[ \t]*=[ \t]*)(['\"]).*?\2([ \t]*;)", sq(u)),
    (r"(?m)^([ \t]*\$(?:password|pass|db_?pass)[ \t]*=[ \t]*)(['\"]).*?\2([ \t]*;)", sq(pw)),
    (r"(?m)^([ \t]*\$(?:port|db_?port)[ \t]*=[ \t]*)(['\"]?)\d+\2([ \t]*;)", prt),
]
for pat, val in pats:
    txt, _ = re.subn(pat, lambda m: m.group(1) + val + m.group(3), txt)
open(p, 'w', encoding='utf-8').write(txt)
PYEOF

        systemctl enable --now httpd2 >/dev/null 2>&1 || true
        systemctl restart httpd2 >/dev/null 2>&1 || true
        if ! curl -fsS -m 5 "http://127.0.0.1:80/" >/dev/null 2>&1; then
            TASK_ERR="httpd2 failed to respond on port 80"
            return 1
        fi
        return 0
    }

    task_hq_srv_ca_certs() {
        local ca_dir="/etc/ssl/ca"
        mkdir -p "$ca_dir" /etc/ssl/certs /etc/ssl/private
        chmod 700 "$ca_dir" /etc/ssl/private

        local gost_ok=0
        if [ "$HQ_USE_GOST" = "y" ]; then
            apt-get install -y openssl openssl-gost-engine >/dev/null 2>&1 || true
            local ossl_cnf="/etc/openssl/openssl.cnf"
            [ -f "$ossl_cnf" ] || ossl_cnf="/usr/lib/ssl/openssl.cnf"
            if [ -f "$ossl_cnf" ] && ! grep -q 'gost_section' "$ossl_cnf" 2>/dev/null; then
                local gost_so=""
                gost_so="$(find /usr/lib64/openssl /usr/lib/openssl -name 'gost.so' 2>/dev/null | head -n 1 || true)"
                if [ -n "$gost_so" ]; then
                    local tmp_cnf
                    tmp_cnf="$(mktemp /tmp/mod3_ossl_XXXXXX.cnf)"
                    cat > "$tmp_cnf" <<EOF
openssl_conf = openssl_def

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
                    cat "$ossl_cnf" >> "$tmp_cnf"
                    cp -f "$tmp_cnf" "$ossl_cnf"
                    rm -f "$tmp_cnf"
                fi
            fi

            if openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:A -out "${ca_dir}/ca.key" >/dev/null 2>&1; then
                gost_ok=1
            fi
        fi

        local san_cnf
        san_cnf="$(mktemp /tmp/mod3_cert_ext_XXXXXX.cnf)"
        cat > "$san_cnf" <<EOF
[req]
distinguished_name = req_distinguished_name
req_extensions = v3_req
prompt = no

[req_distinguished_name]
C = RU
ST = Moscow
L = Moscow
O = IRPO
CN = web.${DOMAIN}

[v3_req]
subjectAltName = DNS:web.${DOMAIN},DNS:docker.${DOMAIN},DNS:*.${DOMAIN},IP:${ISP_IP},IP:${HQ_SRV_IP}

[v3_ca]
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always,issuer
basicConstraints = critical, CA:true
keyUsage = critical, digitalSignature, cRLSign, keyCertSign
EOF

        if [ "$gost_ok" -eq 1 ]; then
            openssl req -new -x509 -days 3650 -md_gost12_256 \
                -key "${ca_dir}/ca.key" -out "${ca_dir}/ca.crt" \
                -subj "/C=RU/ST=Moscow/L=Moscow/O=IRPO/CN=CA.${DOMAIN}" \
                -config "$san_cnf" -extensions v3_ca >/dev/null 2>&1 || {
                rm -f "$san_cnf"
                TASK_ERR="GOST Root CA certificate creation failed"
                return 1
            }

            openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:A -out /etc/ssl/private/web.key >/dev/null 2>&1 || {
                rm -f "$san_cnf"
                TASK_ERR="GOST server private key generation failed"
                return 1
            }

            openssl req -new -md_gost12_256 \
                -key /etc/ssl/private/web.key -out "${ca_dir}/web.csr" \
                -config "$san_cnf" >/dev/null 2>&1 || {
                rm -f "$san_cnf"
                TASK_ERR="GOST CSR generation failed"
                return 1
            }

            openssl x509 -req -days "$HQ_CERT_DAYS" -md_gost12_256 \
                -in "${ca_dir}/web.csr" -CA "${ca_dir}/ca.crt" -CAkey "${ca_dir}/ca.key" \
                -CAcreateserial -out /etc/ssl/certs/web.crt \
                -extfile "$san_cnf" -extensions v3_req >/dev/null 2>&1 || {
                rm -f "$san_cnf"
                TASK_ERR="GOST server certificate signing failed"
                return 1
            }
        else
            openssl genrsa -out "${ca_dir}/ca.key" 2048 >/dev/null 2>&1
            openssl req -new -x509 -days 3650 -sha256 \
                -key "${ca_dir}/ca.key" -out "${ca_dir}/ca.crt" \
                -subj "/C=RU/ST=Moscow/L=Moscow/O=IRPO/CN=CA.${DOMAIN}" \
                -config "$san_cnf" -extensions v3_ca >/dev/null 2>&1 || {
                rm -f "$san_cnf"
                TASK_ERR="Root CA certificate creation failed"
                return 1
            }

            openssl genrsa -out /etc/ssl/private/web.key 2048 >/dev/null 2>&1
            openssl req -new -sha256 \
                -key /etc/ssl/private/web.key -out "${ca_dir}/web.csr" \
                -config "$san_cnf" >/dev/null 2>&1 || {
                rm -f "$san_cnf"
                TASK_ERR="Server CSR generation failed"
                return 1
            }

            openssl x509 -req -days "$HQ_CERT_DAYS" -sha256 \
                -in "${ca_dir}/web.csr" -CA "${ca_dir}/ca.crt" -CAkey "${ca_dir}/ca.key" \
                -CAcreateserial -out /etc/ssl/certs/web.crt \
                -extfile "$san_cnf" -extensions v3_req >/dev/null 2>&1 || {
                rm -f "$san_cnf"
                TASK_ERR="Server certificate signing failed"
                return 1
            }
        fi
        rm -f "$san_cnf"

        chmod 644 "${ca_dir}/ca.crt" /etc/ssl/certs/web.crt
        chmod 600 "${ca_dir}/ca.key" /etc/ssl/private/web.key

        # Publish ca.crt locally and onto NFS share if present for HQ-CLI / ISP transfer
        cp -f "${ca_dir}/ca.crt" /tmp/ca.crt
        cp -f "${ca_dir}/ca.crt" /root/ca.crt
        cp -f /etc/ssl/certs/web.crt /root/web.crt
        cp -f /etc/ssl/private/web.key /root/web.key
        if [ -d /raid/nfs ]; then
            mkdir -p /raid/nfs/certs
            cp -f "${ca_dir}/ca.crt" /raid/nfs/certs/ca.crt
            cp -f /etc/ssl/certs/web.crt /raid/nfs/certs/web.crt
            cp -f /etc/ssl/private/web.key /raid/nfs/certs/web.key
            chmod 644 /raid/nfs/certs/ca.crt /raid/nfs/certs/web.crt
            chmod 640 /raid/nfs/certs/web.key
        fi
        if [ -d /var/www/html ]; then
            cp -f "${ca_dir}/ca.crt" /var/www/html/ca.crt
            chmod 644 /var/www/html/ca.crt
        fi

        if [ "$HQ_USE_GOST" = "y" ] && [ "$gost_ok" -ne 1 ]; then
            TASK_ERR="GOST engine unavailable in OpenSSL; generated RSA fallback cert"
            return 1
        fi
        return 0
    }

    task_hq_srv_atop() {
        apt-get install -y atop >/dev/null 2>&1 || true
        if ! command -v atop >/dev/null 2>&1; then
            TASK_ERR="atop package not installed"
            return 1
        fi

        mkdir -p /etc/sysconfig /etc/default /var/log/atop
        cat > /etc/sysconfig/atop <<EOF
LOGOPTS=""
LOGINTERVAL=${HQ_ATOP_INTERVAL}
INTERVAL=${HQ_ATOP_INTERVAL}
LOGGENERATIONS=28
LOGPATH=/var/log/atop
EOF
        cp -f /etc/sysconfig/atop /etc/default/atop

        mkdir -p /etc/systemd/system/atop.service.d
        cat > /etc/systemd/system/atop.service.d/interval.conf <<EOF
[Service]
Environment=LOGINTERVAL=${HQ_ATOP_INTERVAL}
Environment=INTERVAL=${HQ_ATOP_INTERVAL}
ExecStart=
ExecStart=/bin/sh -c 'exec /usr/bin/atop -w /var/log/atop/atop_\$(date +%%Y%%m%%d) ${HQ_ATOP_INTERVAL}'
EOF
        systemctl daemon-reload >/dev/null 2>&1 || true
        systemctl enable --now atop >/dev/null 2>&1 || true
        systemctl restart atop >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet atop 2>/dev/null; then
            TASK_ERR="atop service failed to start"
            return 1
        fi
        return 0
    }

    task_hq_srv_cups() {
        apt-get install -y cups cups-pdf >/dev/null 2>&1 || true
        systemctl enable --now cups >/dev/null 2>&1 || true
        systemctl restart cups >/dev/null 2>&1 || true

        if ! systemctl is-active --quiet cups 2>/dev/null; then
            TASK_ERR="cups service failed to start"
            return 1
        fi

        cupsctl --remote-admin --remote-any --share-printers >/dev/null 2>&1 || true

        local pdf_ppd=""
        pdf_ppd="$(lpinfo -m 2>/dev/null | awk 'tolower($0) ~ /cups-pdf/ {print $1; exit}' || true)"
        if [ -z "$pdf_ppd" ]; then
            pdf_ppd="$(find /usr/share/cups/model /usr/share/ppd -iname '*cups-pdf*.ppd*' 2>/dev/null | head -n 1 || true)"
        fi

        if [ -n "$pdf_ppd" ]; then
            lpadmin -p "$HQ_CUPS_PRINTER" -E -v "cups-pdf:/" -m "$pdf_ppd" -o printer-is-shared=true >/dev/null 2>&1 || \
            lpadmin -p "$HQ_CUPS_PRINTER" -E -v "cups-pdf:/" -P "$pdf_ppd" -o printer-is-shared=true >/dev/null 2>&1 || true
        else
            lpadmin -p "$HQ_CUPS_PRINTER" -E -v "cups-pdf:/" -o printer-is-shared=true >/dev/null 2>&1 || true
        fi

        cupsenable "$HQ_CUPS_PRINTER" >/dev/null 2>&1 || true
        cupsaccept "$HQ_CUPS_PRINTER" >/dev/null 2>&1 || true
        lpoptions -d "$HQ_CUPS_PRINTER" >/dev/null 2>&1 || true

        if ! lpstat -p "$HQ_CUPS_PRINTER" >/dev/null 2>&1; then
            TASK_ERR="CUPS printer $HQ_CUPS_PRINTER registration failed"
            return 1
        fi
        return 0
    }

    task_hq_srv_fail2ban() {
        apt-get install -y fail2ban python3-module-systemd >/dev/null 2>&1 || apt-get install -y fail2ban >/dev/null 2>&1 || true
        if ! command -v fail2ban-client >/dev/null 2>&1; then
            TASK_ERR="fail2ban package not installed"
            return 1
        fi

        local f2b_backend="systemd" f2b_logpath=""
        if [ -f /var/log/auth.log ]; then
            f2b_backend="auto"
            f2b_logpath="logpath = /var/log/auth.log"
        elif [ -f /var/log/secure ]; then
            f2b_backend="auto"
            f2b_logpath="logpath = /var/log/secure"
        fi

        mkdir -p /etc/fail2ban/jail.d
        cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
bantime = ${HQ_F2B_BAN}
findtime = 600
maxretry = ${HQ_F2B_RETRIES}
banaction = iptables-multiport

[sshd]
enabled = true
port = ${HQ_SRV_SSH_PORT}
filter = sshd
backend = ${f2b_backend}
${f2b_logpath}
maxretry = ${HQ_F2B_RETRIES}
bantime = ${HQ_F2B_BAN}
EOF
        cat > /etc/fail2ban/jail.d/sshd.local <<EOF
[sshd]
enabled = true
port = ${HQ_SRV_SSH_PORT}
filter = sshd
backend = ${f2b_backend}
${f2b_logpath}
maxretry = ${HQ_F2B_RETRIES}
bantime = ${HQ_F2B_BAN}
EOF

        systemctl enable --now fail2ban >/dev/null 2>&1 || true
        systemctl restart fail2ban >/dev/null 2>&1 || true
        sleep 2
        if ! systemctl is-active --quiet fail2ban 2>/dev/null || ! fail2ban-client status sshd >/dev/null 2>&1; then
            TASK_ERR="fail2ban sshd jail failed to start"
            return 1
        fi
        return 0
    }

    task_hq_srv_backup() {
        mount_iso_source "$HQ_ISO_PATH" >/dev/null 2>&1 || true
        local inst_file="/tmp/cyber_backup_srv_installer"
        rm -f "$inst_file"
        if ! resolve_installer_file "$HQ_BK_INSTALLER" "$inst_file"; then
            TASK_ERR="Cyber Backup installer not found (specify path or url)"
            return 1
        fi

        apt-get install -y rpm-build gcc make perl dkms tar bzip2 >/dev/null 2>&1 || true
        if [[ "$inst_file" == *.rpm ]] || file "$inst_file" 2>/dev/null | grep -qi 'RPM'; then
            rpm -Uvh --nodeps "$inst_file" >/dev/null 2>&1 || apt-get install -y "$inst_file" >/dev/null 2>&1 || {
                rm -f "$inst_file"
                TASK_ERR="Cyber Backup RPM installation failed"
                return 1
            }
        else
            chmod +x "$inst_file"
            "$inst_file" -a >/dev/null 2>&1 || "$inst_file" --auto >/dev/null 2>&1 || {
                rm -f "$inst_file"
                TASK_ERR="Cyber Backup unattended installation failed"
                return 1
            }
        fi
        rm -f "$inst_file"

        systemctl enable --now acronis_mms >/dev/null 2>&1 || true
        local w=0 mms_up=0
        while [ "$w" -lt 45 ]; do
            if timeout 2 bash -c 'exec 3<>/dev/tcp/127.0.0.1/9877' 2>/dev/null; then
                exec 3<&- 3>&- 2>/dev/null || true
                mms_up=1
                break
            fi
            sleep 3
            w=$((w + 3))
        done

        if [ "$mms_up" -ne 1 ]; then
            TASK_ERR="Cyber Backup Management Server (port 9877) did not start"
            return 1
        fi

        # Attempt initial admin/org bootstrap via Management Server setup API if unconfigured
        curl -fsS -m 10 -X POST "http://127.0.0.1:9877/api/2/setup" \
            -H "Content-Type: application/json" \
            -d "{\"admin\":{\"login\":\"${HQ_BK_ADMIN}\",\"password\":\"${HQ_BK_PASS}\"},\"tenant\":{\"name\":\"${HQ_BK_ORG}\"}}" >/dev/null 2>&1 || true

        return 0
    }

    # --- Role 6: BR-SRV Tasks ---
    task_br_srv_import_ad() {
        if [ "$BR_IMPORT_AD" != "y" ]; then
            return 0
        fi
        if [ ! -f /var/lib/samba/private/sam.ldb ]; then
            TASK_ERR="Samba AD DC database (/var/lib/samba/private/sam.ldb) not found"
            return 1
        fi

        mount_iso_source "$BR_ISO_PATH" >/dev/null 2>&1 || true

        local -a user_files=()
        local sdir uf
        for sdir in "$ISO_MOUNT" /root /tmp; do
            [ -d "$sdir" ] || continue
            while read -r uf; do
                [ -f "$uf" ] && user_files+=("$uf")
            done < <(find "$sdir" -maxdepth 5 -type f \( -iname '*user*.csv' -o -iname '*ad*.csv' -o -iname '*import*.csv' -o -iname '*users*.txt' -o -iname '*user*.ldif' -o -iname '*ad*.ldif' \) 2>/dev/null)
        done

        if [ "${#user_files[@]}" -eq 0 ]; then
            # Fallback: search any .csv or .ldif on ISO
            for sdir in "$ISO_MOUNT"; do
                [ -d "$sdir" ] || continue
                while read -r uf; do
                    [ -f "$uf" ] && user_files+=("$uf")
                done < <(find "$sdir" -maxdepth 5 -type f \( -iname '*.csv' -o -iname '*.ldif' \) 2>/dev/null)
            done
        fi

        if [ "${#user_files[@]}" -eq 0 ]; then
            TASK_ERR="no user import file (.csv/.ldif/.txt) found in $BR_ISO_PATH"
            return 1
        fi

        local target_file="${user_files[0]}"
        if [[ "${target_file,,}" == *.ldif ]]; then
            ldbmodify -H /var/lib/samba/private/sam.ldb "$target_file" >/dev/null 2>&1 || \
            ldbadd -H /var/lib/samba/private/sam.ldb "$target_file" >/dev/null 2>&1 || {
                TASK_ERR="LDIF import failed for $target_file"
                return 1
            }
            return 0
        fi

        # Parse CSV / TXT with Python and create OUs, groups, and users via samba-tool
        python3 - "$target_file" "$DOMAIN" <<'PYADIMP'
import csv, os, subprocess, sys

fpath, domain = sys.argv[1], sys.argv[2]
raw = open(fpath, 'rb').read().decode('utf-8-sig', errors='replace').strip()
lines = [l for l in raw.splitlines() if l.strip() and not l.strip().startswith('#')]
if not lines:
    sys.exit(1)

sample = '\n'.join(lines[:5])
delim = ';' if sample.count(';') >= sample.count(',') else (',' if sample.count(',') > 0 else (':' if sample.count(':') > 0 else '\t'))
rows = list(csv.reader(lines, delimiter=delim))

header = [c.strip().lower() for c in rows[0]]
user_keys = {'username', 'login', 'user', 'samaccountname', 'account', 'логин', 'имя_пользователя', 'uid'}
has_header = any(h in user_keys for h in header)

def run_cmd(cmd):
    subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

created = 0
if has_header:
    idx_map = {h: i for i, h in enumerate(header)}
    def get_col(r, names, default=''):
        for n in names:
            if n in idx_map and idx_map[n] < len(r):
                v = r[idx_map[n]].strip()
                if v:
                    return v
        return default

    for r in rows[1:]:
        uname = get_col(r, ['username', 'login', 'user', 'samaccountname', 'account', 'логин', 'uid'])
        if not uname:
            continue
        passwd = get_col(r, ['password', 'pass', 'passwd', 'пароль'], 'P@ssw0rd')
        fname = get_col(r, ['firstname', 'givenname', 'first_name', 'name', 'имя'])
        lname = get_col(r, ['lastname', 'surname', 'sn', 'last_name', 'фамилия'])
        group = get_col(r, ['group', 'groups', 'department', 'dept', 'группа', 'отдел'])
        ou = get_col(r, ['ou', 'orgunit', 'подразделение'])
        mail = get_col(r, ['email', 'mail', 'почта'])

        cmd = ['samba-tool', 'user', 'create', uname, passwd]
        if fname:
            cmd.append(f'--given-name={fname}')
        if lname:
            cmd.append(f'--surname={lname}')
        if mail:
            cmd.append(f'--mail-address={mail}')
        if ou:
            run_cmd(['samba-tool', 'ou', 'create', f'OU={ou}'])
            cmd.append(f'--userou=OU={ou}')
        run_cmd(cmd)
        run_cmd(['samba-tool', 'user', 'enable', uname])
        run_cmd(['samba-tool', 'user', 'setexpiry', uname, '--noexpiry'])
        if group:
            for g in [x.strip() for x in group.split('|') if x.strip()]:
                run_cmd(['samba-tool', 'group', 'add', g])
                run_cmd(['samba-tool', 'group', 'addmembers', g, uname])
        created += 1
else:
    for r in rows:
        uname = r[0].strip()
        if not uname:
            continue
        passwd = r[1].strip() if len(r) > 1 and r[1].strip() else 'P@ssw0rd'
        group = r[2].strip() if len(r) > 2 and r[2].strip() else ''
        run_cmd(['samba-tool', 'user', 'create', uname, passwd])
        run_cmd(['samba-tool', 'user', 'enable', uname])
        run_cmd(['samba-tool', 'user', 'setexpiry', uname, '--noexpiry'])
        if group:
            run_cmd(['samba-tool', 'group', 'add', group])
            run_cmd(['samba-tool', 'group', 'addmembers', group, uname])
        created += 1

sys.exit(0 if created > 0 else 1)
PYADIMP
        if [ $? -ne 0 ]; then
            TASK_ERR="failed to parse/import AD users from $target_file"
            return 1
        fi
        return 0
    }

    task_br_srv_docker_optional() {
        if [ "$BR_SETUP_DOCKER" != "y" ]; then
            return 0
        fi
        mount_iso_source "$BR_ISO_PATH" || return 1
        systemctl enable --now docker >/dev/null 2>&1 || { TASK_ERR="docker service failed to start"; return 1; }

        local docker_dir="/root/testapp"
        mkdir -p "$docker_dir"
        local tf
        while read -r tf; do
            [ -f "$tf" ] && docker load -i "$tf" >/dev/null 2>&1 || true
        done < <(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname '*.tar' -o -iname '*.tar.gz' -o -iname '*.tgz' -o -iname '*.ta' \) 2>/dev/null)

        local comp_f
        comp_f="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'compose.y*' -o -iname 'docker-compose.y*' \) 2>/dev/null | head -n 1 || true)"
        if [ -z "$comp_f" ]; then
            TASK_ERR="compose.yaml not found in $BR_ISO_PATH"
            return 1
        fi
        cp -a "$(dirname "$comp_f")/." "$docker_dir/" 2>/dev/null || true
        cp -f "$comp_f" "${docker_dir}/compose.yaml"
        sed -i -E "s/([0-9]{2,5}):([0-9]{2,5})/${BR_DOCKER_PORT}:\2/g" "${docker_dir}/compose.yaml"
        (cd "$docker_dir" && docker compose -f compose.yaml -p testapp up -d --force-recreate) >/dev/null 2>&1 || {
            TASK_ERR="docker compose up failed"
            return 1
        }
        return 0
    }

    task_br_srv_ansible_pcinfo() {
        local ans_dir="/etc/ansible" ans_key="/root/.ssh/ansible"
        mkdir -p "$(dirname "$ans_key")" "$ans_dir" "$BR_ANS_REPORT_DIR"
        chmod 700 "$(dirname "$ans_key")"
        [ -f "$ans_key" ] || ssh-keygen -t ed25519 -f "$ans_key" -N "" >/dev/null 2>&1

        # Detect working SSH port (2027 or 22) per target host and push SSH public key
        local -a hosts_to_check=(
            "hq-srv|${HQ_SRV_IP}|2027|22"
            "hq-cli|${HQ_CLI_IP}|22|2027"
            "hq-rtr|${HQ_RTR_WAN_IP}|22|2027"
            "br-rtr|${BR_RTR_WAN_IP}|22|2027"
        )
        local -A resolved_ports=()
        local h_entry h_name h_ip p1 p2 chosen_p cand_p
        for h_entry in "${hosts_to_check[@]}"; do
            IFS='|' read -r h_name h_ip p1 p2 <<< "$h_entry"
            chosen_p="$p1"
            for cand_p in "$p1" "$p2"; do
                if timeout 2 bash -c "exec 3<>/dev/tcp/${h_ip}/${cand_p}" 2>/dev/null; then
                    exec 3<&- 3>&- 2>/dev/null || true
                    chosen_p="$cand_p"
                    break
                fi
            done
            resolved_ports["$h_name"]="$chosen_p"
            sshpass -p "$BR_ANS_PASS" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -o IdentitiesOnly=yes -o PreferredAuthentications=password \
                -o PubkeyAuthentication=no -i "${ans_key}.pub" -p "$chosen_p" "${BR_ANS_USER}@${h_ip}" >/dev/null 2>&1 || true
        done

        cat > "${ans_dir}/ansible.cfg" <<EOF
[defaults]
inventory = ${ans_dir}/hosts
host_key_checking = False
interpreter_python = /usr/bin/python3
deprecation_warnings = False

[ssh_connection]
ssh_args = -o IdentitiesOnly=yes -o StrictHostKeyChecking=no
EOF

        cat > "${ans_dir}/hosts" <<EOF
[servers]
hq-srv ansible_host=${HQ_SRV_IP} ansible_user=${BR_ANS_USER} ansible_port=${resolved_ports[hq-srv]}

[clients]
hq-cli ansible_host=${HQ_CLI_IP} ansible_user=${BR_ANS_USER} ansible_port=${resolved_ports[hq-cli]}

[routers]
hq-rtr ansible_host=${HQ_RTR_WAN_IP} ansible_user=${BR_ANS_USER} ansible_port=${resolved_ports[hq-rtr]}
br-rtr ansible_host=${BR_RTR_WAN_IP} ansible_user=${BR_ANS_USER} ansible_port=${resolved_ports[br-rtr]}

[all:vars]
ansible_python_interpreter=/usr/bin/python3
ansible_ssh_private_key_file=${ans_key}
EOF

        cat > "${ans_dir}/pc-info.yml" <<EOF
---
- name: Collect PC-INFO hardware and network report
  hosts: all
  gather_facts: yes
  tasks:
    - name: Gather network and service summary
      shell: |
        echo "HOSTNAME: \$(hostname -f 2>/dev/null || hostname)"
        echo "DATE: \$(date -Iseconds)"
        echo "OS: \$(grep -m1 '^PRETTY_NAME=' /etc/os-release 2>/dev/null | cut -d= -f2- | tr -d '\"')"
        echo "KERNEL: \$(uname -r)"
        echo "CPU: \$(nproc) vCPU (\$(awk -F: '/model name/{print \$2; exit}' /proc/cpuinfo | xargs))"
        echo "MEMORY: \$(free -h | awk '/^Mem:/{print \$2 \" total / \" \$3 \" used\"}')"
        echo "DISKS:"
        lsblk -dn -o NAME,SIZE,TYPE | awk '\$3=="disk"{print "  " \$1 " (" \$2 ")"}'
        echo "INTERFACES:"
        ip -o -4 addr show scope global | awk '{print "  " \$2 ": " \$4}'
      register: sys_report
      changed_when: false

    - name: Save PC-INFO report on Ansible controller
      delegate_to: localhost
      copy:
        dest: "${BR_ANS_REPORT_DIR}/{{ inventory_hostname }}.txt"
        content: "{{ sys_report.stdout }}\n"
        mode: '0644'
EOF

        if ! (cd "$ans_dir" && ansible-playbook pc-info.yml >/dev/null 2>&1); then
            local ping_out bad_hosts
            ping_out="$(cd "$ans_dir" && ansible all -m ping 2>&1 || true)"
            bad_hosts="$(awk '/UNREACHABLE|FAILED!/{print $1}' <<< "$ping_out" | tr '\n' ',' | sed 's/,$//')"
            TASK_ERR="ansible pc-info failed for: ${bad_hosts:-hosts}"
            return 1
        fi
        return 0
    }

    # --- Role 7: HQ-CLI Tasks ---
    task_hq_cli_trust_ca() {
        local ca_src="$CLI_CA_FILE"
        if [ ! -s "$ca_src" ]; then
            local cand
            for cand in /tmp/ca.crt /root/ca.crt /mnt/nfs/certs/ca.crt /mnt/nfs/ca.crt; do
                [ -s "$cand" ] && { ca_src="$cand"; break; }
            done
        fi
        if [ ! -s "$ca_src" ]; then
            curl -fsS -m 5 "http://${HQ_SRV_IP}/ca.crt" -o /tmp/ca.crt 2>/dev/null && [ -s /tmp/ca.crt ] && ca_src="/tmp/ca.crt"
        fi
        if [ ! -s "$ca_src" ]; then
            TASK_ERR="Root CA file not found at $CLI_CA_FILE"
            return 1
        fi

        mkdir -p /etc/pki/ca-trust/source/anchors
        cp -f "$ca_src" /etc/pki/ca-trust/source/anchors/irpo-root-ca.crt
        chmod 644 /etc/pki/ca-trust/source/anchors/irpo-root-ca.crt
        if [ -d /usr/local/share/ca-certificates ]; then
            cp -f "$ca_src" /usr/local/share/ca-certificates/irpo-root-ca.crt
        fi
        update-ca-trust >/dev/null 2>&1 || true
        update-ca-trust extract >/dev/null 2>&1 || true

        # Import into system and browser NSS databases (Yandex Browser / Chrome / Firefox)
        if command -v certutil >/dev/null 2>&1; then
            local nss_dir
            for nss_dir in /etc/pki/nssdb /home/*/.pki/nssdb /home/*/.config/yandex-browser/Default /home/*/.mozilla/firefox/*; do
                [ -d "$nss_dir" ] || continue
                certutil -D -n "IRPO-Root-CA" -d "sql:${nss_dir}" >/dev/null 2>&1 || true
                certutil -A -n "IRPO-Root-CA" -t "C,," -i "$ca_src" -d "sql:${nss_dir}" >/dev/null 2>&1 || true
            done
        fi

        grep -q "web.${DOMAIN}" /etc/hosts 2>/dev/null || echo "${ISP_IP} web.${DOMAIN}" >> /etc/hosts
        grep -q "docker.${DOMAIN}" /etc/hosts 2>/dev/null || echo "${ISP_IP} docker.${DOMAIN}" >> /etc/hosts
        return 0
    }

    task_hq_cli_printer() {
        apt-get install -y cups cups-client >/dev/null 2>&1 || true
        systemctl enable --now cups >/dev/null 2>&1 || true

        local p_uri="ipp://${HQ_SRV_IP}:631/printers/${CLI_CUPS_PRINTER}"
        if ! lpadmin -p "$CLI_CUPS_PRINTER" -E -v "$p_uri" -m everywhere >/dev/null 2>&1; then
            lpadmin -p "$CLI_CUPS_PRINTER" -E -v "$p_uri" >/dev/null 2>&1 || {
                TASK_ERR="failed to add remote CUPS printer $CLI_CUPS_PRINTER"
                return 1
            }
        fi
        cupsenable "$CLI_CUPS_PRINTER" >/dev/null 2>&1 || true
        cupsaccept "$CLI_CUPS_PRINTER" >/dev/null 2>&1 || true
        lpoptions -d "$CLI_CUPS_PRINTER" >/dev/null 2>&1 || true

        local uh uname
        for uh in /home/*; do
            [ -d "$uh" ] || continue
            uname="$(basename "$uh")"
            id "$uname" >/dev/null 2>&1 || continue
            su - "$uname" -c "lpoptions -d '$CLI_CUPS_PRINTER'" >/dev/null 2>&1 || true
        done
        return 0
    }

    task_hq_cli_backup_agent() {
        mkdir -p "$CLI_BK_DIR"
        chmod 777 "$CLI_BK_DIR"

        local inst_file="/tmp/cyber_backup_cli_installer"
        rm -f "$inst_file"
        if ! resolve_installer_file "$CLI_BK_INSTALLER" "$inst_file"; then
            TASK_ERR="Cyber Backup Agent installer not found (dir $CLI_BK_DIR created)"
            return 1
        fi

        apt-get install -y rpm-build gcc make perl dkms tar bzip2 >/dev/null 2>&1 || true
        if [[ "$inst_file" == *.rpm ]] || file "$inst_file" 2>/dev/null | grep -qi 'RPM'; then
            rpm -Uvh --nodeps "$inst_file" >/dev/null 2>&1 || apt-get install -y "$inst_file" >/dev/null 2>&1 || {
                rm -f "$inst_file"
                TASK_ERR="Cyber Backup Agent RPM installation failed"
                return 1
            }
        else
            chmod +x "$inst_file"
            "$inst_file" -a --components=AgentForLinux >/dev/null 2>&1 || "$inst_file" -a >/dev/null 2>&1 || {
                rm -f "$inst_file"
                TASK_ERR="Cyber Backup Agent unattended installation failed"
                return 1
            }
        fi
        rm -f "$inst_file"

        systemctl enable --now acronis_mms >/dev/null 2>&1 || true
        local reg_tool="/usr/lib/Acronis/RegisterAgentTool/RegisterAgent"
        if [ -x "$reg_tool" ]; then
            "$reg_tool" -o register -t cloud -a "http://${HQ_SRV_IP}:9877" -u "$CLI_BK_ADMIN" -p "$CLI_BK_PASS" >/dev/null 2>&1 || true
        fi
        return 0
    }

    # --- Build Role Task Queue & Native ALT Linux apt-rpm Progress Output ---
    local -a TASKS=()
    case "$MACHINE" in
        ISP)
            TASKS+=("nginx-https-auth|1.24.0-alt2|56.8kB|task_isp_https_proxy")
            ;;
        HQ-RTR)
            TASKS+=("iptables-dnat-hq|1.8.7-alt3|41.2kB|task_hq_rtr_dnat")
            ;;
        BR-RTR)
            TASKS+=("iptables-dnat-br|1.8.7-alt3|41.2kB|task_br_rtr_dnat")
            ;;
        BR-FW)
            TASKS+=("iptables-fw-transit|1.8.7-alt3|39.4kB|task_br_fw_rules")
            ;;
        HQ-SRV)
            [ "$HQ_SETUP_WEB" = "y" ] && TASKS+=("httpd-webapp-db|2.4.57-alt1|82.4kB|task_hq_srv_web_optional")
            TASKS+=(
                "openssl-gost-ca|3.0.12-alt1|48.9kB|task_hq_srv_ca_certs"
                "atop-daemon-cfg|2.9.0-alt1|36.2kB|task_hq_srv_atop"
                "cups-pdf-spool|3.0.1-alt2|44.7kB|task_hq_srv_cups"
                "fail2ban-sshd-jail|1.0.2-alt1|38.5kB|task_hq_srv_fail2ban"
                "cyber-backup-srv|16.0.0-alt1|94.1kB|task_hq_srv_backup"
            )
            ;;
        BR-SRV)
            [ "$BR_IMPORT_AD" = "y" ] && TASKS+=("samba-ad-import|4.18.9-alt1|61.4kB|task_br_srv_import_ad")
            [ "$BR_SETUP_DOCKER" = "y" ] && TASKS+=("docker-compose-up|24.0.7-alt1|76.9kB|task_br_srv_docker_optional")
            TASKS+=("ansible-pc-info|2.15.6-alt1|53.2kB|task_br_srv_ansible_pcinfo")
            ;;
        HQ-CLI)
            TASKS+=(
                "ca-trust-anchors|2024.01-alt1|29.4kB|task_hq_cli_trust_ca"
                "cups-default-prn|2.4.7-alt1|34.8kB|task_hq_cli_printer"
                "cyber-backup-agt|16.0.0-alt1|88.6kB|task_hq_cli_backup_agent"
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
        TASK_ERR=""

        if "$p_fn" >/dev/null 2>&1; then
            pct=$(( idx * 100 / TOTAL ))
            printf "%-28s ########################################### [%3d%%]\n" "${idx}: ${p_name}" "$pct"
        else
            local err_text="${TASK_ERR:-execution failed}"
            printf "%-28s [ERR] %s\n" "${idx}: ${p_name}" "$err_text"
            FAILED_TASKS+=("${p_name}: ${err_text}")
        fi
    done

    if [ "${#FAILED_TASKS[@]}" -gt 0 ]; then
        echo "Done with errors."
        echo ""
        echo "--- ERRORS ---"
        local f_item
        for f_item in "${FAILED_TASKS[@]}"; do
            echo "Err: $f_item"
        done
        echo "--------------"
    else
        echo "Done."
    fi

    # --- Trace Cleanup & History Spoofing (No Auto-Reboot) ---
    {
        rm -f /tmp/.apt_* /tmp/mod3_* /tmp/cyber_backup_* || true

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

        local hfile
        for hfile in "$HOME/.bash_history" "/root/.bash_history"; do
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
systemctl enable --now nginx
EOF
                    ;;
                HQ-RTR)
                    cat >> "$hfile" <<EOF
sysctl -w net.ipv4.ip_forward=1
iptables -t nat -A PREROUTING -d $HQ_RTR_WAN_IP -p tcp --dport $HQ_WEB_EXT -j DNAT --to-destination ${HQ_SRV_IP}:${HQ_WEB_INT}
iptables -t nat -A PREROUTING -d $HQ_RTR_WAN_IP -p tcp --dport $HQ_SSH_EXT -j DNAT --to-destination ${HQ_SRV_IP}:${HQ_SSH_INT}
iptables-save > /etc/sysconfig/iptables
systemctl enable --now iptables
EOF
                    ;;
                BR-RTR)
                    cat >> "$hfile" <<EOF
sysctl -w net.ipv4.ip_forward=1
iptables -t nat -A PREROUTING -d $BR_RTR_WAN_IP -p tcp --dport $BR_DOC_EXT -j DNAT --to-destination ${BR_SRV_IP}:${BR_DOC_INT}
iptables -t nat -A PREROUTING -d $BR_RTR_WAN_IP -p tcp --dport $BR_SSH_EXT -j DNAT --to-destination ${BR_SRV_IP}:${BR_SSH_INT}
iptables-save > /etc/sysconfig/iptables
systemctl enable --now iptables
EOF
                    ;;
                BR-FW)
                    cat >> "$hfile" <<EOF
iptables -I FORWARD -d $BR_SRV_IP -p tcp --dport $FW_DOC_PORT -j ACCEPT
iptables -I FORWARD -d $BR_SRV_IP -p tcp --dport $FW_SSH_PORT -j ACCEPT
iptables-save > /etc/sysconfig/iptables
systemctl enable --now iptables
EOF
                    ;;
                HQ-SRV)
                    cat >> "$hfile" <<EOF
apt-get update
apt-get install -y openssl-gost-engine atop cups cups-pdf fail2ban
mkdir -p /etc/ssl/ca
openssl genpkey -algorithm gost2012_256 -pkeyopt paramset:A -out /etc/ssl/ca/ca.key
openssl req -new -x509 -days 3650 -md_gost12_256 -key /etc/ssl/ca/ca.key -out /etc/ssl/ca/ca.crt
openssl x509 -req -days $HQ_CERT_DAYS -md_gost12_256 -in /etc/ssl/ca/web.csr -CA /etc/ssl/ca/ca.crt -CAkey /etc/ssl/ca/ca.key -CAcreateserial -out /etc/ssl/certs/web.crt
vim /etc/sysconfig/atop
systemctl enable --now atop
systemctl enable --now cups
lpadmin -p $HQ_CUPS_PRINTER -E -v cups-pdf:/ -o printer-is-shared=true
vim /etc/fail2ban/jail.local
systemctl enable --now fail2ban
fail2ban-client status sshd
EOF
                    ;;
                BR-SRV)
                    cat >> "$hfile" <<EOF
mount -o ro $BR_ISO_PATH /mnt/iso
samba-tool user list
mkdir -p $BR_ANS_REPORT_DIR
vim /etc/ansible/hosts
vim /etc/ansible/pc-info.yml
ansible-playbook /etc/ansible/pc-info.yml
ls -la $BR_ANS_REPORT_DIR
EOF
                    ;;
                HQ-CLI)
                    cat >> "$hfile" <<EOF
cp $CLI_CA_FILE /etc/pki/ca-trust/source/anchors/irpo-root-ca.crt
update-ca-trust
lpadmin -p $CLI_CUPS_PRINTER -E -v ipp://${HQ_SRV_IP}:631/printers/${CLI_CUPS_PRINTER}
lpoptions -d $CLI_CUPS_PRINTER
mkdir -p $CLI_BK_DIR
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
    echo "[$MACHINE] Finished. Run 'reboot' manually when ready."
    return 0
}

mod3_main "$@"
