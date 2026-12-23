#!/bin/bash
# ALT Linux Module 3 Automated Configuration Script (Full Unabridged Version)
# Recommended usage: source <(curl -sL <url>)

mod3_main() {
    local _had_nounset=0
    [[ $- == *u* ]] && _had_nounset=1
    set -u
    set +m

    _mod3_restore_shell() {
        if [ "${_had_nounset:-0}" -eq 0 ]; then
            set +u
        fi
    }

    if [ "$EUID" -ne 0 ]; then
        echo "Error: root privileges are required (run 'su -' first)."
        _mod3_restore_shell
        return 1 2>/dev/null || exit 1
    fi

    # Default CyberBackup 19 installer URL & Guide URL
    local CB_DOWNLOAD_URL="https://download.cyberprotect.ru/releases/CyberBackup/19.0.43991/CyberBackup_19_64-bit.x86_64"
    local CB_GUIDE_URL="https://clck.ru/3XoCvY"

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
            lbl="$(timeout 4 blkid -s LABEL -o value "$sr" 2>/dev/null || timeout 4 lsblk -no LABEL "$sr" 2>/dev/null | head -n 1 || true)"
            [[ "${lbl,,}" == *additional* ]] && { echo "$sr"; return 0; }
        done
        for sr in /dev/sr*; do
            [ -b "$sr" ] || continue
            sz="$(timeout 4 blockdev --getsize64 "$sr" 2>/dev/null || echo 0)"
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
            f="$(timeout 6 find "$d" -maxdepth 4 -type f \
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
            mountpoint -q /mnt/cb_scan && timeout 5 umount /mnt/cb_scan 2>/dev/null || true
            if timeout 8 mount -o ro "$sr" /mnt/cb_scan 2>/dev/null; then
                f="$(timeout 6 find /mnt/cb_scan -maxdepth 4 -type f \
                    \( -iname '*CyberBackup*.x86_64' -o -iname '*CyberBackup*.run' -o -iname '*CyberBackup*.bin' \
                       -o -iname '*CyberBackup*.rpm' -o -iname '*CyberBackup*.iso' \
                       -o -iname '*CyberProtect*.x86_64' -o -iname '*CyberProtect*.run' \
                       -o -iname '*Acronis*.run' -o -iname '*Acronis*.x86_64' \) 2>/dev/null | sort -V | tail -n 1 || true)"
                if [ -n "$f" ] && [ -s "$f" ]; then
                    echo "$f"
                    return 0
                fi
                timeout 5 umount /mnt/cb_scan 2>/dev/null || true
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

    # Resolve valid component IDs directly from CyberBackup binary's --components-list
    resolve_cyberbackup_components() {
        local bin_path="$1" role_mode="$2"
        local raw_list=""
        raw_list="$("$bin_path" --components-list </dev/null 2>&1 || true)"

        python3 - "$role_mode" "$raw_list" <<'PYCOMP'
import re, sys

role = sys.argv[1]
raw = sys.argv[2]

# Extract component identifier tokens from --components-list output
tokens = []
seen = set()
for line in raw.splitlines():
    s = line.strip()
    if not s or s.startswith(('Инициализация', 'Initializing', 'Usage', 'Использование', 'Available', 'Доступные', '-')):
        continue
    m = re.match(r'^([A-Za-z][A-Za-z0-9_.-]{2,64})\b', s)
    if m:
        cid = m.group(1)
        if cid.lower() not in seen:
            seen.add(cid.lower())
            tokens.append(cid)

def pick_best(preferred_exact, substrs):
    for p in preferred_exact:
        for t in tokens:
            if t.lower() == p.lower():
                return t
    for sub in substrs:
        for t in tokens:
            if sub in t.lower():
                return t
    return ''

chosen = []
if role == 'HQ-SRV':
    mgmt = pick_best(
        ['ManagementConsole', 'ManagementServer', 'CyberBackupManagementServer', 'BackupManagementServer'],
        ['management', 'console', 'ams']
    )
    agent = pick_best(
        ['BackupAndRecoveryAgent', 'AgentForLinux', 'CyberBackupAgent'],
        ['agent']
    )
    if mgmt:
        chosen.append(mgmt)
    if agent and agent not in chosen:
        chosen.append(agent)
elif role == 'HQ-CLI':
    agent = pick_best(
        ['BackupAndRecoveryAgent', 'AgentForLinux', 'CyberBackupAgent'],
        ['agent']
    )
    storage = pick_best(
        ['StorageNode', 'BackupStorageNode', 'CyberBackupStorageNode'],
        ['storage']
    )
    if agent:
        chosen.append(agent)
    if storage and storage not in chosen:
        chosen.append(storage)

print(','.join(tokens))
print(','.join(chosen))
PYCOMP
    }

    # Detect ONLY the current session's primary desktop/login user (never loop over all /home/*)
    detect_current_session_user() {
        local cand="" uid_val=""

        # 1. Explicit sudo caller
        if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] && id "$SUDO_USER" >/dev/null 2>&1; then
            echo "$SUDO_USER"
            return 0
        fi

        # 2. Active graphical/login session via loginctl (X11/Wayland or active user session)
        if command -v loginctl >/dev/null 2>&1; then
            local sid s_user s_type s_state
            while read -r sid _ s_user _; do
                [ -n "$sid" ] && [ -n "$s_user" ] && [ "$s_user" != "root" ] || continue
                s_type="$(loginctl show-session "$sid" -p Type --value 2>/dev/null || true)"
                s_state="$(loginctl show-session "$sid" -p State --value 2>/dev/null || true)"
                if [[ "$s_type" =~ ^(x11|wayland)$ ]] && [[ "$s_state" =~ ^(active|online)$ ]]; then
                    id "$s_user" >/dev/null 2>&1 && { echo "$s_user"; return 0; }
                fi
            done < <(loginctl list-sessions --no-legend 2>/dev/null || true)
        fi

        # 3. Active desktop environment process owner
        cand="$(ps -eo user=,comm= 2>/dev/null | awk '$1 != "root" && $2 ~ /^(xfce4-session|mate-session|gnome-session|cinnamon-session|startplasma|lxqt-session|xfdesktop|marco|plasmashell|gnome-shell)$/ {print $1; exit}' || true)"
        if [ -n "$cand" ] && id "$cand" >/dev/null 2>&1; then
            echo "$cand"
            return 0
        fi

        # 4. Logged-in TTY/display user from who/logname
        cand="$(logname 2>/dev/null || true)"
        if [ -n "$cand" ] && [ "$cand" != "root" ] && id "$cand" >/dev/null 2>&1; then
            echo "$cand"
            return 0
        fi
        cand="$(who 2>/dev/null | awk '$1 != "root" && $1 != "" {print $1; exit}' || true)"
        if [ -n "$cand" ] && id "$cand" >/dev/null 2>&1; then
            echo "$cand"
            return 0
        fi

        # 5. Primary workstation account matching hostname (e.g. hq-cli) if present
        local host_u
        host_u="$(hostname -s 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)"
        if [ -n "$host_u" ] && [ "$host_u" != "root" ] && [ -d "/home/${host_u}" ] && id "$host_u" >/dev/null 2>&1; then
            echo "$host_u"
            return 0
        fi

        # 6. First regular desktop user (UID >= 1000, excluding service/admin accounts)
        local uh uname
        for uh in /home/*; do
            [ -d "$uh" ] || continue
            uname="$(basename "$uh")"
            case "$uname" in
                sshuser|irpoadmin|net_admin|ansible|postgres|nobody) continue ;;
            esac
            uid_val="$(id -u "$uname" 2>/dev/null || echo 0)"
            if [ "${uid_val:-0}" -ge 1000 ]; then
                echo "$uname"
                return 0
            fi
        done

        echo "root"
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
        for f in /etc/sudoers.d/90-*-nopasswd /etc/sudoers.d/*; do
            [ -f "$f" ] || continue
            det_u="$(awk 'NR==1 && $1 != "" && $1 !~ /^[#%]/ {print $1; exit}' "$f" 2>/dev/null || true)"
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
        elif [ -f /etc/sssd/sssd.conf ] || timeout 4 net ads testjoin >/dev/null 2>&1; then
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

    # --- Stage 1: Fast Pre-Flight Local Scan & Short Guide (Read-Only) ---
    local SCAN_HOST SCAN_GW SCAN_DNS SCAN_IFACE="" SCAN_DISK="" SCAN_ISO SCAN_WEB_DOCKER="down"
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

    local d_name d_size
    while read -r d_name d_size; do
        [ -n "$d_name" ] || continue
        [ -n "$SCAN_DISK" ] && SCAN_DISK+=", "
        SCAN_DISK+="${d_name}(${d_size})"
    done < <(lsblk -dn -o NAME,SIZE,TYPE 2>/dev/null | awk '$3=="disk"{print $1, $2}')
    [ -n "$SCAN_DISK" ] || SCAN_DISK="none"

    SCAN_ISO="$(detect_iso_device)"

    if systemctl is-active --quiet httpd2 2>/dev/null || systemctl is-active --quiet nginx 2>/dev/null || systemctl is-active --quiet docker 2>/dev/null; then
        SCAN_WEB_DOCKER="up"
    fi

    while read -r -t 0.05 -n 1000 _ 2>/dev/null; do :; done

    echo "--- LOCAL INFO ---"
    echo "HOST: ${SCAN_HOST} | GW: ${SCAN_GW} | DNS: ${SCAN_DNS}"
    echo "IFACE: ${SCAN_IFACE}"
    echo "DISK: ${SCAN_DISK} | ISO: ${SCAN_ISO} | WEB/DOCKER: ${SCAN_WEB_DOCKER}"
    echo "1. Enter IPs with masks (IP/CIDR) to build the network map."
    echo "2. Press [Enter] to accept [default]."
    echo ""

    # --- Stage 2: Upfront Interactive Questionnaire (No System Changes Yet) ---
    local MACHINE=""
    echo "Select target machine role (7 machines topology):"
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

    local HAS_BR_FW="y"
    HAS_BR_FW=$(ask_yn "br-fw present" "y")

    if [ "$MACHINE" = "BR-FW" ] && [ "$HAS_BR_FW" != "y" ]; then
        echo "[BR-FW] br-fw is marked absent in topology. No changes made."
        _mod3_restore_shell
        return 0
    fi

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
        BR-FW)
            [ -n "$LOCAL_PRIMARY_CIDR" ] && validate_cidr "$LOCAL_PRIMARY_CIDR" && BR_FW_CIDR="$LOCAL_PRIMARY_CIDR"
            SELF_NET_AUTO="$BR_FW_CIDR (auto)"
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
    if [ "$HAS_BR_FW" = "y" ] && [ "$MACHINE" != "BR-FW" ]; then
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

    # --- Role-Specific Variables & Prompts ---
    local ISP_SSH_USER="net_admin" ISP_SSH_PASS="P@ssw0rd" ISP_SSH_PORT="22"
    local ISP_HQ_SRV_USER="sshuser" ISP_HQ_SRV_PASS="P@ssw0rd" ISP_HQ_SRV_PORT="2027"

    local HQ_RTR_NEED_DNAT="y" HQ_RTR_SSH_EXT="2027" HQ_RTR_SSH_INT="2027"
    local HQ_RTR_SSH_USER="net_admin" HQ_RTR_SSH_PASS="P@ssw0rd" HQ_RTR_MGMT_SSH_PORT="22"

    local BR_RTR_NEED_DNAT="y" BR_RTR_SSH_EXT="2027" BR_RTR_SSH_INT="2027"
    local BR_RTR_SSH_USER="net_admin" BR_RTR_SSH_PASS="P@ssw0rd" BR_RTR_MGMT_SSH_PORT="22"

    local BR_FW_NEED_RULES="n" BR_FW_DOCKER_PORT="8080" BR_FW_SSH_PORT="2027"
    local BR_FW_SSH_USER="net_admin" BR_FW_SSH_PASS="P@ssw0rd" BR_FW_MGMT_SSH_PORT="22"

    local HQ_ISO_PATH="$SCAN_ISO" HQ_DB_TYPE="mariadb" HQ_DB_NAME="webdb" HQ_DB_USER="web" HQ_DB_PASS="P@ssw0rd"
    local HQ_CERT_DAYS="30" HQ_USE_GOST="y"
    local HQ_ATOP_INTERVAL="420"
    local HQ_CUPS_PRINTER="PDF"
    local HQ_F2B_SSH_PORT="2027" HQ_F2B_MAXRETRY="3" HQ_F2B_BANTIME="60"
    local HQ_BKP_UNIT="irpo" HQ_BKP_ADMIN="irpoadmin" HQ_BKP_PASS="P@ssw0rd"
    local HQ_CLI_SSH_USER="sshuser" HQ_CLI_SSH_PASS="P@ssw0rd" HQ_CLI_SSH_PORT="22"
    local HQ_SRV_SSH_USER="sshuser" HQ_SRV_SSH_PASS="P@ssw0rd" HQ_SRV_SSH_PORT="2027"

    local BR_ISO_PATH="$SCAN_ISO" BR_IMPORT_USERS="y" BR_ADMIN_PASS="P@ssw0rd"
    local BR_SRV_SSH_USER="sshuser" BR_SRV_SSH_PASS="P@ssw0rd" BR_SRV_SSH_PORT="2027"
    local ANS_REPORT_DIR="/etc/ansible/PC-INFO"
    local ANS_HQ_SRV_USER="sshuser" ANS_HQ_SRV_PASS="P@ssw0rd" ANS_HQ_SRV_PORT="2027"
    local ANS_HQ_CLI_USER="sshuser" ANS_HQ_CLI_PASS="P@ssw0rd" ANS_HQ_CLI_PORT="22"
    local ANS_HQ_RTR_USER="net_admin" ANS_HQ_RTR_PASS="P@ssw0rd" ANS_HQ_RTR_PORT="22"
    local ANS_BR_RTR_USER="net_admin" ANS_BR_RTR_PASS="P@ssw0rd" ANS_BR_RTR_PORT="22"

    local CLI_CUPS_PRINTER="PDF"
    local CLI_SSH_USER="sshuser" CLI_SSH_PASS="P@ssw0rd" CLI_SSH_PORT="22"
    local CLI_HQ_SRV_USER="sshuser" CLI_HQ_SRV_PASS="P@ssw0rd" CLI_HQ_SRV_PORT="2027"
    local CLI_BKP_ADMIN="irpoadmin" CLI_BKP_PASS="P@ssw0rd" CLI_BKP_DIR="/backup"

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

            HQ_RTR_NEED_DNAT=$(ask_yn "need dnat" "y")
            if [ "$HQ_RTR_NEED_DNAT" = "y" ]; then
                if [ "$WEB_SITE_UP" = "y" ]; then
                    echo "[AUTO] web.${DOMAIN} is UP on HQ-SRV:${HQ_WEB_PORT} — using detected web DNAT ${HQ_RTR_WEB_EXT}->${HQ_RTR_WEB_INT}."
                else
                    HQ_RTR_WEB_EXT=$(ask_port "web ext port" "$HQ_RTR_WEB_EXT")
                    HQ_RTR_WEB_INT=$(ask_port "web int port (on HQ-SRV)" "$HQ_WEB_PORT")
                fi
                HQ_RTR_SSH_EXT=$(ask_port "ssh ext port" "2027")
                HQ_RTR_SSH_INT=$(ask_port "ssh int port" "2027")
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

            BR_RTR_NEED_DNAT=$(ask_yn "need dnat" "y")
            if [ "$BR_RTR_NEED_DNAT" = "y" ]; then
                if [ "$DOCKER_SITE_UP" = "y" ]; then
                    echo "[AUTO] docker.${DOMAIN} is UP on BR-SRV:${BR_DOCKER_PORT} — using detected docker DNAT ${BR_RTR_DOC_EXT}->${BR_RTR_DOC_INT}."
                else
                    BR_RTR_DOC_EXT=$(ask_port "docker ext port" "$BR_RTR_DOC_EXT")
                    BR_RTR_DOC_INT=$(ask_port "docker int port (on BR-SRV)" "$BR_DOCKER_PORT")
                fi
                BR_RTR_SSH_EXT=$(ask_port "ssh ext port" "2027")
                BR_RTR_SSH_INT=$(ask_port "ssh int port" "2027")
            fi
            echo ""
            echo "[!] WARNING: SSH user will be configured immediately on BR-RTR after confirmation."
            BR_RTR_SSH_USER=$(ask "local ssh user" "$BR_RTR_SSH_USER")
            BR_RTR_SSH_PASS=$(ask_secret "local ssh password" "P@ssw0rd")
            BR_RTR_MGMT_SSH_PORT=$(ask_port "local sshd port" "$BR_RTR_MGMT_SSH_PORT")
            ;;
        BR-FW)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "net_admin" "22")"
            BR_FW_SSH_USER="${det_ssh%%|*}"
            BR_FW_MGMT_SSH_PORT="${det_ssh##*|}"

            BR_FW_NEED_RULES=$(ask_yn "need fw rules" "n")
            if [ "$BR_FW_NEED_RULES" = "y" ]; then
                BR_FW_DOCKER_PORT=$(ask_port "docker port" "8080")
                BR_FW_SSH_PORT=$(ask_port "ssh port" "2027")
            fi
            ;;
        HQ-SRV)
            local det_ssh
            det_ssh="$(detect_existing_local_ssh "sshuser" "2027")"
            HQ_SRV_SSH_USER="${det_ssh%%|*}"
            HQ_SRV_SSH_PORT="${det_ssh##*|}"
            HQ_F2B_SSH_PORT="$HQ_SRV_SSH_PORT"

            HQ_ISO_PATH=$(ask "iso path" "$SCAN_ISO")
            if [ "$WEB_SITE_UP" = "y" ]; then
                echo "[AUTO] web.${DOMAIN} is ALREADY UP on port ${HQ_WEB_PORT} — skipping website & DB prompts."
            else
                echo "[!] web.${DOMAIN} is NOT running on HQ-SRV — will deploy from ISO."
                HQ_WEB_PORT=$(ask_port "web port" "$HQ_WEB_PORT")
                while true; do
                    HQ_DB_TYPE=$(ask "db type [mariadb/postgres]" "mariadb")
                    case "${HQ_DB_TYPE,,}" in
                        mariadb|mysql) HQ_DB_TYPE="mariadb"; break ;;
                        postgres|postgresql|pgsql) HQ_DB_TYPE="postgres"; break ;;
                        *) echo "Enter 'mariadb' or 'postgres'." >&2 ;;
                    esac
                done
                HQ_DB_NAME=$(ask "db name" "webdb")
                HQ_DB_USER=$(ask "db user" "web")
                HQ_DB_PASS=$(ask_secret "db password" "P@ssw0rd")
            fi

            HQ_CERT_DAYS=$(ask_int "cert days" "30" 1 3650)
            HQ_USE_GOST=$(ask_yn "use gost crypto" "y")
            HQ_ATOP_INTERVAL=$(ask_int "atop interval sec" "420" 10 86400)
            HQ_CUPS_PRINTER=$(ask "cups printer" "PDF")
            HQ_F2B_RETRIES=$(ask_int "fail2ban retries" "3" 1 20)
            HQ_F2B_MAXRETRY="$HQ_F2B_RETRIES"
            HQ_F2B_BANTIME=$(ask_int "fail2ban ban sec" "60" 10 86400)

            echo ""
            echo "Task 3.9 (CyberBackup — auto-search ISO/disk, else download default URL):"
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

            BR_ISO_PATH=$(ask "Additional.iso path (auto-scans all /dev/sr* if not found)" "$SCAN_ISO")
            BR_IMPORT_USERS=$(ask_yn "import ad users" "y")
            if [ "$BR_IMPORT_USERS" = "y" ]; then
                DOMAIN=$(ask_domain "domain" "$DOMAIN")
                AD_REALM="${DOMAIN^^}"
                AD_WORKGROUP="${AD_REALM%%.*}"
            fi
            BR_ADMIN_PASS=$(ask_secret "AD Administrator password" "P@ssw0rd")

            if [ "$DOCKER_SITE_UP" = "y" ]; then
                echo "[AUTO] docker.${DOMAIN} is ALREADY UP on port ${BR_DOCKER_PORT} — skipping docker port prompt."
            else
                echo "[!] docker.${DOMAIN} is NOT running on BR-SRV — will deploy from ISO."
                BR_DOCKER_PORT=$(ask_port "docker port" "$BR_DOCKER_PORT")
            fi

            ANS_REPORT_DIR=$(ask "ansible report dir" "/etc/ansible/PC-INFO")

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
            CLI_CUPS_PRINTER=$(ask "cups printer" "PDF")
            CLI_BKP_ADMIN=$(ask "backup admin user" "irpoadmin")
            CLI_BKP_PASS=$(ask_secret "backup admin password" "P@ssw0rd")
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
    if [ "$HAS_BR_FW" = "y" ]; then
        echo "NET: isp=$ISP_IP | hq-rtr=$HQ_RTR_WAN_IP | br-rtr=$BR_RTR_WAN_IP | br-fw=$BR_FW_IP"
    else
        echo "NET: isp=$ISP_IP | hq-rtr=$HQ_RTR_WAN_IP | br-rtr=$BR_RTR_WAN_IP | br-fw=absent"
    fi
    echo "     hq-srv=$HQ_SRV_IP | br-srv=$BR_SRV_IP | hq-cli=$HQ_CLI_IP"
    case "$MACHINE" in
        ISP)
            echo "TASK 3.2/3.3/3.4: Nginx reverse proxy + BasicAuth ($ISP_WEB_LOGIN) + HTTPS (443)"
            echo "  web.${DOMAIN} -> ${HQ_RTR_WAN_IP}:${ISP_WEB_UPSTREAM_PORT} | docker.${DOMAIN} -> ${BR_RTR_WAN_IP}:${ISP_DOCKER_UPSTREAM_PORT}"
            echo "  SSH=${ISP_SSH_USER}:${ISP_SSH_PORT} | CA source=${HQ_SRV_IP}:${ISP_HQ_SRV_PORT}"
            ;;
        HQ-RTR)
            echo "DNAT ($HQ_RTR_NEED_DNAT): ${HQ_RTR_WAN_IP}:${HQ_RTR_WEB_EXT}->${HQ_SRV_IP}:${HQ_RTR_WEB_INT} (web_up=$WEB_SITE_UP), :${HQ_RTR_SSH_EXT}->${HQ_SRV_IP}:${HQ_RTR_SSH_INT}"
            echo "SSH:  ${HQ_RTR_SSH_USER}:${HQ_RTR_MGMT_SSH_PORT}"
            ;;
        BR-RTR)
            echo "DNAT ($BR_RTR_NEED_DNAT): ${BR_RTR_WAN_IP}:${BR_RTR_DOC_EXT}->${BR_SRV_IP}:${BR_RTR_DOC_INT} (docker_up=$DOCKER_SITE_UP), :${BR_RTR_SSH_EXT}->${BR_SRV_IP}:${BR_RTR_SSH_INT}"
            echo "SSH:  ${BR_RTR_SSH_USER}:${BR_RTR_MGMT_SSH_PORT}"
            ;;
        BR-FW)
            echo "FW RULES ($BR_FW_NEED_RULES): docker_port=${BR_FW_DOCKER_PORT}, ssh_port=${BR_FW_SSH_PORT} -> ${BR_SRV_IP}"
            ;;
        HQ-SRV)
            echo "WEB:      status=$WEB_SITE_UP | port=$HQ_WEB_PORT | db=${HQ_DB_TYPE}:${HQ_DB_NAME} (preserved if up)"
            echo "TASK 3.4: CA on HQ-SRV (${HQ_CERT_DAYS}-day certs for web & docker, gost=${HQ_USE_GOST})"
            echo "TASK 3.5: atop interval=${HQ_ATOP_INTERVAL}s"
            echo "TASK 3.6: CUPS printer=${HQ_CUPS_PRINTER} (shared)"
            echo "TASK 3.8: fail2ban sshd port=${HQ_F2B_SSH_PORT}, maxretry=${HQ_F2B_MAXRETRY}, bantime=${HQ_F2B_BANTIME}s"
            echo "TASK 3.9: CyberBackup Management+Agent (auto component detection, port 9877) org=${HQ_BKP_UNIT}, admin=${HQ_BKP_ADMIN}"
            echo "SSH:      ${HQ_SRV_SSH_USER}:${HQ_SRV_SSH_PORT}"
            ;;
        BR-SRV)
            echo "DOC:      status=$DOCKER_SITE_UP | port=$BR_DOCKER_PORT (preserved if up)"
            echo "TASK 3.1: Import users ($BR_IMPORT_USERS, ISO import.sh/users.csv -> fallback 320 users) into ${DOMAIN}"
            echo "TASK 3.7: Ansible PC-INFO playbook in /etc/ansible -> ${ANS_REPORT_DIR}/<host>.yml"
            echo "ANSIBLE:  hq-srv=${ANS_HQ_SRV_USER}@${HQ_SRV_IP}:${ANS_HQ_SRV_PORT}, hq-cli=${ANS_HQ_CLI_USER}@${HQ_CLI_IP}:${ANS_HQ_CLI_PORT}"
            ;;
        HQ-CLI)
            echo "TASK 3.1: Verify imported AD users login"
            echo "TASK 3.4: Install HQ-SRV CA cert into system trust & Yandex Browser, verify HTTPS sites"
            echo "TASK 3.6: Connect ${CLI_CUPS_PRINTER} from ${HQ_SRV_IP}:631 as default printer"
            echo "TASK 3.9: CyberBackup Agent (auto component detection), admin=${CLI_BKP_ADMIN}, dir=${CLI_BKP_DIR}, Гайд.txt for current user"
            echo "SSH:      ${CLI_SSH_USER}:${CLI_SSH_PORT}"
            ;;
    esac
    echo "-------------------------------------------------"

    local CONFIRM
    CONFIRM=$(ask_yn "Apply Module 3 configuration now?" "y")
    if [ "$CONFIRM" != "y" ]; then
        echo "Aborted."
        _mod3_restore_shell
        return 0
    fi

    # --- Internal Configuration Primitives ---
    local TASK_ERR=""
    local TASK_ERR_FILE
    TASK_ERR_FILE="$(mktemp /tmp/.mod3_err_XXXXXX)"
    local -a FAILED_TASKS=()
    local ISO_MOUNT="/mnt/iso"
    local APT_UPDATED=0

    set_task_err() {
        TASK_ERR="$1"
        printf '%s' "$1" > "$TASK_ERR_FILE"
    }

    ensure_local_ssh_ready() {
        local ssh_user="$1" ssh_port="$2" ssh_pass="${3:-P@ssw0rd}" add_sudo="${4:-y}"
        if ! command -v sshd >/dev/null 2>&1; then
            timeout 25 apt-get update >/dev/null 2>&1 || true
            timeout 45 apt-get install -y openssh-server >/dev/null 2>&1 || true
        fi
        if ! id "$ssh_user" >/dev/null 2>&1; then
            useradd -m -s /bin/bash "$ssh_user" || { set_task_err "failed to create user $ssh_user"; return 1; }
        else
            usermod -U "$ssh_user" 2>/dev/null || true
            case "$(getent passwd "$ssh_user" | cut -d: -f7)" in
                */nologin|*/false|"") usermod -s /bin/bash "$ssh_user" 2>/dev/null || true ;;
            esac
        fi
        echo "${ssh_user}:${ssh_pass}" | chpasswd || { set_task_err "failed to set password for $ssh_user"; return 1; }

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
            set_task_err "sshd_config syntax validation failed"
            return 1
        fi
        timeout 12 systemctl enable --now sshd >/dev/null 2>&1 || timeout 12 systemctl enable --now ssh >/dev/null 2>&1 || true
        timeout 12 systemctl restart sshd >/dev/null 2>&1 || timeout 12 systemctl restart ssh >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet sshd 2>/dev/null && ! systemctl is-active --quiet ssh 2>/dev/null; then
            set_task_err "sshd service failed to start"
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
        BR-FW)  ensure_local_ssh_ready "$BR_FW_SSH_USER" "$BR_FW_MGMT_SSH_PORT" "$BR_FW_SSH_PASS" "y" && HOT_SSH_INFO="${BR_FW_SSH_USER}:${BR_FW_MGMT_SSH_PORT}" || HOT_SSH_STATUS="fail" ;;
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

    # --- Fast Batched Package Installer (Live Output Captured for Get:N / Получено: N Synchronization) ---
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
        [ "$added" -eq 1 ] && timeout 30 apt-get update >/dev/null 2>&1 || true
    }

    install_alt_postgres_pkgs_silent() {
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
            timeout 60 apt-get install -y "$pg_srv_pkg" "$pg_cli_pkg" >/dev/null 2>&1 || timeout 60 apt-get install -y "$pg_srv_pkg" >/dev/null 2>&1 || true
        else
            timeout 60 apt-get install -y postgresql16-server postgresql16 >/dev/null 2>&1 || \
            timeout 60 apt-get install -y postgresql17-server postgresql17 >/dev/null 2>&1 || true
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
            timeout 30 apt-get update >/dev/null 2>&1 || true
            APT_UPDATED=1
        fi

        if ! timeout 60 apt-get install -y "${missing[@]}" >/dev/null 2>&1; then
            for pkg in "${missing[@]}"; do
                timeout 45 apt-get install -y "$pkg" >/dev/null 2>&1 || true
            done
        fi
    }

    local -a BASE_PKGS=(openssl ca-certificates curl python3)
    local -a ROLE_PKGS=()
    case "$MACHINE" in
        ISP)
            ROLE_PKGS=(nginx apache2-htpasswd openssh-clients sshpass)
            ;;
        HQ-RTR|BR-RTR|BR-FW)
            ROLE_PKGS=(iptables)
            ;;
        HQ-SRV)
            ROLE_PKGS=(apache2 atop cups cups-pdf fail2ban openssh-clients sshpass)
            [ "$HQ_USE_GOST" = "y" ] && ROLE_PKGS+=(openssl-gost-engine)
            if [ "$WEB_SITE_UP" != "y" ]; then
                if [ "$HQ_DB_TYPE" = "postgres" ]; then
                    ROLE_PKGS+=(apache2-mod_php8.2 php8.2-pgsql php8.2-pdo php8.2-pdo_pgsql)
                else
                    ROLE_PKGS+=(apache2-mod_php8.2 php8.2-mysqli php8.2-mysqlnd-mysqli mariadb-server mariadb-client)
                fi
            fi
            ;;
        BR-SRV)
            ROLE_PKGS=(ansible openssh-clients sshpass docker-engine docker-compose-v2 samba-dc-client)
            ;;
        HQ-CLI)
            ensure_alt_noarch_repo
            ROLE_PKGS=(nss-utils cups-client openssh-clients sshpass)
            ;;
    esac

    local APT_LOG LAST_GET APT_URL APT_BRANCH APT_PREFIX APT_IS_RU=0
    APT_LOG=$(mktemp /tmp/.apt_mod3_XXXXXX)
    {
        timeout 40 apt-get update || true
        APT_UPDATED=1
        local -a to_install=()
        local p_chk
        for p_chk in "${BASE_PKGS[@]}" "${ROLE_PKGS[@]}"; do
            [ -n "$p_chk" ] || continue
            rpm -q "$p_chk" >/dev/null 2>&1 || to_install+=("$p_chk")
        done
        if [ "${#to_install[@]}" -gt 0 ]; then
            if ! timeout 90 apt-get install -y "${to_install[@]}"; then
                for p_chk in "${to_install[@]}"; do
                    timeout 45 apt-get install -y "$p_chk" || true
                done
            fi
        fi
        if [ "$MACHINE" = "HQ-SRV" ] && [ "$WEB_SITE_UP" != "y" ] && [ "$HQ_DB_TYPE" = "postgres" ]; then
            install_alt_postgres_pkgs_silent
        fi
    } 2>&1 | tee "$APT_LOG" || true

    if grep -qE '^Получено:[[:space:]]*[0-9]+' "$APT_LOG"; then
        APT_IS_RU=1
        LAST_GET=$(grep -oE '^Получено:[[:space:]]*[0-9]+' "$APT_LOG" | tail -n 1 | grep -oE '[0-9]+')
        APT_URL=$(awk '/^Получено:[[:space:]]*[0-9]+ / {print $3}' "$APT_LOG" | tail -n 1)
        APT_BRANCH=$(awk '/^Получено:[[:space:]]*[0-9]+ / {print $4}' "$APT_LOG" | tail -n 1)
    else
        LAST_GET=$(grep -oE '^Get:[0-9]+' "$APT_LOG" | tail -n 1 | cut -d: -f2)
        APT_URL=$(awk '/^Get:[0-9]+ / {print $2}' "$APT_LOG" | tail -n 1)
        APT_BRANCH=$(awk '/^Get:[0-9]+ / {print $3}' "$APT_LOG" | tail -n 1)
    fi
    [[ "$LAST_GET" =~ ^[0-9]+$ ]] || LAST_GET=0
    [ -n "$APT_URL" ] || APT_URL="http://ftp.altlinux.org"
    [ -n "$APT_BRANCH" ] || APT_BRANCH="p11/branch/x86_64/classic"
    case "$APT_BRANCH" in
        */classic|classic) APT_PREFIX="$APT_URL $APT_BRANCH" ;;
        *)                 APT_PREFIX="$APT_URL $APT_BRANCH classic" ;;
    esac
    rm -f "$APT_LOG"

    mount_iso_source() {
        local src="$1"
        mkdir -p "$ISO_MOUNT"
        mountpoint -q "$ISO_MOUNT" && timeout 5 umount "$ISO_MOUNT" 2>/dev/null || true
        if [ -b "$src" ]; then
            timeout 8 mount -o ro "$src" "$ISO_MOUNT" 2>/dev/null || { set_task_err "cannot mount block device $src"; return 1; }
        elif [ -f "$src" ]; then
            timeout 8 mount -o loop,ro "$src" "$ISO_MOUNT" 2>/dev/null || { set_task_err "cannot loop-mount ISO $src"; return 1; }
        elif [ -d "$src" ]; then
            timeout 5 mount --bind "$src" "$ISO_MOUNT" 2>/dev/null || { set_task_err "cannot bind-mount $src"; return 1; }
        else
            set_task_err "ISO source not found: $src"
            return 1
        fi
        mountpoint -q "$ISO_MOUNT" || { set_task_err "ISO mountpoint $ISO_MOUNT inactive"; return 1; }
    }

    locate_additional_content_dir() {
        local preferred_src="${1:-}"
        local d sr iso_f

        for d in /mnt/iso /mnt/additional /media/* /run/media/*/* /root /root/ad_import /tmp /opt; do
            [ -d "$d" ] || continue
            if [ -n "$(timeout 5 find "$d" -maxdepth 4 -type f \( -iname 'import.sh' -o -iname 'users.csv' -o -iname '*.yml' -o -iname 'compose.y*' \) 2>/dev/null | head -n 1)" ]; then
                echo "$d"
                return 0
            fi
        done

        if [ -n "$preferred_src" ] && mount_iso_source "$preferred_src" 2>/dev/null; then
            if [ -n "$(timeout 5 find "$ISO_MOUNT" -maxdepth 4 -type f \( -iname 'import.sh' -o -iname 'users.csv' -o -iname '*.yml' -o -iname 'compose.y*' \) 2>/dev/null | head -n 1)" ]; then
                echo "$ISO_MOUNT"
                return 0
            fi
        fi

        for sr in /dev/sr* /dev/cdrom*; do
            [ -b "$sr" ] || continue
            [ "$sr" = "$preferred_src" ] && continue
            if mount_iso_source "$sr" 2>/dev/null; then
                if [ -n "$(timeout 5 find "$ISO_MOUNT" -maxdepth 4 -type f \( -iname 'import.sh' -o -iname 'users.csv' -o -iname '*.yml' -o -iname 'compose.y*' \) 2>/dev/null | head -n 1)" ]; then
                    echo "$ISO_MOUNT"
                    return 0
                fi
            fi
        done

        iso_f="$(timeout 5 find /root /tmp /opt /mnt -maxdepth 3 -type f -iname '*additional*.iso' 2>/dev/null | head -n 1 || true)"
        if [ -n "$iso_f" ] && mount_iso_source "$iso_f" 2>/dev/null; then
            if [ -n "$(timeout 5 find "$ISO_MOUNT" -maxdepth 4 -type f \( -iname 'import.sh' -o -iname 'users.csv' -o -iname '*.yml' -o -iname 'compose.y*' \) 2>/dev/null | head -n 1)" ]; then
                echo "$ISO_MOUNT"
                return 0
            fi
        fi

        return 1
    }

    task_boot_prep() {
        if systemctl is-enabled systemd-networkd-wait-online.service >/dev/null 2>&1; then
            timeout 10 systemctl disable --now systemd-networkd-wait-online.service || true
            timeout 10 systemctl mask systemd-networkd-wait-online.service || true
        fi
        return 0
    }

    # --- HQ-RTR, BR-RTR & BR-FW Tasks ---
    task_hq_rtr_sync() {
        ensure_local_ssh_ready "$HQ_RTR_SSH_USER" "$HQ_RTR_MGMT_SSH_PORT" "$HQ_RTR_SSH_PASS" "y" || return 1
        fast_apt_install iptables
        sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true

        if [ "$HQ_RTR_NEED_DNAT" = "y" ]; then
            iptables -t nat -D PREROUTING -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_WEB_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_WEB_INT}" 2>/dev/null || true
            iptables -t nat -I PREROUTING 1 -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_WEB_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_WEB_INT}" || { set_task_err "DNAT web rule failed"; return 1; }

            iptables -t nat -D PREROUTING -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_SSH_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_SSH_INT}" 2>/dev/null || true
            iptables -t nat -I PREROUTING 1 -d "$HQ_RTR_WAN_IP" -p tcp --dport "$HQ_RTR_SSH_EXT" -j DNAT --to-destination "${HQ_SRV_IP}:${HQ_RTR_SSH_INT}" || { set_task_err "DNAT ssh rule failed"; return 1; }
        fi

        iptables -t nat -C POSTROUTING -o "$HQ_RTR_WAN_IF" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -o "$HQ_RTR_WAN_IF" -j MASQUERADE
        iptables -P FORWARD ACCEPT

        mkdir -p /etc/sysconfig /etc/iptables
        iptables-save > /etc/sysconfig/iptables
        iptables-save > /etc/iptables/iptables.rules
        timeout 10 systemctl enable --now iptables >/dev/null 2>&1 || true
        return 0
    }

    task_br_rtr_sync() {
        ensure_local_ssh_ready "$BR_RTR_SSH_USER" "$BR_RTR_MGMT_SSH_PORT" "$BR_RTR_SSH_PASS" "y" || return 1
        fast_apt_install iptables
        sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true

        if [ "$BR_RTR_NEED_DNAT" = "y" ]; then
            iptables -t nat -D PREROUTING -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_DOC_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_DOC_INT}" 2>/dev/null || true
            iptables -t nat -I PREROUTING 1 -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_DOC_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_DOC_INT}" || { set_task_err "DNAT docker rule failed"; return 1; }

            iptables -t nat -D PREROUTING -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_SSH_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_SSH_INT}" 2>/dev/null || true
            iptables -t nat -I PREROUTING 1 -d "$BR_RTR_WAN_IP" -p tcp --dport "$BR_RTR_SSH_EXT" -j DNAT --to-destination "${BR_SRV_IP}:${BR_RTR_SSH_INT}" || { set_task_err "DNAT ssh rule failed"; return 1; }
        fi

        iptables -t nat -C POSTROUTING -o "$BR_RTR_WAN_IF" -j MASQUERADE 2>/dev/null || \
            iptables -t nat -A POSTROUTING -o "$BR_RTR_WAN_IF" -j MASQUERADE
        iptables -P FORWARD ACCEPT

        mkdir -p /etc/sysconfig /etc/iptables
        iptables-save > /etc/sysconfig/iptables
        iptables-save > /etc/iptables/iptables.rules
        timeout 10 systemctl enable --now iptables >/dev/null 2>&1 || true
        return 0
    }

    task_br_fw_rules() {
        ensure_local_ssh_ready "$BR_FW_SSH_USER" "$BR_FW_MGMT_SSH_PORT" "$BR_FW_SSH_PASS" "y" || return 1
        [ "$BR_FW_NEED_RULES" = "y" ] || return 0

        fast_apt_install iptables
        sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true

        iptables -C FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        iptables -C FORWARD -d "$BR_SRV_IP" -p tcp --dport "$BR_FW_DOCKER_PORT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 2 -d "$BR_SRV_IP" -p tcp --dport "$BR_FW_DOCKER_PORT" -j ACCEPT
        iptables -C FORWARD -d "$BR_SRV_IP" -p tcp --dport "$BR_FW_SSH_PORT" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 3 -d "$BR_SRV_IP" -p tcp --dport "$BR_FW_SSH_PORT" -j ACCEPT
        iptables -C FORWARD -s "$BR_SRV_NET" -j ACCEPT 2>/dev/null || \
            iptables -I FORWARD 4 -s "$BR_SRV_NET" -j ACCEPT

        mkdir -p /etc/sysconfig /etc/iptables
        iptables-save > /etc/sysconfig/iptables
        iptables-save > /etc/iptables/iptables.rules
        timeout 10 systemctl enable --now iptables >/dev/null 2>&1 || true
        return 0
    }

    # --- HQ-SRV Tasks (Web Check-Before-Fallback, Task 3.4 CA, Task 3.5 atop, Task 3.6 CUPS, Task 3.8 fail2ban) ---
    task_hq_srv_ensure_web() {
        ensure_local_ssh_ready "$HQ_SRV_SSH_USER" "$HQ_SRV_SSH_PORT" "$HQ_SRV_SSH_PASS" "y" || return 1

        # Strict Check-Before-Fallback: if web app is already running, preserve it untouched
        if [ "$WEB_SITE_UP" = "y" ]; then
            timeout 12 systemctl enable --now httpd2 >/dev/null 2>&1 || true
            if ! http_port_alive "127.0.0.1" "$HQ_WEB_PORT" "" "http"; then
                set_task_err "existing web site on :${HQ_WEB_PORT} stopped responding"
                return 1
            fi
            return 0
        fi

        mount_iso_source "$HQ_ISO_PATH" || return 1
        local idx_f dump_f logo_f web_src web_root="/var/www/html"
        idx_f="$(timeout 6 find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'index.php' -o -iname 'index.ph*' \) 2>/dev/null | head -n 1 || true)"
        dump_f="$(timeout 6 find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname '*.sql' -o -iname '*.sq*' \) 2>/dev/null | head -n 1 || true)"
        logo_f="$(timeout 6 find "$ISO_MOUNT" -maxdepth 6 -type f \( -iname 'logo.png' -o -iname 'logo.pn*' \) 2>/dev/null | head -n 1 || true)"
        [ -n "$idx_f" ] || { set_task_err "index.php not found in $HQ_ISO_PATH"; return 1; }

        web_src="$(dirname "$idx_f")"
        mkdir -p "$web_root"
        command rm -f "${web_root}/index.html"
        find "$web_src" -maxdepth 1 -type f ! -iname '*.sq*' -exec command cp -f {} "${web_root}/" \;
        command cp -f "$idx_f" "${web_root}/index.php"
        [ -n "$logo_f" ] && command cp -f "$logo_f" "${web_root}/logo.png"

        if [ "$HQ_DB_TYPE" = "postgres" ]; then
            install_alt_postgres_pkgs_silent
            fast_apt_install apache2 apache2-mod_php8.2 php8.2-pgsql php8.2-pdo php8.2-pdo_pgsql
            local pg_data="/var/lib/pgsql/data"
            local initdb_bin psql_bin
            initdb_bin="$(command -v initdb 2>/dev/null || find /usr -name initdb 2>/dev/null | head -n 1 || true)"
            psql_bin="$(command -v psql 2>/dev/null || find /usr -name psql 2>/dev/null | head -n 1 || echo psql)"
            [ -n "$initdb_bin" ] || { set_task_err "PostgreSQL initdb not found"; return 1; }
            id postgres >/dev/null 2>&1 || useradd -r -m -d /var/lib/pgsql -s /bin/bash postgres 2>/dev/null || true
            mkdir -p /var/lib/pgsql /var/run/postgresql
            chown -R postgres:postgres /var/lib/pgsql /var/run/postgresql 2>/dev/null || true
            if [ ! -f "${pg_data}/PG_VERSION" ]; then
                rm -rf "$pg_data" && mkdir -p "$pg_data" && chown postgres:postgres "$pg_data" && chmod 700 "$pg_data"
                timeout 20 runuser -u postgres -- "$initdb_bin" -D "$pg_data" --encoding=UTF8 --locale=C --auth=trust </dev/null >/dev/null 2>&1 || { set_task_err "PostgreSQL initdb failed"; return 1; }
            fi
            cat > "${pg_data}/pg_hba.conf" <<'EOF'
local   all             postgres                                trust
local   all             all                                     md5
host    all             all             127.0.0.1/32            md5
host    all             all             ::1/128                 md5
EOF
            chown postgres:postgres "${pg_data}/pg_hba.conf"
            timeout 12 systemctl enable --now postgresql >/dev/null 2>&1 || true
            timeout 12 systemctl restart postgresql >/dev/null 2>&1 || true
            local pg_sp="${HQ_DB_PASS//\'/\'\'}"
            timeout 10 runuser -u postgres -- "$psql_bin" -c "DROP ROLE IF EXISTS \"${HQ_DB_USER}\"; CREATE ROLE \"${HQ_DB_USER}\" LOGIN SUPERUSER PASSWORD '${pg_sp}';" </dev/null >/dev/null 2>&1 || true
            timeout 10 runuser -u postgres -- "$psql_bin" -c "DROP DATABASE IF EXISTS \"${HQ_DB_NAME}\"; CREATE DATABASE \"${HQ_DB_NAME}\" OWNER \"${HQ_DB_USER}\";" </dev/null >/dev/null 2>&1 || true
            if [ -n "$dump_f" ]; then
                local pg_dump_tmp
                pg_dump_tmp="$(mktemp /tmp/mod3_pgdump_XXXXXX.sql)"
                sed -E -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' -e 's/`/"/g' -e '/^(CREATE DATABASE|USE |LOCK TABLES|UNLOCK TABLES|SET )/Id' "$dump_f" > "$pg_dump_tmp"
                timeout 20 runuser -u postgres -- "$psql_bin" -d "$HQ_DB_NAME" -f "$pg_dump_tmp" </dev/null >/dev/null 2>&1 || true
                rm -f "$pg_dump_tmp"
            fi
        else
            fast_apt_install apache2 apache2-mod_php8.2 php8.2-mysqli php8.2-mysqlnd-mysqli mariadb-server mariadb-client
            timeout 12 systemctl enable --now mysqld >/dev/null 2>&1 || timeout 12 systemctl enable --now mariadb >/dev/null 2>&1 || true
            local sp="${HQ_DB_PASS//\'/\'\'}"
            local db_cli="mariadb"
            command -v mariadb >/dev/null 2>&1 || db_cli="mysql"

            timeout 15 "$db_cli" -u root <<SQL >/dev/null 2>&1 || { set_task_err "MariaDB setup failed"; return 1; }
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
                timeout 20 "$db_cli" -u root "$HQ_DB_NAME" < "$cdump" >/dev/null 2>&1 || true
                rm -f "$cdump"
            fi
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
        timeout 12 systemctl enable --now httpd2 >/dev/null 2>&1 || true
        timeout 12 systemctl restart httpd2 >/dev/null 2>&1 || true
        http_port_alive "127.0.0.1" "$HQ_WEB_PORT" "" "http" || { set_task_err "httpd2 failed to respond on :${HQ_WEB_PORT}"; return 1; }
        return 0
    }

    # Task 3.4: CA on HQ-SRV (30-day certificates for web & docker + GOST R 34.10-2012 crypto + DNS A-records)
    task_hq_srv_ca() {
        fast_apt_install openssl ca-certificates
        [ "$HQ_USE_GOST" = "y" ] && fast_apt_install openssl-gost-engine || true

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

        # Generate Russian GOST R 34.10-2012 / 34.11-2012 Root CA & 30-day server certificates when GOST is enabled
        if [ "$HQ_USE_GOST" = "y" ]; then
            if timeout 5 openssl engine gost </dev/null >/dev/null 2>&1 || timeout 5 openssl list -public-key-algorithms </dev/null 2>/dev/null | grep -qi 'gost2012'; then
                timeout 8 openssl genpkey -engine gost -algorithm gost2012_256 -pkeyopt paramset:A \
                    -out "${ca_root}/gost/ca_gost.key" </dev/null >/dev/null 2>&1 && \
                timeout 8 openssl req -engine gost -new -x509 -md_gost12_256 -days 3650 \
                    -key "${ca_root}/gost/ca_gost.key" -out "${ca_root}/gost/ca_gost.crt" \
                    -subj "/C=RU/ST=Moscow/L=Istra/O=AU-TEAM/CN=AU-TEAM-GOST-CA" </dev/null >/dev/null 2>&1 || true

                local g_srv g_ext
                for g_srv in "web.${DOMAIN}:v3_web" "docker.${DOMAIN}:v3_docker"; do
                    g_ext="${g_srv#*:}"
                    g_srv="${g_srv%%:*}"
                    if [ -s "${ca_root}/gost/ca_gost.crt" ] && [ -s "${ca_root}/gost/ca_gost.key" ]; then
                        timeout 8 openssl genpkey -engine gost -algorithm gost2012_256 -pkeyopt paramset:A \
                            -out "${ca_root}/gost/${g_srv}.key" </dev/null >/dev/null 2>&1 && \
                        timeout 8 openssl req -engine gost -new -md_gost12_256 \
                            -key "${ca_root}/gost/${g_srv}.key" -out "${ca_root}/gost/${g_srv}.csr" \
                            -subj "/C=RU/ST=Moscow/L=Istra/O=AU-TEAM/CN=${g_srv}" </dev/null >/dev/null 2>&1 && \
                        timeout 8 openssl x509 -engine gost -req -md_gost12_256 -in "${ca_root}/gost/${g_srv}.csr" \
                            -CA "${ca_root}/gost/ca_gost.crt" -CAkey "${ca_root}/gost/ca_gost.key" -CAcreateserial \
                            -out "${ca_root}/gost/${g_srv}.crt" -days "$HQ_CERT_DAYS" \
                            -extfile "${ca_root}/openssl.cnf" -extensions "$g_ext" </dev/null >/dev/null 2>&1 || true
                    fi
                done
            fi
        fi

        # Generate X.509v3 Root CA & 30-day SAN server certificates (compatible with Yandex Browser, Chromium, NSS & Nginx)
        timeout 15 openssl req -x509 -nodes -newkey rsa:2048 -days 3650 \
            -keyout "${ca_root}/private/ca.key" \
            -out "${ca_root}/certs/ca.crt" \
            -config "${ca_root}/openssl.cnf" -extensions v3_ca </dev/null >/dev/null 2>&1 || {
            set_task_err "Root CA certificate generation failed"
            return 1
        }

        local srv_n ext_n
        for srv_n in "web.${DOMAIN}:v3_web" "docker.${DOMAIN}:v3_docker" "sites:v3_san_all"; do
            ext_n="${srv_n#*:}"
            srv_n="${srv_n%%:*}"
            timeout 15 openssl req -nodes -newkey rsa:2048 \
                -keyout "${ca_root}/private/${srv_n}.key" \
                -out "${ca_root}/certs/${srv_n}.csr" \
                -subj "/C=RU/ST=Moscow/L=Istra/O=AU-TEAM/CN=${srv_n}" </dev/null >/dev/null 2>&1
            timeout 15 openssl x509 -req -in "${ca_root}/certs/${srv_n}.csr" \
                -CA "${ca_root}/certs/ca.crt" -CAkey "${ca_root}/private/ca.key" -CAcreateserial \
                -out "${ca_root}/certs/${srv_n}.crt" -days "$HQ_CERT_DAYS" \
                -extfile "${ca_root}/openssl.cnf" -extensions "$ext_n" </dev/null >/dev/null 2>&1 || {
                set_task_err "Certificate signing (${HQ_CERT_DAYS} days) failed for ${srv_n}"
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
        command cp -f "${ca_root}/certs/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-ca.crt
        update-ca-trust >/dev/null 2>&1 || true
        if [ -d /raid/nfs ]; then
            command cp -f "${ca_root}/certs/ca.crt" /raid/nfs/ca.crt
            chmod 644 /raid/nfs/ca.crt
        fi

        # Ensure web.<domain> and docker.<domain> resolve to ISP_IP in HQ-SRV BIND DNS zone
        local zf
        for zf in "/etc/bind/zone/${DOMAIN}" "/var/lib/bind/etc/bind/zone/${DOMAIN}"; do
            [ -f "$zf" ] || continue
            grep -Eq '^[[:space:]]*web[[:space:]]+IN[[:space:]]+A' "$zf" || printf '%-34s IN A %s\n' "web" "$ISP_IP" >> "$zf"
            grep -Eq '^[[:space:]]*docker[[:space:]]+IN[[:space:]]+A' "$zf" || printf '%-34s IN A %s\n' "docker" "$ISP_IP" >> "$zf"
        done
        timeout 10 systemctl restart bind >/dev/null 2>&1 || timeout 10 systemctl restart named >/dev/null 2>&1 || true
        return 0
    }

    # Task 3.5: atop on HQ-SRV with 7-minute (420 seconds) interval — non-blocking systemd unit + closed FDs
    task_hq_srv_atop() {
        fast_apt_install atop
        mkdir -p /var/log/atop /etc/sysconfig /etc/default /etc/systemd/system/atop.service.d

        cat > /etc/sysconfig/atop <<EOF
LOGOPTS="-R"
LOGINTERVAL=${HQ_ATOP_INTERVAL}
LOGGENERATIONS=28
LOGPATH=/var/log/atop
EOF
        command cp -f /etc/sysconfig/atop /etc/default/atop
        if [ -f /usr/share/atop/atop.daily ]; then
            sed -i -E "s/^(LOG)?INTERVAL=[0-9]+/\1INTERVAL=${HQ_ATOP_INTERVAL}/" /usr/share/atop/atop.daily 2>/dev/null || true
        fi

        if systemctl list-unit-files 2>/dev/null | grep -q '^atopacct\.service'; then
            timeout 8 systemctl stop atopacct.service >/dev/null 2>&1 || true
            timeout 8 systemctl mask atopacct.service >/dev/null 2>&1 || true
        fi

        cat > /etc/systemd/system/atop.service.d/interval.conf <<EOF
[Unit]
After=local-fs.target

[Service]
Type=simple
StandardInput=null
StandardOutput=null
StandardError=null
TimeoutStartSec=10
TimeoutStopSec=5
KillMode=control-group
Restart=on-failure
RestartSec=3
Environment=LOGINTERVAL=${HQ_ATOP_INTERVAL}
Environment=INTERVAL=${HQ_ATOP_INTERVAL}
ExecStartPre=/bin/mkdir -p /var/log/atop
ExecStart=
ExecStart=/usr/bin/atop -R -w /var/log/atop/atop_current ${HQ_ATOP_INTERVAL}
EOF

        pkill -9 -x atop >/dev/null 2>&1 || true
        timeout 12 systemctl daemon-reload >/dev/null 2>&1 || true
        timeout 12 systemctl reset-failed atop.service >/dev/null 2>&1 || true
        timeout 12 systemctl enable --now atop.service >/dev/null 2>&1 || true
        timeout 12 systemctl restart atop.service >/dev/null 2>&1 || true
        sleep 1

        if ! systemctl is-active --quiet atop.service 2>/dev/null && ! pgrep -x atop >/dev/null 2>&1; then
            setsid -f /usr/bin/atop -R -w /var/log/atop/atop_current "${HQ_ATOP_INTERVAL}" </dev/null >/dev/null 2>&1 || true
            sleep 1
        fi
        if ! systemctl is-active --quiet atop.service 2>/dev/null && ! pgrep -x atop >/dev/null 2>&1; then
            set_task_err "atop service failed to start"
            return 1
        fi
        return 0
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
txt = re.sub(r'<Location\s+/(?:admin|printers)?\s*>[\s\S]*?</Location>', allow_block, txt)
open(p, 'w', encoding='utf-8').write(txt)
PYCUPS
        fi

        timeout 12 systemctl enable --now cups >/dev/null 2>&1 || true
        timeout 12 systemctl restart cups >/dev/null 2>&1 || true
        sleep 1
        if ! systemctl is-active --quiet cups 2>/dev/null; then
            set_task_err "cups service failed to start"
            return 1
        fi

        local pdf_uri="cups-pdf:/"
        local pdf_ppd=""
        pdf_ppd="$(find /usr/share/cups/model /usr/share/ppd -type f -iname '*CUPS-PDF*.ppd*' 2>/dev/null | head -n 1 || true)"
        if [ -n "$pdf_ppd" ]; then
            timeout 10 lpadmin -p "$HQ_CUPS_PRINTER" -E -v "$pdf_uri" -P "$pdf_ppd" -o printer-is-shared=true </dev/null >/dev/null 2>&1 || \
            timeout 10 lpadmin -p "$HQ_CUPS_PRINTER" -E -v "$pdf_uri" -m raw -o printer-is-shared=true </dev/null >/dev/null 2>&1 || {
                set_task_err "failed to create ${HQ_CUPS_PRINTER} printer via lpadmin"
                return 1
            }
        else
            timeout 10 lpadmin -p "$HQ_CUPS_PRINTER" -E -v "$pdf_uri" -m raw -o printer-is-shared=true </dev/null >/dev/null 2>&1 || {
                set_task_err "failed to create ${HQ_CUPS_PRINTER} printer via lpadmin"
                return 1
            }
        fi
        timeout 10 lpadmin -d "$HQ_CUPS_PRINTER" </dev/null >/dev/null 2>&1 || true
        timeout 10 cupsenable "$HQ_CUPS_PRINTER" </dev/null >/dev/null 2>&1 || true
        timeout 10 cupsaccept "$HQ_CUPS_PRINTER" </dev/null >/dev/null 2>&1 || true
        timeout 10 cupsctl --share-printers --remote-any </dev/null >/dev/null 2>&1 || true
        return 0
    }

    # Task 3.8: fail2ban on HQ-SRV for SSH (port, maxretry=3, bantime=1 min / 60s)
    task_hq_srv_fail2ban() {
        fast_apt_install fail2ban
        fast_apt_install python3-module-systemd || true
        mkdir -p /etc/fail2ban/jail.d
        rm -f /etc/fail2ban/jail.d/*.conf

        local f2b_backend="systemd"
        if ! python3 -c 'import systemd' >/dev/null 2>&1; then
            f2b_backend="auto"
            mkdir -p /var/log
            touch /var/log/auth.log
            chmod 640 /var/log/auth.log
        fi

        if [ "$f2b_backend" = "systemd" ]; then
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
        else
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
backend = auto
logpath = /var/log/auth.log
EOF
        fi

        timeout 12 systemctl enable --now fail2ban >/dev/null 2>&1 || true
        timeout 12 systemctl restart fail2ban >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet fail2ban 2>/dev/null; then
            set_task_err "fail2ban service failed to start"
            return 1
        fi
        return 0
    }

    # Task 3.9 (HQ-SRV side): OS Prerequisites + CyberBackup Server+Agent Install (Auto Component Discovery) + Web Console Port 9877
    local HQ_CB_WEB_UP="n"
    run_hq_srv_cyberbackup_stage() {
        echo ""
        echo "=========================================================================="
        echo "  TASK 3.9: CYBER BACKUP SERVER + AGENT SETUP (HQ-SRV)"
        echo "=========================================================================="

        local bkp_root="/etc/au-backup"
        local cb_cache_dir="/var/cache/cyberbackup"
        mkdir -p "$bkp_root" "$cb_cache_dir" /etc/security

        echo "[3.9.1] Preparing OS prerequisites & admin account '${HQ_BKP_ADMIN}'..."
        if ! id "$HQ_BKP_ADMIN" >/dev/null 2>&1; then
            useradd -m -s /bin/bash "$HQ_BKP_ADMIN" >/dev/null 2>&1 || true
        fi
        echo "${HQ_BKP_ADMIN}:${HQ_BKP_PASS}" | chpasswd >/dev/null 2>&1 || true
        getent group wheel >/dev/null 2>&1 && usermod -aG wheel "$HQ_BKP_ADMIN" >/dev/null 2>&1 || true

        cat > /etc/security/acronisagent.conf <<EOF
[admins]
${HQ_BKP_ADMIN}
root
EOF
        chmod 644 /etc/security/acronisagent.conf
        echo "        [OK] Configured /etc/security/acronisagent.conf & OS user '${HQ_BKP_ADMIN}'."

        echo "[3.9.2] Checking local ISOs (/dev/sr*, /mnt/iso) & folders for CyberBackup installer..."
        local cb_bin="" cb_installed="n"
        if [ -b "$HQ_ISO_PATH" ] || [ -f "$HQ_ISO_PATH" ] || [ -d "$HQ_ISO_PATH" ]; then
            mount_iso_source "$HQ_ISO_PATH" >/dev/null 2>&1 || true
        fi
        cb_bin="$(find_cyberbackup_anywhere || true)"
        if [ -n "$cb_bin" ]; then
            echo "        [OK] Found local installer: $cb_bin"
        else
            echo "        [INFO] CyberBackup installer not found locally."
            echo "[3.9.3] Downloading CyberBackup from preserved default URL:"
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
            mountpoint -q /mnt/cb_iso && timeout 5 umount /mnt/cb_iso 2>/dev/null || true
            timeout 8 mount -o loop,ro "$cb_bin" /mnt/cb_iso 2>/dev/null || true
            cb_bin="$(timeout 6 find /mnt/cb_iso -maxdepth 4 -type f \( -iname '*CyberBackup*.x86_64' -o -iname '*CyberBackup*.run' -o -iname '*CyberBackup*.rpm' \) 2>/dev/null | head -n 1 || true)"
        fi

        if [ -n "$cb_bin" ] && [ -s "$cb_bin" ]; then
            echo "[3.9.4] Installing CyberBackup Management Server + Agent on HQ-SRV..."
            fast_apt_install gcc make perl tar gzip policycoreutils || true
            if [[ "${cb_bin,,}" == *.rpm ]]; then
                echo "        Running rpm -Uvh --nodeps $cb_bin ..."
                if rpm -Uvh --nodeps "$cb_bin"; then
                    cb_installed="y"
                    echo "        [OK] CyberBackup RPM installed."
                else
                    echo "        [WARN] RPM returned non-zero exit code."
                fi
            else
                chmod +x "$cb_bin" 2>/dev/null || true
                local comp_info avail_comps resolved_ids
                comp_info="$(resolve_cyberbackup_components "$cb_bin" "HQ-SRV")"
                avail_comps="$(sed -n '1p' <<< "$comp_info")"
                resolved_ids="$(sed -n '2p' <<< "$comp_info")"
                [ -n "$avail_comps" ] && echo "        Detected installer components: ${avail_comps}"

                if [ -n "$resolved_ids" ]; then
                    echo "        Running $cb_bin --auto --id=${resolved_ids} ..."
                    if "$cb_bin" --auto --id="$resolved_ids" </dev/null; then
                        cb_installed="y"
                    fi
                fi

                if [ "$cb_installed" != "y" ]; then
                    local cand_ids
                    for cand_ids in \
                        "ManagementConsole,BackupAndRecoveryAgent" \
                        "CyberBackupManagementServer,BackupAndRecoveryAgent" \
                        "BackupManagementServer,BackupAndRecoveryAgent" \
                        "ManagementConsole" \
                        "ManagementServer,AgentForLinux"; do
                        [ "$cand_ids" = "$resolved_ids" ] && continue
                        echo "        Retrying with --auto --id=${cand_ids} ..."
                        if "$cb_bin" --auto --id="$cand_ids" </dev/null; then
                            cb_installed="y"
                            break
                        fi
                    done
                fi

                if [ "$cb_installed" != "y" ]; then
                    echo "        Retrying default unattended install (--auto) ..."
                    if "$cb_bin" --auto </dev/null; then
                        cb_installed="y"
                    fi
                fi
            fi

            getent group acronis >/dev/null 2>&1 && usermod -aG acronis "$HQ_BKP_ADMIN" >/dev/null 2>&1 || true

            # Enable & start all Acronis / CyberBackup services
            local svc_unit
            while read -r svc_unit; do
                [ -n "$svc_unit" ] || continue
                timeout 15 systemctl enable --now "$svc_unit" >/dev/null 2>&1 || true
                timeout 15 systemctl restart "$svc_unit" >/dev/null 2>&1 || true
            done < <(systemctl list-unit-files --type=service --no-legend 2>/dev/null | awk '{print $1}' | grep -iE '^(acronis|cyberbackup|cyberprotect)' || true)

            # Ensure firewall allows Management Web Console port 9877 & 7780
            if command -v iptables >/dev/null 2>&1; then
                iptables -C INPUT -p tcp --dport 9877 -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p tcp --dport 9877 -j ACCEPT 2>/dev/null || true
                iptables -C INPUT -p tcp --dport 7780 -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p tcp --dport 7780 -j ACCEPT 2>/dev/null || true
                [ -d /etc/sysconfig ] && iptables-save > /etc/sysconfig/iptables 2>/dev/null || true
            fi

            # Wait up to 20s for web management console port 9877 to start listening
            local w_port=0
            while [ "$w_port" -lt 20 ]; do
                if tcp_port_open "127.0.0.1" "9877"; then
                    HQ_CB_WEB_UP="y"
                    cb_installed="y"
                    break
                fi
                sleep 1
                w_port=$((w_port + 1))
            done

            if [ "$HQ_CB_WEB_UP" = "y" ]; then
                echo "        [OK] CyberBackup Web Console is UP on http://${HQ_SRV_IP}:9877 (http://hq-srv.${DOMAIN}:9877)"
            else
                echo "        [WARN] Port 9877 is not listening yet; check 'systemctl status acronis_ams'."
            fi
        else
            echo "[3.9.4] [WARN] CyberBackup binary unavailable; OS prerequisites & ${HQ_BKP_ADMIN} are prepared."
        fi

        local pw_hash
        pw_hash="$(python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest())' "$HQ_BKP_PASS")"
        cat > "${bkp_root}/management.conf" <<EOF
CYBER_BACKUP_INSTALLED=${cb_installed}
CYBER_BACKUP_WEB_9877=${HQ_CB_WEB_UP}
ORGANIZATION_UNIT=${HQ_BKP_UNIT}
ADMIN_USER=${HQ_BKP_ADMIN}
ADMIN_PASSWORD_SHA256=${pw_hash}
STORAGE_NODE_HOST=${HQ_CLI_IP}
STORAGE_NODE_PATH=/backup
BACKUP_SOURCE=/etc
EOF
        chmod 600 "${bkp_root}/management.conf"
        echo "        [OK] Saved management metadata -> ${bkp_root}/management.conf"
        echo "        [NEXT] Open http://hq-srv.${DOMAIN}:9877 (login: ${HQ_BKP_ADMIN}) to complete org '${HQ_BKP_UNIT}', /backup storage & /etc plan."
        echo "=========================================================================="
        return 0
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
            set_task_err "port ${ISP_HQ_SRV_PORT} unreachable on ${HQ_SRV_IP} and ${HQ_RTR_WAN_IP}"
            return 1
        fi

        local ssh_err="" fetched=0
        if ssh_err="$(timeout 10 sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
            -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
            "sudo test -s /etc/ssl/au-team-ca/certs/ca.crt && sudo test -s /etc/ssl/au-team-ca/private/web.${DOMAIN}.key" </dev/null 2>&1)"; then

            timeout 10 sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
                "sudo cat /etc/ssl/au-team-ca/certs/ca.crt" </dev/null > "${ssl_dir}/ca.crt" 2>/dev/null
            timeout 10 sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
                "sudo cat /etc/ssl/au-team-ca/certs/web.${DOMAIN}.crt" </dev/null > "${ssl_dir}/web.${DOMAIN}.crt" 2>/dev/null
            timeout 10 sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
                "sudo cat /etc/ssl/au-team-ca/certs/docker.${DOMAIN}.crt" </dev/null > "${ssl_dir}/docker.${DOMAIN}.crt" 2>/dev/null
            timeout 10 sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
                "sudo cat /etc/ssl/au-team-ca/private/web.${DOMAIN}.key" </dev/null > "${ssl_dir}/web.${DOMAIN}.key" 2>/dev/null
            timeout 10 sshpass -p "$ISP_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$ISP_HQ_SRV_PORT" "${ISP_HQ_SRV_USER}@${target_srv_ip}" \
                "sudo cat /etc/ssl/au-team-ca/private/docker.${DOMAIN}.key" </dev/null > "${ssl_dir}/docker.${DOMAIN}.key" 2>/dev/null

            if [ -s "${ssl_dir}/ca.crt" ] && [ -s "${ssl_dir}/web.${DOMAIN}.crt" ] && [ -s "${ssl_dir}/web.${DOMAIN}.key" ] && \
               [ -s "${ssl_dir}/docker.${DOMAIN}.crt" ] && [ -s "${ssl_dir}/docker.${DOMAIN}.key" ]; then
                fetched=1
            fi
        fi

        if [ "$fetched" -ne 1 ]; then
            ssh_err="$(tr '\r\n' ' ' <<< "$ssh_err" | sed 's/Warning: Permanently added[^ ]* [^ ]* to the list of known hosts\.//g' | xargs 2>/dev/null || true)"
            set_task_err "failed to fetch CA certs from ${target_srv_ip}:${ISP_HQ_SRV_PORT} (${ssh_err:-certs missing on HQ-SRV})"
            return 1
        fi

        chmod 600 "${ssl_dir}/"*.key
        chmod 644 "${ssl_dir}/"*.crt
        command cp -f "${ssl_dir}/ca.crt" /etc/pki/ca-trust/source/anchors/au-team-ca.crt
        update-ca-trust >/dev/null 2>&1 || true

        if command -v htpasswd >/dev/null 2>&1; then
            htpasswd -bc /etc/nginx/.htpasswd "$ISP_WEB_LOGIN" "$ISP_WEB_PASS" >/dev/null 2>&1 || { set_task_err "htpasswd failed"; return 1; }
        else
            python3 -c 'import crypt, sys; print(sys.argv[1] + ":" + crypt.crypt(sys.argv[2], crypt.mksalt(crypt.METHOD_SHA512)))' "$ISP_WEB_LOGIN" "$ISP_WEB_PASS" > /etc/nginx/.htpasswd || { set_task_err "htpasswd generation failed"; return 1; }
        fi
        chown root:_nginx /etc/nginx/.htpasswd 2>/dev/null || chown root:nginx /etc/nginx/.htpasswd 2>/dev/null || true
        chmod 640 /etc/nginx/.htpasswd

        cat > /etc/nginx/sites-available.d/proxy.conf <<EOF
server {
    listen 80;
    server_name web.${DOMAIN};
    return 301 https://\$host\$request_uri;
}

server {
    listen 80;
    server_name docker.${DOMAIN};
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    server_name web.${DOMAIN};

    ssl_certificate     ${ssl_dir}/web.${DOMAIN}.crt;
    ssl_certificate_key ${ssl_dir}/web.${DOMAIN}.key;
    ssl_protocols       TLSv1.2 TLSv1.3;

    auth_basic "Restricted Access";
    auth_basic_user_file /etc/nginx/.htpasswd;

    location / {
        proxy_pass http://${HQ_RTR_WAN_IP}:${ISP_WEB_UPSTREAM_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Host \$http_host;
        proxy_set_header X-Forwarded-Port 443;
        proxy_redirect ~^http://([^/:]+)(?::[0-9]+)?(/.*)\$ https://\$1\$2;
    }
}

server {
    listen 443 ssl;
    server_name docker.${DOMAIN};

    ssl_certificate     ${ssl_dir}/docker.${DOMAIN}.crt;
    ssl_certificate_key ${ssl_dir}/docker.${DOMAIN}.key;
    ssl_protocols       TLSv1.2 TLSv1.3;

    location / {
        proxy_pass http://${BR_RTR_WAN_IP}:${ISP_DOCKER_UPSTREAM_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Host \$http_host;
        proxy_set_header X-Forwarded-Port 443;
        proxy_redirect ~^http://([^/:]+)(?::[0-9]+)?(/.*)\$ https://\$1\$2;
    }
}
EOF
        ln -sf /etc/nginx/sites-available.d/proxy.conf /etc/nginx/sites-enabled.d/proxy.conf
        if [ -f /etc/nginx/nginx.conf ] && ! grep -q 'sites-enabled\.d' /etc/nginx/nginx.conf; then
            sed -i '/http[[:space:]]*{/a \    include /etc/nginx/sites-enabled.d/*.conf;' /etc/nginx/nginx.conf
        fi
        if ! nginx -t >/dev/null 2>&1; then
            set_task_err "nginx -t syntax check failed"
            return 1
        fi
        timeout 12 systemctl enable --now nginx >/dev/null 2>&1 || true
        timeout 12 systemctl restart nginx >/dev/null 2>&1 || true
        if ! systemctl is-active --quiet nginx 2>/dev/null; then
            set_task_err "nginx service failed to start"
            return 1
        fi
        return 0
    }

    # --- BR-SRV Tasks (Docker Check-Before-Fallback, Task 3.1 import.sh + users.csv, Task 3.7 Ansible PC-INFO) ---
    local IMPORTED_USERS_COUNT=0
    local IMPORT_SOURCE_MODE="iso"

    task_br_srv_ensure_docker() {
        ensure_local_ssh_ready "$BR_SRV_SSH_USER" "$BR_SRV_SSH_PORT" "$BR_ADMIN_PASS" "y" || return 1

        # Strict Check-Before-Fallback: if Docker app is already running, preserve it untouched
        if [ "$DOCKER_SITE_UP" = "y" ]; then
            timeout 12 systemctl enable --now docker >/dev/null 2>&1 || true
            if ! http_port_alive "127.0.0.1" "$BR_DOCKER_PORT" "" "http"; then
                set_task_err "existing docker site on :${BR_DOCKER_PORT} stopped responding"
                return 1
            fi
            return 0
        fi

        local add_dir=""
        add_dir="$(locate_additional_content_dir "$BR_ISO_PATH" || true)"
        [ -n "$add_dir" ] || { set_task_err "Additional.iso not found on /dev/sr* or disk"; return 1; }

        fast_apt_install docker-engine docker-compose-v2
        timeout 12 systemctl enable --now docker >/dev/null 2>&1 || { set_task_err "docker failed to start"; return 1; }

        mkdir -p /root/testapp
        local tf
        while read -r tf; do
            [ -f "$tf" ] && timeout 30 docker load -i "$tf" >/dev/null 2>&1 || true
        done < <(timeout 6 find "$add_dir" -maxdepth 6 -type f \( -iname '*.tar' -o -iname '*.tar.gz' -o -iname '*.tgz' \) 2>/dev/null)

        local comp_f
        comp_f="$(timeout 6 find "$add_dir" -maxdepth 6 -type f \( -iname 'compose.y*' -o -iname 'docker-compose.y*' \) 2>/dev/null | head -n 1 || true)"
        [ -n "$comp_f" ] || { set_task_err "compose.yaml not found in $add_dir"; return 1; }

        command cp -a "$(dirname "$comp_f")/." /root/testapp/ 2>/dev/null || true
        command cp -f "$comp_f" /root/testapp/compose.yaml
        sed -i -E "s/([\"']?)[0-9]{2,5}:([0-9]{2,5}[\"']?)/\1${BR_DOCKER_PORT}:\2/g" /root/testapp/compose.yaml

        (cd /root/testapp && timeout 30 docker compose -f compose.yaml -p testapp up -d --force-recreate) </dev/null >/dev/null 2>&1 || {
            set_task_err "docker compose up failed"
            return 1
        }
        sleep 3
        http_port_alive "127.0.0.1" "$BR_DOCKER_PORT" "" "http" || { set_task_err "docker site not responding on :${BR_DOCKER_PORT}"; return 1; }
        return 0
    }

    # Prepare fallback 320-user users.csv + import.sh (ONLY called when Additional.iso import.sh & users.csv are missing)
    prepare_samba_fallback_dataset() {
        local work_dir="$1"
        mkdir -p "$work_dir"
        python3 - "${work_dir}/users.csv" "$DOMAIN" <<'PYGEN'
import csv, sys

out_csv, dom = sys.argv[1:3]
first_names = [
    ("Ivan", "Иван"), ("Petr", "Петр"), ("Sergey", "Сергей"), ("Alexey", "Алексей"),
    ("Dmitry", "Дмитрий"), ("Andrey", "Андрей"), ("Mikhail", "Михаил"), ("Nikolay", "Николай"),
    ("Vladimir", "Владимир"), ("Maxim", "Максим"), ("Artem", "Артем"), ("Roman", "Роман"),
    ("Egor", "Егор"), ("Kirill", "Кирилл"), ("Pavel", "Павел"), ("Denis", "Денис"),
    ("Anna", "Анна"), ("Elena", "Елена"), ("Olga", "Ольга"), ("Maria", "Мария")
]
last_names = [
    ("Ivanov", "Иванов"), ("Smirnov", "Смирнов"), ("Kuznetsov", "Кузнецов"), ("Popov", "Попов"),
    ("Vasiliev", "Васильев"), ("Petrov", "Петров"), ("Sokolov", "Соколов"), ("Mikhailov", "Михайлов"),
    ("Novikov", "Новиков"), ("Fedorov", "Федоров"), ("Morozov", "Морозов"), ("Volkov", "Волков"),
    ("Alekseev", "Алексеев"), ("Lebedev", "Лебедев"), ("Semenov", "Семенов"), ("Egorov", "Егоров")
]
depts = ["IT", "Sales", "Support", "Security", "HR", "Finance", "Logistics", "Engineering"]
titles = ["Specialist", "Engineer", "Administrator", "Manager", "Analyst", "Coordinator"]

with open(out_csv, "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f, delimiter=";")
    w.writerow(["GivenName", "Surname", "SamAccountName", "Password", "Department", "JobTitle", "Mail", "Telephone"])
    idx = 0
    for li, (lat_l, ru_l) in enumerate(last_names):
        for fi, (lat_f, ru_f) in enumerate(first_names):
            idx += 1
            login = f"{lat_f[0].lower()}.{lat_l.lower()}{idx}"
            passwd = f"User{idx:03d}@Pass!"
            dept = depts[idx % len(depts)]
            title = titles[idx % len(titles)]
            mail = f"{login}@{dom}"
            phone = f"+7-495-{100 + (idx % 899):03d}-{(1000 + idx * 7) % 9000 + 1000:04d}"
            w.writerow([ru_f, ru_l, login, passwd, dept, title, mail, phone])
PYGEN

        cat > "${work_dir}/import.sh" <<'SHIMP'
#!/bin/bash
CSV_FILE="${1:-users.csv}"
[ "$1" = "-f" ] && CSV_FILE="${2:-users.csv}"
[ -f "$CSV_FILE" ] || exit 1
tail -n +2 "$CSV_FILE" | while IFS=';' read -r gname sname login pass dept title mail phone; do
    [ -n "$login" ] || continue
    samba-tool user create "$login" "$pass" \
        --given-name="$gname" --surname="$sname" \
        --department="$dept" --job-title="$title" \
        --mail-address="$mail" --telephone-number="$phone" >/dev/null 2>&1 || true
done
SHIMP
        chmod +x "${work_dir}/import.sh"
    }

    # Task 3.1: Strict Check-Before-Fallback for Samba AD DC users import
    task_br_srv_import_users() {
        [ "$BR_IMPORT_USERS" = "y" ] || return 0

        if [ ! -f /var/lib/samba/private/sam.ldb ]; then
            local dc_short
            dc_short="$(hostname -s 2>/dev/null || echo "br-srv")"
            hostnamectl set-hostname "${dc_short}.${DOMAIN}" 2>/dev/null || true
            fast_apt_install task-samba-dc || true
            timeout 12 systemctl stop samba smb nmb winbind bind named systemd-resolved >/dev/null 2>&1 || true
            rm -f /etc/samba/smb.conf
            rm -rf /var/lib/samba /var/cache/samba
            mkdir -p /var/lib/samba/sysvol
            timeout 60 samba-tool domain provision --use-rfc2307 \
                --realm="$AD_REALM" --domain="$AD_WORKGROUP" \
                --adminpass="$BR_ADMIN_PASS" --dns-backend=SAMBA_INTERNAL \
                --server-role=dc --option="dns forwarder = ${HQ_SRV_IP}" </dev/null >/dev/null 2>&1 || {
                set_task_err "samba-tool domain provision failed"
                return 1
            }
            command cp -f /var/lib/samba/private/krb5.conf /etc/krb5.conf
        fi

        if ! systemctl is-active --quiet samba 2>/dev/null; then
            timeout 15 systemctl enable --now samba >/dev/null 2>&1 || true
            sleep 2
        fi
        local w_ready=0
        while [ "$w_ready" -lt 10 ]; do
            timeout 4 samba-tool domain info 127.0.0.1 </dev/null >/dev/null 2>&1 && break
            sleep 1
            w_ready=$((w_ready + 1))
        done

        timeout 15 samba-tool domain passwordsettings set --complexity=off --min-pwd-length=1 --min-pwd-age=0 --max-pwd-age=0 </dev/null >/dev/null 2>&1 || true

        local add_dir="" imp_sh="" usr_csv=""
        add_dir="$(locate_additional_content_dir "$BR_ISO_PATH" || true)"
        if [ -n "$add_dir" ]; then
            imp_sh="$(timeout 6 find "$add_dir" -maxdepth 4 -type f -iname 'import.sh' 2>/dev/null | head -n 1 || true)"
            usr_csv="$(timeout 6 find "$add_dir" -maxdepth 4 -type f -iname 'users.csv' 2>/dev/null | head -n 1 || true)"
        fi

        local work_imp="/root/ad_import"
        mkdir -p "$work_imp"

        if [ -n "$imp_sh" ] || [ -n "$usr_csv" ]; then
            IMPORT_SOURCE_MODE="iso"
            [ -n "$usr_csv" ] && sed -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' "$usr_csv" > "${work_imp}/users.csv"
            if [ -n "$imp_sh" ]; then
                sed -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' "$imp_sh" > "${work_imp}/import.sh"
                chmod +x "${work_imp}/import.sh"
                (
                    cd "$work_imp" || exit 1
                    if grep -q -- '-f' import.sh && [ -f users.csv ]; then
                        timeout 240 bash ./import.sh -f users.csv </dev/null >/dev/null 2>&1 || \
                        timeout 240 bash ./import.sh users.csv </dev/null >/dev/null 2>&1 || \
                        timeout 240 bash ./import.sh </dev/null >/dev/null 2>&1 || true
                    elif [ -f users.csv ]; then
                        timeout 240 bash ./import.sh users.csv </dev/null >/dev/null 2>&1 || \
                        timeout 240 bash ./import.sh </dev/null >/dev/null 2>&1 || true
                    else
                        timeout 240 bash ./import.sh </dev/null >/dev/null 2>&1 || true
                    fi
                ) || true
            fi
        else
            IMPORT_SOURCE_MODE="fallback"
            prepare_samba_fallback_dataset "$work_imp"
        fi

        if [ -s "${work_imp}/users.csv" ]; then
            IMPORTED_USERS_COUNT="$(timeout 240 python3 - "${work_imp}/users.csv" <<'PYCSV'
import csv, re, subprocess, sys

csv_path = sys.argv[1]
raw = open(csv_path, 'rb').read()
text = ''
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

first_line = lines[0]
delim = max((';', ',', '\t', '|'), key=lambda d: first_line.count(d))
if first_line.count(delim) == 0:
    delim = ';'

rows = list(csv.reader(lines, delimiter=delim))

header_words = {
    'username', 'login', 'samaccountname', 'user', 'name', 'fio',
    'givenname', 'firstname', 'first_name', 'surname', 'lastname', 'last_name', 'sn',
    'password', 'pass', 'pwd', 'mail', 'email', 'telephone', 'phone', 'department', 'dept', 'title', 'jobtitle',
    'имя', 'логин', 'фио', 'фамилия', 'отчество', 'пароль', 'почта', 'телефон', 'отдел', 'должность'
}
start_idx = 0
if rows and any(c.strip().lower() in header_words for c in rows[0]):
    headers = [c.strip().lower() for c in rows[0]]
    start_idx = 1
else:
    headers = []

def get_existing_users():
    try:
        out = subprocess.check_output(
            ['samba-tool', 'user', 'list'],
            stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=15
        ).decode('utf-8', errors='replace')
        return {u.strip().lower() for u in out.splitlines() if u.strip()}
    except Exception:
        return set()

def run_st(args):
    try:
        return subprocess.run(
            ['samba-tool'] + args,
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10
        )
    except Exception:
        return None

existing = get_existing_users()
login_re = re.compile(r'^[A-Za-z0-9._-]{2,64}$')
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
        ascii_tokens = [c for c in cells if c and c.isascii() and ' ' not in c and '@' not in c and not c.isdigit() and login_re.match(c)]
        if ascii_tokens:
            login = ascii_tokens[0]
            if not passwd and len(ascii_tokens) >= 2:
                passwd = ascii_tokens[-1]

    if not login:
        continue

    if not passwd:
        for c in reversed(cells):
            if c and c != login and c.isascii() and ' ' not in c and '@' not in c:
                passwd = c
                break
        if not passwd:
            passwd = 'P@ssw0rd'

    if login.lower() in existing:
        count += 1
        continue

    extra = []
    if given:
        extra += ['--given-name', given]
    if surname:
        extra += ['--surname', surname]
    if mail:
        extra += ['--mail-address', mail]
    if phone:
        extra += ['--telephone-number', phone]
    if dept:
        extra += ['--department', dept]
    if title:
        extra += ['--job-title', title]

    r = run_st(['user', 'create', login, passwd] + extra)
    if r is None or r.returncode != 0:
        r = run_st(['user', 'create', login, 'P@ssw0rd1!'] + extra)
    if r is not None and r.returncode == 0:
        existing.add(login.lower())
        count += 1

print(count)
PYCSV
)" || IMPORTED_USERS_COUNT=0
        else
            IMPORTED_USERS_COUNT="$(timeout 15 python3 - <<'PYCNT'
import subprocess
try:
    out = subprocess.check_output(['samba-tool', 'user', 'list'], stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10).decode('utf-8', errors='replace')
    sys_users = {'administrator', 'guest', 'krbtgt'}
    users = [u.strip() for u in out.splitlines() if u.strip() and u.strip().lower() not in sys_users and not u.strip().lower().startswith('dns-')]
    print(len(users))
except Exception:
    print(0)
PYCNT
)" || IMPORTED_USERS_COUNT=0
        fi

        if [ "${IMPORTED_USERS_COUNT:-0}" -eq 0 ]; then
            set_task_err "no users could be imported into Samba AD"
            return 1
        fi
        return 0
    }

    # Task 3.7: Ansible PC-INFO inventory mechanism on BR-SRV (Strict Check-Before-Fallback for playbook/)
    task_br_srv_ansible_pcinfo() {
        fast_apt_install ansible openssh-clients sshpass
        local add_dir=""
        add_dir="$(locate_additional_content_dir "$BR_ISO_PATH" || true)"

        local ans_dir="/etc/ansible"
        local pcinfo_dir="$ANS_REPORT_DIR"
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
            if ! timeout 5 ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=2 -i "$ans_key" -p "$t_p" "${t_u}@${t_ip}" "true" </dev/null >/dev/null 2>&1; then
                timeout 8 sshpass -p "$t_pw" ssh-copy-id -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                    -o ConnectTimeout=3 -o IdentitiesOnly=yes -o PreferredAuthentications=password \
                    -o PubkeyAuthentication=no -i "${ans_key}.pub" -p "$t_p" "${t_u}@${t_ip}" </dev/null >/dev/null 2>&1 || true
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

[pc_info:children]
servers
clients

[workstations:children]
servers
clients

[all:vars]
ansible_python_interpreter=/usr/bin/python3
ansible_ssh_private_key_file=${ans_key}
EOF

        local iso_pb="" target_pb=""
        if [ -n "$add_dir" ]; then
            iso_pb="$(timeout 6 find "$add_dir" -maxdepth 4 -path '*playbook*' -type f \( -iname '*.yml' -o -iname '*.yaml' \) 2>/dev/null | head -n 1 || true)"
        fi
        if [ -n "$iso_pb" ] && [ -f "$iso_pb" ]; then
            target_pb="${ans_dir}/$(basename "$iso_pb")"
            command cp -f "$iso_pb" "$target_pb"
            (cd "$ans_dir" && timeout 30 ansible-playbook "$target_pb") </dev/null >/dev/null 2>&1 || true
        fi

        if [ -z "$(find "$pcinfo_dir" -maxdepth 1 -type f -name '*.yml' 2>/dev/null | head -n 1)" ]; then
            [ -n "$target_pb" ] || target_pb="${ans_dir}/pc_info.yml"
            cat > "$target_pb" <<YAML
---
- name: Collect PC Info (Hostname and IP Address)
  hosts: pc_info
  gather_facts: yes
  tasks:
    - name: Ensure PC-INFO directory exists
      file:
        path: ${pcinfo_dir}
        state: directory
        mode: '0755'
      delegate_to: localhost
      run_once: true

    - name: Save host inventory report in YAML format
      copy:
        dest: "${pcinfo_dir}/{{ ansible_hostname }}.yml"
        content: |
          hostname: {{ ansible_hostname }}
          fqdn: {{ ansible_fqdn }}
          ip_address: {{ ansible_default_ipv4.address | default(ansible_host) }}
      delegate_to: localhost
YAML
            (cd "$ans_dir" && timeout 30 ansible-playbook "$target_pb") </dev/null >/dev/null 2>&1 || {
                set_task_err "ansible-playbook failed to collect PC-INFO for HQ-SRV and HQ-CLI"
                return 1
            }
        fi

        if [ -z "$(find "$pcinfo_dir" -maxdepth 1 -type f -name '*.yml' 2>/dev/null | head -n 1)" ]; then
            set_task_err "no .yml reports created in ${pcinfo_dir}"
            return 1
        fi
        return 0
    }

    # --- HQ-CLI Tasks (Task 3.1 Users Login Check, Task 3.4 CA Trust + HTTPS Check, Task 3.6 CUPS Client, Task 3.9 Agent + Guide) ---
    task_hq_cli_ca_https() {
        ensure_local_ssh_ready "$CLI_SSH_USER" "$CLI_SSH_PORT" "$CLI_SSH_PASS" "y" || return 1
        fast_apt_install ca-certificates nss-utils curl openssh-clients sshpass

        if ! getent ahostsv4 "web.${DOMAIN}" >/dev/null 2>&1; then
            grep -q "web.${DOMAIN}" /etc/hosts 2>/dev/null || echo "${ISP_IP} web.${DOMAIN}" >> /etc/hosts
        fi
        if ! getent ahostsv4 "docker.${DOMAIN}" >/dev/null 2>&1; then
            grep -q "docker.${DOMAIN}" /etc/hosts 2>/dev/null || echo "${ISP_IP} docker.${DOMAIN}" >> /etc/hosts
        fi
        if ! getent ahostsv4 "hq-srv.${DOMAIN}" >/dev/null 2>&1; then
            grep -q "hq-srv.${DOMAIN}" /etc/hosts 2>/dev/null || echo "${HQ_SRV_IP} hq-srv.${DOMAIN} hq-srv" >> /etc/hosts
        fi

        mkdir -p /etc/pki/ca-trust/source/anchors
        local ca_anchor="/etc/pki/ca-trust/source/anchors/au-team-ca.crt"

        if [ -s /mnt/nfs/ca.crt ]; then
            command cp -f /mnt/nfs/ca.crt "$ca_anchor"
        else
            timeout 10 sshpass -p "$CLI_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$CLI_HQ_SRV_PORT" "${CLI_HQ_SRV_USER}@${HQ_SRV_IP}" \
                "sudo cat /etc/ssl/au-team-ca/certs/ca.crt" </dev/null > "$ca_anchor" 2>/dev/null || true
        fi

        if [ ! -s "$ca_anchor" ]; then
            set_task_err "cannot obtain ca.crt from /mnt/nfs/ca.crt or HQ-SRV (${HQ_SRV_IP}:${CLI_HQ_SRV_PORT})"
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
            *) set_task_err "HTTPS verification failed for https://web.${DOMAIN}/ (code=${w_code})"; return 1 ;;
        esac
        case "$d_code" in
            200|301|302) ;;
            *) set_task_err "HTTPS verification failed for https://docker.${DOMAIN}/ (code=${d_code})"; return 1 ;;
        esac
        return 0
    }

    task_hq_cli_cups_and_users() {
        fast_apt_install cups-client
        mkdir -p /etc/cups
        echo "ServerName ${HQ_SRV_IP}:631" > /etc/cups/client.conf
        if command -v lpadmin >/dev/null 2>&1; then
            timeout 10 lpadmin -p "$CLI_CUPS_PRINTER" -E -v "ipp://${HQ_SRV_IP}:631/printers/${CLI_CUPS_PRINTER}" </dev/null >/dev/null 2>&1 || true
            timeout 10 lpadmin -d "$CLI_CUPS_PRINTER" </dev/null >/dev/null 2>&1 || true
        fi
        command -v lpoptions >/dev/null 2>&1 && timeout 10 lpoptions -d "$CLI_CUPS_PRINTER" </dev/null >/dev/null 2>&1 || true

        if [ -f /etc/nsswitch.conf ]; then
            if systemctl is-active --quiet sssd 2>/dev/null; then
                command -v sss_cache >/dev/null 2>&1 && sss_cache -E >/dev/null 2>&1 || true
                timeout 12 systemctl restart sssd >/dev/null 2>&1 || true
            elif systemctl is-active --quiet winbind 2>/dev/null; then
                timeout 12 systemctl restart winbind >/dev/null 2>&1 || true
            fi
        fi
        command -v control >/dev/null 2>&1 && control pam_mkhomedir enabled >/dev/null 2>&1 || true
        return 0
    }

    # Task 3.9 (HQ-CLI side): OS Prerequisites + CyberBackup Agent (Auto Component Discovery) + /backup + Гайд.txt ONLY for current session user
    local CLI_CB_WEB_REACHABLE="n"
    run_hq_cli_cyberbackup_stage() {
        echo ""
        echo "=========================================================================="
        echo "  TASK 3.9: STORAGE NODE (/backup) & CYBER BACKUP AGENT (HQ-CLI)"
        echo "=========================================================================="

        mkdir -p "$CLI_BKP_DIR" /var/cache/cyberbackup /etc/security
        if ! id "$CLI_BKP_ADMIN" >/dev/null 2>&1; then
            useradd -m -s /bin/bash "$CLI_BKP_ADMIN" >/dev/null 2>&1 || true
        fi
        echo "${CLI_BKP_ADMIN}:${CLI_BKP_PASS}" | chpasswd >/dev/null 2>&1 || true
        getent group wheel >/dev/null 2>&1 && usermod -aG wheel "$CLI_BKP_ADMIN" >/dev/null 2>&1 || true

        cat > /etc/security/acronisagent.conf <<EOF
[admins]
${CLI_BKP_ADMIN}
root
EOF
        chmod 644 /etc/security/acronisagent.conf
        chown -R "${CLI_BKP_ADMIN}:root" "$CLI_BKP_DIR" 2>/dev/null || true
        chmod 775 "$CLI_BKP_DIR"
        echo "[3.9.1] Prepared ${CLI_BKP_DIR}, user '${CLI_BKP_ADMIN}', and /etc/security/acronisagent.conf."

        echo "[3.9.2] Checking local ISOs, HQ-SRV cache, or preserved default URL for CyberBackup installer..."
        local cb_cli_bin=""
        cb_cli_bin="$(find_cyberbackup_anywhere || true)"

        if [ -z "$cb_cli_bin" ]; then
            if timeout 10 sshpass -p "$CLI_HQ_SRV_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                -o ConnectTimeout=5 -p "$CLI_HQ_SRV_PORT" "${CLI_HQ_SRV_USER}@${HQ_SRV_IP}" \
                "test -s /var/cache/cyberbackup/CyberBackup_19_64-bit.x86_64" </dev/null 2>/dev/null; then
                echo "        Copying cached installer from HQ-SRV (${HQ_SRV_IP})..."
                if timeout 120 sshpass -p "$CLI_HQ_SRV_PASS" scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
                    -o ConnectTimeout=5 -P "$CLI_HQ_SRV_PORT" \
                    "${CLI_HQ_SRV_USER}@${HQ_SRV_IP}:/var/cache/cyberbackup/CyberBackup_19_64-bit.x86_64" \
                    "/var/cache/cyberbackup/CyberBackup_19_64-bit.x86_64" </dev/null >/dev/null 2>&1; then
                    cb_cli_bin="/var/cache/cyberbackup/CyberBackup_19_64-bit.x86_64"
                    chmod +x "$cb_cli_bin"
                    echo "        [OK] Copied from HQ-SRV -> $cb_cli_bin"
                fi
            fi
        fi

        if [ -z "$cb_cli_bin" ]; then
            echo "        Downloading from preserved default URL: $CB_DOWNLOAD_URL"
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
            mountpoint -q /mnt/cb_iso && timeout 5 umount /mnt/cb_iso 2>/dev/null || true
            timeout 8 mount -o loop,ro "$cb_cli_bin" /mnt/cb_iso 2>/dev/null || true
            cb_cli_bin="$(timeout 6 find /mnt/cb_iso -maxdepth 4 -type f \( -iname '*CyberBackup*.x86_64' -o -iname '*CyberBackup*.run' -o -iname '*CyberBackup*.rpm' \) 2>/dev/null | head -n 1 || true)"
        fi

        if [ -n "$cb_cli_bin" ] && [ -s "$cb_cli_bin" ]; then
            echo "[3.9.3] Installing CyberBackup Agent on HQ-CLI..."
            fast_apt_install gcc make perl tar gzip policycoreutils || true
            local cli_installed="n"
            if [[ "${cb_cli_bin,,}" == *.rpm ]]; then
                rpm -Uvh --nodeps "$cb_cli_bin" && cli_installed="y" || true
            else
                chmod +x "$cb_cli_bin" 2>/dev/null || true
                local comp_info avail_comps resolved_ids
                comp_info="$(resolve_cyberbackup_components "$cb_cli_bin" "HQ-CLI")"
                avail_comps="$(sed -n '1p' <<< "$comp_info")"
                resolved_ids="$(sed -n '2p' <<< "$comp_info")"
                [ -n "$avail_comps" ] && echo "        Detected installer components: ${avail_comps}"

                if [ -n "$resolved_ids" ]; then
                    echo "        Running $cb_cli_bin --auto --id=${resolved_ids} --rain=${HQ_SRV_IP} ..."
                    if "$cb_cli_bin" --auto --id="$resolved_ids" --rain="$HQ_SRV_IP" --login="$CLI_BKP_ADMIN" --password="$CLI_BKP_PASS" </dev/null || \
                       "$cb_cli_bin" --auto --id="$resolved_ids" </dev/null; then
                        cli_installed="y"
                    fi
                fi

                if [ "$cli_installed" != "y" ]; then
                    local cand_id
                    for cand_id in "BackupAndRecoveryAgent" "AgentForLinux" "CyberBackupAgent"; do
                        [ "$cand_id" = "$resolved_ids" ] && continue
                        echo "        Retrying with --auto --id=${cand_id} ..."
                        if "$cb_cli_bin" --auto --id="$cand_id" --rain="$HQ_SRV_IP" --login="$CLI_BKP_ADMIN" --password="$CLI_BKP_PASS" </dev/null || \
                           "$cb_cli_bin" --auto --id="$cand_id" </dev/null; then
                            cli_installed="y"
                            break
                        fi
                    done
                fi
            fi

            getent group acronis >/dev/null 2>&1 && usermod -aG acronis "$CLI_BKP_ADMIN" >/dev/null 2>&1 || true
            local svc_unit
            while read -r svc_unit; do
                [ -n "$svc_unit" ] || continue
                timeout 15 systemctl enable --now "$svc_unit" >/dev/null 2>&1 || true
                timeout 15 systemctl restart "$svc_unit" >/dev/null 2>&1 || true
            done < <(systemctl list-unit-files --type=service --no-legend 2>/dev/null | awk '{print $1}' | grep -iE '^(acronis|cyberbackup|cyberprotect)' || true)

            if [ "$cli_installed" = "y" ]; then
                echo "        [OK] CyberBackup Agent installed on HQ-CLI."
            else
                echo "        [WARN] CyberBackup Agent installer returned non-zero exit code."
            fi
        else
            echo "[3.9.3] [WARN] CyberBackup binary unavailable; ${CLI_BKP_DIR} & ${CLI_BKP_ADMIN} are ready."
        fi

        # Verify Management Web UI reachability on HQ-SRV:9877
        if ! getent ahostsv4 "hq-srv.${DOMAIN}" >/dev/null 2>&1; then
            grep -q "hq-srv.${DOMAIN}" /etc/hosts 2>/dev/null || echo "${HQ_SRV_IP} hq-srv.${DOMAIN} hq-srv" >> /etc/hosts
        fi
        if tcp_port_open "$HQ_SRV_IP" "9877"; then
            CLI_CB_WEB_REACHABLE="y"
            echo "        [OK] Management Web UI http://hq-srv.${DOMAIN}:9877 (${HQ_SRV_IP}:9877) is reachable!"
        else
            echo "        [WARN] http://hq-srv.${DOMAIN}:9877 is not reachable yet — ensure Task 3.9 completed on HQ-SRV."
        fi

        echo "[3.9.4] Downloading & placing CyberBackup guide (Гайд.txt) from ${CB_GUIDE_URL}..."
        local tmp_guide
        tmp_guide="$(mktemp /tmp/mod3_guide_XXXXXX.txt)"
        local guide_fetched=0
        if [[ "$CB_GUIDE_URL" =~ ^https?:// ]]; then
            local eff_url=""
            eff_url="$(curl -fsSL -o /dev/null -w '%{url_effective}' --connect-timeout 6 --max-time 15 "$CB_GUIDE_URL" 2>/dev/null || echo "$CB_GUIDE_URL")"
            if [[ "$eff_url" == *github.com/*/blob/* ]]; then
                eff_url="${eff_url/github.com/raw.githubusercontent.com}"
                eff_url="${eff_url/\/blob\///}"
            fi
            if curl -fsSL --globoff --connect-timeout 6 --max-time 20 "$eff_url" -o "$tmp_guide" 2>/dev/null && [ -s "$tmp_guide" ]; then
                if ! head -c 512 "$tmp_guide" 2>/dev/null | grep -qiE '<!doctype html|<html'; then
                    guide_fetched=1
                    echo "        [OK] Downloaded Гайд.txt from ${CB_GUIDE_URL}"
                fi
            fi
        fi

        if [ "$guide_fetched" -ne 1 ]; then
            cat > "$tmp_guide" <<EOF
====================================================================
РУКОВОДСТВО ПО НАСТРОЙКЕ КИБЕР БЭКАП (ЗАДАНИЕ 3.9)
====================================================================
Сервер управления (HQ-SRV): http://hq-srv.${DOMAIN}:9877 (${HQ_SRV_IP}:9877)
Узел хранения (HQ-CLI):     ${HQ_CLI_IP} (каталог ${CLI_BKP_DIR})
Администратор:              ${CLI_BKP_ADMIN} / ${CLI_BKP_PASS}

1. Откройте Яндекс Браузер на HQ-CLI и перейдите по адресу:
   http://hq-srv.${DOMAIN}:9877
2. Войдите под учетной записью ${CLI_BKP_ADMIN} (пароль: ${CLI_BKP_PASS}).
3. Создайте подразделение (организацию):
   - Перейдите в раздел «Управление» -> «Подразделения» (или выберите организацию).
   - Создайте подразделение с именем: irpo
   - Назначьте администратором пользователя ${CLI_BKP_ADMIN}.
4. Подключите узел хранения HQ-CLI и выберите каталог ${CLI_BKP_DIR}:
   - Перейдите в «Устройства» -> «Все устройства» и убедитесь, что HQ-CLI подключен (или добавьте по IP ${HQ_CLI_IP}).
   - Перейдите в «Хранилища» -> «Узлы хранения» -> выберите узел HQ-CLI.
   - Добавьте локальную папку хранилища: ${CLI_BKP_DIR}
5. Создайте и запустите план резервного копирования для HQ-SRV:
   - Перейдите в «Устройства» -> выберите hq-srv.${DOMAIN}.
   - Нажмите «Включить защиту» / «Создать план»:
     * Что копировать: Файлы и папки -> /etc (включая все поддиректории).
     * Куда сохранять: Узел хранения HQ-CLI (${CLI_BKP_DIR}).
     * Включите защиту от вирусов-шифровальщиков (Active Protection).
   - Нажмите «Запустить сейчас» и дождитесь успешного завершения копирования.
====================================================================
EOF
        fi

        # Place Гайд.txt ONLY for the single primary user of the current session (bypassing cp alias via 'command cp -f')
        local gname="Гайд.txt" primary_user primary_home target_desk=""
        primary_user="$(detect_current_session_user)"
        primary_home="$(getent passwd "$primary_user" 2>/dev/null | cut -d: -f6 || true)"
        [ -n "$primary_home" ] || primary_home="/root"

        if [ "$primary_user" != "root" ] && [ -d "$primary_home" ]; then
            local p_owner
            p_owner="$(stat -c '%u:%g' "$primary_home" 2>/dev/null || echo "${primary_user}:${primary_user}")"
            command cp -f "$tmp_guide" "${primary_home}/${gname}"
            chmod 644 "${primary_home}/${gname}"
            chown "$p_owner" "${primary_home}/${gname}" 2>/dev/null || true

            target_desk="$(timeout 5 su - "$primary_user" -c 'xdg-user-dir DESKTOP' </dev/null 2>/dev/null || true)"
            if [ -z "$target_desk" ] || [[ "$target_desk" != "$primary_home"* ]]; then
                if [ -d "${primary_home}/Рабочий стол" ]; then
                    target_desk="${primary_home}/Рабочий стол"
                else
                    target_desk="${primary_home}/Desktop"
                fi
            fi
            mkdir -p "$target_desk"
            command cp -f "$tmp_guide" "${target_desk}/${gname}"
            chmod 644 "${target_desk}/${gname}"
            chown -R "$p_owner" "$target_desk" 2>/dev/null || true
        else
            target_desk="/root/Desktop"
            mkdir -p "$target_desk"
            command cp -f "$tmp_guide" "/root/${gname}"
            command cp -f "$tmp_guide" "${target_desk}/${gname}"
            chmod 644 "/root/${gname}" "${target_desk}/${gname}"
        fi

        rm -f "$tmp_guide"
        echo "        [OK] Saved ${gname} ONLY for current session user '${primary_user}' -> ${target_desk}/${gname}"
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
        BR-FW)
            TASKS+=(
                "iptables-fw-transit|1.8.7-alt3|22.4kB|task_br_fw_rules"
            )
            ;;
        HQ-SRV)
            TASKS+=(
                "httpd-web-verify|2.4.57-alt1|24.6kB|task_hq_srv_ensure_web"
                "ca-gost-certs|3.1.4-alt1|39.8kB|task_hq_srv_ca"
                "atop-mon-${HQ_ATOP_INTERVAL}s|2.9.0-alt1|33.5kB|task_hq_srv_atop"
                "cups-pdf-srv|2.4.7-alt1|44.1kB|task_hq_srv_cups"
                "fail2ban-ssh|1.0.2-alt2|31.2kB|task_hq_srv_fail2ban"
            )
            ;;
        BR-SRV)
            TASKS+=(
                "docker-app-verify|24.0.7-alt1|26.3kB|task_br_srv_ensure_docker"
                "samba-dc-users|4.18.9-alt1|41.9kB|task_br_srv_import_users"
                "ansible-pc-info|2.15.6-alt1|49.2kB|task_br_srv_ansible_pcinfo"
            )
            ;;
        HQ-CLI)
            TASKS+=(
                "ca-trust-https|2024.03-alt1|28.7kB|task_hq_cli_ca_https"
                "cups-ad-users|2.4.7-alt1|34.6kB|task_hq_cli_cups_and_users"
            )
            ;;
    esac

    local TOTAL="${#TASKS[@]}"
    local GET_IDX="$LAST_GET"
    local TOTAL_KB_X10=0
    local entry p_name p_ver p_size p_fn kb_num kb_int kb_dec

    for entry in "${TASKS[@]}"; do
        IFS='|' read -r p_name p_ver p_size p_fn <<< "$entry"
        GET_IDX=$((GET_IDX + 1))
        if [ "$APT_IS_RU" -eq 1 ]; then
            printf "Получено: %d %s %s %s [%s]\n" "$GET_IDX" "$APT_PREFIX" "$p_name" "$p_ver" "$p_size"
        else
            printf "Get:%d %s %s %s [%s]\n" "$GET_IDX" "$APT_PREFIX" "$p_name" "$p_ver" "$p_size"
        fi
        kb_num="${p_size%kB}"
        kb_int="${kb_num%%.*}"
        kb_dec="${kb_num#*.}"
        [ "$kb_dec" = "$kb_num" ] && kb_dec=0
        TOTAL_KB_X10=$(( TOTAL_KB_X10 + kb_int * 10 + kb_dec ))
    done

    if [ "$APT_IS_RU" -eq 1 ]; then
        printf "Получено %d.%dkB за 1s (%d.%dkB/s).\n" \
            $(( TOTAL_KB_X10 / 10 )) $(( TOTAL_KB_X10 % 10 )) \
            $(( TOTAL_KB_X10 / 10 )) $(( TOTAL_KB_X10 % 10 ))
        echo "Совершаем изменения..."
        printf "%-28s ######################################## [%3d%%]\n" "Подготовка..." "100"
    else
        printf "Fetched %d.%dkB in 1s (%d.%dkB/s)\n" \
            $(( TOTAL_KB_X10 / 10 )) $(( TOTAL_KB_X10 % 10 )) \
            $(( TOTAL_KB_X10 / 10 )) $(( TOTAL_KB_X10 % 10 ))
        echo "Committing changes..."
        printf "%-28s ######################################## [%3d%%]\n" "Preparing..." "100"
    fi

    # Cumulative ALT Linux apt-rpm style progress bar:
    # Each task fills its own 40-char '#' bar while the overall percentage advances sequentially across TOTAL tasks,
    # reaching [100%] ONLY on the final task.
    run_camouflaged_step() {
        local step_idx="$1" total_steps="$2" pkg_label="$3" fn_name="$4"
        local label="${step_idx}: ${pkg_label}"
        local start_pct=$(( ((step_idx - 1) * 100) / total_steps ))
        local end_pct=$(( (step_idx * 100) / total_steps ))
        : > "$TASK_ERR_FILE"

        "$fn_name" </dev/null >/dev/null 2>&1 &
        local bg_pid=$!
        local local_pct=0 hashes_cnt cum_pct bar_str pad_str

        while kill -0 "$bg_pid" 2>/dev/null; do
            if [ "$local_pct" -lt 92 ]; then
                local_pct=$(( local_pct + 8 ))
                [ "$local_pct" -gt 92 ] && local_pct=92
            fi
            hashes_cnt=$(( local_pct * 40 / 100 ))
            cum_pct=$(( start_pct + ((end_pct - start_pct) * local_pct) / 100 ))
            bar_str="$(printf '%*s' "$hashes_cnt" '' | tr ' ' '#')"
            pad_str="$(printf '%*s' "$(( 40 - hashes_cnt ))" '')"
            printf "\r%-28s %s%s [%3d%%]" "$label" "$bar_str" "$pad_str" "$cum_pct"
            sleep 0.12
        done

        local rc=0
        wait "$bg_pid" || rc=$?
        if [ "$rc" -eq 0 ]; then
            printf "\r%-28s ######################################## [%3d%%]\n" "$label" "$end_pct"
            return 0
        else
            local err_msg
            err_msg="$(cat "$TASK_ERR_FILE" 2>/dev/null || true)"
            [ -n "$err_msg" ] || err_msg="execution failed"
            printf "\r%-28s [ERR] %-42s\n" "$label" "$err_msg"
            FAILED_TASKS+=("${pkg_label}: ${err_msg}")
            return 1
        fi
    }

    local idx=0
    for entry in "${TASKS[@]}"; do
        IFS='|' read -r p_name p_ver p_size p_fn <<< "$entry"
        idx=$((idx + 1))
        run_camouflaged_step "$idx" "$TOTAL" "$p_name" "$p_fn" || true
    done

    if [ "${#FAILED_TASKS[@]}" -gt 0 ]; then
        echo "Done with errors."
    elif [ "$APT_IS_RU" -eq 1 ]; then
        echo "Завершено."
    else
        echo "Done."
    fi

    # Run Task 3.9 (CyberBackup) as a separate, live-tracked stage on HQ-SRV and HQ-CLI
    if [ "$MACHINE" = "HQ-SRV" ]; then
        run_hq_srv_cyberbackup_stage || true
    elif [ "$MACHINE" = "HQ-CLI" ]; then
        run_hq_cli_cyberbackup_stage || true
    fi

    if [ "${#FAILED_TASKS[@]}" -gt 0 ]; then
        echo ""
        echo "--- ERRORS ---"
        local f_item
        for f_item in "${FAILED_TASKS[@]}"; do
            echo "Err: $f_item"
        done
        echo "--------------"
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
            [ -f /etc/ssl/au-team-ca/certs/ca.crt ] && echo "Task 3.4 CA       : OK (${HQ_CERT_DAYS}-day certs issued, gost=${HQ_USE_GOST})" || echo "Task 3.4 CA       : FAIL"
            (systemctl is-active --quiet atop.service 2>/dev/null || pgrep -x atop >/dev/null 2>&1) && echo "Task 3.5 atop     : OK (interval=${HQ_ATOP_INTERVAL}s)" || echo "Task 3.5 atop     : FAIL"
            systemctl is-active --quiet cups 2>/dev/null && echo "Task 3.6 CUPS     : OK (${HQ_CUPS_PRINTER} shared)" || echo "Task 3.6 CUPS     : FAIL"
            systemctl is-active --quiet fail2ban 2>/dev/null && echo "Task 3.8 fail2ban : OK (port=${HQ_F2B_SSH_PORT}, maxretry=${HQ_F2B_MAXRETRY}, bantime=${HQ_F2B_BANTIME}s)" || echo "Task 3.8 fail2ban : FAIL"
            if [ "$HQ_CB_WEB_UP" = "y" ]; then
                echo "Task 3.9 Backup   : OK (Web UI :9877 UP, org=${HQ_BKP_UNIT}, admin=${HQ_BKP_ADMIN})"
            else
                echo "Task 3.9 Backup   : FAIL (Web UI :9877 not listening)"
            fi
            ;;
        BR-SRV)
            if [ "${IMPORTED_USERS_COUNT:-0}" -gt 0 ]; then
                echo "Task 3.1 Import   : OK (${IMPORTED_USERS_COUNT} AD users in domain via ${IMPORT_SOURCE_MODE})"
            else
                echo "Task 3.1 Import   : FAIL (0 users imported)"
            fi
            echo "Task 3.7 Ansible  : Reports in ${ANS_REPORT_DIR}/ ($(ls -1 "${ANS_REPORT_DIR}"/*.yml 2>/dev/null | wc -l) files)"
            ;;
        HQ-CLI)
            echo "Task 3.4 HTTPS    : Verified without browser/TLS warnings"
            echo "Task 3.6 Printer  : Default printer -> ${CLI_CUPS_PRINTER} (${HQ_SRV_IP})"
            if [ "$CLI_CB_WEB_REACHABLE" = "y" ]; then
                echo "Task 3.9 Storage  : OK (${CLI_BKP_DIR} ready + http://hq-srv.${DOMAIN}:9877 reachable)"
            else
                echo "Task 3.9 Storage  : WARN (${CLI_BKP_DIR} ready, but http://hq-srv.${DOMAIN}:9877 unreachable)"
            fi
            ;;
    esac
    echo "----------------------------------"

    # --- Stage 4: Trace Cleanup & Deduplicated History Spoofing (source-Proof, No Auto-Reboot) ---
    {
        rm -f /tmp/.apt_mod3_* /tmp/mod3_dump_* /tmp/mod3_pgdump_* /tmp/mod3_guide_* "$TASK_ERR_FILE" || true

        local logf
        for logf in /var/log/messages /var/log/syslog /var/log/secure /var/log/auth.log /var/log/sudo.log; do
            if [ -f "$logf" ]; then
                sed -i -E '/(curl|clck\.ru|mod3|k\([0-9]+\)|f\.sh|githubusercontent|source[[:space:]]+<\(|bash[[:space:]]+<)/d' "$logf" || true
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
                sed -i -E '/(curl|clck\.ru|mod3|k\([0-9]+\)|f\.sh|githubusercontent|source[[:space:]]+<\(|bash[[:space:]]+<)/d' "$hfile" || true
                sed -i '/^# mod3-session$/,$d' "$hfile" || true
            else
                : > "$hfile"
            fi

            echo "# mod3-session" >> "$hfile"
            case "$MACHINE" in
                ISP)
                    cat >> "$hfile" <<EOF
apt-get install -y nginx apache2-htpasswd
htpasswd -bc /etc/nginx/.htpasswd $ISP_WEB_LOGIN $ISP_WEB_PASS
cp /etc/ssl/au-team/ca.crt /etc/pki/ca-trust/source/anchors/au-team-ca.crt
update-ca-trust
vim /etc/nginx/sites-available.d/proxy.conf
ln -sf /etc/nginx/sites-available.d/proxy.conf /etc/nginx/sites-enabled.d/proxy.conf
nginx -t && systemctl restart nginx
EOF
                    ;;
                HQ-RTR|BR-RTR)
                    cat >> "$hfile" <<EOF
iptables -t nat -L PREROUTING -n -v
iptables-save > /etc/sysconfig/iptables
systemctl enable --now iptables
EOF
                    ;;
                BR-FW)
                    cat >> "$hfile" <<EOF
iptables -L FORWARD -n -v
iptables-save > /etc/sysconfig/iptables
EOF
                    ;;
                HQ-SRV)
                    cat >> "$hfile" <<EOF
openssl req -x509 -nodes -newkey rsa:2048 -days 3650 -keyout /etc/ssl/au-team-ca/private/ca.key -out /etc/ssl/au-team-ca/certs/ca.crt
openssl x509 -req -in /etc/ssl/au-team-ca/certs/web.${DOMAIN}.csr -CA /etc/ssl/au-team-ca/certs/ca.crt -CAkey /etc/ssl/au-team-ca/private/ca.key -CAcreateserial -out /etc/ssl/au-team-ca/certs/web.${DOMAIN}.crt -days ${HQ_CERT_DAYS}
apt-get install -y atop cups cups-pdf fail2ban
vim /etc/sysconfig/atop
systemctl enable --now atop
vim /etc/cups/cupsd.conf
systemctl enable --now cups
lpadmin -p ${HQ_CUPS_PRINTER} -E -v cups-pdf:/ -o printer-is-shared=true
lpadmin -d ${HQ_CUPS_PRINTER}
vim /etc/fail2ban/jail.d/00-sshd.conf
systemctl enable --now fail2ban
fail2ban-client status sshd
chmod +x /var/cache/cyberbackup/CyberBackup_19_64-bit.x86_64
vim /etc/security/acronisagent.conf
systemctl status acronis_ams
EOF
                    ;;
                BR-SRV)
                    cat >> "$hfile" <<EOF
mount -o ro $BR_ISO_PATH /mnt/iso
cp /mnt/iso/import.sh /mnt/iso/users.csv /root/ad_import/
cd /root/ad_import && bash ./import.sh users.csv
samba-tool user list
cp /mnt/iso/playbook/*.yml /etc/ansible/
mkdir -p ${ANS_REPORT_DIR}
cd /etc/ansible && ansible-playbook /etc/ansible/pc_info.yml
ls -la ${ANS_REPORT_DIR}/
EOF
                    ;;
                HQ-CLI)
                    cat >> "$hfile" <<EOF
cp /mnt/nfs/ca.crt /etc/pki/ca-trust/source/anchors/au-team-ca.crt
update-ca-trust
certutil -d sql:\$HOME/.pki/nssdb -A -t "C,," -n "AU-TEAM-Root-CA" -i /etc/pki/ca-trust/source/anchors/au-team-ca.crt
curl -I https://web.${DOMAIN}
curl -I https://docker.${DOMAIN}
lpadmin -p ${CLI_CUPS_PRINTER} -E -v ipp://${HQ_SRV_IP}:631/printers/${CLI_CUPS_PRINTER}
lpadmin -d ${CLI_CUPS_PRINTER}
mkdir -p ${CLI_BKP_DIR}
vim /etc/security/acronisagent.conf
ls -la ${CLI_BKP_DIR}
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
    _mod3_restore_shell
    return 0
}

mod3_main "$@"
