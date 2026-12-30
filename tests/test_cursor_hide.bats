#!/usr/bin/env bats

# Ocultar el cursor quieto: run_in_cage (unclutter), CURSOR_HIDE_SECONDS, la
# opcion de foot en los menus y el ajuste propio de RPCS3.

setup() {
    export LOG_FILE="$BATS_TEST_TMPDIR/install.log"
    source lib/common.sh
    source lib/kiosk_runtime.sh
    source lib/rpcs3.sh
    B="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$B"
    # cage simulado: ejecuta lo que recibe despues de "--".
    printf '#!/usr/bin/env bash\necho "cage $*" >> "%s"\nshift\nexec "$@"\n' \
        "$BATS_TEST_TMPDIR/cage.calls" > "$B/cage"
    printf '#!/usr/bin/env bash\nprintf "app"; printf "[%%s]" "$@"\nexit 7\n' > "$B/app"
    chmod +x "$B/cage" "$B/app"
}

poner_unclutter() {
    printf '#!/usr/bin/env bash\necho "$*" > "%s"\n' "$BATS_TEST_TMPDIR/unclutter.args" > "$B/unclutter"
    chmod +x "$B/unclutter"
}

# Ejecuta run_in_cage del prologo real. Uso: correr <segundos> <comando...>
correr() {
    local seconds="$1"
    shift
    {
        kiosk_wrapper_prelude run-x /home/k false "" "" "$seconds" | sed "s#/usr/bin/cage#$B/cage#g"
        echo 'run_in_cage "$@"'
    } > "$BATS_TEST_TMPDIR/p.sh"
    DBUS_SESSION_BUS_ADDRESS="" KIOSK_DBUS_SESSION_STARTED=1 XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR" \
        PATH="$B:$PATH" run bash "$BATS_TEST_TMPDIR/p.sh" "$@"
}

@test "run_in_cage lanza unclutter y conserva argumentos y codigo de salida del juego" {
    poner_unclutter
    correr 5 "$B/app" "con espacios" '$HOME' ""
    [ "$status" -eq 7 ]
    [[ "$output" == *'app[con espacios][$HOME][]'* ]]
    for _ in $(seq 1 50); do [ -s "$BATS_TEST_TMPDIR/unclutter.args" ] && break; sleep 0.1; done
    [ "$(cat "$BATS_TEST_TMPDIR/unclutter.args")" = "--timeout 5" ]
}

# Cage detecta el fin del juego por el cierre de una tuberia heredada: si unclutter
# la conserva, Cage no sale y el kiosko se queda sin volver al menu.
@test "unclutter no hereda los descriptores de cage, pero el juego si" {
    printf '#!/usr/bin/env bash\nshift\nexec 18>"%s"\nexec "$@"\n' "$BATS_TEST_TMPDIR/tuberia" > "$B/cage"
    printf '#!/usr/bin/env bash\n[ -e /proc/$$/fd/18 ] && echo si > "%s" || echo no > "%s"\n' \
        "$BATS_TEST_TMPDIR/hereda" "$BATS_TEST_TMPDIR/hereda" > "$B/unclutter"
    printf '#!/usr/bin/env bash\n[ -e /proc/$$/fd/18 ] && echo juego-si\n' > "$B/app"
    chmod +x "$B/unclutter"
    correr 3 "$B/app"
    [[ "$output" == *"juego-si"* ]]
    for _ in $(seq 1 50); do [ -s "$BATS_TEST_TMPDIR/hereda" ] && break; sleep 0.1; done
    [ "$(cat "$BATS_TEST_TMPDIR/hereda")" = no ]
}

@test "run_in_cage no usa unclutter con 0, vacio o un marcador sin sustituir" {
    poner_unclutter
    local value
    for value in 0 "" __CURSOR_HIDE_SECONDS__; do
        : > "$BATS_TEST_TMPDIR/cage.calls"
        correr "$value" "$B/app" uno
        [ "$status" -eq 7 ]
        [ "$(cat "$BATS_TEST_TMPDIR/cage.calls")" = "cage -- $B/app uno" ]
    done
    [ ! -e "$BATS_TEST_TMPDIR/unclutter.args" ]
}

@test "run_in_cage abre el juego igual si unclutter no esta instalado" {
    command -v unclutter >/dev/null && skip "unclutter esta instalado en este equipo"
    correr 3 "$B/app" uno
    [ "$status" -eq 7 ]
    [ "$(cat "$BATS_TEST_TMPDIR/cage.calls")" = "cage -- $B/app uno" ]
}

@test "validate_cursor_hide_seconds acepta enteros de 0 a 3600" {
    local value
    for value in 0 3 3600; do
        CURSOR_HIDE_SECONDS="$value" validate_cursor_hide_seconds
    done
    for value in -1 2.5 08 3601 mucho; do
        CURSOR_HIDE_SECONDS="$value" run validate_cursor_hide_seconds
        [ "$status" -eq 1 ]
        [[ "$output" == *"CURSOR_HIDE_SECONDS invalido"* ]]
    done
}

@test "los caminos con juego validan CURSOR_HIDE_SECONDS e instalan unclutter" {
    local f
    for f in yarg clonehero rpcs3 rb3-recomp; do
        grep -Fq 'validate_cursor_hide_seconds || return 1' "install-cage-$f.sh"
    done
    grep -Eq '^ +.*\bunclutter$' lib/cage.sh
}

@test "todos los menus de foot ocultan el cursor al teclear" {
    ! grep -n 'cage -- /usr/bin/foot' lib/*.sh install-cage-*.sh | grep -v 'mouse.hide-when-typing=yes'
}

@test "install_rpcs3_cursor_config activa el ajuste de RPCS3 sin pisar uno existente" {
    local dest="$BATS_TEST_TMPDIR/mnt" fn ini
    KIOSK_USER=kiosk
    fn="$(declare -f install_rpcs3_cursor_config)"
    fn="${fn//\/mnt\//$dest/}"
    fn="${fn//arch-chroot \/mnt/true}"
    eval "$fn"
    ini="$dest/home/kiosk/.config/rpcs3/GuiConfigs/CurrentSettings.ini"

    CURSOR_HIDE_SECONDS=0 install_rpcs3_cursor_config
    [ ! -e "$ini" ]

    CURSOR_HIDE_SECONDS=4 install_rpcs3_cursor_config
    [ "$(cat "$ini")" = "$(printf '[GSFrame]\nhideMouseOnIdle=true\nhideMouseOnIdleTime=4000')" ]

    CURSOR_HIDE_SECONDS=9 install_rpcs3_cursor_config
    grep -Fq 'hideMouseOnIdleTime=4000' "$ini"
}
