#!/usr/bin/env bash
# =============================================================================
# install-cage-rb3-recomp.sh
# -----------------------------------------------------------------------------
# Orquestador para instalar Arch Linux + Cage (Wayland/XWayland) y dejar el
# kiosko listo para recibir Rock Band 3 (Xbox 360) recompilado con ReXGlue. El
# juego se compila en otra PC: aqui solo se copia, por SMB o SSH, el ejecutable
# ya compilado y los archivos del juego. Este repo no incluye ninguno de los dos.
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="${LOG_FILE:-/var/log/arch-cage-install.log}"
VERBOSE_INSTALL="${VERBOSE_INSTALL:-false}"

source "$SCRIPT_DIR/lib/common.sh" || { echo "No se pudo importar common.sh" >&2; exit 1; }

ENV_FILE_LOADED=false
if [[ -f "$SCRIPT_DIR/.env" ]]; then
    log "Cargando configuracion desde .env..."
    load_env_file "$SCRIPT_DIR/.env" || exit 1
    ENV_FILE_LOADED=true
    log "Configuracion cargada desde .env"
else
    warn "No existe $SCRIPT_DIR/.env; se usara modo asistido interactivo."
fi

# "yes", "si", "1"... pasan a true/false; un valor que no es booleano detiene todo aqui.
normalize_bool_settings || exit 1

DISK_DEVICE="${DISK_DEVICE:-ask}"
KIOSK_USER="${KIOSK_USER:-kiosk}"
KIOSK_PASSWORD="${KIOSK_PASSWORD:-}"
ROOT_PASSWORD="${ROOT_PASSWORD:-}"
REQUIRE_ROOT_PASSWORD="${REQUIRE_ROOT_PASSWORD:-true}"
KIOSK_HOSTNAME="${KIOSK_HOSTNAME:-minirb3}"
TIMEZONE="${TIMEZONE:-America/Phoenix}"
ENABLE_SSH="${ENABLE_SSH:-true}"
INSTALL_NVIDIA="${INSTALL_NVIDIA:-}"
ALLOW_INSECURE_DEFAULT_PASSWORD="${ALLOW_INSECURE_DEFAULT_PASSWORD:-false}"
ENABLE_PLYMOUTH="${ENABLE_PLYMOUTH:-true}"
PLYMOUTH_THEME_NAME="${PLYMOUTH_THEME_NAME:-arch-cage}"
PLYMOUTH_IMAGE_PATH="${PLYMOUTH_IMAGE_PATH:-./assets/plymouth-image.png}"
PLYMOUTH_TARGET_RESOLUTION="${PLYMOUTH_TARGET_RESOLUTION:-1280x720}"
CURSOR_PATH="${CURSOR_PATH:-./assets/cursor/}"
CURSOR_HIDE_SECONDS="${CURSOR_HIDE_SECONDS:-3}"
PLYMOUTH_ASSET_AVAILABLE="${PLYMOUTH_ASSET_AVAILABLE:-false}"
# Carpeta que se comparte por SMB (share RB3-Recomp). Vacio = /home/<usuario>/RB3-Recomp;
# se resuelve en resolve_user_paths(), despues de preguntar el usuario kiosko. Debe
# estar en la particion /home: el juego se arma con enlaces duros.
RB3_RECOMP_DIR="${RB3_RECOMP_DIR:-}"
# Version que abre al arrancar la primera vez: deluxe o vanilla. Despues manda la
# ultima que se eligio en el menu.
RB3_RECOMP_VERSION="${RB3_RECOMP_VERSION:-deluxe}"
RB3_RECOMP_EXIT_MENU="${RB3_RECOMP_EXIT_MENU:-always}"
# true instala el atajo para cerrar el juego con Ctrl+Alt+Q (teclado).
RB3_RECOMP_EXIT_HOTKEY="${RB3_RECOMP_EXIT_HOTKEY:-true}"
# Vacio = lo elige SDL; wayland o x11 (XWayland).
RB3_RECOMP_VIDEO_DRIVER="${RB3_RECOMP_VIDEO_DRIVER:-}"
RB3_RECOMP_AUDIO_OUTPUT="${RB3_RECOMP_AUDIO_OUTPUT:-hdmi}"
RB3_RECOMP_AUDIO_VOLUME="${RB3_RECOMP_AUDIO_VOLUME-1.0}"
RB3_RECOMP_PIPEWIRE_QUANTUM="${RB3_RECOMP_PIPEWIRE_QUANTUM-128}"
# Bufer de audio del juego (SDL) en muestras; vacio deja el de SDL (1024).
RB3_RECOMP_AUDIO_FRAMES="${RB3_RECOMP_AUDIO_FRAMES-256}"
RB3_RECOMP_MIN_DISK_GB="${RB3_RECOMP_MIN_DISK_GB:-32}"
# Lo que se copia al share se ejecuta en el kiosko: aqui se pide clave por defecto.
SAMBA_GUEST="${SAMBA_GUEST:-false}"
# true configura zram (swap comprimido en RAM) por delante del swap de disco; el tamano
# es la mitad de la RAM con tope en ZRAM_MAX_MB (MiB).
ZRAM_ENABLED="${ZRAM_ENABLED:-true}"
ZRAM_MAX_MB="${ZRAM_MAX_MB:-4096}"

source "$SCRIPT_DIR/lib/validation.sh" || { log_error "No se pudo importar validation.sh"; exit 1; }
source "$SCRIPT_DIR/lib/partitioning.sh" || { log_error "No se pudo importar partitioning.sh"; exit 1; }
source "$SCRIPT_DIR/lib/base_install.sh" || { log_error "No se pudo importar base_install.sh"; exit 1; }
source "$SCRIPT_DIR/lib/bootloader.sh" || { log_error "No se pudo importar bootloader.sh"; exit 1; }
source "$SCRIPT_DIR/lib/plymouth.sh" || { log_error "No se pudo importar plymouth.sh"; exit 1; }
source "$SCRIPT_DIR/lib/drivers.sh" || { log_error "No se pudo importar drivers.sh"; exit 1; }
source "$SCRIPT_DIR/lib/cage.sh" || { log_error "No se pudo importar cage.sh"; exit 1; }
source "$SCRIPT_DIR/lib/kiosk_runtime.sh" || { log_error "No se pudo importar kiosk_runtime.sh"; exit 1; }
source "$SCRIPT_DIR/lib/rb3_recomp.sh" || { log_error "No se pudo importar rb3_recomp.sh"; exit 1; }
source "$SCRIPT_DIR/lib/customization.sh" || { log_error "No se pudo importar customization.sh"; exit 1; }
source "$SCRIPT_DIR/lib/finalization.sh" || { log_error "No se pudo importar finalization.sh"; exit 1; }

INSTALL_MOUNTS_CREATED=0
INSTALL_SUCCESS=0

resolve_user_paths() {
    RB3_RECOMP_DIR="${RB3_RECOMP_DIR:-/home/$KIOSK_USER/RB3-Recomp}"
}

ask_guided_configuration() {
    section "Modo asistido"

    if [[ "$ENV_FILE_LOADED" == "true" ]]; then
        echo -e "${YELLOW}Se cargaron valores desde .env; solo se preguntara lo que falte o este en ask.${NC}"
    else
        echo -e "${YELLOW}No se encontro .env. Responde estas preguntas para continuar sin archivo de configuracion.${NC}"
    fi
    echo ""

    prompt_value KIOSK_USER "Usuario kiosko" "kiosk" || return 1
    prompt_password KIOSK_PASSWORD "Password del usuario $KIOSK_USER" || return 1

    if [[ "$REQUIRE_ROOT_PASSWORD" == "true" ]]; then
        prompt_password ROOT_PASSWORD "Password de root" || return 1
    fi

    prompt_value KIOSK_HOSTNAME "Hostname del kiosko" "minirb3" || return 1
    prompt_value TIMEZONE "Zona horaria" "America/Phoenix" || return 1
    prompt_bool ENABLE_SSH "Habilitar SSH para copiar el juego y dar mantenimiento" "true" || return 1
    prompt_bool ENABLE_PLYMOUTH "Habilitar Plymouth" "true" || return 1
    prompt_value RB3_RECOMP_VERSION "Version que abre al arrancar [deluxe/vanilla]" "deluxe" || return 1

    resolve_user_paths
    validate_rb3_recomp_config
}

validate_rb3_recomp_config() {
    RB3_RECOMP_VERSION="${RB3_RECOMP_VERSION,,}"
    case "$RB3_RECOMP_VERSION" in
        deluxe|vanilla) ;;
        *)
            log_error "RB3_RECOMP_VERSION invalido: $RB3_RECOMP_VERSION. Usa deluxe o vanilla."
            return 1
            ;;
    esac

    case "${RB3_RECOMP_EXIT_MENU,,}" in
        always|restart|relaunch|volver|never|off|false|no) ;;
        *)
            log_error "RB3_RECOMP_EXIT_MENU invalido: $RB3_RECOMP_EXIT_MENU. Usa always, restart o never."
            return 1
            ;;
    esac

    case "$RB3_RECOMP_VIDEO_DRIVER" in
        ""|wayland|x11) ;;
        *)
            log_error "RB3_RECOMP_VIDEO_DRIVER invalido: $RB3_RECOMP_VIDEO_DRIVER. Usa vacio, wayland o x11."
            return 1
            ;;
    esac

    # Los enlaces duros no cruzan particiones y los datos del juego viven en /home.
    if [[ ! "$RB3_RECOMP_DIR" =~ ^/home/[A-Za-z0-9._/-]+$ || "$RB3_RECOMP_DIR" == *..* ]]; then
        log_error "RB3_RECOMP_DIR invalido: $RB3_RECOMP_DIR. Usa una ruta dentro de /home, sin espacios."
        return 1
    fi

    validate_kiosk_pipewire_quantum RB3_RECOMP_PIPEWIRE_QUANTUM "$RB3_RECOMP_PIPEWIRE_QUANTUM" || return 1
    if [[ -n "$RB3_RECOMP_AUDIO_FRAMES" ]] && { [[ ! "$RB3_RECOMP_AUDIO_FRAMES" =~ ^[0-9]+$ ]] || (( RB3_RECOMP_AUDIO_FRAMES < 64 || RB3_RECOMP_AUDIO_FRAMES > 4096 )); }; then
        log_error "RB3_RECOMP_AUDIO_FRAMES invalido: $RB3_RECOMP_AUDIO_FRAMES. Use un numero entre 64 y 4096 (por ejemplo 256) o vacio."
        return 1
    fi
    validate_kiosk_audio_volume RB3_RECOMP_AUDIO_VOLUME "$RB3_RECOMP_AUDIO_VOLUME" || return 1
    validate_cursor_hide_seconds || return 1
    validate_kiosk_zram
}

ask_initial_questions() {
    section "Configuracion inicial"
    if ! ask_guided_configuration; then
        return 1
    fi

    if ! DISK_DEVICE="$(select_disk_device "$DISK_DEVICE")"; then
        log_error "No se selecciono un disco destino valido"
        return 1
    fi

    echo -e "${YELLOW}Disco destino:${NC} $DISK_DEVICE"
    echo -e "${YELLOW}Usuario kiosko:${NC} $KIOSK_USER"
    echo ""

    resolve_nvidia_choice

    # El juego corre a la resolucion nativa de la pantalla; aqui solo se elige la
    # imagen de Plymouth (rb3recomp_1080p.png si existe, o la generica).
    select_plymouth_image "rb3recomp" "1080p" 1920 1080
}

main() {
    if [[ $EUID -ne 0 ]]; then
        log_error "Este script debe ejecutarse como root"
        exit 1
    fi

    trap cleanup_on_exit EXIT

    echo -e "${BLUE}===================================================================${NC}"
    echo -e "${CYAN}        INSTALADOR ARCH LINUX + CAGE + ROCK BAND 3 RECOMPILADO${NC}"
    echo -e "${BLUE}===================================================================${NC}"

    ask_initial_questions

    section "Validacion"
    if ! validate_environment; then
        log_error "Validacion de entorno fallida: no se esta ejecutando en el instalador live de Arch Linux"
        exit 1
    fi

    if ! validate_security_config; then
        log_error "Configuracion de seguridad invalida"
        exit 1
    fi

    if [[ "$ENABLE_PLYMOUTH" == "true" ]]; then
        if ! preflight_optional_assets "$PLYMOUTH_IMAGE_PATH" "$CURSOR_PATH"; then
            log_error "Validacion de assets Plymouth/cursor fallida"
            exit 1
        fi
    fi

    if ! check_network; then
        log_error "Sin conexion de red: no se puede continuar con la instalacion"
        exit 1
    fi

    if ! check_disk "$DISK_DEVICE" "$RB3_RECOMP_MIN_DISK_GB"; then
        log_error "Disco invalido o insuficiente: este camino requiere al menos ${RB3_RECOMP_MIN_DISK_GB}GB"
        exit 1
    fi

    if ! validate_partition_plan "$DISK_DEVICE"; then
        log_error "El esquema de particiones (ESP_SIZE, ROOT_SIZE, SWAP_SIZE) no cabe en el disco"
        exit 1
    fi

    if ! check_disk_empty "$DISK_DEVICE"; then
        log_error "Operacion cancelada: no se confirmo la destruccion de datos"
        exit 1
    fi

    section "Particionado y montaje"
    if ! prepare_disk_for_install "$DISK_DEVICE"; then
        log_error "No se pudo liberar y limpiar el disco destino"
        exit 1
    fi

    if ! partition_disk "$DISK_DEVICE"; then
        log_error "Fallo en particionamiento del disco"
        exit 1
    fi

    if ! format_partitions "$DISK_DEVICE"; then
        log_error "Fallo en formateo de particiones"
        exit 1
    fi

    if ! mount_partitions "$DISK_DEVICE"; then
        log_error "Fallo en montaje de particiones"
        exit 1
    fi
    INSTALL_MOUNTS_CREATED=1

    section "Sistema base"
    if ! install_cage_base_system; then
        log_error "Fallo en instalacion del sistema base Cage"
        exit 1
    fi

    if ! generate_fstab; then
        log_error "Fallo en generacion de fstab"
        exit 1
    fi

    section "Bootloader y sistema"
    if ! configure_system_basics; then
        log_error "Fallo en configuracion basica del sistema"
        exit 1
    fi

    if ! install_grub; then
        log_error "Fallo en instalacion de GRUB"
        exit 1
    fi

    if ! configure_grub_silent; then
        log_error "Fallo en configuracion silenciosa de GRUB"
        exit 1
    fi

    if ! configure_cage_plymouth; then
        log_error "Fallo en instalacion/configuracion de Plymouth"
        exit 1
    fi

    NVIDIA_DRIVERS_INSTALLED=false
    if install_nvidia_drivers_if_requested; then
        [[ "$INSTALL_NVIDIA" == "true" ]] && NVIDIA_DRIVERS_INSTALLED=true
    else
        warn "No se pudieron instalar drivers NVIDIA ahora; se continuara con Mesa/Intel/AMD."
        warn "Puede instalar NVIDIA despues desde el menu de mantenimiento o con pacman."
    fi

    if [[ "${NVIDIA_DRIVERS_INSTALLED:-false}" == "true" ]]; then
        if ! configure_nvidia_kernel_params; then
            log_error "Fallo en configuracion de parametros NVIDIA"
            exit 1
        fi
    fi

    section "Stack Rock Band 3 recompilado"
    if ! install_audio_system; then
        log_error "Fallo en instalacion/configuracion del sistema de audio"
        exit 1
    fi

    if ! create_cage_user; then
        log_error "Fallo en creacion/configuracion del usuario kiosko"
        exit 1
    fi

    if [[ -e "$CURSOR_PATH" ]]; then
        if ! install_custom_cursor "$CURSOR_PATH" "$KIOSK_USER"; then
            warn "Fallo en instalacion del cursor personalizado; se continuara con el cursor predeterminado."
        fi
    else
        warn "No se encontro CURSOR_PATH=$CURSOR_PATH; se omitira cursor personalizado."
    fi

    if ! install_rb3_recomp_dependencies; then
        log_error "Fallo en instalacion de dependencias de Rock Band 3 recompilado"
        exit 1
    fi

    if ! configure_hid_access; then
        log_error "Fallo en configuracion de acceso HID"
        exit 1
    fi

    if ! configure_rb3_recomp_dirs; then
        log_error "Fallo en la carpeta compartida de Rock Band 3 recompilado"
        exit 1
    fi

    if ! configure_rb3_recomp_samba_share; then
        log_error "Fallo en configuracion de Samba para Rock Band 3 recompilado"
        exit 1
    fi

    if ! configure_kiosk_performance RB3Recomp; then
        log_error "Fallo en optimizaciones de rendimiento para Rock Band 3 recompilado"
        exit 1
    fi

    if ! configure_kiosk_zram; then
        log_error "Fallo en configuracion de zram"
        exit 1
    fi

    configure_kiosk_audio_output "$RB3_RECOMP_AUDIO_OUTPUT"
    install_kiosk_exit_hotkey "$RB3_RECOMP_EXIT_HOTKEY" RB3_RECOMP

    if ! install_rb3_recomp_scripts; then
        log_error "Fallo en instalacion de rb3-recomp, el menu y el wrapper"
        exit 1
    fi

    if ! install_rb3_recomp_cage_service; then
        log_error "Fallo en configuracion del servicio cage-kiosk"
        exit 1
    fi

    section "Red y limpieza visual"
    if ! configure_network_target; then
        log_error "Fallo en configuracion de red/target grafico"
        exit 1
    fi

    if ! hide_system_messages "$KIOSK_USER"; then
        log_error "Fallo en limpieza visual de mensajes del sistema"
        exit 1
    fi

    section "Finalizacion"
    if ! cleanup_and_finish \
        "El kiosko queda listo para recibir Rock Band 3 recompilado." \
        "En el primer arranque la pantalla muestra la direccion del kiosko y que archivos faltan.
Copia el juego recompilado y los archivos de tu copia de Rock Band 3; al completarse abre solo."; then
        log_error "Fallo en limpieza/finalizacion de la instalacion"
        exit 1
    fi
    INSTALL_MOUNTS_CREATED=0
    INSTALL_SUCCESS=1

    echo -e "${GREEN}"
    echo "Servicio habilitado: cage-kiosk.service."
    echo "Wrapper: /usr/local/bin/run-rb3-recomp.sh."
    echo "Carpeta por red: \\\\${KIOSK_HOSTNAME}\\RB3-Recomp (usuario $KIOSK_USER)"
    echo -e "${NC}"
}

main "$@"
