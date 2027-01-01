#!/usr/bin/env bats

# Camino Rock Band 3 recompilado: genera rb3-recomp, el menu y el wrapper con las
# funciones reales del instalador y los ejecuta sobre carpetas temporales, con un
# "juego" falso (una copia de /bin/true o un script segun la prueba).

setup() {
    export LOG_FILE="$BATS_TEST_TMPDIR/install.log"
    W="$BATS_TEST_TMPDIR/w"
    export RB3_RECOMP_DIR="$W/share" RB3_RECOMP_DATA="$W/datos" RB3_RECOMP_REPOSO=0
    export XDG_RUNTIME_DIR="$W/run" PYTHONDONTWRITEBYTECODE=1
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

# Un launcher falso: anota como lo llaman y responde como el de verdad.
poner_launcher() {
    mkdir -p "$W/share/launcher"
    cat > "$W/share/launcher/launcher_kiosko.py" <<'PY'
import sys
from pathlib import Path

aqui = Path(__file__).parent
orden, *args = sys.argv[1:]
if orden == "preparar":
    (aqui / "launcher.json").touch()
    (aqui / "preparado").write_text(" ".join(args))
elif orden == "argumentos":
    print("--players.p1_name=Ana Lopez\n--apu.gain=0.5")
elif orden == "version":
    archivo = aqui / "version"
    if args:
        archivo.write_text(args[0])
    print(archivo.read_text() if archivo.exists() else "deluxe")
PY
}

# uv falso: guarda con que lo llamaron y termina con el codigo $1.
poner_uv() {
    printf '#!/bin/bash\necho "$PWD $RB3_LAUNCHER_KIOSKO $*" > "%s"\nexit %s\n' "$W/uv.txt" "$1" > "$W/bin/uv"
    chmod +x "$W/bin/uv"
}

@test "lo elegido en el launcher llega al juego antes que la linea de ordenes" {
    poner_juego
    poner_programa v1
    poner_launcher
    "$T" activar
    printf '#!/bin/bash\nprintf "%%s\\n" "$@"\n' > "$W/datos/app/rb3"

    run "$T" jugar deluxe --apu.gain=1
    [ "$status" -eq 0 ]
    [[ $'\n'"$output"$'\n' == *$'\n--players.p1_name=Ana Lopez\n--apu.gain=0.5\n'* ]]
    [[ "$output" == *"--ui.fullscreen=true"* ]]
    [ "${lines[-1]}" = "--apu.gain=1" ]
    [ "$(cat "$W/datos/lanzador/preparado")" = "$W/datos $W/share deluxe" ]
}

@test "el juego abre sin launcher o aunque fallen sus ajustes" {
    poner_juego
    poner_programa v1
    "$T" activar
    printf '#!/bin/bash\nprintf "%%s\\n" "$@"\n' > "$W/datos/app/rb3"

    run "$T" jugar vanilla
    [ "$status" -eq 0 ]
    [[ "$output" == *"sin launcher"* ]]
    [[ "$output" == *"--title.game_root=$W/datos/assets/vanilla"* ]]

    mkdir -p "$W/share/launcher"
    echo 'raise SystemExit(1)' > "$W/share/launcher/launcher_kiosko.py"
    run "$T" jugar vanilla
    [ "$status" -eq 0 ]
    [[ "$output" == *"sin launcher"* ]]
}

@test "launcher abre en modo kiosko y devuelve el codigo con que termina" {
    poner_launcher
    poner_uv 10
    PATH="$W/bin:$PATH" run "$T" launcher
    [ "$status" -eq 10 ]
    [ "$(cat "$W/uv.txt")" = "$W/datos/lanzador 1 run --script launcher_visual.py" ]
}

@test "launcher avisa si no se ha mandado desde la PC" {
    run "$T" launcher
    [ "$status" -eq 1 ]
    [[ "$output" == *"kiosko.py enviar programa"* ]]
}

@test "la version la guarda el launcher cuando ya esta" {
    poner_launcher
    poner_uv 0
    PATH="$W/bin:$PATH" "$T" launcher
    [ "$("$T" version vanilla)" = vanilla ]
    [ "$(cat "$W/datos/lanzador/version")" = vanilla ]
}

@test "el menu abre el launcher y con Jugar regresa al juego" {
    local menu="$W/bin/kiosk-menu.sh" n
    install_rb3_recomp_template "${RB3_RECOMP_MENU_TEMPLATE//\/usr\/local\/bin\/rb3-recomp/$T}" "$menu"
    n="$(grep -oE '^[0-9]+\) Abrir el launcher' "$menu" | cut -d')' -f1)"
    ! grep -qE 'resolucion|MIDI"|Jugar Rock Band' "$menu"
    poner_launcher
    export TERM=xterm

    # Con 10 el menu termina solo.
    poner_uv 10
    printf '%s\n' "$n" | PATH="$W/bin:$PATH" "$menu"
    # "Volver al menu": sigue ahi hasta que se elige volver al juego.
    poner_uv 0
    printf '%s\n' "$n" 5 | PATH="$W/bin:$PATH" "$menu"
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
