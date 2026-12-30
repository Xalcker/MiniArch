#!/usr/bin/env bats

# Menus de jugadores, perfiles, MIDI y microfonos de Rock Band 3 recompilado. Se manejan
# como lo haria una persona: respuestas por la entrada estandar. El MIDI se simula con una
# lista de clientes de ALSA y un aseqdump falso.

setup() {
    python3 -c 'import tomllib' 2>/dev/null || skip "requiere Python 3.11 o posterior"
    export RB3_RECOMP_DATA="$BATS_TEST_TMPDIR/datos"
    export RB3_RECOMP_ALSA="$BATS_TEST_TMPDIR/clients"
    export PYTHONDONTWRITEBYTECODE=1 TERM=xterm
    mkdir -p "$RB3_RECOMP_DATA/app" "$BATS_TEST_TMPDIR/bin"
    A="$BATS_TEST_DIRNAME/../lib/rb3_recomp_ajustes.py"
}

# Uso: menu <seccion> <respuesta>...   Al acabarse las respuestas, el menu se cierra.
menu() {
    local seccion="$1"
    shift
    printf '%s\n' "$@" | timeout 20 python3 "$A" "$seccion"
}

argumentos() { python3 "$A" argumentos; }

poner_alsa() {
    cat > "$RB3_RECOMP_ALSA" <<'TXT'
Client info
  cur  clients : 6
  peak clients : 7
  max  clients : 192

Client   0 : "System" [Kernel Legacy]
  Port   0 : "Timer" (Rwe-) [In/Out]
  Port   1 : "Announce" (R-e-) [In]
Client  14 : "Midi Through" [Kernel Legacy]
  Port   0 : "Midi Through Port-0" (RWe-) [In/Out]
Client  20 : "TD-17" [Kernel Legacy]
  Port   0 : "TD-17 MIDI 1" (RWeX) [In/Out]
Client  24 : "Keystation" [Kernel UMP MIDI1]
  Port   0 : "MIDI 1" (RWeX) [In/Out]
Client 128 : "PipeWire-System" [User Legacy]
  Port   0 : "input" (RWe-) [In/Out]
Client 129 : "Otro" [User Legacy]
  Port   0 : "interno" (RW--) [In/Out]
  Port   1 : "salida" (-We-) [Out]
TXT
}

# aseqdump falso: escribe las lineas dadas y se queda abierto, como el real.
poner_aseqdump() {
    {
        printf '#!/bin/bash\necho "$@" >> "%s"\n' "$BATS_TEST_TMPDIR/aseqdump.txt"
        printf 'printf "%%s\\n" "Waiting for data. Press Ctrl+C to end."\n'
        printf 'echo %q\n' "$@"
        printf 'exec sleep 15\n'
    } > "$BATS_TEST_TMPDIR/bin/aseqdump"
    chmod +x "$BATS_TEST_TMPDIR/bin/aseqdump"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "sin elegir nada no se pasa ningun argumento" {
    run argumentos
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "crear perfiles y asignarlos llega al juego como xuid, nombre y control" {
    # 5: crear. 2: jugador 2, segundo perfil, guitarra.
    menu jugadores 5 "  Ana   Lopez " 2 2 2 ""
    run argumentos
    [[ "${lines[0]}" =~ ^--players.p2_xuid=B13E[0-9A-F]{12}$ ]]
    [ "${lines[1]}" = "--players.p2_name=Ana Lopez" ]
    [ "${lines[2]}" = "--players.p2_controller=guitar" ]
    [ "${#lines[@]}" -eq 3 ]
}

@test "renombrar conserva el identificador, tambien en el perfil original" {
    menu jugadores 5 Ana 2 2 "" ""
    local antes
    antes="$(argumentos | grep p2_xuid)"
    menu jugadores 6 2 "Niño" 6 1 Papa ""
    run argumentos
    [[ "$output" == *"$antes"* ]]
    [[ "$output" == *"--players.p2_name=Niño"* ]]
    [[ "$output" == *"--players.p1_name=Papa"* ]]
    [[ "$output" != *"p1_xuid"* ]]
}

@test "los nombres invalidos o repetidos se vuelven a pedir" {
    run menu jugadores 5 'a"b' "nombre demasiado largo" user "" ""
    [[ "$output" == *"Usa solo letras"* ]]
    [[ "$output" == *"muy largo"* ]]
    [[ "$output" == *"Ya hay un perfil"* ]]
    ! grep -q '"nombre' "$RB3_RECOMP_DATA/ajustes.json"
    [ -z "$(argumentos)" ]
}

@test "dos jugadores no comparten perfil: se intercambian" {
    menu jugadores 5 Ana 1 2 "" ""
    run argumentos
    [[ "$output" == *"--players.p1_name=Ana"* ]]
    [[ "$output" != *"p2_"* ]]
    menu jugadores 2 1 "" 1 1 "" ""
    run argumentos
    [[ "$output" == *"--players.p2_name=Ana"* ]]
    [[ "$output" != *"p1_"* ]]
}

@test "quitar un perfil pide confirmacion y no toca sus partidas" {
    local id save
    menu jugadores 5 Ana 1 2 "" ""
    id="$(argumentos | sed -n 's/^--players.p1_xuid=//p')"
    save="$RB3_RECOMP_DATA/user-deluxe/$id/45410914/00000001/band3/save.dat"
    mkdir -p "${save%/*}"
    echo partida > "$save"

    menu jugadores 7 1 no ""
    [[ "$(argumentos)" == *"$id"* ]]
    run menu jugadores 7 1 SI ""
    [[ "$output" == *"Ana (partidas: Deluxe)"* ]]
    [[ "$output" == *"$RB3_RECOMP_DATA/user-deluxe/$id"* ]]
    [ -z "$(argumentos)" ]
    [ -f "$save" ]
}

@test "un archivo de ajustes danado se aparta y no impide jugar" {
    echo '{"perfiles": {' > "$RB3_RECOMP_DATA/ajustes.json"
    run argumentos
    [ "$status" -eq 0 ]
    [[ "$output" != *"--"* ]]
    [ -f "$RB3_RECOMP_DATA/ajustes.danado.json" ]

    cat > "$RB3_RECOMP_DATA/ajustes.json" <<'JSON'
{"opciones": {"apu.gain": "alto", "hid.midi.channel": 99, "otra": 1, "microphone.device": "a\nb"},
 "perfiles": {"zz": "X", "B13E0D11F5EBD334": "a/b"},
 "jugadores": [{"control": ["x"]}, {"perfil": "B13E0D11F5EBD334", "control": "piano"}, 3]}
JSON
    run argumentos
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "--hid.midi.channel=16" ]
    [ "${lines[1]}" = "--players.p2_xuid=B13E0D11F5EBD334" ]
    [ "${lines[2]}" = "--players.p2_name=Perfil" ]
    [ "${#lines[@]}" -eq 3 ]
}

@test "solo se guarda lo que cambia respecto a rb3.toml" {
    printf '[hid]\nmnk_mode = true\n[hid.midi]\nchannel = 3\n' > "$RB3_RECOMP_DATA/app/rb3.toml"
    menu opciones 2 1 50 ""
    run argumentos
    [ "${lines[0]}" = "--apu.gain=0.5" ]
    [ "${lines[1]}" = "--hid.mnk_mode=false" ]
    menu opciones 2 1 100 1 101 "" ""
    [ -z "$(argumentos)" ]
}

@test "las entradas MIDI son las que ve el juego y se reparten entre bateria y teclado" {
    poner_alsa
    run menu midi 2 ""
    [[ "$output" == *"2) TD-17 MIDI 1"* ]]
    [[ "$output" == *"3) Keystation MIDI 1"* ]]
    [[ "$output" != *"4) "*"Through"* ]]
    [[ "$output" != *interno* && "$output" != *salida* && "$output" != *PipeWire* ]]

    menu midi 2 3 ""
    run menu midi ""
    [[ "$output" == *"Bateria: TD-17 MIDI 1 (conectado)"* ]]
    [[ "$output" == *"Teclado: Keystation MIDI 1 (conectado)"* ]]
    [ "$(argumentos)" = "--hid.midi_keys.device=Keystation MIDI 1" ]

    # La misma entrada para los dos: gana la ultima eleccion.
    menu midi 1 4 "" ""
    [ "$(argumentos)" = "--hid.midi.device=Keystation MIDI 1" ]
    menu midi 1 2 ""
    [ "$(argumentos)" = "--hid.midi.enabled=false" ]
}

@test "una pieza se asigna escribiendo la nota, sin instrumento conectado" {
    # 3: piezas; 8: ride; 10: ignorar una nota.
    menu midi 3 8 46 10 40 ""
    [ "$(argumentos)" = "--hid.midi.notes=40=none,46=ride" ]
    run menu midi 3 ""
    [[ "$output" == *"Notas ignoradas: 40"* ]]
    menu midi 7 8 SI ""
    [ -z "$(argumentos)" ]
}

@test "una pieza se asigna golpeando el pad y se saltan los golpes ignorados" {
    poner_alsa
    poner_aseqdump \
        " 20:0   Note on                 3, note 60, velocity 90" \
        " 20:0   Note on                 9, note 61, velocity 4" \
        " 20:0   Note off                9, note 61, velocity 0" \
        " 20:0   Note on                 9, note 62, velocity 90"
    # Las respuestas se dan despues del golpe: si no, la linea vacia cancelaria.
    run bash -c '(printf "3\n9\n"; sleep 3; printf "\n\n") | timeout 20 python3 "$1" midi' _ "$A"
    [[ "$output" == *"canal 4"* ]]
    [[ "$output" == *"menor que el minimo"* ]]
    [[ "$output" == *"Listo: nota 62, Crash"* ]]
    [ "$(argumentos)" = "--hid.midi.notes=62=crash" ]
    [ "$(cat "$BATS_TEST_TMPDIR/aseqdump.txt")" = "-p 20:0" ]
}

@test "la prueba en vivo explica golpes, teclas y pedal de sustain" {
    poner_alsa
    menu midi 2 3 ""
    poner_aseqdump \
        "  0:0   Note on                 9, note 38, velocity 100" \
        "  0:0   Note on                 0, note 48, velocity 80" \
        "  0:0   Note on                 0, note 36, velocity 80" \
        "  0:0   Control change          0, controller 64, value 127"
    run bash -c '(printf "6\n"; sleep 3; printf "\n\n") | timeout 20 python3 "$1" midi' _ "$A"
    [[ "$output" == *"Bateria: nota 38, fuerza 100: Tarola"* ]]
    [[ "$output" == *"Teclado: nota 48 (do), fuerza 80: tecla 1 de 25 de Pro Keys"* ]]
    [[ "$output" == *"Teclado: nota 36 (do), fuerza 80: A (aceptar)"* ]]
    [[ "$output" == *"Teclado: pedal de sustain: overdrive"* ]]
}

@test "los ajustes avanzados de MIDI validan los limites" {
    menu midi 7 2 25 2 500 "" 4 ""
    run argumentos
    [ "${lines[0]}" = "--hid.midi.min_velocity=25" ]
    [ "${lines[1]}" = "--hid.midi.separate_cymbals=false" ]
    [ "${#lines[@]}" -eq 2 ]
}

@test "sin el juego instalado el menu de microfonos avisa y deja elegir el predeterminado" {
    run menu microfonos 1 2 -6 ""
    [ "$status" -eq 0 ]
    [[ "$output" == *"hace falta el juego recompilado"* ]]
    run argumentos
    [ "${lines[0]}" = "--microphone.device=default" ]
    [ "${lines[1]}" = "--microphone.gain_db=-6" ]
}

@test "dos microfonos con el mismo nombre se reparten sin repetirse" {
    run python3 - "$A" <<'PY'
import runpy, sys
m = runpy.run_path(sys.argv[1])["repartir_microfonos"]
assert m(["USB", "USB", "Logitech"], ["usb", "USB", "default", ""], "Logitech") == {0: 0, 1: 1, 2: 2}
assert m(["Logitech USB Mic"], ["logitech", "usb"], "") == {0: 0}
assert m([], ["default"], "") == {}
PY
    [ "$status" -eq 0 ]
}

@test "un uso invalido no abre ningun menu" {
    run python3 "$A"
    [ "$status" -eq 2 ]
    run python3 "$A" otra
    [ "$status" -eq 2 ]
}
