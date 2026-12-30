#!/bin/bash

if ! declare -F run_quiet >/dev/null; then
    run_quiet() { "$@"; }
fi

# Menu, prologo del wrapper y servicio comunes a los kioscos Cage.
if ! declare -F kiosk_wrapper_prelude >/dev/null; then
    source "${BASH_SOURCE[0]%/*}/kiosk_runtime.sh"
fi

# RPCS3: descarga del AppImage, firmware, Samba, wrapper de arranque directo,
# menu de mantenimiento, servicio systemd y updater para el camino Cage/RPCS3.
#
# El AppImage se extrae a /opt/RPCS3 (no requiere FUSE). El wrapper lanza el
# juego (por defecto Rock Band 3) con `rpcs3 --no-gui`; si no encuentra el
# juego abre la GUI de RPCS3 para la configuracion inicial.

# rpcs3_render PLANTILLA CLAVE=valor...
# Sustituye __CLAVE__ por valor en PLANTILLA y la imprime. Evita sed para que
# los valores puedan contener /, #, & o \ sin escapes.
rpcs3_render() {
    local out="$1"
    local pair

    shift
    for pair in "$@"; do
        # Reemplazo entre comillas: en Bash 5.2 un & sin citar se expande al patron.
        out="${out//"__${pair%%=*}__"/"${pair#*=}"}"
    done

    printf '%s\n' "$out"
}

# Busca el primer asset cuyo nombre coincide con $2 en el JSON de release $1.
rpcs3_pick_asset_url() {
    local release_json="$1"
    local asset_regex="$2"

    printf '%s\n' "$release_json" \
        | grep -E '"browser_download_url":' \
        | sed -E 's/.*"browser_download_url": "([^"]+)".*/\1/' \
        | grep -Ei "$asset_regex" \
        | head -n 1 || true
}

resolve_rpcs3_download_url() {
    local release_json release_url

    if [[ -n "${RPCS3_URL:-}" ]]; then
        log "Se usara RPCS3 desde RPCS3_URL: $RPCS3_URL"
        return 0
    fi

    log "Resolviendo URL del AppImage mas reciente de RPCS3"
    if ! release_json=$(curl -fsSL "$RPCS3_API_URL"); then
        log_error "Fallo al consultar $RPCS3_API_URL"
        return 1
    fi

    release_url=$(rpcs3_pick_asset_url "$release_json" "$RPCS3_ASSET_REGEX")
    if [[ -z "$release_url" ]]; then
        log_error "No se encontro un AppImage de Linux en el ultimo release de RPCS3"
        return 1
    fi

    RPCS3_URL="$release_url"
    log "RPCS3 seleccionado: $RPCS3_URL"
}

install_rpcs3_dependencies() {
    log "Instalando dependencias de RPCS3 y reafirmando ALSA hacia PipeWire"

    ensure_pacman_download_user || return 1
    repair_chroot_ca_certificates || return 1

    # libusb/libevdev: instrumentos y mandos; openal/alsa-plugins: audio.
    if ! run_quiet arch-chroot /mnt pacman -S --needed --noconfirm \
        libusb libevdev openal alsa-plugins pipewire-alsa pulsemixer python alsa-utils; then
        log_error "Fallo al instalar dependencias de RPCS3"
        return 1
    fi

    cat > /mnt/etc/asound.conf << 'EOF'
pcm.!default {
    type pipewire
}

ctl.!default {
    type pipewire
}
EOF
}

# rpcs3_unsquash_appimage APPIMAGE DESTINO
# Extrae un AppImage tipo 2 sin ejecutarlo ni usar FUSE. Los AppImage nuevos
# de RPCS3 (uruntime) traen una imagen DwarFS; los clasicos, un squashfs que
# empieza justo despues del runtime ELF (fin de la tabla de secciones).
rpcs3_unsquash_appimage() {
    local image="$1" dest="$2"
    local shoff shentsize shnum offset

    rm -rf "$dest"
    mkdir -p "$dest"

    # dwarfs no esta en los repos de Arch: se usa el binario estatico oficial.
    local dwarfs_bin="/tmp/dwarfs-universal"
    if run_quiet curl -fL --retry 3 --retry-delay 2 -o "$dwarfs_bin" \
        "${DWARFS_UNIVERSAL_URL:-https://github.com/mhx/dwarfs/releases/download/v0.15.8/dwarfs-universal-0.15.8-Linux-x86_64}"; then
        chmod +x "$dwarfs_bin"
        if run_quiet "$dwarfs_bin" --tool=dwarfsextract -i "$image" -O auto -o "$dest" \
            && [[ -x "$dest/AppRun" ]]; then
            return 0
        fi
    fi

    command -v unsquashfs >/dev/null 2>&1 \
        || run_quiet pacman -Sy --noconfirm --needed squashfs-tools || return 1

    shoff=$(od -An -t u8 -j 40 -N 8 "$image" | tr -d ' ')
    shentsize=$(od -An -t u2 -j 58 -N 2 "$image" | tr -d ' ')
    shnum=$(od -An -t u2 -j 60 -N 2 "$image" | tr -d ' ')
    [[ -n "$shoff" && -n "$shentsize" && -n "$shnum" ]] || return 1
    offset=$((shoff + shentsize * shnum))

    rm -rf "$dest"
    run_quiet unsquashfs -f -q -o "$offset" -d "$dest" "$image" || return 1
    [[ -x "$dest/AppRun" ]]
}

# RPCS3 abre los instrumentos por USB directo (libusb), no por hidraw, y eso
# necesita permiso sobre /dev/bus/usb/*. Sin esto el log dice "Unable to open
# <dispositivo> device". uaccess da acceso al usuario con sesion activa (el
# kiosko) igual que 69-hid.rules lo hace para hidraw.
configure_rpcs3_usb_access() {
    log "Configurando acceso udev a dispositivos USB para los instrumentos"

    mkdir -p /mnt/etc/udev/rules.d
    echo 'SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", TAG+="uaccess"' > /mnt/etc/udev/rules.d/70-rpcs3-usb.rules
    chmod 644 /mnt/etc/udev/rules.d/70-rpcs3-usb.rules
}

install_rpcs3() {
    log "Descargando e instalando RPCS3 en /opt/RPCS3"

    local appimage="/mnt/root/RPCS3.AppImage"
    local chroot_appimage="/root/RPCS3.AppImage"

    mkdir -p /mnt/root /mnt/opt

    if ! run_quiet curl -fL --retry 3 --retry-delay 2 -o "$appimage" "$RPCS3_URL"; then
        log_error "Fallo al descargar RPCS3"
        return 1
    fi

    if [[ ! -s "$appimage" ]]; then
        log_error "La descarga de RPCS3 quedo vacia en $appimage"
        return 1
    fi

    # --appimage-extract no necesita FUSE; crea ./squashfs-root.
    chmod +x "$appimage"
    rm -rf /mnt/opt/RPCS3 /mnt/opt/RPCS3.new

    # Primero dentro del chroot; si el runtime del AppImage falla ahi (p. ej.
    # por falta de /dev, /proc o espacio), se reintenta desde el sistema live,
    # que tiene un entorno completo, extrayendo directo sobre /mnt/opt.
    if ! run_quiet arch-chroot /mnt bash -c \
        'set -e; mkdir -p /opt/RPCS3.new; cd /opt/RPCS3.new; "$1" --appimage-extract >/dev/null; mv "$(readlink -f squashfs-root)" /opt/RPCS3; cd /; rm -rf /opt/RPCS3.new' \
        _ "$chroot_appimage"; then
        # Los AppImage con runtime nuevo (uruntime) intentan FUSE incluso con
        # --appimage-extract y fallan en el chroot. Se lee el squashfs directo.
        warn "Fallo --appimage-extract; extrayendo la imagen sin FUSE"
        rm -rf /mnt/opt/RPCS3 /mnt/opt/RPCS3.new
        if ! rpcs3_unsquash_appimage "$appimage" /mnt/opt/RPCS3; then
            log_error "Fallo al extraer el AppImage de RPCS3 (revise ${LOG_FILE:-el log de instalacion})"
            return 1
        fi
    fi

    if ! arch-chroot /mnt test -x /opt/RPCS3/AppRun; then
        log_error "No se encontro /opt/RPCS3/AppRun tras extraer el AppImage"
        return 1
    fi

    # Marca de version para que update-rpcs3 sepa si ya esta la ultima.
    printf '%s\n' "$RPCS3_URL" > /mnt/opt/RPCS3/.rpcs3-url
    # RPCS3 busca sus iconos y recursos en /usr/share/rpcs3; en el AppImage extraido
    # estan en /opt/RPCS3/usr/share/rpcs3.
    mkdir -p /mnt/usr/share
    ln -sfn /opt/RPCS3/usr/share/rpcs3 /mnt/usr/share/rpcs3
    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" /opt/RPCS3
    rm -f "$appimage"
}

# Descarga el firmware oficial de PS3 al home del usuario. Es opcional: si falla
# solo se avisa; se instala una vez desde RPCS3 (File > Install Firmware).
download_rpcs3_firmware() {
    if [[ "${RPCS3_DOWNLOAD_FIRMWARE:-true}" != "true" ]]; then
        log "Descarga de firmware omitida (RPCS3_DOWNLOAD_FIRMWARE=false)"
        return 0
    fi

    local target="/mnt/home/$KIOSK_USER/PS3UPDAT.PUP"

    log "Descargando firmware de PS3 en /home/$KIOSK_USER/PS3UPDAT.PUP"
    mkdir -p "/mnt/home/$KIOSK_USER"

    if ! run_quiet curl -fL --retry 3 --retry-delay 2 -o "$target" "$RPCS3_FIRMWARE_URL" || [[ ! -s "$target" ]]; then
        rm -f "$target"
        warn "No se pudo descargar el firmware desde $RPCS3_FIRMWARE_URL; descargalo manualmente desde playstation.com."
        return 0
    fi

    run_quiet arch-chroot /mnt chown "$KIOSK_USER:$KIOSK_USER" "/home/$KIOSK_USER/PS3UPDAT.PUP"
}

# Descarga la ultima build de Rock Band 3 Deluxe para PS3 al home del usuario.
# Es opcional: si falla solo se avisa; el paquete se instala despues desde RPCS3.
download_rb3dx() {
    if [[ "${RB3DX_DOWNLOAD:-true}" != "true" ]]; then
        log "Descarga de RB3DX omitida (RB3DX_DOWNLOAD=false)"
        return 0
    fi

    local target="/mnt/home/$KIOSK_USER/RB3DX-PS3.zip"

    log "Descargando Rock Band 3 Deluxe (PS3) en /home/$KIOSK_USER/RB3DX-PS3.zip"
    mkdir -p "/mnt/home/$KIOSK_USER"

    if ! run_quiet curl -fL --retry 3 --retry-delay 2 -o "$target" "$RB3DX_URL" || [[ ! -s "$target" ]]; then
        rm -f "$target"
        warn "No se pudo descargar RB3DX desde $RB3DX_URL; descargalo manualmente desde https://rb3dx.milohax.org/downloads/"
        return 0
    fi

    run_quiet arch-chroot /mnt chown "$KIOSK_USER:$KIOSK_USER" "/home/$KIOSK_USER/RB3DX-PS3.zip"
}

# Descarga los tres perfiles de configuracion de RB3DX de la guia de MiloHax
# (recommended, minimum y potato) al home del usuario, sin descomprimirlos: se
# instala uno desde el primer arranque, al configurar el juego. Cada zip trae
# config/custom_configs/config_BLUS30463.yml y dx_high_memory.dta. En Linux el
# perfil va en ~/.config/rpcs3/custom_configs/ (no en config/custom_configs/,
# que es la ruta de Windows y RPCS3 no lee aqui); por eso el zip se reescribe
# con rutas relativas a ~/.config/rpcs3 y se corrigen Shader Mode y XAudio2. Es opcional: si falla solo se avisa.
download_rb3dx_config_profiles() {
    if [[ "${RB3DX_DOWNLOAD_CONFIGS:-true}" != "true" ]]; then
        log "Descarga de perfiles de RB3DX omitida (RB3DX_DOWNLOAD_CONFIGS=false)"
        return 0
    fi

    local profile target mic_arg="" buffer_arg="" overlay_arg="" scale_arg=""

    # Con un adaptador de dos microfonos el perfil usa las fuentes que crea el wrapper.
    [[ -n "${RPCS3_MIC_SPLIT_MATCH:-}${RPCS3_MIC_SINGLE_MATCH:-}" ]] && mic_arg="--mics"
    # Los perfiles minimum y potato traen 100 ms de buffer de audio; se unifica al
    # de recommended (32 ms) para no sumar latencia en un juego de ritmo.
    [[ -n "${RPCS3_AUDIO_BUFFER_MS:-}" ]] && buffer_arg="--audio-buffer=$RPCS3_AUDIO_BUFFER_MS"
    [[ "${RPCS3_PERF_OVERLAY:-false}" == "true" ]] && overlay_arg="--overlay"
    # Escala de resolucion: recommended trae 150 %, demasiado para graficos integrados.
    [[ -n "${RB3DX_RESOLUTION_SCALE:-}" ]] && scale_arg="--resolution-scale=$RB3DX_RESOLUTION_SCALE"

    mkdir -p "/mnt/home/$KIOSK_USER"

    for profile in recommended minimum potato; do
        target="/mnt/home/$KIOSK_USER/RB3DX-config-$profile.zip"
        log "Descargando perfil de configuracion de RB3DX: $profile"

        if ! run_quiet curl -fL --retry 3 --retry-delay 2 -o "$target" "${RB3DX_CONFIG_BASE_URL%/}/$profile.zip" || [[ ! -s "$target" ]]; then
            rm -f "$target"
            warn "No se pudo descargar el perfil $profile; descargalo desde https://guides.milohax.org/en/rb3pc/intro/quickconfig/"
            continue
        fi

        # Los perfiles de MiloHax son para Windows (ruta config/, XAudio2, un
        # Shader Mode que RPCS3 ya no acepta). Se adaptan a Linux; si falla se
        # deja el zip original.
        if ! printf '%s\n' "$RPCS3_PROFILE_FIX_TEMPLATE" | \
            run_quiet arch-chroot /mnt python3 - "/home/$KIOSK_USER/RB3DX-config-$profile.zip" ${mic_arg:+"$mic_arg"} ${buffer_arg:+"$buffer_arg"} ${overlay_arg:+"$overlay_arg"} ${scale_arg:+"$scale_arg"}; then
            warn "No se pudo adaptar el perfil $profile a Linux; queda el zip original (revise Shader Mode y Audio > Renderer en el yml)."
        fi

        run_quiet arch-chroot /mnt chown "$KIOSK_USER:$KIOSK_USER" "/home/$KIOSK_USER/RB3DX-config-$profile.zip"
    done
}


configure_rpcs3_games_dir() {
    log "Creando carpeta de juegos de RPCS3: $RPCS3_GAMES_DIR"

    mkdir -p "/mnt${RPCS3_GAMES_DIR}"
    if ! arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$RPCS3_GAMES_DIR" "/home/$KIOSK_USER"; then
        log_error "Fallo al asignar permisos de la carpeta de juegos de RPCS3"
        return 1
    fi
}

configure_rpcs3_samba_share() {
    local games_dir="$RPCS3_GAMES_DIR"

    log "Configurando Samba para compartir los juegos de RPCS3"

    mkdir -p /mnt/etc/samba /mnt/var/log/samba "/mnt${games_dir}"
    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$games_dir"
    run_quiet arch-chroot /mnt chmod 775 "$games_dir"

    write_samba_share "RPCS3 Kiosk" "RPCS3-Games" "$games_dir"

    if ! run_quiet arch-chroot /mnt systemctl enable smb.service nmb.service; then
        log_error "Fallo al habilitar servicios Samba"
        return 1
    fi

    if ! printf '%s\n%s\n' "$KIOSK_PASSWORD" "$KIOSK_PASSWORD" | arch-chroot /mnt smbpasswd -s -a "$KIOSK_USER"; then
        log_error "Fallo al registrar $KIOSK_USER en Samba"
        return 1
    fi
}

# ---------------------------------------------------------------------------
# Plantillas
# ---------------------------------------------------------------------------

read -r -d '' RPCS3_UPDATE_TEMPLATE <<'TEMPLATE' || true
#!/usr/bin/env bash
set -euo pipefail

RPCS3_URL="__RPCS3_URL__"
RPCS3_API_URL="__RPCS3_API_URL__"
RPCS3_ASSET_REGEX='__RPCS3_ASSET_REGEX__'
INSTALL_DIR="/opt/RPCS3"
OWNER="__OWNER__"
# URL del AppImage instalado; el nombre lleva la version. --force reinstala igual.
URL_MARK="$INSTALL_DIR/.rpcs3-url"
# RPCS3 busca iconos y recursos en /usr/share/rpcs3; el enlace sigue valido tras cada
# actualizacion porque apunta a la ruta, no al contenido.
SHARE_LINK="/usr/share/rpcs3"
FORCE=false
[[ "${1:-}" == "--force" ]] && FORCE=true

if [[ ${EUID} -ne 0 ]]; then
    echo "Este script debe ejecutarse como root." >&2
    exit 1
fi

WORK_DIR="$(mktemp -d /var/tmp/update-rpcs3.XXXXXX)"
trap 'rm -rf "$WORK_DIR"' EXIT

ln -sfn "$INSTALL_DIR/usr/share/rpcs3" "$SHARE_LINK"

echo "Resolviendo latest desde $RPCS3_API_URL"
RELEASE_JSON="$(curl -fsSL "$RPCS3_API_URL")"
LATEST_URL="$(printf '%s\n' "$RELEASE_JSON" \
    | grep -E '"browser_download_url":' \
    | sed -E 's/.*"browser_download_url": "([^"]+)".*/\1/' \
    | grep -Ei "$RPCS3_ASSET_REGEX" \
    | head -n 1 || true)"

if [[ -z "$LATEST_URL" ]]; then
    echo "No se encontro un AppImage de Linux en el ultimo release; se usa $RPCS3_URL" >&2
    LATEST_URL="$RPCS3_URL"
fi

if [[ "$FORCE" != "true" && -r "$URL_MARK" && "$(cat "$URL_MARK")" == "$LATEST_URL" ]]; then
    echo "RPCS3 ya esta en la ultima version ($(basename "$LATEST_URL")); no se descarga nada."
    echo "Usa update-rpcs3 --force para reinstalarla igual."
    exit 0
fi

echo "Descargando RPCS3 desde: $LATEST_URL"
curl -fL --retry 3 --retry-delay 2 -o "$WORK_DIR/RPCS3.AppImage" "$LATEST_URL"
chmod +x "$WORK_DIR/RPCS3.AppImage"

# Se extrae primero y solo se reemplaza la instalacion si la extraccion salio bien.
# El runtime nuevo avisa "Failed to utilize FUSE" por stderr cuando no hay FUSE; no es un
# error (abajo se extrae sin FUSE), asi que se silencia para no parecer un fallo.
# Si un metodo de extraccion falla, su arbol se descarta: una extraccion cortada
# (disco lleno, descarga truncada) puede traer AppRun y aun asi estar incompleta.
(cd "$WORK_DIR" && ./RPCS3.AppImage --appimage-extract >/dev/null 2>&1) || \
    rm -rf "$WORK_DIR/squashfs-root" "$WORK_DIR/AppDir"
if [[ ! -x "$WORK_DIR/squashfs-root/AppRun" ]]; then
    # Runtime nuevo sin FUSE disponible: se lee la imagen directo (DwarFS en
    # los AppImage actuales; squashfs en los clasicos).
    img="$WORK_DIR/RPCS3.AppImage"
    rm -rf "$WORK_DIR/squashfs-root"
    mkdir -p "$WORK_DIR/squashfs-root"
    # dwarfs no esta en los repos de Arch: se usa el binario estatico oficial.
    DWARFS_BIN="$WORK_DIR/dwarfs-universal"
    if curl -fL --retry 3 --retry-delay 2 -o "$DWARFS_BIN" \
        "https://github.com/mhx/dwarfs/releases/download/v0.15.8/dwarfs-universal-0.15.8-Linux-x86_64"; then
        chmod +x "$DWARFS_BIN"
        "$DWARFS_BIN" --tool=dwarfsextract -i "$img" -O auto -o "$WORK_DIR/squashfs-root" || \
            rm -rf "$WORK_DIR/squashfs-root"
    fi
    if [[ ! -x "$WORK_DIR/squashfs-root/AppRun" ]]; then
        command -v unsquashfs >/dev/null 2>&1 || pacman -Sy --noconfirm --needed squashfs-tools
        shoff=$(od -An -t u8 -j 40 -N 8 "$img" | tr -d ' ')
        shentsize=$(od -An -t u2 -j 58 -N 2 "$img" | tr -d ' ')
        shnum=$(od -An -t u2 -j 60 -N 2 "$img" | tr -d ' ')
        rm -rf "$WORK_DIR/squashfs-root"
        unsquashfs -f -q -o "$((shoff + shentsize * shnum))" -d "$WORK_DIR/squashfs-root" "$img" || \
            rm -rf "$WORK_DIR/squashfs-root"
    fi
fi
# El runtime nuevo (uruntime) extrae a ./AppDir y deja squashfs-root como un
# enlace simbolico relativo a el. Mover ese enlace deja /opt/RPCS3 apuntando a un
# destino inexistente, asi que se resuelve al directorio real.
NEW_DIR="$(readlink -f "$WORK_DIR/squashfs-root")"
if [[ ! -d "$NEW_DIR" || ! -x "$NEW_DIR/AppRun" ]]; then
    echo "El AppImage descargado no contiene AppRun; no se modifica $INSTALL_DIR." >&2
    exit 1
fi

# La marca viaja dentro de la instalacion nueva, asi solo existe si se completo.
printf '%s\n' "$LATEST_URL" > "$NEW_DIR/.rpcs3-url"

# La instalacion anterior solo se borra cuando la nueva se comprobo: si algo
# falla se restaura.
rm -rf "$INSTALL_DIR.old"
[[ -e "$INSTALL_DIR" || -L "$INSTALL_DIR" ]] && mv "$INSTALL_DIR" "$INSTALL_DIR.old"
mv "$NEW_DIR" "$INSTALL_DIR"
chown -R "$OWNER:$OWNER" "$INSTALL_DIR"

if [[ ! -x "$INSTALL_DIR/AppRun" ]]; then
    echo "La instalacion nueva no es valida; se restaura la anterior." >&2
    rm -rf "$INSTALL_DIR"
    [[ -e "$INSTALL_DIR.old" || -L "$INSTALL_DIR.old" ]] && mv "$INSTALL_DIR.old" "$INSTALL_DIR"
    exit 1
fi
rm -rf "$INSTALL_DIR.old"

echo "RPCS3 actualizado en $INSTALL_DIR"
TEMPLATE

read -r -d '' RB3DX_INSTALL_TEMPLATE <<'TEMPLATE' || true
#!/usr/bin/env bash
# Descarga la ultima build de Rock Band 3 Deluxe (PS3), la descomprime en el home
# y, si lo confirmas, la instala en RPCS3 con --headless --installpkg.
# Uso: install-rb3dx [--teleport-fix]
#   sin argumentos   descarga, descomprime e instala RB3DX (hace falta Rock Band 3
#                    ya agregado a RPCS3)
#   --teleport-fix   aplica el parche contra el teletransporte de la guia de MiloHax
#                    (solo funciona con el juego en carpeta, no con un .iso)
set -euo pipefail

RB3DX_URL="__RB3DX_URL__"
TELEPORT_URL="__RB3DX_TELEPORT_FIX_URL__"
GAMES_DIR="__RPCS3_GAMES_DIR__"
GAME_MATCH="__RPCS3_GAME_MATCH__"
RPCS3_BIN="${RPCS3_BIN:-/opt/RPCS3/AppRun}"
DEST="${RB3DX_DEST:-$HOME}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rpcs3"
MIN_FREE_MB="${RB3DX_MIN_FREE_MB:-2500}"

TMP_DIRS=()
cleanup() {
    [[ ${#TMP_DIRS[@]} -gt 0 ]] && rm -rf "${TMP_DIRS[@]}"
    return 0
}
trap cleanup EXIT

ask_yes() {
    local answer
    read -r -p "$1 [S/n]: " answer || answer=n
    case "${answer,,}" in
        n|no) return 1 ;;
        *) return 0 ;;
    esac
}

# Tamano en bytes que anuncia el servidor (vacio si no responde).
remote_size() {
    curl -fsIL "$1" 2>/dev/null | tr -d '\r' \
        | awk 'tolower($1) == "content-length:" {size = $2} END {print size}' || true
}

# download_file URL ARCHIVO: descarga con reanudacion; no repite una descarga
# completa (mismo tamano que el servidor).
download_file() {
    local url="$1" target="$2" remote

    remote="$(remote_size "$url")"
    if [[ -s "$target" && -n "$remote" && "$(stat -c %s "$target")" == "$remote" ]]; then
        echo "Ya esta descargado: $target"
        return 0
    fi

    echo "Descargando $url"
    curl -fL --retry 3 --retry-delay 2 -C - -o "$target.part" "$url"
    mv "$target.part" "$target"
}

install_packages() {
    local pkg marker code

    if [[ ! -x "$RPCS3_BIN" ]]; then
        echo "No se encontro RPCS3 en $RPCS3_BIN; instala los .pkg desde la GUI de RPCS3."
        return 0
    fi

    echo ""
    echo "RB3DX se instala sobre Rock Band 3 (BLUS30463): agrega primero el juego a RPCS3."
    if ! ask_yes "Instalarlo ahora en RPCS3 (rpcs3 --headless --installpkg)?"; then
        echo "Puedes instalarlo despues desde RPCS3: File > Install Packages/Raps/Edats."
        return 0
    fi

    # RPCS3 instala el paquete pero aborta (SIGABRT, codigo 134) al cerrar en modo
    # headless, asi que el codigo de salida no sirve: se comprueba si el paquete
    # dejo un PARAM.SFO nuevo en dev_hdd0/game.
    marker="$(mktemp "$DEST/.rb3dx-marker.XXXXXX")"
    TMP_DIRS+=("$marker")
    for pkg in "$@"; do
        echo "Instalando $pkg"
        touch -d '1 second ago' "$marker"
        code=0
        "$RPCS3_BIN" --headless --installpkg "$pkg" || code=$?
        if [[ -n "$(find "$CONFIG_DIR/dev_hdd0/game" -maxdepth 2 -name PARAM.SFO -newer "$marker" 2>/dev/null)" ]]; then
            echo "Instalado: ${pkg##*/}"
        else
            echo "RPCS3 no instalo ${pkg##*/} (codigo $code); instalalo desde la GUI (File > Install Packages/Raps/Edats)." >&2
        fi
    done
}

fetch_rb3dx() {
    local zip="$DEST/RB3DX-PS3.zip" out="$DEST/RB3DX-PS3" free_mb
    local -a pkgs

    mkdir -p "$DEST"
    free_mb="$(df -Pm "$DEST" | awk 'NR == 2 {print $4}')"
    if [[ -n "$free_mb" ]] && (( free_mb < MIN_FREE_MB )); then
        echo "Espacio insuficiente en $DEST: ${free_mb} MiB libres, hacen falta ${MIN_FREE_MB} MiB." >&2
        return 1
    fi

    download_file "$RB3DX_URL" "$zip"

    if ! unzip -tq "$zip" >/dev/null; then
        rm -f "$zip"
        echo "El zip descargado esta danado; se borro. Vuelve a intentarlo." >&2
        return 1
    fi

    rm -rf "$out"
    mkdir -p "$out"
    unzip -q -o "$zip" -d "$out"

    mapfile -t pkgs < <(find "$out" -type f -iname '*.pkg' | sort)
    if [[ ${#pkgs[@]} -eq 0 ]]; then
        echo "El zip no trae ningun .pkg; revisa el contenido en $out" >&2
        return 1
    fi

    echo ""
    echo "Rock Band 3 Deluxe quedo listo en $out:"
    printf '  %s\n' "${pkgs[@]##*/}"
    install_packages "${pkgs[@]}"
}

# Carpetas PS3_GAME de Rock Band 3 (juego en formato carpeta) conocidas por RPCS3.
find_game_folders() {
    local sfo dir

    while IFS= read -r sfo; do
        dir="$(dirname "$sfo")"
        [[ "${dir##*/}" == "PS3_GAME" ]] || continue
        grep -aqi -- "$GAME_MATCH" "$sfo" 2>/dev/null && echo "$dir"
    done < <(find "$GAMES_DIR" "$CONFIG_DIR/dev_hdd0/disc" -maxdepth 4 -name PARAM.SFO 2>/dev/null | sort)
    return 0
}

extract_archive() {
    local archive="$1" dest="$2"

    if command -v bsdtar >/dev/null 2>&1; then
        bsdtar -xf "$archive" -C "$dest"
    elif command -v 7z >/dev/null 2>&1; then
        7z x -y -o"$dest" "$archive" >/dev/null
    else
        echo "Hace falta bsdtar (libarchive) o 7z para descomprimir el parche." >&2
        return 1
    fi
}

# Parche contra el teletransporte de guitarra/pelo/sombrero (RPCS3). Reemplaza
# archivos dentro de PS3_GAME, asi que solo aplica al juego en carpeta: un .iso
# es de solo lectura para RPCS3.
fix_teleport() {
    local archive="$DEST/rb3_ps3_guitar_glitch_fix.7z" tmp src game
    local -a games

    mapfile -t games < <(find_game_folders)
    if [[ ${#games[@]} -eq 0 ]]; then
        echo "No se encontro Rock Band 3 en formato carpeta (PS3_GAME) en $GAMES_DIR ni en dev_hdd0/disc." >&2
        echo "El parche reemplaza archivos dentro de PS3_GAME, asi que no se puede aplicar a un .iso." >&2
        echo "Extrae el ISO a una carpeta, agregala a RPCS3 y vuelve a ejecutar esta opcion." >&2
        return 1
    fi

    mkdir -p "$DEST"
    download_file "$TELEPORT_URL" "$archive"

    tmp="$(mktemp -d "$DEST/.rb3dx-teleport.XXXXXX")"
    TMP_DIRS+=("$tmp")
    extract_archive "$archive" "$tmp"

    src="$(find "$tmp" -type d -name PS3_GAME | head -n 1)"
    if [[ -z "$src" ]]; then
        echo "El parche descargado no trae la carpeta PS3_GAME." >&2
        return 1
    fi

    for game in "${games[@]}"; do
        echo "Aplicando el parche en $game (los archivos reemplazados quedan como .~N~)"
        cp -a --backup=numbered "$src/." "$game/"
    done
    echo "Parche aplicado. Si el juego se vuelve inestable activa High Memory Mode (guia de MiloHax)."
}

case "${1:-}" in
    "")
        fetch_rb3dx
        ;;
    --teleport-fix)
        fix_teleport
        ;;
    *)
        echo "Uso: install-rb3dx [--teleport-fix]" >&2
        exit 2
        ;;
esac
TEMPLATE

# Menu de mantenimiento: el comun de los kioscos mas la opcion de abrir la GUI
# de RPCS3 (configuracion, firmware, juegos y controles) y las de RB3DX.
RPCS3_MENU_TEMPLATE="$(kiosk_menu_script "RPCS3" "Volver al juego" "Actualizar RPCS3" /usr/local/bin/update-rpcs3 \
    --setup 'GUI_FLAG="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/rpcs3-open-gui"' \
    --ip-extra '    echo "Juegos por red: \\\\$(show_hostname)\RPCS3-Games"' \
    --extra-label "Abrir RPCS3 (configuracion, firmware, juegos y controles)" \
    --extra-code '            # El wrapper ve este archivo al salir del menu y abre la GUI de RPCS3.
            touch "$GUI_FLAG"
            exit 0' \
    --extra-label "Descargar Rock Band 3 Deluxe (PS3) e instalarlo en RPCS3" \
    --extra-code '            clear
            if [[ -x /usr/local/bin/install-rb3dx ]]; then
                /usr/local/bin/install-rb3dx || echo "La descarga o instalacion de RB3DX no termino."
            else
                echo "No se encontro /usr/local/bin/install-rb3dx."
            fi
            pause_menu' \
    --extra-label "Aplicar parche contra el teletransporte de RB3 (solo juego en carpeta)" \
    --extra-code '            clear
            if [[ -x /usr/local/bin/install-rb3dx ]]; then
                /usr/local/bin/install-rb3dx --teleport-fix || echo "El parche no se aplico."
            else
                echo "No se encontro /usr/local/bin/install-rb3dx."
            fi
            pause_menu')"

read -r -d '' RPCS3_PROFILE_FIX_TEMPLATE <<'TEMPLATE' || true
#!/usr/bin/env python3
"""Adapta un zip de perfil de RB3DX (MiloHax) a Linux. Uso: fixprofile.py ZIP [--mics] [--audio-buffer=MS] [--overlay] [--resolution-scale=N]

- Quita la carpeta del perfil y el prefijo config/ (ruta de Windows): el zip
  queda relativo a ~/.config/rpcs3 (custom_configs/..., dev_hdd0/...).
- Shader Mode: el valor del perfil ya no es valido en RPCS3; se usa el
  vigente, Async Recompiler with Shader Interpreter.
- Audio Renderer XAudio2 (solo Windows) pasa a Cubeb.
- Con --resolution-scale=N: Resolution Scale en % (100 = nativa).
- Con --overlay: activa el overlay de rendimiento (FPS y grafica de frametime).
- Con --audio-buffer=MS: Desired Audio Buffer Duration (latencia del buffer de
  audio en ms).
- Con --mics: Microphone Type Standard y las tres fuentes por jugador (Mic_P1,
  Mic_P2, Mic_P3) que crea el wrapper con los microfonos USB conectados.
"""
import os
import re
import sys
import zipfile

src = sys.argv[1]
mics = "--mics" in sys.argv[2:]
overlay = "--overlay" in sys.argv[2:]
scale = next((a.split("=", 1)[1] for a in sys.argv[2:] if a.startswith("--resolution-scale=")), "")
buffer_ms = next((a.split("=", 1)[1] for a in sys.argv[2:] if a.startswith("--audio-buffer=")), "")
tmp = src + ".new"

with zipfile.ZipFile(src) as zin, zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as zout:
    for info in zin.infolist():
        if info.is_dir():
            continue
        parts = info.filename.split("/", 1)
        name = parts[1] if len(parts) == 2 else info.filename
        if name.startswith("config/"):
            name = name[len("config/"):]
        data = zin.read(info)
        if name.endswith(".yml"):
            text = data.decode("utf-8")
            text = re.sub(r"^(\s*Shader Mode:)[^\r\n]*", r"\1 Async Recompiler with Shader Interpreter", text, flags=re.M)
            text = re.sub(r"^(\s*Renderer:) XAudio2", r"\1 Cubeb", text, flags=re.M)
            if buffer_ms.isdigit():
                text = re.sub(r"^(\s*Desired Audio Buffer Duration:)[^\r\n]*", r"\1 " + buffer_ms, text, flags=re.M)
            if scale.isdigit():
                text = re.sub(r"^(\s*Resolution Scale:)[^\r\n]*", r"\1 " + scale, text, flags=re.M)
            if overlay:
                text = re.sub(
                    r"(^  Performance Overlay:\r?\n    Enabled:)[^\r\n]*(\r?\n    Enable Framerate Graph:)[^\r\n]*(\r?\n    Enable Frametime Graph:)[^\r\n]*",
                    r"\1 true\2 true\3 true", text, flags=re.M)
            if mics:
                text = re.sub(r"^(\s*Microphone Type:)[^\r\n]*", r"\1 Standard", text, flags=re.M)
                text = re.sub(r"^(\s*Microphone Devices:)[^\r\n]*", r'\1 "Mic_P1@@@Mic_P2@@@Mic_P3@@@@@@"', text, flags=re.M)
            data = text.encode("utf-8")
        zout.writestr(name, data)

os.replace(tmp, src)
TEMPLATE

read -r -d '' RPCS3_PADS_TEMPLATE <<'TEMPLATE' || true
#!/usr/bin/env python3
"""Asigna los controles conectados a los jugadores 1 y 2 de RPCS3 (handler SDL).

RPCS3 guarda en input_configs/global/Default.yml un dispositivo por jugador, por
nombre ("Xbox Series X Controller 1"), y no tiene una opcion de "el primero que
se conecte". Este script le pregunta a SDL (la libreria que trae RPCS3) que
controles hay y en que orden se detectaron, y reescribe solo el handler y el
dispositivo de los jugadores 1 y 2:

  - 1 control:   jugador 1 = ese control, jugador 2 = nada.
  - 2 controles: jugador 1 = el primero detectado, jugador 2 = el segundo.
  - Sin controles: no toca el archivo.

El jugador 2 usa el mismo mapeo de botones que el 1. Lo ejecuta el wrapper antes
de cada arranque del juego; un control conectado despues no se asigna hasta el
siguiente arranque.

Uso: rpcs3-pads.py [--dry-run] [--config RUTA] [--sdl RUTA]
"""
import ctypes
import os
import re
import sys

DEFAULT_CONFIG = os.path.expanduser("~/.config/rpcs3/input_configs/global/Default.yml")
DEFAULT_SDL = "/opt/RPCS3/usr/lib/libSDL3.so.0"
SDL_INIT_JOYSTICK, SDL_INIT_GAMEPAD = 0x00000200, 0x00002000
# Los instrumentos (guitarras, baterias...) aparecen en SDL como controles genericos
# y se quedarian con el jugador 1. Se descartan por nombre; RPCS3_PAD_EXCLUDE (una
# expresion regular, sin distinguir mayusculas) sustituye esta lista.
DEFAULT_EXCLUDE = r"Santroller|Guitar|Drum|Keytar|Rock ?Band|Harmonix|Mustang|Stratocaster"


def is_instrument(name):
    return re.search(os.environ.get("RPCS3_PAD_EXCLUDE") or DEFAULT_EXCLUDE, name, re.I) is not None


def list_gamepads(sdl_path):
    """Nombres SDL de los controles, en el orden en que SDL los detecto."""
    sdl = ctypes.CDLL(sdl_path)
    sdl.SDL_Init.argtypes = [ctypes.c_uint32]
    sdl.SDL_Init.restype = ctypes.c_bool
    sdl.SDL_GetGamepads.argtypes = [ctypes.POINTER(ctypes.c_int)]
    sdl.SDL_GetGamepads.restype = ctypes.POINTER(ctypes.c_uint32)
    sdl.SDL_GetGamepadNameForID.argtypes = [ctypes.c_uint32]
    sdl.SDL_GetGamepadNameForID.restype = ctypes.c_char_p
    if not sdl.SDL_Init(SDL_INIT_JOYSTICK | SDL_INIT_GAMEPAD):
        return []
    count = ctypes.c_int(0)
    ids = sdl.SDL_GetGamepads(ctypes.byref(count))
    pads = []
    for i in range(count.value):
        raw = sdl.SDL_GetGamepadNameForID(ids[i])
        pads.append((ids[i], raw.decode("utf-8", "replace") if raw else ""))
    sdl.SDL_Quit()
    return [name for _, name in sorted(pads) if name and not is_instrument(name)]


def rpcs3_names(sdl_names):
    """Nombre con el que RPCS3 identifica cada control: el de SDL mas un numero
    por cada repeticion del mismo nombre ("Xbox 360 Controller 1", "... 2")."""
    seen = {}
    out = []
    for name in sdl_names:
        seen[name] = seen.get(name, 0) + 1
        out.append("%s %d" % (name, seen[name]))
    return out


def split_players(lines):
    """(lineas previas, {n: lineas del bloque 'Player n Input:'})."""
    starts = [i for i, l in enumerate(lines) if l.startswith("Player ") and l.rstrip().endswith("Input:")]
    blocks = {}
    for k, s in enumerate(starts):
        e = starts[k + 1] if k + 1 < len(starts) else len(lines)
        blocks[int(lines[s].split()[1])] = lines[s:e]
    return (lines[: starts[0]] if starts else lines), blocks


def set_device(block, handler, device):
    out = []
    for line in block:
        if line.startswith("  Handler:"):
            line = "  Handler: %s\n" % handler
        elif line.startswith("  Device:"):
            line = "  Device: %s\n" % device
        out.append(line)
    return out


def apply_assignment(text, names):
    """Devuelve el yml con los jugadores 1 y 2 asignados a `names`."""
    if not names:
        return text
    lines = text.splitlines(True)
    head, blocks = split_players(lines)
    if 1 not in blocks or 3 not in blocks:
        return text

    p1 = set_device(blocks[1], "SDL", names[0])
    if len(names) >= 2:
        # el jugador 2 usa el mismo mapeo de botones que el 1
        p2 = ["Player 2 Input:\n"] + set_device(p1[1:], "SDL", names[1])
    else:
        # sin segundo control: bloque vacio, copiado del jugador 3 (siempre Null)
        p2 = ["Player 2 Input:\n"] + blocks[3][1:]
    blocks[1], blocks[2] = p1, p2

    result = list(head)
    for n in sorted(blocks):
        result.extend(blocks[n])
    return "".join(result)


def main(argv):
    dry = "--dry-run" in argv
    config = DEFAULT_CONFIG
    sdl_path = DEFAULT_SDL
    if "--config" in argv:
        config = argv[argv.index("--config") + 1]
    if "--sdl" in argv:
        sdl_path = argv[argv.index("--sdl") + 1]

    if not os.path.isfile(config):
        print("rpcs3-pads: no existe %s; no se asigna nada" % config)
        return 0
    try:
        names = rpcs3_names(list_gamepads(sdl_path))
    except OSError as e:
        print("rpcs3-pads: no se pudo cargar SDL (%s); no se asigna nada" % e)
        return 0
    if not names:
        print("rpcs3-pads: no hay controles (se ignoran los instrumentos); la configuracion no cambia")
        return 0

    with open(config, encoding="utf-8") as f:
        old = f.read()
    new = apply_assignment(old, names)
    second = "; jugador 2 = %s" % names[1] if len(names) > 1 else "; jugador 2 = nada"
    print("rpcs3-pads: jugador 1 = %s%s" % (names[0], second))
    if len(names) > 2:
        print("rpcs3-pads: hay %d controles; solo se asignan los dos primeros" % len(names))
    if new == old:
        print("rpcs3-pads: ya estaba asignado")
        return 0
    if dry:
        print("rpcs3-pads: (--dry-run) no se escribe %s" % config)
        return 0
    tmp = config + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(new)
    os.replace(tmp, config)
    print("rpcs3-pads: configuracion actualizada")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
TEMPLATE

read -r -d '' RPCS3_WRAPPER_BODY <<'TEMPLATE' || true
RPCS3_GAMES_DIR="__RPCS3_GAMES_DIR__"
RPCS3_GAME_PATH="__RPCS3_GAME_PATH__"
RPCS3_GAME_MATCH="__RPCS3_GAME_MATCH__"
RPCS3_EXIT_MENU="__RPCS3_EXIT_MENU__"
RPCS3_MIDI_DRUMS="__RPCS3_MIDI_DRUMS__"
RPCS3_PAD_AUTO="__RPCS3_PAD_AUTO__"
RPCS3_QT_PLATFORM="__RPCS3_QT_PLATFORM__"
RPCS3_MIC_SPLIT_MATCH="__RPCS3_MIC_SPLIT_MATCH__"
RPCS3_MIC_VOLUME="__RPCS3_MIC_VOLUME__"
RPCS3_MIC_SINGLE_MATCH="__RPCS3_MIC_SINGLE_MATCH__"
RPCS3_MIC_SINGLE_VOLUME="__RPCS3_MIC_SINGLE_VOLUME__"

RPCS3_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rpcs3"
GUI_FLAG="$XDG_RUNTIME_DIR/rpcs3-open-gui"

if [[ -n "$RPCS3_QT_PLATFORM" ]]; then
    export QT_QPA_PLATFORM="$RPCS3_QT_PLATFORM"
fi

start_audio() {
    start_kiosk_audio RPCS3
}

find_rpcs3_bin() {
    if [[ -x /opt/RPCS3/AppRun ]]; then
        echo /opt/RPCS3/AppRun
    elif [[ -x /opt/RPCS3/usr/bin/rpcs3 ]]; then
        echo /opt/RPCS3/usr/bin/rpcs3
    fi
}

# Imprime lo que hay que pasarle a rpcs3 para lanzar el juego. Si
# RPCS3_GAME_PATH esta definida se usa tal cual; si no se busca, en orden:
#   1. Un .iso en la carpeta de juegos cuyo nombre contiene RPCS3_GAME_MATCH.
#   2. Un juego en carpeta (<juego>/PS3_GAME) en la carpeta de juegos o en
#      dev_hdd0/disc (volcados agregados desde la GUI), por el titulo del
#      PARAM.SFO.
#   3. Un juego instalado en dev_hdd0/game (solo si no hay disco: un paquete
#      de actualizacion como RB3DX tambien esta ahi y no arranca solo).
find_game() {
    local iso base sfo game_dir eboot pass
    local -a roots

    if [[ -n "$RPCS3_GAME_PATH" ]]; then
        [[ -e "$RPCS3_GAME_PATH" ]] && echo "$RPCS3_GAME_PATH"
        return 0
    fi

    while IFS= read -r iso; do
        base="${iso##*/}"
        if [[ "${base,,}" == *"${RPCS3_GAME_MATCH,,}"* ]]; then
            echo "$iso"
            return 0
        fi
    done < <(find "$RPCS3_GAMES_DIR" -maxdepth 2 -type f -iname '*.iso' 2>/dev/null | sort)

    for pass in disc installed; do
        if [[ "$pass" == "disc" ]]; then
            roots=("$RPCS3_GAMES_DIR" "$RPCS3_CONFIG_DIR/dev_hdd0/disc")
        else
            roots=("$RPCS3_CONFIG_DIR/dev_hdd0/game")
        fi

        while IFS= read -r sfo; do
            if grep -aqi -- "$RPCS3_GAME_MATCH" "$sfo" 2>/dev/null; then
                game_dir="$(dirname "$sfo")"
                eboot="$game_dir/USRDIR/EBOOT.BIN"
                if [[ -f "$eboot" ]]; then
                    echo "$eboot"
                    return 0
                fi
            fi
        done < <(find "${roots[@]}" -maxdepth 4 -name PARAM.SFO 2>/dev/null)
    done

    return 0
}

# Microfonos USB para Rock Band 3 (hasta 3 cantantes). RPCS3 abre un dispositivo
# por jugador, asi que se exponen tres fuentes mono con nombre por jugador
# (Mic_P1, Mic_P2, Mic_P3), en este orden:
#   1. los microfonos individuales (RPCS3_MIC_SINGLE_MATCH, p. ej. el Logitech
#      oficial de Rock Band), cada uno un jugador;
#   2. cada adaptador estereo de dos microfonos (RPCS3_MIC_SPLIT_MATCH, p. ej. el
#      SingStar USBMIC: canal izquierdo = azul, derecho = rojo), dos jugadores.
# Tambien baja la ganancia de esos dispositivos (salen al maximo y cada microfono
# mueve la flecha del otro jugador). Se ejecuta antes de cada arranque del juego,
# asi que toma dispositivos conectados despues; solo recrea las fuentes si el
# conjunto de dispositivos cambio.
setup_mics() {
    [[ -n "$RPCS3_MIC_SPLIT_MATCH$RPCS3_MIC_SINGLE_MATCH" ]] || return 0
    command -v pactl >/dev/null 2>&1 || return 0

    local sources src mod plan_file plan i entry
    local -a entries=()

    sources="$(pactl list short sources 2>/dev/null || true)"

    if [[ -n "$RPCS3_MIC_SINGLE_MATCH" ]]; then
        while IFS= read -r src; do
            [[ -n "$src" ]] || continue
            entries+=("$src:mono")
            if [[ -n "$RPCS3_MIC_SINGLE_VOLUME" ]]; then
                pactl set-source-volume "$src" "$RPCS3_MIC_SINGLE_VOLUME" >/dev/null 2>&1 || true
            fi
        done < <(printf '%s\n' "$sources" | awk -v re="$RPCS3_MIC_SINGLE_MATCH" '$2 ~ /^alsa_input\./ && $2 ~ re && $5 == "1ch" {print $2}')
    fi

    if [[ -n "$RPCS3_MIC_SPLIT_MATCH" ]]; then
        while IFS= read -r src; do
            [[ -n "$src" ]] || continue
            entries+=("$src:front-left" "$src:front-right")
            if [[ -n "$RPCS3_MIC_VOLUME" ]]; then
                pactl set-source-volume "$src" "$RPCS3_MIC_VOLUME" >/dev/null 2>&1 || true
            fi
        done < <(printf '%s\n' "$sources" | awk -v re="$RPCS3_MIC_SPLIT_MATCH" '$2 ~ /^alsa_input\./ && $2 ~ re && $5 == "2ch" {print $2}')
    fi

    [[ ${#entries[@]} -gt 0 ]] || return 0
    entries=("${entries[@]:0:3}")

    plan="$(IFS=,; echo "${entries[*]}")"
    plan_file="${XDG_RUNTIME_DIR:-/tmp}/rpcs3-mics.plan"
    if [[ -f "$plan_file" && "$(cat "$plan_file")" == "$plan" && "$sources" == *mic_p1* ]]; then
        return 0
    fi

    echo "run-rpcs3: asignando microfonos: $plan" >&2
    while read -r mod; do
        [[ -n "$mod" ]] && pactl unload-module "$mod" >/dev/null 2>&1 || true
    done < <(pactl list short modules 2>/dev/null | awk '/module-remap-source/ && /source_name=mic_p/ {print $1}')

    i=0
    for entry in "${entries[@]}"; do
        i=$((i + 1))
        pactl load-module module-remap-source "master=${entry%:*}" "source_name=mic_p$i" channels=1 \
            "master_channel_map=${entry##*:}" channel_map=mono \
            "source_properties=device.description=Mic_P$i" >/dev/null 2>&1 || true
    done

    printf '%s\n' "$plan" > "$plan_file"
}

# Controles: asigna los conectados a los jugadores 1 y 2 de RPCS3 antes de cada
# arranque. RPCS3 guarda un dispositivo por jugador, por nombre, sin "el primero
# que se conecte"; el script le pregunta a SDL que hay y en que orden. Un control
# conectado despues de arrancar no se asigna hasta el siguiente arranque.
setup_pads() {
    local script=/usr/local/bin/rpcs3-pads.py

    [[ "$RPCS3_PAD_AUTO" == "true" ]] || return 0
    [[ -f "$script" ]] && command -v python3 >/dev/null 2>&1 || return 0

    SDL_VIDEODRIVER=dummy python3 "$script" 2>&1 | sed -u 's/^/[pads] /' >&2 || true
}


# Bateria electronica MIDI por USB (RPCS3 emula la bateria de Rock Band 3 a partir
# de ella). RPCS3 guarda el dispositivo como "Drums" + nombre del puerto ALSA,
# que lleva el numero de cliente ("Alesis Nitro:Alesis Nitro MIDI 1 32:0"), y ese
# numero cambia segun el orden en que se enumera el USB. Antes de cada arranque se
# busca el primer cliente MIDI de una tarjeta de sonido (los virtuales como
# "Midi Through" no tienen tarjeta) y se escribe su nombre actual en la
# configuracion del juego. Sin dispositivo MIDI no toca nada.
setup_midi_drums() {
    [[ "$RPCS3_MIDI_DRUMS" == "true" ]] || return 0
    command -v aconnect >/dev/null 2>&1 || return 0

    local cfg="$RPCS3_CONFIG_DIR/custom_configs/config_BLUS30463.yml"
    local re_client="^client ([0-9]+): '(.*)' \[type=kernel,card="
    local re_other="^client "
    local re_port="^[[:space:]]+([0-9]+) '(.*)'"
    local sep new_line tmp line client="" cname="" pname name=""

    [[ -f "$cfg" ]] || return 0

    while IFS= read -r line; do
        if [[ "$line" =~ $re_client ]]; then
            client="${BASH_REMATCH[1]}"
            cname="${BASH_REMATCH[2]}"
        elif [[ "$line" =~ $re_other ]]; then
            client=""
        elif [[ -n "$client" && "$line" =~ $re_port ]]; then
            pname="${BASH_REMATCH[2]}"
            pname="${pname%"${pname##*[! ]}"}"
            name="$cname:$pname $client:${BASH_REMATCH[1]}"
            break
        fi
    done < <(aconnect -l 2>/dev/null)

    [[ -n "$name" ]] || return 0

    sep=$'\xc3\x9f\xc3\x9f\xc3\x9f'
    new_line="  Emulated Midi devices: Drums${sep}${name}@@@Keyboard${sep}@@@Keyboard${sep}@@@"
    if grep -qxF -- "$new_line" "$cfg" 2>/dev/null; then
        return 0
    fi

    echo "run-rpcs3: bateria MIDI detectada: $name" >&2
    tmp="$cfg.tmp.$$"
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" == "  Emulated Midi devices:"* ]]; then
            printf '%s\n' "$new_line"
        else
            printf '%s\n' "$line"
        fi
    done < "$cfg" > "$tmp" && mv "$tmp" "$cfg"
}

start_kiosk_exit_hotkey AppRun.wrapped rpcs3
start_audio

while true; do
    setup_mics
    RPCS3_BIN="$(find_rpcs3_bin)"
    open_gui=false

    if [[ -z "$RPCS3_BIN" ]]; then
        echo "No se encontro RPCS3 en /opt/RPCS3; abriendo menu de mantenimiento." >&2
    else
        GAME="$(find_game)"
        setup_midi_drums
        setup_pads

        if [[ -f "$GUI_FLAG" ]]; then
            rm -f "$GUI_FLAG"
            open_gui=true
        elif [[ -z "$GAME" ]]; then
            echo "run-rpcs3: no se encontro el juego (\"$RPCS3_GAME_MATCH\"); abriendo la GUI de RPCS3 para configurarlo." >&2
            open_gui=true
        fi

        if [[ "$open_gui" == "true" ]]; then
            echo "Iniciando RPCS3 (GUI): $RPCS3_BIN" >&2
            run_in_cage "$RPCS3_BIN" || \
                echo "Aviso: RPCS3/Cage termino con codigo $?" >&2
        else
            echo "Iniciando juego: $GAME" >&2
            run_in_cage "$RPCS3_BIN" --no-gui "$GAME" || \
                echo "Aviso: RPCS3/Cage termino con codigo $?" >&2
        fi
    fi

    case "${RPCS3_EXIT_MENU,,}" in
        restart|relaunch|volver|rpcs3)
            echo "run-rpcs3: relanzando automaticamente" >&2
            sleep 1
            continue
            ;;
        never|off|false|no)
            echo "run-rpcs3: menu deshabilitado; saliendo" >&2
            exit 0
            ;;
    esac

    echo "run-rpcs3: abriendo menu de mantenimiento" >&2
    /usr/bin/cage -- /usr/bin/foot -o mouse.hide-when-typing=yes /usr/local/bin/kiosk-menu.sh || \
        echo "Aviso: menu de mantenimiento termino con codigo $?" >&2
done
TEMPLATE

# El prologo (entorno, DBus, PipeWire) es comun a los tres kioscos.
RPCS3_WRAPPER_TEMPLATE="$(kiosk_wrapper_prelude run-rpcs3 __RPCS3_HOME__ false __RPCS3_AUDIO_VOLUME__ __RPCS3_PIPEWIRE_QUANTUM__ __CURSOR_HIDE_SECONDS__)"
RPCS3_WRAPPER_TEMPLATE+=$'\n\n'"$RPCS3_WRAPPER_BODY"

install_rpcs3_update_script() {
    log "Instalando updater /usr/local/bin/update-rpcs3"

    mkdir -p /mnt/usr/local/bin
    rpcs3_render "$RPCS3_UPDATE_TEMPLATE" \
        "RPCS3_URL=$RPCS3_URL" \
        "RPCS3_API_URL=$RPCS3_API_URL" \
        "RPCS3_ASSET_REGEX=$RPCS3_ASSET_REGEX" \
        "OWNER=$KIOSK_USER" > /mnt/usr/local/bin/update-rpcs3
    chmod +x /mnt/usr/local/bin/update-rpcs3
}

# Instala /usr/local/bin/install-rb3dx, que usa la opcion de RB3DX del menu de
# mantenimiento (descarga, descomprime e instala Rock Band 3 Deluxe).
install_rb3dx_script() {
    log "Instalando /usr/local/bin/install-rb3dx"

    mkdir -p /mnt/usr/local/bin
    rpcs3_render "$RB3DX_INSTALL_TEMPLATE" \
        "RB3DX_URL=$RB3DX_URL" \
        "RB3DX_TELEPORT_FIX_URL=$RB3DX_TELEPORT_FIX_URL" \
        "RPCS3_GAMES_DIR=$RPCS3_GAMES_DIR" \
        "RPCS3_GAME_MATCH=$RPCS3_GAME_MATCH" > /mnt/usr/local/bin/install-rb3dx
    chmod 755 /mnt/usr/local/bin/install-rb3dx
}

# Instala el script que asigna los controles conectados a los jugadores 1 y 2
# (rpcs3-pads.py); lo ejecuta el wrapper antes de cada arranque. Solo tiene
# sentido con la configuracion de entrada SDL (RPCS3_PAD_CONFIG=true).
install_rpcs3_pads_script() {
    if [[ "${RPCS3_PAD_AUTO:-true}" != "true" || "${RPCS3_PAD_CONFIG:-true}" != "true" ]]; then
        log "Asignacion automatica de controles omitida (RPCS3_PAD_AUTO / RPCS3_PAD_CONFIG)"
        return 0
    fi

    log "Instalando la asignacion automatica de controles (jugadores 1 y 2)"
    mkdir -p /mnt/usr/local/bin
    printf '%s
' "$RPCS3_PADS_TEMPLATE" > /mnt/usr/local/bin/rpcs3-pads.py
    chmod 755 /mnt/usr/local/bin/rpcs3-pads.py
}

# Aplica el perfil de configuracion de RB3DX elegido (RB3DX_CONFIG_PROFILE:
# recommended, minimum o potato; "none" no aplica ninguno). Los zips ya vienen
# adaptados a Linux (download_rb3dx_config_profiles) con rutas relativas a
# ~/.config/rpcs3, asi que basta descomprimir: trae la configuracion propia del
# juego (custom_configs) con Debug Console Mode, que RB3DX necesita, y
# dx_high_memory.dta. Los otros perfiles quedan como zips en el home.
apply_rb3dx_config_profile() {
    local profile="${RB3DX_CONFIG_PROFILE:-none}"
    local zip="/home/$KIOSK_USER/RB3DX-config-${profile,,}.zip"

    case "${profile,,}" in
        none|"")
            log "Perfil de configuracion de RB3DX omitido (los zips quedan en /home/$KIOSK_USER)"
            return 0
            ;;
        recommended|minimum|potato)
            profile="${profile,,}"
            ;;
        *)
            warn "RB3DX_CONFIG_PROFILE invalido: $profile; no se aplica ningun perfil."
            return 0
            ;;
    esac

    if [[ ! -s "/mnt$zip" ]]; then
        warn "No se descargo el perfil $profile; aplicalo despues: https://guides.milohax.org/en/rb3pc/intro/quickconfig/"
        return 0
    fi

    log "Aplicando el perfil de configuracion de RB3DX: $profile"
    mkdir -p "/mnt/home/$KIOSK_USER/.config/rpcs3"
    run_quiet arch-chroot /mnt unzip -q -o "$zip" -d "/home/$KIOSK_USER/.config/rpcs3" || true
    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "/home/$KIOSK_USER/.config"

    if [[ ! -f "/mnt/home/$KIOSK_USER/.config/rpcs3/custom_configs/config_BLUS30463.yml" ]]; then
        warn "El perfil $profile no quedo aplicado (falta custom_configs/config_BLUS30463.yml); aplicalo con: unzip -o ~/RB3DX-config-$profile.zip -d ~/.config/rpcs3"
    fi
}

# Nota MIDI -> pieza de la bateria cuando el kit las manda distintas a lo que
# espera RPCS3 (RPCS3_MIDI_NOTE_OVERRIDE, p. ej. "49=Ride,51=Crash" si el crash y
# el ride llegan invertidos). Vive en rb3drums.yml, que RPCS3 crea con estos
# valores por defecto; se escribe completo para que el cambio valga desde el
# primer arranque. Sin valor no se toca el archivo.
install_rpcs3_midi_config() {
    local override="${RPCS3_MIDI_NOTE_OVERRIDE:-}"
    local dir="/mnt/home/$KIOSK_USER/.config/rpcs3"

    [[ -n "$override" ]] || return 0

    log "Configurando la bateria MIDI de RB3 (override de notas: $override)"
    mkdir -p "$dir"

    cat > "$dir/rb3drums.yml" << EOF_CONF
Pulse width ms: 30
Minimum velocity: 10
Combo window in milliseconds: 2000
Stagger cymbal hits: true
Midi id to note override: "$override"
Combo Start: HihatPedal,HihatPedal,HihatPedal,Snare
Combo Select: HihatPedal,HihatPedal,HihatPedal,SnareRim
Combo Toggle Hold Kick: HihatPedal,HihatPedal,HihatPedal,Kick
Midi CC status: 176
Midi CC control number: 4
Midi CC threshold: 64
Midi CC invert threshold: false
EOF_CONF

    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "/home/$KIOSK_USER/.config"
}

# Oculta el cursor quieto con el ajuste propio de RPCS3. Qt puede abrir la ventana
# del juego en Wayland nativo, donde el unclutter de run_in_cage no actua. No se
# pisa una configuracion existente de la GUI.
install_rpcs3_cursor_config() {
    local seconds="${CURSOR_HIDE_SECONDS:-3}"
    local dir="/mnt/home/$KIOSK_USER/.config/rpcs3/GuiConfigs"

    [[ "$seconds" != "0" ]] || return 0
    [[ ! -e "$dir/CurrentSettings.ini" ]] || return 0

    log "Configurando RPCS3 para ocultar el cursor tras $seconds s sin moverse"
    mkdir -p "$dir"
    printf '[GSFrame]\nhideMouseOnIdle=true\nhideMouseOnIdleTime=%s\n' "$((seconds * 1000))" \
        > "$dir/CurrentSettings.ini"
    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "/home/$KIOSK_USER/.config"
}

# Configuracion de entrada por defecto: jugador 1 = control con el handler SDL.
# Sin este archivo RPCS3 asigna el teclado al jugador 1 y un control no navega
# por los menus (imprescindible con un e-kit, que no navega). La plantilla es el
# Default.yml que RPCS3 guarda desde Pad Settings con un control Xbox Series;
# SDL identifica el dispositivo por nombre mas un numero ("Xbox Series X
# Controller 1"), asi que RPCS3_PAD_DEVICE permite cambiarlo. No se pisa una
# configuracion existente.
install_rpcs3_input_config() {
    if [[ "${RPCS3_PAD_CONFIG:-true}" != "true" ]]; then
        log "Configuracion de control omitida (RPCS3_PAD_CONFIG=false)"
        return 0
    fi

    local template="${SCRIPT_DIR:-.}/assets/rpcs3-input-Default.yml"
    local dir="/mnt/home/$KIOSK_USER/.config/rpcs3/input_configs"
    local device="${RPCS3_PAD_DEVICE:-Xbox Series X Controller 1}"
    local line

    if [[ ! -f "$template" ]]; then
        warn "No se encontro $template; el jugador 1 queda con el teclado hasta configurarlo en RPCS3."
        return 0
    fi

    if [[ -e "$dir/global/Default.yml" ]]; then
        log "Ya existe la configuracion de entrada de RPCS3; no se sobreescribe"
        return 0
    fi

    log "Configurando el control del jugador 1 en RPCS3 (SDL: $device)"
    mkdir -p "$dir/global"

    # Se sustituye solo el dispositivo del jugador 1, sin interpretar caracteres
    # especiales del nombre (sed los trataria como patron).
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" == "  Device: Xbox Series X Controller 1" ]]; then
            printf '  Device: %s\n' "$device"
        else
            printf '%s\n' "$line"
        fi
    done < "$template" > "$dir/global/Default.yml"

    printf 'Active Configurations:\n  global: Default\n' > "$dir/active_input_configurations.yml"
    run_quiet arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "/home/$KIOSK_USER/.config"
}

install_rpcs3_cage_wrapper() {
    log "Creando menu de mantenimiento y wrapper /usr/local/bin/run-rpcs3.sh"

    # La asignacion automatica de controles solo aplica con la entrada SDL instalada.
    local pad_auto=false
    if [[ "${RPCS3_PAD_AUTO:-true}" == "true" && "${RPCS3_PAD_CONFIG:-true}" == "true" ]]; then
        pad_auto=true
    fi

    mkdir -p /mnt/usr/local/bin

    printf '%s\n' "$RPCS3_MENU_TEMPLATE" > /mnt/usr/local/bin/kiosk-menu.sh
    chmod +x /mnt/usr/local/bin/kiosk-menu.sh

    rpcs3_render "$RPCS3_WRAPPER_TEMPLATE" \
        "RPCS3_GAMES_DIR=$RPCS3_GAMES_DIR" \
        "RPCS3_GAME_PATH=${RPCS3_GAME_PATH:-}" \
        "RPCS3_GAME_MATCH=$RPCS3_GAME_MATCH" \
        "RPCS3_EXIT_MENU=${RPCS3_EXIT_MENU:-always}" \
        "RPCS3_MIDI_DRUMS=${RPCS3_MIDI_DRUMS:-}" \
        "RPCS3_PAD_AUTO=$pad_auto" \
        "RPCS3_QT_PLATFORM=${RPCS3_QT_PLATFORM:-}" \
        "RPCS3_AUDIO_VOLUME=${RPCS3_AUDIO_VOLUME:-}" \
        "RPCS3_PIPEWIRE_QUANTUM=${RPCS3_PIPEWIRE_QUANTUM:-}" \
        "CURSOR_HIDE_SECONDS=${CURSOR_HIDE_SECONDS:-3}" \
        "RPCS3_MIC_SPLIT_MATCH=${RPCS3_MIC_SPLIT_MATCH:-}" \
        "RPCS3_MIC_VOLUME=${RPCS3_MIC_VOLUME:-}" \
        "RPCS3_MIC_SINGLE_MATCH=${RPCS3_MIC_SINGLE_MATCH:-}" \
        "RPCS3_MIC_SINGLE_VOLUME=${RPCS3_MIC_SINGLE_VOLUME:-}" \
        "RPCS3_HOME=/home/$KIOSK_USER" > /mnt/usr/local/bin/run-rpcs3.sh
    chmod +x /mnt/usr/local/bin/run-rpcs3.sh
}

install_rpcs3_cage_service() {
    # RPCS3 pide fijar RLIMIT_MEMLOCK a 2 GiB; no depender de pam_limits.
    install_cage_service "RPCS3" /usr/local/bin/run-rpcs3.sh "LimitMEMLOCK=infinity"
}
