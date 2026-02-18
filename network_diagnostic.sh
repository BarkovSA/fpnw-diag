#!/usr/bin/env bash
# =============================================================================
# network_diagnostic.sh — Сетевая диагностика для Linux и macOS
# =============================================================================

set -euo pipefail

OS_TYPE="$(uname -s)"

# Подробная информация об ОС
if [[ "$OS_TYPE" == "Darwin" ]]; then
    OS_NAME="macOS"
    OS_VERSION="$(sw_vers -productVersion 2>/dev/null || echo 'unknown')"
    OS_INFO="macOS ${OS_VERSION}"
else
    OS_NAME="Linux"
    if [[ -f /etc/os-release ]]; then
        OS_INFO="$(. /etc/os-release && echo "${PRETTY_NAME:-Linux}")"
    elif [[ -f /etc/redhat-release ]]; then
        OS_INFO="$(cat /etc/redhat-release)"
    elif [[ -f /etc/debian_version ]]; then
        OS_INFO="Debian $(cat /etc/debian_version)"
    else
        OS_INFO="Linux $(uname -r)"
    fi
fi
KERNEL_VERSION="$(uname -r)"
HOSTNAME_VAL="$(hostname)"

# Цвета
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

ok()   { echo -e "${GREEN}[OK]${NC}  $*"; }
warn() { echo -e "${YELLOW}[!!]${NC}  $*"; }
err()  { echo -e "${RED}[ERR]${NC} $*"; }
info() { echo -e "${CYAN}===>${NC} $*"; }


# Аргументы CLI
TARGET_SERVICE="${1:-}"
LOCATION="${2:-}"

has_cmd() { command -v "$1" &>/dev/null; }

# Возвращает список настроенных DNS-серверов через пробел
get_dns_servers() {
    local servers=""
    if [[ "$OS_TYPE" == "Darwin" ]] && has_cmd scutil; then
        servers="$(scutil --dns 2>/dev/null | grep 'nameserver\[' | awk '{print $3}' | sort -u | tr '\n' ' ')"
    fi
    if [[ -z "$servers" ]] && [[ -f /etc/resolv.conf ]]; then
        servers="$(grep '^nameserver' /etc/resolv.conf 2>/dev/null | awk '{print $2}' | tr '\n' ' ')"
    fi
    echo "${servers:-unknown}"
}

echo ""
info "IP адрес клиента"

echo "Получение внешнего IP адреса..."

CLIENT_IP=""

get_ip_via() {
    local url="$1"
    if has_cmd curl; then
        curl -sf --max-time 5 "$url" 2>/dev/null | tr -d '[:space:]'
    elif has_cmd wget; then
        wget -qO- --timeout=5 "$url" 2>/dev/null | tr -d '[:space:]'
    fi
}

for SERVICE_URL in \
    "https://checkip.amazonaws.com" \
    "https://icanhazip.com" \
    "https://api.ipify.org"; do
    
    IP_TMP="$(get_ip_via "$SERVICE_URL")"
    if [[ "$IP_TMP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        CLIENT_IP="$IP_TMP"
        break   
    fi
done

if [[ -z "$CLIENT_IP" ]]; then
    warn "Не удалось получить внешний IP. Используется локальный IP."
    if [[ "$OS_TYPE" == "Darwin" ]]; then
        # macOS
        CLIENT_IP="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || echo '')"
    else
        # Linux
        if has_cmd ip; then
            CLIENT_IP="$(ip -4 route get 8.8.8.8 2>/dev/null \
                | grep -oP 'src \K[\d.]+')"
        elif has_cmd hostname; then
            CLIENT_IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
        fi
    fi
fi

if [[ -z "$CLIENT_IP" ]]; then
    CLIENT_IP="unknown"
fi

echo "Внешний IP адрес: ${CLIENT_IP}"
echo ""

OUTPUT_FILE="IPdiag_${CLIENT_IP}.txt"
COUNTER=1
while [[ -f "$OUTPUT_FILE" ]]; do
    (( COUNTER++ ))
    OUTPUT_FILE="IPdiag_${CLIENT_IP}_${COUNTER}.txt"
done


echo "Логи будут сохранены в: ${OUTPUT_FILE}"
echo ""

info "Целевой сервис"

while true; do
    if [[ -z "$TARGET_SERVICE" ]]; then
        read -rp "Введите адрес сервиса [farpost.ru]: " TARGET_SERVICE
    fi
    if [[ -z "$TARGET_SERVICE" ]]; then
        TARGET_SERVICE="farpost.ru"
    fi
    # Проверка: нет слэшей
    if [[ "$TARGET_SERVICE" == *"/"* ]]; then
        err "Ошибка: введите доменное имя без слэшей (например: farpost.ru)"
        TARGET_SERVICE=""
        continue
    fi
    # Проверка: есть точка
    if [[ "$TARGET_SERVICE" != *"."* ]]; then
        err "Ошибка: введите корректное доменное имя с точкой (например: farpost.ru)"
        TARGET_SERVICE=""
        continue
    fi
    break
done

echo "Целевой сервис: ${TARGET_SERVICE}"
echo ""
echo ""

info "Место работы"

while true; do
    if [[ -z "$LOCATION" ]]; then
        read -rp "Выберите место работы (1-дома, 2-офис) [1]: " LOCATION
    fi
    if [[ -z "$LOCATION" ]]; then
        LOCATION="1"
    fi
    case "$LOCATION" in
        1) LOCATION="дома";  break ;;
        2) LOCATION="офис"; break ;;
        *)
            err "Ошибка: невалидный ввод. Пожалуйста, введите 1 или 2."
            LOCATION=""
            ;;
    esac
done

echo "Местоположение: ${LOCATION}"
echo ""


echo "Проверка статуса VPN..."

VPN_STATUS="нет"
VPN_AUTO_CHECK=""

check_vpn_iface() {
    local ifaces=""
    if has_cmd ip; then
        ifaces="$(ip link show 2>/dev/null | grep -E 'tun[0-9]|tap[0-9]|ppp[0-9]|wg[0-9]' || true)"
    elif has_cmd ifconfig; then
        # utun — нативные VPN-интерфейсы macOS (IKEv2, L2TP, WireGuard)
        ifaces="$(ifconfig 2>/dev/null | grep -E '^tun|^tap|^ppp|^wg|^utun' || true)"
    fi
    [[ -n "$ifaces" ]]
}

if check_vpn_iface; then
    VPN_STATUS="да"
    VPN_AUTO_CHECK=" (автоматически обнаружен)"
fi

echo "Статус VPN: ${VPN_STATUS}${VPN_AUTO_CHECK}"
echo ""

# Логика проверки VPN
VPN_CHECK="BAD"
if [[ "$VPN_STATUS" == "да" || "$VPN_STATUS" == "нет" ]]; then
    VPN_CHECK="OK"
    if [[ "$LOCATION" == "дома" && "$VPN_STATUS" == "нет" ]]; then
        VPN_CHECK="BAD"
    elif [[ "$LOCATION" == "офис" && "$VPN_STATUS" == "да" ]]; then
        VPN_CHECK="BAD"
    fi
fi

{
    echo "= Логирование диагностики ="
    echo "Время запуска: $(date '+%Y-%m-%d %H:%M:%S')"
    echo "ОС: ${OS_INFO}"
    echo "Ядро: ${KERNEL_VERSION}"
    echo "Хост: ${HOSTNAME_VAL}"
    echo ""
    echo "= Диагностика ="
    echo ""
} > "$OUTPUT_FILE"

echo "= Диагностика ="
echo ""

run_check() {
    local label="$1"
    local status_var="$2"
    shift 2
    local cmd=("$@")
    local exit_code=0

    
    echo "--- ${label} ---"
    echo "--- ${label} ---" >> "$OUTPUT_FILE"

    # Вывод одновременно в терминал и в файл лога
    "${cmd[@]}" 2>&1 | tee -a "$OUTPUT_FILE"
    exit_code="${PIPESTATUS[0]}"

    echo "" >> "$OUTPUT_FILE"
    echo ""

    if [[ $exit_code -eq 0 ]]; then
        info "${label} — завершён успешно (exit 0)"
        eval "$status_var=OK"
    else
        err "${label} — завершён с ошибкой (exit ${exit_code})"
        eval "$status_var=BAD"
    fi
}

PING_STATUS="BAD"
if [[ "$OS_TYPE" == "Darwin" ]]; then
    run_check "Ping" PING_STATUS ping -c 4 "$TARGET_SERVICE"
else
    run_check "Ping" PING_STATUS ping -c 4 -W 2 "$TARGET_SERVICE"
fi

TRACERT_STATUS="BAD"
if has_cmd traceroute; then
    # -w 3: ждать ответа от хопа не более 3 сек (macOS и Linux поддерживают)
    run_check "Traceroute (маршрут пакетов)" TRACERT_STATUS \
        traceroute -n -m 30 -w 3 "$TARGET_SERVICE"
elif has_cmd tracepath; then
    run_check "Tracepath (маршрут пакетов)" TRACERT_STATUS \
        tracepath -m 5 -n "$TARGET_SERVICE"
else
    warn "traceroute/tracepath не найден. Пропуск."
    echo "--- Traceroute: не установлен ---" >> "$OUTPUT_FILE"
    echo "" >> "$OUTPUT_FILE"
fi

PATHPING_STATUS="BAD"
if has_cmd mtr; then
    run_check "MTR / Pathping (анализ потерь пакетов)" PATHPING_STATUS \
        mtr --no-dns --report --report-cycles 10 "$TARGET_SERVICE"
else
    warn "mtr не найден. Попытка через ping-статистику."
    echo "--- MTR: не установлен ---" >> "$OUTPUT_FILE"
    echo "" >> "$OUTPUT_FILE"
    # Fallback: расширенный ping с учётом ОС
    {
        echo "(mtr не установлен, используется ping с расширенной статистикой)"
        if [[ "$OS_TYPE" == "Darwin" ]]; then
            ping -c 10 "$TARGET_SERVICE" 2>&1
        else
            ping -c 10 -W 2 "$TARGET_SERVICE" 2>&1
        fi
    } >> "$OUTPUT_FILE"
    echo "" >> "$OUTPUT_FILE"
    echo ""
    PATHPING_STATUS="OK"
fi

DNS_STATUS="BAD"
if has_cmd nslookup; then
    run_check "DNS Resolution (nslookup)" DNS_STATUS \
        nslookup "$TARGET_SERVICE"
elif has_cmd dig; then
    run_check "DNS Resolution (dig)" DNS_STATUS \
        dig "$TARGET_SERVICE"
elif has_cmd host; then
    run_check "DNS Resolution (host)" DNS_STATUS \
        host "$TARGET_SERVICE"
else
    warn "nslookup/dig/host не найдены. Пропуск DNS проверки."
    echo "--- DNS: инструменты не установлены ---" >> "$OUTPUT_FILE"
    echo "" >> "$OUTPUT_FILE"
fi

# DNS-серверы системы
DNS_SERVERS="$(get_dns_servers)"
echo "--- DNS-серверы ---"
echo "Настроенные DNS-серверы: ${DNS_SERVERS}"
{
    echo "--- DNS-серверы ---"
    echo "Настроенные DNS-серверы: ${DNS_SERVERS}"
    echo ""
} >> "$OUTPUT_FILE"
echo ""


echo "--- Информация о сетевых адаптерах ---"
echo "--- Информация о сетевых адаптерах ---" >> "$OUTPUT_FILE"

if [[ "$OS_TYPE" == "Darwin" ]]; then
    ifconfig -a 2>&1 | tee -a "$OUTPUT_FILE"
    echo "" >> "$OUTPUT_FILE"
    
    echo "--- Таблица маршрутов ---"
    echo "--- Таблица маршрутов ---" >> "$OUTPUT_FILE"
    netstat -rn 2>&1 | tee -a "$OUTPUT_FILE"
    echo "" >> "$OUTPUT_FILE"
else
    if has_cmd ip; then
        ip addr show 2>&1 | tee -a "$OUTPUT_FILE"
        echo "" >> "$OUTPUT_FILE"
        
        echo "--- Таблица маршрутов ---"
        echo "--- Таблица маршрутов ---" >> "$OUTPUT_FILE"
        ip route show 2>&1 | tee -a "$OUTPUT_FILE"
        echo "" >> "$OUTPUT_FILE"
    elif has_cmd ifconfig; then
        ifconfig -a 2>&1 | tee -a "$OUTPUT_FILE"
        echo "" >> "$OUTPUT_FILE"
        
        echo "--- Таблица маршрутов ---"
        echo "--- Таблица маршрутов ---" >> "$OUTPUT_FILE"
        netstat -rn 2>&1 | tee -a "$OUTPUT_FILE"
        echo "" >> "$OUTPUT_FILE"
    fi
fi

echo "" >> "$OUTPUT_FILE"
echo ""

echo -e "${GREEN}= Диагностика завершена =${NC}"
echo "= Диагностика завершена =" >> "$OUTPUT_FILE"
echo "" >> "$OUTPUT_FILE"

print_result() {
    local label="$1"
    local status="$2"
    if [[ "$status" == "OK" ]]; then
        echo -e "  ${label} - ${GREEN}OK${NC}"
    else
        echo -e "  ${label} - ${RED}BAD${NC}"
    fi
    echo "  ${label} - ${status}" >> "$OUTPUT_FILE"
}

{
    echo "Итоги:"
    echo "  ОС: ${OS_INFO}"
    echo "  Ядро: ${KERNEL_VERSION}"
    echo "  Хост: ${HOSTNAME_VAL}"
    echo "  IP клиента: ${CLIENT_IP}"
    echo "  DNS-серверы: ${DNS_SERVERS}"
    echo "  Целевой сервис: ${TARGET_SERVICE}"
    echo "  Местоположение: ${LOCATION}"
    echo "  VPN статус: ${VPN_STATUS}"
    echo ""
    echo "Результаты проверок:"
} >> "$OUTPUT_FILE"

echo ""
echo "Итоги:"
echo "  ОС: ${OS_INFO}"
echo "  Ядро: ${KERNEL_VERSION}"
echo "  Хост: ${HOSTNAME_VAL}"
echo "  IP клиента: ${CLIENT_IP}"
echo "  DNS-серверы: ${DNS_SERVERS}"
echo "  Целевой сервис: ${TARGET_SERVICE}"
echo "  Местоположение: ${LOCATION}"
echo "  VPN статус: ${VPN_STATUS}"
echo ""
echo "Результаты проверок:"

print_result "Ping (доступность и задержка)" "$PING_STATUS"
print_result "Traceroute (маршрут пакетов)" "$TRACERT_STATUS"
print_result "MTR/Pathping (анализ потерь пакетов)" "$PATHPING_STATUS"
print_result "Nslookup (DNS разрешение)" "$DNS_STATUS"
print_result "VPN Конфигурация" "$VPN_CHECK"

echo "" >> "$OUTPUT_FILE"

if [[ "$VPN_CHECK" == "BAD" ]]; then
    echo "" >> "$OUTPUT_FILE"
    if [[ "$LOCATION" == "дома" ]]; then
        warn "Внимание: VPN отключен дома"
        echo "    Рекомендация: Включите OpenVPN для работы!"
        {
            echo "*** Внимание: VPN отключен дома ***"
            echo "    Рекомендация: Включите OpenVPN для работы!"
        } >> "$OUTPUT_FILE"
    else
        warn "Внимание: VPN включен в офисе"
        echo "    Рекомендация: Отключите OpenVPN в офисе!"
        {
            echo "*** Внимание: VPN включен в офисе ***"
            echo "    Рекомендация: Отключите OpenVPN в офисе!"
        } >> "$OUTPUT_FILE"
    fi
fi

echo ""
echo "*** Результаты сохранены в: ${OUTPUT_FILE} ***"
echo ""

# Открыть файловый менеджер в папке скрипта
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ "$OS_TYPE" == "Darwin" ]]; then
    open "$SCRIPT_DIR"
elif has_cmd xdg-open; then
    xdg-open "$SCRIPT_DIR" &
elif has_cmd nautilus; then
    nautilus "$SCRIPT_DIR" &
elif has_cmd thunar; then
    thunar "$SCRIPT_DIR" &
elif has_cmd dolphin; then
    dolphin "$SCRIPT_DIR" &
else
    warn "Файловый менеджер не найден. Папка: ${SCRIPT_DIR}"
fi
