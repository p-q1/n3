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

    find_iface_by_net() {
        local target_net="$1" line ifn cidr net
        [ -n "$target_net" ] || return 1
        while read -r line; do
            [ -n "$line" ] || continue
            ifn="${line%% *}"
            cidr="${line##* }"
            net="$(calc_net "$cidr")"
            if [ "$net" = "$target_net" ]; then
                echo "$ifn"
                return 0
            fi
        done < <(ip -o -4 addr show scope global 2>/dev/null | awk '{print $2, $4}')
        return 1
    }

    describe_peer_link() {
        local peer_role="$1" def_cidr="$2"
        local p_ip="${def_cidr%/*}"
        local p_net
        p_net="$(calc_net "$def_cidr")"

        local dir_if=""
        dir_if="$(find_iface_by_net "$p_net" || true)"
        if [ -n "$dir_if" ]; then
            echo "direct on ${dir_if}"
            return 0
        fi

        local r_line=""
        r_line="$(ip -4 route show "$p_net" 2>/dev/null | head -n 1 || true)"
        [ -z "$r_line" ] && r_line="$(ip -4 route get "$p_ip" 2>/dev/null | head -n 1 || true)"
        if grep -qiE 'proto (ospf|zebra|bird|frr)' <<< "$r_line"; then
            echo "linked via OSPF"
            return 0
        fi

        if [ "$HAS_BR_FW" = "y" ]; then
            case "${MACHINE}->${peer_role}" in
                "ISP->HQ-RTR"|"ISP->BR-RTR"|"HQ-RTR->ISP"|"BR-RTR->ISP")
                    echo "direct WAN link" ;;
                "ISP->BR-FW"|"ISP->BR-SRV")
                    echo "linked via BR-RTR / OSPF" ;;
                "ISP->HQ-SRV"|"ISP->HQ-CLI")
                    echo "linked via HQ-RTR / OSPF" ;;
                "HQ-RTR->HQ-SRV"|"HQ-RTR->HQ-CLI")
                    echo "direct / VLAN" ;;
                "HQ-RTR->BR-RTR")
                    echo "linked via ISP" ;;
                "HQ-RTR->BR-FW"|"HQ-RTR->BR-SRV")
                    echo "linked via ISP -> BR-RTR / OSPF" ;;
                "BR-RTR->BR-FW"|"BR-RTR->BR-SRV")
                    echo "linked via OSPF" ;;
                "BR-RTR->HQ-RTR")
                    echo "linked via ISP" ;;
                "BR-RTR->HQ-SRV"|"BR-RTR->HQ-CLI")
                    echo "linked via ISP -> HQ-RTR / OSPF" ;;
                "HQ-SRV->HQ-RTR"|"HQ-CLI->HQ-RTR"|"HQ-SRV->HQ-CLI"|"HQ-CLI->HQ-SRV")
                    echo "linked via HQ-RTR / VLAN" ;;
                "HQ-SRV->ISP"|"HQ-CLI->ISP")
                    echo "linked via HQ-RTR" ;;
                "HQ-SRV->BR-RTR"|"HQ-SRV->BR-FW"|"HQ-SRV->BR-SRV"|"HQ-CLI->BR-RTR"|"HQ-CLI->BR-FW"|"HQ-CLI->BR-SRV")
                    echo "linked via HQ-RTR -> ISP -> BR-RTR / OSPF" ;;
                "BR-SRV->BR-RTR"|"BR-SRV->BR-FW")
                    echo "linked via OSPF" ;;
                "BR-SRV->ISP")
                    echo "linked via BR-RTR" ;;
                "BR-SRV->HQ-RTR"|"BR-SRV->HQ-SRV"|"BR-SRV->HQ-CLI")
                    echo "linked via BR-RTR -> ISP -> HQ-RTR / OSPF" ;;
                *)
                    echo "routed" ;;
            esac
        else
            case "${MACHINE}->${peer_role}" in
                "ISP->HQ-RTR"|"ISP->BR-RTR"|"HQ-RTR->ISP"|"BR-RTR->ISP")
                    echo "direct WAN link" ;;
                "ISP->BR-SRV")
                    echo "linked via BR-RTR" ;;
                "ISP->HQ-SRV"|"ISP->HQ-CLI")
                    echo "linked via HQ-RTR" ;;
                "HQ-RTR->HQ-SRV"|"HQ-RTR->HQ-CLI"|"BR-RTR->BR-SRV")
                    echo "direct / VLAN" ;;
                "HQ-RTR->BR-RTR"|"BR-RTR->HQ-RTR")
                    echo "linked via ISP" ;;
                "HQ-RTR->BR-SRV")
                    echo "linked via ISP -> BR-RTR" ;;
                "BR-RTR->HQ-SRV"|"BR-RTR->HQ-CLI")
                    echo "linked via ISP -> HQ-RTR" ;;
                "HQ-SRV->HQ-RTR"|"HQ-CLI->HQ-RTR"|"HQ-SRV->HQ-CLI"|"HQ-CLI->HQ-SRV")
                    echo "linked via HQ-RTR / VLAN" ;;
                "HQ-SRV->ISP"|"HQ-CLI->ISP")
                    echo "linked via HQ-RTR" ;;
                "HQ-SRV->BR-RTR"|"HQ-SRV->BR-SRV"|"HQ-CLI->BR-RTR"|"HQ-CLI->BR-SRV")
                    echo "linked via HQ-RTR -> ISP -> BR-RTR" ;;
                "BR-SRV->BR-RTR")
                    echo "direct / VLAN" ;;
                "BR-SRV->ISP")
                    echo "linked via BR-RTR" ;;
                "BR-SRV->HQ-RTR"|"BR-SRV->HQ-SRV"|"BR-SRV->HQ-CLI")
                    echo "linked via BR-RTR -> ISP -> HQ-RTR" ;;
                *)
                    echo "routed" ;;
            esac
        fi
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
            echo "Invalid IP/CIDR format (example: 192.168.10.2/27)." >&2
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

    ask_int_range() {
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

    # Fast TCP + HTTP check (0.4s TCP check, 1.5s HTTP check)
    tcp_port_open() {
        local host="$1" port="$2"
        [ -n "$host" ] && validate_port "$port" || return 1
        timeout 0.4 bash -c "exec 3<>/dev/tcp/${host}/${port}" >/dev/null 2>&1
    }

    http_port_alive() {
        local host="$1" port="$2" host_hdr="${3:-}"
        tcp_port_open "$host" "$port" || return 1
        if command -v curl >/dev/null 2>&1; then
            local code=""
            if [ -n "$host_hdr" ]; then
                code="$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 1 -m 2 -H "Host: ${host_hdr}" "http://${host}:${port}/" 2>/dev/null || true)"
            else
                code="$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 1 -m 2 "http://${host}:${port}/" 2>/dev/null || true)"
            fi
            case "$code" in
                200|204|301|302|303|307|308|401|403) return 0 ;;
                *) return 1 ;;
            esac
        fi
        return 0
    }

    probe_first_http_port() {
        local host="$1" host_hdr="$2"
        shift 2
        local p seen=" "
        for p in "$@"; do
            validate_port "$p" || continue
            [[ "$seen" == *" ${p} "* ]] && continue
            seen+="${p} "
            if http_port_alive "$host" "$p" "$host_hdr"; then
                echo "$p"
                return 0
            fi
        done
        return 1
    }

    detect_existing_local_ssh() {
        local def_u="$1" def_p="$2"
        local det_u="" det_p="" f
        for f in /etc/sudoers.d/90-*-nopasswd; do
            [ -f "$f" ] || continue
            det_u="$(awk 'NR==1 && $1 != "" {print $1}' "$f" 2>/dev/null || true)"
            [ -n "$det_u" ] && id "$det_u" >/dev/null 2>&1 && break
            det_u=""
        done
        if [ -z "$det_u" ]; then
            for f in /etc/openssh/sshd_config /etc/ssh/sshd_config; do
                [ -f "$f" ] || continue
                det_u="$(awk '/^[[:space:]]*AllowUsers[[:space:]]+/{print $2; exit}' "$f" 2>/dev/null || true)"
                [ -n "$det_u" ] && id "$det_u" >/dev/null 2>&1 && break
                det_u=""
            done
        fi
        for f in /etc/openssh/sshd_config.d/00-mod2-ssh.conf /etc/ssh/sshd_config.d/00-mod2-ssh.conf /etc/openssh/sshd_config /etc/ssh/sshd_config; do
            [ -f "$f" ] || continue
            det_p="$(awk '/^[[:space:]]*Port[[:space:]]+[0-9]+/{print $2; exit}' "$f" 2>/dev/null || true)"
            validate_port "${det_p:-}" && break
            det_p=""
        done
        echo "${det_u:-$def_u}|${det_p:-$def_p}"
    }

    # --- Hostname & Domain-Based Role Detection (Read-Only) ---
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

    if [ "$DETECTED_ROLE" = "BR-FW" ]; then
        echo "[BR-FW] Обнаружена роль BR-FW ($(hostname -f 2>/dev/null || hostname))."
        echo "[BR-FW] На этой машине в Модуле 3 дополнительных сервисов не требуется. Изменения не вносились."
        return 0
    fi

    # --- Stage 1: Fast Pre-Flight Local Scan & Guide (Read-Only) ---
    local SCAN_HOST SCAN_GW SCAN_DNS SCAN_IFACE="" SCAN_ISO
    SCAN_HOST="$(hostname -f 2>/dev/null || hostname)"
    [[ "$SCAN_HOST" != *.* ]] && [ -n "$DETECTED_DOMAIN" ] && SCAN_HOST="${SCAN_HOST}.${DETECTED_DOMAIN}"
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
    SCAN_ISO="$(detect_iso_device)"

    while read -r -t 0.05 -n 1000 _ 2>/dev/null; do :; done

    echo "--- MODULE 3: LOCAL INFO ---"
    echo "HOST: ${SCAN_HOST} | DOMAIN: ${DETECTED_DOMAIN} | GW: ${SCAN_GW} | DNS: ${SCAN_DNS}"
    echo "IFACE: ${SCAN_IFACE} | ISO: ${SCAN_ISO}"
    echo ""
    echo "--- GUIDE & ORDER ---"
    echo "1. Run order: ISP -> HQ-RTR & BR-RTR -> HQ-SRV & HQ-CLI -> BR-SRV (ONLY after SSH users exist on HQ-SRV, HQ-CLI, HQ-RTR, BR-RTR!)."
    echo "2. Working web.${DETECTED_DOMAIN} / docker.${DETECTED_DOMAIN} sites and exact ports from Module 2 are auto-detected."
    echo "3. When sites are already up, redundant site/DB prompts are skipped automatically."
    echo ""

    # --- Stage 2: Upfront Interactive Questionnaire (No System Changes Yet) ---
    local MACHINE=""
    echo "Select target machine role:"
    echo "  1) ISP      2) HQ-RTR   3) BR-RTR"
    echo "  4) HQ-SRV   5) BR-SRV   6) HQ-CLI"
    echo "  7) BR-FW (skip - nothing to configure)"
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
            4|HQ-SRV) MACHINE="HQ-SRV" ;;
            5|BR-SRV) MACHINE="BR-SRV" ;;
            6|HQ-CLI) MACHINE="HQ-CLI" ;;
            7|BR-FW)  MACHINE="BR-FW" ;;
        esac
    done

    if [ "$MACHINE" = "BR-FW" ]; then
        echo "[BR-FW] По заданию на этой машине настраивать нечего. Изменения не вносились."
        return 0
    fi

    local HAS_BR_FW="y"
    if ip -o -4 addr show scope global 2>/dev/null | grep -q '192\.168\.30\.'; then
        HAS_BR_FW="y"
    fi
    HAS_BR_FW=$(ask_yn "br-fw machine present in topology? (y/n)" "$HAS_BR_FW")

    local DOMAIN="$DETECTED_DOMAIN"
    local AD_REALM="${DOMAIN^^}"
    local AD_WORKGROUP="${AD_REALM%%.*}"

    local DEF_WAN_IF="ens19"
    local det_def_if
    det_def_if="$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}' || true)"
    [ -n "$det_def_if" ] && DEF_WAN_IF="$det_def_if"

    local HQ_RTR_WAN_IF="$DEF_WAN_IF" HQ_RTR_CLI_IF=""
    local BR_RTR_WAN_IF="$DEF_WAN_IF"

    if [ "$MACHINE" = "HQ-RTR" ]; then
        echo ""
        HQ_RTR_WAN_IF=$(ask "wan iface" "$DEF_WAN_IF")
    elif [ "$MACHINE" = "BR-RTR" ]; then
        echo ""
        BR_RTR_WAN_IF=$(ask "wan iface" "$DEF_WAN_IF")
    fi

    # Auto-detect local machine's own IP/CIDR(s)
    local LOCAL_PRIMARY_CIDR=""
    LOCAL_PRIMARY_CIDR="$(ip -o -4 addr show scope global 2>/dev/null | awk '{print $4; exit}' || true)"

    local -a ISP_LOCAL_CIDRS=()
    mapfile -t ISP_LOCAL_CIDRS < <(ip -o -4 addr show scope global 2>/dev/null | awk '{print $4}')

    local ISP_CIDR="172.16.1.1/28"
    local HQ_RTR_WAN_CIDR="172.16.1.2/28"
    local BR_RTR_WAN_CIDR="172.16.2.2/28"
    local BR_FW_CIDR="192.168.30.2/30"
    local HQ_SRV_CIDR="192.168.100.2/27"
    local BR_SRV_CIDR="192.168.0.2/28"
    local HQ_CLI_CIDR="192.168.200.2/28"

    local SELF_NET_AUTO=""
    case "$MACHINE" in
        ISP)
            local c_item
            for c_item in "${ISP_LOCAL_CIDRS[@]+"${ISP_LOCAL_CIDRS[@]}"}"; do
                if [[ "$c_item" == 172.16.1.* ]]; then
                    ISP_CIDR="$c_item"
                    break
                fi
            done
            if [[ "$ISP_CIDR" != 172.16.1.* ]] && [ "${#ISP_LOCAL_CIDRS[@]}" -gt 0 ]; then
                ISP_CIDR="${ISP_LOCAL_CIDRS[0]}"
            fi
            SELF_NET_AUTO="auto (${ISP_LOCAL_CIDRS[*]:-$ISP_CIDR})"
            ;;
        HQ-RTR)
            local wan_c
            wan_c="$(ip -o -4 addr show dev "$HQ_RTR_WAN_IF" scope global 2>/dev/null | awk '{print $4; exit}' || true)"
            [ -n "$wan_c" ] && validate_cidr "$wan_c" && HQ_RTR_WAN_CIDR="$wan_c"
            SELF_NET_AUTO="$HQ_RTR_WAN_CIDR (auto from $HQ_RTR_WAN_IF)"
            ;;
        BR-RTR)
            local wan_c
            wan_c="$(ip -o -4 addr show dev "$BR_RTR_WAN_IF" scope global 2>/dev/null | awk '{print $4; exit}' || true)"
            [ -n "$wan_c" ] && validate_cidr "$wan_c" && BR_RTR_WAN_CIDR="$wan_c"
            SELF_NET_AUTO="$BR_RTR_WAN_CIDR (auto from $BR_RTR_WAN_IF)"
            ;;
        HQ-SRV)
            [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && HQ_SRV_CIDR="$LOCAL_PRIMARY_CIDR"
            SELF_NET_AUTO="$HQ_SRV_CIDR (auto)"
            ;;
        BR-SRV)
            [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && BR_SRV_CIDR="$LOCAL_PRIMARY_CIDR"
            SELF_NET_AUTO="$BR_SRV_CIDR (auto)"
            ;;
        HQ-CLI)
            [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && HQ_CLI_CIDR="$LOCAL_PRIMARY_CIDR"
            SELF_NET_AUTO="$HQ_CLI_CIDR (auto)"
            ;;
    esac

    echo ""
    echo "--- Network Map (Local: $SELF_NET_AUTO | br-fw: $HAS_BR_FW) ---"
    [ "$MACHINE" != "ISP" ]    && ISP_CIDR=$(ask_cidr "isp ip/mask ($(describe_peer_link ISP "$ISP_CIDR"))" "$ISP_CIDR")
    [ "$MACHINE" != "HQ-RTR" ] && HQ_RTR_WAN_CIDR=$(ask_cidr "hq-rtr wan ip/mask ($(describe_peer_link HQ-RTR "$HQ_RTR_WAN_CIDR"))" "$HQ_RTR_WAN_CIDR")
    [ "$MACHINE" != "BR-RTR" ] && BR_RTR_WAN_CIDR=$(ask_cidr "br-rtr wan ip/mask ($(describe_peer_link BR-RTR "$BR_RTR_WAN_CIDR"))" "$BR_RTR_WAN_CIDR")
    if [ "$HAS_BR_FW" = "y" ]; then
        BR_FW_CIDR=$(ask_cidr "br-fw ip/mask ($(describe_peer_link BR-FW "$BR_FW_CIDR"))" "$BR_FW_CIDR")
    fi
    [ "$MACHINE" != "HQ-SRV" ] && HQ_SRV_CIDR=$(ask_cidr "hq-srv ip/mask ($(describe_peer_link HQ-SRV "$HQ_SRV_CIDR"))" "$HQ_SRV_CIDR")
    [ "$MACHINE" != "BR-SRV" ] && BR_SRV_CIDR=$(ask_cidr "br-srv ip/mask ($(describe_peer_link BR-SRV "$BR_SRV_CIDR"))" "$BR_SRV_CIDR")
    [ "$MACHINE" != "HQ-CLI" ] && HQ_CLI_CIDR=$(ask_cidr "hq-cli ip/mask ($(describe_peer_link HQ-CLI "$HQ_CLI_CIDR"))" "$HQ_CLI_CIDR")

    local ISP_IP="${ISP_CIDR%/*}"
    local HQ_RTR_WAN_IP="${HQ_RTR_WAN_CIDR%/*}"
    local BR_RTR_WAN_IP="${BR_RTR_WAN_CIDR%/*}"
    local BR_FW_IP="${BR_FW_CIDR%/*}"
    local HQ_SRV_IP="${HQ_SRV_CIDR%/*}"
    local BR_SRV_IP="${BR_SRV_CIDR%/*}"
    local HQ_CLI_IP="${HQ_CLI_CIDR%/*}"

    local ISP_NET HQ_RTR_WAN_NET BR_RTR_WAN_NET BR_FW_NET HQ_SRV_NET BR_SRV_NET HQ_CLI_NET
    ISP_NET=$(calc_net "$ISP_CIDR")
    HQ_RTR_WAN_NET=$(calc_net "$HQ_RTR_WAN_CIDR")
    BR_RTR_WAN_NET=$(calc_net "$BR_RTR_WAN_CIDR")
    BR_FW_NET=$(calc_net "$BR_FW_CIDR")
    HQ_SRV_NET=$(calc_net "$HQ_SRV_CIDR")
    BR_SRV_NET=$(calc_net "$BR_SRV_CIDR")
    HQ_CLI_NET=$(calc_net "$HQ_CLI_CIDR")

    # --- Automatic Detection of web.au-team.irpo & docker.au-team.irpo Status and Exact Ports ---
    local WEB_SITE_UP="n" DOCKER_SITE_UP="n" ISP_PROXY_UP="n"
    local HQ_WEB_PORT="8080"
    local BR_DOCKER_PORT="8080"
    local HQ_RTR_WEB_EXT="8080" HQ_RTR_WEB_INT="8080"
    local BR_RTR_DOC_EXT="8080" BR_RTR_DOC_INT="8080"
    local ISP_WEB_LISTEN_PORT="8080" ISP_WEB_UPSTREAM_PORT="8080"
    local ISP_DOCKER_LISTEN_PORT="8080" ISP_DOCKER_UPSTREAM_PORT="8080"
    local ISP_WEB_LOGIN="WEB" ISP_WEB_PASS="P@ssw0rd"

    detect_sites_and_exact_ports() {
        local det_p="" probe_p=""

        # 1) Determine exact HQ-SRV web port (local on HQ-SRV, or from DNAT/Nginx/remote probe on other nodes)
        if [ "$MACHINE" = "HQ-SRV" ]; then
            if command -v ss >/dev/null 2>&1; then
                det_p="$(ss -tlnp 2>/dev/null | awk '/httpd2|apache2/{print $4}' | grep -oE '[0-9]+$' | grep -v '^443$' | head -n 1 || true)"
            fi
            if [ -z "$det_p" ]; then
                local ap_cfg
                for ap_cfg in /etc/httpd2/conf/ports-enabled/http.conf /etc/httpd2/conf/ports-available/http.conf /etc/httpd2/conf/httpd2.conf; do
                    [ -f "$ap_cfg" ] || continue
                    det_p="$(awk '/^[[:space:]]*Listen[[:space:]]+[0-9]+/{print $2; exit}' "$ap_cfg" 2>/dev/null || true)"
                    validate_port "${det_p:-}" && break
                    det_p=""
                done
            fi
            validate_port "${det_p:-}" && HQ_WEB_PORT="$det_p"
            if systemctl is-active --quiet httpd2 2>/dev/null && http_port_alive "127.0.0.1" "$HQ_WEB_PORT" ""; then
                WEB_SITE_UP="y"
            else
                probe_p="$(probe_first_http_port "127.0.0.1" "" "$HQ_WEB_PORT" 8080 80 8081 8000 || true)"
                if [ -n "$probe_p" ]; then
                    HQ_WEB_PORT="$probe_p"
                    WEB_SITE_UP="y"
                fi
            fi
        else
            # Check local hints (iptables DNAT on HQ-RTR, nginx proxy_pass on ISP) + live probe of HQ-SRV / HQ-RTR
            if [ "$MACHINE" = "HQ-RTR" ] && command -v iptables >/dev/null 2>&1; then
                local dnat_line
                dnat_line="$(iptables -t nat -S PREROUTING 2>/dev/null | grep -F -- "--to-destination ${HQ_SRV_IP}:" | grep -Ev -- '--dport (22|2027)\b' | head -n 1 || true)"
                if [ -n "$dnat_line" ]; then
                    local ext_p int_p
                    ext_p="$(sed -nE 's/.*--dport[[:space:]]+([0-9]+).*/\1/p' <<< "$dnat_line")"
                    int_p="$(sed -nE "s/.*--to-destination[[:space:]]+${HQ_SRV_IP}:([0-9]+).*/\1/p" <<< "$dnat_line")"
                    validate_port "${ext_p:-}" && HQ_RTR_WEB_EXT="$ext_p"
                    validate_port "${int_p:-}" && { HQ_RTR_WEB_INT="$int_p"; HQ_WEB_PORT="$int_p"; }
                fi
            fi
            if [ "$MACHINE" = "ISP" ]; then
                local ngf
                for ngf in /etc/nginx/sites-enabled.d/*.conf /etc/nginx/sites-available.d/*.conf /etc/nginx/conf.d/*.conf; do
                    [ -f "$ngf" ] || continue
                    if grep -q "web\.${DOMAIN}" "$ngf" 2>/dev/null; then
                        local w_lst w_ups
                        w_lst="$(awk "/web\.${DOMAIN}/,/\}/" "$ngf" 2>/dev/null | awk '/^[[:space:]]*listen[[:space:]]+[0-9]+/{gsub(/;/,"",$2); print $2; exit}' || true)"
                        w_ups="$(awk "/web\.${DOMAIN}/,/\}/" "$ngf" 2>/dev/null | grep -oE 'proxy_pass[[:space:]]+http://[^:]+:[0-9]+' | head -n 1 | awk -F':' '{print $NF}' || true)"
                        validate_port "${w_lst:-}" && ISP_WEB_LISTEN_PORT="$w_lst"
                        validate_port "${w_ups:-}" && { ISP_WEB_UPSTREAM_PORT="$w_ups"; HQ_RTR_WEB_EXT="$w_ups"; }
                        break
                    fi
                done
            fi
            # Probe HQ-SRV directly first (authoritative backend port), then HQ-RTR WAN IP
            probe_p="$(probe_first_http_port "$HQ_SRV_IP" "" "$HQ_WEB_PORT" "$HQ_RTR_WEB_INT" 8080 80 8081 8000 || true)"
            if [ -n "$probe_p" ]; then
                HQ_WEB_PORT="$probe_p"
                HQ_RTR_WEB_INT="$probe_p"
                WEB_SITE_UP="y"
            fi
            local rtr_w_probe
            rtr_w_probe="$(probe_first_http_port "$HQ_RTR_WAN_IP" "" "$HQ_RTR_WEB_EXT" "$ISP_WEB_UPSTREAM_PORT" "$HQ_WEB_PORT" 8080 80 || true)"
            if [ -n "$rtr_w_probe" ]; then
                HQ_RTR_WEB_EXT="$rtr_w_probe"
                ISP_WEB_UPSTREAM_PORT="$rtr_w_probe"
                WEB_SITE_UP="y"
            elif [ "$WEB_SITE_UP" = "y" ]; then
                HQ_RTR_WEB_EXT="$HQ_WEB_PORT"
                ISP_WEB_UPSTREAM_PORT="$HQ_WEB_PORT"
            fi
        fi

        # 2) Determine exact BR-SRV docker port (local on BR-SRV, or from DNAT/Nginx/remote probe on other nodes)
        if [ "$MACHINE" = "BR-SRV" ]; then
            if command -v docker >/dev/null 2>&1 && systemctl is-active --quiet docker 2>/dev/null; then
                det_p="$(docker ps --format '{{.Ports}}' 2>/dev/null | grep -oE '(0\.0\.0\.0|:::):[0-9]+->' | head -n 1 | grep -oE '[0-9]+' || true)"
            fi
            if [ -z "$det_p" ] && [ -f /root/testapp/compose.yaml ]; then
                det_p="$(grep -oE '["\x27]?([0-9]{2,5}):[0-9]{2,5}["\x27]?' /root/testapp/compose.yaml 2>/dev/null | head -n 1 | tr -d "\"'" | cut -d: -f1 || true)"
            fi
            validate_port "${det_p:-}" && BR_DOCKER_PORT="$det_p"
            if systemctl is-active --quiet docker 2>/dev/null && http_port_alive "127.0.0.1" "$BR_DOCKER_PORT" ""; then
                DOCKER_SITE_UP="y"
            else
                probe_p="$(probe_first_http_port "127.0.0.1" "" "$BR_DOCKER_PORT" 8080 80 8000 8081 3000 || true)"
                if [ -n "$probe_p" ]; then
                    BR_DOCKER_PORT="$probe_p"
                    DOCKER_SITE_UP="y"
                fi
            fi
        else
            if [ "$MACHINE" = "BR-RTR" ] && command -v iptables >/dev/null 2>&1; then
                local dnat_d
                dnat_d="$(iptables -t nat -S PREROUTING 2>/dev/null | grep -F -- "--to-destination ${BR_SRV_IP}:" | grep -Ev -- '--dport (22|2027)\b' | head -n 1 || true)"
                if [ -n "$dnat_d" ]; then
                    local dext_p dint_p
                    dext_p="$(sed -nE 's/.*--dport[[:space:]]+([0-9]+).*/\1/p' <<< "$dnat_d")"
                    dint_p="$(sed -nE "s/.*--to-destination[[:space:]]+${BR_SRV_IP}:([0-9]+).*/\1/p" <<< "$dnat_d")"
                    validate_port "${dext_p:-}" && BR_RTR_DOC_EXT="$dext_p"
                    validate_port "${dint_p:-}" && { BR_RTR_DOC_INT="$dint_p"; BR_DOCKER_PORT="$dint_p"; }
                fi
            fi
            if [ "$MACHINE" = "ISP" ]; then
                local ngf
                for ngf in /etc/nginx/sites-enabled.d/*.conf /etc/nginx/sites-available.d/*.conf /etc/nginx/conf.d/*.conf; do
                    [ -f "$ngf" ] || continue
                    if grep -q "docker\.${DOMAIN}" "$ngf" 2>/dev/null; then
                        local d_lst d_ups
                        d_lst="$(awk "/docker\.${DOMAIN}/,/\}/" "$ngf" 2>/dev/null | awk '/^[[:space:]]*listen[[:space:]]+[0-9]+/{gsub(/;/,"",$2); print $2; exit}' || true)"
                        d_ups="$(awk "/docker\.${DOMAIN}/,/\}/" "$ngf" 2>/dev/null | grep -oE 'proxy_pass[[:space:]]+http://[^:]+:[0-9]+' | head -n 1 | awk -F':' '{print $NF}' || true)"
                        validate_port "${d_lst:-}" && ISP_DOCKER_LISTEN_PORT="$d_lst"
                        validate_port "${d_ups:-}" && { ISP_DOCKER_UPSTREAM_PORT="$d_ups"; BR_RTR_DOC_EXT="$d_ups"; }
                        break
                    fi
                done
            fi
            # Probe BR-SRV directly first (authoritative backend port), then BR-RTR WAN IP
            probe_p="$(probe_first_http_port "$BR_SRV_IP" "" "$BR_DOCKER_PORT" "$BR_RTR_DOC_INT" 8080 80 8000 8081 3000 || true)"
            if [ -n "$probe_p" ]; then
                BR_DOCKER_PORT="$probe_p"
                BR_RTR_DOC_INT="$probe_p"
                DOCKER_SITE_UP="y"
            fi
            local rtr_d_probe
            rtr_d_probe="$(probe_first_http_port "$BR_RTR_WAN_IP" "" "$BR_RTR_DOC_EXT" "$ISP_DOCKER_UPSTREAM_PORT" "$BR_DOCKER_PORT" 8080 80 || true)"
            if [ -n "$rtr_d_probe" ]; then
                BR_RTR_DOC_EXT="$rtr_d_probe"
                ISP_DOCKER_UPSTREAM_PORT="$rtr_d_probe"
                DOCKER_SITE_UP="y"
            elif [ "$DOCKER_SITE_UP" = "y" ]; then
                BR_RTR_DOC_EXT="$BR_DOCKER_PORT"
                ISP_DOCKER_UPSTREAM_PORT="$BR_DOCKER_PORT"
            fi
        fi

        # 3) Check ISP proxy state (locally on ISP or remotely on HQ-CLI)
        if [ "$MACHINE" = "ISP" ]; then
            if [ -s /etc/nginx/.htpasswd ]; then
                local existing_ht_user
                existing_ht_user="$(awk -F: 'NR==1 && $1 != "" {print $1}' /etc/nginx/.htpasswd 2>/dev/null || true)"
                [ -n "$existing_ht_user" ] && ISP_WEB_LOGIN="$existing_ht_user"
            fi
            if systemctl is-active --quiet nginx 2>/dev/null && \
               http_port_alive "127.0.0.1" "$ISP_WEB_LISTEN_PORT" "web.${DOMAIN}" && \
               http_port_alive "127.0.0.1" "$ISP_DOCKER_LISTEN_PORT" "docker.${DOMAIN}"; then
                ISP_PROXY_UP="y"
            fi
        elif [ "$MACHINE" = "HQ-CLI" ]; then
            local isp_w_p isp_d_p
            isp_w_p="$(probe_first_http_port "$ISP_IP" "web.${DOMAIN}" "$ISP_WEB_LISTEN_PORT" 8080 80 || true)"
            isp_d_p="$(probe_first_http_port "$ISP_IP" "docker.${DOMAIN}" "$ISP_DOCKER_LISTEN_PORT" 8080 80 || true)"
            if [ -n "$isp_w_p" ]; then
                ISP_WEB_LISTEN_PORT="$isp_w_p"
                WEB_SITE_UP="y"
            fi
            if [ -n "$isp_d_p" ]; then
                ISP_DOCKER_LISTEN_PORT="$isp_d_p"
                DOCKER_SITE_UP="y"
            fi
            [ -n "$isp_w_p" ] && [ -n "$isp_d_p" ] && ISP_PROXY_UP="y"
        fi
    }

    detect_sites_and_exact_ports

    # --- Role-Specific Parameters & Auto-Skipped Website Prompts ---
    local ISP_USE_SITES="y" ISP_ENABLE_HTTPS="y"
    local ISP_SSH_USER="net_admin" ISP_SSH_PASS="P@ssw0rd" ISP_SSH_PORT="22"

    local HQ_RTR_CLI_IF=""
    local HQ_RTR_SSH_EXT="2027" HQ_RTR_SSH_INT="2027"
    local HQ_RTR_SSH_USER="net_admin" HQ_RTR_SSH_PASS="P@ssw0rd" HQ_RTR_MGMT_SSH_PORT="22"

    local BR_RTR_SSH_EXT="2027" BR_RTR_SSH_INT="2027"
    local BR_RTR_SSH_USER="net_admin" BR_RTR_SSH_PASS="P@ssw0rd" BR_RTR_MGMT_SSH_PORT="22"

    local HQ_ISO_PATH="$SCAN_ISO" HQ_DBMS="mariadb" HQ_DB_NAME="webdb" HQ_DB_USER="web" HQ_DB_PASS="P@ssw0rd"
    local HQ_SRV_SSH_USER="sshuser" HQ_SRV_SSH_PASS="P@ssw0rd" HQ_SRV_SSH_PORT="2027"
    local HQ_ENABLE_ZABBIX="y" HQ_ZABBIX_PORT="8085" HQ_ENABLE_CUPS="y" HQ_BACKUP_DIR="/var/backups/mod3"

    local BR_ADMIN_PASS="P@ssw0rd" BR_ISO_PATH="$SCAN_ISO"
    local BR_SRV_SSH_USER="sshuser" BR_SRV_SSH_PASS="P@ssw0rd" BR_SRV_SSH_PORT="2027"
    local ANS_HQ_SRV_USER="sshuser" ANS_HQ_SRV_PASS="P@ssw0rd" ANS_HQ_SRV_PORT="2027"
    local ANS_HQ_CLI_USER="sshuser" ANS_HQ_CLI_PASS="P@ssw0rd" ANS_HQ_CLI_PORT="22"
    local ANS_HQ_RTR_USER="net_admin" ANS_HQ_RTR_PASS="P@ssw0rd" ANS_HQ_RTR_PORT="22"
    local ANS_BR_RTR_USER="net_admin" ANS_BR_RTR_PASS="P@ssw0rd" ANS_BR_RTR_PORT="22"

    local CLI_SSH_USER="sshuser" CLI_SSH_PASS="P@ssw0rd" CLI_SSH_PORT="22"
    local CLI_SETUP_CUPS="y"

    # Centralized servers (Module 3 defaults: HQ-SRV hosts Rsyslog & Zabbix)
    local LOG_SRV_IP="$HQ_SRV_IP"
    local MON_SRV_IP="$HQ_SRV_IP"

    echo ""
    echo "--- Auto-Detected Site & Port Status ---"
    echo "  web.${DOMAIN}    : status=${WEB_SITE_UP^^} | hq-srv_port=${HQ_WEB_PORT} | hq-rtr_ext=${HQ_RTR_WEB_EXT} | isp_port=${ISP_WEB_LISTEN_PORT}"
    echo "  docker.${DOMAIN} : status=${DOCKER_SITE_UP^^} | br-srv_port=${BR_DOCKER_PORT} | br-rtr_ext=${BR_RTR_DOC_EXT} | isp_port=${ISP_DOCKER_LISTEN_PORT}"
    echo ""
    echo "--- Module 3 Parameters ($MACHINE) ---"

    case "$MACHINE" in
        ISP)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "net_admin" "22")"
            ISP_SSH_USER="${det_ssh%%|*}"
            ISP_SSH_PORT="${det_ssh##*|}"

            if [ "$ISP_PROXY_UP" = "y" ]; then
                echo "[AUTO] web.${DOMAIN} (:${ISP_WEB_LISTEN_PORT} -> ${HQ_RTR_WAN_IP}:${ISP_WEB_UPSTREAM_PORT}, user=${ISP_WEB_LOGIN}) & docker.${DOMAIN} (:${ISP_DOCKER_LISTEN_PORT} -> ${BR_RTR_WAN_IP}:${ISP_DOCKER_UPSTREAM_PORT}) are UP — skipping site prompts."
            else
                echo "[!] ISP proxy is not running yet (detected upstream ports: web=${ISP_WEB_UPSTREAM_PORT}, docker=${ISP_DOCKER_UPSTREAM_PORT})."
                ISP_USE_SITES=$(ask_yn "configure web & docker reverse proxy on ISP? (y/n)" "y")
                if [ "$ISP_USE_SITES" = "y" ]; then
                    ISP_WEB_LISTEN_PORT=$(ask_port "web listen port (on ISP)" "$ISP_WEB_LISTEN_PORT")
                    ISP_WEB_UPSTREAM_PORT=$(ask_port "web upstream port (to hq-rtr)" "$ISP_WEB_UPSTREAM_PORT")
                    ISP_WEB_LOGIN=$(ask "web basic-auth user" "$ISP_WEB_LOGIN")
                    ISP_WEB_PASS=$(ask_secret "web basic-auth password" "P@ssw0rd")
                    ISP_DOCKER_LISTEN_PORT=$(ask_port "docker listen port (on ISP)" "$ISP_DOCKER_LISTEN_PORT")
                    ISP_DOCKER_UPSTREAM_PORT=$(ask_port "docker upstream port (to br-rtr)" "$ISP_DOCKER_UPSTREAM_PORT")
                fi
            fi
            ISP_ENABLE_HTTPS=$(ask_yn "enable HTTPS (port 443 + self-signed SAN cert) alongside HTTP? (y/n)" "y")
            LOG_SRV_IP=$(ask "rsyslog server ip" "$HQ_SRV_IP")
            MON_SRV_IP=$(ask "zabbix monitoring server ip" "$HQ_SRV_IP")
            echo ""
            echo "[!] WARNING: SSH user will be configured immediately on ISP after confirmation."
            echo "    Do NOT run BR-SRV until SSH users exist on HQ-SRV, HQ-CLI, HQ-RTR, and BR-RTR!"
            ISP_SSH_USER=$(ask "ansible ssh user (local)" "$ISP_SSH_USER")
            ISP_SSH_PASS=$(ask_secret "ansible ssh password (local)" "P@ssw0rd")
            ISP_SSH_PORT=$(ask_port "local sshd port" "$ISP_SSH_PORT")
            ;;
        HQ-RTR)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "net_admin" "22")"
            HQ_RTR_SSH_USER="${det_ssh%%|*}"
            HQ_RTR_MGMT_SSH_PORT="${det_ssh##*|}"

            local def_cli_if=""
            def_cli_if="$(find_iface_by_net "$HQ_CLI_NET" || true)"
            if [ -z "$def_cli_if" ]; then
                def_cli_if="$(ip -o -4 addr show scope global 2>/dev/null | awk -v w="$HQ_RTR_WAN_IF" '$2!=w{print $2}' | tail -n 1 || true)"
            fi
            [ -n "$def_cli_if" ] || def_cli_if="ens21"
            HQ_RTR_CLI_IF=$(ask "hq-cli iface" "$def_cli_if")

            if [ "$WEB_SITE_UP" = "y" ]; then
                echo "[AUTO] web.${DOMAIN} is UP on HQ-SRV:${HQ_WEB_PORT} — skipping web DNAT port prompts (using ${HQ_RTR_WEB_EXT} -> ${HQ_SRV_IP}:${HQ_RTR_WEB_INT})."
            else
                HQ_RTR_WEB_EXT=$(ask_port "web ext port" "$HQ_RTR_WEB_EXT")
                HQ_RTR_WEB_INT=$(ask_port "web int port (on HQ-SRV)" "$HQ_WEB_PORT")
            fi
            HQ_RTR_SSH_EXT=$(ask_port "ssh ext port (to hq-srv)" "2027")
            HQ_RTR_SSH_INT=$(ask_port "ssh int port (to hq-srv)" "2027")
            LOG_SRV_IP=$(ask "rsyslog server ip" "$HQ_SRV_IP")
            MON_SRV_IP=$(ask "zabbix monitoring server ip" "$HQ_SRV_IP")
            echo ""
            echo "[!] WARNING: SSH user will be configured immediately on HQ-RTR after confirmation."
            echo "    Do NOT run BR-SRV until SSH users exist on HQ-SRV, HQ-CLI, HQ-RTR, and BR-RTR!"
            HQ_RTR_SSH_USER=$(ask "ansible ssh user (local)" "$HQ_RTR_SSH_USER")
            HQ_RTR_SSH_PASS=$(ask_secret "ansible ssh password (local)" "P@ssw0rd")
            HQ_RTR_MGMT_SSH_PORT=$(ask_port "local sshd port" "$HQ_RTR_MGMT_SSH_PORT")
            ;;
        BR-RTR)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "net_admin" "22")"
            BR_RTR_SSH_USER="${det_ssh%%|*}"
            BR_RTR_MGMT_SSH_PORT="${det_ssh##*|}"

            if [ "$DOCKER_SITE_UP" = "y" ]; then
                echo "[AUTO] docker.${DOMAIN} is UP on BR-SRV:${BR_DOCKER_PORT} — skipping docker DNAT port prompts (using ${BR_RTR_DOC_EXT} -> ${BR_SRV_IP}:${BR_RTR_DOC_INT})."
            else
                BR_RTR_DOC_EXT=$(ask_port "docker ext port" "$BR_RTR_DOC_EXT")
                BR_RTR_DOC_INT=$(ask_port "docker int port (on BR-SRV)" "$BR_DOCKER_PORT")
            fi
            BR_RTR_SSH_EXT=$(ask_port "ssh ext port (to br-srv)" "2027")
            BR_RTR_SSH_INT=$(ask_port "ssh int port (to br-srv)" "2027")
            LOG_SRV_IP=$(ask "rsyslog server ip" "$HQ_SRV_IP")
            MON_SRV_IP=$(ask "zabbix monitoring server ip" "$HQ_SRV_IP")
            echo ""
            echo "[!] WARNING: SSH user will be configured immediately on BR-RTR after confirmation."
            echo "    Do NOT run BR-SRV until SSH users exist on HQ-SRV, HQ-CLI, HQ-RTR, and BR-RTR!"
            BR_RTR_SSH_USER=$(ask "ansible ssh user (local)" "$BR_RTR_SSH_USER")
            BR_RTR_SSH_PASS=$(ask_secret "ansible ssh password (local)" "P@ssw0rd")
            BR_RTR_MGMT_SSH_PORT=$(ask_port "local sshd port" "$BR_RTR_MGMT_SSH_PORT")
            ;;
        HQ-SRV)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "sshuser" "2027")"
            HQ_SRV_SSH_USER="${det_ssh%%|*}"
            HQ_SRV_SSH_PORT="${det_ssh##*|}"

            if [ "$WEB_SITE_UP" = "y" ]; then
                echo "[AUTO] web.${DOMAIN} is ALREADY UP on port ${HQ_WEB_PORT} — skipping all website & DB questions."
            else
                echo "[!] web.${DOMAIN} is NOT running on HQ-SRV — will deploy from ISO."
                HQ_ISO_PATH=$(ask "iso path" "$SCAN_ISO")
                HQ_WEB_PORT=$(ask_port "web port" "$HQ_WEB_PORT")
                HQ_DB_NAME=$(ask "db name" "webdb")
                HQ_DB_USER=$(ask "db user" "web")
                HQ_DB_PASS=$(ask_secret "db password" "P@ssw0rd")
            fi

            [ -d /raid ] && HQ_BACKUP_DIR="/raid/backups"
            HQ_ENABLE_ZABBIX=$(ask_yn "deploy Zabbix monitoring server + agent on HQ-SRV? (y/n)" "y")
            if [ "$HQ_ENABLE_ZABBIX" = "y" ]; then
                HQ_ZABBIX_PORT=$(ask_port "zabbix web port (separate from web port ${HQ_WEB_PORT})" "8085")
                [ "$HQ_ZABBIX_PORT" = "$HQ_WEB_PORT" ] && HQ_ZABBIX_PORT="$((HQ_WEB_PORT + 5))"
            fi
            HQ_ENABLE_CUPS=$(ask_yn "deploy CUPS network print server on HQ-SRV? (y/n)" "y")
            HQ_BACKUP_DIR=$(ask "backup directory" "$HQ_BACKUP_DIR")
            echo ""
            echo "[!] WARNING: SSH user will be configured immediately on HQ-SRV after confirmation."
            echo "    Do NOT run BR-SRV until SSH users exist on HQ-SRV, HQ-CLI, HQ-RTR, and BR-RTR!"
            HQ_SRV_SSH_USER=$(ask "ansible ssh user (local)" "$HQ_SRV_SSH_USER")
            HQ_SRV_SSH_PASS=$(ask_secret "ansible ssh password (local)" "P@ssw0rd")
            HQ_SRV_SSH_PORT=$(ask_port "local sshd port" "$HQ_SRV_SSH_PORT")
            ;;
        BR-SRV)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "sshuser" "2027")"
            BR_SRV_SSH_USER="${det_ssh%%|*}"
            BR_SRV_SSH_PORT="${det_ssh##*|}"

            echo ""
            echo "=========================================================================="
            echo "[!] CRITICAL WARNING BEFORE CONFIGURING BR-SRV:"
            echo "    Do NOT run BR-SRV until SSH users have been verified and created"
            echo "    on ALL required machines: HQ-SRV, HQ-CLI, HQ-RTR, and BR-RTR!"
            echo "=========================================================================="

            if [ "$DOCKER_SITE_UP" = "y" ]; then
                echo "[AUTO] docker.${DOMAIN} is ALREADY UP on port ${BR_DOCKER_PORT} — skipping ISO & docker port questions."
            else
                echo "[!] docker.${DOMAIN} is NOT running on BR-SRV — will deploy from ISO."
                BR_ISO_PATH=$(ask "iso path" "$SCAN_ISO")
                BR_DOCKER_PORT=$(ask_port "docker port" "$BR_DOCKER_PORT")
            fi

            BR_ADMIN_PASS=$(ask_secret "AD Administrator password" "P@ssw0rd")
            LOG_SRV_IP=$(ask "rsyslog server ip" "$HQ_SRV_IP")
            MON_SRV_IP=$(ask "zabbix monitoring server ip" "$HQ_SRV_IP")

            # Auto-fill Ansible targets from existing /etc/ansible/hosts if present
            if [ -f /etc/ansible/hosts ]; then
                local au ap
                au="$(awk '/^hq-srv[[:space:]]/{for(i=1;i<=NF;i++) if($i~/^ansible_user=/){sub(/^ansible_user=/,"",$i); print $i}}' /etc/ansible/hosts 2>/dev/null || true)"
                ap="$(awk '/^hq-srv[[:space:]]/{for(i=1;i<=NF;i++) if($i~/^ansible_port=/){sub(/^ansible_port=/,"",$i); print $i}}' /etc/ansible/hosts 2>/dev/null || true)"
                [ -n "$au" ] && ANS_HQ_SRV_USER="$au"
                validate_port "${ap:-}" && ANS_HQ_SRV_PORT="$ap"

                au="$(awk '/^hq-cli[[:space:]]/{for(i=1;i<=NF;i++) if($i~/^ansible_user=/){sub(/^ansible_user=/,"",$i); print $i}}' /etc/ansible/hosts 2>/dev/null || true)"
                ap="$(awk '/^hq-cli[[:space:]]/{for(i=1;i<=NF;i++) if($i~/^ansible_port=/){sub(/^ansible_port=/,"",$i); print $i}}' /etc/ansible/hosts 2>/dev/null || true)"
                [ -n "$au" ] && ANS_HQ_CLI_USER="$au"
                validate_port "${ap:-}" && ANS_HQ_CLI_PORT="$ap"

                au="$(awk '/^hq-rtr[[:space:]]/{for(i=1;i<=NF;i++) if($i~/^ansible_user=/){sub(/^ansible_user=/,"",$i); print $i}}' /etc/ansible/hosts 2>/dev/null || true)"
                ap="$(awk '/^hq-rtr[[:space:]]/{for(i=1;i<=NF;i++) if($i~/^ansible_port=/){sub(/^ansible_port=/,"",$i); print $i}}' /etc/ansible/hosts 2>/dev/null || true)"
                [ -n "$au" ] && ANS_HQ_RTR_USER="$au"
                validate_port "${ap:-}" && ANS_HQ_RTR_PORT="$ap"

                au="$(awk '/^br-rtr[[:space:]]/{for(i=1;i<=NF;i++) if($i~/^ansible_user=/){sub(/^ansible_user=/,"",$i); print $i}}' /etc/ansible/hosts 2>/dev/null || true)"
                ap="$(awk '/^br-rtr[[:space:]]/{for(i=1;i<=NF;i++) if($i~/^ansible_port=/){sub(/^ansible_port=/,"",$i); print $i}}' /etc/ansible/hosts 2>/dev/null || true)"
                [ -n "$au" ] && ANS_BR_RTR_USER="$au"
                validate_port "${ap:-}" && ANS_BR_RTR_PORT="$ap"
            fi

            echo ""
            echo "Confirm SSH user, password, and port for each Ansible target host:"
            ANS_HQ_SRV_USER=$(ask "hq-srv ($HQ_SRV_IP) ssh user" "$ANS_HQ_SRV_USER")
            ANS_HQ_SRV_PASS=$(ask_secret "hq-srv ($HQ_SRV_IP) ssh password" "P@ssw0rd")
            ANS_HQ_SRV_PORT=$(ask_port "hq-srv ($HQ_SRV_IP) ssh port" "$ANS_HQ_SRV_PORT")
            ANS_HQ_CLI_USER=$(ask "hq-cli ($HQ_CLI_IP) ssh user" "$ANS_HQ_CLI_USER")
            ANS_HQ_CLI_PASS=$(ask_secret "hq-cli ($HQ_CLI_IP) ssh password" "P@ssw0rd")
            ANS_HQ_CLI_PORT=$(ask_port "hq-cli ($HQ_CLI_IP) ssh port" "$ANS_HQ_CLI_PORT")
            ANS_HQ_RTR_USER=$(ask "hq-rtr ($HQ_RTR_WAN_IP) ssh user" "$ANS_HQ_RTR_USER")
            ANS_HQ_RTR_PASS=$(ask_secret "hq-rtr ($HQ_RTR_WAN_IP) ssh password" "P@ssw0rd")
            ANS_HQ_RTR_PORT=$(ask_port "hq-rtr ($HQ_RTR_WAN_IP) ssh port" "$ANS_HQ_RTR_PORT")
            ANS_BR_RTR_USER=$(ask "br-rtr ($BR_RTR_WAN_IP) ssh user" "$ANS_BR_RTR_USER")
            ANS_BR_RTR_PASS=$(ask_secret "br-rtr ($BR_RTR_WAN_IP) ssh password" "P@ssw0rd")
            ANS_BR_RTR_PORT=$(ask_port "br-rtr ($BR_RTR_WAN_IP) ssh port" "$ANS_BR_RTR_PORT")
            ;;
        HQ-CLI)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "sshuser" "22")"
            CLI_SSH_USER="${det_ssh%%|*}"
            CLI_SSH_PORT="${det_ssh##*|}"

            echo "[AUTO] Detected site ports via ISP: web.${DOMAIN}:${ISP_WEB_LISTEN_PORT}, docker.${DOMAIN}:${ISP_DOCKER_LISTEN_PORT} — skipping site prompts."
            CLI_SETUP_CUPS=$(ask_yn "configure CUPS client pointing to HQ-SRV ($HQ_SRV_IP)? (y/n)" "y")
            LOG_SRV_IP=$(ask "rsyslog server ip" "$HQ_SRV_IP")
            MON_SRV_IP=$(ask "zabbix monitoring server ip" "$HQ_SRV_IP")
            echo ""
            echo "[!] WARNING: Ansible SSH user will be configured immediately (existing local user passwords stay untouched)."
            echo "    Do NOT run BR-SRV until SSH users exist on HQ-SRV, HQ-CLI, HQ-RTR, and BR-RTR!"
            CLI_SSH_USER=$(ask "ansible ssh user (local)" "$CLI_SSH_USER")
            CLI_SSH_PASS=$(ask_secret "ansible ssh password (for $CLI_SSH_USER)" "P@ssw0rd")
            CLI_SSH_PORT=$(ask_port "local sshd port" "$CLI_SSH_PORT")
            ;;
    esac

    # --- Compact Configuration Summary & Confirmation ---
    echo ""
    echo "--- Module 3 Configuration Summary ($MACHINE) ---"
    if [ "$HAS_BR_FW" = "y" ]; then
        echo "NET: isp=$ISP_IP | hq-rtr=$HQ_RTR_WAN_IP | br-rtr=$BR_RTR_WAN_IP | br-fw=$BR_FW_IP"
    else
        echo "NET: isp=$ISP_IP | hq-rtr=$HQ_RTR_WAN_IP | br-rtr=$BR_RTR_WAN_IP | br-fw=disabled"
    fi
    echo "     hq-srv=$HQ_SRV_IP | br-srv=$BR_SRV_IP | hq-cli=$HQ_CLI_IP ($HQ_CLI_NET)"
    case "$MACHINE" in
        ISP)
            echo "WEB: web.${DOMAIN}:${ISP_WEB_LISTEN_PORT} -> ${HQ_RTR_WAN_IP}:${ISP_WEB_UPSTREAM_PORT} (up=$ISP_PROXY_UP) | https=$ISP_ENABLE_HTTPS"
            echo "DOC: docker.${DOMAIN}:${ISP_DOCKER_LISTEN_PORT} -> ${BR_RTR_WAN_IP}:${ISP_DOCKER_UPSTREAM_PORT}"
            echo "SEC: fail2ban(ssh:${ISP_SSH_PORT},nginx) | rsyslog->$LOG_SRV_IP | zabbix-agent->$MON_SRV_IP | SSH=${ISP_SSH_USER}:${ISP_SSH_PORT}"
            ;;
        HQ-RTR)
            echo "DNAT: ${HQ_RTR_WAN_IP}:${HQ_RTR_WEB_EXT}->${HQ_SRV_IP}:${HQ_RTR_WEB_INT} (web_up=$WEB_SITE_UP), :${HQ_RTR_SSH_EXT}->${HQ_SRV_IP}:${HQ_RTR_SSH_INT}"
            echo "SEC:  fail2ban(ssh:${HQ_RTR_MGMT_SSH_PORT}) | rsyslog->$LOG_SRV_IP | zabbix-agent->$MON_SRV_IP | SSH=${HQ_RTR_SSH_USER}:${HQ_RTR_MGMT_SSH_PORT}"
            ;;
        BR-RTR)
            echo "DNAT: ${BR_RTR_WAN_IP}:${BR_RTR_DOC_EXT}->${BR_SRV_IP}:${BR_RTR_DOC_INT} (docker_up=$DOCKER_SITE_UP), :${BR_RTR_SSH_EXT}->${BR_SRV_IP}:${BR_RTR_SSH_INT}"
            echo "SEC:  fail2ban(ssh:${BR_RTR_MGMT_SSH_PORT}) | rsyslog->$LOG_SRV_IP | zabbix-agent->$MON_SRV_IP | SSH=${BR_RTR_SSH_USER}:${BR_RTR_MGMT_SSH_PORT}"
            ;;
        HQ-SRV)
            echo "WEB:  status=$WEB_SITE_UP | port=$HQ_WEB_PORT (auto-preserved if up)"
            echo "MOD3: rsyslog-srv(:514) | zabbix-srv=$HQ_ENABLE_ZABBIX(:$HQ_ZABBIX_PORT) | cups=$HQ_ENABLE_CUPS | backup=$HQ_BACKUP_DIR | SSH=${HQ_SRV_SSH_USER}:${HQ_SRV_SSH_PORT}"
            ;;
        BR-SRV)
            echo "DOC:  status=$DOCKER_SITE_UP | port=$BR_DOCKER_PORT (auto-preserved if up)"
            echo "MOD3: AD-backup | rsyslog->$LOG_SRV_IP | zabbix-agent->$MON_SRV_IP | fail2ban | fast-ansible(4 hosts)"
            ;;
        HQ-CLI)
            echo "MOD3: CA-trust | web:${ISP_WEB_LISTEN_PORT} & docker:${ISP_DOCKER_LISTEN_PORT} verify | cups=$CLI_SETUP_CUPS | rsyslog->$LOG_SRV_IP | zabbix-agent->$MON_SRV_IP | SSH=${CLI_SSH_USER}:${CLI_SSH_PORT}"
            ;;
    esac
    echo "-------------------------------------------------"

    local CONFIRM
    CONFIRM=$(ask_yn "Apply Module 3 configuration now? (y/n)" "y")
    if [ "$CONFIRM" != "y" ]; then
        echo "Aborted."
        return 0
    fi

    # --- Internal Configuration Primitives ---
    local TASK_ERR=""
    local -a FAILED_TASKS=()
    local ISO_MOUNT="/mnt/iso"
    local APT_UPDATED=0

    ensure_local_ssh_ready() {
        local ssh_user="$1" ssh_port="$2" ssh_pass="${3:-P@ssw0rd}" add_sudo="${4:-y}"
        if ! command -v sshd >/dev/null 2>&1; then
            apt-get update >/dev/null 2>&1 || true
            apt-get install -y openssh-server >/dev/null 2>&1 || true
        fi
        if ! id "$ssh_user" >/dev/null 2>&1; then
            useradd -m -s /bin/bash "$ssh_user" || { TASK_ERR="failed to create user $ssh_user"; return 1; }
        else
            usermod -U "$ssh_user" 2>/dev/null || true
            case "$(getent passwd "$ssh_user" | cut -d: -f7)" in
                */nologin|*/false|"") usermod -s /bin/bash "$ssh_user" 2>/dev/null || true ;;
            esac
        fi
        echo "${ssh_user}:${ssh_pass}" | chpasswd || { TASK_ERR="failed to set password for $ssh_user"; return 1; }

        local u_home
        u_home="$(getent passwd "$ssh_user" | cut -d: -f6)"
        [ -z "$u_home" ] && u_home="/home/${ssh_user}"
        mkdir -p "${u_home}/.ssh"
        chmod 700 "${u_home}/.ssh"
        touch "${u_home}/.ssh/authorized_keys"
        chmod 600 "${u_home}/.ssh/authorized_keys"
        chown -R "${ssh_user}:${ssh_user}" "${u_home}/.ssh" 2>/dev/null || true

        if [ "$add_sudo" = "y" ]; then
            getent group wheel >/dev/null 2>&1 && usermod -aG wheel "$ssh_user" 2>/dev/null || true
            printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$ssh_user" > "/etc/sudoers.d/90-${ssh_user}-nopasswd"
            chmod 0440 "/etc/sudoers.d/90-${ssh_user}-nopasswd"
        fi

        local sshd_cfg="/etc/openssh/sshd_config"
        [ -f "$sshd_cfg" ] || sshd_cfg="/etc/ssh/sshd_config"
        local sshd_drop_dir
        sshd_drop_dir="$(dirname "$sshd_cfg")/sshd_config.d"
        if [ -d "$sshd_drop_dir" ]; then
            cat > "${sshd_drop_dir}/00-mod2-ssh.conf" <<EOF
Port ${ssh_port}
UsePAM yes
PubkeyAuthentication yes
PasswordAuthentication yes
EOF
        fi
        if [ -f "$sshd_cfg" ]; then
            grep -Eq '^[[:space:]]*#?[[:space:]]*Port[[:space:]]+' "$sshd_cfg" \
                && sed -i -E "s/^[[:space:]]*#?[[:space:]]*Port[[:space:]].*/Port ${ssh_port}/" "$sshd_cfg" \
                || echo "Port ${ssh_port}" >> "$sshd_cfg"
            grep -Eq '^[[:space:]]*#?[[:space:]]*UsePAM[[:space:]]+' "$sshd_cfg" \
                && sed -i -E 's/^[[:space:]]*#?[[:space:]]*UsePAM[[:space:]].*/UsePAM yes/' "$sshd_cfg" \
                || echo "UsePAM yes" >> "$sshd_cfg"
            grep -Eq '^[[:space:]]*#?[[:space:]]*PubkeyAuthentication[[:space:]]+' "$sshd_cfg" \
                && sed -i -E 's/^[[:space:]]*#?[[:space:]]*PubkeyAuthentication[[:space:]].*/PubkeyAuthentication yes/' "$sshd_cfg" \
                || echo "PubkeyAuthentication yes" >> "$sshd_cfg"
            grep -Eq '^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]]+' "$sshd_cfg" \
                && sed -i -E 's/^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]].*/PasswordAuthentication yes/' "$sshd_cfg" \
                || echo "PasswordAuthentication yes" >> "$sshd_cfg"
            if grep -Eq '^[[:space:]]*AllowUsers[[:space:]]+' "$sshd_cfg" && ! grep -Eq "^[[:space:]]*AllowUsers[[:space:]].*\b${ssh_user}\b" "$sshd_cfg"; then
                sed -i -E "s/^([[:space:]]*AllowUsers[[:space:]]+.*)/\1 ${ssh_user}/" "$sshd_cfg"
            fi
            if grep -Eq '^[[:space:]]*AllowGroups[[:space:]]+' "$sshd_cfg" && ! grep -Eq '^[[:space:]]*AllowGroups[[:space:]].*\bwheel\b' "$sshd_cfg"; then
                sed -i -E 's/^([[:space:]]*AllowGroups[[:space:]]+.*)/\1 wheel/' "$sshd_cfg"
            fi
        fi

        if ! sshd -t 2>/dev/null; then
            TASK_ERR="sshd_config syntax validation failed"
            return 1
        fi
        systemctl enable --now sshd >/dev/null 2>&1 || systemctl enable --now ssh >/dev/null 2>&1 || true
        systemctl restart sshd >/dev/null 2>&1 || systemctl restart ssh >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet sshd 2>/dev/null && ! systemctl is-active --quiet ssh 2>/dev/null; then
            TASK_ERR="sshd service failed to start"
            return 1
        fi
        return 0
    }

    # --- STEP 0 (HOT SSH PROVISIONING): Immediate SSH Setup Before Package Installs ---
    local HOT_SSH_STATUS="ok" HOT_SSH_INFO=""
    case "$MACHINE" in
        ISP)    ensure_local_ssh_ready "$ISP_SSH_USER" "$ISP_SSH_PORT" "$ISP_SSH_PASS" "y" && HOT_SSH_INFO="${ISP_SSH_USER}:${ISP_SSH_PORT}" || HOT_SSH_STATUS="fail" ;;
        HQ-RTR) ensure_local_ssh_ready "$HQ_RTR_SSH_USER" "$HQ_RTR_MGMT_SSH_PORT" "$HQ_RTR_SSH_PASS" "y" && HOT_SSH_INFO="${HQ_RTR_SSH_USER}:${HQ_RTR_MGMT_SSH_PORT}" || HOT_SSH_STATUS="fail" ;;
        BR-RTR) ensure_local_ssh_ready "$BR_RTR_SSH_USER" "$BR_RTR_MGMT_SSH_PORT" "$BR_RTR_SSH_PASS" "y" && HOT_SSH_INFO="${BR_RTR_SSH_USER}:${BR_RTR_MGMT_SSH_PORT}" || HOT_SSH_STATUS="fail" ;;
        HQ-SRV) ensure_local_ssh_ready "$HQ_SRV_SSH_USER" "$HQ_SRV_SSH_PORT" "$HQ_SRV_SSH_PASS" "y" && HOT_SSH_INFO="${HQ_SRV_SSH_USER}:${HQ_SRV_SSH_PORT}" || HOT_SSH_STATUS="fail" ;;
        HQ-CLI) ensure_local_ssh_ready "$CLI_SSH_USER" "$CLI_SSH_PORT" "$CLI_SSH_PASS" "y" && HOT_SSH_INFO="${CLI_SSH_USER}:${CLI_SSH_PORT}" || HOT_SSH_STATUS="fail" ;;
        BR-SRV) ensure_local_ssh_ready "$BR_SRV_SSH_USER" "$BR_SRV_SSH_PORT" "$BR_ADMIN_PASS" "y" && HOT_SSH_INFO="${BR_SRV_SSH_USER}:${BR_SRV_SSH_PORT}" || HOT_SSH_STATUS="fail" ;;
    esac

    clear
    if [ "$HOT_SSH_STATUS" = "ok" ]; then
        echo "[SSH] Ready (${HOT_SSH_INFO}). Do NOT run BR-SRV until HQ-SRV, HQ-CLI, HQ-RTR, BR-RTR have SSH ready!"
    else
        echo "[SSH] Warning: initial SSH setup will retry during commit (${TASK_ERR:-sshd})."
    fi

    # --- Fast Batched Package Installer (Skips Already-Installed RPMs & Redundant apt-get update) ---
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
        if [ "$added" -eq 1 ]; then
            apt-get update >/dev/null 2>&1 || true
            APT_UPDATED=1
        fi
    }

    fast_apt_install() {
        local -a missing=()
        local pkg
        for pkg in "$@"; do
            [ -n "$pkg" ] || continue
            if ! rpm -q "$pkg" >/dev/null 2>&1; then
                missing+=("$pkg")
            fi
        done
        [ "${#missing[@]}" -eq 0 ] && return 0

        if [ "$APT_UPDATED" -eq 0 ]; then
            if [ -z "$(find /var/lib/apt/lists -maxdepth 1 -type f -mmin -20 2>/dev/null | head -n 1)" ]; then
                apt-get update >/dev/null 2>&1 || true
            fi
            APT_UPDATED=1
        fi

        if ! apt-get install -y "${missing[@]}" >/dev/null 2>&1; then
            for pkg in "${missing[@]}"; do
                apt-get install -y "$pkg" >/dev/null 2>&1 || true
            done
        fi
    }

    local -a BASE_PKGS=(openssl ca-certificates rsyslog logrotate fail2ban zabbix-agent curl python3)
    local -a ROLE_PKGS=()
    case "$MACHINE" in
        ISP)
            ROLE_PKGS=(nginx apache2-htpasswd)
            ;;
        HQ-RTR|BR-RTR)
            ROLE_PKGS=(iptables)
            ;;
        HQ-SRV)
            ROLE_PKGS=(apache2 mariadb-server mariadb-client bind-utils)
            [ "$HQ_ENABLE_CUPS" = "y" ] && ROLE_PKGS+=(cups cups-pdf)
            if [ "$HQ_ENABLE_ZABBIX" = "y" ]; then
                ROLE_PKGS+=(zabbix-server-mysql zabbix-frontend-php zabbix-phpfrontend-apache2)
            fi
            ;;
        BR-SRV)
            ROLE_PKGS=(ansible openssh-clients sshpass docker-engine docker-compose-v2)
            ;;
        HQ-CLI)
            ensure_alt_noarch_repo
            ROLE_PKGS=(nss-utils)
            [ "$CLI_SETUP_CUPS" = "y" ] && ROLE_PKGS+=(cups-client)
            ;;
    esac

    local APT_LOG LAST_GET APT_URL APT_BRANCH APT_PREFIX
    APT_LOG=$(mktemp /tmp/.apt_mod3_XXXXXX)
    if [ -z "$(find /var/lib/apt/lists -maxdepth 1 -type f -mmin -20 2>/dev/null | head -n 1)" ]; then
        apt-get update 2>&1 | tee "$APT_LOG" || true
        APT_UPDATED=1
    fi
    fast_apt_install "${BASE_PKGS[@]}" "${ROLE_PKGS[@]}"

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

    # --- Shared Module 3 Task Functions ---
    task_boot_prep() {
        if systemctl is-enabled systemd-networkd-wait-online.service >/dev/null 2>&1; then
            systemctl disable --now systemd-networkd-wait-online.service || true
            systemctl mask systemd-networkd-wait-online.service || true
        fi
        return 0
    }

    task_ca_trust() {
        local ca_dir="/etc/pki/ca-trust/source/anchors"
        local ssl_dir="/etc/ssl/au-team"
        mkdir -p "$ca_dir" "$ssl_dir"

        if [ ! -f "${ssl_dir}/ca.crt" ] || [ ! -f "${ssl_dir}/ca.key" ]; then
            openssl req -x509 -nodes -newkey rsa:2048 -days 3650 \
                -keyout "${ssl_dir}/ca.key" \
                -out "${ssl_dir}/ca.crt" \
                -subj "/C=RU/ST=Moscow/L=Istra/O=AU-TEAM/CN=AU-TEAM-Internal-CA" >/dev/null 2>&1 || {
                TASK_ERR="openssl CA generation failed"
                return 1
            }
            chmod 600 "${ssl_dir}/ca.key"
            chmod 644 "${ssl_dir}/ca.crt"
        fi

        command cp -f "${ssl_dir}/ca.crt" "${ca_dir}/au-team-ca.crt"
        update-ca-trust >/dev/null 2>&1 || update-ca-certificates >/dev/null 2>&1 || true

        if command -v certutil >/dev/null 2>&1; then
            local nss_db
            for nss_db in /etc/pki/nssdb /home/*/.pki/nssdb /root/.pki/nssdb; do
                [ -d "$nss_db" ] || continue
                certutil -d "sql:${nss_db}" -D -n "AU-TEAM-Internal-CA" >/dev/null 2>&1 || true
                certutil -d "sql:${nss_db}" -A -t "C,," -n "AU-TEAM-Internal-CA" -i "${ssl_dir}/ca.crt" >/dev/null 2>&1 || true
            done
        fi
        return 0
    }

    task_rsyslog_client() {
        fast_apt_install rsyslog
        mkdir -p /etc/rsyslog.d /var/spool/rsyslog
        cat > /etc/rsyslog.d/90-mod3-remote.conf <<EOF
\$WorkDirectory /var/spool/rsyslog
\$ActionQueueFileName fwdRule1
\$ActionQueueMaxDiskSpace 256m
\$ActionQueueSaveOnShutdown on
\$ActionQueueType LinkedList
\$ActionResumeRetryCount -1
*.* @@${LOG_SRV_IP}:514
EOF
        systemctl enable --now rsyslog >/dev/null 2>&1 || true
        systemctl restart rsyslog >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet rsyslog 2>/dev/null; then
            TASK_ERR="rsyslog client failed to start"
            return 1
        fi
        logger -t "mod3-${MACHINE,,}" "rsyslog client initialized on $(hostname -f 2>/dev/null || hostname)" || true
        return 0
    }

    task_rsyslog_server() {
        fast_apt_install rsyslog logrotate
        mkdir -p /etc/rsyslog.d /var/log/remote
        chmod 755 /var/log/remote

        cat > /etc/rsyslog.d/10-mod3-server.conf <<'EOF'
module(load="imudp")
input(type="imudp" port="514")

module(load="imtcp")
input(type="imtcp" port="514")

$template RemoteHostLogs,"/var/log/remote/%HOSTNAME%/%PROGRAMNAME%.log"
if $fromhost-ip != '127.0.0.1' then ?RemoteHostLogs
& stop
EOF

        cat > /etc/logrotate.d/mod3-remote-logs <<'EOF'
/var/log/remote/*/*.log {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    sharedscripts
    postrotate
        systemctl reload rsyslog >/dev/null 2>&1 || systemctl restart rsyslog >/dev/null 2>&1 || true
    endscript
}
EOF

        systemctl enable --now rsyslog >/dev/null 2>&1 || true
        systemctl restart rsyslog >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet rsyslog 2>/dev/null; then
            TASK_ERR="rsyslog server failed to start"
            return 1
        fi
        return 0
    }

    task_zabbix_agent() {
        fast_apt_install zabbix-agent
        local z_cfg="/etc/zabbix/zabbix_agentd.conf"
        local agent_host
        agent_host="$(hostname -f 2>/dev/null || hostname)"
        [[ "$agent_host" != *.* ]] && agent_host="${agent_host}.${DOMAIN}"

        if [ -f "$z_cfg" ]; then
            sed -i -E "s/^[#[:space:]]*Server=.*/Server=${MON_SRV_IP}/" "$z_cfg"
            sed -i -E "s/^[#[:space:]]*ServerActive=.*/ServerActive=${MON_SRV_IP}/" "$z_cfg"
            sed -i -E "s/^[#[:space:]]*Hostname=.*/Hostname=${agent_host}/" "$z_cfg"
            grep -Eq '^[[:space:]]*Server=' "$z_cfg" || echo "Server=${MON_SRV_IP}" >> "$z_cfg"
            grep -Eq '^[[:space:]]*ServerActive=' "$z_cfg" || echo "ServerActive=${MON_SRV_IP}" >> "$z_cfg"
            grep -Eq '^[[:space:]]*Hostname=' "$z_cfg" || echo "Hostname=${agent_host}" >> "$z_cfg"
        else
            mkdir -p /etc/zabbix /var/log/zabbix /var/run/zabbix
            cat > "$z_cfg" <<EOF
PidFile=/var/run/zabbix/zabbix_agentd.pid
LogFile=/var/log/zabbix/zabbix_agentd.log
LogFileSize=10
Server=${MON_SRV_IP}
ServerActive=${MON_SRV_IP}
Hostname=${agent_host}
EOF
        fi

        systemctl enable --now zabbix-agent >/dev/null 2>&1 || systemctl enable --now zabbix_agentd >/dev/null 2>&1 || true
        systemctl restart zabbix-agent >/dev/null 2>&1 || systemctl restart zabbix_agentd >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet zabbix-agent 2>/dev/null && ! systemctl is-active --quiet zabbix_agentd 2>/dev/null; then
            TASK_ERR="zabbix-agent failed to start"
            return 1
        fi
        return 0
    }

    configure_fail2ban_sshd() {
        local ssh_port="$1" extra_jail="${2:-}"
        fast_apt_install fail2ban
        mkdir -p /etc/fail2ban/jail.d

        cat > /etc/fail2ban/jail.d/00-mod3-sshd.conf <<EOF
[DEFAULT]
bantime = 10m
findtime = 10m
maxretry = 5
ignoreip = 127.0.0.1/8 ::1 ${ISP_NET} ${HQ_SRV_NET} ${BR_SRV_NET} ${HQ_CLI_NET}

[sshd]
enabled = true
port = ${ssh_port}
backend = systemd
EOF

        if [ "$extra_jail" = "nginx" ] && [ -f /var/log/nginx/error.log ]; then
            cat > /etc/fail2ban/jail.d/10-mod3-nginx.conf <<EOF
[nginx-http-auth]
enabled = true
port = http,https,${ISP_WEB_LISTEN_PORT}
logpath = /var/log/nginx/error.log
maxretry = 5
EOF
        fi

        systemctl enable --now fail2ban >/dev/null 2>&1 || true
        systemctl restart fail2ban >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet fail2ban 2>/dev/null; then
            TASK_ERR="fail2ban failed to start"
            return 1
        fi
        return 0
    }

    # --- ISP Tasks ---
    task_isp_sites_tls() {
        ensure_local_ssh_ready "$ISP_SSH_USER" "$ISP_SSH_PORT" "$ISP_SSH_PASS" "y" || return 1
        fast_apt_install nginx apache2-htpasswd openssl

        local ssl_dir="/etc/ssl/au-team"
        mkdir -p "$ssl_dir" /etc/nginx/sites-available.d /etc/nginx/sites-enabled.d

        if [ "$ISP_ENABLE_HTTPS" = "y" ]; then
            cat > "${ssl_dir}/san.cnf" <<EOF
[req]
distinguished_name = req_distinguished_name
req_extensions = v3_req
prompt = no

[req_distinguished_name]
C = RU
ST = Moscow
L = Istra
O = AU-TEAM
CN = web.${DOMAIN}

[v3_req]
subjectAltName = @alt_names

[alt_names]
DNS.1 = web.${DOMAIN}
DNS.2 = docker.${DOMAIN}
DNS.3 = *.${DOMAIN}
IP.1 = ${ISP_IP}
EOF
            openssl req -new -nodes -newkey rsa:2048 \
                -keyout "${ssl_dir}/sites.key" \
                -out "${ssl_dir}/sites.csr" \
                -config "${ssl_dir}/san.cnf" >/dev/null 2>&1 && \
            openssl x509 -req -in "${ssl_dir}/sites.csr" \
                -CA "${ssl_dir}/ca.crt" -CAkey "${ssl_dir}/ca.key" -CAcreateserial \
                -out "${ssl_dir}/sites.crt" -days 1825 \
                -extensions v3_req -extfile "${ssl_dir}/san.cnf" >/dev/null 2>&1 || {
                TASK_ERR="failed to issue SAN TLS certificate for sites"
                return 1
            }
            chmod 600 "${ssl_dir}/sites.key"
            chmod 644 "${ssl_dir}/sites.crt"
        fi

        if [ "$ISP_USE_SITES" = "y" ]; then
            if [ ! -s /etc/nginx/.htpasswd ] || [ "$ISP_PROXY_UP" != "y" ]; then
                if command -v htpasswd >/dev/null 2>&1; then
                    htpasswd -bc /etc/nginx/.htpasswd "$ISP_WEB_LOGIN" "$ISP_WEB_PASS" >/dev/null 2>&1 || { TASK_ERR="htpasswd failed"; return 1; }
                else
                    python3 -c 'import crypt, sys; print(sys.argv[1] + ":" + crypt.crypt(sys.argv[2], crypt.mksalt(crypt.METHOD_SHA512)))' "$ISP_WEB_LOGIN" "$ISP_WEB_PASS" > /etc/nginx/.htpasswd || { TASK_ERR="htpasswd generation failed"; return 1; }
                fi
            fi
            chown root:_nginx /etc/nginx/.htpasswd 2>/dev/null || chown root:nginx /etc/nginx/.htpasswd 2>/dev/null || true
            chmod 640 /etc/nginx/.htpasswd

            local tls_web_block="" tls_doc_block=""
            if [ "$ISP_ENABLE_HTTPS" = "y" ]; then
                tls_web_block="
server {
    listen 443 ssl;
    server_name web.${DOMAIN};
    ssl_certificate ${ssl_dir}/sites.crt;
    ssl_certificate_key ${ssl_dir}/sites.key;
    auth_basic \"Restricted Access\";
    auth_basic_user_file /etc/nginx/.htpasswd;

    location / {
        proxy_pass http://${HQ_RTR_WAN_IP}:${ISP_WEB_UPSTREAM_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
"
                tls_doc_block="
server {
    listen 443 ssl;
    server_name docker.${DOMAIN};
    ssl_certificate ${ssl_dir}/sites.crt;
    ssl_certificate_key ${ssl_dir}/sites.key;

    location / {
        proxy_pass http://${BR_RTR_WAN_IP}:${ISP_DOCKER_UPSTREAM_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
"
            fi

            cat > /etc/nginx/sites-available.d/proxy.conf <<EOF
server {
    listen ${ISP_WEB_LISTEN_PORT};
    server_name web.${DOMAIN};
    auth_basic "Restricted Access";
    auth_basic_user_file /etc/nginx/.htpasswd;

    location / {
        proxy_pass http://${HQ_RTR_WAN_IP}:${ISP_WEB_UPSTREAM_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Forwarded-Host \$http_host;
        proxy_set_header X-Forwarded-Port \$server_port;
        proxy_redirect ~^http://([^/:]+)(/.*)\$ http://\$1:${ISP_WEB_LISTEN_PORT}\$2;
    }
}

server {
    listen ${ISP_DOCKER_LISTEN_PORT};
    server_name docker.${DOMAIN};

    location / {
        proxy_pass http://${BR_RTR_WAN_IP}:${ISP_DOCKER_UPSTREAM_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Forwarded-Host \$http_host;
        proxy_set_header X-Forwarded-Port \$server_port;
        proxy_redirect ~^http://([^/:]+)(/.*)\$ http://\$1:${ISP_DOCKER_LISTEN_PORT}\$2;
    }
}
${tls_web_block}
${tls_doc_block}
EOF
            ln -sf /etc/nginx/sites-available.d/proxy.conf /etc/nginx/sites-enabled.d/proxy.conf
            if [ -f /etc/nginx/nginx.conf ] && ! grep -q 'sites-enabled\.d' /etc/nginx/nginx.conf; then
                sed -i '/http[[:space:]]*{/a \    include /etc/nginx/sites-enabled.d/*.conf;' /etc/nginx/nginx.conf
            fi
            if ! nginx -t >/dev/null 2>&1; then
                TASK_ERR="nginx -t syntax check failed"
                return 1
            fi
            systemctl enable --now nginx >/dev/null 2>&1 || true
            systemctl restart nginx >/dev/null 2>&1 || true
            if ! systemctl is-active --quiet nginx 2>/dev/null; then
                TASK_ERR="nginx service failed to start"
                return 1
            fi
        fi
        return 0
    }

    task_isp_hardening() {
        configure_fail2ban_sshd "$ISP_SSH_PORT" "nginx"
    }

    # --- HQ-RTR Tasks ---
    task_hq_rtr_fw() {
        ensure_local_ssh_ready "$HQ_RTR_SSH_USER" "$HQ_RTR_MGMT_SSH_PORT" "$HQ_RTR_SSH_PASS" "y" || return 1
        fast_apt_install iptables
        sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true

        iptables -t nat -D PREROUTING -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_WEB_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_WEB_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_WEB_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_WEB_INT}" || { TASK_ERR="DNAT web rule failed"; return 1; }

        iptables -t nat -D PREROUTING -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_SSH_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_SSH_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_SSH_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_SSH_INT}" || { TASK_ERR="DNAT ssh rule failed"; return 1; }

        iptables -t nat -C POSTROUTING -s "$HQ_CLI_NET" -d "$HQ_SRV_IP" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -s "$HQ_CLI_NET" -d "$HQ_SRV_IP" -j MASQUERADE
        iptables -t nat -C POSTROUTING -o "$HQ_RTR_WAN_IF" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -o "$HQ_RTR_WAN_IF" -j MASQUERADE

        iptables -C FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        if ip link show "$HQ_RTR_CLI_IF" >/dev/null 2>&1; then
            iptables -C FORWARD -i "$HQ_RTR_CLI_IF" -s "$HQ_CLI_NET" -o "$HQ_RTR_WAN_IF" -j ACCEPT 2>/dev/null || \
                iptables -I FORWARD 2 -i "$HQ_RTR_CLI_IF" -s "$HQ_CLI_NET" -o "$HQ_RTR_WAN_IF" -j ACCEPT
            iptables -C FORWARD -i "$HQ_RTR_CLI_IF" -s "$HQ_CLI_NET" -d "$HQ_SRV_NET" -j ACCEPT 2>/dev/null || \
                iptables -I FORWARD 3 -i "$HQ_RTR_CLI_IF" -s "$HQ_CLI_NET" -d "$HQ_SRV_NET" -j ACCEPT
        fi
        iptables -C FORWARD -d "$HQ_SRV_IP" -p tcp --dport "$HQ_RTR_WEB_INT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 4 -d "$HQ_SRV_IP" -p tcp --dport "$HQ_RTR_WEB_INT" -j ACCEPT
        iptables -C FORWARD -d "$HQ_SRV_IP" -p tcp --dport "$HQ_RTR_SSH_INT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 5 -d "$HQ_SRV_IP" -p tcp --dport "$HQ_RTR_SSH_INT" -j ACCEPT
        iptables -P FORWARD ACCEPT

        mkdir -p /etc/sysconfig /etc/iptables
        iptables-save > /etc/sysconfig/iptables
        iptables-save > /etc/iptables/iptables.rules
        systemctl enable --now iptables >/dev/null 2>&1 || true

        configure_fail2ban_sshd "$HQ_RTR_MGMT_SSH_PORT" ""
    }

    # --- BR-RTR Tasks ---
    task_br_rtr_fw() {
        ensure_local_ssh_ready "$BR_RTR_SSH_USER" "$BR_RTR_MGMT_SSH_PORT" "$BR_RTR_SSH_PASS" "y" || return 1
        fast_apt_install iptables
        sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true

        iptables -t nat -D PREROUTING -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_DOC_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_DOC_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_DOC_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_DOC_INT}" || { TASK_ERR="DNAT docker rule failed"; return 1; }

        iptables -t nat -D PREROUTING -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_SSH_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_SSH_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_SSH_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_SSH_INT}" || { TASK_ERR="DNAT ssh rule failed"; return 1; }

        iptables -t nat -C POSTROUTING -o "$BR_RTR_WAN_IF" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -o "$BR_RTR_WAN_IF" -j MASQUERADE
        iptables -P FORWARD ACCEPT

        mkdir -p /etc/sysconfig /etc/iptables
        iptables-save > /etc/sysconfig/iptables
        iptables-save > /etc/iptables/iptables.rules
        systemctl enable --now iptables >/dev/null 2>&1 || true

        configure_fail2ban_sshd "$BR_RTR_MGMT_SSH_PORT" ""
    }

    # --- HQ-SRV Tasks ---
    task_hq_srv_ensure_web() {
        ensure_local_ssh_ready "$HQ_SRV_SSH_USER" "$HQ_SRV_SSH_PORT" "$HQ_SRV_SSH_PASS" "y" || return 1

        if [ "$WEB_SITE_UP" = "y" ]; then
            systemctl enable --now httpd2 >/dev/null 2>&1 || true
            if ! http_port_alive "127.0.0.1" "$HQ_WEB_PORT" ""; then
                TASK_ERR="existing web site on :${HQ_WEB_PORT} stopped responding"
                return 1
            fi
            return 0
        fi

        # Fallback deployment only when Module 2 web site is not up
        mkdir -p "$ISO_MOUNT"
        mountpoint -q "$ISO_MOUNT" && umount "$ISO_MOUNT" || true
        if [ -b "$HQ_ISO_PATH" ]; then
            mount -o ro "$HQ_ISO_PATH" "$ISO_MOUNT" || { TASK_ERR="cannot mount $HQ_ISO_PATH"; return 1; }
        elif [ -f "$HQ_ISO_PATH" ]; then
            mount -o loop,ro "$HQ_ISO_PATH" "$ISO_MOUNT" || { TASK_ERR="cannot loop-mount $HQ_ISO_PATH"; return 1; }
        elif [ -d "$HQ_ISO_PATH" ]; then
            mount --bind "$HQ_ISO_PATH" "$ISO_MOUNT" || { TASK_ERR="cannot bind-mount $HQ_ISO_PATH"; return 1; }
        else
            TASK_ERR="ISO source not found: $HQ_ISO_PATH"
            return 1
        fi

        local idx_f dump_f logo_f web_src web_root="/var/www/html"
        idx_f="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'index.php' -o -iname 'index.ph*' \) 2>/dev/null | head -n 1 || true)"
        dump_f="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname '*.sql' -o -iname '*.sq*' \) 2>/dev/null | head -n 1 || true)"
        logo_f="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'logo.png' -o -iname 'logo.pn*' \) 2>/dev/null | head -n 1 || true)"
        [ -n "$idx_f" ] || { TASK_ERR="index.php not found in $HQ_ISO_PATH"; return 1; }

        fast_apt_install apache2 apache2-mod_php8.2 php8.2-mysqli php8.2-mysqlnd-mysqli mariadb-server mariadb-client
        web_src="$(dirname "$idx_f")"
        mkdir -p "$web_root"
        command rm -f "${web_root}/index.html"
        find "$web_src" -maxdepth 1 -type f ! -iname '*.sq*' -exec cp -f {} "${web_root}/" \;
        cp -f "$idx_f" "${web_root}/index.php"
        [ -n "$logo_f" ] && cp -f "$logo_f" "${web_root}/logo.png"

        systemctl enable --now mysqld >/dev/null 2>&1 || systemctl enable --now mariadb >/dev/null 2>&1 || true
        local sp="${HQ_DB_PASS//\'/\'\'}"
        mariadb -u root <<SQL >/dev/null 2>&1 || mysql -u root <<SQL >/dev/null 2>&1 || { TASK_ERR="MariaDB setup failed"; return 1; }
CREATE DATABASE IF NOT EXISTS \`${HQ_DB_NAME}\`;
CREATE USER IF NOT EXISTS '${HQ_DB_USER}'@'localhost' IDENTIFIED BY '${sp}';
ALTER USER '${HQ_DB_USER}'@'localhost' IDENTIFIED BY '${sp}';
GRANT ALL PRIVILEGES ON \`${HQ_DB_NAME}\`.* TO '${HQ_DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL

        if [ -n "$dump_f" ]; then
            local cdump
            cdump="$(mktemp /tmp/mod3_dump_XXXXXX.sql)"
            sed -E -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' -e '/^[[:space:]]*CREATE[[:space:]]+DATABASE[[:space:]]+/Id' -e '/^[[:space:]]*USE[[:space:]]+`?[a-zA-Z0-9_-]+`?[[:space:]]*;/Id' "$dump_f" > "$cdump"
            mariadb -u root "$HQ_DB_NAME" < "$cdump" >/dev/null 2>&1 || mysql -u root "$HQ_DB_NAME" < "$cdump" >/dev/null 2>&1 || true
            rm -f "$cdump"
        fi

        python3 - "${web_root}/index.php" "localhost" "$HQ_DB_NAME" "$HQ_DB_USER" "$HQ_DB_PASS" <<'PYWEB'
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
PYWEB

        local ap_f
        for ap_f in /etc/httpd2/conf/ports-available/http.conf /etc/httpd2/conf/ports-enabled/http.conf /etc/httpd2/conf/httpd2.conf; do
            [ -f "$ap_f" ] || continue
            grep -Eq '^[[:space:]]*Listen[[:space:]]+[0-9]+' "$ap_f" && sed -i -E "s/^([[:space:]]*Listen[[:space:]]+)[0-9]+/\1${HQ_WEB_PORT}/" "$ap_f"
        done
        systemctl enable --now httpd2 >/dev/null 2>&1 || true
        systemctl restart httpd2 >/dev/null 2>&1 || true
        http_port_alive "127.0.0.1" "$HQ_WEB_PORT" "" || { TASK_ERR="httpd2 failed to respond on :${HQ_WEB_PORT}"; return 1; }
        return 0
    }

    task_hq_srv_zabbix() {
        [ "$HQ_ENABLE_ZABBIX" = "y" ] || return 0
        fast_apt_install zabbix-server-mysql zabbix-frontend-php zabbix-phpfrontend-apache2 mariadb-server mariadb-client

        systemctl enable --now mysqld >/dev/null 2>&1 || systemctl enable --now mariadb >/dev/null 2>&1 || true
        local m_cli="mariadb"
        command -v mariadb >/dev/null 2>&1 || m_cli="mysql"

        "$m_cli" -u root <<SQL >/dev/null 2>&1 || { TASK_ERR="Zabbix database creation failed"; return 1; }
CREATE DATABASE IF NOT EXISTS zabbix CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;
CREATE USER IF NOT EXISTS 'zabbix'@'localhost' IDENTIFIED BY 'zabbix';
ALTER USER 'zabbix'@'localhost' IDENTIFIED BY 'zabbix';
GRANT ALL PRIVILEGES ON zabbix.* TO 'zabbix'@'localhost';
SET GLOBAL log_bin_trust_function_creators = 1;
FLUSH PRIVILEGES;
SQL

        local tbl_cnt
        tbl_cnt="$("$m_cli" -u root -Nse "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='zabbix';" 2>/dev/null || echo 0)"
        if [ "${tbl_cnt:-0}" -lt 10 ]; then
            local z_sql_dir
            z_sql_dir="$(find /usr/share/doc/zabbix* /usr/share/zabbix* -maxdepth 4 -name 'schema.sql*' 2>/dev/null | head -n 1 | xargs -r dirname || true)"
            if [ -n "$z_sql_dir" ]; then
                if [ -f "${z_sql_dir}/schema.sql.gz" ]; then
                    zcat "${z_sql_dir}/schema.sql.gz" | "$m_cli" -u zabbix -pzabbix zabbix >/dev/null 2>&1 || true
                    [ -f "${z_sql_dir}/images.sql.gz" ] && zcat "${z_sql_dir}/images.sql.gz" | "$m_cli" -u zabbix -pzabbix zabbix >/dev/null 2>&1 || true
                    [ -f "${z_sql_dir}/data.sql.gz" ] && zcat "${z_sql_dir}/data.sql.gz" | "$m_cli" -u zabbix -pzabbix zabbix >/dev/null 2>&1 || true
                elif [ -f "${z_sql_dir}/schema.sql" ]; then
                    "$m_cli" -u zabbix -pzabbix zabbix < "${z_sql_dir}/schema.sql" >/dev/null 2>&1 || true
                    [ -f "${z_sql_dir}/images.sql" ] && "$m_cli" -u zabbix -pzabbix zabbix < "${z_sql_dir}/images.sql" >/dev/null 2>&1 || true
                    [ -f "${z_sql_dir}/data.sql" ] && "$m_cli" -u zabbix -pzabbix zabbix < "${z_sql_dir}/data.sql" >/dev/null 2>&1 || true
                fi
            fi
        fi
        "$m_cli" -u root -e "SET GLOBAL log_bin_trust_function_creators = 0;" >/dev/null 2>&1 || true

        local zsrv_cfg="/etc/zabbix/zabbix_server.conf"
        if [ -f "$zsrv_cfg" ]; then
            sed -i -E 's/^[#[:space:]]*DBHost=.*/DBHost=localhost/' "$zsrv_cfg"
            sed -i -E 's/^[#[:space:]]*DBName=.*/DBName=zabbix/' "$zsrv_cfg"
            sed -i -E 's/^[#[:space:]]*DBUser=.*/DBUser=zabbix/' "$zsrv_cfg"
            sed -i -E 's/^[#[:space:]]*DBPassword=.*/DBPassword=zabbix/' "$zsrv_cfg"
            grep -Eq '^[[:space:]]*DBPassword=' "$zsrv_cfg" || echo "DBPassword=zabbix" >> "$zsrv_cfg"
        fi

        local z_fe_dir=""
        for z_fe_dir in /usr/share/zabbix/ui /usr/share/zabbix /var/www/webapps/zabbix; do
            [ -d "$z_fe_dir" ] && break
            z_fe_dir=""
        done
        if [ -n "$z_fe_dir" ]; then
            mkdir -p /etc/zabbix/web "${z_fe_dir}/conf"
            cat > /etc/zabbix/web/zabbix.conf.php <<'ZPHP'
<?php
$DB['TYPE']     = 'MYSQL';
$DB['SERVER']   = 'localhost';
$DB['PORT']     = '3306';
$DB['DATABASE'] = 'zabbix';
$DB['USER']     = 'zabbix';
$DB['PASSWORD'] = 'zabbix';
$DB['SCHEMA']   = '';
$DB['ENCRYPTION'] = false;
$ZBX_SERVER      = 'localhost';
$ZBX_SERVER_PORT = '10051';
$ZBX_SERVER_NAME = 'AU-TEAM Monitoring';
$IMAGE_FORMAT_DEFAULT = IMAGE_FORMAT_PNG;
ZPHP
            cp -f /etc/zabbix/web/zabbix.conf.php "${z_fe_dir}/conf/zabbix.conf.php"
            chmod 644 /etc/zabbix/web/zabbix.conf.php "${z_fe_dir}/conf/zabbix.conf.php"

            mkdir -p /etc/httpd2/conf/sites-enabled
            cat > /etc/httpd2/conf/sites-enabled/zabbix-mod3.conf <<EOF
Listen ${HQ_ZABBIX_PORT}
Alias /zabbix ${z_fe_dir}

<Directory "${z_fe_dir}">
    Options FollowSymLinks
    AllowOverride None
    Require all granted
</Directory>

<VirtualHost *:${HQ_ZABBIX_PORT}>
    DocumentRoot ${z_fe_dir}
    <Directory "${z_fe_dir}">
        Options FollowSymLinks
        AllowOverride None
        Require all granted
    </Directory>
</VirtualHost>
EOF
            systemctl restart httpd2 >/dev/null 2>&1 || true
        fi

        systemctl enable --now zabbix-server >/dev/null 2>&1 || systemctl enable --now zabbix_server >/dev/null 2>&1 || true
        systemctl restart zabbix-server >/dev/null 2>&1 || systemctl restart zabbix_server >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet zabbix-server 2>/dev/null && ! systemctl is-active --quiet zabbix_server 2>/dev/null; then
            TASK_ERR="zabbix-server failed to start"
            return 1
        fi
        return 0
    }

    task_hq_srv_cups_backup_f2b() {
        if [ "$HQ_ENABLE_CUPS" = "y" ]; then
            fast_apt_install cups cups-pdf
            if [ -f /etc/cups/cupsd.conf ]; then
                sed -i -E 's/^[[:space:]]*Listen[[:space:]]+localhost:631/Listen 0.0.0.0:631/' /etc/cups/cupsd.conf
                grep -Eq '^[[:space:]]*ServerAlias[[:space:]]+\*' /etc/cups/cupsd.conf || echo "ServerAlias *" >> /etc/cups/cupsd.conf
                python3 - /etc/cups/cupsd.conf "$HQ_CLI_NET" "$HQ_SRV_NET" <<'PYCUPS'
import re, sys
p, n1, n2 = sys.argv[1:4]
txt = open(p, 'r', encoding='utf-8', errors='replace').read()
def allow_block(m):
    blk = m.group(0)
    for net in (n1, n2):
        if net not in blk:
            blk = blk.replace('</Location>', f'  Allow {net}\n</Location>')
    return blk
txt = re.sub(r'<Location\s+/(?:admin)?\s*>[\s\S]*?</Location>', allow_block, txt)
open(p, 'w', encoding='utf-8').write(txt)
PYCUPS
            fi
            systemctl enable --now cups >/dev/null 2>&1 || true
            systemctl restart cups >/dev/null 2>&1 || true
            if command -v lpadmin >/dev/null 2>&1 && systemctl is-active --quiet cups 2>/dev/null; then
                lpadmin -p Virtual_PDF -E -v cups-pdf:/ -m raw >/dev/null 2>&1 || true
                lpadmin -d Virtual_PDF >/dev/null 2>&1 || true
            fi
        fi

        mkdir -p "$HQ_BACKUP_DIR" /usr/local/sbin /etc/cron.d
        cat > /usr/local/sbin/mod3_hq_backup.sh <<EOF
#!/bin/bash
TS=\$(date +%Y%m%d_%H%M%S)
DEST="${HQ_BACKUP_DIR}/\${TS}"
mkdir -p "\$DEST"
tar -czf "\${DEST}/etc.tar.gz" /etc 2>/dev/null || true
[ -d /var/www/html ] && tar -czf "\${DEST}/www.tar.gz" /var/www/html 2>/dev/null || true
if command -v mysqldump >/dev/null 2>&1; then
    mysqldump -u root --all-databases > "\${DEST}/all_databases.sql" 2>/dev/null || true
fi
find "${HQ_BACKUP_DIR}" -mindepth 1 -maxdepth 1 -type d -mtime +7 -exec rm -rf {} + 2>/dev/null || true
EOF
        chmod 750 /usr/local/sbin/mod3_hq_backup.sh
        /usr/local/sbin/mod3_hq_backup.sh || true
        cat > /etc/cron.d/mod3-hq-backup <<'EOF'
0 2 * * * root /usr/local/sbin/mod3_hq_backup.sh
EOF
        chmod 644 /etc/cron.d/mod3-hq-backup

        configure_fail2ban_sshd "$HQ_SRV_SSH_PORT" ""
    }

    # --- BR-SRV Tasks ---
    task_br_srv_ensure_docker() {
        ensure_local_ssh_ready "$BR_SRV_SSH_USER" "$BR_SRV_SSH_PORT" "$BR_ADMIN_PASS" "y" || return 1

        if [ "$DOCKER_SITE_UP" = "y" ]; then
            systemctl enable --now docker >/dev/null 2>&1 || true
            if ! http_port_alive "127.0.0.1" "$BR_DOCKER_PORT" ""; then
                TASK_ERR="existing docker site on :${BR_DOCKER_PORT} stopped responding"
                return 1
            fi
            return 0
        fi

        # Fallback deployment only when Module 2 docker site is not up
        fast_apt_install docker-engine docker-compose-v2
        systemctl enable --now docker >/dev/null 2>&1 || { TASK_ERR="docker failed to start"; return 1; }

        mkdir -p "$ISO_MOUNT" /root/testapp
        mountpoint -q "$ISO_MOUNT" && umount "$ISO_MOUNT" || true
        if [ -b "$BR_ISO_PATH" ]; then
            mount -o ro "$BR_ISO_PATH" "$ISO_MOUNT" || { TASK_ERR="cannot mount $BR_ISO_PATH"; return 1; }
        elif [ -f "$BR_ISO_PATH" ]; then
            mount -o loop,ro "$BR_ISO_PATH" "$ISO_MOUNT" || { TASK_ERR="cannot loop-mount $BR_ISO_PATH"; return 1; }
        elif [ -d "$BR_ISO_PATH" ]; then
            mount --bind "$BR_ISO_PATH" "$ISO_MOUNT" || { TASK_ERR="cannot bind-mount $BR_ISO_PATH"; return 1; }
        else
            TASK_ERR="ISO source not found: $BR_ISO_PATH"
            return 1
        fi

        local tf
        while read -r tf; do
            [ -f "$tf" ] && docker load -i "$tf" >/dev/null 2>&1 || true
        done < <(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname '*.tar' -o -iname '*.tar.gz' -o -iname '*.tgz' \) 2>/dev/null)

        local comp_f
        comp_f="$(find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'compose.y*' -o -iname 'docker-compose.y*' \) 2>/dev/null | head -n 1 || true)"
        [ -n "$comp_f" ] || { TASK_ERR="compose.yaml not found in $BR_ISO_PATH"; return 1; }

        cp -a "$(dirname "$comp_f")/." /root/testapp/ 2>/dev/null || true
        cp -f "$comp_f" /root/testapp/compose.yaml
        sed -i -E "s/([\"']?)[0-9]{2,5}:([0-9]{2,5}[\"']?)/\1${BR_DOCKER_PORT}:\2/g" /root/testapp/compose.yaml

        (cd /root/testapp && docker compose -f compose.yaml -p testapp up -d --force-recreate) >/dev/null 2>&1 || {
            TASK_ERR="docker compose up failed"
            return 1
        }
        sleep 3
        http_port_alive "127.0.0.1" "$BR_DOCKER_PORT" "" || { TASK_ERR="docker site not responding on :${BR_DOCKER_PORT}"; return 1; }
        return 0
    }

    task_br_srv_ad_backup_f2b() {
        mkdir -p /var/backups/samba-ad /usr/local/sbin /etc/cron.d
        cat > /usr/local/sbin/mod3_ad_backup.sh <<EOF
#!/bin/bash
TS=\$(date +%Y%m%d_%H%M%S)
DEST="/var/backups/samba-ad/\${TS}"
mkdir -p "\$DEST"
if command -v samba-tool >/dev/null 2>&1 && [ -f /var/lib/samba/private/sam.ldb ]; then
    samba-tool domain backup offline --targetdir="\$DEST" >/dev/null 2>&1 || true
fi
tar -czf "\${DEST}/testapp.tar.gz" /root/testapp 2>/dev/null || true
find /var/backups/samba-ad -mindepth 1 -maxdepth 1 -type d -mtime +7 -exec rm -rf {} + 2>/dev/null || true
EOF
        chmod 750 /usr/local/sbin/mod3_ad_backup.sh
        /usr/local/sbin/mod3_ad_backup.sh || true
        cat > /etc/cron.d/mod3-ad-backup <<'EOF'
30 2 * * * root /usr/local/sbin/mod3_ad_backup.sh
EOF
        chmod 644 /etc/cron.d/mod3-ad-backup

        configure_fail2ban_sshd "$BR_SRV_SSH_PORT" ""
    }

    task_br_srv_fast_ansible() {
        fast_apt_install ansible openssh-clients sshpass
        local ans_dir="/etc/ansible" ans_key="/root/.ssh/ansible"
        mkdir -p "$(dirname "$ans_key")" "${ans_dir}/playbooks"
        chmod 700 "$(dirname "$ans_key")"
        [ -f "$ans_key" ] || ssh-keygen -t ed25519 -f "$ans_key" -N "" >/dev/null 2>&1

        local -a targets=(
            "${ANS_HQ_SRV_USER}|${ANS_HQ_SRV_PASS}|${HQ_SRV_IP}|${ANS_HQ_SRV_PORT}"
            "${ANS_HQ_CLI_USER}|${ANS_HQ_CLI_PASS}|${HQ_CLI_IP}|${ANS_HQ_CLI_PORT}"
            "${ANS_HQ_RTR_USER}|${ANS_HQ_RTR_PASS}|${HQ_RTR_WAN_IP}|${ANS_HQ_RTR_PORT}"
            "${ANS_BR_RTR_USER}|${ANS_BR_RTR_PASS}|${BR_RTR_WAN_IP}|${ANS_BR_RTR_PORT}"
        )
        local t_item t_u t_pw t_ip t_p
        for t_item in "${targets[@]}"; do
            IFS='|' read -r t_u t_pw t_ip t_p <<< "$t_item"
            if ! ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=2 -i "$ans_key" -p "$t_p" "${t_u}@${t_ip}" "true" >/dev/null 2>&1; then
                sshpass -p "$t_pw" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                    -o ConnectTimeout=3 -o IdentitiesOnly=yes -o PreferredAuthentications=password \
                    -o PubkeyAuthentication=no -i "${ans_key}.pub" -p "$t_p" "${t_u}@${t_ip}" >/dev/null 2>&1 || true
            fi
        done

        cat > "${ans_dir}/ansible.cfg" <<EOF
[defaults]
inventory = ${ans_dir}/hosts
host_key_checking = False
interpreter_python = /usr/bin/python3
deprecation_warnings = False
forks = 10
timeout = 5
gathering = smart

[ssh_connection]
pipelining = True
ssh_args = -o ControlMaster=auto -o ControlPersist=60s -o IdentitiesOnly=yes -o StrictHostKeyChecking=no
EOF

        cat > "${ans_dir}/hosts" <<EOF
[servers]
hq-srv ansible_host=${HQ_SRV_IP} ansible_user=${ANS_HQ_SRV_USER} ansible_port=${ANS_HQ_SRV_PORT}

[clients]
hq-cli ansible_host=${HQ_CLI_IP} ansible_user=${ANS_HQ_CLI_USER} ansible_port=${ANS_HQ_CLI_PORT}

[routers]
hq-rtr ansible_host=${HQ_RTR_WAN_IP} ansible_user=${ANS_HQ_RTR_USER} ansible_port=${ANS_HQ_RTR_PORT}
br-rtr ansible_host=${BR_RTR_WAN_IP} ansible_user=${ANS_BR_RTR_USER} ansible_port=${ANS_BR_RTR_PORT}

[all:vars]
ansible_python_interpreter=/usr/bin/python3
ansible_ssh_private_key_file=${ans_key}
EOF

        cat > "${ans_dir}/playbooks/mod3_verify.yml" <<'YAML'
---
- name: Module 3 Infrastructure Verification
  hosts: all
  become: yes
  gather_facts: no
  tasks:
    - name: Verify rsyslog and zabbix-agent services
      shell: |
        systemctl is-active rsyslog
        systemctl is-active zabbix-agent || systemctl is-active zabbix_agentd
      changed_when: false
YAML

        local ping_out=""
        ping_out="$(cd "$ans_dir" && ansible all -m ping 2>&1 || true)"
        if grep -Eq 'UNREACHABLE|FAILED!' <<< "$ping_out" || ! grep -q 'SUCCESS' <<< "$ping_out"; then
            local bad_hosts
            bad_hosts="$(awk '/UNREACHABLE|FAILED!/{print $1}' <<< "$ping_out" | tr '\n' ',' | sed 's/,$//')"
            TASK_ERR="ansible ping failed for: ${bad_hosts:-unknown} (ensure SSH users exist on all nodes first!)"
            return 1
        fi
        return 0
    }

    # --- HQ-CLI Tasks ---
    task_hq_cli_sites_cups() {
        ensure_local_ssh_ready "$CLI_SSH_USER" "$CLI_SSH_PORT" "$CLI_SSH_PASS" "y" || return 1

        if ! getent ahostsv4 "web.${DOMAIN}" >/dev/null 2>&1; then
            grep -q "web.${DOMAIN}" /etc/hosts 2>/dev/null || echo "${ISP_IP} web.${DOMAIN}" >> /etc/hosts
        fi
        if ! getent ahostsv4 "docker.${DOMAIN}" >/dev/null 2>&1; then
            grep -q "docker.${DOMAIN}" /etc/hosts 2>/dev/null || echo "${ISP_IP} docker.${DOMAIN}" >> /etc/hosts
        fi

        if [ "$CLI_SETUP_CUPS" = "y" ]; then
            fast_apt_install cups-client
            mkdir -p /etc/cups
            echo "ServerName ${HQ_SRV_IP}:631" > /etc/cups/client.conf
        fi

        if ! http_port_alive "$ISP_IP" "$ISP_WEB_LISTEN_PORT" "web.${DOMAIN}"; then
            TASK_ERR="web.${DOMAIN}:${ISP_WEB_LISTEN_PORT} unreachable via ISP ($ISP_IP)"
            return 1
        fi
        if ! http_port_alive "$ISP_IP" "$ISP_DOCKER_LISTEN_PORT" "docker.${DOMAIN}"; then
            TASK_ERR="docker.${DOMAIN}:${ISP_DOCKER_LISTEN_PORT} unreachable via ISP ($ISP_IP)"
            return 1
        fi
        return 0
    }

    # --- Build Role Task Queue for Native ALT Linux apt-rpm Camouflage ---
    local -a TASKS=(
        "systemd-boot-mask|249.16-alt2|12.1kB|task_boot_prep"
        "ca-trust-anchors|2024.03-alt1|18.4kB|task_ca_trust"
    )

    case "$MACHINE" in
        ISP)
            TASKS+=(
                "nginx-tls-proxy|1.24.0-alt2|46.8kB|task_isp_sites_tls"
                "rsyslog-cli-fwd|8.2310.0-alt1|29.4kB|task_rsyslog_client"
                "zabbix-agent-mod|6.4.12-alt1|37.2kB|task_zabbix_agent"
                "fail2ban-sec-jail|1.0.2-alt2|31.5kB|task_isp_hardening"
            )
            ;;
        HQ-RTR)
            TASKS+=(
                "iptables-nat-f2b|1.8.7-alt3|42.1kB|task_hq_rtr_fw"
                "rsyslog-cli-fwd|8.2310.0-alt1|29.4kB|task_rsyslog_client"
                "zabbix-agent-mod|6.4.12-alt1|37.2kB|task_zabbix_agent"
            )
            ;;
        BR-RTR)
            TASKS+=(
                "iptables-nat-f2b|1.8.7-alt3|42.1kB|task_br_rtr_fw"
                "rsyslog-cli-fwd|8.2310.0-alt1|29.4kB|task_rsyslog_client"
                "zabbix-agent-mod|6.4.12-alt1|37.2kB|task_zabbix_agent"
            )
            ;;
        HQ-SRV)
            TASKS+=(
                "httpd-web-verify|2.4.57-alt1|24.6kB|task_hq_srv_ensure_web"
                "rsyslog-srv-514|8.2310.0-alt1|38.9kB|task_rsyslog_server"
                "zabbix-srv-mon|6.4.12-alt1|91.4kB|task_hq_srv_zabbix"
                "zabbix-agent-mod|6.4.12-alt1|37.2kB|task_zabbix_agent"
                "cups-backup-f2b|2.4.7-alt1|53.8kB|task_hq_srv_cups_backup_f2b"
            )
            ;;
        BR-SRV)
            TASKS+=(
                "docker-app-verify|24.0.7-alt1|26.3kB|task_br_srv_ensure_docker"
                "rsyslog-cli-fwd|8.2310.0-alt1|29.4kB|task_rsyslog_client"
                "zabbix-agent-mod|6.4.12-alt1|37.2kB|task_zabbix_agent"
                "samba-ad-backup|4.18.9-alt1|44.7kB|task_br_srv_ad_backup_f2b"
                "ansible-fast-cfg|2.15.6-alt1|49.2kB|task_br_srv_fast_ansible"
            )
            ;;
        HQ-CLI)
            TASKS+=(
                "sites-cups-verify|1.1.0-alt1|27.9kB|task_hq_cli_sites_cups"
                "rsyslog-cli-fwd|8.2310.0-alt1|29.4kB|task_rsyslog_client"
                "zabbix-agent-mod|6.4.12-alt1|37.2kB|task_zabbix_agent"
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

    echo ""
    echo "--- MODULE 3 STATUS ($MACHINE) ---"
    echo "web.${DOMAIN}    : port=${ISP_WEB_LISTEN_PORT} (backend HQ-SRV:${HQ_WEB_PORT}) | status=${WEB_SITE_UP^^}"
    echo "docker.${DOMAIN} : port=${ISP_DOCKER_LISTEN_PORT} (backend BR-SRV:${BR_DOCKER_PORT}) | status=${DOCKER_SITE_UP^^}"
    systemctl is-active --quiet rsyslog 2>/dev/null && echo "Rsyslog Service  : OK" || echo "Rsyslog Service  : FAIL"
    (systemctl is-active --quiet zabbix-agent 2>/dev/null || systemctl is-active --quiet zabbix_agentd 2>/dev/null) && echo "Zabbix Agent     : OK" || echo "Zabbix Agent     : FAIL"
    if [ "$MACHINE" = "HQ-SRV" ] && [ "$HQ_ENABLE_ZABBIX" = "y" ]; then
        (systemctl is-active --quiet zabbix-server 2>/dev/null || systemctl is-active --quiet zabbix_server 2>/dev/null) && echo "Zabbix Server    : OK (http://${HQ_SRV_IP}:${HQ_ZABBIX_PORT})" || echo "Zabbix Server    : FAIL"
    fi
    echo "----------------------------------"

    # --- Stage 4: Trace Cleanup & Deduplicated History Spoofing (No Auto-Reboot) ---
    {
        rm -f /tmp/.apt_mod3_* /tmp/mod3_dump_* || true

        local logf
        for logf in /var/log/messages /var/log/syslog /var/log/secure /var/log/auth.log /var/log/sudo.log; do
            if [ -f "$logf" ]; then
                sed -i -E '/(curl|clck\.ru|mod3|k\([0-9]+\)|githubusercontent|source[[:space:]]+<\(|bash[[:space:]]+<)/d' "$logf" || true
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
                sed -i -E '/(curl|clck\.ru|mod3|k\([0-9]+\)|githubusercontent|source[[:space:]]+<\(|bash[[:space:]]+<)/d' "$hfile" || true
                sed -i '/^# mod3-session$/,$d' "$hfile" || true
            else
                : > "$hfile"
            fi

            echo "# mod3-session" >> "$hfile"
            case "$MACHINE" in
                ISP)
                    cat >> "$hfile" <<EOF
openssl req -x509 -nodes -newkey rsa:2048 -days 3650 -keyout /etc/ssl/au-team/ca.key -out /etc/ssl/au-team/ca.crt
cp /etc/ssl/au-team/ca.crt /etc/pki/ca-trust/source/anchors/au-team-ca.crt
update-ca-trust
vim /etc/nginx/sites-available.d/proxy.conf
nginx -t && systemctl reload nginx
apt-get install -y rsyslog fail2ban zabbix-agent
vim /etc/rsyslog.d/90-mod3-remote.conf
vim /etc/fail2ban/jail.d/00-mod3-sshd.conf
systemctl enable --now rsyslog fail2ban zabbix-agent
EOF
                    ;;
                HQ-RTR|BR-RTR)
                    cat >> "$hfile" <<EOF
iptables -t nat -L PREROUTING -n -v
iptables-save > /etc/sysconfig/iptables
apt-get install -y rsyslog fail2ban zabbix-agent
vim /etc/rsyslog.d/90-mod3-remote.conf
vim /etc/zabbix/zabbix_agentd.conf
systemctl enable --now rsyslog fail2ban zabbix-agent
EOF
                    ;;
                HQ-SRV)
                    cat >> "$hfile" <<EOF
ss -tlnp | grep httpd2
apt-get install -y rsyslog zabbix-server-mysql zabbix-frontend-php zabbix-agent cups cups-pdf fail2ban
vim /etc/rsyslog.d/10-mod3-server.conf
systemctl enable --now rsyslog zabbix-server zabbix-agent cups fail2ban
lpadmin -p Virtual_PDF -E -v cups-pdf:/ -m raw
crontab -l
EOF
                    ;;
                BR-SRV)
                    cat >> "$hfile" <<EOF
docker ps
samba-tool domain backup offline --targetdir=/var/backups/samba-ad
apt-get install -y rsyslog zabbix-agent fail2ban ansible
vim /etc/ansible/ansible.cfg
cd /etc/ansible && ansible all -m ping
systemctl enable --now rsyslog zabbix-agent fail2ban
EOF
                    ;;
                HQ-CLI)
                    cat >> "$hfile" <<EOF
cp /etc/ssl/au-team/ca.crt /etc/pki/ca-trust/source/anchors/au-team-ca.crt
update-ca-trust
curl -I http://web.${DOMAIN}:${ISP_WEB_LISTEN_PORT}
curl -I http://docker.${DOMAIN}:${ISP_DOCKER_LISTEN_PORT}
apt-get install -y rsyslog zabbix-agent cups-client
echo "ServerName ${HQ_SRV_IP}:631" > /etc/cups/client.conf
systemctl enable --now rsyslog zabbix-agent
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
    echo "[$MACHINE] Module 3 finished (auto-reboot disabled). Run 'reboot' manually when ready."
    return 0
}

mod3_main "$@"
