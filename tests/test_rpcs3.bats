#!/usr/bin/env bats

# Pruebas del camino Cage/RPCS3 (lib/rpcs3.sh e install-cage-rpcs3.sh).

setup() {
    export LOG_FILE="$BATS_TEST_TMPDIR/install.log"
    source lib/common.sh
    source lib/kiosk_runtime.sh
    source lib/rpcs3.sh
}

render_wrapper() {
    rpcs3_render "$RPCS3_WRAPPER_TEMPLATE" \
        "RPCS3_GAMES_DIR=$1" "RPCS3_GAME_PATH=${2:-}" \
        "RPCS3_GAME_MATCH=Rock Band 3" "RPCS3_EXIT_MENU=always" \
        "RPCS3_QT_PLATFORM=" "RPCS3_AUDIO_VOLUME=1.0" "RPCS3_HOME=$BATS_TEST_TMPDIR/home"
}

@test "rpcs3_render sustituye todas las apariciones sin interpretar & # \\ ni /" {
    run rpcs3_render "a=__A__ b=__B__ otra=__A__" 'A=https://x/y?a=1&b=2#f' 'B=linux.*\.AppImage$'
    [ "$status" -eq 0 ]
    [ "$output" = 'a=https://x/y?a=1&b=2#f b=linux.*\.AppImage$ otra=https://x/y?a=1&b=2#f' ]
}

@test "rpcs3_pick_asset_url elige el AppImage x86_64 y no el aarch64" {
    local json='{"assets":[
      {"browser_download_url": "https://h/rpcs3-v0.0.43-1_linux_aarch64.AppImage"},
      {"browser_download_url": "https://h/rpcs3-v0.0.43-1_linux64.AppImage"}]}'
    run rpcs3_pick_asset_url "$json" 'linux64.*\.AppImage$'
    [ "$output" = "https://h/rpcs3-v0.0.43-1_linux64.AppImage" ]
}

@test "resolve_rpcs3_download_url respeta RPCS3_URL y no consulta la API" {
    curl() { echo "no deberia llamarse" >&2; return 1; }
    RPCS3_URL="https://ejemplo/rpcs3.AppImage"
    run resolve_rpcs3_download_url
    [ "$status" -eq 0 ]
}

@test "resolve_rpcs3_download_url falla si el release no trae AppImage" {
    curl() { echo '{"assets":[{"browser_download_url": "https://h/notas.txt"}]}'; }
    RPCS3_URL="" RPCS3_API_URL="https://api" RPCS3_ASSET_REGEX='linux64.*\.AppImage$'
    run resolve_rpcs3_download_url
    [ "$status" -eq 1 ]
    [[ "$output" == *"No se encontro un AppImage"* ]]
}

# --- find_game del wrapper ---------------------------------------------------

# Carga find_game() desde la plantilla del wrapper, con rutas de prueba.
load_find_game() {
    local games="$1" game_path="${2:-}"
    render_wrapper "$games" "$game_path" > "$BATS_TEST_TMPDIR/wrapper.sh"
    RPCS3_GAMES_DIR="$games"
    RPCS3_GAME_PATH="$game_path"
    RPCS3_GAME_MATCH="Rock Band 3"
    RPCS3_CONFIG_DIR="$BATS_TEST_TMPDIR/cfg"
    eval "$(sed -n '/^find_game() {/,/^}/p' "$BATS_TEST_TMPDIR/wrapper.sh")"
}

make_game() { # dir titulo
    mkdir -p "$1/USRDIR"
    printf 'xx\0TITLE\0%s\0yy' "$2" > "$1/PARAM.SFO"
    : > "$1/USRDIR/EBOOT.BIN"
}

@test "find_game encuentra el juego de disco (PS3_GAME) por el titulo del PARAM.SFO" {
    local games="$BATS_TEST_TMPDIR/games"
    make_game "$games/Otro/PS3_GAME" "Guitar Hero"
    make_game "$games/RB3/PS3_GAME" "Rock Band 3"
    load_find_game "$games"
    run find_game
    [ "$output" = "$games/RB3/PS3_GAME/USRDIR/EBOOT.BIN" ]
}

@test "find_game encuentra el juego instalado en dev_hdd0/game" {
    local games="$BATS_TEST_TMPDIR/games"
    mkdir -p "$games"
    make_game "$BATS_TEST_TMPDIR/cfg/dev_hdd0/game/BLUS00000" "ROCK BAND 3"
    load_find_game "$games"
    run find_game
    [ "$output" = "$BATS_TEST_TMPDIR/cfg/dev_hdd0/game/BLUS00000/USRDIR/EBOOT.BIN" ]
}

@test "find_game no devuelve nada si no hay juego" {
    local games="$BATS_TEST_TMPDIR/games"
    make_game "$games/Otro/PS3_GAME" "Guitar Hero"
    load_find_game "$games"
    run find_game
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "find_game encuentra un .iso por nombre, sin distinguir mayusculas" {
    local games="$BATS_TEST_TMPDIR/games"
    mkdir -p "$games"
    : > "$games/Otro Juego.iso"
    : > "$games/rock band 3 (USA).DEC.ISO"
    load_find_game "$games"
    run find_game
    [ "$output" = "$games/rock band 3 (USA).DEC.ISO" ]
}

@test "find_game prefiere el .iso al paquete instalado en dev_hdd0/game (parche RB3DX)" {
    local games="$BATS_TEST_TMPDIR/games"
    mkdir -p "$games"
    : > "$games/Rock Band 3.iso"
    make_game "$BATS_TEST_TMPDIR/cfg/dev_hdd0/game/BLUS30463" "Rock Band 3"
    load_find_game "$games"
    run find_game
    [ "$output" = "$games/Rock Band 3.iso" ]
}

@test "find_game prefiere el juego en carpeta al instalado en dev_hdd0/game" {
    local games="$BATS_TEST_TMPDIR/games"
    make_game "$games/RB3/PS3_GAME" "Rock Band 3"
    make_game "$BATS_TEST_TMPDIR/cfg/dev_hdd0/game/BLUS30463" "Rock Band 3"
    load_find_game "$games"
    run find_game
    [ "$output" = "$games/RB3/PS3_GAME/USRDIR/EBOOT.BIN" ]
}

@test "find_game usa RPCS3_GAME_PATH si existe y lo ignora si no existe" {
    local games="$BATS_TEST_TMPDIR/games" f="$BATS_TEST_TMPDIR/EBOOT.BIN"
    mkdir -p "$games"; : > "$f"
    load_find_game "$games" "$f"
    run find_game
    [ "$output" = "$f" ]

    load_find_game "$games" "$BATS_TEST_TMPDIR/no-existe"
    run find_game
    [ -z "$output" ]
}

# --- updater -----------------------------------------------------------------

make_update_script() {
    local dir="$BATS_TEST_TMPDIR/upd"
    mkdir -p "$dir/bin"
    rpcs3_render "$RPCS3_UPDATE_TEMPLATE" \
        "RPCS3_URL=https://h/viejo_linux64.AppImage" \
        "RPCS3_API_URL=https://api" \
        'RPCS3_ASSET_REGEX=linux64.*\.AppImage$' \
        "OWNER=$(id -un)" > "$dir/update-rpcs3"
    sed -i -e "s#/opt/RPCS3#$dir/opt#g" -e 's#if \[\[ \${EUID} -ne 0 \]\]#if false#' \
        -e "s#/var/tmp/update-rpcs3#$dir/work#" -e 's#^chown -R .*#true#' \
        -e "s#^SHARE_LINK=.*#SHARE_LINK=$dir/share#" "$dir/update-rpcs3"
    # curl de prueba: la API devuelve un release y la descarga copia un AppImage falso.
    cat > "$dir/bin/curl" <<'SH'
#!/usr/bin/env bash
out=""
while [[ $# -gt 0 ]]; do [[ "$1" == "-o" ]] && out="$2"; shift; done
if [[ -n "$out" ]]; then
    cp "$APPIMAGE_FAKE" "$out"
else
    echo '{"assets":[{"browser_download_url": "https://h/nuevo_linux64.AppImage"}]}'
fi
SH
    chmod +x "$dir/bin/curl"
}

# $1: comandos que ejecuta el AppImage falso al recibir --appimage-extract
fake_appimage() {
    {
        echo '#!/usr/bin/env bash'
        echo 'if [[ "$1" == "--appimage-extract" ]]; then'
        echo "$1"
        echo 'fi'
    } > "$BATS_TEST_TMPDIR/fake.AppImage"
    export APPIMAGE_FAKE="$BATS_TEST_TMPDIR/fake.AppImage"
}

@test "update-rpcs3 reemplaza la instalacion con la version nueva" {
    make_update_script
    mkdir -p "$BATS_TEST_TMPDIR/upd/opt"
    echo viejo > "$BATS_TEST_TMPDIR/upd/opt/version"
    fake_appimage 'mkdir -p squashfs-root; printf "#!/bin/sh\n" > squashfs-root/AppRun; chmod +x squashfs-root/AppRun; echo nuevo > squashfs-root/version'
    PATH="$BATS_TEST_TMPDIR/upd/bin:$PATH" run bash "$BATS_TEST_TMPDIR/upd/update-rpcs3"
    [ "$status" -eq 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/upd/opt/version")" = "nuevo" ]
    [ ! -e "$BATS_TEST_TMPDIR/upd/opt.old" ]
}

@test "update-rpcs3 conserva la instalacion si el AppImage nuevo no trae AppRun" {
    make_update_script
    mkdir -p "$BATS_TEST_TMPDIR/upd/opt"
    echo viejo > "$BATS_TEST_TMPDIR/upd/opt/version"
    fake_appimage 'mkdir -p squashfs-root; echo roto > squashfs-root/version'
    PATH="$BATS_TEST_TMPDIR/upd/bin:$PATH" run bash "$BATS_TEST_TMPDIR/upd/update-rpcs3"
    [ "$status" -ne 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/upd/opt/version")" = "viejo" ]
}

@test "update-rpcs3 no descarga ni reemplaza si ya esta la ultima version, y --force reinstala" {
    make_update_script
    mkdir -p "$BATS_TEST_TMPDIR/upd/opt"
    echo viejo > "$BATS_TEST_TMPDIR/upd/opt/version"
    echo "https://h/nuevo_linux64.AppImage" > "$BATS_TEST_TMPDIR/upd/opt/.rpcs3-url"
    fake_appimage 'mkdir -p squashfs-root; printf "#!/bin/sh\n" > squashfs-root/AppRun; chmod +x squashfs-root/AppRun; echo nuevo > squashfs-root/version'

    PATH="$BATS_TEST_TMPDIR/upd/bin:$PATH" run bash "$BATS_TEST_TMPDIR/upd/update-rpcs3"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ya esta en la ultima version"* ]]
    [ "$(cat "$BATS_TEST_TMPDIR/upd/opt/version")" = "viejo" ]

    PATH="$BATS_TEST_TMPDIR/upd/bin:$PATH" run bash "$BATS_TEST_TMPDIR/upd/update-rpcs3" --force
    [ "$status" -eq 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/upd/opt/version")" = "nuevo" ]
    [ "$(cat "$BATS_TEST_TMPDIR/upd/opt/.rpcs3-url")" = "https://h/nuevo_linux64.AppImage" ]
}

@test "update-rpcs3 deja /usr/share/rpcs3 apuntando a los recursos del AppImage extraido" {
    make_update_script
    mkdir -p "$BATS_TEST_TMPDIR/upd/opt"
    fake_appimage 'mkdir -p squashfs-root; printf "#!/bin/sh\n" > squashfs-root/AppRun; chmod +x squashfs-root/AppRun'
    PATH="$BATS_TEST_TMPDIR/upd/bin:$PATH" run bash "$BATS_TEST_TMPDIR/upd/update-rpcs3"
    [ "$status" -eq 0 ]
    [ "$(readlink "$BATS_TEST_TMPDIR/upd/share")" = "$BATS_TEST_TMPDIR/upd/opt/usr/share/rpcs3" ]
}

@test "update-rpcs3 con otra version instalada descarga y deja la marca de la nueva" {
    make_update_script
    mkdir -p "$BATS_TEST_TMPDIR/upd/opt"
    echo viejo > "$BATS_TEST_TMPDIR/upd/opt/version"
    echo "https://h/viejo_linux64.AppImage" > "$BATS_TEST_TMPDIR/upd/opt/.rpcs3-url"
    fake_appimage 'mkdir -p squashfs-root; printf "#!/bin/sh\n" > squashfs-root/AppRun; chmod +x squashfs-root/AppRun; echo nuevo > squashfs-root/version'
    PATH="$BATS_TEST_TMPDIR/upd/bin:$PATH" run bash "$BATS_TEST_TMPDIR/upd/update-rpcs3"
    [ "$status" -eq 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/upd/opt/version")" = "nuevo" ]
    [ "$(cat "$BATS_TEST_TMPDIR/upd/opt/.rpcs3-url")" = "https://h/nuevo_linux64.AppImage" ]
}

# --- wrapper y menu ----------------------------------------------------------

@test "el wrapper y el menu generados son Bash valido y sin marcadores sin sustituir" {
    render_wrapper "/home/k/Games" > "$BATS_TEST_TMPDIR/w.sh"
    bash -n "$BATS_TEST_TMPDIR/w.sh"
    ! grep -q '__[A-Z0-9_]*__' "$BATS_TEST_TMPDIR/w.sh"
    printf '%s\n' "$RPCS3_MENU_TEMPLATE" > "$BATS_TEST_TMPDIR/m.sh"
    bash -n "$BATS_TEST_TMPDIR/m.sh"
}

@test "el menu de RPCS3 muestra la carpeta de red con dos barras al inicio" {
    printf '%s\n' "$RPCS3_MENU_TEMPLATE" > "$BATS_TEST_TMPDIR/m.sh"
    export TERM=xterm
    printf '%s\n' 3 "" 5 | bash "$BATS_TEST_TMPDIR/m.sh" > "$BATS_TEST_TMPDIR/salida"
    grep -Eq '^Juegos por red: \\\\[^\\]+\\RPCS3-Games$' "$BATS_TEST_TMPDIR/salida"
}

@test "el wrapper lanza el juego con --no-gui y abre la GUI cuando falta el juego o se pide" {
    render_wrapper "/home/k/Games" > "$BATS_TEST_TMPDIR/w.sh"
    grep -Fq -- '--no-gui "$GAME"' "$BATS_TEST_TMPDIR/w.sh"
    grep -Fq 'GUI_FLAG' "$BATS_TEST_TMPDIR/w.sh"
    grep -Fq 'rpcs3-open-gui' <<< "$RPCS3_MENU_TEMPLATE"
}

# --- instalador y validacion ---------------------------------------------------

@test "install-cage-rpcs3.sh carga common.sh y rpcs3.sh y exige el minimo de disco" {
    grep -Fq 'source "$SCRIPT_DIR/lib/common.sh"' install-cage-rpcs3.sh
    grep -Fq 'source "$SCRIPT_DIR/lib/rpcs3.sh"' install-cage-rpcs3.sh
    grep -Fq 'check_disk "$DISK_DEVICE" "$RPCS3_MIN_DISK_GB"' install-cage-rpcs3.sh
    grep -Fq 'RPCS3_MIN_DISK_GB="${RPCS3_MIN_DISK_GB:-32}"' install-cage-rpcs3.sh
    bash -n install-cage-rpcs3.sh
}

@test "check_disk acepta un minimo opcional y por defecto sigue pidiendo 16GB" {
    grep -Fq 'local min_gb="${2:-16}"' lib/validation.sh
    grep -Fq 'Se requieren al menos ${min_gb}GB' lib/validation.sh
}

@test "find_game encuentra un volcado de disco agregado desde la GUI (dev_hdd0/disc)" {
    local games="$BATS_TEST_TMPDIR/games"
    mkdir -p "$games"
    make_game "$BATS_TEST_TMPDIR/cfg/dev_hdd0/disc/RockBand3/PS3_GAME" "Rock Band 3"
    load_find_game "$games"
    run find_game
    [ "$output" = "$BATS_TEST_TMPDIR/cfg/dev_hdd0/disc/RockBand3/PS3_GAME/USRDIR/EBOOT.BIN" ]
}

@test "el servicio fija LimitMEMLOCK=infinity para el requisito de 2 GiB de RPCS3" {
    grep -Fq 'LimitMEMLOCK=infinity' lib/rpcs3.sh
}

# --- atajo de salida ----------------------------------------------------------

@test "el wrapper arranca el atajo de salida" {
    run render_wrapper "$BATS_TEST_TMPDIR/games"
    [[ "$output" == *"start_kiosk_exit_hotkey AppRun.wrapped rpcs3"* ]]
    [[ "$output" == *"kiosk-exit-hotkey.py"* ]]
}

@test "el script del atajo de salida compila y detecta las combinaciones" {
    command -v python3 >/dev/null || skip "python3 no esta instalado"

    local script="$BATS_TEST_TMPDIR/kiosk-exit-hotkey.py"
    printf '%s\n' "$KIOSK_EXIT_HOTKEY_TEMPLATE" > "$script"

    run python3 - "$script" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("hotkey", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
assert m.combo_pressed({"kbd"}, {29, 56, 16}) == "teclado"
assert m.combo_pressed({"kbd"}, {29, 16}) is None
assert m.combo_pressed({"kbd"}, {56, 16}) is None
assert m.classify((1 << 16) | (1 << 29) | (1 << 56), "Teclado") == {"kbd"}
assert m.classify((1 << 16) | (1 << 29) | (1 << 56), "sanjay900 Santroller") == set()
# un control con Guide + Start ya no cierra el juego (lo hace el menu de RPCS3)
assert m.classify((1 << 316) | (1 << 315), "Xbox Controller") == set()
assert m.combo_pressed(set(), {316, 315}) is None
PY
    [ "$status" -eq 0 ]
}

@test "install_kiosk_exit_hotkey no instala nada con false" {
    run install_kiosk_exit_hotkey false RPCS3
    [ "$status" -eq 0 ]
    [[ "$output" == *"omitido"* ]]
}

# --- perfiles RB3DX -----------------------------------------------------------

@test "el adaptador de perfiles RB3DX reescribe rutas, Shader Mode y XAudio2 para Linux" {
    command -v python3 >/dev/null || skip "python3 no esta instalado"

    local fix="$BATS_TEST_TMPDIR/fix.py" zip="$BATS_TEST_TMPDIR/perfil.zip"
    printf '%s\n' "$RPCS3_PROFILE_FIX_TEMPLATE" > "$fix"

    python3 - "$zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("minimum/", "")
    z.writestr("minimum/config/custom_configs/config_BLUS30463.yml",
               "Video:\n  Renderer: Vulkan\n  Shader Mode: Async Shader Recompiler\nAudio:\n  Renderer: XAudio2\n")
    z.writestr("minimum/dev_hdd0/game/BLUS30463/USRDIR/dx_high_memory.dta", "(dx_high_memory 190000000)\n")
PY

    run python3 "$fix" "$zip"
    [ "$status" -eq 0 ]

    run python3 - "$zip" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
assert sorted(z.namelist()) == ["custom_configs/config_BLUS30463.yml", "dev_hdd0/game/BLUS30463/USRDIR/dx_high_memory.dta"], z.namelist()
yml = z.read("custom_configs/config_BLUS30463.yml").decode()
assert "Shader Mode: Async Recompiler with Shader Interpreter" in yml
assert "Renderer: Vulkan" in yml and "Renderer: Cubeb" in yml and "XAudio2" not in yml
PY
    [ "$status" -eq 0 ]
}

@test "install_rpcs3_dependencies instala python para el adaptador y el atajo de salida" {
    run grep -n "pulsemixer python" lib/rpcs3.sh
    [ "$status" -eq 0 ]
}

# --- adaptador de dos microfonos -----------------------------------------------

@test "el wrapper asigna los microfonos USB por jugador antes de cada arranque" {
    run render_wrapper "$BATS_TEST_TMPDIR/games"
    [[ "$output" == *"setup_mics"* ]]
    [[ "$output" == *"module-remap-source"* ]]
    [[ "$output" == *"source_name=mic_p"* && "$output" == *"device.description=Mic_P"* ]]
}

# Ejecuta setup_mics() del wrapper con un pactl simulado; devuelve en $output
# los comandos pactl que habria ejecutado.
run_setup_mics() {
    local sources="$1" log="$BATS_TEST_TMPDIR/pactl.log"
    : > "$log"
    render_wrapper "$BATS_TEST_TMPDIR/games" > "$BATS_TEST_TMPDIR/wrapper.sh"
    run bash -c '
        SOURCES="$1"; LOG="$2"
        RPCS3_MIC_SINGLE_MATCH=Logitech; RPCS3_MIC_SPLIT_MATCH="USBMIC|SingStar"
        RPCS3_MIC_VOLUME=35%; RPCS3_MIC_SINGLE_VOLUME=75%; XDG_RUNTIME_DIR="$3"
        pactl() {
            if [[ "$1 $2" == "list short" ]]; then
                [[ "$3" == sources ]] && printf "%s\n" "$SOURCES"
                return 0
            fi
            echo "pactl $*" >> "$LOG"
        }
        eval "$(sed -n "/^setup_mics() {/,/^}/p" "$4")"
        setup_mics
        cat "$LOG"
    ' _ "$sources" "$log" "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR/wrapper.sh"
}

HD_SRC=$'54\talsa_input.pci-0000_0b_00.6.analog-stereo\tPipeWire\ts32le 2ch 48000Hz\tSUSPENDED'
SS_SRC=$'51\talsa_input.usb-Nam_Tai_E_E_Products_Ltd._USBMIC_Serial__1-00.analog-stereo\tPipeWire\ts16le 2ch 48000Hz\tSUSPENDED'
LG_SRC=$'123\talsa_input.usb-Logitech_Logitech_USB_Microphone-00.mono-fallback\tPipeWire\ts16le 1ch 48000Hz\tSUSPENDED'

@test "setup_mics: Logitech = P1 y el SingStar azul/rojo = P2/P3" {
    run_setup_mics "$HD_SRC"$'\n'"$SS_SRC"$'\n'"$LG_SRC"
    [ "$status" -eq 0 ]
    [[ "$output" == *"set-source-volume alsa_input.usb-Logitech"*" 75%"* ]]
    [[ "$output" == *"set-source-volume alsa_input.usb-Nam_Tai"*" 35%"* ]]
    [[ "$output" == *"master=alsa_input.usb-Logitech"*"source_name=mic_p1"*"master_channel_map=mono"*"description=Mic_P1"* ]]
    [[ "$output" == *"source_name=mic_p2"*"master_channel_map=front-left"*"description=Mic_P2"* ]]
    [[ "$output" == *"source_name=mic_p3"*"master_channel_map=front-right"*"description=Mic_P3"* ]]
}

@test "setup_mics: solo el SingStar queda como P1 (izquierdo) y P2 (derecho)" {
    run_setup_mics "$HD_SRC"$'\n'"$SS_SRC"
    [ "$status" -eq 0 ]
    [[ "$output" == *"source_name=mic_p1"*"master_channel_map=front-left"* ]]
    [[ "$output" == *"source_name=mic_p2"*"master_channel_map=front-right"* ]]
    [[ "$output" != *"mic_p3"* ]]
}

@test "setup_mics: sin microfonos USB no hace nada" {
    run_setup_mics "$HD_SRC"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "el adaptador de perfiles con --mics fija Microphone Type Standard y las dos fuentes" {
    command -v python3 >/dev/null || skip "python3 no esta instalado"

    local fix="$BATS_TEST_TMPDIR/fix.py" zip="$BATS_TEST_TMPDIR/perfil.zip"
    printf '%s\n' "$RPCS3_PROFILE_FIX_TEMPLATE" > "$fix"

    python3 - "$zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("p/config/custom_configs/config_BLUS30463.yml",
               "Audio:\n  Microphone Type: Null\n  Microphone Devices: \"@@@@@@@@@@@@\"\n")
PY

    run python3 "$fix" "$zip" --mics
    [ "$status" -eq 0 ]

    run python3 - "$zip" <<'PY'
import sys, zipfile
yml = zipfile.ZipFile(sys.argv[1]).read("custom_configs/config_BLUS30463.yml").decode()
assert "Microphone Type: Standard" in yml
assert 'Microphone Devices: "Mic_P1@@@Mic_P2@@@Mic_P3@@@@@@"' in yml
PY
    [ "$status" -eq 0 ]
}

# --- bateria electronica MIDI ---------------------------------------------------

@test "el wrapper detecta la bateria MIDI antes de cada arranque" {
    run render_wrapper "$BATS_TEST_TMPDIR/games"
    [[ "$output" == *"setup_midi_drums"* ]]
}

# Ejecuta setup_midi_drums() del wrapper con un aconnect simulado ($1 = salida de
# "aconnect -l") sobre una configuracion de juego de prueba.
run_setup_midi_drums() {
    local cfg_dir="$BATS_TEST_TMPDIR/rpcs3" ac="$BATS_TEST_TMPDIR/aconnect.out"
    mkdir -p "$cfg_dir/custom_configs"
    printf '%s\n' "$1" > "$ac"
    if [[ ! -f "$cfg_dir/custom_configs/config_BLUS30463.yml" ]]; then
        printf 'Input/Output:\n  Emulated Midi devices: Keyboardßßß@@@Keyboardßßß@@@Keyboardßßß@@@\n  Otro: 1\n' \
            > "$cfg_dir/custom_configs/config_BLUS30463.yml"
    fi
    render_wrapper "$BATS_TEST_TMPDIR/games" > "$BATS_TEST_TMPDIR/wrapper.sh"
    run bash -c '
        RPCS3_MIDI_DRUMS=true; RPCS3_CONFIG_DIR="$1"; AC="$2"
        aconnect() { cat "$AC"; }
        eval "$(sed -n "/^setup_midi_drums() {/,/^}/p" "$3")"
        setup_midi_drums
        grep "Emulated Midi" "$1/custom_configs/config_BLUS30463.yml"
    ' _ "$cfg_dir" "$ac" "$BATS_TEST_TMPDIR/wrapper.sh"
}

ACONNECT_NITRO="client 0: 'System' [type=kernel]
    0 'Timer           '
client 14: 'Midi Through' [type=kernel]
    0 'Midi Through Port-0'
client 32: 'Alesis Nitro' [type=kernel,card=4]
    0 'Alesis Nitro MIDI 1'
client 142: 'PipeWire-System' [type=user,pid=638]
    0 'input           '"

@test "setup_midi_drums escribe el puerto del e-kit como Drums con su numero de cliente" {
    run_setup_midi_drums "$ACONNECT_NITRO"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Emulated Midi devices: Drumsßßß"* ]]
    [[ "$output" == *"Drumsßßß""Alesis Nitro:Alesis Nitro MIDI 1 32:0@@@Keyboardßßß@@@Keyboardßßß@@@"* ]]
}

@test "setup_midi_drums sigue al e-kit si cambia su numero de cliente" {
    run_setup_midi_drums "$ACONNECT_NITRO"
    run_setup_midi_drums "${ACONNECT_NITRO//client 32:/client 36:}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Alesis Nitro MIDI 1 36:0@@@"* ]]
}

@test "setup_midi_drums no toca la configuracion si no hay dispositivo MIDI de tarjeta" {
    run_setup_midi_drums "client 14: 'Midi Through' [type=kernel]
    0 'Midi Through Port-0'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Emulated Midi devices: Keyboardßßß@@@Keyboardßßß@@@Keyboardßßß@@@"* ]]
}

@test "install_rpcs3_midi_config no hace nada sin RPCS3_MIDI_NOTE_OVERRIDE" {
    RPCS3_MIDI_NOTE_OVERRIDE=""
    run install_rpcs3_midi_config
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "el adaptador de perfiles con --audio-buffer fija Desired Audio Buffer Duration" {
    command -v python3 >/dev/null || skip "python3 no esta instalado"

    local fix="$BATS_TEST_TMPDIR/fix.py" zip="$BATS_TEST_TMPDIR/perfil.zip"
    printf '%s\n' "$RPCS3_PROFILE_FIX_TEMPLATE" > "$fix"

    python3 - "$zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("p/config/custom_configs/config_BLUS30463.yml",
               "Audio:\n  Enable Buffering: true\n  Desired Audio Buffer Duration: 100\n")
PY

    run python3 "$fix" "$zip" --audio-buffer=32
    [ "$status" -eq 0 ]

    run python3 - "$zip" <<'PY'
import sys, zipfile
yml = zipfile.ZipFile(sys.argv[1]).read("custom_configs/config_BLUS30463.yml").decode()
assert "Desired Audio Buffer Duration: 32" in yml
assert "Enable Buffering: true" in yml
PY
    [ "$status" -eq 0 ]
}

# --- control del jugador 1 --------------------------------------------------------

@test "la plantilla de entrada deja el jugador 1 en SDL y los demas en Null" {
    [ -f assets/rpcs3-input-Default.yml ]
    run grep -nE '^  (Handler|Device):' assets/rpcs3-input-Default.yml
    [ "${lines[0]}" = "2:  Handler: SDL" ]
    [ "${lines[1]}" = "3:  Device: Xbox Series X Controller 1" ]
    [[ "${lines[2]}" == *'Handler: "Null"'* ]]
}

@test "install_rpcs3_input_config no hace nada con RPCS3_PAD_CONFIG=false" {
    RPCS3_PAD_CONFIG=false
    run install_rpcs3_input_config
    [ "$status" -eq 0 ]
    [[ "$output" == *"omitida"* ]]
}

@test "install_rpcs3_input_config escribe el dispositivo indicado sin interpretar caracteres especiales" {
    local dest="$BATS_TEST_TMPDIR/root"
    mkdir -p "$dest"

    # La funcion escribe bajo /mnt; se ejecuta una copia apuntando a un directorio de prueba.
    local fn
    fn="$(declare -f install_rpcs3_input_config)"
    fn="${fn//\/mnt\//$dest/}"
    fn="${fn//arch-chroot \/mnt/true}"
    eval "$fn"
    run_quiet() { :; }

    SCRIPT_DIR="$PWD" KIOSK_USER=kiosk RPCS3_PAD_DEVICE="Xbox Series S|X Controller & Co/1" \
        install_rpcs3_input_config

    local yml="$dest/home/kiosk/.config/rpcs3/input_configs/global/Default.yml"
    grep -qxF '  Device: Xbox Series S|X Controller & Co/1' "$yml"
    grep -qxF 'Active Configurations:' "$dest/home/kiosk/.config/rpcs3/input_configs/active_input_configurations.yml"
}

@test "install_rpcs3_input_config no pisa una configuracion existente" {
    local dest="$BATS_TEST_TMPDIR/root"
    mkdir -p "$dest/home/kiosk/.config/rpcs3/input_configs/global"
    echo "mio" > "$dest/home/kiosk/.config/rpcs3/input_configs/global/Default.yml"

    local fn
    fn="$(declare -f install_rpcs3_input_config)"
    fn="${fn//\/mnt\//$dest/}"
    fn="${fn//arch-chroot \/mnt/true}"
    eval "$fn"
    run_quiet() { :; }

    SCRIPT_DIR="$PWD" KIOSK_USER=kiosk install_rpcs3_input_config

    [ "$(cat "$dest/home/kiosk/.config/rpcs3/input_configs/global/Default.yml")" = "mio" ]
}

# --- updater de RPCS3: el runtime nuevo extrae a ./AppDir ----------------------

# Ejecuta el tramo final del updater (desde NEW_DIR=) con un arbol de prueba. $1 =
# codigo que prepara $T/work y $T/opt (T es un directorio temporal).
run_updater_tail() {
    local T="$BATS_TEST_TMPDIR/upd"
    rm -rf "$T"; mkdir -p "$T/work" "$T/opt"
    eval "$1"

    rpcs3_render "$RPCS3_UPDATE_TEMPLATE" "RPCS3_URL=u" "RPCS3_API_URL=a" "RPCS3_ASSET_REGEX=r" "OWNER=$(id -un)" \
        | sed -n '/^NEW_DIR=/,$p' > "$BATS_TEST_TMPDIR/tail.sh"

    run bash -c 'set -e; WORK_DIR="$1/work"; INSTALL_DIR="$1/opt/RPCS3"; OWNER="$2"; source "$3"' \
        _ "$T" "$(id -un)" "$BATS_TEST_TMPDIR/tail.sh"
}

@test "el updater instala el directorio real cuando squashfs-root es un enlace a ./AppDir" {
    run_updater_tail 'mkdir -p "$T/work/AppDir" "$T/opt/RPCS3"
        printf "#!/bin/sh\n" > "$T/work/AppDir/AppRun"; chmod +x "$T/work/AppDir/AppRun"
        ln -s ./AppDir "$T/work/squashfs-root"; touch "$T/opt/RPCS3/vieja"'
    [ "$status" -eq 0 ]
    [ ! -L "$BATS_TEST_TMPDIR/upd/opt/RPCS3" ]
    [ -x "$BATS_TEST_TMPDIR/upd/opt/RPCS3/AppRun" ]
    [ ! -e "$BATS_TEST_TMPDIR/upd/opt/RPCS3.old" ]
}

@test "el updater repara un /opt/RPCS3 que es un enlace colgante" {
    run_updater_tail 'mkdir -p "$T/work/AppDir"
        printf "#!/bin/sh\n" > "$T/work/AppDir/AppRun"; chmod +x "$T/work/AppDir/AppRun"
        ln -s ./AppDir "$T/work/squashfs-root"; ln -s ./AppDir "$T/opt/RPCS3"'
    [ "$status" -eq 0 ]
    [ ! -L "$BATS_TEST_TMPDIR/upd/opt/RPCS3" ]
    [ -x "$BATS_TEST_TMPDIR/upd/opt/RPCS3/AppRun" ]
}

@test "el updater conserva la instalacion previa si la extraccion no trae AppRun" {
    run_updater_tail 'mkdir -p "$T/work/AppDir" "$T/opt/RPCS3"
        ln -s ./AppDir "$T/work/squashfs-root"
        printf "#!/bin/sh\n" > "$T/opt/RPCS3/AppRun"; chmod +x "$T/opt/RPCS3/AppRun"; touch "$T/opt/RPCS3/vieja"'
    [ "$status" -eq 1 ]
    [ -e "$BATS_TEST_TMPDIR/upd/opt/RPCS3/vieja" ]
}

@test "install_rpcs3 resuelve el enlace squashfs-root antes de mover la extraccion" {
    run grep -n 'mv "$(readlink -f squashfs-root)" /opt/RPCS3' lib/rpcs3.sh
    [ "$status" -eq 0 ]
}

# --- latencia de audio: cuantum de PipeWire -------------------------------------------

@test "el wrapper fuerza el cuantum de PipeWire con pw-metadata cuando RPCS3_PIPEWIRE_QUANTUM tiene valor" {
    run render_wrapper "$BATS_TEST_TMPDIR/games"
    [[ "$output" == *'pw-metadata -n settings 0 clock.force-quantum "$KIOSK_PIPEWIRE_QUANTUM"'* ]]
    [[ "$output" == *'[[ -n "$KIOSK_PIPEWIRE_QUANTUM" ]]'* ]]
}

@test "el instalador valida RPCS3_PIPEWIRE_QUANTUM (32 a 2048) y lo documenta" {
    run grep -n 'validate_kiosk_pipewire_quantum RPCS3_PIPEWIRE_QUANTUM' install-cage-rpcs3.sh
    [ "$status" -eq 0 ]
    grep -q '^RPCS3_PIPEWIRE_QUANTUM=' .env.example
    grep -q 'RPCS3_PIPEWIRE_QUANTUM' README.md
}

# --- perfil de RB3DX elegido en el instalador -------------------------------------

@test "apply_rb3dx_config_profile no aplica nada con none" {
    RB3DX_CONFIG_PROFILE=none KIOSK_USER=kiosk run apply_rb3dx_config_profile
    [ "$status" -eq 0 ]
    [[ "$output" == *"omitido"* ]]
}

@test "apply_rb3dx_config_profile rechaza un perfil invalido sin romper la instalacion" {
    RB3DX_CONFIG_PROFILE=ninguno KIOSK_USER=kiosk run apply_rb3dx_config_profile
    [ "$status" -eq 0 ]
    [[ "$output" == *"invalido"* ]]
}

@test "apply_rb3dx_config_profile avisa si el zip del perfil no se descargo" {
    RB3DX_CONFIG_PROFILE=potato KIOSK_USER=usuario-inexistente-xyz run apply_rb3dx_config_profile
    [ "$status" -eq 0 ]
    [[ "$output" == *"No se descargo el perfil potato"* ]]
}

@test "apply_rb3dx_config_profile descomprime el perfil elegido en ~/.config/rpcs3" {
    command -v unzip >/dev/null || skip "unzip no esta instalado"
    command -v python3 >/dev/null || skip "python3 no esta instalado"

    local dest="$BATS_TEST_TMPDIR/root"
    mkdir -p "$dest/home/kiosk"

    # zip ya adaptado a Linux (rutas relativas a ~/.config/rpcs3)
    python3 - "$dest/home/kiosk/RB3DX-config-minimum.zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("custom_configs/config_BLUS30463.yml", "Core:\n  Debug Console Mode: true\n")
    z.writestr("dev_hdd0/game/BLUS30463/USRDIR/dx_high_memory.dta", "(dx_high_memory 190000000)\n")
PY

    # La funcion trabaja bajo /mnt y dentro de un chroot: se ejecuta una copia con
    # /mnt apuntando al directorio de prueba y un arch-chroot que traduce /home.
    local fn
    fn="$(declare -f apply_rb3dx_config_profile)"
    fn="${fn//\/mnt\//$dest/}"
    fn="${fn//\"\/mnt\$zip\"/\"$dest\$zip\"}"
    eval "$fn"
    arch-chroot() {
        shift
        local -a args=()
        local a
        for a in "$@"; do args+=("${a/#\/home\//$dest/home/}"); done
        "${args[@]}"
    }
    chown() { :; }
    run_quiet() { "$@"; }
    log() { :; }

    RB3DX_CONFIG_PROFILE=minimum KIOSK_USER=kiosk apply_rb3dx_config_profile

    [ -f "$dest/home/kiosk/.config/rpcs3/custom_configs/config_BLUS30463.yml" ]
    [ -f "$dest/home/kiosk/.config/rpcs3/dev_hdd0/game/BLUS30463/USRDIR/dx_high_memory.dta" ]
    grep -q "Debug Console Mode: true" "$dest/home/kiosk/.config/rpcs3/custom_configs/config_BLUS30463.yml"
}

# --- overlay de rendimiento ----------------------------------------------------------------

@test "el adaptador de perfiles con --overlay activa el overlay de rendimiento" {
    command -v python3 >/dev/null || skip "python3 no esta instalado"

    local fix="$BATS_TEST_TMPDIR/fix.py" zip="$BATS_TEST_TMPDIR/perfil.zip"
    printf '%s\n' "$RPCS3_PROFILE_FIX_TEMPLATE" > "$fix"

    python3 - "$zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("p/config/custom_configs/config_BLUS30463.yml",
               "Video:\n  Performance Overlay:\n    Enabled: false\n    Enable Framerate Graph: false\n    Enable Frametime Graph: false\n    Framerate datapoints: 50\n  Otro: false\n")
PY

    run python3 "$fix" "$zip" --overlay
    [ "$status" -eq 0 ]

    run python3 - "$zip" <<'PY'
import sys, zipfile
yml = zipfile.ZipFile(sys.argv[1]).read("custom_configs/config_BLUS30463.yml").decode()
assert "    Enabled: true" in yml
assert "    Enable Framerate Graph: true" in yml
assert "    Enable Frametime Graph: true" in yml
assert "  Otro: false" in yml          # no toca nada fuera del bloque del overlay
PY
    [ "$status" -eq 0 ]
}

@test "el adaptador de perfiles no activa el overlay sin --overlay" {
    command -v python3 >/dev/null || skip "python3 no esta instalado"

    local fix="$BATS_TEST_TMPDIR/fix.py" zip="$BATS_TEST_TMPDIR/perfil.zip"
    printf '%s\n' "$RPCS3_PROFILE_FIX_TEMPLATE" > "$fix"

    python3 - "$zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("p/config/custom_configs/config_BLUS30463.yml",
               "Video:\n  Performance Overlay:\n    Enabled: false\n    Enable Framerate Graph: false\n    Enable Frametime Graph: false\n")
PY

    run python3 "$fix" "$zip"
    [ "$status" -eq 0 ]
    run python3 - "$zip" <<'PY'
import sys, zipfile
yml = zipfile.ZipFile(sys.argv[1]).read("custom_configs/config_BLUS30463.yml").decode()
assert "    Enabled: false" in yml
PY
    [ "$status" -eq 0 ]
}

# --- cpupower: archivo de configuracion de la unidad ----------------------------------

@test "cada camino escribe la configuracion de cpupower tambien en cpupower-service.conf" {
    # La unidad cpupower de los paquetes recientes lee /etc/default/cpupower-service.conf;
    # sin ese archivo termina con exito pero el gobernador queda en schedutil.
    # Hay una sola implementacion (configure_kiosk_performance) y las tres rutas la usan.
    run grep -c "/mnt/etc/default/cpupower-service.conf" lib/kiosk_runtime.sh
    [ "$status" -eq 0 ]
    grep -Fq 'configure_kiosk_performance RPCS3' install-cage-rpcs3.sh
    grep -Fq 'configure_kiosk_performance YARG' install-cage-yarg.sh
    grep -Fq 'configure_kiosk_performance "Clone Hero"' install-cage-clonehero.sh
}

# --- escala de resolucion y override MIDI desde el instalador ---------------------------------

@test "el adaptador de perfiles con --resolution-scale fija Resolution Scale y sin el la deja" {
    command -v python3 >/dev/null || skip "python3 no esta instalado"

    local fix="$BATS_TEST_TMPDIR/fix.py" zip="$BATS_TEST_TMPDIR/perfil.zip"
    printf '%s\n' "$RPCS3_PROFILE_FIX_TEMPLATE" > "$fix"

    python3 - "$zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("p/config/custom_configs/config_BLUS30463.yml", "Video:\n  Resolution Scale: 150\n  Otro: 150\n")
PY

    cp "$zip" "$BATS_TEST_TMPDIR/copia.zip"
    run python3 "$fix" "$zip" --resolution-scale=100
    [ "$status" -eq 0 ]
    run python3 "$fix" "$BATS_TEST_TMPDIR/copia.zip"
    [ "$status" -eq 0 ]

    run python3 - "$zip" "$BATS_TEST_TMPDIR/copia.zip" <<'PY'
import sys, zipfile
a = zipfile.ZipFile(sys.argv[1]).read("custom_configs/config_BLUS30463.yml").decode()
b = zipfile.ZipFile(sys.argv[2]).read("custom_configs/config_BLUS30463.yml").decode()
assert "  Resolution Scale: 100" in a and "  Otro: 150" in a
assert "  Resolution Scale: 150" in b
PY
    [ "$status" -eq 0 ]
}

@test "el instalador valida RB3DX_RESOLUTION_SCALE y RPCS3_MIDI_NOTE_OVERRIDE y los pregunta" {
    run grep -n 'RB3DX_RESOLUTION_SCALE invalido' install-cage-rpcs3.sh
    [ "$status" -eq 0 ]
    run grep -n 'RPCS3_MIDI_NOTE_OVERRIDE invalido' install-cage-rpcs3.sh
    [ "$status" -eq 0 ]
    grep -q 'Correccion de notas MIDI' install-cage-rpcs3.sh
    grep -q 'Escala \[numero/perfil\]' install-cage-rpcs3.sh
    grep -q '^RB3DX_RESOLUTION_SCALE=' .env.example
}

# --- atajo de salida: escalar a SIGKILL cuando la GUI atrapa SIGTERM -----------------------

# Ejecuta terminate_app() del script del atajo contra un proceso ficticio (una
# copia de python3 con otro nombre, para que pkill -x no toque nada real).
run_terminate_dummy() {
    local ignore_term="$1" grace="$2" name="dummyrpcs3$$"
    local script="$BATS_TEST_TMPDIR/hotkey.py"
    printf '%s\n' "$KIOSK_EXIT_HOTKEY_TEMPLATE" > "$script"
    cp "$(command -v python3)" "$BATS_TEST_TMPDIR/$name"

    run python3 - "$script" "$BATS_TEST_TMPDIR/$name" "$name" "$ignore_term" "$grace" <<'PY'
import subprocess, sys, time
script, binary, name, ignore, grace = sys.argv[1:6]
exec(compile(open(script).read().split("if __name__")[0], "hotkey", "exec"))
code = "import signal,time\n" + ("signal.signal(signal.SIGTERM, signal.SIG_IGN)\n" if ignore == "1" else "") + "time.sleep(120)"
proc = subprocess.Popen([binary, "-c", code])
time.sleep(0.5)
t0 = time.monotonic()
terminate_app("prueba", (name,), grace=float(grace))
elapsed = time.monotonic() - t0
alive = running((name,))
proc.kill(); proc.wait()
print("vivo=%s tiempo=%.1f" % (alive, elapsed))
PY
}

@test "el atajo de salida fuerza SIGKILL si el proceso ignora SIGTERM (como la GUI de RPCS3)" {
    command -v python3 >/dev/null && command -v pgrep >/dev/null || skip "faltan python3 o pgrep"
    run_terminate_dummy 1 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"forzando SIGKILL"* ]]
    [[ "$output" == *"vivo=False"* ]]
}

@test "el atajo de salida no escala a SIGKILL si el proceso obedece SIGTERM" {
    command -v python3 >/dev/null && command -v pgrep >/dev/null || skip "faltan python3 o pgrep"
    run_terminate_dummy 0 5
    [ "$status" -eq 0 ]
    [[ "$output" != *"forzando SIGKILL"* ]]
    [[ "$output" == *"vivo=False"* ]]
}

# --- asignacion automatica de controles (rpcs3-pads.py) --------------------------------

# Ejecuta la logica pura del script (sin SDL) sobre la plantilla real de entrada.
run_pads_logic() {
    command -v python3 >/dev/null || skip "python3 no esta instalado"
    local script="$BATS_TEST_TMPDIR/rpcs3-pads.py"
    printf '%s\n' "$RPCS3_PADS_TEMPLATE" > "$script"

    run python3 - "$script" assets/rpcs3-input-Default.yml <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("pads", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
tpl = open(sys.argv[2], encoding="utf-8").read()

def devs(text):
    _, b = m.split_players(text.splitlines(True))
    out = {}
    for n, blk in b.items():
        h = next((l.split(":", 1)[1].strip() for l in blk if l.startswith("  Handler:")), None)
        d = next((l.split(":", 1)[1].strip() for l in blk if l.startswith("  Device:")), None)
        out[n] = (h, d)
    return out

def mapping(text, n):
    _, b = m.split_players(text.splitlines(True))
    return [l for l in b[n][1:] if not l.startswith("  Handler:") and not l.startswith("  Device:")]

assert m.rpcs3_names(["A", "B", "A"]) == ["A 1", "B 1", "A 2"]

two = m.apply_assignment(tpl, ["Xbox 360 Controller 1", "Xbox Series X Controller 1"])
d = devs(two)
assert d[1] == ("SDL", "Xbox 360 Controller 1")
assert d[2] == ("SDL", "Xbox Series X Controller 1")
assert d[3] == ('"Null"', '"Null"') and d[7] == ('"Null"', '"Null"')
assert mapping(two, 1) == mapping(two, 2)
assert two.count("Input:") == 7

one = m.apply_assignment(two, ["Xbox Series X Controller 1"])
d = devs(one)
assert d[1] == ("SDL", "Xbox Series X Controller 1")
assert d[2] == ('"Null"', '"Null"')
assert mapping(one, 2) == mapping(tpl, 3)

assert m.apply_assignment(tpl, []) == tpl
assert m.apply_assignment(two, ["Xbox 360 Controller 1", "Xbox Series X Controller 1"]) == two
PY
}

@test "rpcs3-pads: con dos controles el primero es el jugador 1 y el segundo el 2 con el mismo mapeo" {
    run_pads_logic
    [ "$status" -eq 0 ]
}

@test "el wrapper asigna los controles antes de cada arranque y el instalador lo documenta" {
    run render_wrapper "$BATS_TEST_TMPDIR/games"
    [[ "$output" == *"setup_pads"* ]]
    [[ "$output" == *"/usr/local/bin/rpcs3-pads.py"* ]]
    grep -q '^RPCS3_PAD_AUTO=' .env.example
    grep -q 'RPCS3_PAD_AUTO' README.md
}

@test "install_rpcs3_pads_script no hace nada con RPCS3_PAD_AUTO=false ni sin RPCS3_PAD_CONFIG" {
    RPCS3_PAD_AUTO=false
    run install_rpcs3_pads_script
    [ "$status" -eq 0 ]
    [[ "$output" == *"omitida"* ]]

    RPCS3_PAD_AUTO=true RPCS3_PAD_CONFIG=false
    run install_rpcs3_pads_script
    [ "$status" -eq 0 ]
    [[ "$output" == *"omitida"* ]]
}

@test "rpcs3-pads: las guitarras y baterias no cuentan como controles" {
    command -v python3 >/dev/null || skip "python3 no esta instalado"
    local script="$BATS_TEST_TMPDIR/rpcs3-pads.py"
    printf '%s\n' "$RPCS3_PADS_TEMPLATE" > "$script"

    run python3 - "$script" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("pads", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

for nombre in ("sanjay900 Santroller", "Harmonix Guitar for PlayStation 3", "Rock Band Drums"):
    assert m.is_instrument(nombre), nombre
for nombre in ("Xbox Series X Controller", "Xbox 360 Controller", "8BitDo SN30 Pro"):
    assert not m.is_instrument(nombre), nombre

os.environ["RPCS3_PAD_EXCLUDE"] = "SN30"
assert m.is_instrument("8BitDo SN30 Pro") and not m.is_instrument("sanjay900 Santroller")
PY
    [ "$status" -eq 0 ]
}

# --- install-rb3dx (descarga de Rock Band 3 Deluxe desde el menu) --------------

make_rb3dx_script() {
    local dir="$BATS_TEST_TMPDIR/rb3dx"
    mkdir -p "$dir/bin" "$dir/home" "$dir/games"
    rpcs3_render "$RB3DX_INSTALL_TEMPLATE" \
        "RB3DX_URL=https://h/RB3DX-PS3.zip" \
        "RB3DX_TELEPORT_FIX_URL=https://h/fix.7z" \
        "RPCS3_GAMES_DIR=$dir/games" \
        "RPCS3_GAME_MATCH=Rock Band 3" > "$dir/install-rb3dx"
    # curl de prueba: -I responde un tamano fijo; la descarga copia el archivo de $FAKE_<ext>.
    cat > "$dir/bin/curl" <<'SH'
#!/usr/bin/env bash
out=""; head=false; url=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -o) out="$2"; shift ;;
        -fsIL) head=true ;;
        http*) url="$1" ;;
    esac
    shift
done
echo "$url" >> "$CURL_LOG"
if [[ "$head" == "true" ]]; then
    printf 'HTTP/2 200\r\ncontent-length: 1\r\n'
elif [[ "$url" == *.zip ]]; then
    cp "$FAKE_ZIP" "$out"
else
    cp "$FAKE_7Z" "$out"
fi
SH
    # bsdtar de prueba: el "7z" falso es un tar.
    printf '#!/usr/bin/env bash\nexec tar "$@"\n' > "$dir/bin/bsdtar"
    chmod +x "$dir/bin/curl" "$dir/bin/bsdtar"
    export CURL_LOG="$dir/curl.log"
    : > "$CURL_LOG"
}

@test "install-rb3dx es Bash valido y sin marcadores sin sustituir" {
    make_rb3dx_script
    bash -n "$BATS_TEST_TMPDIR/rb3dx/install-rb3dx"
    ! grep -q '__[A-Z0-9_]*__' "$BATS_TEST_TMPDIR/rb3dx/install-rb3dx"
}

@test "install-rb3dx descarga, descomprime el pkg y lo instala con --headless --installpkg" {
    command -v unzip >/dev/null || skip "unzip no esta instalado"
    command -v python3 >/dev/null || skip "python3 no esta instalado"
    make_rb3dx_script
    local dir="$BATS_TEST_TMPDIR/rb3dx"
    python3 - "$dir/fake.zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("RB3DX-USA-abc123.pkg", b"pkg")
PY
    # RPCS3 real: instala el paquete (PARAM.SFO en dev_hdd0/game) y aborta al cerrar (134).
    cat > "$dir/rpcs3" <<SH
#!/usr/bin/env bash
echo "\$@" >> "$dir/rpcs3.log"
mkdir -p "$dir/cfg/rpcs3/dev_hdd0/game/BLUS30463"
: > "$dir/cfg/rpcs3/dev_hdd0/game/BLUS30463/PARAM.SFO"
exit 134
SH
    chmod +x "$dir/rpcs3"

    XDG_CONFIG_HOME="$dir/cfg" FAKE_ZIP="$dir/fake.zip" RB3DX_DEST="$dir/home" RPCS3_BIN="$dir/rpcs3" PATH="$dir/bin:$PATH" \
        run bash "$dir/install-rb3dx" <<< "s"
    [ "$status" -eq 0 ]
    [ -f "$dir/home/RB3DX-PS3.zip" ]
    [ -f "$dir/home/RB3DX-PS3/RB3DX-USA-abc123.pkg" ]
    grep -Fxq -- "--headless --installpkg $dir/home/RB3DX-PS3/RB3DX-USA-abc123.pkg" "$dir/rpcs3.log"
    [[ "$output" == *"Instalado: RB3DX-USA-abc123.pkg"* ]]
}

@test "install-rb3dx avisa si RPCS3 no dejo ningun paquete instalado" {
    command -v unzip >/dev/null || skip "unzip no esta instalado"
    command -v python3 >/dev/null || skip "python3 no esta instalado"
    make_rb3dx_script
    local dir="$BATS_TEST_TMPDIR/rb3dx"
    python3 - "$dir/fake.zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("x.pkg", b"pkg")
PY
    printf '#!/usr/bin/env bash\nexit 134\n' > "$dir/rpcs3"
    chmod +x "$dir/rpcs3"

    XDG_CONFIG_HOME="$dir/cfg" FAKE_ZIP="$dir/fake.zip" RB3DX_DEST="$dir/home" RPCS3_BIN="$dir/rpcs3" PATH="$dir/bin:$PATH" \
        run bash "$dir/install-rb3dx" <<< "s"
    [ "$status" -eq 0 ]
    [[ "$output" == *"no instalo x.pkg (codigo 134)"* ]]
    [[ "$output" != *"Instalado:"* ]]
}

@test "install-rb3dx no instala en RPCS3 si respondes que no" {
    command -v unzip >/dev/null || skip "unzip no esta instalado"
    command -v python3 >/dev/null || skip "python3 no esta instalado"
    make_rb3dx_script
    local dir="$BATS_TEST_TMPDIR/rb3dx"
    python3 - "$dir/fake.zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("x.pkg", b"pkg")
PY
    printf '#!/usr/bin/env bash\necho "$@" >> "%s/rpcs3.log"\n' "$dir" > "$dir/rpcs3"
    chmod +x "$dir/rpcs3"

    FAKE_ZIP="$dir/fake.zip" RB3DX_DEST="$dir/home" RPCS3_BIN="$dir/rpcs3" PATH="$dir/bin:$PATH" \
        run bash "$dir/install-rb3dx" <<< "n"
    [ "$status" -eq 0 ]
    [ -f "$dir/home/RB3DX-PS3/x.pkg" ]
    [ ! -e "$dir/rpcs3.log" ]
}

@test "install-rb3dx rechaza un zip danado y lo borra" {
    command -v unzip >/dev/null || skip "unzip no esta instalado"
    make_rb3dx_script
    local dir="$BATS_TEST_TMPDIR/rb3dx"
    echo "no es un zip" > "$dir/fake.zip"

    FAKE_ZIP="$dir/fake.zip" RB3DX_DEST="$dir/home" PATH="$dir/bin:$PATH" run bash "$dir/install-rb3dx"
    [ "$status" -ne 0 ]
    [[ "$output" == *"danado"* ]]
    [ ! -e "$dir/home/RB3DX-PS3.zip" ]
}

@test "install-rb3dx avisa si no hay espacio y no descarga" {
    make_rb3dx_script
    local dir="$BATS_TEST_TMPDIR/rb3dx"

    RB3DX_MIN_FREE_MB=999999999 RB3DX_DEST="$dir/home" PATH="$dir/bin:$PATH" run bash "$dir/install-rb3dx"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Espacio insuficiente"* ]]
    [ ! -s "$dir/curl.log" ]
}

@test "el parche de teletransporte no se descarga si el juego solo esta como .iso" {
    make_rb3dx_script
    local dir="$BATS_TEST_TMPDIR/rb3dx"
    : > "$dir/games/Rock Band 3.iso"

    RB3DX_DEST="$dir/home" PATH="$dir/bin:$PATH" run bash "$dir/install-rb3dx" --teleport-fix
    [ "$status" -ne 0 ]
    [[ "$output" == *".iso"* ]]
    [ ! -s "$dir/curl.log" ]
}

@test "el parche de teletransporte se copia sobre PS3_GAME del juego en carpeta y respalda lo reemplazado" {
    command -v tar >/dev/null || skip "tar no esta instalado"
    make_rb3dx_script
    local dir="$BATS_TEST_TMPDIR/rb3dx" game="$BATS_TEST_TMPDIR/rb3dx/games/RB3/PS3_GAME"
    mkdir -p "$game/USRDIR" "$dir/fix/PS3_GAME/USRDIR"
    printf 'Rock Band 3' > "$game/PARAM.SFO"
    echo viejo > "$game/USRDIR/EBOOT.BIN"
    echo nuevo > "$dir/fix/PS3_GAME/USRDIR/EBOOT.BIN"
    tar -cf "$dir/fake.7z" -C "$dir/fix" PS3_GAME

    FAKE_7Z="$dir/fake.7z" RB3DX_DEST="$dir/home" PATH="$dir/bin:$PATH" run bash "$dir/install-rb3dx" --teleport-fix
    [ "$status" -eq 0 ]
    [ "$(cat "$game/USRDIR/EBOOT.BIN")" = "nuevo" ]
    [ "$(cat "$game/USRDIR/EBOOT.BIN.~1~")" = "viejo" ]
    grep -Fq "https://h/fix.7z" "$dir/curl.log"
}

@test "install-rb3dx rechaza argumentos desconocidos" {
    make_rb3dx_script
    run bash "$BATS_TEST_TMPDIR/rb3dx/install-rb3dx" --otra-cosa
    [ "$status" -eq 2 ]
}

@test "el menu de RPCS3 ofrece las opciones de RB3DX y del parche" {
    printf '%s\n' "$RPCS3_MENU_TEMPLATE" > "$BATS_TEST_TMPDIR/menu.sh"
    bash -n "$BATS_TEST_TMPDIR/menu.sh"
    grep -Fq 'Descargar Rock Band 3 Deluxe (PS3)' "$BATS_TEST_TMPDIR/menu.sh"
    grep -Fq 'Aplicar parche contra el teletransporte' "$BATS_TEST_TMPDIR/menu.sh"
    grep -Fq 'install-rb3dx --teleport-fix' "$BATS_TEST_TMPDIR/menu.sh"
    grep -Eq '^[0-9]+\) Actualizar RPCS3$' "$BATS_TEST_TMPDIR/menu.sh"
}

@test "el instalador de RPCS3 instala install-rb3dx y define RB3DX_TELEPORT_FIX_URL" {
    grep -Eq '^ +install_rb3dx_script$' install-cage-rpcs3.sh
    grep -q '^RB3DX_TELEPORT_FIX_URL=' .env.example
}
