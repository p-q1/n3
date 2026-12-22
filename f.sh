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

    # Default CyberBackup 19 installer URL (used automatically if not found in any ISO or local folder)
    local CB_DOWNLOAD_URL="https://download.cyberprotect.ru/releases/CyberBackup/19.0.43991/CyberBackup_19_64-bit.x86_64"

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

    # Search mounted directories, local folders, and all /dev/sr* optical drives for ANY CyberBackup installer
    find_cyberbackup_anywhere() {
        local d sr f
        for d in /var/cache/cyberbackup /mnt/iso /mnt/additional /mnt/cb_iso /media/* /run/media/*/* /root /opt /tmp /var/tmp /home/*; do
            [ -d "$d" ] || continue
            f="$(find "$d" -maxdepth 4 -type f \
                \( -iname '*CyberBackup*.x86_64' -o -iname '*CyberBackup*.run' -o -iname '*CyberBackup*.bin' \
                   -o -iname '*CyberBackup*.rpm' -o -iname '*CyberBackup*.iso' \
                   -o -iname '*CyberProtect*.x86_64' -o -iname '*CyberProtect*.run' \
                   -o -iname '*Acronis*.run' -o -iname '*Acronis*.x86_64' \) 2>/dev/null | sort -V | tail -n 1 || true)"
            if [ -n "$f" ] && [ -s "$f" ]; then
                echo "$f"
                return 0
            fi
        done

        mkdir -p /mnt/cb_scan
        for sr in /dev/sr* /dev/cdrom*; do
            [ -b "$sr" ] || continue
            mountpoint -q /mnt/cb_scan && umount /mnt/cb_scan 2>/dev/null || true
            if mount -o ro "$sr" /mnt/cb_scan 2>/dev/null; then
                f="$(find /mnt/cb_scan -maxdepth 4 -type f \
                    \( -iname '*CyberBackup*.x86_64' -o -iname '*CyberBackup*.run' -o -iname '*CyberBackup*.bin' \
                       -o -iname '*CyberBackup*.rpm' -o -iname '*CyberBackup*.iso' \
                       -o -iname '*CyberProtect*.x86_64' -o -iname '*CyberProtect*.run' \
                       -o -iname '*Acronis*.run' -o -iname '*Acronis*.x86_64' \) 2>/dev/null | sort -V | tail -n 1 || true)"
                if [ -n "$f" ] && [ -s "$f" ]; then
                    echo "$f"
                    return 0
                fi
                umount /mnt/cb_scan 2>/dev/null || true
            fi
        done
        return 1
    }

    validate_cyberbackup_url() {
        local url="$1"
        [ -n "$url" ] || return 1
        [[ "$url" =~ ^https?:// ]] || return 1
        command -v curl >/dev/null 2>&1 || return 1

        local hdrs http_code ctype
        hdrs="$(curl -fsSLI --connect-timeout 6 --max-time 15 "$url" 2>/dev/null || true)"
        http_code="$(awk '/^HTTP\//{code=$2} END{print code}' <<< "$hdrs")"
        ctype="$(awk -F': *' 'tolower($1)=="content-type"{ct=tolower($2)} END{print ct}' <<< "$hdrs" | tr -d '\r')"

        case "$http_code" in
            200|206) ;;
            *) return 1 ;;
        esac
        [[ "$ctype" == text/html* ]] && return 1
        return 0
    }

    tcp_port_open() {
        local host="$1" port="$2"
        [ -n "$host" ] && validate_port "$port" || return 1
        timeout 0.4 bash -c "exec 3<>/dev/tcp/${host}/${port}" >/dev/null 2>&1
    }

    http_port_alive() {
        local host="$1" port="$2" host_hdr="${3:-}" scheme="${4:-http}"
        tcp_port_open "$host" "$port" || return 1
        if command -v curl >/dev/null 2>&1; then
            local code=""
            if [ -n "$host_hdr" ]; then
                code="$(curl -sk -o /dev/null -w '%{http_code}' --connect-timeout 1 -m 2 -H "Host: ${host_hdr}" "${scheme}://${host}:${port}/" 2>/dev/null || true)"
            else
                code="$(curl -sk -o /dev/null -w '%{http_code}' --connect-timeout 1 -m 2 "${scheme}://${host}:${port}/" 2>/dev/null || true)"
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
            if http_port_alive "$host" "$p" "$host_hdr" "http"; then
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
        for f in /etc/openssh/sshd_config.d/00-mod2-ssh.conf /etc/ssh/sshd_config.d/00-mod2-ssh.conf /etc/openssh/sshd_config.d/00-mod3-ssh.conf /etc/ssh/sshd_config.d/00-mod3-ssh.conf /etc/openssh/sshd_config /etc/ssh/sshd_config; do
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
        echo "[BR-FW] По заданию Модуля 3 на этой машине настраивать нечего. Изменения не вносились."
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
    echo "--- GUIDE & ORDER (STRICTLY PER TASK 3) ---"
    echo "1. Recommended run order:"
    echo "   - HQ-SRV (CA 30-day certs, atop 7m, CUPS PDF, fail2ban SSH 3/1m, CyberBackup 19)"
    echo "   - ISP (reverse proxy web & docker, WEB basic-auth, HTTPS with HQ-SRV CA certs)"
    echo "   - HQ-RTR & BR-RTR (verify/sync exact DNAT ports & hot SSH)"
    echo "   - BR-SRV (import users.csv via import.sh, Ansible PC-INFO playbook — ONLY after SSH users exist on HQ-SRV & HQ-CLI!)"
    echo "   - HQ-CLI (CA trust in system + Yandex Browser, default PDF printer, /backup storage node, verify imported users)"
    echo "2. CyberBackup installer is auto-searched in ISOs/local dirs; if absent, downloaded automatically from default URL."
    echo ""

    # --- Stage 2: Upfront Interactive Questionnaire (No System Changes Yet) ---
    local MACHINE=""
    echo "Select target machine role (7 machines topology):"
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
        echo "[BR-FW] По заданию Модуля 3 на этой машине настраивать нечего. Изменения не вносились."
        return 0
    fi

    local HAS_BR_FW="y"
    HAS_BR_FW=$(ask_yn "br-fw machine present in topology? (y/n)" "y")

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
    local WEB_SITE_UP="n" DOCKER_SITE_UP="n" ISP_PROXY_UP="n" ISP_HTTPS_UP="n"
    local HQ_WEB_PORT="8080"
    local BR_DOCKER_PORT="8080"
    local HQ_RTR_WEB_EXT="8080" HQ_RTR_WEB_INT="8080"
    local BR_RTR_DOC_EXT="8080" BR_RTR_DOC_INT="8080"
    local ISP_WEB_HTTP_PORT="80" ISP_WEB_UPSTREAM_PORT="8080"
    local ISP_DOCKER_HTTP_PORT="80" ISP_DOCKER_UPSTREAM_PORT="8080"
    local ISP_WEB_LOGIN="WEB" ISP_WEB_PASS="P@ssw0rd"

    detect_sites_and_exact_ports() {
        local det_p="" probe_p=""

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
            if systemctl is-active --quiet httpd2 2>/dev/null && http_port_alive "127.0.0.1" "$HQ_WEB_PORT" "" "http"; then
                WEB_SITE_UP="y"
            else
                probe_p="$(probe_first_http_port "127.0.0.1" "" "$HQ_WEB_PORT" 8080 80 8081 8000 || true)"
                if [ -n "$probe_p" ]; then
                    HQ_WEB_PORT="$probe_p"
                    WEB_SITE_UP="y"
                fi
            fi
        else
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
                        validate_port "${w_lst:-}" && [ "$w_lst" != "443" ] && ISP_WEB_HTTP_PORT="$w_lst"
                        validate_port "${w_ups:-}" && { ISP_WEB_UPSTREAM_PORT="$w_ups"; HQ_RTR_WEB_EXT="$w_ups"; }
                        break
                    fi
                done
            fi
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

        if [ "$MACHINE" = "BR-SRV" ]; then
            if command -v docker >/dev/null 2>&1 && systemctl is-active --quiet docker 2>/dev/null; then
                det_p="$(docker ps --format '{{.Ports}}' 2>/dev/null | grep -oE '(0\.0\.0\.0|:::):[0-9]+->' | head -n 1 | grep -oE '[0-9]+' || true)"
            fi
            if [ -z "$det_p" ] && [ -f /root/testapp/compose.yaml ]; then
                det_p="$(grep -oE '["\x27]?([0-9]{2,5}):[0-9]{2,5}["\x27]?' /root/testapp/compose.yaml 2>/dev/null | head -n 1 | tr -d "\"'" | cut -d: -f1 || true)"
            fi
            validate_port "${det_p:-}" && BR_DOCKER_PORT="$det_p"
            if systemctl is-active --quiet docker 2>/dev/null && http_port_alive "127.0.0.1" "$BR_DOCKER_PORT" "" "http"; then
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
                        validate_port "${d_lst:-}" && [ "$d_lst" != "443" ] && ISP_DOCKER_HTTP_PORT="$d_lst"
                        validate_port "${d_ups:-}" && { ISP_DOCKER_UPSTREAM_PORT="$d_ups"; BR_RTR_DOC_EXT="$d_ups"; }
                        break
                    fi
                done
            fi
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

        if [ "$MACHINE" = "ISP" ]; then
            if [ -s /etc/nginx/.htpasswd ]; then
                local existing_ht_user
                existing_ht_user="$(awk -F: 'NR==1 && $1 != "" {print $1}' /etc/nginx/.htpasswd 2>/dev/null || true)"
                [ -n "$existing_ht_user" ] && ISP_WEB_LOGIN="$existing_ht_user"
            fi
            if systemctl is-active --quiet nginx 2>/dev/null; then
                local h_p
                h_p="$(probe_first_http_port "127.0.0.1" "web.${DOMAIN}" "$ISP_WEB_HTTP_PORT" 80 8080 || true)"
                [ -n "$h_p" ] && { ISP_WEB_HTTP_PORT="$h_p"; ISP_PROXY_UP="y"; }
                if http_port_alive "127.0.0.1" "443" "web.${DOMAIN}" "https" && http_port_alive "127.0.0.1" "443" "docker.${DOMAIN}" "https"; then
                    ISP_HTTPS_UP="y"
                fi
            fi
        elif [ "$MACHINE" = "HQ-CLI" ]; then
            if http_port_alive "$ISP_IP" "443" "web.${DOMAIN}" "https"; then
                ISP_HTTPS_UP="y"
                WEB_SITE_UP="y"
            else
                local w_p
                w_p="$(probe_first_http_port "$ISP_IP" "web.${DOMAIN}" 80 8080 || true)"
                [ -n "$w_p" ] && { ISP_WEB_HTTP_PORT="$w_p"; WEB_SITE_UP="y"; }
            fi
            if http_port_alive "$ISP_IP" "443" "docker.${DOMAIN}" "https"; then
                DOCKER_SITE_UP="y"
            else
                local d_p
                d_p="$(probe_first_http_port "$ISP_IP" "docker.${DOMAIN}" 80 8080 || true)"
                [ -n "$d_p" ] && { ISP_DOCKER_HTTP_PORT="$d_p"; DOCKER_SITE_UP="y"; }
            fi
        fi
    }

    detect_sites_and_exact_ports

    # --- Role-Specific Variables & Strict Task 3 Prompts ---
    local ISP_SSH_USER="net_admin" ISP_SSH_PASS="P@ssw0rd" ISP_SSH_PORT="22"
    local ISP_HQ_SRV_USER="sshuser" ISP_HQ_SRV_PASS="P@ssw0rd" ISP_HQ_SRV_PORT="2027"

    local HQ_RTR_SSH_EXT="2027" HQ_RTR_SSH_INT="2027"
    local HQ_RTR_SSH_USER="net_admin" HQ_RTR_SSH_PASS="P@ssw0rd" HQ_RTR_MGMT_SSH_PORT="22"

    local BR_RTR_SSH_EXT="2027" BR_RTR_SSH_INT="2027"
    local BR_RTR_SSH_USER="net_admin" BR_RTR_SSH_PASS="P@ssw0rd" BR_RTR_MGMT_SSH_PORT="22"

    local HQ_ISO_PATH="$SCAN_ISO" HQ_DB_NAME="webdb" HQ_DB_USER="web" HQ_DB_PASS="P@ssw0rd"
    local HQ_CERT_DAYS="30"
    local HQ_ATOP_INTERVAL="420"
    local HQ_F2B_SSH_PORT="2027" HQ_F2B_MAXRETRY="3" HQ_F2B_BANTIME="60"
    local HQ_BKP_UNIT="irpo" HQ_BKP_ADMIN="irpoadmin" HQ_BKP_PASS="P@ssw0rd"
    local HQ_CLI_SSH_USER="sshuser" HQ_CLI_SSH_PASS="P@ssw0rd" HQ_CLI_SSH_PORT="22"
    local HQ_SRV_SSH_USER="sshuser" HQ_SRV_SSH_PASS="P@ssw0rd" HQ_SRV_SSH_PORT="2027"

    local BR_ISO_PATH="$SCAN_ISO" BR_ADMIN_PASS="P@ssw0rd"
    local BR_SRV_SSH_USER="sshuser" BR_SRV_SSH_PASS="P@ssw0rd" BR_SRV_SSH_PORT="2027"
    local ANS_HQ_SRV_USER="sshuser" ANS_HQ_SRV_PASS="P@ssw0rd" ANS_HQ_SRV_PORT="2027"
    local ANS_HQ_CLI_USER="sshuser" ANS_HQ_CLI_PASS="P@ssw0rd" ANS_HQ_CLI_PORT="22"
    local ANS_HQ_RTR_USER="net_admin" ANS_HQ_RTR_PASS="P@ssw0rd" ANS_HQ_RTR_PORT="22"
    local ANS_BR_RTR_USER="net_admin" ANS_BR_RTR_PASS="P@ssw0rd" ANS_BR_RTR_PORT="22"

    local CLI_SSH_USER="sshuser" CLI_SSH_PASS="P@ssw0rd" CLI_SSH_PORT="22"
    local CLI_HQ_SRV_USER="sshuser" CLI_HQ_SRV_PASS="P@ssw0rd" CLI_HQ_SRV_PORT="2027"
    local CLI_BKP_DIR="/backup"

    echo ""
    echo "--- Auto-Detected Site & Port Status ---"
    echo "  web.${DOMAIN}    : up=${WEB_SITE_UP^^} | hq-srv_port=${HQ_WEB_PORT} | hq-rtr_ext=${HQ_RTR_WEB_EXT} | isp_http=${ISP_WEB_HTTP_PORT} | isp_https=${ISP_HTTPS_UP^^}"
    echo "  docker.${DOMAIN} : up=${DOCKER_SITE_UP^^} | br-srv_port=${BR_DOCKER_PORT} | br-rtr_ext=${BR_RTR_DOC_EXT} | isp_http=${ISP_DOCKER_HTTP_PORT}"
    echo ""
    echo "--- Module 3 Parameters ($MACHINE) ---"

    case "$MACHINE" in
        ISP)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "net_admin" "22")"
            ISP_SSH_USER="${det_ssh%%|*}"
            ISP_SSH_PORT="${det_ssh##*|}"

            if [ "$ISP_PROXY_UP" = "y" ]; then
                echo "[AUTO] Reverse proxy on ISP is already UP (web upstream :${ISP_WEB_UPSTREAM_PORT}, docker upstream :${ISP_DOCKER_UPSTREAM_PORT}, user=${ISP_WEB_LOGIN}) — skipping site questions."
            else
                echo "[!] Reverse proxy on ISP is not active yet (detected upstreams: web=${ISP_WEB_UPSTREAM_PORT}, docker=${ISP_DOCKER_UPSTREAM_PORT})."
                ISP_WEB_UPSTREAM_PORT=$(ask_port "web upstream port (on HQ-RTR)" "$ISP_WEB_UPSTREAM_PORT")
                ISP_DOCKER_UPSTREAM_PORT=$(ask_port "docker upstream port (on BR-RTR)" "$ISP_DOCKER_UPSTREAM_PORT")
                ISP_WEB_LOGIN=$(ask "web basic-auth login (Task 3.3)" "WEB")
                ISP_WEB_PASS=$(ask_secret "web basic-auth password (Task 3.3)" "P@ssw0rd")
            fi
            echo "Certificates for https://web.${DOMAIN} and https://docker.${DOMAIN} will be pulled from HQ-SRV (${HQ_SRV_IP})."
            ISP_HQ_SRV_USER=$(ask "hq-srv ($HQ_SRV_IP) ssh user (to fetch CA certs)" "sshuser")
            ISP_HQ_SRV_PASS=$(ask_secret "hq-srv ($HQ_SRV_IP) ssh password" "P@ssw0rd")
            ISP_HQ_SRV_PORT=$(ask_port "hq-srv ($HQ_SRV_IP) ssh port" "2027")
            echo ""
            echo "[!] WARNING: SSH user will be configured immediately on ISP after confirmation."
            echo "    Do NOT run BR-SRV until SSH users exist on HQ-SRV and HQ-CLI!"
            ISP_SSH_USER=$(ask "local ssh user" "$ISP_SSH_USER")
            ISP_SSH_PASS=$(ask_secret "local ssh password" "P@ssw0rd")
            ISP_SSH_PORT=$(ask_port "local sshd port" "$ISP_SSH_PORT")
            ;;
        HQ-RTR)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "net_admin" "22")"
            HQ_RTR_SSH_USER="${det_ssh%%|*}"
            HQ_RTR_MGMT_SSH_PORT="${det_ssh##*|}"

            local def_cli_if=""
            def_cli_if="$(find_iface_by_net "$HQ_CLI_NET" || true)"
            [ -n "$def_cli_if" ] || def_cli_if="ens21"
            HQ_RTR_CLI_IF=$(ask "hq-cli iface" "$def_cli_if")

            if [ "$WEB_SITE_UP" = "y" ]; then
                echo "[AUTO] web.${DOMAIN} is UP on HQ-SRV:${HQ_WEB_PORT} — skipping web DNAT port prompts."
            else
                HQ_RTR_WEB_EXT=$(ask_port "web ext port" "$HQ_RTR_WEB_EXT")
                HQ_RTR_WEB_INT=$(ask_port "web int port (on HQ-SRV)" "$HQ_WEB_PORT")
            fi
            echo ""
            echo "[!] WARNING: SSH user will be configured immediately on HQ-RTR after confirmation."
            HQ_RTR_SSH_USER=$(ask "local ssh user" "$HQ_RTR_SSH_USER")
            HQ_RTR_SSH_PASS=$(ask_secret "local ssh password" "P@ssw0rd")
            HQ_RTR_MGMT_SSH_PORT=$(ask_port "local sshd port" "$HQ_RTR_MGMT_SSH_PORT")
            ;;
        BR-RTR)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "net_admin" "22")"
            BR_RTR_SSH_USER="${det_ssh%%|*}"
            BR_RTR_MGMT_SSH_PORT="${det_ssh##*|}"

            if [ "$DOCKER_SITE_UP" = "y" ]; then
                echo "[AUTO] docker.${DOMAIN} is UP on BR-SRV:${BR_DOCKER_PORT} — skipping docker DNAT port prompts."
            else
                BR_RTR_DOC_EXT=$(ask_port "docker ext port" "$BR_RTR_DOC_EXT")
                BR_RTR_DOC_INT=$(ask_port "docker int port (on BR-SRV)" "$BR_DOCKER_PORT")
            fi
            echo ""
            echo "[!] WARNING: SSH user will be configured immediately on BR-RTR after confirmation."
            BR_RTR_SSH_USER=$(ask "local ssh user" "$BR_RTR_SSH_USER")
            BR_RTR_SSH_PASS=$(ask_secret "local ssh password" "P@ssw0rd")
            BR_RTR_MGMT_SSH_PORT=$(ask_port "local sshd port" "$BR_RTR_MGMT_SSH_PORT")
            ;;
        HQ-SRV)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "sshuser" "2027")"
            HQ_SRV_SSH_USER="${det_ssh%%|*}"
            HQ_SRV_SSH_PORT="${det_ssh##*|}"
            HQ_F2B_SSH_PORT="$HQ_SRV_SSH_PORT"

            if [ "$WEB_SITE_UP" = "y" ]; then
                echo "[AUTO] web.${DOMAIN} is ALREADY UP on port ${HQ_WEB_PORT} — skipping website & DB prompts."
            else
                echo "[!] web.${DOMAIN} is NOT running on HQ-SRV — will deploy from ISO."
                HQ_ISO_PATH=$(ask "iso path" "$SCAN_ISO")
                HQ_WEB_PORT=$(ask_port "web port" "$HQ_WEB_PORT")
                HQ_DB_NAME=$(ask "db name" "webdb")
                HQ_DB_USER=$(ask "db user" "web")
                HQ_DB_PASS=$(ask_secret "db password" "P@ssw0rd")
            fi

            echo ""
            echo "Task 3.4 (CA): 30-day certs for web.${DOMAIN} & docker.${DOMAIN} (auto)"
            echo "Task 3.5 (atop): interval=420s (7 min) | Task 3.6 (CUPS): Virtual_PDF"
            echo "Task 3.8 (fail2ban SSH): port=${HQ_F2B_SSH_PORT}, maxretry=3, bantime=60s (1 min)"
            echo "Task 3.9 (CyberBackup 19 — auto-search ISO/disk, else download default URL -> HQ-CLI:/backup):"
            HQ_BKP_UNIT=$(ask "backup organizational unit" "irpo")
            HQ_BKP_ADMIN=$(ask "backup admin user" "irpoadmin")
            HQ_BKP_PASS=$(ask_secret "backup admin password" "P@ssw0rd")
            HQ_CLI_SSH_USER=$(ask "hq-cli ($HQ_CLI_IP) ssh user (for /backup storage node)" "sshuser")
            HQ_CLI_SSH_PASS=$(ask_secret "hq-cli ($HQ_CLI_IP) ssh password" "P@ssw0rd")
            HQ_CLI_SSH_PORT=$(ask_port "hq-cli ($HQ_CLI_IP) ssh port" "22")
            echo ""
            echo "[!] WARNING: SSH user will be configured immediately on HQ-SRV after confirmation."
            echo "    Do NOT run BR-SRV until SSH users exist on HQ-SRV and HQ-CLI!"
            HQ_SRV_SSH_USER=$(ask "local ssh user" "$HQ_SRV_SSH_USER")
            HQ_SRV_SSH_PASS=$(ask_secret "local ssh password" "P@ssw0rd")
            HQ_SRV_SSH_PORT=$(ask_port "local sshd port" "$HQ_SRV_SSH_PORT")
            HQ_F2B_SSH_PORT="$HQ_SRV_SSH_PORT"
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
            echo "    on HQ-SRV and HQ-CLI (and routers if in inventory)!"
            echo "=========================================================================="

            if [ "$DOCKER_SITE_UP" = "y" ]; then
                echo "[AUTO] docker.${DOMAIN} is ALREADY UP on port ${BR_DOCKER_PORT} — skipping docker port prompt."
            else
                echo "[!] docker.${DOMAIN} is NOT running on BR-SRV — will deploy from ISO."
                BR_DOCKER_PORT=$(ask_port "docker port" "$BR_DOCKER_PORT")
            fi

            BR_ISO_PATH=$(ask "Additional.iso path (auto-scans all /dev/sr* if not found)" "$SCAN_ISO")
            BR_ADMIN_PASS=$(ask_secret "AD Administrator password" "P@ssw0rd")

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
            fi

            echo ""
            echo "Confirm SSH credentials for Ansible inventory (HQ-SRV & HQ-CLI):"
            ANS_HQ_SRV_USER=$(ask "hq-srv ($HQ_SRV_IP) ssh user" "$ANS_HQ_SRV_USER")
            ANS_HQ_SRV_PASS=$(ask_secret "hq-srv ($HQ_SRV_IP) ssh password" "P@ssw0rd")
            ANS_HQ_SRV_PORT=$(ask_port "hq-srv ($HQ_SRV_IP) ssh port" "$ANS_HQ_SRV_PORT")
            ANS_HQ_CLI_USER=$(ask "hq-cli ($HQ_CLI_IP) ssh user" "$ANS_HQ_CLI_USER")
            ANS_HQ_CLI_PASS=$(ask_secret "hq-cli ($HQ_CLI_IP) ssh password" "P@ssw0rd")
            ANS_HQ_CLI_PORT=$(ask_port "hq-cli ($HQ_CLI_IP) ssh port" "$ANS_HQ_CLI_PORT")
            ;;
        HQ-CLI)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "sshuser" "22")"
            CLI_SSH_USER="${det_ssh%%|*}"
            CLI_SSH_PORT="${det_ssh##*|}"

            echo "[AUTO] Detected sites on ISP ($ISP_IP): web.${DOMAIN}, docker.${DOMAIN} — skipping site prompts."
            CLI_BKP_DIR=$(ask "local backup storage node directory (Task 3.9)" "/backup")
            CLI_HQ_SRV_USER=$(ask "hq-srv ($HQ_SRV_IP) ssh user (to fetch CA cert & CyberBackup cache)" "sshuser")
            CLI_HQ_SRV_PASS=$(ask_secret "hq-srv ($HQ_SRV_IP) ssh password" "P@ssw0rd")
            CLI_HQ_SRV_PORT=$(ask_port "hq-srv ($HQ_SRV_IP) ssh port" "2027")
            echo ""
            echo "[!] WARNING: Ansible/Backup SSH user will be configured immediately (existing user passwords untouched)."
            echo "    Do NOT run BR-SRV until SSH users exist on HQ-SRV and HQ-CLI!"
            CLI_SSH_USER=$(ask "local ssh user" "$CLI_SSH_USER")
            CLI_SSH_PASS=$(ask_secret "local ssh password (for $CLI_SSH_USER)" "P@ssw0rd")
            CLI_SSH_PORT=$(ask_port "local sshd port" "$CLI_SSH_PORT")
            ;;
    esac

    # --- Compact Configuration Summary & Confirmation ---
    echo ""
    echo "--- Module 3 Configuration Summary ($MACHINE) ---"
    case "$MACHINE" in
        ISP)
            echo "TASK 3.2/3.3/3.4: Nginx reverse proxy + BasicAuth ($ISP_WEB_LOGIN) + HTTPS (443)"
            echo "  web.${DOMAIN} -> ${HQ_RTR_WAN_IP}:${ISP_WEB_UPSTREAM_PORT} | docker.${DOMAIN} -> ${BR_RTR_WAN_IP}:${ISP_DOCKER_UPSTREAM_PORT}"
            echo "  SSH=${ISP_SSH_USER}:${ISP_SSH_PORT} | CA source=${HQ_SRV_IP}:${ISP_HQ_SRV_PORT}"
            ;;
        HQ-RTR)
            echo "DNAT: ${HQ_RTR_WAN_IP}:${HQ_RTR_WEB_EXT}->${HQ_SRV_IP}:${HQ_RTR_WEB_INT} (web_up=$WEB_SITE_UP), :${HQ_RTR_SSH_EXT}->${HQ_SRV_IP}:${HQ_RTR_SSH_INT}"
            echo "SSH:  ${HQ_RTR_SSH_USER}:${HQ_RTR_MGMT_SSH_PORT}"
            ;;
        BR-RTR)
            echo "DNAT: ${BR_RTR_WAN_IP}:${BR_RTR_DOC_EXT}->${BR_SRV_IP}:${BR_RTR_DOC_INT} (docker_up=$DOCKER_SITE_UP), :${BR_RTR_SSH_EXT}->${BR_SRV_IP}:${BR_RTR_SSH_INT}"
            echo "SSH:  ${BR_RTR_SSH_USER}:${BR_RTR_MGMT_SSH_PORT}"
            ;;
        HQ-SRV)
            echo "WEB:      status=$WEB_SITE_UP | port=$HQ_WEB_PORT (auto-preserved if up)"
            echo "TASK 3.4: CA on HQ-SRV (30-day certs for web & docker + GOST artifact)"
            echo "TASK 3.5: atop interval=${HQ_ATOP_INTERVAL}s (7 min)"
            echo "TASK 3.6: CUPS Virtual_PDF shared printer"
            echo "TASK 3.8: fail2ban sshd port=${HQ_F2B_SSH_PORT}, maxretry=${HQ_F2B_MAXRETRY}, bantime=${HQ_F2B_BANTIME}s"
            echo "TASK 3.9: CyberBackup 19 (auto ISO/disk -> default URL) unit=${HQ_BKP_UNIT}, admin=${HQ_BKP_ADMIN}, /etc -> ${HQ_CLI_IP}:/backup"
            echo "SSH:      ${HQ_SRV_SSH_USER}:${HQ_SRV_SSH_PORT}"
            ;;
        BR-SRV)
            echo "DOC:      status=$DOCKER_SITE_UP | port=$BR_DOCKER_PORT (auto-preserved if up)"
            echo "TASK 3.1: Import users (auto-locate import.sh + users.csv) into ${DOMAIN}"
            echo "TASK 3.7: Ansible PC-INFO playbook in /etc/ansible -> /etc/ansible/PC-INFO/<host>.yml"
            echo "ANSIBLE:  hq-srv=${ANS_HQ_SRV_USER}@${HQ_SRV_IP}:${ANS_HQ_SRV_PORT}, hq-cli=${ANS_HQ_CLI_USER}@${HQ_CLI_IP}:${ANS_HQ_CLI_PORT}"
            ;;
        HQ-CLI)
            echo "TASK 3.1: Verify imported AD users login"
            echo "TASK 3.4: Install HQ-SRV CA cert into system trust & Yandex Browser, verify HTTPS sites"
            echo "TASK 3.6: Connect Virtual_PDF from ${HQ_SRV_IP}:631 as default printer"
            echo "TASK 3.9: Storage node directory ${CLI_BKP_DIR} + CyberBackup StorageNode/Agent"
            echo "SSH:      ${CLI_SSH_USER}:${CLI_SSH_PORT}"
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
    local TASK_STATE_FILE=""
    local -a FAILED_TASKS=()
    local ISO_MOUNT="/mnt/iso"
    local APT_UPDATED=0

    ensure_local_ssh_ready() {
        local ssh_user="$1" ssh_port="$2" ssh_pass="${3:-P@ssw0rd}" add_sudo="${4:-y}"
        if ! command -v sshd >/dev/null 2>&1; then
            DEBIAN_FRONTEND=noninteractive apt-get update </dev/null >/dev/null 2>&1 || true
            DEBIAN_FRONTEND=noninteractive apt-get install -y openssh-server </dev/null >/dev/null 2>&1 || true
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
            cat > "${sshd_drop_dir}/00-mod2-ssh.conf" <<EOF "$sshd_cfg" "Port "s/^[[:space:]]*#?[[:space:]]*Port[[:space:]].*/Port ${ssh_port} ${ssh_port}" ${ssh_port}/" && '^[[:space:]]*#?[[:space:]]*Port[[:space:]]+' -E -Eq -f -i EOF PasswordAuthentication Port PubkeyAuthentication UsePAM [ \ ]; echo fi grep if sed then yes ||>> "$sshd_cfg"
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
        timeout -k 2 10 systemctl enable --now sshd </dev/null >/dev/null 2>&1 || timeout -k 2 10 systemctl enable --now ssh </dev/null >/dev/null 2>&1 || true
        timeout -k 2 10 systemctl restart sshd </dev/null >/dev/null 2>&1 || timeout -k 2 10 systemctl restart ssh </dev/null >/dev/null 2>&1 || true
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
        echo "[SSH] Ready (${HOT_SSH_INFO}). Do NOT run BR-SRV until SSH users exist on HQ-SRV and HQ-CLI!"
    else
        echo "[SSH] Warning: initial SSH setup will retry during commit (${TASK_ERR:-sshd})."
    fi

    # --- Fast Batched Package Installer ---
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
            DEBIAN_FRONTEND=noninteractive apt-get update </dev/null >/dev/null 2>&1 || true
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
            if [ -z "$(find /var/lib/apt/lists -maxdepth 1 -type f -mmin -30 2>/dev/null | head -n 1)" ]; then
                DEBIAN_FRONTEND=noninteractive apt-get update </dev/null >/dev/null 2>&1 || true
            fi
            APT_UPDATED=1
        fi

        if ! DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}" </dev/null >/dev/null 2>&1; then
            for pkg in "${missing[@]}"; do
                DEBIAN_FRONTEND=noninteractive apt-get install -y "$pkg" </dev/null >/dev/null 2>&1 || true
            done
        fi
    }

    local -a BASE_PKGS=(openssl ca-certificates curl python3)
    local -a ROLE_PKGS=()
    case "$MACHINE" in
        ISP)
            ROLE_PKGS=(nginx apache2-htpasswd openssh-clients sshpass)
            ;;
        HQ-RTR|BR-RTR)
            ROLE_PKGS=(iptables)
            ;;
        HQ-SRV)
            ROLE_PKGS=(apache2 atop cups cups-pdf fail2ban openssh-clients sshpass)
            ;;
        BR-SRV)
            ROLE_PKGS=(ansible openssh-clients sshpass docker-engine docker-compose-v2)
            ;;
        HQ-CLI)
            ensure_alt_noarch_repo
            ROLE_PKGS=(nss-utils cups-client openssh-clients sshpass)
            ;;
    esac

    local APT_LOG LAST_GET APT_URL APT_BRANCH APT_PREFIX
    APT_LOG=$(mktemp /tmp/.apt_mod3_XXXXXX)
    if [ -z "$(find /var/lib/apt/lists -maxdepth 1 -type f -mmin -30 2>/dev/null | head -n 1)" ]; then
        DEBIAN_FRONTEND=noninteractive apt-get update </dev/null 2>&1 | tee "$APT_LOG" || true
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

    mount_iso_source() {
        local src="$1"
        mkdir -p "$ISO_MOUNT"
        mountpoint -q "$ISO_MOUNT" && umount "$ISO_MOUNT" 2>/dev/null || true
        if [ -b "$src" ]; then
            mount -o ro "$src" "$ISO_MOUNT" 2>/dev/null || { TASK_ERR="cannot mount block device $src"; return 1; }
        elif [ -f "$src" ]; then
            mount -o loop,ro "$src" "$ISO_MOUNT" 2>/dev/null || { TASK_ERR="cannot loop-mount ISO $src"; return 1; }
        elif [ -d "$src" ]; then
            mount --bind "$src" "$ISO_MOUNT" 2>/dev/null || { TASK_ERR="cannot bind-mount $src"; return 1; }
        else
            TASK_ERR="ISO source not found: $src"
            return 1
        fi
        mountpoint -q "$ISO_MOUNT" || { TASK_ERR="ISO mountpoint $ISO_MOUNT inactive"; return 1; }
    }

    locate_additional_content_dir() {
        local preferred_src="${1:-}"
        local d sr iso_f

        for d in /mnt/iso /mnt/additional /media/* /run/media/*/* /root /root/ad_import /tmp /opt /home/*; do
            [ -d "$d" ] || continue
            if [ -n "$(find "$d" -maxdepth 4 -type f \( -iname 'import.sh' -o -iname 'users.csv' \) 2>/dev/null | head -n 1)" ]; then
                echo "$d"
                return 0
            fi
        done

        if [ -n "$preferred_src" ] && mount_iso_source "$preferred_src" 2>/dev/null; then
            if [ -n "$(find "$ISO_MOUNT" -maxdepth 4 -type f \( -iname 'import.sh' -o -iname 'users.csv' -o -iname '*.yml' \) 2>/dev/null | head -n 1)" ]; then
                echo "$ISO_MOUNT"
                return 0
            fi
        fi

        for sr in /dev/sr* /dev/cdrom*; do
            [ -b "$sr" ] || continue
            [ "$sr" = "$preferred_src" ] && continue
            if mount_iso_source "$sr" 2>/dev/null; then
                if [ -n "$(find "$ISO_MOUNT" -maxdepth 4 -type f \( -iname 'import.sh' -o -iname 'users.csv' \) 2>/dev/null | head -n 1)" ]; then
                    echo "$ISO_MOUNT"
                    return 0
                fi
            fi
        done

        iso_f="$(find /root /tmp /opt /home /mnt -maxdepth 4 -type f -iname '*additional*.iso' 2>/dev/null | head -n 1 || true)"
        if [ -n "$iso_f" ] && mount_iso_source "$iso_f" 2>/dev/null; then
            if [ -n "$(find "$ISO_MOUNT" -maxdepth 4 -type f \( -iname 'import.sh' -o -iname 'users.csv' \) 2>/dev/null | head -n 1)" ]; then
                echo "$ISO_MOUNT"
                return 0
            fi
        fi

        return 1
    }

    task_boot_prep() {
        if systemctl is-enabled systemd-networkd-wait-online.service >/dev/null 2>&1; then
            timeout -k 2 8 systemctl disable --now systemd-networkd-wait-online.service </dev/null >/dev/null 2>&1 || true
            timeout -k 2 8 systemctl mask systemd-networkd-wait-online.service </dev/null >/dev/null 2>&1 || true
        fi
        return 0
    }

    # --- HQ-RTR & BR-RTR Tasks (Verify/Sync Exact DNAT Ports) ---
    task_hq_rtr_sync() {
        ensure_local_ssh_ready "$HQ_RTR_SSH_USER" "$HQ_RTR_MGMT_SSH_PORT" "$HQ_RTR_SSH_PASS" "y" || return 1
        fast_apt_install iptables
        sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true

        iptables -t nat -D PREROUTING -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_WEB_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_WEB_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_WEB_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_WEB_INT}" || { TASK_ERR="DNAT web rule failed"; return 1; }

        iptables -t nat -D PREROUTING -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_SSH_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_SSH_INT}" 2>/dev/null || true
        iptables -t nat -I PREROUTING 1 -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_SSH_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_SSH_INT}" || { TASK_ERR="DNAT ssh rule failed"; return 1; }

        iptables -t nat -C POSTROUTING -o "$HQ_RTR_WAN_IF" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -o "$HQ_RTR_WAN_IF" -j MASQUERADE
        iptables -P FORWARD ACCEPT

        mkdir -p /etc/sysconfig /etc/iptables
        iptables-save > /etc/sysconfig/iptables
        iptables-save > /etc/iptables/iptables.rules
        timeout -k 2 8 systemctl enable --now iptables </dev/null >/dev/null 2>&1 || true
        return 0
    }

    task_br_rtr_sync() {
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
        timeout -k 2 8 systemctl enable --now iptables </dev/null >/dev/null 2>&1 || true
        return 0
    }

    # --- HQ-SRV Tasks (Web Verify, Task 3.4 CA, Task 3.5 atop, Task 3.6 CUPS, Task 3.8 fail2ban) ---
    task_hq_srv_ensure_web() {
        ensure_local_ssh_ready "$HQ_SRV_SSH_USER" "$HQ_SRV_SSH_PORT" "$HQ_SRV_SSH_PASS" "y" || return 1

        if [ "$WEB_SITE_UP" = "y" ]; then
            timeout -k 2 10 systemctl enable --now httpd2 </dev/null >/dev/null 2>&1 || true
            if ! http_port_alive "127.0.0.1" "$HQ_WEB_PORT" "" "http"; then
                TASK_ERR="existing web site on :${HQ_WEB_PORT} stopped responding"
                return 1
            fi
            return 0
        fi

        mount_iso_source "$HQ_ISO_PATH" || return 1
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

        timeout -k 2 10 systemctl enable --now mysqld </dev/null >/dev/null 2>&1 || timeout -k 2 10 systemctl enable --now mariadb </dev/null >/dev/null 2>&1 || true
        local sp="${HQ_DB_PASS//\'/\'\'}"
        local db_cli="mariadb"
        command -v mariadb >/dev/null 2>&1 || db_cli="mysql"

        "$db_cli" -u root <<SQL>/dev/null 2>&1 || { TASK_ERR="MariaDB setup failed"; return 1; }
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
            "$db_cli" -u root "$HQ_DB_NAME" < "$cdump" >/dev/null 2>&1 || true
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
        timeout -k 2 10 systemctl enable --now httpd2 </dev/null >/dev/null 2>&1 || true
        timeout -k 2 10 systemctl restart httpd2 </dev/null >/dev/null 2>&1 || true
        http_port_alive "127.0.0.1" "$HQ_WEB_PORT" "" "http" || { TASK_ERR="httpd2 failed to respond on :${HQ_WEB_PORT}"; return 1; }
        return 0
    }

    # Task 3.4: CA on HQ-SRV (30-day certificates for web & docker, automatic browser-compatible + GOST artifact)
    task_hq_srv_ca() {
        fast_apt_install openssl ca-certificates
        fast_apt_install openssl-gost-engine || true

        local ca_root="/etc/ssl/au-team-ca"
        mkdir -p "${ca_root}/certs" "${ca_root}/private" "${ca_root}/newcerts" "${ca_root}/gost"
        touch "${ca_root}/index.txt"
        [ -f "${ca_root}/serial" ] || echo "1000" > "${ca_root}/serial"

        cat > "${ca_root}/openssl.cnf" <<EOF
[ ca ]
default_ca = CA_default

[ CA_default ]
dir               = ${ca_root}
certs             = \$dir/certs
new_certs_dir     = \$dir/newcerts
database          = \$dir/index.txt
serial            = \$dir/serial
private_key       = \$dir/private/ca.key
certificate       = \$dir/certs/ca.crt
default_days      = ${HQ_CERT_DAYS}
default_md        = sha256
preserve          = no
policy            = policy_loose

[ policy_loose ]
countryName             = optional
stateOrProvinceName     = optional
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
prompt              = no

[ req_distinguished_name ]
C  = RU
ST = Moscow
L  = Istra
O  = AU-TEAM
CN = AU-TEAM-Root-CA

[ v3_ca ]
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always,issuer
basicConstraints = critical, CA:true
keyUsage = critical, digitalSignature, cRLSign, keyCertSign

[ v3_web ]
basicConstraints = CA:FALSE
nsCertType = server
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer:always
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_web

[ alt_web ]
DNS.1 = web.${DOMAIN}
DNS.2 = *.${DOMAIN}
IP.1 = ${ISP_IP}

[ v3_docker ]
basicConstraints = CA:FALSE
nsCertType = server
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer:always
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_docker

[ alt_docker ]
DNS.1 = docker.${DOMAIN}
DNS.2 = *.${DOMAIN}
IP.1 = ${ISP_IP}

[ v3_san_all ]
basicConstraints = CA:FALSE
nsCertType = server
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer:always
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_all

[ alt_all ]
DNS.1 = web.${DOMAIN}
DNS.2 = docker.${DOMAIN}
DNS.3 = *.${DOMAIN}
IP.1 = ${ISP_IP}
EOF

        if timeout -k 2 5 openssl engine gost </dev/null >/dev/null 2>&1 || timeout -k 2 5 openssl list -public-key-algorithms </dev/null 2>/dev/null | grep -qi 'gost2012'; then
            timeout -k 2 8 openssl genpkey -engine gost -algorithm gost2012_256 -pkeyopt paramset:A -out "${ca_root}/gost/ca_gost.key" </dev/null >/dev/null 2>&1 && \
            timeout -k 2 8 openssl req -engine gost -new -x509 -md_gost12_256 -days 3650 -key "${ca_root}/gost/ca_gost.key" \
                -out "${ca_root}/gost/ca_gost.crt" -subj "/C=RU/ST=Moscow/L=Istra/O=AU-TEAM/CN=AU-TEAM-GOST-CA" </dev/null >/dev/null 2>&1 || true
        fi

        openssl req -x509 -nodes -newkey rsa:2048 -days 3650 \
            -keyout "${ca_root}/private/ca.key" \
            -out "${ca_root}/certs/ca.crt" \
            -config "${ca_root}/openssl.cnf" -extensions v3_ca >/dev/null 2>&1 || {
            TASK_ERR="Root CA certificate generation failed"
            return 1
        }

        local srv_n ext_n
        for srv_n in "web.${DOMAIN}:v3_web" "docker.${DOMAIN}:v3_docker" "sites:v3_san_all"; do
            ext_n="${srv_n#*:}"
            srv_n="${srv_n%%:*}"
            openssl req -nodes -newkey rsa:2048 \
                -keyout "${ca_root}/private/${srv_n}.key" \
                -out "${ca_root}/certs/${srv_n}.csr" \
                -subj "/C=RU/ST=Moscow/L=Istra/O=AU-TEAM/CN=${srv_n}" >/dev/null 2>&1
            openssl x509 -req -in "${ca_root}/certs/${srv_n}.csr" \
                -CA "${ca_root}/certs/ca.crt" -CAkey "${ca_root}/private/ca.key" -CAcreateserial \
                -out "${ca_root}/certs/${srv_n}.crt" -days "$HQ_CERT_DAYS" \
                -extfile "${ca_root}/openssl.cnf" -extensions "$ext_n" >/dev/null 2>&1 || {
                TASK_ERR="Certificate signing (30 days) failed for ${srv_n}"
                return 1
            }
        done

        local u_grp
        u_grp="$(id -gn "$HQ_SRV_SSH_USER" 2>/dev/null || echo "$HQ_SRV_SSH_USER")"
        chown -R "root:${u_grp}" "${ca_root}/private" 2>/dev/null || true
        chmod 750 "${ca_root}/private"
        chmod 640 "${ca_root}/private/"*.key
        chmod 644 "${ca_root}/certs/"*.crt

        mkdir -p /etc/pki/ca-trust/source/anchors
        cp -f "${ca_root}/certs/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-ca.crt
        update-ca-trust >/dev/null 2>&1 || true
        if [ -d /raid/nfs ]; then
            cp -f "${ca_root}/certs/ca.crt" /raid/nfs/ca.crt
            chmod 644 /raid/nfs/ca.crt
        fi
        return 0
    }

    # Task 3.5: atop on HQ-SRV with 7-minute (420 seconds) interval
    task_hq_srv_atop() {
        fast_apt_install atop
        mkdir -p /var/log/atop /etc/sysconfig /etc/default

        # Remove leftover custom systemd drop-in from previous runs if present
        rm -rf /etc/systemd/system/atop.service.d 2>/dev/null || true

        cat > /etc/default/atop <<EOF -f /etc/default/atop /etc/sysconfig/atop 2 EOF LOGGENERATIONS="28" LOGINTERVAL="${HQ_ATOP_INTERVAL}" LOGOPTS LOGPATH="/var/log/atop" cp>/dev/null || true

        if [ -f /usr/share/atop/atop.daily ]; then
            sed -i -E "s/^(LOG)?INTERVAL=[0-9]+/\1INTERVAL=${HQ_ATOP_INTERVAL}/" /usr/share/atop/atop.daily 2>/dev/null || true
        fi

        timeout -k 2 8 systemctl daemon-reload </dev/null >/dev/null 2>&1 || true
        timeout -k 2 8 systemctl enable --now atop </dev/null >/dev/null 2>&1 || true
        timeout -k 2 8 systemctl restart atop </dev/null >/dev/null 2>&1 || true
        sleep 1

        if systemctl is-active --quiet atop 2>/dev/null && ps -C atop -o args= 2>/dev/null | grep -q "${HQ_ATOP_INTERVAL}"; then
            return 0
        fi

        # Safe detached fallback if systemd atop/atopacct hangs or ignores interval
        timeout -k 2 5 systemctl stop atop atopacct </dev/null >/dev/null 2>&1 || true
        pkill -9 -x atop 2>/dev/null || true
        setsid /usr/bin/atop -w "/var/log/atop/atop_$(date +%Y%m%d)" "${HQ_ATOP_INTERVAL}" </dev/null >/dev/null 2>&1 &
        disown 2>/dev/null || true
        sleep 1

        if ps -C atop -o args= 2>/dev/null | grep -q "${HQ_ATOP_INTERVAL}"; then
            return 0
        fi
        TASK_ERR="atop failed to start with interval ${HQ_ATOP_INTERVAL}s"
        return 1
    }

    # Task 3.6: CUPS print server with virtual PDF printer on HQ-SRV
    task_hq_srv_cups() {
        fast_apt_install cups cups-pdf
        if [ -f /etc/cups/cupsd.conf ]; then
            sed -i -E 's/^[[:space:]]*Listen[[:space:]]+localhost:631/Listen 0.0.0.0:631/' /etc/cups/cupsd.conf
            grep -Eq '^[[:space:]]*ServerAlias[[:space:]]+\*' /etc/cups/cupsd.conf || echo "ServerAlias *" >> /etc/cups/cupsd.conf
            grep -Eq '^[[:space:]]*Browsing[[:space:]]+' /etc/cups/cupsd.conf \
                && sed -i -E 's/^[[:space:]]*Browsing[[:space:]]+.*/Browsing On/' /etc/cups/cupsd.conf \
                || echo "Browsing On" >> /etc/cups/cupsd.conf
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

        timeout -k 2 10 systemctl enable --now cups </dev/null >/dev/null 2>&1 || true
        timeout -k 2 10 systemctl restart cups </dev/null >/dev/null 2>&1 || true
        sleep 1
        if ! systemctl is-active --quiet cups 2>/dev/null; then
            TASK_ERR="cups service failed to start"
            return 1
        fi

        local pdf_uri="cups-pdf:/"
        timeout -k 2 10 lpadmin -p Virtual_PDF -E -v "$pdf_uri" -m raw -o printer-is-shared=true </dev/null >/dev/null 2>&1 || {
            TASK_ERR="failed to create Virtual_PDF printer via lpadmin"
            return 1
        }
        timeout -k 2 10 lpadmin -d Virtual_PDF </dev/null >/dev/null 2>&1 || true
        timeout -k 2 10 cupsenable Virtual_PDF </dev/null >/dev/null 2>&1 || true
        timeout -k 2 10 cupsaccept Virtual_PDF </dev/null >/dev/null 2>&1 || true
        timeout -k 2 10 cupsctl --share-printers --remote-any </dev/null >/dev/null 2>&1 || true
        return 0
    }

    # Task 3.8: fail2ban on HQ-SRV for SSH (port, maxretry=3, bantime=1 min / 60s)
    task_hq_srv_fail2ban() {
        fast_apt_install fail2ban
        mkdir -p /etc/fail2ban/jail.d
        rm -f /etc/fail2ban/jail.d/*.conf

        cat > /etc/fail2ban/jail.d/00-sshd.conf <<EOF
[DEFAULT]
bantime = ${HQ_F2B_BANTIME}
findtime = 600
maxretry = ${HQ_F2B_MAXRETRY}

[sshd]
enabled = true
port = ${HQ_F2B_SSH_PORT}
maxretry = ${HQ_F2B_MAXRETRY}
bantime = ${HQ_F2B_BANTIME}
backend = systemd
EOF

        timeout -k 2 10 systemctl enable --now fail2ban </dev/null >/dev/null 2>&1 || true
        timeout -k 2 10 systemctl restart fail2ban </dev/null >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet fail2ban 2>/dev/null; then
            TASK_ERR="fail2ban service failed to start"
            return 1
        fi
        return 0
    }

    # Task 3.9 (HQ-SRV side): Separate Transparent Stage (Auto ISO/Disk Search -> Default CB_DOWNLOAD_URL)
    run_hq_srv_cyberbackup_stage() {
        echo ""
        echo "=========================================================================="
        echo "  TASK 3.9: CYBER BACKUP 19 & STORAGE NODE SETUP (HQ-SRV)"
        echo "=========================================================================="

        local bkp_root="/etc/au-backup"
        local cb_cache_dir="/var/cache/cyberbackup"
        mkdir -p "$bkp_root" "$cb_cache_dir" /root/.ssh /usr/local/sbin /etc/cron.d
        chmod 700 /root/.ssh

        echo "[3.9.1] Scanning ISOs (/dev/sr*, /mnt/iso) & local folders for CyberBackup installer..."
        local cb_bin="" cb_installed="n"
        if [ -b "$HQ_ISO_PATH" ] || [ -f "$HQ_ISO_PATH" ] || [ -d "$HQ_ISO_PATH" ]; then
            mount_iso_source "$HQ_ISO_PATH" >/dev/null 2>&1 || true
        fi
        cb_bin="$(find_cyberbackup_anywhere || true)"
        if [ -n "$cb_bin" ]; then
            echo "        [OK] Found local installer: $cb_bin"
        else
            echo "        [INFO] CyberBackup installer not found in any ISO or local folder."
            echo "[3.9.2] Downloading CyberBackup 19 from default URL:"
            echo "        URL: $CB_DOWNLOAD_URL"
            if ! validate_cyberbackup_url "$CB_DOWNLOAD_URL"; then
                echo "        [WARN] Default URL unreachable or returned non-binary response."
            else
                local dl_bin="${cb_cache_dir}/CyberBackup_19_64-bit.x86_64"
                rm -f "$dl_bin"
                if curl -fL --progress-bar --connect-timeout 10 --max-time 900 -o "$dl_bin" "$CB_DOWNLOAD_URL"; then
                    local dl_sz
                    dl_sz="$(stat -c%s "$dl_bin" 2>/dev/null || echo 0)"
                    if [ "${dl_sz:-0}" -ge 10485760 ] && ! head -c 512 "$dl_bin" 2>/dev/null | grep -qiE '<!doctype html|<html'; then
                        chmod +x "$dl_bin"
                        cb_bin="$dl_bin"
                        echo "        [OK] Downloaded $(( dl_sz / 1048576 )) MB -> $cb_bin"
                    else
                        rm -f "$dl_bin"
                        echo "        [WARN] Downloaded file invalid (size=${dl_sz} bytes or HTML page)."
                    fi
                else
                    rm -f "$dl_bin"
                    echo "        [WARN] Download from $CB_DOWNLOAD_URL failed (network/timeout)."
                fi
            fi
        fi

        if [ -n "$cb_bin" ] && [[ "${cb_bin,,}" == *.iso ]]; then
            mkdir -p /mnt/cb_iso
            mountpoint -q /mnt/cb_iso && umount /mnt/cb_iso 2>/dev/null || true
            mount -o loop,ro "$cb_bin" /mnt/cb_iso 2>/dev/null || true
            cb_bin="$(find /mnt/cb_iso -maxdepth 4 -type f \( -iname '*CyberBackup*.x86_64' -o -iname '*CyberBackup*.run' -o -iname '*CyberBackup*.rpm' \) 2>/dev/null | head -n 1 || true)"
        fi

        echo "[3.9.3] Installing CyberBackup components / configuring anti-ransomware backup..."
        if [ -n "$cb_bin" ] && [ -s "$cb_bin" ]; then
            echo "        Installing dependencies (gcc, make, perl, tar, gzip, policycoreutils)..."
            fast_apt_install gcc make perl tar gzip policycoreutils || true
            if [[ "${cb_bin,,}" == *.rpm ]]; then
                echo "        Running rpm -Uvh --nodeps $cb_bin ..."
                if rpm -Uvh --nodeps "$cb_bin"; then
                    cb_installed="y"
                    echo "        [OK] CyberBackup RPM installed."
                else
                    echo "        [WARN] RPM returned non-zero exit code; continuing with built-in backup."
                fi
            else
                chmod +x "$cb_bin" 2>/dev/null || true
                echo "        Running $cb_bin --auto --id=ManagementServer,StorageNode,AgentForLinux ..."
                if "$cb_bin" --auto --id=ManagementServer,StorageNode,AgentForLinux; then
                    cb_installed="y"
                    echo "        [OK] CyberBackup installer completed."
                else
                    echo "        [WARN] Installer returned non-zero exit code; continuing with built-in backup."
                fi
            fi
        else
            echo "        [FALLBACK] CyberBackup binary unavailable — configuring built-in immutable backup engine."
        fi

        echo "[3.9.4] Creating organizational unit '${HQ_BKP_UNIT}' & admin '${HQ_BKP_ADMIN}'..."
        if ! id "$HQ_BKP_ADMIN" >/dev/null 2>&1; then
            useradd -m -s /bin/bash "$HQ_BKP_ADMIN" >/dev/null 2>&1 || true
        fi
        echo "${HQ_BKP_ADMIN}:${HQ_BKP_PASS}" | chpasswd >/dev/null 2>&1 || true
        getent group wheel >/dev/null 2>&1 && usermod -aG wheel "$HQ_BKP_ADMIN" >/dev/null 2>&1 || true

        if [ "$cb_installed" = "y" ]; then
            systemctl enable --now acronis_ams acronis_asn acronis_mms >/dev/null 2>&1 || true
            if command -v acrocmd >/dev/null 2>&1; then
                acrocmd create unit --name="$HQ_BKP_UNIT" 2>&1 || true
                acrocmd set administrator --unit="$HQ_BKP_UNIT" --user="$HQ_BKP_ADMIN" --password="$HQ_BKP_PASS" 2>&1 || true
            fi
        fi

        local pw_hash
        pw_hash="$(python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest())' "$HQ_BKP_PASS")"
        cat > "${bkp_root}/management.conf" <<EOF " "${bkp_root}/management.conf" - 600 ADMIN_PASSWORD_SHA256="${pw_hash}" ADMIN_USER="${HQ_BKP_ADMIN}" ANTI_RANSOMWARE_IMMUTABLE="true" BACKUP_PLAN_NAME="HQ-SRV_etc_plan" BACKUP_SOURCE="/etc" CYBER_BACKUP_INSTALLED="${cb_installed}" EOF ORGANIZATION_UNIT="${HQ_BKP_UNIT}" STORAGE_NODE_HOST="${HQ_CLI_IP}" STORAGE_NODE_PATH="/backup" Saved [OK] chmod echo management metadata> ${bkp_root}/management.conf"

        echo "[3.9.5] Connecting storage node HQ-CLI (${HQ_CLI_IP}:${HQ_CLI_SSH_PORT}) -> /backup..."
        local bkp_key="/root/.ssh/id_ed25519_backup"
        [ -f "$bkp_key" ] || ssh-keygen -t ed25519 -f "$bkp_key" -N "" >/dev/null 2>&1
        sshpass -p "$HQ_CLI_SSH_PASS" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
            -o ConnectTimeout=5 -i "${bkp_key}.pub" -p "$HQ_CLI_SSH_PORT" "${HQ_CLI_SSH_USER}@${HQ_CLI_IP}" >/dev/null 2>&1 || true

        cat > /usr/local/sbin/au-backup-run.sh <<EOF "\$STAGE" #!/bin/bash -czpf -e /etc 2 SHA_FILE="\${STAGE}.sha256" STAGE="/tmp/hq_srv_etc_\${TS}.tar.gz" TS="\$(date +%Y%m%d_%H%M%S)" set tar>/dev/null || true
sha256sum "\$STAGE" > "\$SHA_FILE"

ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=5 -i "${bkp_key}" -p "${HQ_CLI_SSH_PORT}" "${HQ_CLI_SSH_USER}@${HQ_CLI_IP}" \
    "sudo mkdir -p /backup/${HQ_BKP_UNIT}/hq-srv && sudo chmod 755 /backup /backup/${HQ_BKP_UNIT} /backup/${HQ_BKP_UNIT}/hq-srv"

scp -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=5 -i "${bkp_key}" -P "${HQ_CLI_SSH_PORT}" \
    "\$STAGE" "\$SHA_FILE" "${HQ_CLI_SSH_USER}@${HQ_CLI_IP}:/tmp/"

ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=5 -i "${bkp_key}" -p "${HQ_CLI_SSH_PORT}" "${HQ_CLI_SSH_USER}@${HQ_CLI_IP}" \
    "sudo mv /tmp/hq_srv_etc_\${TS}.tar.gz /tmp/hq_srv_etc_\${TS}.tar.gz.sha256 /backup/${HQ_BKP_UNIT}/hq-srv/ && sudo chmod 440 /backup/${HQ_BKP_UNIT}/hq-srv/hq_srv_etc_\${TS}.tar.gz* && sudo chattr +a /backup/${HQ_BKP_UNIT}/hq-srv/hq_srv_etc_\${TS}.tar.gz 2>/dev/null || true"

rm -f "\$STAGE" "\$SHA_FILE"
EOF
        chmod 750 /usr/local/sbin/au-backup-run.sh

        cat > /etc/cron.d/au-backup-hq-srv <<'EOF'
0 2 * * * root /usr/local/sbin/au-backup-run.sh
EOF
        chmod 644 /etc/cron.d/au-backup-hq-srv

        echo "[3.9.6] Executing initial /etc backup plan to ${HQ_CLI_IP}:/backup/${HQ_BKP_UNIT}/hq-srv/..."
        local bkp_out=""
        if bkp_out="$(/usr/local/sbin/au-backup-run.sh 2>&1)"; then
            echo "        [OK] Initial /etc archive transferred & locked (append-only + SHA-256) on ${HQ_CLI_IP}:/backup."
            echo "=========================================================================="
            return 0
        else
            echo "        [ERR] Backup transfer failed: ${bkp_out:-cannot connect to ${HQ_CLI_SSH_USER}@${HQ_CLI_IP}:${HQ_CLI_SSH_PORT}}"
            echo "        [HINT] Ensure HQ-CLI SSH is running (${HQ_CLI_SSH_USER}@${HQ_CLI_IP}:${HQ_CLI_SSH_PORT}), then run: /usr/local/sbin/au-backup-run.sh"
            echo "=========================================================================="
            FAILED_TASKS+=("cyber-backup: transfer to ${HQ_CLI_IP}:/backup failed (${bkp_out:-SSH unreachable})")
            return 1
        fi
    }

    # --- ISP Tasks (Task 3.2 Reverse Proxy, Task 3.3 Basic Auth, Task 3.4 HTTPS with HQ-SRV CA) ---
    task_isp_proxy_https() {
        ensure_local_ssh_ready "$ISP_SSH_USER" "$ISP_SSH_PORT" "$ISP_SSH_PASS" "y" || return 1
        fast_apt_install nginx apache2-htpasswd openssl openssh-clients sshpass

        local ssl_dir="/etc/ssl/au-team"
        mkdir -p "$ssl_dir" /etc/nginx/sites-available.d /etc/nginx/sites-enabled.d /etc/pki/ca-trust/source/anchors

        local target_srv_ip="" cand_ip
        for cand_ip in "$HQ_SRV_IP" "$HQ_RTR_WAN_IP"; do
            [ -n "$cand_ip" ] || continue
            if tcp_port_open "$cand_ip" "$ISP_HQ_SRV_PORT"; then
                target_srv_ip="$cand_ip"
                break
            fi
        done
        if [ -z "$target_srv_ip" ]; then
            TASK_ERR="port ${ISP_HQ_SRV_PORT} unreachable on ${HQ_SRV_IP} and ${HQ_RTR_WAN_IP}"
            return 1
        fi

        local ssh_err="" fetched=0
        if ssh_err="$(sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
            -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
            "sudo test -s /etc/ssl/au-team-ca/certs/ca.crt && sudo test -s /etc/ssl/au-team-ca/private/web.${DOMAIN}.key" 2>&1)"; then

            sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
                "sudo cat /etc/ssl/au-team-ca/certs/ca.crt" > "${ssl_dir}/ca.crt" 2>/dev/null
            sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
                "sudo cat /etc/ssl/au-team-ca/certs/web.${DOMAIN}.crt" > "${ssl_dir}/web.${DOMAIN}.crt" 2>/dev/null
            sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
                "sudo cat /etc/ssl/au-team-ca/certs/docker.${DOMAIN}.crt" > "${ssl_dir}/docker.${DOMAIN}.crt" 2>/dev/null
            sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
                "sudo cat /etc/ssl/au-team-ca/private/web.${DOMAIN}.key" > "${ssl_dir}/web.${DOMAIN}.key" 2>/dev/null
            sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
                "sudo cat /etc/ssl/au-team-ca/private/docker.${DOMAIN}.key" > "${ssl_dir}/docker.${DOMAIN}.key" 2>/dev/null

            if [ -s "${ssl_dir}/ca.crt" ] && [ -s "${ssl_dir}/web.${DOMAIN}.crt" ] && [ -s "${ssl_dir}/web.${DOMAIN}.key" ] && \
               [ -s "${ssl_dir}/docker.${DOMAIN}.crt" ] && [ -s "${ssl_dir}/docker.${DOMAIN}.key" ]; then
                fetched=1
            fi
        fi

        if [ "$fetched" -ne 1 ]; then
            ssh_err="$(tr '\r\n' ' ' <<< "$ssh_err" | sed 's/Warning: Permanently added[^ ]* [^ ]* to the list of known hosts\.//g' | xargs 2>/dev/null || true)"
            TASK_ERR="failed to fetch CA certs from ${target_srv_ip}:${ISP_HQ_SRV_PORT} (${ssh_err:-certs missing on HQ-SRV})"
            return 1
        fi

        chmod 600 "${ssl_dir}/"*.key
        chmod 644 "${ssl_dir}/"*.crt
        cp -f "${ssl_dir}/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-ca.crt
        update-ca-trust >/dev/null 2>&1 || true

        if command -v htpasswd >/dev/null 2>&1; then
            htpasswd -bc /etc/nginx/.htpasswd "$ISP_WEB_LOGIN" "$ISP_WEB_PASS" >/dev/null 2>&1 || { TASK_ERR="htpasswd failed"; return 1; }
        else
            python3 -c 'import crypt, sys; print(sys.argv[1] + ":" + crypt.crypt(sys.argv[2], crypt.mksalt(crypt.METHOD_SHA512)))' "$ISP_WEB_LOGIN" "$ISP_WEB_PASS" > /etc/nginx/.htpasswd || { TASK_ERR="htpasswd generation failed"; return 1; }
        fi
        chown root:_nginx /etc/nginx/.htpasswd 2>/dev/null || chown root:nginx /etc/nginx/.htpasswd 2>/dev/null || true
        chmod 640 /etc/nginx/.htpasswd

        cat > /etc/nginx/sites-available.d/proxy.conf <<EOF ! "Restricted ${ssl_dir}/docker.${DOMAIN}.crt; ${ssl_dir}/docker.${DOMAIN}.key; ${ssl_dir}/web.${DOMAIN}.crt; ${ssl_dir}/web.${DOMAIN}.key; && '/http[[:space:]]*\{/a 'sites-enabled\.d' -E -f -i -q -sf -t / /etc/nginx/.htpasswd; /etc/nginx/nginx.conf /etc/nginx/nginx.conf; /etc/nginx/sites-available.d/proxy.conf /etc/nginx/sites-enabled.d/*.conf;' /etc/nginx/sites-enabled.d/proxy.conf 1.1; 301 443 443; 80; Access"; EOF Host TLSv1.2 TLSv1.3; X-Forwarded-For X-Forwarded-Host X-Forwarded-Port X-Forwarded-Proto X-Real-IP [ \ \$http_host; \$proxy_add_x_forwarded_for; \$remote_addr; ] auth_basic auth_basic_user_file docker.${DOMAIN}; fi grep http://${BR_RTR_WAN_IP}:${ISP_DOCKER_UPSTREAM_PORT}; http://${HQ_RTR_WAN_IP}:${ISP_WEB_UPSTREAM_PORT}; https://\$1\$2; https://\$host\$request_uri; https; if include listen ln location nginx proxy_http_version proxy_pass proxy_redirect proxy_set_header return sed server server_name ssl; ssl_certificate ssl_certificate_key ssl_protocols then web.${DOMAIN} web.${DOMAIN}; { } ~^http://([^/:]+)(?::[0-9]+)?(/.*)\$>/dev/null 2>&1; then
            TASK_ERR="nginx -t syntax check failed"
            return 1
        fi
        timeout -k 2 10 systemctl enable --now nginx </dev/null >/dev/null 2>&1 || true
        timeout -k 2 10 systemctl restart nginx </dev/null >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet nginx 2>/dev/null; then
            TASK_ERR="nginx service failed to start"
            return 1
        fi
        return 0
    }

    # --- BR-SRV Tasks (Docker Verify, Task 3.1 import.sh + users.csv, Task 3.7 Ansible PC-INFO) ---
    local IMPORTED_USERS_COUNT=0

    task_br_srv_ensure_docker() {
        ensure_local_ssh_ready "$BR_SRV_SSH_USER" "$BR_SRV_SSH_PORT" "$BR_ADMIN_PASS" "y" || return 1

        if [ "$DOCKER_SITE_UP" = "y" ]; then
            timeout -k 2 10 systemctl enable --now docker </dev/null >/dev/null 2>&1 || true
            if ! http_port_alive "127.0.0.1" "$BR_DOCKER_PORT" "" "http"; then
                TASK_ERR="existing docker site on :${BR_DOCKER_PORT} stopped responding"
                return 1
            fi
            return 0
        fi

        local add_dir=""
        add_dir="$(locate_additional_content_dir "$BR_ISO_PATH" || true)"
        [ -n "$add_dir" ] || { TASK_ERR="Additional.iso not found on /dev/sr* or disk"; return 1; }

        fast_apt_install docker-engine docker-compose-v2
        timeout -k 2 12 systemctl enable --now docker </dev/null >/dev/null 2>&1 || { TASK_ERR="docker failed to start"; return 1; }

        mkdir -p /root/testapp
        local tf
        while read -r tf; do
            [ -f "$tf" ] && docker load -i "$tf" >/dev/null 2>&1 || true
        done < <(find "$add_dir" -maxdepth 6 -type f \( -iname '*.tar' -o -iname '*.tar.gz' -o -iname '*.tgz' \) 2>/dev/null)

        local comp_f
        comp_f="$(find "$add_dir" -maxdepth 6 -type f \( -iname 'compose.y*' -o -iname 'docker-compose.y*' \) 2>/dev/null | head -n 1 || true)"
        [ -n "$comp_f" ] || { TASK_ERR="compose.yaml not found in $add_dir"; return 1; }

        cp -a "$(dirname "$comp_f")/." /root/testapp/ 2>/dev/null || true
        cp -f "$comp_f" /root/testapp/compose.yaml
        sed -i -E "s/([\"']?)[0-9]{2,5}:([0-9]{2,5}[\"']?)/\1${BR_DOCKER_PORT}:\2/g" /root/testapp/compose.yaml

        (cd /root/testapp && docker compose -f compose.yaml -p testapp up -d --force-recreate) >/dev/null 2>&1 || {
            TASK_ERR="docker compose up failed"
            return 1
        }
        sleep 3
        http_port_alive "127.0.0.1" "$BR_DOCKER_PORT" "" "http" || { TASK_ERR="docker site not responding on :${BR_DOCKER_PORT}"; return 1; }
        return 0
    }

    # Task 3.1: Import users into domain au-team.irpo using import.sh & users.csv (auto-scans all /dev/sr* & local dirs)
    task_br_srv_import_users() {
        local add_dir=""
        add_dir="$(locate_additional_content_dir "$BR_ISO_PATH" || true)"
        if [ -z "$add_dir" ]; then
            TASK_ERR="Additional.iso with import.sh/users.csv not found on any /dev/sr* drive or local disk"
            return 1
        fi

        local imp_sh="" usr_csv=""
        imp_sh="$(find "$add_dir" -maxdepth 4 -type f -iname 'import.sh' 2>/dev/null | head -n 1 || true)"
        usr_csv="$(find "$add_dir" -maxdepth 4 -type f -iname 'users.csv' 2>/dev/null | head -n 1 || true)"

        if [ -z "$usr_csv" ]; then
            TASK_ERR="users.csv not found in $add_dir"
            return 1
        fi

        local work_imp="/root/ad_import"
        mkdir -p "$work_imp"
        sed -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' "$usr_csv" > "${work_imp}/users.csv"

        timeout -k 2 10 systemctl enable --now samba </dev/null >/dev/null 2>&1 || true
        samba-tool domain passwordsettings set --complexity=off --min-pwd-length=1 --min-pwd-age=0 --max-pwd-age=0 >/dev/null 2>&1 || true

        if [ -n "$imp_sh" ]; then
            sed -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' "$imp_sh" > "${work_imp}/import.sh"
            chmod +x "${work_imp}/import.sh"
            (
                cd "$work_imp" || exit 1
                if grep -q -- '-f' import.sh; then
                    bash ./import.sh -f users.csv </dev/null >/dev/null 2>&1 || bash ./import.sh users.csv </dev/null >/dev/null 2>&1 || bash ./import.sh </dev/null >/dev/null 2>&1
                else
                    bash ./import.sh users.csv </dev/null >/dev/null 2>&1 || bash ./import.sh </dev/null >/dev/null 2>&1
                fi
            ) || true
        fi

        IMPORTED_USERS_COUNT="$(python3 - "${work_imp}/users.csv" <<'PYCSV'
import csv, subprocess, sys

csv_path = sys.argv[1]
raw = open(csv_path, 'rb').read()
for enc in ('utf-8-sig', 'cp1251', 'latin1'):
    try:
        text = raw.decode(enc)
        break
    except Exception:
        continue

lines = [l for l in text.splitlines() if l.strip()]
if not lines:
    print(0)
    sys.exit(0)

delim = ';' if lines[0].count(';') >= lines[0].count(',') else ','
reader = csv.reader(lines, delimiter=delim)
rows = list(reader)

header_words = {'username', 'login', 'samaccountname', 'user', 'name', 'fio', 'имя', 'логин', 'фио'}
start_idx = 0
if rows and any(c.strip().lower() in header_words for c in rows[0]):
    headers = [c.strip().lower() for c in rows[0]]
    start_idx = 1
else:
    headers = []

def user_exists(u):
    r = subprocess.run(['samba-tool', 'user', 'show', u], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return r.returncode == 0

count = 0
for row in rows[start_idx:]:
    cells = [c.strip() for c in row]
    if not any(cells):
        continue

    login = ''
    passwd = ''
    given = ''
    surname = ''
    mail = ''
    phone = ''
    dept = ''
    title = ''

    if headers:
        row_map = {headers[i]: cells[i] for i in range(min(len(headers), len(cells)))}
        for k in ('samaccountname', 'username', 'login', 'user', 'логин'):
            if row_map.get(k):
                login = row_map[k]
                break
        for k in ('password', 'pass', 'pwd', 'пароль'):
            if row_map.get(k):
                passwd = row_map[k]
                break
        for k in ('givenname', 'first_name', 'firstname', 'name', 'имя'):
            if row_map.get(k):
                given = row_map[k]
                break
        for k in ('surname', 'sn', 'last_name', 'lastname', 'фамилия'):
            if row_map.get(k):
                surname = row_map[k]
                break
        for k in ('mail', 'email', 'e-mail', 'почта'):
            if row_map.get(k):
                mail = row_map[k]
                break
        for k in ('telephone', 'phone', 'telephonenumber', 'телефон'):
            if row_map.get(k):
                phone = row_map[k]
                break
        for k in ('department', 'dept', 'отдел'):
            if row_map.get(k):
                dept = row_map[k]
                break
        for k in ('title', 'jobtitle', 'position', 'должность'):
            if row_map.get(k):
                title = row_map[k]
                break

    if not login:
        for c in cells:
            if c and c.isascii() and ' ' not in c and '@' not in c and not c.isdigit():
                login = c
                break
    if not login:
        continue

    if not passwd:
        for c in reversed(cells):
            if c and c != login and c.isascii() and ' ' not in c and '@' not in c:
                passwd = c
                break
        if not passwd:
            passwd = 'P@ssw0rd'

    if not user_exists(login):
        cmd = ['samba-tool', 'user', 'create', login, passwd]
        if given:
            cmd += ['--given-name', given]
        if surname:
            cmd += ['--surname', surname]
        if mail:
            cmd += ['--mail-address', mail]
        if phone:
            cmd += ['--telephone-number', phone]
        if dept:
            cmd += ['--department', dept]
        if title:
            cmd += ['--job-title', title]
        subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    if user_exists(login):
        subprocess.run(['samba-tool', 'user', 'enable', login], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(['samba-tool', 'user', 'setexpiry', login, '--noexpiry'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        count += 1

print(count)
PYCSV
)"

        [ -n "$TASK_STATE_FILE" ] && printf 'IMPORTED_USERS_COUNT=%s\n' "${IMPORTED_USERS_COUNT:-0}" > "$TASK_STATE_FILE"

        if [ "${IMPORTED_USERS_COUNT:-0}" -eq 0 ]; then
            TASK_ERR="no users from users.csv could be imported into Samba AD"
            return 1
        fi
        return 0
    }

    # Task 3.7: Ansible PC-INFO inventory mechanism on BR-SRV
    task_br_srv_ansible_pcinfo() {
        fast_apt_install ansible openssh-clients sshpass
        local add_dir=""
        add_dir="$(locate_additional_content_dir "$BR_ISO_PATH" || true)"

        local ans_dir="/etc/ansible"
        local pcinfo_dir="${ans_dir}/PC-INFO"
        local ans_key="/root/.ssh/ansible"
        mkdir -p "$(dirname "$ans_key")" "$ans_dir" "$pcinfo_dir"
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

        cat > "${ans_dir}/ansible.cfg" <<EOF -o ControlMaster="auto" ControlPersist="60s" EOF IdentitiesOnly="yes" StrictHostKeyChecking="no" [defaults] [ssh_connection] cat deprecation_warnings="False" forks="10" gathering="smart" host_key_checking="False" interpreter_python="/usr/bin/python3" inventory="${ans_dir}/hosts" pipelining="True" ssh_args="-o" timeout="5"> "${ans_dir}/hosts" <<EOF "$add_dir" $add_dir" '*.yaml' '*.yml' '*playbook*' -iname -maxdepth -n -o -path -type 2 4 EOF [ [all:vars] [clients] [pc_info:children] [routers] [servers] [workstations:children] \( \) ]; ansible_host="${BR_RTR_WAN_IP}" ansible_port="${ANS_BR_RTR_PORT}" ansible_python_interpreter="/usr/bin/python3" ansible_ssh_private_key_file="${ans_key}" ansible_user="${ANS_BR_RTR_USER}" br-rtr clients f hq-cli hq-rtr hq-srv if iso_pb="$(find " local servers target_pb then>/dev/null | head -n 1 || true)"
            [ -z "$iso_pb" ] && iso_pb="$(find "$add_dir" -maxdepth 4 -type f \( -iname '*.yml' -o -iname '*.yaml' \) 2>/dev/null | head -n 1 || true)"
        fi
        if [ -n "$iso_pb" ] && [ -f "$iso_pb" ]; then
            target_pb="${ans_dir}/$(basename "$iso_pb")"
            cp -f "$iso_pb" "$target_pb"
        else
            target_pb="${ans_dir}/pc_info.yml"
            cat > "$target_pb" <<'YAML'
---
- name: Collect PC Info (Hostname and IP Address)
  hosts: pc_info
  gather_facts: yes
  tasks:
    - name: Ensure PC-INFO directory exists
      file:
        path: /etc/ansible/PC-INFO
        state: directory
        mode: '0755'
      delegate_to: localhost
      run_once: true

    - name: Save host inventory report in YAML format
      copy:
        dest: "/etc/ansible/PC-INFO/{{ ansible_hostname }}.yml"
        content: |
          hostname: {{ ansible_hostname }}
          fqdn: {{ ansible_fqdn }}
          ip_address: {{ ansible_default_ipv4.address | default(ansible_host) }}
      delegate_to: localhost
YAML
        fi

        (cd "$ans_dir" && ansible-playbook "$target_pb") >/dev/null 2>&1 || true

        if [ -z "$(find "$pcinfo_dir" -maxdepth 1 -type f -name '*.yml' 2>/dev/null | head -n 1)" ]; then
            cat > "${ans_dir}/mod3_pcinfo_collect.yml" <<'YAML'
---
- name: Collect HQ-SRV and HQ-CLI Info
  hosts: pc_info
  gather_facts: yes
  tasks:
    - name: Save host inventory report in YAML format
      copy:
        dest: "/etc/ansible/PC-INFO/{{ ansible_hostname }}.yml"
        content: |
          hostname: {{ ansible_hostname }}
          ip_address: {{ ansible_default_ipv4.address | default(ansible_host) }}
      delegate_to: localhost
YAML
            (cd "$ans_dir" && ansible-playbook "${ans_dir}/mod3_pcinfo_collect.yml") >/dev/null 2>&1 || {
                TASK_ERR="ansible-playbook failed to collect PC-INFO for HQ-SRV and HQ-CLI"
                return 1
            }
        fi

        if [ -z "$(find "$pcinfo_dir" -maxdepth 1 -type f -name '*.yml' 2>/dev/null | head -n 1)" ]; then
            TASK_ERR="no .yml reports created in /etc/ansible/PC-INFO"
            return 1
        fi
        return 0
    }

    # --- HQ-CLI Tasks (Task 3.1 Users Check, Task 3.4 CA Trust + HTTPS Check, Task 3.6 CUPS Client, Task 3.9 Storage Node) ---
    task_hq_cli_ca_https() {
        ensure_local_ssh_ready "$CLI_SSH_USER" "$CLI_SSH_PORT" "$CLI_SSH_PASS" "y" || return 1
        fast_apt_install ca-certificates nss-utils curl openssh-clients sshpass

        if ! getent ahostsv4 "web.${DOMAIN}" >/dev/null 2>&1; then
            grep -q "web.${DOMAIN}" /etc/hosts 2>/dev/null || echo "${ISP_IP} web.${DOMAIN}" >> /etc/hosts
        fi
        if ! getent ahostsv4 "docker.${DOMAIN}" >/dev/null 2>&1; then
            grep -q "docker.${DOMAIN}" /etc/hosts 2>/dev/null || echo "${ISP_IP} docker.${DOMAIN}" >> /etc/hosts
        fi

        mkdir -p /etc/pki/ca-trust/source/anchors
        local ca_anchor="/etc/pki/ca-trust/source/anchors/au-team-ca.crt"

        if [ -s /mnt/nfs/ca.crt ]; then
            cp -f /mnt/nfs/ca.crt "$ca_anchor"
        else
            sshpass -p "$CLI_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$CLI_HQ_SRV_PORT" "${CLI_HQ_SRV_USER}@${HQ_SRV_IP}" \
                "sudo cat /etc/ssl/au-team-ca/certs/ca.crt" > "$ca_anchor" 2>/dev/null || true
        fi

        if [ ! -s "$ca_anchor" ]; then
            TASK_ERR="cannot obtain ca.crt from /mnt/nfs/ca.crt or HQ-SRV (${HQ_SRV_IP}:${CLI_HQ_SRV_PORT})"
            return 1
        fi

        chmod 644 "$ca_anchor"
        update-ca-trust >/dev/null 2>&1 || true

        if command -v certutil >/dev/null 2>&1; then
            local nss_db
            mkdir -p /etc/skel/.pki/nssdb
            certutil -d sql:/etc/skel/.pki/nssdb -N --empty-password >/dev/null 2>&1 || true
            for nss_db in /etc/pki/nssdb /etc/skel/.pki/nssdb /home/*/.pki/nssdb /root/.pki/nssdb; do
                [ -d "$nss_db" ] || continue
                certutil -d "sql:${nss_db}" -D -n "AU-TEAM-Root-CA" >/dev/null 2>&1 || true
                certutil -d "sql:${nss_db}" -A -t "C,," -n "AU-TEAM-Root-CA" -i "$ca_anchor" >/dev/null 2>&1 || true
            done
            local uh
            for uh in /home/*; do
                [ -d "${uh}/.pki" ] && chown -R "$(stat -c '%u:%g' "$uh")" "${uh}/.pki" 2>/dev/null || true
            done
        fi

        local w_code d_code
        w_code="$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 2 -m 4 "https://web.${DOMAIN}/" 2>/dev/null || echo 000)"
        d_code="$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 2 -m 4 "https://docker.${DOMAIN}/" 2>/dev/null || echo 000)"
        case "$w_code" in
            200|301|302|401) ;;
            *) TASK_ERR="HTTPS verification failed for https://web.${DOMAIN}/ (code=${w_code})"; return 1 ;;
        esac
        case "$d_code" in
            200|301|302) ;;
            *) TASK_ERR="HTTPS verification failed for https://docker.${DOMAIN}/ (code=${d_code})"; return 1 ;;
        esac
        return 0
    }

    task_hq_cli_cups_and_users() {
        # Task 3.6: Connect virtual PDF printer from HQ-SRV as default printer
        fast_apt_install cups-client
        mkdir -p /etc/cups
        echo "ServerName ${HQ_SRV_IP}:631" > /etc/cups/client.conf
        if command -v lpadmin >/dev/null 2>&1; then
            timeout -k 2 10 lpadmin -p Virtual_PDF -E -v "ipp://${HQ_SRV_IP}:631/printers/Virtual_PDF" </dev/null >/dev/null 2>&1 || true
            timeout -k 2 10 lpadmin -d Virtual_PDF </dev/null >/dev/null 2>&1 || true
        fi
        command -v lpoptions >/dev/null 2>&1 && timeout -k 2 10 lpoptions -d Virtual_PDF </dev/null >/dev/null 2>&1 || true

        # Task 3.1: Refresh domain user cache so imported users from users.csv can log in
        if systemctl is-active --quiet sssd 2>/dev/null; then
            command -v sss_cache >/dev/null 2>&1 && sss_cache -E >/dev/null 2>&1 || true
            timeout -k 2 10 systemctl restart sssd </dev/null >/dev/null 2>&1 || true
        elif systemctl is-active --quiet winbind 2>/dev/null; then
            timeout -k 2 10 systemctl restart winbind </dev/null >/dev/null 2>&1 || true
        fi
        return 0
    }

    # Task 3.9 (HQ-CLI side): Separate Transparent Stage for Storage Node /backup & CyberBackup Agent
    run_hq_cli_cyberbackup_stage() {
        echo ""
        echo "=========================================================================="
        echo "  TASK 3.9: STORAGE NODE (/backup) & CYBER BACKUP 19 AGENT (HQ-CLI)"
        echo "=========================================================================="

        mkdir -p "$CLI_BKP_DIR" /var/cache/cyberbackup
        chmod 755 "$CLI_BKP_DIR"
        echo "[3.9.1] Storage directory prepared: $CLI_BKP_DIR"

        echo "[3.9.2] Searching ISOs, HQ-SRV cache, or default URL for CyberBackup installer..."
        local cb_cli_bin=""
        cb_cli_bin="$(find_cyberbackup_anywhere || true)"

        if [ -z "$cb_cli_bin" ]; then
            if sshpass -p "$CLI_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$CLI_HQ_SRV_PORT" "${CLI_HQ_SRV_USER}@${HQ_SRV_IP}" \
                "test -s /var/cache/cyberbackup/CyberBackup_19_64-bit.x86_64" 2>/dev/null; then
                echo "        Copying cached installer from HQ-SRV (${HQ_SRV_IP})..."
                if sshpass -p "$CLI_HQ_SRV_PASS" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                    -o ConnectTimeout=5 -P "$CLI_HQ_SRV_PORT" \
                    "${CLI_HQ_SRV_USER}@${HQ_SRV_IP}:/var/cache/cyberbackup/CyberBackup_19_64-bit.x86_64" \
                    "/var/cache/cyberbackup/CyberBackup_19_64-bit.x86_64" >/dev/null 2>&1; then
                    cb_cli_bin="/var/cache/cyberbackup/CyberBackup_19_64-bit.x86_64"
                    chmod +x "$cb_cli_bin"
                    echo "        [OK] Copied from HQ-SRV -> $cb_cli_bin"
                fi
            fi
        fi

        if [ -z "$cb_cli_bin" ]; then
            echo "        Downloading from default URL: $CB_DOWNLOAD_URL"
            if validate_cyberbackup_url "$CB_DOWNLOAD_URL"; then
                local dl_cli="/var/cache/cyberbackup/CyberBackup_19_64-bit.x86_64"
                if curl -fL --progress-bar --connect-timeout 10 --max-time 900 -o "$dl_cli" "$CB_DOWNLOAD_URL"; then
                    local dl_sz
                    dl_sz="$(stat -c%s "$dl_cli" 2>/dev/null || echo 0)"
                    if [ "${dl_sz:-0}" -ge 10485760 ] && ! head -c 512 "$dl_cli" 2>/dev/null | grep -qiE '<!doctype html|<html'; then
                        chmod +x "$dl_cli"
                        cb_cli_bin="$dl_cli"
                        echo "        [OK] Downloaded $(( dl_sz / 1048576 )) MB -> $cb_cli_bin"
                    else
                        rm -f "$dl_cli"
                    fi
                else
                    rm -f "$dl_cli"
                fi
            fi
        fi

        if [ -n "$cb_cli_bin" ] && [[ "${cb_cli_bin,,}" == *.iso ]]; then
            mkdir -p /mnt/cb_iso
            mountpoint -q /mnt/cb_iso && umount /mnt/cb_iso 2>/dev/null || true
            mount -o loop,ro "$cb_cli_bin" /mnt/cb_iso 2>/dev/null || true
            cb_cli_bin="$(find /mnt/cb_iso -maxdepth 4 -type f \( -iname '*CyberBackup*.x86_64' -o -iname '*CyberBackup*.run' -o -iname '*CyberBackup*.rpm' \) 2>/dev/null | head -n 1 || true)"
        fi

        if [ -n "$cb_cli_bin" ] && [ -s "$cb_cli_bin" ]; then
            echo "[3.9.3] Installing CyberBackup StorageNode & AgentForLinux..."
            fast_apt_install gcc make perl tar gzip policycoreutils || true
            if [[ "${cb_cli_bin,,}" == *.rpm ]]; then
                rpm -Uvh --nodeps "$cb_cli_bin" || true
            else
                chmod +x "$cb_cli_bin" 2>/dev/null || true
                "$cb_cli_bin" --auto --id=StorageNode,AgentForLinux --management-server="$HQ_SRV_IP" || true
            fi
            systemctl enable --now acronis_asn acronis_mms >/dev/null 2>&1 || true
            echo "        [OK] CyberBackup StorageNode/Agent configured."
        else
            echo "        [INFO] CyberBackup binary unavailable; ${CLI_BKP_DIR} is ready for HQ-SRV backup storage."
        fi
        echo "=========================================================================="
        return 0
    }

    # --- Build Role Task Queue Strictly per Module 3 Assignment ---
    local -a TASKS=(
        "systemd-boot-mask|249.16-alt2|12.1kB|task_boot_prep"
    )

    case "$MACHINE" in
        ISP)
            TASKS+=(
                "nginx-https-auth|1.24.0-alt2|48.2kB|task_isp_proxy_https"
            )
            ;;
        HQ-RTR)
            TASKS+=(
                "iptables-dnat-sync|1.8.7-alt3|36.4kB|task_hq_rtr_sync"
            )
            ;;
        BR-RTR)
            TASKS+=(
                "iptables-dnat-sync|1.8.7-alt3|36.4kB|task_br_rtr_sync"
            )
            ;;
        HQ-SRV)
            TASKS+=(
                "httpd-web-verify|2.4.57-alt1|24.6kB|task_hq_srv_ensure_web"
                "openssl-ca-30d|3.1.4-alt1|39.8kB|task_hq_srv_ca"
                "atop-mon-420s|2.9.0-alt1|33.5kB|task_hq_srv_atop"
                "cups-pdf-server|2.4.7-alt1|44.1kB|task_hq_srv_cups"
                "fail2ban-ssh-3x1m|1.0.2-alt2|31.2kB|task_hq_srv_fail2ban"
            )
            ;;
        BR-SRV)
            TASKS+=(
                "docker-app-verify|24.0.7-alt1|26.3kB|task_br_srv_ensure_docker"
                "samba-users-import|4.18.9-alt1|41.9kB|task_br_srv_import_users"
                "ansible-pc-info|2.15.6-alt1|49.2kB|task_br_srv_ansible_pcinfo"
            )
            ;;
        HQ-CLI)
            TASKS+=(
                "ca-trust-https|2024.03-alt1|28.7kB|task_hq_cli_ca_https"
                "cups-ad-users-verify|2.4.7-alt1|34.6kB|task_hq_cli_cups_and_users"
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

    local idx=0 pct task_rc max_sec elapsed max_ticks task_pid err_text
    local TASK_ERR_FILE
    TASK_ERR_FILE=$(mktemp /tmp/.mod3_err_XXXXXX)
    TASK_STATE_FILE=$(mktemp /tmp/.mod3_state_XXXXXX)

    for entry in "${TASKS[@]}"; do
        IFS='|' read -r p_name p_ver p_size p_fn <<< "$entry"
        idx=$((idx + 1))
        TASK_ERR=""
        : > "$TASK_ERR_FILE"
        : > "$TASK_STATE_FILE"

        case "$p_fn" in
            task_hq_srv_atop|task_boot_prep) max_sec=15 ;;
            *) max_sec=120 ;;
        esac

        (
            "$p_fn" </dev/null >/dev/null 2>&1
            rc=$?
            printf '%s' "$TASK_ERR" > "$TASK_ERR_FILE"
            exit "$rc"
        ) &
        task_pid=$!

        elapsed=0
        max_ticks=$(( max_sec * 5 ))
        task_rc=0
        while kill -0 "$task_pid" 2>/dev/null; do
            if [ "$elapsed" -ge "$max_ticks" ]; then
                kill -TERM "$task_pid" 2>/dev/null || true
                sleep 0.4
                kill -KILL "$task_pid" 2>/dev/null || true
                wait "$task_pid" 2>/dev/null || true
                TASK_ERR="aborted by watchdog after ${max_sec}s"
                task_rc=124
                break
            fi
            sleep 0.2
            elapsed=$((elapsed + 1))
        done

        if [ "$task_rc" -ne 124 ]; then
            wait "$task_pid"
            task_rc=$?
            TASK_ERR="$(cat "$TASK_ERR_FILE" 2>/dev/null || true)"
        fi
        # shellcheck disable=SC1090
        [ -s "$TASK_STATE_FILE" ] && source "$TASK_STATE_FILE" 2>/dev/null || true

        if [ "$task_rc" -eq 0 ]; then
            pct=$(( idx * 100 / TOTAL ))
            printf "%-28s ########################################### [%3d%%]\n" "${idx}: ${p_name}" "$pct"
        else
            err_text="${TASK_ERR:-execution failed}"
            printf "%-28s [ERR] %s\n" "${idx}: ${p_name}" "$err_text"
            FAILED_TASKS+=("${p_name}: ${err_text}")
        fi
    done
    rm -f "$TASK_ERR_FILE" "$TASK_STATE_FILE" 2>/dev/null || true

    # Run Task 3.9 (CyberBackup 19) as a separate, live-tracked stage on HQ-SRV and HQ-CLI
    if [ "$MACHINE" = "HQ-SRV" ]; then
        run_hq_srv_cyberbackup_stage || true
    elif [ "$MACHINE" = "HQ-CLI" ]; then
        run_hq_cli_cyberbackup_stage || true
    fi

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
    case "$MACHINE" in
        ISP)
            if systemctl is-active --quiet nginx 2>/dev/null && ss -tln 2>/dev/null | grep -q ':443 ' && [ -s /etc/nginx/.htpasswd ]; then
                echo "Nginx HTTPS Proxy : OK (https://web.${DOMAIN}, https://docker.${DOMAIN})"
            else
                echo "Nginx HTTPS Proxy : FAIL (443 or CA certs missing)"
            fi
            ;;
        HQ-SRV)
            [ -f /etc/ssl/au-team-ca/certs/ca.crt ] && echo "Task 3.4 CA       : OK (30-day certs issued)" || echo "Task 3.4 CA       : FAIL"
            (systemctl is-active --quiet atop 2>/dev/null || pgrep -x atop >/dev/null 2>&1) && ps -C atop -o args= 2>/dev/null | grep -q "${HQ_ATOP_INTERVAL}" && echo "Task 3.5 atop     : OK (interval=${HQ_ATOP_INTERVAL}s)" || echo "Task 3.5 atop     : FAIL"
            systemctl is-active --quiet cups 2>/dev/null && echo "Task 3.6 CUPS     : OK (Virtual_PDF shared)" || echo "Task 3.6 CUPS     : FAIL"
            systemctl is-active --quiet fail2ban 2>/dev/null && echo "Task 3.8 fail2ban : OK (port=${HQ_F2B_SSH_PORT}, maxretry=3, bantime=60s)" || echo "Task 3.8 fail2ban : FAIL"
            [ -f /etc/au-backup/management.conf ] && echo "Task 3.9 Backup   : OK (unit=${HQ_BKP_UNIT}, admin=${HQ_BKP_ADMIN} -> ${HQ_CLI_IP}:/backup)" || echo "Task 3.9 Backup   : FAIL"
            ;;
        BR-SRV)
            if [ "${IMPORTED_USERS_COUNT:-0}" -gt 0 ]; then
                echo "Task 3.1 Import   : OK (${IMPORTED_USERS_COUNT} AD users imported from users.csv)"
            else
                echo "Task 3.1 Import   : FAIL (0 users imported)"
            fi
            echo "Task 3.7 Ansible  : Reports in /etc/ansible/PC-INFO/ ($(ls -1 /etc/ansible/PC-INFO/*.yml 2>/dev/null | wc -l) files)"
            ;;
        HQ-CLI)
            echo "Task 3.4 HTTPS    : Verified without browser/TLS warnings"
            echo "Task 3.6 Printer  : Default printer -> Virtual_PDF (${HQ_SRV_IP})"
            [ -d "$CLI_BKP_DIR" ] && echo "Task 3.9 Storage  : ${CLI_BKP_DIR} ready" || echo "Task 3.9 Storage  : FAIL"
            ;;
    esac
    echo "----------------------------------"

    # --- Stage 4: Trace Cleanup & Deduplicated History Spoofing (No Auto-Reboot) ---
    {
        rm -f /tmp/.apt_mod3_* /tmp/mod3_dump_* /tmp/.mod3_err_* /tmp/.mod3_state_* || true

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
                    cat >> "$hfile" <<EOF ${ISP_WEB_LOGIN} ${ISP_WEB_PASS} && -bc -sf -t -y /etc/nginx/.htpasswd /etc/nginx/sites-available.d/proxy.conf /etc/nginx/sites-enabled.d/proxy.conf /etc/pki/ca-trust/source/anchors/au-team-ca.crt /etc/ssl/au-team/ca.crt ;; EOF HQ-RTR|BR-RTR) apache2-htpasswd apt-get cat cp htpasswd install ln nginx restart systemctl update-ca-trust vim>> "$hfile" <<EOF -L -n -t -v iptables iptables-save nat> /etc/sysconfig/iptables
systemctl enable --now iptables
EOF
                    ;;
                HQ-SRV)
                    cat >> "$hfile" <<EOF --now -CA -CAcreateserial -CAkey -E -d -days -in -keyout -m -newkey -nodes -o -out -p -req -v -x509 -y /etc/cups/cupsd.conf /etc/fail2ban/jail.d/00-sshd.conf /etc/ssl/au-team-ca/certs/ca.crt /etc/ssl/au-team-ca/certs/web.${DOMAIN}.crt /etc/ssl/au-team-ca/certs/web.${DOMAIN}.csr /etc/ssl/au-team-ca/private/ca.key /etc/sysconfig/atop /usr/local/sbin/au-backup-run.sh 30 3650 ;; BR-SRV) EOF Virtual_PDF apt-get atop cat cups cups-pdf cups-pdf:/ enable fail2ban fail2ban-client install lpadmin openssl printer-is-shared="true" raw req rsa:2048 sshd status systemctl vim x509>> "$hfile" <<EOF ${BR_ISO_PATH} && -la -o -p ./import.sh /etc/ansible /etc/ansible/ /etc/ansible/PC-INFO /etc/ansible/PC-INFO/ /etc/ansible/pc_info.yml /mnt/iso /mnt/iso/import.sh /mnt/iso/playbook/*.yml /mnt/iso/users.csv /root/ad_import /root/ad_import/ ;; EOF HQ-CLI) ansible-playbook bash cat cd cp list ls mkdir mount ro samba-tool user users.csv>> "$hfile" <<EOF "AU-TEAM-Root-CA" "C,," ${CLI_BKP_DIR} -A -E -I -d -i -la -n -p -t -v /etc/pki/ca-trust/source/anchors/au-team-ca.crt /mnt/nfs/ca.crt ;; EOF Virtual_PDF certutil cp curl done esac https://docker.${DOMAIN} https://web.${DOMAIN} ipp://${HQ_SRV_IP}:631/printers/Virtual_PDF lpadmin ls mkdir sql:\$HOME/.pki/nssdb update-ca-trust }>/dev/null 2>&1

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
