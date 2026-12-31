#!/bin/bash

if ! declare -F run_quiet >/dev/null; then
    run_quiet() { "$@"; }
fi

RB3_RECOMP_LIB_DIR="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"

# Menu, prologo del wrapper y servicio comunes a los kioscos Cage.
if ! declare -F kiosk_wrapper_prelude >/dev/null; then
    source "${BASH_SOURCE[0]%/*}/kiosk_runtime.sh"
fi

# Rock Band 3 (Xbox 360) recompilado con ReXGlue. El kiosko no compila: recibe por
# SMB o SSH el ejecutable ya compilado en otra PC y los archivos del juego.
#
# Carpeta compartida (RB3_RECOMP_DIR, share RB3-Recomp):
#   nuevo/   ejecutable recompilado, sus .so, rb3.toml y SHA256SUMS
#   disco/   disco extraido de Rock Band 3
#   tu5/     default.xex y gen/patch_xbox* del Title Update 5 (Vanilla)
#   deluxe/  default.xex y gen/patch_xbox* de Rock Band 3 Deluxe
#   dlc/     DLC ya instalado con dlc.py
#
# Datos propios del kiosko (~/.local/share/rb3-recomp, fuera del share): la version
# activa y la anterior, las carpetas armadas de cada juego, partidas y registros.

install_rb3_recomp_dependencies() {
    log "Instalando dependencias de Rock Band 3 recompilado y reafirmando ALSA hacia PipeWire"

    ensure_pacman_download_user || return 1
    repair_chroot_ca_certificates || return 1

    # libx11/libxcb/wayland: el modulo grafico de ReXGlue no carga sin ellas.
    # python y alsa-utils (aseqdump): menus de perfiles, MIDI y microfonos.
    if ! run_quiet arch-chroot /mnt pacman -S --needed --noconfirm \
        libx11 libxcb wayland libxkbcommon alsa-plugins alsa-utils pipewire-alsa pulsemixer python; then
        log_error "Fallo al instalar dependencias de Rock Band 3 recompilado"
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

    # El juego busca la bateria y el teclado MIDI en el secuenciador de ALSA.
    mkdir -p /mnt/etc/modules-load.d
    echo snd-seq > /mnt/etc/modules-load.d/rb3-recomp-midi.conf
}

configure_rb3_recomp_dirs() {
    local dir="$RB3_RECOMP_DIR"

    log "Creando la carpeta compartida de Rock Band 3 recompilado: $dir"

    mkdir -p "/mnt${dir}"/{nuevo,disco,tu5,deluxe,dlc} \
        "/mnt/home/$KIOSK_USER/.local/share/rb3-recomp"

    if ! arch-chroot /mnt chown -R "$KIOSK_USER:$KIOSK_USER" "$dir" "/home/$KIOSK_USER"; then
        log_error "Fallo al asignar permisos de $dir"
        return 1
    fi
}

# Lo que se copia en este share se ejecuta en el kiosko: por eso pide el usuario y
# la clave (SAMBA_GUEST=false) salvo que la configuracion diga lo contrario.
configure_rb3_recomp_samba_share() {
    log "Configurando Samba para recibir el juego recompilado"

    if [[ "${SAMBA_GUEST:-false}" != "false" ]]; then
        warn "SAMBA_GUEST=true: cualquiera en tu red podria cambiar el programa que ejecuta el kiosko."
    fi

    mkdir -p /mnt/etc/samba /mnt/var/log/samba
    SAMBA_GUEST="${SAMBA_GUEST:-false}" write_samba_share "RB3 Recomp Kiosk" "RB3-Recomp" "$RB3_RECOMP_DIR"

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

# Comando rb3-recomp: lo usan el wrapper, el menu y quien copie por SSH.
read -r -d '' RB3_RECOMP_TOOL_TEMPLATE <<'TEMPLATE' || true
#!/usr/bin/env bash
# Administra Rock Band 3 recompilado en el kiosko.
# Uso: rb3-recomp <orden>
#   estado              que esta listo y que falta
#   activar [--forzar]  valida lo copiado en nuevo/ y lo deja como version activa
#   revertir            vuelve a la version anterior
#   preparar <version>  arma la carpeta del juego (vanilla o deluxe)
#   version [version]   muestra o cambia la version que se abre al arrancar
#   resolucion [valor]  muestra o cambia la resolucion: 720p, 1440p o 4k
#   suavizado [valor]   muestra o cambia el suavizado de bordes: ninguno, fxaa o fxaa-alto
#   fsr [si|no]         muestra o cambia el escalado FSR 1.0 (si el programa lo incluye)
#   idioma [valor]      muestra o cambia el idioma del juego: ingles, espanol, frances,
#                       aleman o italiano
#   jugadores           menu de jugadores y perfiles
#   midi               menu de bateria y teclado MIDI
#   microfonos          menu de microfonos
#   opciones            menu de volumen y teclado de la PC
#   jugar <version>     abre el juego
#   listo <version>     termina con 0 si esa version se puede jugar
#   esperar             pantalla que muestra lo que falta hasta que se pueda jugar
set -euo pipefail

COMPARTIDA="${RB3_RECOMP_DIR:-__RB3_RECOMP_DIR__}"
DATOS="${RB3_RECOMP_DATA:-__RB3_RECOMP_DATA__}"
VERSION_INICIAL="__RB3_RECOMP_VERSION__"
# Segundos sin cambios para dar por terminada una copia.
REPOSO="${RB3_RECOMP_REPOSO:-20}"
AJUSTES="${RB3_RECOMP_AJUSTES:-/usr/local/bin/rb3-recomp-ajustes}"
BANDERA_MENU="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/rb3-recomp-menu"

APP="$DATOS/app"
ANTERIOR="$DATOS/app.anterior"
ENTRANTE="$DATOS/app.entrante"

aviso() { echo "rb3-recomp: $*" >&2; }

validar_version() {
    case "${1:-}" in
        vanilla|deluxe) return 0 ;;
    esac
    aviso "version invalida: '${1:-}'. Usa vanilla o deluxe."
    return 2
}

# Un corte de luz a mitad del cambio puede dejar solo la version anterior.
recuperar() {
    if [[ ! -d "$APP" && -d "$ANTERIOR" ]]; then
        mv "$ANTERIOR" "$APP"
        aviso "se recupero la version anterior"
    fi
}

# Huella de una o mas carpetas: cambia si cambia un nombre, un tamano o una fecha.
firma() {
    find "$@" -type f -printf '%p %s %T@\n' 2>/dev/null | LC_ALL=C sort | sha256sum | cut -d' ' -f1
}

# Verdadero si algo se escribio en los ultimos REPOSO segundos (copia en curso).
copiando() {
    [[ -n "$(find "$@" -type f -newermt "-$REPOSO seconds" ! -newermt now -print -quit 2>/dev/null)" ]]
}

juego_abierto() {
    local exe
    for exe in /proc/[0-9]*/exe; do
        [[ "$(readlink "$exe" 2>/dev/null || true)" == "$DATOS"/app*/rb3* ]] && return 0
    done
    return 1
}

# --- Ejecutable --------------------------------------------------------------

# Comprueba una copia completa del programa. $1: carpeta.
validar_programa() {
    local dir="$1" archivo faltan

    if ! (cd "$dir" && sha256sum --check --strict --quiet SHA256SUMS) >&2; then
        aviso "los archivos no coinciden con SHA256SUMS; la copia esta incompleta o danada"
        return 1
    fi

    for archivo in rb3 rb3.toml; do
        if ! grep -qE "^[0-9a-f]{64} [ *](\./)?${archivo//./\\.}\$" "$dir/SHA256SUMS"; then
            aviso "SHA256SUMS no incluye $archivo"
            return 1
        fi
    done

    if [[ "$(head -c 4 "$dir/rb3" | od -An -tx1 | tr -d ' \n')" != "7f454c46" ]]; then
        aviso "rb3 no es un ejecutable de Linux"
        return 1
    fi

    chmod +x "$dir/rb3"
    faltan="$(for archivo in "$dir/rb3" "$dir"/*.so*; do
        [[ -f "$archivo" ]] && ldd "$archivo" 2>/dev/null
    done | awk '/not found/ {print $1}' | sort -u | tr '\n' ' ' || true)"
    if [[ -n "$faltan" ]]; then
        aviso "faltan bibliotecas del sistema: $faltan"
        return 1
    fi
}

# Codigos: 0 activada, 1 error, 3 nada que hacer.
activar() {
    local forzar="${1:-}" origen="$COMPARTIDA/nuevo" huella

    if [[ ! -f "$origen/SHA256SUMS" ]]; then
        [[ "$forzar" == "--forzar" ]] && aviso "no hay una version completa en nuevo/ (falta SHA256SUMS)"
        return 3
    fi

    # Sin cmp: viene en diffutils, que no forma parte de la instalacion.
    if [[ -f "$APP/SHA256SUMS" && "$(< "$origen/SHA256SUMS")" == "$(< "$APP/SHA256SUMS")" ]]; then
        if [[ "$forzar" == "--forzar" ]]; then
            aviso "esa version ya esta activa"
            return 0
        fi
        return 3
    fi

    if copiando "$origen"; then
        aviso "la copia en nuevo/ sigue en curso"
        return 3
    fi

    # Una version que fallo o que se revirtio no se reintenta sola.
    huella="$(firma "$origen")"
    if [[ "$forzar" != "--forzar" && "$(cat "$DATOS/descartada" 2>/dev/null || true)" == "$huella" ]]; then
        return 3
    fi

    if juego_abierto; then
        aviso "el juego esta abierto; la version nueva se activa al cerrarlo"
        return 3
    fi

    # Se valida la copia propia, no la del share, que puede cambiar mientras tanto.
    rm -rf "$ENTRANTE"
    mkdir -p "$ENTRANTE"
    if ! cp -rL "$origen/." "$ENTRANTE/" || ! validar_programa "$ENTRANTE"; then
        rm -rf "$ENTRANTE"
        echo "$huella" > "$DATOS/descartada"
        aviso "no se activo la version nueva; sigue la que ya estaba"
        return 1
    fi

    rm -rf "$ANTERIOR"
    [[ -d "$APP" ]] && mv "$APP" "$ANTERIOR"
    mv "$ENTRANTE" "$APP"
    rm -f "$DATOS/descartada"
    aviso "version nueva activada"
}

revertir() {
    if [[ ! -d "$ANTERIOR" ]]; then
        aviso "no hay una version anterior"
        return 1
    fi
    if juego_abierto; then
        aviso "cierra el juego antes de cambiar de version"
        return 1
    fi

    # Sin esto, la version que se quita se volveria a activar desde nuevo/.
    firma "$COMPARTIDA/nuevo" > "$DATOS/descartada"
    rm -rf "$ENTRANTE"
    mv "$APP" "$ENTRANTE"
    mv "$ANTERIOR" "$APP"
    mv "$ENTRANTE" "$ANTERIOR"
    aviso "se activo la version anterior"
}

# --- Archivos del juego ------------------------------------------------------

carpeta_parche() {
    if [[ "$1" == "vanilla" ]]; then echo tu5; else echo deluxe; fi
}

# Imprime una linea por cada cosa que falta para jugar la version $1.
faltantes() {
    local version="$1" parche n falta_disco=0 archivo esperado
    parche="$(carpeta_parche "$version")"

    [[ -x "$APP/rb3" ]] || echo "nuevo/: el juego recompilado"

    [[ -s "$COMPARTIDA/disco/gen/main_xbox.hdr" ]] || falta_disco=$((falta_disco + 1))
    for n in 0 1 2 3 4 5 6 7 8 9; do
        [[ -s "$COMPARTIDA/disco/gen/main_xbox_$n.ark" ]] || falta_disco=$((falta_disco + 1))
    done
    (( falta_disco == 0 )) || echo "disco/: $falta_disco de 11 archivos gen/main_xbox*"

    for archivo in default.xex gen/patch_xbox.hdr gen/patch_xbox_0.ark; do
        [[ -s "$COMPARTIDA/$parche/$archivo" ]] || echo "$parche/: $archivo"
    done

    if copiando "$COMPARTIDA/disco" "$COMPARTIDA/$parche"; then
        echo "copia en curso; espera a que termine"
        return 0
    fi

    # El programa solo acepta los default.xex con los que se compilo.
    esperado="$(awk -v v="$version" '$2 == v {print $1}' "$APP/xex.sha256" 2>/dev/null || true)"
    if [[ -n "$esperado" && -s "$COMPARTIDA/$parche/default.xex" ]] &&
        [[ "$(sha256sum "$COMPARTIDA/$parche/default.xex" | cut -d' ' -f1)" != "$esperado" ]]; then
        echo "$parche/: default.xex no es el que se uso para compilar"
    fi
}

# Arma disco + parche con enlaces duros: no duplica los archivos grandes.
preparar() {
    local version="$1" parche destino huella
    validar_version "$version" || return
    parche="$(carpeta_parche "$version")"
    destino="$DATOS/assets/$version"

    huella="$(firma "$COMPARTIDA/disco" "$COMPARTIDA/$parche")"
    [[ -d "$destino" && "$(cat "$destino.firma" 2>/dev/null || true)" == "$huella" ]] && return 0

    aviso "armando los archivos de $version"
    mkdir -p "$DATOS/assets"
    rm -rf "$destino.nuevo" "$destino.firma"
    mkdir "$destino.nuevo"
    if ! cp -al "$COMPARTIDA/disco/." "$destino.nuevo/" ||
        ! cp -alf "$COMPARTIDA/$parche/." "$destino.nuevo/"; then
        rm -rf "$destino.nuevo"
        aviso "no se pudo armar $version; $COMPARTIDA y $DATOS deben estar en la misma particion"
        return 1
    fi
    rm -rf "$destino"
    mv "$destino.nuevo" "$destino"
    echo "$huella" > "$destino.firma"
}

# --- Version elegida ---------------------------------------------------------

version_elegida() {
    local version
    version="$(cat "$DATOS/version" 2>/dev/null || true)"
    case "$version" in
        vanilla|deluxe) echo "$version" ;;
        *) echo "$VERSION_INICIAL" ;;
    esac
}

# --- Video e idioma ----------------------------------------------------------

# Imprime las opciones de ReXGlue para un ajuste y su valor; falla si no existe.
opciones_de_video() {
    case "$1:$2" in
        # El juego se dibuja a 720p por un numero entero: no hay 1080p exacto.
        resolucion:720p) printf '%s\n' --gpu.resolution_scale_x=1 --gpu.resolution_scale_y=1 ;;
        resolucion:1440p) printf '%s\n' --gpu.resolution_scale_x=2 --gpu.resolution_scale_y=2 ;;
        resolucion:4k) printf '%s\n' --gpu.resolution_scale_x=3 --gpu.resolution_scale_y=3 ;;
        suavizado:ninguno) echo --gpu.xenos.swap_post_effect=none ;;
        suavizado:fxaa) echo --gpu.xenos.swap_post_effect=fxaa ;;
        suavizado:fxaa-alto) echo --gpu.xenos.swap_post_effect=fxaa_extreme ;;
        fsr:si) echo --gpu.xenos.present_fsr=true ;;
        fsr:no) echo --gpu.xenos.present_fsr=false ;;
        # El numero es el identificador de idioma de la consola (XLanguage).
        idioma:ingles) echo --kernel.user_language=1 ;;
        idioma:aleman) echo --kernel.user_language=3 ;;
        idioma:frances) echo --kernel.user_language=4 ;;
        idioma:espanol) echo --kernel.user_language=5 ;;
        idioma:italiano) echo --kernel.user_language=6 ;;
        *) return 1 ;;
    esac
}

# Valor elegido de un ajuste. Vacio si no se eligio: entonces decide rb3.toml.
video_elegido() {
    local valor
    valor="$(cat "$DATOS/$1" 2>/dev/null || true)"
    if opciones_de_video "$1" "$valor" >/dev/null; then echo "$valor"; fi
}

# FSR depende de como se compilo el programa activo.
admite_fsr() {
    grep -q present_fsr "$APP/librexgpu-xenos-vulkan.so" 2>/dev/null
}

ajustar_video() {
    local ajuste="$1" valor
    if [[ "$ajuste" == "fsr" ]] && ! admite_fsr; then
        aviso "el programa activo no incluye FSR; hace falta actualizar el programa"
        return 1
    fi
    if [[ $# -gt 1 ]]; then
        if ! opciones_de_video "$ajuste" "$2" >/dev/null; then
            aviso "valor invalido para $ajuste: '$2'"
            return 2
        fi
        echo "$2" > "$DATOS/$ajuste"
    fi
    valor="$(video_elegido "$ajuste")"
    echo "${valor:-sin elegir (segun rb3.toml)}"
}

# Menus de jugadores, MIDI, microfonos y volumen. Con "argumentos", imprime lo elegido.
ajustes() {
    RB3_RECOMP_DATA="$DATOS" "$AJUSTES" "$1"
}

estado() {
    local version falta

    if [[ -x "$APP/rb3" ]]; then
        echo "Juego recompilado: activo desde $(date -r "$APP/SHA256SUMS" '+%Y-%m-%d %H:%M')"
    else
        echo "Juego recompilado: falta"
    fi
    if [[ -d "$ANTERIOR" ]]; then echo "Version anterior:  disponible"; else echo "Version anterior:  no hay"; fi
    echo "Al arrancar abre:  $(version_elegida)"
    echo "Resolucion:        $(ajustar_video resolucion)"
    echo "Suavizado:         $(ajustar_video suavizado)"
    echo "Idioma del juego:  $(ajustar_video idioma)"
    if admite_fsr; then
        echo "FSR:               $(ajustar_video fsr)"
    else
        echo "FSR:               hace falta actualizar el programa"
    fi

    for version in vanilla deluxe; do
        falta="$(faltantes "$version")"
        echo ""
        if [[ -z "$falta" ]]; then
            echo "${version^}: listo para jugar"
        else
            echo "${version^}: falta"
            sed 's/^/  - /' <<< "$falta"
        fi
    done

    echo ""
    echo "Espacio libre: $(df -Ph "$DATOS" | awk 'NR == 2 {print $4}')"
}

esperar() {
    local tecla nombre
    nombre="$(cat /etc/hostname 2>/dev/null || echo kiosko)"

    while true; do
        # Como proceso aparte, para que tome el candado.
        "$0" activar >/dev/null 2>&1 || true
        [[ -z "$(faltantes "$(version_elegida)")" ]] && return 0

        clear
        echo "Rock Band 3 recompilado: faltan archivos"
        echo "========================================"
        echo ""
        echo "Copialos desde tu PC, con el usuario $(id -un), a:"
        echo "  \\\\$nombre\\RB3-Recomp"
        echo "  $(id -un)@$nombre.local:$COMPARTIDA"
        echo "  IP: $(ip -4 -o addr show scope global 2>/dev/null | awk '{sub(/\/.*/, "", $4); print $4}' | tr '\n' ' ' || true)"
        echo ""
        estado
        if [[ -f "$DATOS/descartada" ]]; then
            echo ""
            echo "La version de nuevo/ no se activo. Para ver el motivo usa el menu."
        fi
        echo ""
        echo "El juego abre solo al completar la copia. Presiona M para ir al menu."

        tecla=""
        read -r -s -n 1 -t 5 tecla || true
        if [[ "${tecla,,}" == "m" ]]; then
            touch "$BANDERA_MENU"
            return 0
        fi
    done
}

jugar() {
    local version="$1" falta user titulo ajuste valor personales
    local -a args
    validar_version "$version" || return

    falta="$(faltantes "$version")"
    if [[ -n "$falta" ]]; then
        aviso "no se puede abrir $version; falta:"
        sed 's/^/  - /' <<< "$falta" >&2
        return 1
    fi
    "$0" preparar "$version"

    # Cada version guarda sus partidas aparte y las dos comparten el DLC, que
    # ReXGlue busca en la carpeta del perfil 0.
    if [[ "$version" == "vanilla" ]]; then
        user="$DATOS/user"
        titulo="Rock Band 3"
    else
        user="$DATOS/user-deluxe"
        titulo="Rock Band 3 Deluxe"
    fi
    mkdir -p "$user" "$DATOS/logs" "$COMPARTIDA/dlc"
    [[ -e "$user/0000000000000000" ]] || ln -sfn "$COMPARTIDA/dlc" "$user/0000000000000000"

    args=(
        "--app.config_file=$APP/rb3.toml"
        "--app.user_root=$user"
        "--app.log_root=$DATOS/logs"
        "--ui.title=$titulo"
        "--ui.fullscreen=true"
    )
    for ajuste in resolucion suavizado fsr idioma; do
        # Lo elegido se conserva aunque se revierta a un programa sin FSR.
        if [[ "$ajuste" == "fsr" ]] && ! admite_fsr; then continue; fi
        valor="$(video_elegido "$ajuste")"
        if [[ -n "$valor" ]]; then
            mapfile -t -O "${#args[@]}" args < <(opciones_de_video "$ajuste" "$valor")
        fi
    done
    # Un problema con los ajustes personales no debe impedir jugar.
    if ! personales="$(ajustes argumentos)"; then
        aviso "no se pudieron leer los ajustes personales; el juego abre sin ellos"
    elif [[ -n "$personales" ]]; then
        mapfile -t -O "${#args[@]}" args <<< "$personales"
    fi
    if [[ "$version" == "deluxe" ]]; then
        # Deluxe escribe sus ajustes (dx_*.dta) en la carpeta del juego: van a una
        # carpeta aparte y los archivos del juego quedan encima, en solo lectura.
        mkdir -p "$user/game"
        args+=(
            "--title.game_root=$user/game"
            "--title.game_writable=true"
            "--title.game_vfs_overlay=$DATOS/assets/deluxe"
        )
    else
        args+=("--title.game_root=$DATOS/assets/vanilla")
    fi

    cd "$APP"
    exec "$APP/rb3" "${args[@]}" "${@:2}"
}

mkdir -p "$DATOS"
orden="${1:-}"
[[ $# -gt 0 ]] && shift

# Un solo cambio a la vez entre el wrapper, el menu y SSH.
case "$orden" in
    activar|revertir|preparar)
        exec 9> "$DATOS/.candado"
        flock 9
        ;;
esac
recuperar

case "$orden" in
    estado) estado ;;
    activar) activar "$@" ;;
    revertir) revertir ;;
    preparar) preparar "${1:-}" ;;
    esperar) esperar ;;
    listo)
        validar_version "${1:-}"
        [[ -z "$(faltantes "$1")" ]]
        ;;
    jugar) jugar "${1:-}" "${@:2}" ;;
    version)
        if [[ $# -gt 0 ]]; then
            validar_version "$1"
            echo "$1" > "$DATOS/version"
        fi
        version_elegida
        ;;
    resolucion|suavizado|fsr|idioma) ajustar_video "$orden" "$@" ;;
    jugadores|midi|microfonos|opciones) ajustes "$orden" ;;
    *)
        echo "Uso: rb3-recomp estado | activar [--forzar] | revertir | preparar <version> | version [version] | resolucion [720p|1440p|4k] | suavizado [ninguno|fxaa|fxaa-alto] | fsr [si|no] | idioma [ingles|espanol|frances|aleman|italiano] | jugadores | midi | microfonos | opciones | listo <version> | jugar <version> | esperar" >&2
        exit 2
        ;;
esac
TEMPLATE

# El menu ejecuta su opcion de actualizar con sudo; se baja al usuario del kiosko
# para que los archivos no queden a nombre de root.
read -r -d '' RB3_RECOMP_UPDATE_TEMPLATE <<'TEMPLATE' || true
#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -eq 0 ]]; then
    exec runuser -u "__KIOSK_USER__" -- /usr/local/bin/rb3-recomp activar --forzar
fi
exec /usr/local/bin/rb3-recomp activar --forzar
TEMPLATE

# Submenus de ajustes del menu de mantenimiento.
read -r -d '' RB3_RECOMP_MENU_AJUSTES <<'TEMPLATE' || true
# Uso: elegir_video <ajuste> <titulo> <nota> <valor> <etiqueta> [<valor> <etiqueta>...]
elegir_video() {
    local ajuste="$1" titulo="$2" nota="$3" eleccion i ahora
    local -a valores=() etiquetas=()
    shift 3
    while [[ $# -gt 0 ]]; do
        valores+=("$1")
        etiquetas+=("$2")
        shift 2
    done

    clear
    echo "$titulo"
    # Si el ajuste no esta disponible, rb3-recomp explica el motivo.
    if ! ahora="$(/usr/local/bin/rb3-recomp "$ajuste")"; then
        pause_menu
        return 0
    fi
    echo "Ahora: $ahora"
    echo ""
    for i in "${!valores[@]}"; do echo "$((i + 1))) ${etiquetas[$i]}"; done
    echo ""
    echo "$nota"
    echo ""
    read -r -p "Seleccione una opcion (Enter para no cambiar): " eleccion
    [[ -n "$eleccion" ]] || return 0

    if [[ "$eleccion" =~ ^[1-9]$ ]] && (( eleccion <= ${#valores[@]} )); then
        echo "Elegido: $(/usr/local/bin/rb3-recomp "$ajuste" "${valores[$((eleccion - 1))]}")"
        echo "Se aplica al volver al juego, en Vanilla y en Deluxe."
    else
        echo "Opcion invalida; no se cambio nada."
    fi
    pause_menu
}

abrir_ajustes() {
    /usr/local/bin/rb3-recomp "$1" || pause_menu
}
TEMPLATE

RB3_RECOMP_MENU_TEMPLATE="$(kiosk_menu_script "Rock Band 3" "Volver al juego" "Activar la version copiada en nuevo/" /usr/local/bin/update-rb3-recomp \
    --setup "$RB3_RECOMP_MENU_AJUSTES" \
    --ip-extra '    echo "Carpeta por red: \\\\$(show_hostname)\RB3-Recomp"' \
    --extra-label "Jugar Rock Band 3 (Vanilla)" \
    --extra-code '            /usr/local/bin/rb3-recomp version vanilla >/dev/null
            exit 0' \
    --extra-label "Jugar Rock Band 3 Deluxe" \
    --extra-code '            /usr/local/bin/rb3-recomp version deluxe >/dev/null
            exit 0' \
    --extra-label "Cambiar resolucion" \
    --extra-code '            elegir_video resolucion "Resolucion del juego" \
                "Mas resolucion pide mas tarjeta de video. Si el juego va lento, regresa a 720p." \
                720p "720p (original)" 1440p "1440p" 4k "4K (muy exigente)"' \
    --extra-label "Cambiar suavizado de bordes" \
    --extra-code '            elegir_video suavizado "Suavizado de bordes" \
                "FXAA suaviza los bordes; el alto lo hace con mas calidad." \
                ninguno "Ninguno" fxaa "FXAA" fxaa-alto "FXAA alto"' \
    --extra-label "Cambiar FSR (escalado de imagen)" \
    --extra-code '            elegir_video fsr "FSR 1.0" \
                "Mejora la imagen al agrandarla a la pantalla. Si el juego ya se dibuja mas grande que la pantalla, no hace nada." \
                no "No (por defecto)" si "Si"' \
    --extra-label "Cambiar idioma del juego" \
    --extra-code '            elegir_video idioma "Idioma del juego" \
                "Cambia los textos del juego. Este menu sigue en espanol." \
                espanol "Espanol" ingles "Ingles" frances "Frances" aleman "Aleman" italiano "Italiano"' \
    --extra-label "Jugadores y perfiles" \
    --extra-code '            abrir_ajustes jugadores' \
    --extra-label "Instrumentos MIDI" \
    --extra-code '            abrir_ajustes midi' \
    --extra-label "Microfonos" \
    --extra-code '            abrir_ajustes microfonos' \
    --extra-label "Volumen del juego y teclado de la PC" \
    --extra-code '            abrir_ajustes opciones' \
    --extra-label "Ver que esta listo y que falta" \
    --extra-code '            clear
            /usr/local/bin/rb3-recomp estado || true
            pause_menu' \
    --extra-label "Volver a la version anterior del juego recompilado" \
    --extra-code '            clear
            /usr/local/bin/rb3-recomp revertir || true
            pause_menu')"

read -r -d '' RB3_RECOMP_WRAPPER_BODY <<'TEMPLATE' || true
RB3_RECOMP_EXIT_MENU="__RB3_RECOMP_EXIT_MENU__"
RB3_RECOMP_VIDEO_DRIVER="__RB3_RECOMP_VIDEO_DRIVER__"
RB3_RECOMP_AUDIO_FRAMES="__RB3_RECOMP_AUDIO_FRAMES__"
RB3_TOOL=/usr/local/bin/rb3-recomp
MENU_FLAG="$XDG_RUNTIME_DIR/rb3-recomp-menu"

if [[ -n "$RB3_RECOMP_VIDEO_DRIVER" ]]; then
    export SDL_VIDEODRIVER="$RB3_RECOMP_VIDEO_DRIVER"
fi

# El juego abre su salida de audio con el bufer por defecto de SDL: 1024 muestras
# (21 ms a 48 kHz), sin importar el cuantum de PipeWire. Uno menor baja la latencia.
if [[ -n "$RB3_RECOMP_AUDIO_FRAMES" ]]; then
    export SDL_AUDIO_DEVICE_SAMPLE_FRAMES="$RB3_RECOMP_AUDIO_FRAMES"
fi

open_menu() {
    echo "run-rb3-recomp: abriendo menu de mantenimiento" >&2
    /usr/bin/cage -- /usr/bin/foot -o mouse.hide-when-typing=yes /usr/local/bin/kiosk-menu.sh || \
        echo "Aviso: menu de mantenimiento termino con codigo $?" >&2
}

start_kiosk_exit_hotkey "__RB3_RECOMP_DATA__/app/"
start_kiosk_audio "Rock Band 3"
rm -f "$MENU_FLAG"

while true; do
    "$RB3_TOOL" activar || true
    version="$("$RB3_TOOL" version)"

    if "$RB3_TOOL" listo "$version"; then
        echo "Iniciando Rock Band 3 ($version)" >&2
        run_in_cage "$RB3_TOOL" jugar "$version" || \
            echo "Aviso: Rock Band 3/Cage termino con codigo $?" >&2
    else
        echo "run-rb3-recomp: faltan archivos; mostrando la pantalla de espera" >&2
        /usr/bin/cage -- /usr/bin/foot -o mouse.hide-when-typing=yes "$RB3_TOOL" esperar || \
            echo "Aviso: la pantalla de espera termino con codigo $?" >&2
        if [[ -f "$MENU_FLAG" ]]; then
            rm -f "$MENU_FLAG"
            open_menu
        fi
        sleep 1
        continue
    fi

    case "${RB3_RECOMP_EXIT_MENU,,}" in
        restart|relaunch|volver)
            echo "run-rb3-recomp: relanzando automaticamente" >&2
            sleep 1
            continue
            ;;
        never|off|false|no)
            echo "run-rb3-recomp: menu deshabilitado; saliendo" >&2
            exit 0
            ;;
    esac

    open_menu
done
TEMPLATE

RB3_RECOMP_WRAPPER_TEMPLATE="$(kiosk_wrapper_prelude run-rb3-recomp "/home/__KIOSK_USER__" false __RB3_RECOMP_AUDIO_VOLUME__ __RB3_RECOMP_PIPEWIRE_QUANTUM__ __CURSOR_HIDE_SECONDS__)"
RB3_RECOMP_WRAPPER_TEMPLATE+=$'\n\n'"$RB3_RECOMP_WRAPPER_BODY"

# Sustituye los marcadores de una plantilla y la instala como ejecutable.
# Uso: install_rb3_recomp_template <plantilla> <ruta en /mnt>
install_rb3_recomp_template() {
    local out="$1" target="$2" pair
    local -a values=(
        "RB3_RECOMP_DIR=$RB3_RECOMP_DIR"
        "RB3_RECOMP_DATA=/home/$KIOSK_USER/.local/share/rb3-recomp"
        "RB3_RECOMP_VERSION=${RB3_RECOMP_VERSION:-deluxe}"
        "RB3_RECOMP_EXIT_MENU=${RB3_RECOMP_EXIT_MENU:-always}"
        "RB3_RECOMP_VIDEO_DRIVER=${RB3_RECOMP_VIDEO_DRIVER:-}"
        "RB3_RECOMP_AUDIO_FRAMES=${RB3_RECOMP_AUDIO_FRAMES-256}"
        "RB3_RECOMP_AUDIO_VOLUME=${RB3_RECOMP_AUDIO_VOLUME-}"
        "RB3_RECOMP_PIPEWIRE_QUANTUM=${RB3_RECOMP_PIPEWIRE_QUANTUM-}"
        "CURSOR_HIDE_SECONDS=${CURSOR_HIDE_SECONDS:-3}"
        "KIOSK_USER=$KIOSK_USER"
    )

    for pair in "${values[@]}"; do
        # Reemplazo entre comillas: en Bash 5.2 un & sin citar se expande al patron.
        out="${out//"__${pair%%=*}__"/"${pair#*=}"}"
    done

    mkdir -p "${target%/*}"
    printf '%s\n' "$out" > "$target"
    chmod 755 "$target"
}

install_rb3_recomp_scripts() {
    local ajustes="$RB3_RECOMP_LIB_DIR/rb3_recomp_ajustes.py"

    log "Instalando rb3-recomp, menu de mantenimiento y wrapper /usr/local/bin/run-rb3-recomp.sh"

    install_rb3_recomp_template "$RB3_RECOMP_TOOL_TEMPLATE" /mnt/usr/local/bin/rb3-recomp || return 1
    if ! install -m 755 "$ajustes" /mnt/usr/local/bin/rb3-recomp-ajustes; then
        log_error "No se pudo instalar $ajustes"
        return 1
    fi
    install_rb3_recomp_template "$RB3_RECOMP_UPDATE_TEMPLATE" /mnt/usr/local/bin/update-rb3-recomp || return 1
    install_rb3_recomp_template "$RB3_RECOMP_MENU_TEMPLATE" /mnt/usr/local/bin/kiosk-menu.sh || return 1
    install_rb3_recomp_template "$RB3_RECOMP_WRAPPER_TEMPLATE" /mnt/usr/local/bin/run-rb3-recomp.sh
}

install_rb3_recomp_cage_service() {
    install_cage_service "Rock Band 3" /usr/local/bin/run-rb3-recomp.sh
}
