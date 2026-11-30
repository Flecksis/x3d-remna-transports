#!/bin/bash
# X3D VPN - настройка транспортов Remnawave

set -uo pipefail

CRON_MARKER="x3d-hysteria-v1"
LE_LIVE_DIR="${LE_LIVE_DIR:-/etc/letsencrypt/live}"
CRONTAB_BACKUP="${CRONTAB_BACKUP:-/root/.crontab.x3d-hysteria.backup}"
CONVERTER_URL="${CONVERTER_URL:-https://flecksis.github.io/x3d-remna-transports/}"
REQUESTED_DOMAIN=""
REQUESTED_TRANSPORTS=""
SELECTED=()
declare -A PORTS=([hy2]=443 [grpc]=8443 [xhttp]=4443)
declare -Ar PROTOCOLS=([hy2]=udp [grpc]=tcp [xhttp]=tcp)

show_logo() {
    local purple='' reset=''
    if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
        purple=$'\033[1;95m'
        reset=$'\033[0m'
    fi
    printf '%s\n' "$purple"
    cat <<'LOGO'
    ██╗  ██╗ ██████╗ ██████╗     ██╗   ██╗██████╗ ███╗   ██╗
    ╚██╗██╔╝ ╚════██╗██╔══██╗    ██║   ██║██╔══██╗████╗  ██║
     ╚███╔╝   █████╔╝██║  ██║    ██║   ██║██████╔╝██╔██╗ ██║
     ██╔██╗   ╚═══██╗██║  ██║    ╚██╗ ██╔╝██╔═══╝ ██║╚██╗██║
    ██╔╝ ██╗██████╔╝██████╔╝     ╚████╔╝ ██║     ██║ ╚████║
    ╚═╝  ╚═╝╚═════╝ ╚═════╝       ╚═══╝  ╚═╝     ╚═╝  ╚═══╝
LOGO
    printf '%s\n' "$reset"
    printf '    X3D VPN · Настройка ноды Remnawave\n    Конвертер: %s\n' "$CONVERTER_URL"
}

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_ok()   { echo -e "${GREEN}[✓]${NC} $1"; }
log_info() { echo -e "${BLUE}[•]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[!]${NC} $1"; }
log_error(){ echo -e "${RED}[✗]${NC} $1"; }

fatal() {
    log_error "$1"
    [[ -n "${2:-}" ]] && log_warn "$2"
    exit 1
}

# ============================================================================
# SPINNER - для операций, которые выполняются не мгновенно
# В интерактивном терминале - крутящийся индикатор с очисткой строки,
# в пайпе/скриптах вывода - обычная информационная строка.
# ============================================================================
SPIN_PID=""

spin_start() {
    local msg="$1"
    if [[ -t 1 ]]; then
        (
            frames='|/-\'
            i=0
            while :; do
                printf '\r%s %s' "$msg" "${frames:i++%4:1}"
                sleep 0.2
            done
        ) &
        SPIN_PID=$!
    else
        log_info "$msg"
    fi
}

spin_stop() {
    if [[ -n "${SPIN_PID:-}" ]]; then
        kill "$SPIN_PID" 2>/dev/null || true
        wait "$SPIN_PID" 2>/dev/null || true
        printf '\r\033[2K'
        SPIN_PID=""
    fi
}

trap 'spin_stop' EXIT
trap 'spin_stop; exit 130' INT
trap 'spin_stop; exit 143' TERM

# ============================================================================
# STAGES - цветные заголовки этапов (прогресс выполнения скрипта)
# ============================================================================
STAGES_TOTAL=4
stage() {
    echo ""
    echo -e "${BLUE}━━━ [$1/$STAGES_TOTAL] $2 ━━━${NC}"
}

# Домены виртуальных хостов, обслуживающих сокет Reality.
nginx_domains() {
    local paths="${NGINX_CONF_PATHS:-/opt/remnanode/nginx.conf:/opt/remnawave/nginx.conf:/etc/nginx/nginx.conf}"
    local -a files=()
    local file
    IFS=':' read -r -a files <<< "$paths"

    for file in "${files[@]}"; do
        [[ -r "$file" ]] && cat -- "$file"
    done | awk '
        {
            sub(/#.*/, "")
            for (i = 1; i <= length($0); i++) {
                char = substr($0, i, 1)
                if (char == "{") {
                    depth++
                    if (directive ~ /^[[:space:]]*server[[:space:]]*$/) server = depth
                } else if (char == ";") {
                    if (server && depth == server) {
                        sub(/^[[:space:]]+/, "", directive)
                        if (directive ~ /^server_name[[:space:]]+/) {
                            sub(/^server_name[[:space:]]+/, "", directive)
                            names = names " " directive
                        }
                        if (directive ~ /^listen[[:space:]]+unix:\/dev\/shm\/nginx\.sock([[:space:]]|$)/) socket = 1
                        if (directive ~ /^root[[:space:]]+\/var\/www\/html([[:space:]]|$)/) webroot = 1
                    }
                } else if (char == "}") {
                    if (server && depth == server) {
                        if (socket) socket_names = socket_names names
                        else if (webroot) fallback_names = fallback_names names
                        server = socket = webroot = 0
                        names = ""
                    }
                    depth--
                } else {
                    directive = directive char
                    continue
                }
                directive = ""
            }
            directive = directive " "
        }
        END {
            n = split(socket_names != "" ? socket_names : fallback_names, a, /[[:space:]]+/)
            for (i = 1; i <= n; i++) if (a[i] != "") print a[i]
        }
    '
}

valid_domain() {
    local LC_ALL=C
    [[ ${#1} -le 253 && "$1" =~ ^([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ && ! "${1##*.}" =~ ^[0-9]+$ ]]
}

hy2_selected() {
    [[ " ${SELECTED[*]} " == *" hy2 "* ]]
}

certificate_for() {
    local domain="$1" dir answer
    for dir in "$LE_LIVE_DIR/$domain" "$LE_LIVE_DIR"/*; do
        [[ -r "$dir/fullchain.pem" && -r "$dir/privkey.pem" ]] || continue
        answer=$(LC_ALL=C openssl x509 -in "$dir/fullchain.pem" -noout -checkhost "$domain" 2>/dev/null) || continue
        [[ "$answer" == "Hostname $domain does match certificate" ]] || continue
        openssl x509 -in "$dir/fullchain.pem" -noout -checkend 0 &>/dev/null || continue
        printf '%s\n' "$dir"
        return 0
    done
    return 1
}

cert_domains() {
    local cert
    for cert in "$LE_LIVE_DIR"/*/fullchain.pem; do
        [[ -r "$cert" ]] || continue
        openssl x509 -in "$cert" -noout -ext subjectAltName 2>/dev/null |
            awk -F 'DNS:' '{for (i = 2; i <= NF; i++) {sub(/[,[:space:]].*/, "", $i); print $i}}'
    done
}

select_domain() {
    local -a domains=() cert_dirs=() available=()
    local domain dir choice i cert_pub key_pub
    mapfile -t domains < <(nginx_domains | tr 'A-Z' 'a-z' | sort -u)
    local has_nginx_domain=false
    for domain in "${domains[@]}"; do
        if valid_domain "$domain"; then
            has_nginx_domain=true
            break
        fi
    done

    if [[ "$has_nginx_domain" == false ]]; then
        if [[ -n "$REQUESTED_DOMAIN" ]]; then
            domains=("$REQUESTED_DOMAIN")
        elif hy2_selected; then
            mapfile -t domains < <(cert_domains | tr 'A-Z' 'a-z' | sort -u)
        fi
    fi

    for domain in "${domains[@]}"; do
        valid_domain "$domain" || continue
        [[ -z "$REQUESTED_DOMAIN" || "$domain" == "$REQUESTED_DOMAIN" ]] || continue
        dir=""
        if hy2_selected; then
            dir=$(certificate_for "$domain") || continue
        fi
        available+=("$domain")
        cert_dirs+=("$dir")
    done

    if [[ ${#available[@]} -eq 0 ]]; then
        if hy2_selected; then
            fatal "Нет подходящего домена с действующим сертификатом" "Проверьте server_name Nginx и сертификаты в $LE_LIVE_DIR"
        fi
        fatal "Домен не найден в конфигурации Nginx" "Проверьте server_name или передайте --domain edge.example.com"
    fi

    choice=1
    if [[ ${#available[@]} -gt 1 ]]; then
        log_info "Выберите домен ноды:"
        for i in "${!available[@]}"; do
            printf '  [%d] %s\n' "$((i + 1))" "${available[i]}"
        done
        while :; do
            printf 'Номер домена: '
            read -r choice || fatal "Ввод не получен" "Можно указать --domain edge.example.com"
            [[ "$choice" =~ ^[1-9][0-9]{0,5}$ && "$choice" -le ${#available[@]} ]] && break
            log_warn "Введите номер из списка"
        done
    fi

    DOMAIN="${available[choice-1]}"
    log_ok "Домен ноды: $DOMAIN"
    if hy2_selected; then
        dir="${cert_dirs[choice-1]}"
        # Пути подставляются в команды cron.
        [[ "$dir" =~ ^/[a-zA-Z0-9._/-]+$ ]] || fatal "Путь сертификата содержит неподдерживаемые символы: $dir"
        CERT_PATH="$dir/fullchain.pem"
        KEY_PATH="$dir/privkey.pem"
        cert_pub=$(openssl x509 -in "$CERT_PATH" -noout -pubkey) &&
            key_pub=$(openssl pkey -in "$KEY_PATH" -passin pass: -pubout) &&
            [[ -n "$cert_pub" && "$cert_pub" == "$key_pub" ]] || fatal "Сертификат и ключ не образуют пару: $dir"
        log_ok "Сертификат Hysteria2: $CERT_PATH"
        if ! openssl x509 -in "$CERT_PATH" -noout -checkend 604800 &>/dev/null; then
            log_warn "Сертификат истекает менее чем через 7 дней"
        fi
        detect_key_perms
    fi
}

detect_key_perms() {
    local node_uid
    node_uid=$(docker exec remnanode sh -c '
        for p in /proc/[0-9]*; do
            read -r name < "$p/comm" 2>/dev/null || continue
            [ "$name" = "rw-core" ] || continue
            awk "/^Uid:/ {print \$3; exit}" "$p/status"
            exit
        done
        awk "/^Uid:/ {print \$3; exit}" /proc/1/status
    ' 2>/dev/null) || node_uid=""
    KEY_PERMS=600
    KEY_OWNER=0
    if [[ "$node_uid" =~ ^[0-9]+$ ]]; then
        local host_uid
        host_uid=$(docker exec remnanode cat /proc/1/uid_map 2>/dev/null |
            awk -v uid="$node_uid" '$1 <= uid && uid < $1 + $3 {print $2 + uid - $1; exit}') || host_uid=""
        KEY_OWNER="${host_uid:-$node_uid}"
    else
        fatal "Не удалось определить UID процесса Xray для чтения приватного ключа"
    fi
}

node_ss() {
    if [[ "$NETWORK_MODE" == "host" ]]; then
        ss "$@"
    else
        local pid
        pid=$(docker inspect remnanode --format '{{.State.Pid}}') || return 1
        [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
        nsenter --target "$pid" --net -- ss "$@"
    fi
}

wait_for_xray() {
    local waited=0
    while ! node_ss -Hltn 'sport = :443' 2>/dev/null | grep -v '^$' >/dev/null; do
        if [[ "$waited" -ge 30 ]]; then
            fatal "443/tcp не слушается после 30 с ожидания" "Проверьте docker logs remnanode и доступность ss в сетевом пространстве ноды"
        fi
        [[ "$waited" -eq 0 ]] && spin_start "Ждём, пока Xray откроет 443/tcp"
        sleep 3
        waited=$((waited + 3))
    done
    spin_stop
    log_ok "Xray слушает 443/tcp"
}

preflight_checks() {
    local -a missing=()
    local util
    for util in docker ss grep awk sort tr; do
        command -v "$util" &>/dev/null || missing+=("$util")
    done
    if hy2_selected; then
        for util in openssl crontab install cmp stat; do
            command -v "$util" &>/dev/null || missing+=("$util")
        done
    fi
    if [[ ${#missing[@]} -gt 0 ]]; then
        fatal "Отсутствуют утилиты: ${missing[*]}" "Debian/Ubuntu: apt-get install -y iproute2 diffutils coreutils cron openssl"
    fi

    docker info &>/dev/null || fatal "Docker недоступен" "Проверьте systemctl status docker"
    [[ $(docker inspect remnanode --format '{{.State.Status}}' 2>/dev/null) == running ]] ||
        fatal "Контейнер remnanode не запущен"
    NETWORK_MODE=$(docker inspect remnanode --format '{{.HostConfig.NetworkMode}}') ||
        fatal "Не удалось определить сетевой режим remnanode"
    if [[ "$NETWORK_MODE" != "host" ]]; then
        command -v nsenter &>/dev/null || fatal "Для режима bridge нужен nsenter из util-linux"
    fi
    docker exec remnanode test -S /dev/shm/nginx.sock ||
        fatal "Нода не видит сокет Nginx" "Проверьте listen unix:/dev/shm/nginx.sock и общий том /dev/shm"
    log_ok "Сокет Nginx доступен в контейнере"

    if hy2_selected; then
        local shm_mount
        shm_mount=$(docker inspect remnanode --format '{{range .Mounts}}{{if eq .Destination "/dev/shm"}}{{.Source}}{{end}}{{end}}')
        [[ "$shm_mount" == /dev/shm ]] || fatal "Для Hysteria2 добавьте в тома ноды /dev/shm:/dev/shm"
    fi

    wait_for_xray

    UFW_ACTIVE=false
    if command -v ufw &>/dev/null && LC_ALL=C ufw status | awk '/^Status: active$/ {active=1} END {exit !active}'; then
        UFW_ACTIVE=true
    else
        log_warn "UFW не активен. Откройте порты вручную"
    fi
}

show_menu() {
    local num proto
    local -a requested=()
    printf '\n  [1] Hysteria2           443/udp\n  [2] VLESS gRPC + Reality 8443/tcp\n  [3] VLESS XHTTP + Reality 4443/tcp\n  [4] Все три\n\n'
    printf 'Выберите транспорты (например 1 3): '
    read -r -a requested || fatal "Ввод не получен" "Запустите скрипт в интерактивном терминале"
    [[ ${#requested[@]} -gt 0 ]] || fatal "Выберите хотя бы один транспорт"
    for num in "${requested[@]}"; do
        case "$num" in
            1) proto=hy2 ;;
            2) proto=grpc ;;
            3) proto=xhttp ;;
            4) SELECTED=(hy2 grpc xhttp); continue ;;
            *) fatal "Введите число от 1 до 4" ;;
        esac
        [[ " ${SELECTED[*]} " == *" $proto "* ]] || SELECTED+=("$proto")
    done
    log_ok "Выбрано: ${SELECTED[*]}"
}

set_port() {
    local id="$1" value="$2"
    [[ "$value" =~ ^[0-9]{1,5}$ ]] && (( 10#$value >= 1 && 10#$value <= 65535 )) ||
        fatal "Порт $id должен быть целым числом от 1 до 65535: $value"
    PORTS[$id]=$((10#$value))
}

select_ports() {
    local id value spec
    local -A used=([443/tcp]="VLESS Reality")
    for id in "${SELECTED[@]}"; do
        if [[ -z "$REQUESTED_TRANSPORTS" && -t 0 ]]; then
            printf 'Порт %s/%s [%s]: ' "$id" "${PROTOCOLS[$id]}" "${PORTS[$id]}"
            read -r value || fatal "Ввод не получен"
            [[ -z "$value" ]] || set_port "$id" "$value"
        fi
        spec="${PORTS[$id]}/${PROTOCOLS[$id]}"
        if [[ -n "${used[$spec]:-}" ]]; then
            fatal "Порт $spec уже назначен: ${used[$spec]}"
        fi
        used[$spec]="$id"
    done
}

check_port_available() {
    local spec="$1" filters=-Hltnp listeners line
    [[ "$spec" == */udp ]] && filters=-Hlunp
    listeners=$(node_ss "$filters" "sport = :${spec%/*}") ||
        fatal "Не удалось проверить $spec"
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        if [[ "$line" != *'"rw-core"'* && "$line" != *'"xray"'* ]]; then
            fatal "Порт $spec уже занят другим процессом" "$line"
        fi
        log_warn "Порт $spec уже слушает Xray. Проверьте, что он выделен этому транспорту"
    done <<< "$listeners"
}

check_published_port() {
    local spec="$1"
    [[ "$NETWORK_MODE" == "host" ]] && return 0
    local published port="${spec%/*}"
    published=$(docker inspect remnanode --format "{{json (index .NetworkSettings.Ports \"$spec\")}}")
    [[ "$published" == *"\"HostPort\":\"$port\""* ]] || fatal "Пробросьте $port:$spec в Docker Compose"
}

open_port() {
    local spec="$1"
    [[ "$UFW_ACTIVE" == true ]] || return 0
    if ! LC_ALL=C ufw status | awk -v spec="$spec" '$1 == spec && $2 == "ALLOW" {open=1} END {exit !open}'; then
        ufw allow "$spec" >/dev/null || fatal "Не удалось открыть $spec в UFW"
    fi
    log_ok "Порт $spec открыт"
}

certs_changed() {
    ! cmp -s "$CERT_PATH" /dev/shm/hysteria_cert.pem ||
        ! cmp -s "$KEY_PATH" /dev/shm/hysteria_key.pem ||
        [[ $(stat -c '%a:%u' /dev/shm/hysteria_key.pem 2>/dev/null) != "$KEY_PERMS:$KEY_OWNER" ]] ||
        [[ $(stat -c '%a:%u' /dev/shm/hysteria_cert.pem 2>/dev/null) != 644:0 ]]
}

sync_certs() {
    install -o "$KEY_OWNER" -m "$KEY_PERMS" -T -- "$KEY_PATH" /dev/shm/hysteria_key.pem &&
        install -o 0 -m 644 -T -- "$CERT_PATH" /dev/shm/hysteria_cert.pem
}

setup_cert_cron() {
    local existing retained sync_cmd compare_cmd line
    existing=$(crontab -l 2>/dev/null) || existing=""
    # Убираем только предыдущие задания этого установщика.
    retained=$(printf '%s\n' "$existing" | grep -vE '# (rrp-hysteria-v[0-9]+|x3d-hysteria-v[0-9]+)[[:space:]]*$') || retained=""
    sync_cmd="install -o $KEY_OWNER -m $KEY_PERMS -T -- '$KEY_PATH' /dev/shm/hysteria_key.pem && install -o 0 -m 644 -T -- '$CERT_PATH' /dev/shm/hysteria_cert.pem"
    compare_cmd="cmp -s '$CERT_PATH' /dev/shm/hysteria_cert.pem && cmp -s '$KEY_PATH' /dev/shm/hysteria_key.pem"
    local reboot="@reboot for i in \$(seq 1 30); do if docker info >/dev/null 2>&1; then $sync_cmd && docker restart remnanode; break; fi; sleep 2; done # $CRON_MARKER"
    local daily="0 4 * * * if ! { $compare_cmd; }; then $sync_cmd && docker restart remnanode; fi # $CRON_MARKER"
    local updated
    updated=$(printf '%s\n' "${retained:+$retained$'\n'}$reboot" "$daily")
    [[ "$existing" == "$updated" ]] && return 0
    if [[ -n "$existing" && ! -e "$CRONTAB_BACKUP" ]]; then
        (umask 077; printf '%s\n' "$existing" > "$CRONTAB_BACKUP") ||
            fatal "Не удалось сохранить копию crontab: $CRONTAB_BACKUP"
    fi
    printf '%s\n' "$updated" | crontab - || fatal "Не удалось установить задания cron"
    log_ok "Cron настроен для обновления сертификата Hysteria2"
}

apply_config() {
    local proto
    local -a ports=()
    for proto in "${SELECTED[@]}"; do
        ports+=("${PORTS[$proto]}/${PROTOCOLS[$proto]}")
    done
    local port
    for port in "${ports[@]}"; do
        check_published_port "$port"
        check_port_available "$port"
    done

    if hy2_selected; then
        if certs_changed; then
            sync_certs || fatal "Не удалось скопировать сертификат Hysteria2"
            docker restart remnanode >/dev/null || fatal "Не удалось перезапустить remnanode"
            wait_for_xray
        else
            log_ok "Сертификат Hysteria2 уже актуален"
        fi
        setup_cert_cron
    fi

    for port in "${ports[@]}"; do
        open_port "$port"
    done
}

finalize() {
    printf 'Домен: %s\nReality: /dev/shm/nginx.sock\n' "$DOMAIN"
    local id
    for id in "${SELECTED[@]}"; do
        printf '   %s - %s/%s\n' "$id" "${PORTS[$id]}" "${PROTOCOLS[$id]}"
    done
    printf '\nКонвертер: %s\nВставьте готовый JSON в профиль ноды Remnawave.\n\n' "$CONVERTER_URL"
}

main() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --domain)
                [[ $# -ge 2 ]] || fatal "Укажите домен после --domain"
                REQUESTED_DOMAIN="${2,,}"
                REQUESTED_DOMAIN="${REQUESTED_DOMAIN%.}"
                valid_domain "$REQUESTED_DOMAIN" || fatal "Некорректный домен: $2"
                shift 2
                ;;
            --transports)
                [[ $# -ge 2 && "$2" =~ ^(hy2|grpc|xhttp)(,(hy2|grpc|xhttp))*$ ]] ||
                    fatal "Укажите транспорты через запятую: hy2,grpc,xhttp"
                REQUESTED_TRANSPORTS="$2"
                shift 2
                ;;
            --hy2-port|--grpc-port|--xhttp-port)
                [[ $# -ge 2 ]] || fatal "Укажите порт после $1"
                local id="${1#--}"
                set_port "${id%-port}" "$2"
                shift 2
                ;;
            -h|--help)
                printf '%s\n' 'Использование: sudo bash setup.sh [--domain edge.example.com]' \
                    '  [--transports hy2,grpc,xhttp] [--hy2-port PORT] [--grpc-port PORT] [--xhttp-port PORT]'
                return 0
                ;;
            *) fatal "Неизвестный аргумент: $1" ;;
        esac
    done

    [[ "$EUID" -eq 0 ]] || fatal "Скрипт требует прав root" "Запустите: sudo bash setup.sh"
    show_logo
    stage 1 "Выбор протоколов"
    if [[ -n "$REQUESTED_TRANSPORTS" ]]; then
        local transport
        local -a requested=()
        IFS=',' read -r -a requested <<< "$REQUESTED_TRANSPORTS"
        for transport in "${requested[@]}"; do
            [[ " ${SELECTED[*]} " == *" $transport "* ]] || SELECTED+=("$transport")
        done
        log_ok "Выбрано: ${SELECTED[*]}"
    else
        show_menu
    fi
    select_ports
    stage 2 "Проверка ноды и выбор домена"
    preflight_checks
    select_domain
    stage 3 "Применение конфигурации"
    apply_config
    stage 4 "Готово"
    finalize
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
