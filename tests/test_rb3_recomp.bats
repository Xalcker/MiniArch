#!/usr/bin/env bats

# Camino Rock Band 3 recompilado: genera rb3-recomp, el menu y el wrapper con las
# funciones reales del instalador y los ejecuta sobre carpetas temporales, con un
# "juego" falso (una copia de /bin/true o un script segun la prueba).

setup() {
    export LOG_FILE="$BATS_TEST_TMPDIR/install.log"
    W="$BATS_TEST_TMPDIR/w"
    export RB3_RECOMP_DIR="$W/share" RB3_RECOMP_DATA="$W/datos" RB3_RECOMP_REPOSO=0
    export XDG_RUNTIME_DIR="$W/run" PYTHONDONTWRITEBYTECODE=1
    export RB3_RECOMP_AJUSTES="$PWD/lib/rb3_recomp_ajustes.py"
    mkdir -p "$W/share"/{nuevo,disco/gen,tu5/gen,deluxe/gen,dlc} "$W/run" "$W/bin"

    source lib/common.sh
    source lib/kiosk_runtime.sh
    source lib/rb3_recomp.sh
    KIOSK_USER=kiosk
    install_rb3_recomp_template "$RB3_RECOMP_TOOL_TEMPLATE" "$W/bin/rb3-recomp"
    T="$W/bin/rb3-recomp"
}

# Deja en nuevo/ un programa valido. $1: texto que lo distingue de otras versiones.
poner_programa() {
    local dir="$W/share/nuevo"
    rm -rf "$dir"
    mkdir -p "$dir"
    cp "$(readlink -f /bin/true)" "$dir/rb3"
    echo "# ${1:-v1}" > "$dir/rb3.toml"
    (cd "$dir" && sha256sum rb3 rb3.toml > SHA256SUMS)
}

poner_juego() {
    local n p
    echo hdr > "$W/share/disco/gen/main_xbox.hdr"
    for n in 0 1 2 3 4 5 6 7 8 9; do echo "ark $n" > "$W/share/disco/gen/main_xbox_$n.ark"; done
    echo original > "$W/share/disco/default.xex"
    for p in tu5 deluxe; do
        echo "xex $p" > "$W/share/$p/default.xex"
        echo "hdr $p" > "$W/share/$p/gen/patch_xbox.hdr"
        echo "ark $p" > "$W/share/$p/gen/patch_xbox_0.ark"
    done
}

@test "las plantillas generadas son Bash valido y no dejan marcadores" {
    local f
    install_rb3_recomp_template "$RB3_RECOMP_UPDATE_TEMPLATE" "$W/bin/update"
    install_rb3_recomp_template "$RB3_RECOMP_MENU_TEMPLATE" "$W/bin/menu"
    install_rb3_recomp_template "$RB3_RECOMP_WRAPPER_TEMPLATE" "$W/bin/wrapper"
    for f in "$W"/bin/*; do
        bash -n "$f"
        ! grep -q '__[A-Z][A-Z0-9_]*__' "$f"
        [ -x "$f" ]
    done
}

@test "activar instala una copia completa y la marca ejecutable" {
    poner_programa v1
    run "$T" activar
    [ "$status" -eq 0 ]
    [ -x "$W/datos/app/rb3" ]
    grep -q v1 "$W/datos/app/rb3.toml"
}

@test "activar no hace nada sin SHA256SUMS o si ya esta activa" {
    poner_programa v1
    rm "$W/share/nuevo/SHA256SUMS"
    run "$T" activar
    [ "$status" -eq 3 ]
    [ ! -e "$W/datos/app" ]
    poner_programa v1
    "$T" activar
    run "$T" activar
    [ "$status" -eq 3 ]
    [ ! -e "$W/datos/app.anterior" ]
}

@test "activar reconoce la version activa sin diffutils, que Arch no trae" {
    local c
    poner_programa v1
    "$T" activar
    mkdir "$W/path"
    for c in /usr/bin/* /bin/*; do
        case "${c##*/}" in cmp|diff) ;; *) ln -sf "$c" "$W/path/" ;; esac
    done
    PATH="$W/path" run "$T" activar
    [ "$status" -eq 3 ]
    [ -z "$output" ]
    [ ! -e "$W/datos/app.anterior" ]
}

@test "activar rechaza una copia danada y conserva la version activa" {
    poner_programa v1
    "$T" activar
    poner_programa v2
    echo basura >> "$W/share/nuevo/rb3"
    run "$T" activar
    [ "$status" -eq 1 ]
    grep -q v1 "$W/datos/app/rb3.toml"
    [ ! -e "$W/datos/app.entrante" ]
    # No se reintenta sola, pero si a peticion.
    run "$T" activar
    [ "$status" -eq 3 ]
    run "$T" activar --forzar
    [ "$status" -eq 1 ]
}

@test "activar exige que SHA256SUMS cubra rb3 y rb3.toml" {
    poner_programa v1
    (cd "$W/share/nuevo" && sha256sum rb3.toml > SHA256SUMS)
    run "$T" activar
    [ "$status" -eq 1 ]
    [[ "$output" == *"no incluye rb3"* ]]
}

@test "activar rechaza un ejecutable de Windows" {
    poner_programa v1
    printf 'MZ' > "$W/share/nuevo/rb3"
    (cd "$W/share/nuevo" && sha256sum rb3 rb3.toml > SHA256SUMS)
    run "$T" activar
    [ "$status" -eq 1 ]
    [[ "$output" == *"no es un ejecutable de Linux"* ]]
}

@test "activar rechaza un programa al que le faltan bibliotecas" {
    command -v gcc >/dev/null || skip "requiere gcc"
    local d="$W/share/nuevo"
    poner_programa v1
    echo 'int f(void){return 0;}' > "$W/f.c"
    echo 'int f(void); int main(void){return f();}' > "$W/m.c"
    gcc -shared -fPIC -o "$W/libnoexiste.so" "$W/f.c"
    gcc -o "$d/rb3" "$W/m.c" -L"$W" -lnoexiste
    (cd "$d" && sha256sum rb3 rb3.toml > SHA256SUMS)
    run "$T" activar
    [ "$status" -eq 1 ]
    [[ "$output" == *"libnoexiste.so"* ]]
}

@test "activar espera si la copia sigue en curso" {
    poner_programa v1
    RB3_RECOMP_REPOSO=60 run "$T" activar
    [ "$status" -eq 3 ]
    [[ "$output" == *"en curso"* ]]
}

@test "revertir vuelve a la anterior y no se deshace sola" {
    poner_programa v1
    "$T" activar
    poner_programa v2
    "$T" activar
    grep -q v2 "$W/datos/app/rb3.toml"
    "$T" revertir
    grep -q v1 "$W/datos/app/rb3.toml"
    run "$T" activar
    [ "$status" -eq 3 ]
    grep -q v1 "$W/datos/app/rb3.toml"
    "$T" activar --forzar
    grep -q v2 "$W/datos/app/rb3.toml"
}

@test "con el juego abierto no cambia la version activa" {
    poner_programa v1
    "$T" activar
    poner_programa v2
    "$T" activar
    # Una copia de bash y no de sleep: en Ubuntu 26.04 las coreutils son un solo
    # programa que se niega a abrir con otro nombre.
    cp "$(readlink -f "$BASH")" "$W/datos/app/rb3"
    mkfifo "$W/espera"
    "$W/datos/app/rb3" -c 'read -r -t 30 <> "$1"' rb3 "$W/espera" 3>&- &
    local pid=$!
    poner_programa v3
    run "$T" activar
    [ "$status" -eq 3 ]
    [[ "$output" == *"abierto"* ]]
    run "$T" revertir
    kill "$pid"
    [ "$status" -eq 1 ]
    grep -q v2 "$W/datos/app/rb3.toml"
}

@test "revertir sin version anterior falla sin tocar la activa" {
    poner_programa v1
    "$T" activar
    run "$T" revertir
    [ "$status" -eq 1 ]
    [ -x "$W/datos/app/rb3" ]
}

@test "un corte a mitad del cambio recupera la version anterior" {
    poner_programa v1
    "$T" activar
    mv "$W/datos/app" "$W/datos/app.anterior"
    "$T" estado
    [ -x "$W/datos/app/rb3" ]
}

@test "listo exige programa, disco y parche de esa version" {
    run "$T" listo deluxe
    [ "$status" -ne 0 ]
    poner_programa v1
    "$T" activar
    poner_juego
    "$T" listo deluxe
    "$T" listo vanilla
    rm "$W/share/tu5/gen/patch_xbox_0.ark"
    "$T" listo deluxe
    run "$T" listo vanilla
    [ "$status" -ne 0 ]
    rm "$W/share/disco/gen/main_xbox_4.ark"
    run "$T" estado
    [[ "$output" == *"1 de 11 archivos"* ]]
}

@test "no esta listo mientras el juego se sigue copiando" {
    poner_programa v1
    "$T" activar
    poner_juego
    RB3_RECOMP_REPOSO=60 run "$T" listo deluxe
    [ "$status" -ne 0 ]
}

@test "avisa si default.xex no es el que se uso para compilar" {
    poner_juego
    poner_programa v1
    printf '%s  deluxe\n' "$(sha256sum "$W/share/deluxe/default.xex" | cut -d' ' -f1)" > "$W/share/nuevo/xex.sha256"
    printf '%064d  vanilla\n' 0 >> "$W/share/nuevo/xex.sha256"
    "$T" activar
    "$T" listo deluxe
    run "$T" listo vanilla
    [ "$status" -ne 0 ]
    run "$T" estado
    [[ "$output" == *"tu5/: default.xex no es el que se uso para compilar"* ]]
}

@test "preparar arma disco mas parche sin duplicar ni alterar el original" {
    poner_juego
    "$T" preparar deluxe
    "$T" preparar vanilla
    local a="$W/datos/assets"
    [ "$(cat "$a/deluxe/default.xex")" = "xex deluxe" ]
    [ "$(cat "$a/vanilla/default.xex")" = "xex tu5" ]
    [ "$(cat "$W/share/disco/default.xex")" = "original" ]
    [ "$a/deluxe/gen/main_xbox_0.ark" -ef "$W/share/disco/gen/main_xbox_0.ark" ]
}

@test "preparar solo rearma cuando cambian los archivos" {
    poner_juego
    "$T" preparar deluxe
    touch "$W/datos/assets/deluxe/testigo"
    "$T" preparar deluxe
    [ -e "$W/datos/assets/deluxe/testigo" ]
    echo "xex nuevo" > "$W/share/deluxe/default.xex.tmp"
    mv "$W/share/deluxe/default.xex.tmp" "$W/share/deluxe/default.xex"
    "$T" preparar deluxe
    [ ! -e "$W/datos/assets/deluxe/testigo" ]
    [ "$(cat "$W/datos/assets/deluxe/default.xex")" = "xex nuevo" ]
}

@test "jugar pasa a cada version sus carpetas y enlaza el DLC" {
    poner_juego
    poner_programa v1
    "$T" activar
    printf '#!/bin/bash\nprintf "%%s\\n" "$@"\n' > "$W/datos/app/rb3"

    run "$T" jugar deluxe
    [ "$status" -eq 0 ]
    [[ "$output" == *"--title.game_vfs_overlay=$W/datos/assets/deluxe"* ]]
    [[ "$output" == *"--title.game_root=$W/datos/user-deluxe/game"* ]]
    [[ "$output" == *"--ui.fullscreen=true"* ]]
    [ "$W/datos/user-deluxe/0000000000000000" -ef "$W/share/dlc" ]

    run "$T" jugar vanilla
    [[ "$output" == *"--title.game_root=$W/datos/assets/vanilla"* ]]
    [[ "$output" == *"--app.user_root=$W/datos/user"* ]]
    [[ "$output" != *"vfs_overlay"* ]]
}

@test "resolucion y suavizado se guardan y llegan al juego en las dos versiones" {
    local v
    poner_juego
    poner_programa v1
    "$T" activar
    printf '#!/bin/bash\nprintf "%%s\\n" "$@"\n' > "$W/datos/app/rb3"

    # Sin elegir nada manda rb3.toml.
    run "$T" jugar vanilla
    [ "$status" -eq 0 ]
    [[ "$output" != *"--gpu."* ]]

    [ "$("$T" resolucion 1440p)" = 1440p ]
    [ "$("$T" suavizado fxaa-alto)" = fxaa-alto ]
    for v in vanilla deluxe; do
        run "$T" jugar "$v" --gpu.driver=null
        [ "$status" -eq 0 ]
        [[ "$output" == *"--gpu.resolution_scale_x=2"* ]]
        [[ "$output" == *"--gpu.resolution_scale_y=2"* ]]
        [[ "$output" == *"--gpu.xenos.swap_post_effect=fxaa_extreme"* ]]
        [[ "$output" == *"--ui.fullscreen=true"* ]]
        [ "${lines[-1]}" = "--gpu.driver=null" ]
    done
    "$T" estado | grep -q "Resolucion: *1440p"

    # Volver a 720p se manda de forma explicita, por si rb3.toml pide otra cosa.
    "$T" resolucion 720p
    run "$T" jugar vanilla
    [[ "$output" == *"--gpu.resolution_scale_x=1"* ]]
}

@test "resolucion y suavizado rechazan valores invalidos y toleran un archivo danado" {
    [[ "$("$T" resolucion)" == "sin elegir"* ]]
    "$T" resolucion 4k
    run "$T" resolucion 1080p
    [ "$status" -eq 2 ]
    [ "$("$T" resolucion)" = 4k ]
    run "$T" suavizado ""
    [ "$status" -eq 2 ]
    echo basura > "$W/datos/resolucion"
    [[ "$("$T" resolucion)" == "sin elegir"* ]]
}

@test "el menu cambia la resolucion y el suavizado" {
    local menu="$W/bin/kiosk-menu.sh" r s
    install_rb3_recomp_template "${RB3_RECOMP_MENU_TEMPLATE//\/usr\/local\/bin\/rb3-recomp/$T}" "$menu"
    r="$(grep -oE '^[0-9]+\) Cambiar resolucion' "$menu" | cut -d')' -f1)"
    s="$(grep -oE '^[0-9]+\) Cambiar suavizado' "$menu" | cut -d')' -f1)"
    export TERM=xterm

    # Opcion del menu, valor y Enter para la pausa; 5 vuelve al juego.
    printf '%s\n' "$r" 2 "" "$s" 3 "" 5 | "$menu"
    [ "$("$T" resolucion)" = 1440p ]
    [ "$("$T" suavizado)" = fxaa-alto ]

    # Enter y una opcion invalida no cambian nada.
    printf '%s\n' "$r" "" "$s" 9 "" 5 | "$menu"
    [ "$("$T" resolucion)" = 1440p ]
    [ "$("$T" suavizado)" = fxaa-alto ]
}

@test "fsr llega al juego solo si se eligio y manda en los dos sentidos" {
    poner_juego
    poner_programa v1
    "$T" activar
    printf '#!/bin/bash\nprintf "%%s\\n" "$@"\n' > "$W/datos/app/rb3"
    echo present_fsr > "$W/datos/app/librexgpu-xenos-vulkan.so"

    run "$T" jugar vanilla
    [ "$status" -eq 0 ]
    [[ "$output" != *"present_fsr"* ]]

    [ "$("$T" fsr si)" = si ]
    run "$T" jugar vanilla
    [[ "$output" == *"--gpu.xenos.present_fsr=true"* ]]
    "$T" estado | grep -q "FSR: *si"

    [ "$("$T" fsr no)" = no ]
    run "$T" jugar deluxe
    [[ "$output" == *"--gpu.xenos.present_fsr=false"* ]]

    run "$T" fsr quizas
    [ "$status" -eq 2 ]
    [ "$("$T" fsr)" = no ]
}

@test "fsr no se ofrece si el programa activo no lo incluye" {
    poner_juego
    poner_programa v1
    "$T" activar
    printf '#!/bin/bash\nprintf "%%s\\n" "$@"\n' > "$W/datos/app/rb3"
    echo sin-soporte > "$W/datos/app/librexgpu-xenos-vulkan.so"

    run "$T" fsr si
    [ "$status" -eq 1 ]
    [[ "$output" == *"actualizar el programa"* ]]
    [ ! -e "$W/datos/fsr" ]
    "$T" estado | grep -q "FSR: *hace falta actualizar"

    # Lo elegido antes de revertir el programa no se le pasa al que no lo admite.
    echo si > "$W/datos/fsr"
    run "$T" jugar vanilla
    [ "$status" -eq 0 ]
    [[ "$output" != *"present_fsr"* ]]
}

@test "el menu cambia FSR o avisa que hay que actualizar" {
    local menu="$W/bin/kiosk-menu.sh" f
    install_rb3_recomp_template "${RB3_RECOMP_MENU_TEMPLATE//\/usr\/local\/bin\/rb3-recomp/$T}" "$menu"
    f="$(grep -oE '^[0-9]+\) Cambiar FSR' "$menu" | cut -d')' -f1)"
    export TERM=xterm

    # Sin soporte solo muestra el aviso y una pausa.
    printf '%s\n' "$f" "" 5 | "$menu" > "$W/salida" 2>&1
    grep -q "actualizar el programa" "$W/salida"
    [ ! -e "$W/datos/fsr" ]

    mkdir -p "$W/datos/app"
    echo present_fsr > "$W/datos/app/librexgpu-xenos-vulkan.so"
    printf '%s\n' "$f" 2 "" 5 | "$menu"
    [ "$("$T" fsr)" = si ]
}

@test "el idioma elegido llega al juego en las dos versiones" {
    local v
    poner_juego
    poner_programa v1
    "$T" activar
    printf '#!/bin/bash\nprintf "%%s\\n" "$@"\n' > "$W/datos/app/rb3"

    # Sin elegir nada manda rb3.toml.
    run "$T" jugar vanilla
    [ "$status" -eq 0 ]
    [[ "$output" != *"user_language"* ]]

    [ "$("$T" idioma espanol)" = espanol ]
    for v in vanilla deluxe; do
        run "$T" jugar "$v"
        [[ "$output" == *"--kernel.user_language=5"* ]]
    done
    "$T" estado | grep -q "Idioma del juego: *espanol"

    run "$T" idioma japones
    [ "$status" -eq 2 ]
    [ "$("$T" idioma)" = espanol ]
}

@test "el menu cambia el idioma del juego" {
    local menu="$W/bin/kiosk-menu.sh" i
    install_rb3_recomp_template "${RB3_RECOMP_MENU_TEMPLATE//\/usr\/local\/bin\/rb3-recomp/$T}" "$menu"
    i="$(grep -oE '^[0-9]+\) Cambiar idioma' "$menu" | cut -d')' -f1)"
    export TERM=xterm

    printf '%s\n' "$i" 1 "" 5 | "$menu"
    [ "$("$T" idioma)" = espanol ]
    printf '%s\n' "$i" 2 "" 5 | "$menu"
    [ "$("$T" idioma)" = ingles ]
}

@test "los ajustes personales llegan al juego completos y antes que los de la linea de ordenes" {
    poner_juego
    poner_programa v1
    "$T" activar
    printf '#!/bin/bash\nprintf "%%s\\n" "$@"\n' > "$W/datos/app/rb3"
    printf '#!/bin/bash\n[[ "$1" == argumentos && "$RB3_RECOMP_DATA" == "%s" ]] || exit 1\n%s\n' \
        "$W/datos" 'printf "%s\n" "--players.p1_name=Ana Lopez" "--apu.gain=0.5"' > "$W/bin/ajustes"
    chmod +x "$W/bin/ajustes"

    RB3_RECOMP_AJUSTES="$W/bin/ajustes" run "$T" jugar deluxe --apu.gain=1
    [ "$status" -eq 0 ]
    [[ $'\n'"$output"$'\n' == *$'\n--players.p1_name=Ana Lopez\n--apu.gain=0.5\n'* ]]
    [ "${lines[-1]}" = "--apu.gain=1" ]
}

@test "el juego abre aunque fallen los ajustes personales" {
    poner_juego
    poner_programa v1
    "$T" activar
    printf '#!/bin/bash\nprintf "%%s\\n" "$@"\n' > "$W/datos/app/rb3"
    RB3_RECOMP_AJUSTES="$W/noexiste" run "$T" jugar vanilla
    [ "$status" -eq 0 ]
    [[ "$output" == *"el juego abre sin ellos"* ]]
    [[ "$output" == *"--title.game_root=$W/datos/assets/vanilla"* ]]
}

@test "el menu abre jugadores, MIDI, microfonos y opciones" {
    local menu="$W/bin/kiosk-menu.sh" e n
    local -a respuestas=()
    install_rb3_recomp_template "${RB3_RECOMP_MENU_TEMPLATE//\/usr\/local\/bin\/rb3-recomp/$T}" "$menu"
    printf '#!/bin/bash\necho "$1" >> "%s"\n' "$W/secciones" > "$W/bin/ajustes"
    chmod +x "$W/bin/ajustes"
    for e in "Jugadores y perfiles" "Instrumentos MIDI" "Microfonos" "Volumen del juego"; do
        n="$(grep -E "^[0-9]+\) $e" "$menu" | cut -d')' -f1)"
        respuestas+=("$n")
    done
    export TERM=xterm
    printf '%s\n' "${respuestas[@]}" 5 | RB3_RECOMP_AJUSTES="$W/bin/ajustes" "$menu"
    [ "$(tr '\n' ' ' < "$W/secciones")" = "jugadores midi microfonos opciones " ]
}

@test "el menu muestra la carpeta de red con dos barras al inicio" {
    install_rb3_recomp_template "$RB3_RECOMP_MENU_TEMPLATE" "$W/bin/menu"
    export TERM=xterm
    printf '%s\n' 3 "" 5 | "$W/bin/menu" > "$W/salida"
    grep -Eq '^Carpeta por red: \\\\[^\\]+\\RB3-Recomp$' "$W/salida"
}

@test "jugar se niega si faltan archivos" {
    run "$T" jugar deluxe
    [ "$status" -ne 0 ]
    [[ "$output" == *"falta"* ]]
}

@test "version recuerda la elegida y rechaza valores invalidos" {
    [ "$("$T" version)" = "deluxe" ]
    "$T" version vanilla
    [ "$("$T" version)" = "vanilla" ]
    run "$T" version ps3
    [ "$status" -ne 0 ]
    [ "$("$T" version)" = "vanilla" ]
}

# --- Wrapper -----------------------------------------------------------------

# Genera el wrapper con cage simulado. Cada llamada a cage se registra; al llegar a
# la numero $1 se mata al wrapper para cortar su bucle.
preparar_wrapper() {
    install_rb3_recomp_template "$RB3_RECOMP_WRAPPER_TEMPLATE" "$W/bin/wrapper"
    cat > "$W/bin/cage" <<SH
#!/bin/bash
echo "\$*" >> "$W/cage.txt"
[[ "\$*" == *esperar* && -n "\${PEDIR_MENU:-}" ]] && touch "$W/run/rb3-recomp-menu"
[[ "\$(wc -l < "$W/cage.txt")" -ge $1 ]] && kill "\$PPID"
exit 0
SH
    printf '#!/bin/bash\necho "0 sink"\n' > "$W/bin/pactl"
    local t
    for t in pipewire wireplumber pipewire-pulse; do printf '#!/bin/bash\n' > "$W/bin/$t"; done
    chmod +x "$W"/bin/*
    : > "$W/run/pipewire-0"
    sed -i -e "s#/usr/bin/cage#$W/bin/cage#g" -e "s#/usr/local/bin/rb3-recomp#$T#g" "$W/bin/wrapper"
}

correr_wrapper() {
    run env PATH="$W/bin:$PATH" HOME="$W" KIOSK_DBUS_SESSION_STARTED=1 DBUS_SESSION_BUS_ADDRESS="" \
        PEDIR_MENU="${PEDIR_MENU:-}" timeout 40 bash "$W/bin/wrapper"
}

@test "el wrapper activa lo copiado, abre el juego y despues el menu" {
    poner_programa v1
    poner_juego
    preparar_wrapper 2
    correr_wrapper
    [ -x "$W/datos/app/rb3" ]
    [[ "$(sed -n 1p "$W/cage.txt")" == *"rb3-recomp jugar deluxe" ]]
    [[ "$(sed -n 2p "$W/cage.txt")" == *"kiosk-menu.sh" ]]
}

@test "el wrapper muestra la espera sin archivos y abre el menu si se pide" {
    preparar_wrapper 2
    PEDIR_MENU=1 correr_wrapper
    [[ "$(sed -n 1p "$W/cage.txt")" == *"rb3-recomp esperar" ]]
    [[ "$(sed -n 2p "$W/cage.txt")" == *"kiosk-menu.sh" ]]
}

# --- Instalador --------------------------------------------------------------

@test "el instalador copia el programa de ajustes desde cualquier carpeta" {
    local dir="$PWD"
    install_rb3_recomp_template() { :; }
    install() { printf '%s\n' "$@" > "$W/install.txt"; }
    cd /
    install_rb3_recomp_scripts
    cd "$dir"
    unset -f install
    [ "$(sed -n 3p "$W/install.txt")" = "$dir/lib/rb3_recomp_ajustes.py" ]
    [ "$(sed -n 4p "$W/install.txt")" = "/mnt/usr/local/bin/rb3-recomp-ajustes" ]
}

@test "el share pide clave por defecto y usa la carpeta configurada" {
    export SAMBA_CONF="$W/smb.conf" KIOSK_PASSWORD=clave
    unset SAMBA_GUEST
    arch-chroot() { cat >/dev/null 2>&1 < /dev/null || true; }
    mkdir() { :; }
    configure_rb3_recomp_samba_share
    unset -f mkdir
    grep -q '^\[RB3-Recomp\]' "$SAMBA_CONF"
    grep -q "path = $RB3_RECOMP_DIR" "$SAMBA_CONF"
    grep -q "valid users = kiosk" "$SAMBA_CONF"
    ! grep -q "guest ok" "$SAMBA_CONF"
}

@test "el instalador valida su configuracion antes de tocar el disco" {
    local def
    def="$(sed -n '/^validate_rb3_recomp_config() {/,/^}/p' install-cage-rb3-recomp.sh)"
    validar() {
        env "$@" bash -c 'source lib/common.sh; source lib/kiosk_runtime.sh; eval "$DEF"; validate_rb3_recomp_config'
    }
    local -a base=(DEF="$def" LOG_FILE="$LOG_FILE" RB3_RECOMP_VERSION=Deluxe RB3_RECOMP_EXIT_MENU=always
        RB3_RECOMP_VIDEO_DRIVER= RB3_RECOMP_DIR=/home/kiosk/RB3-Recomp
        RB3_RECOMP_PIPEWIRE_QUANTUM=128 RB3_RECOMP_AUDIO_VOLUME=1.0)
    validar "${base[@]}"
    ! validar "${base[@]}" RB3_RECOMP_VERSION=ps3
    ! validar "${base[@]}" RB3_RECOMP_EXIT_MENU=quizas
    ! validar "${base[@]}" RB3_RECOMP_VIDEO_DRIVER=windows
    ! validar "${base[@]}" RB3_RECOMP_DIR=/srv/juego
    ! validar "${base[@]}" RB3_RECOMP_DIR=/home/../etc
    validar "${base[@]}" RB3_RECOMP_AUDIO_FRAMES=256
    validar "${base[@]}" RB3_RECOMP_AUDIO_FRAMES=
    ! validar "${base[@]}" RB3_RECOMP_AUDIO_FRAMES=32
    ! validar "${base[@]}" RB3_RECOMP_AUDIO_FRAMES=5ms
}

@test "el wrapper fija el bufer de audio de SDL y lo omite si la variable va vacia" {
    install_rb3_recomp_template "$RB3_RECOMP_WRAPPER_TEMPLATE" "$W/bin/wrapper"
    grep -Fxq 'RB3_RECOMP_AUDIO_FRAMES="256"' "$W/bin/wrapper"
    grep -Fq 'export SDL_AUDIO_DEVICE_SAMPLE_FRAMES="$RB3_RECOMP_AUDIO_FRAMES"' "$W/bin/wrapper"

    RB3_RECOMP_AUDIO_FRAMES=512 install_rb3_recomp_template "$RB3_RECOMP_WRAPPER_TEMPLATE" "$W/bin/wrapper"
    grep -Fxq 'RB3_RECOMP_AUDIO_FRAMES="512"' "$W/bin/wrapper"

    RB3_RECOMP_AUDIO_FRAMES= install_rb3_recomp_template "$RB3_RECOMP_WRAPPER_TEMPLATE" "$W/bin/wrapper"
    grep -Fxq 'RB3_RECOMP_AUDIO_FRAMES=""' "$W/bin/wrapper"
    bash -n "$W/bin/wrapper"
}

@test "el repo no versiona arte ni archivos del juego" {
    git check-ignore -q assets/rb3recomp_1080p.png || skip "sin repositorio git"
    [ -z "$(git ls-files | grep -iE '\.(xex|ark|hdr|mogg)$|rb3recomp_')" ]
}
