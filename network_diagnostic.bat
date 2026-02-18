@echo off
setlocal enabledelayedexpansion

REM Попытка установить UTF-8
chcp 65001 >nul 2>&1
if !errorlevel! neq 0 (
    REM Windows 1251
    chcp 1251 >nul 2>&1
    if !errorlevel! neq 0 (
        REM DOS 866
        chcp 866 >nul 2>&1
    )
)

cls
color 0A

set "TARGET_SERVICE=%~1"
set "LOCATION=%~2"

REM Получение IP адреса клиента (внешний IP)
echo = IP адрес клиента =
echo Получение внешнего IP адреса...
for /f %%a in ('powershell -NoProfile -Command "try { (Invoke-WebRequest -Uri 'https://checkip.amazonaws.com' -TimeoutSec 5 -UseBasicParsing).Content.Trim() } catch { exit 1 }" 2^>nul') do (
    set "CLIENT_IP=%%a"
)
if not defined CLIENT_IP (
    for /f %%a in ('powershell -NoProfile -Command "try { (Invoke-WebRequest -Uri 'https://icanhazip.com' -TimeoutSec 5 -UseBasicParsing).Content.Trim() } catch { exit 1 }" 2^>nul') do (
        set "CLIENT_IP=%%a"
    )
)
if not defined CLIENT_IP (
    for /f %%a in ('powershell -NoProfile -Command "try { (Invoke-WebRequest -Uri 'https://api.ipify.org' -TimeoutSec 5 -UseBasicParsing).Content.Trim() } catch { exit 1 }" 2^>nul') do (
        set "CLIENT_IP=%%a"
    )
)
if not defined CLIENT_IP (
    echo Не удалось получить внешний IP. Используется локальный IP.
    for /f "tokens=2 delims=:" %%a in ('ipconfig ^| findstr /R "IPv4" ^| findstr /V "127.0"') do (
        set "CLIENT_IP=%%a"
        goto :ip_found
    )
)

:ip_found
echo Внешний IP адрес: %CLIENT_IP%
echo.

REM Генерация имени файла логов с проверкой уникальности
set "OUTPUT_FILE=IPdiag_%CLIENT_IP%.txt"
set "COUNTER=1"
:check_file
if exist "!OUTPUT_FILE!" (
    set /a COUNTER+=1
    set "OUTPUT_FILE=IPdiag_%CLIENT_IP%_!COUNTER!.txt"
    goto check_file
)

echo Логи будут сохранены в: !OUTPUT_FILE!
echo.

echo = Целевой сервис =

:service_input
if "!TARGET_SERVICE!"=="" (
    set /p TARGET_SERVICE="Введите адрес сервиса [farpost.ru]: "
)
if "!TARGET_SERVICE!"=="" (
    set "TARGET_SERVICE=farpost.ru"
)
if not "!TARGET_SERVICE:/=!"=="!TARGET_SERVICE!" (
    echo Ошибка: введите доменное имя без слэшей ^(например: farpost.ru^)
    set "TARGET_SERVICE="
    goto service_input
)
if "!TARGET_SERVICE:.=!"=="!TARGET_SERVICE!" (
    echo Ошибка: введите корректное доменное имя с точкой ^(например: farpost.ru^)
    set "TARGET_SERVICE="
    goto service_input
)
echo Целевой сервис: !TARGET_SERVICE!
echo.

echo = Место работы =

:location_input
if "!LOCATION!"=="" (
    set /p LOCATION="Выберите место работы (1-дома, 2-офис) [1]: "
)
if "!LOCATION!"=="" (
    set "LOCATION=1"
)
if "!LOCATION!"=="1" (
    set "LOCATION=дома"
    goto location_valid
) else if "!LOCATION!"=="2" (
    set "LOCATION=офис"
    goto location_valid
) else (
    echo Ошибка: невалидный ввод. Пожалуйста, введите 1 или 2.
    set "LOCATION="
    goto location_input
)

:location_valid
echo Местоположение: !LOCATION!
echo.

echo.
echo Проверка статуса VPN...
set VPN_STATUS=нет
set VPN_AUTO_CHECK=

REM Проверка VPN: поиск gateway 10.250.0.1 в выводе route print (добавить другие при необходимости)
route print | findstr /I "10.250.0.1" >nul 2>&1
if !errorlevel! equ 0 (
    set VPN_STATUS=да
    set VPN_AUTO_CHECK= (автоматически обнаружен)
)

echo Статус VPN: !VPN_STATUS!!VPN_AUTO_CHECK!
echo.

set VPN_CHECK=BAD
set VPN_VALID=BAD
if /i "!VPN_STATUS!"=="да" (
    set VPN_VALID=OK
) else if /i "!VPN_STATUS!"=="нет" (
    set VPN_VALID=OK
) else (
    set VPN_VALID=BAD
)

if !VPN_VALID! == OK (
    set VPN_CHECK=OK
    if /i "!LOCATION!"=="дома" (
        if /i "!VPN_STATUS!"=="нет" (
            set VPN_CHECK=BAD
        )
    ) else (
        if /i "!VPN_STATUS!"=="да" (
            set VPN_CHECK=BAD
        )
    )
)

echo VPN статус: !VPN_STATUS!
echo.

echo = Логирование диагностики = > "!OUTPUT_FILE!"
echo Время запуска: %date% %time% >> "!OUTPUT_FILE!"
echo. >> "!OUTPUT_FILE!"

echo = Диагностика =
echo = Диагностика = >> "!OUTPUT_FILE!"
echo.
echo. >> "!OUTPUT_FILE!"

echo --- Ping ---
echo --- Ping --- >> "!OUTPUT_FILE!"
set PING_STATUS=BAD
ping -n 4 !TARGET_SERVICE! >nul 2>&1
if !errorlevel! equ 0 (
    set PING_STATUS=OK
)
ping -n 4 !TARGET_SERVICE! >> "!OUTPUT_FILE!" 2>&1
echo. >> "!OUTPUT_FILE!"
echo.

echo --- Tracert (Trace Route) ---
echo --- Tracert (Trace Route) --- >> "!OUTPUT_FILE!"
set TRACERT_STATUS=BAD
tracert -d -h 30 !TARGET_SERVICE! >nul 2>&1
if !errorlevel! equ 0 (
    set TRACERT_STATUS=OK
)
tracert -d -h 30 !TARGET_SERVICE! >> "!OUTPUT_FILE!" 2>&1
echo. >> "!OUTPUT_FILE!"
echo.

echo --- Pathping (Multi-hop path analysis) ---
echo --- Pathping (Multi-hop path analysis) --- >> "!OUTPUT_FILE!"
set PATHPING_STATUS=BAD
pathping -n -h 30 -q 1 -w 500 !TARGET_SERVICE! >nul 2>&1
if !errorlevel! equ 0 (
    set PATHPING_STATUS=OK
)
pathping -n -h 30 -q 1 -w 500 !TARGET_SERVICE! >> "!OUTPUT_FILE!" 2>&1
echo. >> "!OUTPUT_FILE!"
echo.

echo --- DNS Resolution ---
echo --- DNS Resolution --- >> "!OUTPUT_FILE!"
set DNS_STATUS=BAD
nslookup !TARGET_SERVICE! >nul 2>&1
if !errorlevel! equ 0 (
    set DNS_STATUS=OK
)
nslookup !TARGET_SERVICE! >> "!OUTPUT_FILE!" 2>&1
echo. >> "!OUTPUT_FILE!"
echo.

echo --- Route Print ---
echo --- Route Print --- >> "!OUTPUT_FILE!"
route print >> "!OUTPUT_FILE!" 2>&1
echo. >> "!OUTPUT_FILE!"
echo.

echo --- Адреса сетевых интерфейсов ---
echo --- Адреса сетевых интерфейсов netsh --- >> "!OUTPUT_FILE!"
netsh interface ip show address >> "!OUTPUT_FILE!" 2>&1
echo. >> "!OUTPUT_FILE!"
echo.

echo --- Информация о сетевых адаптерах ---
echo --- Информация о сетевых адаптерах ipconfig --- >> "!OUTPUT_FILE!"
ipconfig /all >> "!OUTPUT_FILE!" 2>&1
echo. >> "!OUTPUT_FILE!"
echo.

color 0A
echo = Диагностика завершена =
echo = Диагностика завершена = >> "!OUTPUT_FILE!"
echo. >> "!OUTPUT_FILE!"
echo.
echo Итоги:
echo Итоги: >> "!OUTPUT_FILE!"
echo   IP клиента: %CLIENT_IP%
echo   IP клиента: %CLIENT_IP% >> "!OUTPUT_FILE!"
echo   Целевой сервис: !TARGET_SERVICE!
echo   Целевой сервис: !TARGET_SERVICE! >> "!OUTPUT_FILE!"
echo   Местоположение: !LOCATION!
echo   Местоположение: !LOCATION! >> "!OUTPUT_FILE!"
echo   VPN статус: !VPN_STATUS!
echo   VPN статус: !VPN_STATUS! >> "!OUTPUT_FILE!"
echo.
echo. >> "!OUTPUT_FILE!"
echo Результаты проверок:
echo Результаты проверок: >> "!OUTPUT_FILE!"
echo   Ping (доступность и задержка) - !PING_STATUS!
echo   Ping (доступность и задержка) - !PING_STATUS! >> "!OUTPUT_FILE!"
echo   Tracert (маршрут пакетов) - !TRACERT_STATUS!
echo   Tracert (маршрут пакетов) - !TRACERT_STATUS! >> "!OUTPUT_FILE!"
echo   Pathping (анализ потерь пакетов) - !PATHPING_STATUS!
echo   Pathping (анализ потерь пакетов) - !PATHPING_STATUS! >> "!OUTPUT_FILE!"
echo   Nslookup (DNS разрешение) - !DNS_STATUS!
echo   Nslookup (DNS разрешение) - !DNS_STATUS! >> "!OUTPUT_FILE!"
echo   VPN Конфигурация - !VPN_CHECK!
echo   VPN Конфигурация - !VPN_CHECK! >> "!OUTPUT_FILE!"
echo.
echo. >> "!OUTPUT_FILE!"


if !VPN_CHECK! == BAD (
    if /i "!LOCATION!"=="дома" (
        echo *** Внимание: VPN отключен дома ***
echo *** Внимание: VPN отключен дома *** >> "!OUTPUT_FILE!"
        echo     Рекомендация: Включите OpenVPN для работы!
echo     Рекомендация: Включите OpenVPN для работы! >> "!OUTPUT_FILE!"
    ) else (
        echo *** Внимание: VPN включен в офисе ***
echo *** Внимание: VPN включен в офисе *** >> "!OUTPUT_FILE!"
        echo     Рекомендация: Отключите OpenVPN в офисе!
echo     Рекомендация: Отключите OpenVPN в офисе! >> "!OUTPUT_FILE!"
    )
    echo.
    echo. >> "!OUTPUT_FILE!"
)

echo.
echo *** Результаты сохранены в: !OUTPUT_FILE! ***
echo.

explorer "%~dp0"

if "!TARGET_SERVICE!"=="" (
    pause
) else (
    timeout /t 2
)
